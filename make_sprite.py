# -*- coding: utf-8 -*-
"""通用像素素材生成器：生成 N 个候选 → 自动去背（含阴影）→ 输出多尺寸透明 PNG。

用法示例（在 cmd / pwsh 里）：
  python make_sprite.py --subject "a pine tree"   --name pine   --count 4
  python make_sprite.py --subject "a grey rock"   --name rock   --count 4 --sizes 128,64,32
  python make_sprite.py --subject "a wooden chest" --name chest --count 4

输出目录：桌面\\像素素材\\
  <name>_c<序号>_256.png / _128.png / _64.png     每个候选的多尺寸版本
  raw/_sheet_<name>.png                            候选对比图（棋盘底，方便挑）
  raw/<name>_c<序号>_orig.png                      ComfyUI 原始出图
"""
import argparse, json, os, time, urllib.request, uuid
import numpy as np
from PIL import Image
from scipy import ndimage

SERVER = "http://127.0.0.1:8188"
OUTDIR = r"C:\Users\wgr51\Downloads\ComfyUI_windows_portable\ComfyUI\output"
DESK = os.path.join(os.path.expanduser("~"), "Desktop", "像素素材")
RAW = os.path.join(DESK, "raw")

NEG = ("shadow, drop shadow, ground shadow, ellipse shadow, ground, grass, soil, scenery, "
       "gradient background, sky, clouds, photorealistic, 3d render, blurry, smooth, "
       "anti-aliasing, jpeg artifacts, text, watermark, lowres, multiple objects, "
       "frame, border, vignette, star, snow")

POS_TPL = ("16-bit pixel art game sprite of {subject}, chunky crisp pixels, limited palette, "
           "clean hard edges, isolated on plain flat white background, centered, "
           "no shadow, no ground, single object, game asset")


def build_wf(seed, pos, prefix, neg=NEG):
    n = {}
    n["1"] = {"class_type": "CheckpointLoaderSimple",
              "inputs": {"ckpt_name": "sd_xl_base_1.0.safetensors"}}
    n["2"] = {"class_type": "LoraLoader",
              "inputs": {"model": ["1", 0], "clip": ["1", 1],
                         "lora_name": "pixel-art-xl.safetensors",
                         "strength_model": 1.0, "strength_clip": 1.0}}
    n["3"] = {"class_type": "CLIPTextEncode", "inputs": {"text": pos, "clip": ["2", 1]}}
    n["4"] = {"class_type": "CLIPTextEncode", "inputs": {"text": neg, "clip": ["2", 1]}}
    n["5"] = {"class_type": "EmptyLatentImage",
              "inputs": {"width": 1024, "height": 1024, "batch_size": 1}}
    n["6"] = {"class_type": "KSampler",
              "inputs": {"model": ["2", 0], "positive": ["3", 0], "negative": ["4", 0],
                         "latent_image": ["5", 0], "seed": seed, "steps": 32, "cfg": 7.0,
                         "sampler_name": "euler_ancestral", "scheduler": "normal",
                         "denoise": 1.0}}
    n["7"] = {"class_type": "VAEDecode", "inputs": {"samples": ["6", 0], "vae": ["1", 2]}}
    n["8"] = {"class_type": "SaveImage",
              "inputs": {"images": ["7", 0], "filename_prefix": prefix}}
    return n


def submit(jsn):
    data = json.dumps({"prompt": jsn, "client_id": str(uuid.uuid4())}).encode()
    req = urllib.request.Request(SERVER + "/prompt", data=data,
                                 headers={"Content-Type": "application/json"})
    return json.loads(urllib.request.urlopen(req, timeout=60).read())["prompt_id"]


def wait(pid, timeout=300):
    t0 = time.time()
    while time.time() - t0 < timeout:
        h = json.loads(urllib.request.urlopen(SERVER + "/history/" + pid, timeout=30).read())
        if pid in h:
            st = h[pid].get("status", {})
            if st.get("completed"):
                return h[pid]
            if st.get("status_str") == "error":
                raise RuntimeError(json.dumps(st)[:600])
        time.sleep(1.0)
    raise TimeoutError(pid)


