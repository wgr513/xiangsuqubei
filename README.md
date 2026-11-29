# 像素去背 · Pixel Matte

把 AI 生成的白底/纯色底像素图，一键抠成**带硬边、限色、多尺寸**的透明 PNG，直接丢进游戏引擎里用。

Windows 桌面小工具：**PowerShell + WinForms 界面**（拖拽、可换背景主题），**Python + numpy/scipy 后端**（去背算法）。

![界面](docs/preview.png)

## 为什么不用现成的抠图

普通抠图工具（rembg / PS 魔棒）给的是**软边 alpha + 上千种颜色**，像素图缩放后会糊、会出现半透明毛边、颜色也会变脏。

这个工具专门针对像素图：

- **四角取背景色 → 测地重建**吃背景，只从画布边缘沿低饱和浅色区域生长，主体被暗轮廓围住进不去
- **防漏吃白衣服**：与背景色距离不足的像素一律保留（白 T 恤不会因为背景是白的被吃掉）
- **只留连通主体**，去掉碎点、脚边灰投影
- **alpha 硬化为 0/255**，没有半透明毛边
- **调色板量化** 32/24/16 色
- 自动出 256/128/64 三档，正方形画布居中，方便做精灵

## 算法

`make_sprite.py` 里的 `key_out3(path, mode='auto')`，四档强度自动选优：

| 档位 | 背景色容差 T1 | 亮度阈值 vlo | 生长阈值 vlo2 | 生长距离 dmax |
|---|---|---|---|---|
| conservative | 44 | 0.66 | 0.55 | 160 |
| standard | 44 | 0.62 | 0.45 | 185 |
| strong | 44 | 0.62 | 0.32 | 210 |
| aggressive | 44 | 0.58 | 0.24 | 240 |

每档算「吃掉的阴影像素数」和「主体面积跌幅 / 彩色像素流失」，两道守卫（面积跌幅 >30%、彩色流失 >2% 判为误吃）都过才参选，取吃掉阴影最多的一档。所以浅色主体会自动退回保守档，不会被啃出洞。

单张 1024×1024 约 **0.18 秒**。

## 运行要求

- Windows 10/11
- PowerShell 5.1（系统自带）
- Python 3.10+，装三个包：

```bash
pip install -r requirements.txt
```

## 用法

### 界面

双击 `launcher.vbs`（无黑窗），或：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File app.ps1
```

1. 把图片或整个文件夹拖进窗口
2. 选尺寸（256/128/64/原尺寸）、强度（默认「自动」）
3. 点「开始去背」
4. 输出目录会生成 `<原名>_256.png` 等文件 + `_去背报告.json`

左下角四个小图可以换界面背景（木屋 / 夕阳 / 卧室 / 灯林），选择记在 `settings.json`。

### 命令行

```bash
python matte_cli.py --out "D:\out" --sizes 256,128,64 --mode auto a.png b.png
```

- `--mode auto|conservative|standard|strong|aggressive`
- `--native` 同时导出原尺寸透明图
- `--keep-orig` 把原图一起复制过去

stdout 是纯 ASCII 的进度协议（`PROG/OK/ERR/DONE`），方便被别的程序调用。

### 做成桌面快捷方式

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1
```

会在桌面创建「像素去背」快捷方式（用 `wscript` 启动，不弹控制台）。

## 已知边界

- **浅灰主体 + 白底 + 灰投影同色**时，纯靠颜色无法完全分离，会残留一点投影（可用 `--mode conservative` 减少误伤）
- 背景必须是**相对干净的纯色/渐变**，实景照片不合适
- 输出是像素风，不适合需要软边的写实合成

## 目录

```
app.ps1            WinForms 界面
launcher.vbs       无黑窗启动器
matte_cli.py       命令行后端（被界面调用）
make_sprite.py     去背 + 像素化算法
assets/            界面背景图（ComfyUI + pixel-art LoRA 生成）
docs/              使用说明
install.ps1        创建桌面快捷方式
```

## License

MIT
