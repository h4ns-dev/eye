# -*- coding: utf-8 -*-
"""检查「打包后的图标字体」里到底还剩哪些字形，并解释差集是不是正常的。

## 为什么需要它

Flutter 打包时会做**图标裁剪**（`--tree-shake-icons`）：它从 AOT 快照里
找出所有用到的 `IconData` 常量，只把那些字形打进字体。后果是运行到那处时
**图标的位子一片空白（豆腐块）**，而**编译期一句警告都没有** —— 光看构建
日志完全发现不了，只能等跑起来肉眼看到才知道。

2026-09-19 就是这么踩的（提醒弹窗里四个图标只活了一个）。

## ⚠️ 但「少字形」不等于「出 bug」—— 必须先排除平台死代码消除

这是 2026-09-28 补上的、最重要的一条：

Flutter 在 **Android 目标**上编译时，`Platform.isWindows` 会被判成**编译期常量
`false`**，于是

    if (WindowPresenter.isSupported) ...<Widget>[ _TraySection(...) ]

这整段被判为**永不可达**、直接消除 —— 它用的图标跟着从字体里消失。
**这是正确行为，不是误裁。**

实测（同一份源码）：

| 构建 | 只在它字体里的图标 | 原因 |
|---|---|---|
| Windows | `minimize_rounded` / `power_settings_new_rounded` | 用它的 `_TraySection` 在 Android 上是死代码 |
| Android | `check_circle_rounded` / `error_rounded` / `help_rounded` | 用它的 `_PermissionRow` 在 Windows 上是死代码 |

所以脚本会把「代码里用到但字体里没有」的图标列出来，**再给出判断提示**：
去 `lib/` 里搜那个图标所在的行，看看它是不是被 `Platform.isXXX` /
`isSupported` 这类**平台判断**包着。是 → 正常；不是 → 真的被误裁了。

验证死代码是否真被消除，可以直接查 AOT 快照：

    strings -a <解出来的 libapp.so> | grep -c _TraySection      # 0 = 整段没了

## 用法

    python D:\\dev\\check_icons.py                      # 自动找最新构建产物
    python D:\\dev\\check_icons.py --apk <某个.apk>     # 指定 APK
    python D:\\dev\\check_icons.py --win                # 查 Windows 构建产物
    python D:\\dev\\check_icons.py --list               # 只列出代码里用到的图标

⚠️ 光看 Flutter SDK 里的 `codepoints` 文件是**不够的** —— 那列的是**原始字体**
拥有的全部字形（8600+ 个），裁剪发生在**打包**阶段，只有打包产物才说得准。

## 实现说明

不依赖 Pillow：直接解析字体文件的 `cmap` 表（format 4 管 BMP、format 12 管
补充平面，**两个都要读** —— 只读 format 4 会漏掉 `_rounded` 系列）。
"""
import argparse
import os
import re
import struct
import sys
import zipfile

FLUTTER = r"D:\dev\flutter"
ICONS_DART = os.path.join(
    FLUTTER, "packages", "flutter", "lib", "src", "material", "icons.dart")
ORIGINAL_FONT = os.path.join(
    FLUTTER, "bin", "cache", "artifacts", "material_fonts",
    "materialicons-regular.otf")
LIB_DIR = r"D:\dev\eye\lib"
APK = r"D:\dev\eye\build\app\outputs\flutter-apk\app-release.apk"
WIN_FONT = os.path.join(
    r"D:\dev\eye\build", "windows", "x64", "runner", "Release", "data",
    "flutter_assets", "fonts", "MaterialIcons-Regular.otf")

FONT_IN_APK = "assets/flutter_assets/fonts/MaterialIcons-Regular.otf"


# ── 1. 代码里用到了哪些图标 ──────────────────────────────────────