def _flood_flat(a, bgmask, gmax=3.0):
    """从画布边框出发，沿“几乎没有边缘”的像素漫水——专治主体底部那片平滑的灰色投影。
    主体轮廓是硬边（梯度大），漫水进不去，所以不会吃掉主体。"""
    lum = 0.299 * a[..., 0] + 0.587 * a[..., 1] + 0.114 * a[..., 2]
    lum_s = ndimage.gaussian_filter(lum, 1.0)
    gx = ndimage.sobel(lum_s, axis=1)
    gy = ndimage.sobel(lum_s, axis=0)
    gm = np.hypot(gx, gy) / 8.0
    seed = np.zeros_like(bgmask)
    seed[0, :] = seed[-1, :] = seed[:, 0] = seed[:, -1] = True
    allowed = (gm < gmax) | bgmask
    return bgmask | ndimage.binary_propagation(seed, mask=allowed)


def key_out(path, T1=44, shadow_kill=False, erode=1, hole_max=3000, despill=True,
            flat_kill=False, flat_gmax=3.0, light_shadow=False, flat_shadow=False):
    """四角取背景色 → 只删与画布边框连通的背景 → 填掉内部小白点（高光被误删的元凶）
    → 可选剔除低饱和灰投影 → 腐蚀 1px 去掉白底混色边 → 裁 bbox。"""
    img = Image.open(path).convert("RGB")
    a = np.asarray(img).astype(np.float32)
    h, w, _ = a.shape
    k = 6
    corners = np.concatenate([a[0:k, 0:k].reshape(-1, 3), a[0:k, w - k:].reshape(-1, 3),
                              a[h - k:, 0:k].reshape(-1, 3), a[h - k:, w - k:].reshape(-1, 3)])
    bg = np.median(corners, axis=0)
    d = np.sqrt(((a - bg) ** 2).sum(axis=2))

    f = a / 255.0
    mx = f.max(axis=2); mn = f.min(axis=2)
    s = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1e-6), 0)
    v = mx

    # 背景候选：与四角色接近，或“近白且低饱和”（吃掉浅灰投影）
    seed = (d < T1) | ((s < 0.12) & (v > 0.84))
    lab, _ = ndimage.label(seed)
    edge_labels = set(lab[0, :]) | set(lab[-1, :]) | set(lab[:, 0]) | set(lab[:, -1])
    edge_labels.discard(0)
    bgmask = np.isin(lab, list(edge_labels))

    # 平涂阴影：局部标准差极低 + 低饱和中灰，且明显比主体更亮（投影总比主体浅）。
    # 逐轮剥：每轮只删“与已判定背景相邻”的平涂块，直到不再变化。
    if flat_shadow:
        lum = 0.299 * a[..., 0] + 0.587 * a[..., 1] + 0.114 * a[..., 2]
        m1 = ndimage.uniform_filter(lum, 5)
        m2 = ndimage.uniform_filter(lum * lum, 5)
        std = np.sqrt(np.maximum(m2 - m1 * m1, 0))
        cand = (std < 2.2) & (s < 0.09) & (v > 0.5) & (v < 0.90)
        med_v = float(np.median(v[~bgmask])) if (~bgmask).any() else 1.0
        bright = cand & (v > med_v + 0.12)
        if int(bright.sum()) > 300:
            col = np.median(a[bright], axis=0)
            dd = np.sqrt(((a - col) ** 2).sum(axis=2))
            bgmask = bgmask | ((dd < 12) & (s < 0.12))

    # 被主体包围的近背景色小块：面积小的是被误删的内部高光，填回主体
    l2, n2 = ndimage.label(bgmask)
    if n2:
        sizes = ndimage.sum(bgmask, l2, range(1, n2 + 1))
        edge2 = set(l2[0, :]) | set(l2[-1, :]) | set(l2[:, 0]) | set(l2[:, -1])
        for i in range(1, n2 + 1):
            if i not in edge2 and sizes[i - 1] < hole_max:
                bgmask[l2 == i] = False

    if light_shadow:
        # 只沿“很亮且低饱和”的灰色扩散，专吃主体下方那片浅灰接触阴影；
        # 主体本身是灰色但通常更暗（v<0.74），所以不会被吃掉。
        light = (s < 0.12) & (v > 0.74)
        bgmask = ndimage.binary_propagation(bgmask, mask=(light | bgmask))

    if shadow_kill:
        shadow = (s < 0.14) & (v > 0.28) & (v < 0.93)
        bgmask = ndimage.binary_propagation(bgmask, mask=(shadow | bgmask))

    obj = ~bgmask
    op, m = ndimage.label(obj)
    if m:
        sizes = ndimage.sum(obj, op, range(1, m + 1))
        small = [i + 1 for i, x in enumerate(sizes) if x < 80]
        if small:
            obj = obj & ~np.isin(op, small)
    if flat_kill:
        obj = ~_flood_flat(a, ~obj, gmax=flat_gmax)
    if erode > 0:
        obj = ndimage.binary_erosion(obj, iterations=erode)

    # 去白边：把轮廓最外 2px 的颜色换成最近的内层像素颜色（消除白底混色光晕）
    inner = ndimage.binary_erosion(obj, iterations=2)
    rgb = np.asarray(img).copy()
    if inner.any() and despill:
        idx = ndimage.distance_transform_edt(~inner, return_distances=False, return_indices=True)
        near = np.asarray(img)[idx[0], idx[1]]
        rim = obj & ~inner
        rgb[rim] = near[rim]

    alpha = np.where(obj, 255, 0).astype(np.uint8)
    out = Image.fromarray(np.dstack([rgb, alpha]), "RGBA")
    bb = out.getbbox()
    return (out.crop(bb) if bb else out), bg


