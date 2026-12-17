# -*- coding: utf-8 -*-
"""触发一次**真实**提醒，并把弹窗截下来 —— 用来看观感。

为什么需要它：提醒弹窗只有在计满一轮之后才会出现（默认 45 分钟），
光看代码是看不出「文字会不会挤、对比度够不够」的。
把设置里的分钟数临时改成 1，一分钟就能看到真东西。

抓法沿用 grab_window.py：Flutter 是 D3D 渲染的，PrintWindow 只能抓到
窗口底色，必须从**屏幕 DC** 抓；而且提醒弹出时 App 自己会置顶，
所以这里**不要**再调 force_foreground（它带的 SW_RESTORE 会把
最大化窗口给缩回去，正好毁掉我们想拍的东西）。

用法：
    python D:\\dev\\shot_reminder.py [输出路径]
"""
import ctypes
import io
import json
import os
import subprocess
import sys
import threading
import time
from ctypes import wintypes

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import grab_window as gw          # noqa: E402
import verify_screen_off as vs    # noqa: E402

EXE = r"D:\dev\eye\build\windows\x64\runner\Release\eye.exe"
PREFS = os.path.join(
    os.path.expanduser("~"), r"AppData\Roaming\com.eyeeye\eye\shared_preferences.json"
)
DETACHED = 0x00000008 | 0x00000200

u = ctypes.WinDLL("user32", use_last_error=True)
u.GetForegroundWindow.restype = wintypes.HWND
u.IsIconic.restype = wintypes.BOOL
u.IsIconic.argtypes = [wintypes.HWND]
u.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]
SW_RESTORE = 9

# 全屏提醒的两个特征色（对应 lib/theme/app_colors.dart 里的常量）
SCRIM_BLUE = (29, 105, 180)      # #1D69B4 —— 整屏底色
SCRIM_YELLOW = (255, 217, 61)    # #FFD93D —— 倒计时数字 / 按钮 / 图标


def out(text=""):
    print(text, flush=True)


def read_duration_minutes():
    """从设置文件里读当前提醒间隔（脚本拿不到 App 内部状态，直接读盘最快）"""
    try:
        d = json.load(io.open(PREFS, encoding="utf-8"))
        return int(d.get("flutter.duration_minutes", 45))
    except Exception as e:
        out(f"   读设置失败（按 45 分钟算）：{e}")
        return 45


def kill_old():
    # ⚠️ 别去解析 `tasklist` 的输出 —— 中文系统下它是 GBK 编码的表头，
    #    按 UTF-8 解会直接抛 UnicodeDecodeError。按映像名杀最省事。
    subprocess.run(["taskkill", "/IM", "eye.exe", "/F"], capture_output=True)


def reminder_score(img):
    """判断这帧画面像不像「全屏提醒弹窗」，返回 (蓝色占比, 亮黄占比)。

    ⚠️ **只看亮黄是不够的** —— 2026-09-19 就栽过：脚本把桌面上别处的黄色
    （聊天软件里的表情图）当成了弹窗的亮黄，兴冲冲存了一张**别的软件的界面**
    当"弹窗截图"，还差点当成验证通过。

    弹窗的底色是**整屏**的 Windows 蓝（`AppColors.scrim = #1D69B4`），
    别人家的窗口不可能铺满这个色。两个指标一起看才靠谱。
    """
    small = img.resize((320, 180))
    px = small.load()
    n = small.width * small.height
    blue = yellow = 0
    for y in range(small.height):
        for x in range(small.width):
            r, g, b = px[x, y][:3]
            if abs(r - SCRIM_BLUE[0]) < 45 and abs(g - SCRIM_BLUE[1]) < 45 \
                    and abs(b - SCRIM_BLUE[2]) < 45:
                blue += 1
            elif abs(r - SCRIM_YELLOW[0]) < 40 and abs(g - SCRIM_YELLOW[1]) < 40 \
                    and abs(b - SCRIM_YELLOW[2]) < 50:
                yellow += 1
    return blue / n, yellow / n