def used_icons(lib_dir=LIB_DIR):
    """扫 lib/ 下所有 .dart，抓出 `Icons.xxx` 用到的名字（去重排序）"""
    names = set()
    pat = re.compile(r"\bIcons\.([A-Za-z_][A-Za-z0-9_]*)")
    for root, _dirs, files in os.walk(lib_dir):
        for fn in files:
            if not fn.endswith(".dart"):
                continue
            with open(os.path.join(root, fn), encoding="utf-8") as fh:
                names.update(pat.findall(fh.read()))
    return sorted(names)


# ── 2. icons.dart 里每个名字对应哪个码点 ─────────────────────────

def icon_codepoints(path=ICONS_DART):
    """`名称 -> 码点`。注意定义可能是**跨行**的：

        static const IconData help_rounded = IconData(
          0xf7e5,
          fontFamily: 'MaterialIcons',
        );

    所以正则要允许 `IconData(` 和 `0x...` 之间有换行。
    """
    src = open(path, encoding="utf-8").read()
    table = {}
    pat = re.compile(
        r"static const IconData (\w+)\s*=\s*IconData\(\s*(0x[0-9a-fA-F]+)")
    for m in pat.finditer(src):
        table.setdefault(m.group(1), int(m.group(2), 16))
    return table


# ── 3. 字体文件里实际有哪些码点 ──────────────────────────────────

def font_codepoints(path):
    """解析 OTF 的 cmap，返回全部码点的集合。

    ⚠️ 必须同时处理 format 4（BMP）和 format 12（补充平面）：
    `Icons.play_arrow_rounded` = U+F00A0 落在补充平面，只有 format 12 记它。
    """
    data = open(path, "rb").read()
    n_tables = struct.unpack(">H", data[4:6])[0]

    tables = {}
    for i in range(n_tables):
        off = 12 + i * 16
        tag = data[off:off + 4].decode("latin1")
        start, length = struct.unpack(">II", data[off + 8:off + 16])
        tables[tag] = (start, length)

    if "cmap" not in tables:
        raise SystemExit(f"❌ 这不是一个含 cmap 的字体文件：{path}")

    base, _ = tables["cmap"]
    n_sub = struct.unpack(">H", data[base + 2:base + 4])[0]

    points = set()
    for i in range(n_sub):
        pid, eid, sub_off = struct.unpack(
            ">HHI", data[base + 4 + i * 8:base + 12 + i * 8])
        so = base + sub_off
        fmt = struct.unpack(">H", data[so:so + 2])[0]

        if fmt == 4:
            seg_x2 = struct.unpack(">H", data[so + 6:so + 8])[0]
            segs = seg_x2 // 2
            for s in range(segs):
                end = struct.unpack(
                    ">H", data[so + 14 + s * 2:so + 16 + s * 2])[0]
                start = struct.unpack(
                    ">H", data[so + 16 + seg_x2 + s * 2:
                              so + 18 + seg_x2 + s * 2])[0]
                if start != 0xFFFF:
                    points.update(range(start, end + 1))
        elif fmt == 12:
            n_groups = struct.unpack(">I", data[so + 12:so + 16])[0]
            for g in range(n_groups):
                s2, e2, _ = struct.unpack(
                    ">III", data[so + 16 + g * 12:so + 28 + g * 12])
                points.update(range(s2, e2 + 1))

    points.discard(0)
    return points


def extract_font_from_apk(apk_path, out_path):
    with zipfile.ZipFile(apk_path) as zf:
        with zf.open(FONT_IN_APK) as src, open(out_path, "wb") as dst:
            dst.write(src.read())
    return out_path


# ── 4. 主流程 ────────────────────────────────────────────────────