def key_out2(path, T1=44, vlo=0.62, slo=0.15, hole_max=3000, erode=1, despill=True,
             shadow_grow=True, grow_slo=0.13, grow_vlo=0.32, grow_dmax=210.0, drop_max=0.30):
    """去背 v3（当前默认）：边框条带定背景 → 只删“与画布边框连通”的区域
    → 【测地补吃暗一档的灰影】→ 补回被包围的内部亮块 → 只保留最大连通域
    → fill_holes → despill → 裁 bbox。

    与旧版 key_out 的关键区别：
      * 背景色取整圈边框条带的中位色（不是只取四角），对脏角/渐变更稳；
      * 可漫水像素 = 近背景色 ∪ “低饱和且较亮”（阴影就活在这一带）；
        主体被暗轮廓围住，漫水进不去，所以不会像 shadow_kill 那样啃主体；
      * 最后 binary_fill_holes 兜底：凡是被主体包围的区域一律补回，内部高光永不挖洞；
      * 只保留最大连通域，多物体出图直接丢弃。
      * shadow_grow（v3 新增）：真实投影像素实测 v≈0.50~0.62，比 vlo 暗一档，
        单靠阈值必然漏掉，尤其长在根须/细缝这种高频结构旁。改为“测地重建”——
        从已判定的背景出发，沿“灰色像素(s<0.13, v>0.32, 距背景<210)”连通生长，
        把围住主体外圈的那层灰影一并吃掉；再配合 drop_max 守卫：若主体面积因此
        掉超过 30%（说明主体本身就是浅灰），整张回退到不加这一步的结果。
    """
    img = Image.open(path).convert("RGB")
    a = np.asarray(img).astype(np.float32)
    h, w, _ = a.shape
    k = 10
    bg = np.median(np.concatenate([a[:k].reshape(-1, 3), a[-k:].reshape(-1, 3),
                                   a[:, :k].reshape(-1, 3), a[:, -k:].reshape(-1, 3)]), axis=0)
    d = np.sqrt(((a - bg) ** 2).sum(axis=2))

    f = a / 255.0
    mx = f.max(axis=2)
    mn = f.min(axis=2)
    s = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1e-6), 0.0)
    v = mx

    seed = (d < T1) | ((s < slo) & (v > vlo))
    lab, n = ndimage.label(seed, structure=np.ones((3, 3), bool))
    border = set(lab[0, :]) | set(lab[-1, :]) | set(lab[:, 0]) | set(lab[:, -1])
    border.discard(0)
    bgmask = np.isin(lab, list(border))

    # —— v3：测地补吃“比背景暗一档的灰影”（投影实测 v≈0.50~0.62，阈值法必漏）——
    if shadow_grow:
        allowed = (s < grow_slo) & (v > grow_vlo) & (d < grow_dmax)
        lab_g, _ = ndimage.label(allowed | bgmask, structure=np.ones((3, 3), bool))
        hit = np.unique(lab_g[bgmask])
        hit = hit[hit != 0]
        bgmask2 = bgmask | np.isin(lab_g, list(hit))
        o_base = float((~bgmask).sum())
        o_new = float((~bgmask2).sum())
        if o_base > 0 and (1.0 - o_new / o_base) <= drop_max:
            bgmask = bgmask2

    l2, n2 = ndimage.label(bgmask, structure=np.ones((3, 3), bool))
    edge2 = set(l2[0, :]) | set(l2[-1, :]) | set(l2[:, 0]) | set(l2[:, -1])
    edge2.discard(0)
    for i in range(1, n2 + 1):
        if i not in edge2 and int((l2 == i).sum()) < hole_max:
            bgmask[l2 == i] = False

    obj = ~bgmask
    op, m = ndimage.label(obj, structure=np.ones((3, 3), bool))
    if m > 1:
        sizes = ndimage.sum(obj, op, range(1, m + 1))
        obj = op == (int(np.argmax(sizes)) + 1)
    obj = ndimage.binary_fill_holes(obj)
    if erode > 0:
        obj = ndimage.binary_erosion(obj, iterations=erode)

    rgb = np.asarray(img).copy()
    if despill:
        inner = ndimage.binary_erosion(obj, iterations=2)
        if inner.any():
            idx = ndimage.distance_transform_edt(~inner, return_distances=False,
                                                 return_indices=True)
            near = np.asarray(img)[idx[0], idx[1]]
            rgb[obj & ~inner] = near[obj & ~inner]

    alpha = np.where(obj, 255, 0).astype(np.uint8)
    out = Image.fromarray(np.dstack([rgb, alpha]), "RGBA")
    bb = out.getbbox()
    return (out.crop(bb) if bb else out), bg