def looks_like_reminder(img):
    blue, yellow = reminder_score(img)
    return blue > 0.40 and yellow > 0.002, blue, yellow


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else r"D:\dev\reminder-shot.png"

    duration = read_duration_minutes()
    out(f"当前提醒间隔：{duration} 分钟")

    out("① 关掉旧实例、重新启动…")
    kill_old()
    time.sleep(1)

    env = dict(os.environ)
    env["EYE_LOG"] = "1"
    proc = subprocess.Popen(
        [EXE], creationflags=DETACHED, env=env,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, encoding="utf-8", errors="replace", bufsize=1,
    )
    if proc.stdout is not None:
        threading.Thread(target=vs.pump, args=(proc.stdout,), daemon=True).start()

    # ⚠️ 别用固定 sleep 赌它启动完了 —— Flutter Release 冷启动 + D3D 首帧
    #    能磨到 8~10 秒，太早点开始会因为窗口还没布局好而扫不到按钮。
    hwnd = None
    for _ in range(25):
        hwnd = vs.find_window()
        if hwnd:
            break
        time.sleep(1)
    if not hwnd:
        out("❌ 等不到 eye眼 窗口")
        return 1
    time.sleep(6)   # 窗口在 ≠ 渲染完，再多给一点
    out(f"   已启动，pid = {proc.pid}")

    out("② 自动点「开始」（会动一下鼠标、抢一次焦点）…")
    y = None
    for attempt in range(3):
        if attempt:
            out(f"   第 {attempt + 1} 次尝试…")
            time.sleep(2)
        y = vs.auto_click_start(hwnd)
        if y is not None:
            break
    if y is None:
        out("   ❌ 没点中「开始」—— 请手动点一下再重跑")
        return 1
    out(f"   ✅ 点中了（窗口高度 {y}px 处），开始计时")

    out(f"③ 等提醒自己弹出来（最多等 {duration * 60 + 25} 秒）…")
    out("   判据是画面里出现整屏的 Windows 蓝 + 亮黄的字。")
    out("   ⚠️ 这期间**别去动 eye眼 的窗口**（最小化会让它弹不出来）。")
    out("   ⚠️ 也别让别的窗口盖住它 —— 盖住了脚本会跳过，抓不到。")

    deadline = time.time() + duration * 60 + 25
    best = None
    round_no = 0
    while time.time() < deadline:
        round_no += 1
        time.sleep(3)

        # 句柄可能因为窗口重建而变化，每轮重新找一次
        hwnd = vs.find_window()
        if not hwnd:
            out(f"   第 {round_no} 轮：窗口不见了…（App 退出了？）")
            break

        # 被最小化的话先还原 —— 弹窗虽然会自己 restore，但脚本要抓的
        # 是屏幕上的内容，缩着就什么都拍不到
        if u.IsIconic(hwnd):
            out(f"   第 {round_no} 轮：窗口被最小化了，先还原")
            u.ShowWindow(hwnd, SW_RESTORE)
            time.sleep(1)

        # ⚠️ 关键的一步：**窗口不在前台就别抓**。
        #
        # 抓图是"按窗口矩形从屏幕 DC 里抠一块"，窗口要是被别的软件盖着，
        # 抠出来的就是**上面那个软件的画面**。2026-09-19 就这么误拍到了
        # 用户桌面上的聊天窗口 —— 既是假结果，又侵犯隐私。
        if u.GetForegroundWindow() != hwnd:
            out(f"   第 {round_no} 轮：窗口被别的软件盖着，不抓（免得拍到别人的界面）")
            continue

        img, rect = gw.grab(hwnd)
        ok, blue, yellow = looks_like_reminder(img)
        out(f"   第 {round_no} 轮：蓝 {blue * 100:.0f}% | 亮黄 {yellow * 100:.1f}% | "
            f"窗口 {rect[2]}x{rect[3]}")

        score = blue + yellow
        if best is None or score > best[0]:
            best = (score, img, rect, blue, yellow)
        if ok:
            break

    if best is None:
        out()
        out("⚠️  一次都没抓到（窗口一直被盖着？）—— 没存图。")
        out("   把下面这段 eye眼 自己的日志发给我，能看出卡在哪一步：")
    else:
        _, img, rect, blue, yellow = best
        img.save(out_path)
        out()
        if blue > 0.40 and yellow > 0.002:
            out(f"✅ 抓到了提醒弹窗（蓝 {blue * 100:.0f}%、亮黄 {yellow * 100:.1f}%）")
        else:
            out(f"⚠️  一直没等到弹窗。已存最后一帧：{out_path}")
            out(f"      （蓝 {blue * 100:.0f}%、亮黄 {yellow * 100:.1f}% —— 都不是弹窗的样子）")
        out("   把下面这段 eye眼 自己的日志发给我，能看出卡在哪一步：")

    logs = vs.collected()
    out()
    out("── eye眼 日志（末尾 25 行）" + "─" * 34)
    for line in logs[-25:]:
        out("   " + line)
    out("─" * 62)
    return 0


if __name__ == "__main__":
    sys.exit(main())
