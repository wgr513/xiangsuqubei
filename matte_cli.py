# -*- coding: utf-8 -*-
"""像素去背命令行后端（给桌面 GUI 调用）。

用法：
  python matte_cli.py --out "C:\\...\\导出" --sizes 256,128,64 --mode auto a.png b.png

输出（stdout，纯 ASCII，避免 Windows 控制台编码问题）：
  PROG <i> <n>          正在处理第 i/n 张
  OK <i> <stem> <mode>  单张完成（stem 也会被 GUI 忽略，仅调试用）
  ERR <i> <code>        单张失败
  DONE <n> <outdir>     全部完成
结果明细写到 <out>/_去背报告.json（UTF-8）。
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PIL import Image  # noqa: E402

from make_sprite import fit_canvas, hard_alpha, key_out3, quantize  # noqa: E402

IMG_EXT = (".png", ".jpg", ".jpeg", ".webp", ".bmp")


def uniq_path(outdir, stem, size, used):
    base = "%s_%d" % (stem, size) if size else stem
    cand = base
    i = 2
    while cand.lower() in used:
        cand = "%s-%d" % (base, i)
        i += 1
    used.add(cand.lower())
    return os.path.join(outdir, cand + ".png")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--sizes", default="256,128,64")
    ap.add_argument("--mode", default="auto",
                    choices=["auto", "conservative", "standard", "strong", "aggressive"])
    ap.add_argument("--native", action="store_true", help="同时导出未缩放的原尺寸透明图")
    ap.add_argument("--keep-orig", action="store_true", help="把原图也复制一份到输出目录")
    ap.add_argument("files", nargs="+")
    args = ap.parse_args()

    sizes = [int(x) for x in args.sizes.split(",") if x.strip()]
    os.makedirs(args.out, exist_ok=True)
    used = set()
    report = []
    n = len(args.files)
    t_all = time.time()

    for i, src in enumerate(args.files, 1):
        sys.stdout.write("PROG %d %d\n" % (i, n))
        sys.stdout.flush()
        try:
            t0 = time.time()
            crop, meta = key_out3(src, mode=args.mode, info=True)
            stem = os.path.splitext(os.path.basename(src))[0]
            outs = []
            if args.native:
                p = uniq_path(args.out, stem, 0, used)
                crop.save(p)
                outs.append(p)
            base = crop
            for size in sizes:
                im = fit_canvas(base, size, 2)
                im = hard_alpha(im, 110)
                im = quantize(im, 32 if size >= 256 else (24 if size >= 128 else 16))
                p = uniq_path(args.out, stem, size, used)
                im.save(p)
                outs.append(p)
                base = im
            if args.keep_orig:
                ext = os.path.splitext(src)[1].lower()
                dp = uniq_path(args.out, stem + "_原图", 0, used)
                Image.open(src).save(dp[:-4] + ext)
            meta.update(src=src, outs=outs, ms=int((time.time() - t0) * 1000))
            report.append(meta)
            sys.stdout.write("OK %d %s %s\n" % (i, stem[:24].encode("ascii", "replace").decode(), meta["mode"]))
        except Exception as e:  # noqa: BLE001
            report.append(dict(src=src, error="%s: %s" % (type(e).__name__, e)))
            sys.stdout.write("ERR %d %s\n" % (i, type(e).__name__))
        sys.stdout.flush()

    rp = os.path.join(args.out, "_去背报告.json")
    try:
        with open(rp, "w", encoding="utf-8") as f:
            json.dump(dict(seconds=round(time.time() - t_all, 2), items=report),
                      f, ensure_ascii=False, indent=2)
    except Exception:  # noqa: BLE001
        pass
    sys.stdout.write("DONE %d %s\n" % (n, "ok"))


if __name__ == "__main__":
    main()