def fit_canvas(im, size, pad=2):
    w, h = im.size
    box = size - pad * 2
    sc = min(box / w, box / h)
    nw, nh = max(1, round(w * sc)), max(1, round(h * sc))
    r = im.resize((nw, nh), Image.BOX)
    c = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    c.paste(r, ((size - nw) // 2, (size - nh) // 2), r)
    return c


def hard_alpha(im, thr=110):
    a = np.asarray(im).copy()
    a[:, :, 3] = np.where(a[:, :, 3] >= thr, 255, 0).astype(np.uint8)
    return Image.fromarray(a, "RGBA")


def quantize(im, colors):
    a = np.asarray(im)
    q = Image.fromarray(a[:, :, :3], "RGB").quantize(
        colors=colors, method=Image.MEDIANCUT, dither=Image.NONE).convert("RGB")
    return Image.fromarray(np.dstack([np.asarray(q), a[:, :, 3]]).astype(np.uint8), "RGBA")


def build(src, outprefix, sizes, pad=2):
    native = Image.open(src).convert("RGBA")
    paths = []
    base = native
    for size in sizes:
        im = fit_canvas(base, size, pad)
        im = hard_alpha(im, 110)
        im = quantize(im, 32 if size >= 256 else (24 if size >= 128 else 16))
        p = os.path.join(DESK, "%s_%d.png" % (outprefix, size))
        im.save(p)
        paths.append(p)
        base = im
    return paths


def sheet(items, out, cell=320):
    n = len(items)
    yy, xx = np.mgrid[0:cell, 0:cell * n]
    m = ((yy // 16) + (xx // 16)) % 2
    chk = np.where(m == 0, 190, 226).astype(np.uint8)
    sh = Image.fromarray(np.dstack([chk] * 3), "RGB")
    for i, p in enumerate(items):
        im = Image.open(p).convert("RGBA")
        im.thumbnail((cell - 24, cell - 24), Image.NEAREST)
        sh.paste(im, (i * cell + (cell - im.width) // 2, (cell - im.height) // 2), im)
    sh.save(out)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--subject", required=True)
    ap.add_argument("--name", required=True)
    ap.add_argument("--count", type=int, default=4)
    ap.add_argument("--sizes", default="256,128,64")
    ap.add_argument("--seed", type=int, default=1000)
    ap.add_argument("--pos", default="", help="整段正向提示词，覆盖默认模板")
    ap.add_argument("--extra-neg", default="", help="追加负向词")
    ap.add_argument("--shadow-kill", action="store_true", help="额外剔除低饱和灰色投影（主体本身是灰色时不要开）")
    ap.add_argument("--flat-shadow", action="store_true",
                    help="剔除底部平涂接触阴影（深色主体有效；浅色/白色主体可能误伤）")
    ap.add_argument("--legacy", action="store_true", help="用旧的 key_out 去背（默认走 key_out2）")
    ap.add_argument("--vlo", type=float, default=0.62,
                    help="key_out2：阴影/背景漫水的亮度下限，越大越保守（默认 0.62）")
    ap.add_argument("--no-grow", action="store_true",
                    help="关掉 v3 的测地补吃（灰影会留在主体外圈）")
    ap.add_argument("--drop-max", type=float, default=0.30,
                    help="v3 守卫：主体面积掉超过该比例就回退（默认 0.30）")
    args = ap.parse_args()
    sizes = [int(x) for x in args.sizes.split(",")]
    os.makedirs(RAW, exist_ok=True)
    pos = args.pos if args.pos else POS_TPL.format(subject=args.subject)
    neg = NEG + (", " + args.extra_neg if args.extra_neg else "")

    firsts = []
    for i in range(args.count):
        sd = args.seed + i * 13
        pid = submit(build_wf(sd, pos, "raw/%s_c%d" % (args.name, i), neg))
        h = wait(pid)
        node = list(h["outputs"].keys())[0]
        f = h["outputs"][node]["images"][0]
        orig = os.path.join(OUTDIR, f.get("subfolder", ""), f["filename"])
        keep = os.path.join(RAW, "%s_c%d_orig.png" % (args.name, i))
        Image.open(orig).save(keep)
        if args.legacy:
            crop, bg = key_out(orig, shadow_kill=args.shadow_kill, flat_shadow=args.flat_shadow)
        else:
            crop, bg = key_out2(orig, vlo=args.vlo, shadow_grow=not args.no_grow,
                                drop_max=args.drop_max)
        cp = os.path.join(RAW, "%s_c%d_cut.png" % (args.name, i))
        crop.save(cp)
        paths = build(cp, "%s_c%d" % (args.name, i), sizes)
        print("cand %d seed %d size %s -> %s" % (i, sd, crop.size,
              os.path.basename([p for p in paths if ("_%d" % sizes[min(1, len(sizes) - 1)]) in p][0])))
        firsts.append([p for p in paths if ("_%d" % sizes[min(1, len(sizes) - 1)]) in p][0])

    sp = sheet(firsts, os.path.join(RAW, "_sheet_%s.png" % args.name))
    print("sheet:", sp)
    for p in firsts:
        print("  ", p)


if __name__ == "__main__":
    main()


# ============================================================================
# 去背 v4：自动选参 + 细结构（根须/网状）清理
#   * 保留 v3 的“测地补吃”，但不再固定一套参数，而是跑 4 档从保守到激进，
#     用两道守卫（主体面积跌幅、彩色像素流失率）筛掉会啃主体的档，取“吃掉阴影最多”的一档；
#   * 新增 peel：从透明区往里啃一圈“低饱和且不太暗”的像素，专治根须缝隙里的小灰斑；
#     peel 有独立守卫（改动 >6% 主体面积就整步丢弃），所以灰石头不会被啃穿；
#   * 返回 meta，便于上层软件展示“用了哪档、掉了多少”。
# ============================================================================

_V4_CFGS = [
    # (名字, T1, vlo, grow_vlo, grow_dmax)   从保守 → 激进
    ("conservative", 44.0, 0.66, 0.55, 160.0),
    ("standard", 44.0, 0.62, 0.45, 185.0),
    ("strong", 44.0, 0.62, 0.32, 210.0),
    ("aggressive", 44.0, 0.58, 0.24, 240.0),
]


def _v4_fields(path):
    img = Image.open(path).convert("RGB")
    a = np.asarray(img).astype(np.float32)
    k = 10
    bg = np.median(np.concatenate([a[:k].reshape(-1, 3), a[-k:].reshape(-1, 3),
                                   a[:, :k].reshape(-1, 3), a[:, -k:].reshape(-1, 3)]), axis=0)
    d = np.sqrt(((a - bg) ** 2).sum(axis=2))
    f = a / 255.0
    mx = f.max(axis=2)
    mn = f.min(axis=2)
    s = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1e-6), 0.0)
    return img, a, bg, d, s, mx


def _v4_bgmask(d, s, v, T1=44.0, vlo=0.62, slo=0.15):
    seed = (d < T1) | ((s < slo) & (v > vlo))
    lab, _ = ndimage.label(seed, structure=np.ones((3, 3), bool))
    border = set(lab[0, :]) | set(lab[-1, :]) | set(lab[:, 0]) | set(lab[:, -1])
    border.discard(0)
    return np.isin(lab, list(border))


def _v4_grow(bgmask, d, s, v, slo2, vlo2, dmax):
    allowed = (s < slo2) & (v > vlo2) & (d < dmax)
    lab, _ = ndimage.label(allowed | bgmask, structure=np.ones((3, 3), bool))
    hit = np.unique(lab[bgmask])
    hit = hit[hit != 0]
    grown = np.isin(lab, list(hit))
    return grown, (grown & ~bgmask)


def _v4_largest(obj):
    lab, n = ndimage.label(obj, structure=np.ones((3, 3), bool))
    if n > 1:
        sz = ndimage.sum(obj, lab, range(1, n + 1))
        obj = lab == (int(np.argmax(sz)) + 1)
    return obj


def _v4_peel(obj, s, v, slo=0.14, vlo=0.35):
    """从透明区往里啃一圈“低饱和且不太暗”的像素：清掉根须缝隙里的碎灰斑。"""
    outside = ~obj
    cand = outside | ((s < slo) & (v > vlo))
    lab, _ = ndimage.label(cand, structure=np.ones((3, 3), bool))
    hit = np.unique(lab[outside])
    hit = hit[hit != 0]
    reach = np.isin(lab, list(hit))
    return obj & ~reach


def key_out3(path, mode="auto", peel=True, peel_max=0.06, drop_max=0.30,
             colored_loss_max=0.02, erode=1, despill=True, info=False):
    """自动档去背（v4）。返回 (裁好 bbox 的 RGBA, meta) ；info=False 时第二项为背景色。"""
    img, a, bg, d, s, v = _v4_fields(path)
    base_bg = _v4_bgmask(d, s, v, 44.0, 0.62)
    base_obj = _v4_largest(~base_bg)
    base_area = max(int(base_obj.sum()), 1)
    colored = s > 0.25
    colored_n = max(int(colored.sum()), 1)

    if mode != "auto":
        cfgs = [c for c in _V4_CFGS if c[0] == mode] or _V4_CFGS[1:2]
    else:
        cfgs = _V4_CFGS

    best = None
    for name, t1, vlo_, gvlo, gdmax in cfgs:
        bg1 = _v4_bgmask(d, s, v, t1, vlo_)
        grown, added = _v4_grow(bg1, d, s, v, 0.13, gvlo, gdmax)
        o = _v4_largest(~grown)
        drop = 1.0 - o.sum() / base_area
        clost = float((colored & grown).sum()) / colored_n
        ok = (drop <= drop_max) and (clost <= colored_loss_max)
        gain = int(added.sum())
        if ok and (best is None or gain > best["gain"]):
            best = dict(name=name, obj=o, gain=gain, drop=drop, clost=clost)
    if best is None:
        best = dict(name="conservative", obj=base_obj, gain=0, drop=0.0, clost=0.0)

    obj = best["obj"]
    peeled = 0.0
    if peel:
        o2 = _v4_peel(obj, s, v)
        frac = 1.0 - o2.sum() / max(int(obj.sum()), 1)
        if 0 < frac <= peel_max:
            obj = o2
            peeled = frac

    obj = ndimage.binary_fill_holes(obj)
    if erode:
        obj = ndimage.binary_erosion(obj, iterations=erode)

    rgb = np.asarray(img).copy()
    if despill:
        inner = ndimage.binary_erosion(obj, iterations=2)
        if inner.any():
            idx = ndimage.distance_transform_edt(~inner, return_distances=False,
                                                 return_indices=True)
            near = np.asarray(img)[idx[0], idx[1]]
            rgb[obj & ~inner] = near[obj & ~inner]

    alpha = np.where(obj, 255, 0).astype(np.uint8)
    out = Image.fromarray(np.dstack([rgb, alpha]), "RGBA")
    bb = out.getbbox()
    crop = out.crop(bb) if bb else out
    meta = dict(mode=best["name"], shadow_gain=best["gain"], area_drop=round(best["drop"], 4),
                colored_loss=round(best["clost"], 4), peeled=round(peeled, 4),
                w=crop.size[0], h=crop.size[1],
                alpha_pct=round(100.0 * float((np.asarray(crop)[:, :, 3] == 0).mean()), 2))
    return (crop, meta) if info else (crop, bg)