PLATFORM_GUARDS = (
    "Platform.is", "isSupported", "WindowPresenter", "AndroidPlatform",
)


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("--apk", metavar="PATH", help="指定 APK（默认取最新 release 包）")
    ap.add_argument("--win", action="store_true", help="查 Windows 构建产物")
    ap.add_argument("--font", metavar="PATH", help="直接指定一个字体文件")
    ap.add_argument("--list", action="store_true", help="只列出代码里用到的图标名")
    ap.add_argument("names", nargs="*", help="只查这几个名字（默认查全部）")
    args = ap.parse_args()

    all_used = used_icons()

    if args.list:
        print(f"lib/ 里共用到 {len(all_used)} 个不同图标：\n")
        for n in all_used:
            print("   ", n)
        return 0

    names = args.names or all_used

    # ── 决定要查哪个字体 ──
    if args.font:
        font_path, label = args.font, args.font
    elif args.win:
        font_path, label = WIN_FONT, "Windows 构建产物"
    else:
        apk = args.apk or APK
        if not os.path.exists(apk):
            raise SystemExit(
                f"❌ 找不到 APK：{apk}\n"
                f"   先构建一次，或用 --win / --font 指定别的产物")
        tmp = os.path.join(os.environ.get("TEMP", "."), "_eye_font_check.otf")
        font_path = extract_font_from_apk(apk, tmp)
        label = f"{os.path.basename(apk)}（{os.path.getsize(apk):,} 字节）"

    if not os.path.exists(font_path):
        raise SystemExit(f"❌ 找不到字体文件：{font_path}")

    size = os.path.getsize(font_path)
    orig_size = os.path.getsize(ORIGINAL_FONT) \
        if os.path.exists(ORIGINAL_FONT) else 0
    print(f"字体：{label}")
    print(f"      被打包的这个：{size:,} 字节"
          + (f"（原始 {orig_size:,}，裁到 {size / orig_size * 100:.2f}%）"
             if orig_size else ""))
    print()

    return _report(font_path, icon_codepoints(), names)


def _report(font_path, table, names):
    font_points = font_codepoints(font_path)
    bmp = [c for c in font_points if c <= 0xFFFF]
    sup = [c for c in font_points if c > 0xFFFF]
    print(f"字体码点总数：{len(font_points)}"
          f"（BMP {len(bmp)} / 补充平面 {len(sup)}）")
    print()

    alive, dead, unknown = [], [], []
    for name in names:
        cp = table.get(name)
        if cp is None:
            unknown.append(name)
            continue
        (alive if cp in font_points else dead).append((name, cp))

    if unknown:
        print(f"❓ 在 icons.dart 里找不到定义（名字写错了？）：{unknown}")
        print()

    if not dead:
        print(f"✅ 查的 {len(alive)} 个图标，字体里全都有。")
        return 0

    print(f"❌ 代码在用、但字体里没有的：{len(dead)} 个")
    print()
    for name, cp in sorted(dead, key=lambda x: x[1]):
        print(f"    {name:<34} U+{cp:05X}")
    print()
    print("—— 先别急着改代码，按下面两步判断到底是「误裁」还是「正常」 ——")
    print()
    print("1) 去 lib/ 里搜用到它的那几行：")
    for name, _cp in dead:
        print(f"     findstr /s /n \"Icons.{name}\" D:\\dev\\eye\\lib\\*.dart")
    print()
    print(f"   看它是不是被 {PLATFORM_GUARDS} 这类**平台判断**包着。")
    print("   是 → 这段代码在当前平台上根本不会跑，图标被裁是**正确**的，")
    print("        用户永远看不到那个空框，**不用管**。")
    print("   否 → 真的被误裁了，继续第 2 步。")
    print()
    print("2) 验证死代码是否真被消除（把 APK 里的 libapp.so 解出来）：")
    print("     strings -a libapp.so | grep -c 那个类的名字     # 0 = 整段没了")
    print()
    print("   真误裁的修法：让用到它的那行变成 `const`（整个 widget 成为")
    print("   常量实例），或者临时用 `--no-tree-shake-icons` 构建来确认。")
    return 1


if __name__ == "__main__":
    sys.exit(main())
