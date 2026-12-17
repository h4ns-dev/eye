"""
eye眼 · Android 图标生成

为什么要有这个脚本
──────────────────
Flutter 模板自带的 `ic_launcher.png` 是那个蓝色的 Flutter logo，
装到手机上桌面显示的就是它 —— 跟我们这个软件毫无关系。

图标本身是纯几何图形（圆底 + 一只眼睛），用 Pillow 画出来就够了，
不需要拉设计稿。尺寸也是固定的那六档，改一次生成一次。

生成两套
────────
1. **传统图标** `mipmap-*/ic_launcher.png`
   圆形蓝底 + 白色眼睛，给 Android 8.0 以下的设备用。

2. **自适应图标** `mipmap-*/ic_launcher_foreground.png` + `mipmap-anydpi-v26/`
   透明底 + 白色眼睛，给 Android 8.0 及以上用。系统会按各家启动器的
   形状（圆的、方的、水滴的）自己裁切，并且会「视差」移动前景 ——
   所以前景必须画在中间约 61% 的安全区里，画满了会被裁掉。

   不做这一套的话，Android 8+ 会把传统图标缩小塞进一个白底圆圈里，
   看着又小又脏。

配色
────
取 `lib/theme/app_colors.dart` 里的 primary（#1D69B4），跟全屏提醒那层
底色是同一个蓝 —— 桌面图标、通知、全屏提醒，视觉上是一套东西。

用法
────
    python D:\\dev\\make_android_icons.py
"""

from __future__ import annotations

import os

from PIL import Image, ImageDraw

# ── 配色（与 lib/theme/app_colors.dart 的 primary / scrim 保持一致）──
BLUE = (29, 105, 180, 255)   # #1D69B4
WHITE = (255, 255, 255, 255)

# ── 项目里 Android 资源的根目录 ──
RES = r"D:\dev\eye\android\app\src\main\res"

# ── 各密度对应的尺寸 ──
# 传统图标按 48dp 的倍数；自适应前景按 108dp 的倍数
DENSITIES = [
    ("mdpi", 48, 108),
    ("hdpi", 72, 162),
    ("xhdpi", 96, 216),
    ("xxhdpi", 144, 324),
    ("xxxhdpi", 192, 432),
]


def quad_bezier(p0, p1, p2, steps: int = 96):
    """二次贝塞尔曲线取样 —— 用来画眼睛上下那两道弧。"""
    pts = []
    for i in range(steps + 1):
        t = i / steps
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t**2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t**2 * p2[1]
        pts.append((x, y))
    return pts


def draw_eye(img: Image.Image, width_ratio: float) -> None:
    """
    在 img 正中央画一只眼睛，宽度占画布的比例为 width_ratio。

    形状：上下两道二次贝塞尔弧交汇成**杏仁形**（眼形），
    中间一个蓝色瞳孔 + 一点白色高光。

    用杏仁形而不是椭圆，是因为椭圆看着像个药丸 ——
    在 48px 这种小尺寸上，「眼睛」和「胶囊」的区别一眼就看得出来。
    """
    size = img.width
    d = ImageDraw.Draw(img)

    cx = cy = size / 2.0
    a = size * width_ratio / 2.0     # 半宽
    b = a * 0.52                     # 半高

    # 上弧：(-a, 0) → (0, -1.9b) → (a, 0)
    upper = quad_bezier((cx - a, cy), (cx, cy - b * 1.9), (cx + a, cy))
    # 下弧：反过来走一遍，闭合成一个多边形
    lower = quad_bezier((cx + a, cy), (cx, cy + b * 1.9), (cx - a, cy))
    d.polygon(upper + lower, fill=WHITE)

    # 瞳孔
    pr = a * 0.40
    d.ellipse([cx - pr, cy - pr, cx + pr, cy + pr], fill=BLUE)

    # 高光 —— 一小点白，让眼睛「活」过来
    hr = pr * 0.34
    hx = cx - pr * 0.34
    hy = cy - pr * 0.34
    d.ellipse([hx - hr, hy - hr, hx + hr, hy + hr], fill=WHITE)


def make_legacy(size: int) -> Image.Image:
    """传统图标：一整块圆底 + 眼睛。"""
    # 4 倍超采样再缩下去，边缘才不会有锯齿
    ss = 4
    img = Image.new("RGBA", (size * ss, size * ss), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse([0, 0, size * ss - 1, size * ss - 1], fill=BLUE)

    draw_eye(img, width_ratio=0.62)
    return img.resize((size, size), Image.LANCZOS)


def make_foreground(size: int) -> Image.Image:
    """
    自适应图标的前景：透明底 + 眼睛。

    眼睛只占 50% —— 见文件头的说明，系统会视差移动前景，
    画到 61% 以外就有被裁掉的风险。
    """
    ss = 4
    img = Image.new("RGBA", (size * ss, size * ss), (0, 0, 0, 0))
    draw_eye(img, width_ratio=0.50)
    return img.resize((size, size), Image.LANCZOS)


def main() -> None:
    written = []

    for name, legacy, fg in DENSITIES:
        folder = os.path.join(RES, f"mipmap-{name}")
        os.makedirs(folder, exist_ok=True)

        legacy_path = os.path.join(folder, "ic_launcher.png")
        make_legacy(legacy).save(legacy_path, "PNG")
        written.append(legacy_path)

        fg_path = os.path.join(folder, "ic_launcher_foreground.png")
        make_foreground(fg).save(fg_path, "PNG")
        written.append(fg_path)

    for p in written:
        print(f"  {os.path.relpath(p, RES)}  {os.path.getsize(p)} B")
    print(f"\n共生成 {len(written)} 个 PNG")


if __name__ == "__main__":
    main()
