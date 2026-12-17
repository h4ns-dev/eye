# -*- coding: utf-8 -*-
"""把生成的图标 PNG 处理成 Windows 能用的多尺寸 .ico

要解决三个问题：
  1. 圆角方形**四周的白底**必须变透明 —— 否则在深色任务栏 / 深色桌面上
     会露出四个白角，非常显眼
  2. 右下角有一处生成水印，要确认它是不是被一起清掉了
  3. 输出多尺寸（256 到 16），Windows 会按显示场景自己挑合适的那个

用法：
    python make_icon.py            处理并写入 windows/runner/resources/app_icon.ico
    python make_icon.py --check    只处理 + 输出预览图，不动项目里的图标
"""

import os
import shutil
import sys

from PIL import Image, ImageDraw

SRC = (
    r"D:\dev\eye-icon"
    r"\极简应用程序图标设计_圆角方形背景_深蓝到亮蓝的柔和渐变_从_2026-09-15T04-58-18.png"
)
ICON_DIR = r"D:\dev\eye-icon"
DEST_ICO = r"D:\dev\eye\windows\runner\resources\app_icon.ico"
PREVIEW = os.path.join(ICON_DIR, "_preview_transparent.png")

# Windows 会从这几个尺寸里按需取用
SIZES = [256, 128, 64, 48, 32, 24, 16]


def cut_corners_transparent(im, thresh=40):
    """从四个角灌水，把白底变成透明。

    为什么用灌水而不是「把所有白色变透明」：
    图标内部也有很多白色（眼睛本身），一刀切会把眼睛也挖空。
    灌水只吃掉与角落相连通的白色区域，正好是圆角外那一圈。
    """
    w, h = im.size
    for corner in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]:
        ImageDraw.floodfill(im, corner, (0, 0, 0, 0), thresh=thresh)
    return im


def report_corner(im, box=(780, 780, 1024, 1024), label="右下角"):
    """统计某区域内还剩下多少不透明像素 —— 用来确认水印有没有清掉"""
    region = im.crop(box)
    px = region.load()
    rw, rh = region.size
    opaque = 0
    bright = 0
    for y in range(rh):
        for x in range(rw):
            r, g, b, a = px[x, y]
            if a > 40:
                opaque += 1
                # 偏灰白的像素 —— 水印就是这种
                if r > 150 and g > 150 and b > 150 and abs(r - b) < 30:
                    bright += 1
    print(f"  {label}：区域 {rw}x{rh}，不透明 {opaque} 像素，其中灰白 {bright} 像素")
    return opaque, bright


def find_watermark(im, box, dx=40, thresh=30):
    """在 box 区域里找出「水印」像素。

    原理：这一带背景是平滑渐变，同一个 y 上左右相差 40 像素的颜色几乎一样。
    水印是叠上去的白色细笔画，会让这些像素明显偏亮 —— 差异大的就是它。

    ⚠️ 必须要求像素**完全不透明**（alpha 255）：圆角边缘那圈抗锯齿像素
    半透明、颜色跳变大，不排除的话会被误判成水印，进而把整个区域框都撑大。
    """
    px = im.load()
    x0, y0, x1, y1 = box
    hits = []
    for y in range(y0, y1):
        for x in range(x0, x1):
            r, g, b, a = px[x, y]
            if a != 255:
                continue
            ref = px[max(0, x - dx), y]
            if ref[3] != 255:
                continue
            if (
                abs(r - ref[0]) + abs(g - ref[1]) + abs(b - ref[2])
                > thresh
            ):
                hits.append((x, y))
    if not hits:
        return None
    xs = sorted(p[0] for p in hits)
    ys = sorted(p[1] for p in hits)
    # 用 5% ~ 95% 分位，剔掉极少数离群点撑大范围
    def span(vals):
        lo = vals[int(len(vals) * 0.05)]
        hi = vals[min(len(vals) - 1, int(len(vals) * 0.95))]
        return lo, hi

    lx, hx = span(xs)
    ly, hy = span(ys)
    return (lx, ly, hx, hy)


def patch_region(im, box, sample_dx=14):
    """把 box 区域「抹平」。

    做法：对每一行，取该行左侧一点的颜色，横着铺过来。
    背景是渐变的，横向每像素变化极小（跨一百多像素也就几个色阶），
    肉眼完全看不出来；而**透明像素一律跳过**，所以圆角不会被填成方块。
    """
    px = im.load()
    x0, y0, x1, y1 = box
    patched = 0
    for y in range(y0, y1 + 1):
        if y < 0 or y >= im.size[1]:
            continue
        src = px[max(0, x0 - sample_dx), y]
        if src[3] < 40:
            continue
        for x in range(x0, x1 + 1):
            if x < 0 or x >= im.size[0]:
                continue
            if px[x, y][3] > 40:
                px[x, y] = src
                patched += 1
    return patched


def main():
    check_only = "--check" in sys.argv

    if not os.path.exists(SRC):
        print(f"找不到源图：{SRC}")
        return 1

    im = Image.open(SRC).convert("RGBA")
    print(f"源图：{im.size[0]}x{im.size[1]}")

    cut_corners_transparent(im)
    print("四角白底已透明化")

    # ── 抹掉右下角的生成水印 ──
    wm = find_watermark(im, (820, 820, 1024, 1024))
    if wm is None:
        print("没有检测到水印")
    else:
        x0, y0, x1, y1 = wm
        pad = 4
        W, H = im.size
        box = (
            max(0, x0 - pad),
            max(0, y0 - pad),
            min(W - 1, x1 + pad),
            min(H - 1, y1 + pad),
        )
        print(f"检测到水印：x {x0}~{x1}, y {y0}~{y1}，正在抹除")
        n = patch_region(im, box)
        print(f"  已抹平 {n} 像素")

    report_corner(im, (860, 860, 1024, 1024), "右下角")
    report_corner(im, (0, 0, 164, 164), "左上角")

    im.save(PREVIEW)
    print(f"预览已保存：{PREVIEW}")

    if check_only:
        print("（--check 模式，未改动项目图标）")
        return 0

    if os.path.exists(DEST_ICO):
        os.makedirs(os.path.join(ICON_DIR, "old"), exist_ok=True)
        shutil.copy2(DEST_ICO, os.path.join(ICON_DIR, "old", "app_icon.ico"))
        print(f"原图标已备份到 {ICON_DIR}\\old\\app_icon.ico")

    im.save(DEST_ICO, sizes=[(s, s) for s in SIZES])
    size = os.path.getsize(DEST_ICO)
    print(f"已写入 {DEST_ICO}（{size} 字节，含 {len(SIZES)} 种尺寸）")

    # 把小尺寸放大出来看看清不清楚
    for s in (32, 16):
        big = im.resize((s, s), Image.LANCZOS).resize(
            (s * 12, s * 12), Image.NEAREST
        )
        p = os.path.join(ICON_DIR, f"_preview_{s}x{s}.png")
        big.save(p)
        print(f"  {s}x{s} 放大预览：{p}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
