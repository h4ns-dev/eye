# -*- coding: utf-8 -*-
"""验证 eye眼 的阶段 4「息屏检测」链路 —— 不用真去关你的显示器。

## 它验证什么

    Windows 电源通知  →  原生 MethodChannel  →  Dart ScreenStateService
                                                        ↓
                                                  TimerController

用 `PostMessage(WM_POWERBROADCAST, PBT_APMSUSPEND/RESUME)` 往 eye眼 的主窗口
**伪造**一条「系统要睡了 / 醒过来了」的电源消息。这条消息走的是和真实
关屏完全相同的代码路径，所以能证明链路是通的。

为什么不直接关屏：`SendMessage(HWND_BROADCAST, WM_SYSCOMMAND,
SC_MONITORPOWER, 2)` 能真的把显示器关掉 —— 但那是你的屏幕，黑一下
挺吓人的。真要看那一路，加 `--real`，脚本会关 4 秒再开回来。

## 判定依据

脚本把 eye眼 自己的日志抓下来（启动时会带上 `EYE_LOG=1`，
让 App 把日志镜像到**无缓冲的 stderr**），认这几行：

    [eye眼] 屏幕熄灭（平台通知）        ← 原生 → Dart 通了
    [eye眼] 屏幕熄灭，计时暂停（已亮屏 12 秒）
    [eye眼] 息屏 3 秒（宽限 60 秒）→ 未超出，保留进度（已亮屏 12 秒）
    [eye眼] 屏幕亮起（平台通知）

⭐ 「已亮屏 N 秒」是判定「黑屏那段时间到底算没算进去」的唯一依据：
熄屏前后它必须**一模一样**（短息屏），或者归零成 0（超时息屏）。

⚠️ 所以测「计时中」之前，脚本会**先亮屏等 12 秒**，把「已亮屏」顶上去 ——
不这么做的话它是 0，比对就成了 0 == 0，**万一时钟压根没在走也照样"通过"**。
这样顺带一次验了两件事：① 时钟确实在走 ② 黑屏那 3 秒确实没被加进去。

⚠️ 这几步只有在**真的在计时**时才有意义。如果 eye眼 停在启动页，
日志尾巴会带一句「当前不在计时中，只记录不处理」—— 脚本会先试着
自动点一下「开始」，点不中就来提醒你手动点，最多等你 60 秒。

用法：
    python D:\\dev\\verify_screen_off.py                    :: 安全版，不关屏
    python D:\\dev\\verify_screen_off.py --start            :: 额外尝试自动点「开始」
    python D:\\dev\\verify_screen_off.py --real             :: 额外真的关一次屏（4 秒）
    python D:\\dev\\verify_screen_off.py --start --long     :: 再测「息屏 70 秒 → 归零」（伪造版）
    python D:\\dev\\verify_screen_off.py --start --real-long :: ⭐ 真·关屏 70 秒 → 归零

⭐ `--real-long` 才是**主力通路的完整验证**：它调 `SC_MONITORPOWER` 让系统
真的把显示器关掉 70 秒 —— 这跟 Windows 自己「空闲超时关屏」是同一件事，
系统会走 `GUID_CONSOLE_DISPLAY_STATE` 发通知（而 `PBT_APMSUSPEND` 是
「系统要睡了」，另一条路）。脚本之后会自己把屏幕开回来。

⚠️ 用 `--real-long` 时你的屏幕会**真的黑 70 秒**。想提前唤醒动一下鼠标即可。
"""

import ctypes
import os
import re
import subprocess
import sys
import threading
import time
from ctypes import wintypes

DEV = os.path.dirname(os.path.abspath(__file__))
EXE = r"D:\dev\eye\build\windows\x64\runner\Release\eye.exe"
WINDOW_CLASS = "FLUTTER_RUNNER_WIN32_WINDOW"

user32 = ctypes.WinDLL("user32", use_last_error=True)
user32.FindWindowW.restype = wintypes.HWND
user32.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
user32.PostMessageW.restype = wintypes.BOOL
user32.PostMessageW.argtypes = [
    wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM
]
user32.SendMessageW.restype = wintypes.LPARAM
user32.SendMessageW.argtypes = [
    wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM
]
user32.SetForegroundWindow.argtypes = [wintypes.HWND]
user32.BringWindowToTop.argtypes = [wintypes.HWND]
user32.FindWindowExW.restype = wintypes.HWND
user32.FindWindowExW.argtypes = [
    wintypes.HWND, wintypes.HWND, wintypes.LPCWSTR, wintypes.LPCWSTR
]

# ── 消息常量 ──────────────────────────────────────────────
WM_POWERBROADCAST = 0x0218
WM_SYSCOMMAND = 0x0112
SC_MONITORPOWER = 0xF170
HWND_BROADCAST = 0xFFFF
MK_LBUTTON = 0x0001
# ⛔ 这里原来还有 WM_MOUSEMOVE / WM_LBUTTONDOWN / WM_LBUTTONUP / WM_MOUSEWHEEL，
#    配合 PostMessage/SendMessage 往窗口里灌「合成鼠标消息」。
#    2026-09-16 实测：**Flutter 一律不理会**，已全部删除，改用下面的真注入。

# 真·鼠标注入用（见下面 _click_real 的说明：
# Flutter 的手势识别不认合成消息，只认这些从系统输入队列来的真事件）
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_WHEEL = 0x0800

# 测「计时中」之前先亮屏空等这么多秒 —— 让「已亮屏」涨起来，比对才有意义
AWAKE_WAIT = 12

user32.GetClientRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
user32.ClientToScreen.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.POINT)]
user32.SetCursorPos.argtypes = [ctypes.c_int, ctypes.c_int]
user32.mouse_event.argtypes = [
    wintypes.DWORD, ctypes.c_long, ctypes.c_long, ctypes.c_ulong, ctypes.c_void_p
]
user32.GetForegroundWindow.restype = wintypes.HWND
user32.GetWindowThreadProcessId.restype = wintypes.DWORD
user32.GetWindowThreadProcessId.argtypes = [
    wintypes.HWND, ctypes.POINTER(wintypes.DWORD)
]
user32.AttachThreadInput.restype = wintypes.BOOL
user32.AttachThreadInput.argtypes = [wintypes.DWORD, wintypes.DWORD, wintypes.BOOL]
user32.SetForegroundWindow.restype = wintypes.BOOL
user32.SetForegroundWindow.argtypes = [wintypes.HWND]
user32.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
kernel32.GetCurrentThreadId.restype = wintypes.DWORD

SW_RESTORE = 9

PBT_APMSUSPEND = 0x0004
PBT_APMRESUMESUSPEND = 0x0007
PBT_APMRESUMEAUTOMATIC = 0x0012

_log_lines = []
_log_lock = threading.Lock()


def out(text=""):
    print(text, flush=True)


def step(title):
    out()
    out("=" * 62)
    out(title)
    out("=" * 62)


def find_window():
    hwnd = user32.FindWindowW(WINDOW_CLASS, None)
    return hwnd if hwnd else None


def pump(pipe):
    """后台线程：把子进程 stdout 收进 _log_lines"""
    try:
        for line in pipe:
            with _log_lock:
                _log_lines.append(line.rstrip())
    except Exception:
        pass


def collected():
    with _log_lock:
        return list(_log_lines)


def wait_for(pattern, timeout=7.0, not_before=0):
    """等日志里出现某个关键词（只看 not_before 行之后的新日志）"""
    deadline = time.time() + timeout
    while time.time() < deadline:
        for line in collected()[not_before:]:
            if pattern in line:
                return line
        time.sleep(0.15)
    return None


def log_mark():
    return len(collected())


_ELAPSED_RE = re.compile(r"已亮屏 (\d+) 秒")


def parse_elapsed(line):
    """从日志行里抠出「已亮屏 N 秒」的 N。抠不到返回 None。

    这个数是判定「黑屏那段时间到底算没算进去」的唯一依据 ——
    熄屏前后它应该**一模一样**（短息屏），或者归零成 0（超时息屏）。
    """
    if not line:
        return None
    m = _ELAPSED_RE.search(line)
    return int(m.group(1)) if m else None


def post(hwnd, wparam):
    return bool(user32.PostMessageW(hwnd, WM_POWERBROADCAST, wparam, 0))


# ── 自动点「开始」（只是为了让 App 进入计时状态，方便验证）──────────
#
# ⚠️ 只点**窗口水平中心**那条竖线。这条线上除了「开始」按钮，还可能碰到
#    输入框、预设 chip、强度选择器 —— 它们最多改改设置，都是无害的。
#    右侧那个「设置」齿轮刻意避开（点到会推出一页，打乱流程）。


def client_size(hwnd):
    rect = wintypes.RECT()
    user32.GetClientRect(hwnd, ctypes.byref(rect))
    return rect.right - rect.left, rect.bottom - rect.top


def _view_of(hwnd):
    """找到 Flutter 真正的渲染子窗口。

    ⚠️ 关键：`SetChildContent()` 让 Flutter 把 view 挂成一个**子窗口**
    （窗口类 `FLUTTERVIEW`）。真实鼠标消息是投给「鼠标底下那个窗口」的，
    也就是子窗口 —— 往顶层窗口发鼠标消息 Flutter 根本收不到。
    """
    child = user32.FindWindowExW(hwnd, None, "FLUTTERVIEW", None)
    return child if child else hwnd


def _move_to(view, x, y):
    """把光标真的挪到 view 客户区 (x, y) 对应的屏幕位置"""
    pt = wintypes.POINT(x, y)
    user32.ClientToScreen(view, ctypes.byref(pt))
    user32.SetCursorPos(pt.x, pt.y)


def _click_real(view, x, y):
    """真·注入一次鼠标点击。

    ⚠️ 为什么不用 `PostMessage` / `SendMessage` 发 `WM_LBUTTONDOWN`：
    **Flutter 的手势识别根本不认合成消息**。2026-09-16 把顶层窗口和
    `FLUTTERVIEW` 子窗口都试遍了（两种发法都试过），一律被忽略 ——
    所以脚本里那句「会自己点一下开始」一直是张空头支票。

    它只认**系统输入队列里的真事件**，而 `SetCursorPos` + `mouse_event`
    走的正是那条路（等价于人真的动了一下鼠标）。

    代价：会真的挪动光标、真的点一下，所以只在 `--start` 时才跑。
    """
    _move_to(view, x, y)
    time.sleep(0.05)
    user32.mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, None)
    time.sleep(0.06)
    user32.mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, None)


def _wheel_down(view, x, y, times=5):
    """真·滚轮向下（负 delta = 往内容末尾滚）"""
    _move_to(view, x, y)
    for _ in range(times):
        user32.mouse_event(MOUSEEVENTF_WHEEL, 0, 0, (-120) & 0xFFFFFFFF, None)
        time.sleep(0.08)


def force_foreground(hwnd):
    """把窗口**强行拉到前台**。返回是否成功。

    ⚠️⚠️ 这一步绝不能省。Windows 只允许**前台进程**调 `SetForegroundWindow`，
    从脚本里调会被系统**静默拒绝**（返回 False，前台纹丝不动）。

    2026-09-19 实测：窗口没被激活时，真注入的鼠标点击和滚轮**全都白给**
    —— 滚轮没人接（页面滚不动，而「开始」按钮恰好在折叠线以下）、
    点击落到别的窗口上。**这才是「点不中开始」的真正原因**，
    跟合成消息/真注入没关系。

    绕法：把自己的线程输入队列**挂到**当前前台线程上，系统就认为我们是一伙的。
    用完必须解开（在 `finally` 里）。
    """
    if user32.GetForegroundWindow() == hwnd:
        return True

    fg = user32.GetForegroundWindow()
    t_fg = user32.GetWindowThreadProcessId(fg, None) if fg else 0
    t_me = kernel32.GetCurrentThreadId()
    attached = False
    if t_fg and t_fg != t_me:
        attached = bool(user32.AttachThreadInput(t_fg, t_me, True))
    try:
        user32.ShowWindow(hwnd, SW_RESTORE)
        user32.BringWindowToTop(hwnd)
        user32.SetForegroundWindow(hwnd)
        time.sleep(0.25)
    finally:
        if attached:
            user32.AttachThreadInput(t_fg, t_me, False)
    return user32.GetForegroundWindow() == hwnd


def auto_click_start(hwnd):
    """滚到底 → 从下往上扫，试着点中「开始」。返回命中的 y，没中返回 None。

    ⚠️ 会**抢一次窗口焦点**、还**会真的动你的鼠标**，
    所以只在显式给了 `--start` 时才跑。
    """
    if not force_foreground(hwnd):
        out("   ⚠️  抢前台失败了 —— 后面的点击多半会落到别的窗口上")
    time.sleep(0.5)

    view = _view_of(hwnd)
    w, h = client_size(view)
    cx = w // 2
    # ⚠️ 必须先滚到底：「开始」按钮在**折叠线以下**（页面是可滚动的），
    #    而滚轮只在窗口**已激活**时才有人接 —— 所以上面那句 force_foreground 是前提。
    _wheel_down(view, cx, h // 2, times=8)
    time.sleep(0.6)

    for pct in range(95, 44, -3):
        y = h * pct // 100
        mark = log_mark()
        _click_real(view, cx, y)
        time.sleep(0.5)
        for line in collected()[mark:]:
            if "计时开始" in line:
                return y
    return None


def fake_sleep_cycle(hwnd, seconds):
    """伪造一次「睡下去 → 睡 N 秒 → 醒过来」。

    返回 (熄屏那行日志, 宽限期判定那行日志) —— 两行里都带「已亮屏 N 秒」。
    """
    mark = log_mark()
    post(hwnd, PBT_APMSUSPEND)
    off = wait_for("计时暂停", timeout=5.0, not_before=mark)
    time.sleep(seconds)
    post(hwnd, PBT_APMRESUMEAUTOMATIC)
    back = wait_for("息屏 ", timeout=6.0, not_before=mark)
    return off, back


def real_display_cycle(hwnd, seconds):
    """真关一次显示器 N 秒，再开回来。返回 (熄屏日志行, 苏醒判定日志行)。

    SC_MONITORPOWER 的 lParam：2 = 关，-1 = 开。
    关屏后碰一下鼠标键盘也会自动亮回来，不会真把屏幕锁死。

    ⭐ 这和 Windows 自己「空闲超时关屏」走的是**同一条路**：系统会发
    `GUID_CONSOLE_DISPLAY_STATE` 电源通知 —— 所以这才是**主力通路的真实验证**。
    上面用 `PBT_APMSUSPEND` 伪造的那条是「系统要睡了」，不是一回事。
    """
    mark = log_mark()
    off = back = None
    try:
        user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, 2)
        off = wait_for("计时暂停", timeout=10.0, not_before=mark)
        time.sleep(seconds)
    finally:
        user32.SendMessageW(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, -1)
    back = wait_for("息屏 ", timeout=12.0, not_before=mark)
    return off, back


def main():
    real = "--real" in sys.argv
    real_long = "--real-long" in sys.argv
    long_test = "--long" in sys.argv
    auto_click = "--start" in sys.argv

    step("① 关掉可能正在跑的 eye眼，重新起一个（这样才能抓到它的日志）")
    subprocess.run([sys.executable, os.path.join(DEV, "kill_eye.py")])
    time.sleep(1.5)

    if not os.path.exists(EXE):
        out(f"❌ 找不到 {EXE}，先跑 python D:\\dev\\build_release.py")
        return 1

    DETACHED = 0x00000008 | 0x00000200
    # EYE_LOG=1 让 App 把日志**镜像到 stderr**（无缓冲）。
    # 平时它走 stdout，连到管道时是块缓冲，几行日志凑不满 4KB 读不到。
    env = dict(os.environ)
    env["EYE_LOG"] = "1"
    proc = subprocess.Popen(
        [EXE],
        creationflags=DETACHED,
        env=env,
        # ⚠️ 只读 stderr，stdout 丢掉 —— eyeLog 镜像时两条通道都会有，
        #    合并读会看到每条日志重复两遍
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
    )
    out(f"   已启动，pid = {proc.pid}")
    if proc.stderr is not None:
        threading.Thread(target=pump, args=(proc.stderr,), daemon=True).start()

    hwnd = None
    for _ in range(40):
        time.sleep(0.25)
        hwnd = find_window()
        if hwnd:
            break
    if not hwnd:
        out("❌ 等不到主窗口，程序可能没起来")
        return 1
    out(f"   主窗口就绪（hwnd = {hwnd:#x}）")

    # ⚠️ 启动时本来就不会有 [eye眼] 日志 —— 那些日志是**事件驱动**的
    #    （屏幕亮灭、计时开始/暂停），程序刚起来时一件事都还没发生。
    #    所以这里只探一下管道通不通，探不到就等会儿用电源消息来确认。
    if wait_for("[eye眼]", timeout=8.0) is None:
        out("   （启动阶段还没有 [eye眼] 日志，正常 —— 那些日志是事件驱动的）")
    else:
        out("   ✅ 能读到程序日志")

    if wait_for("屏幕状态通道不可用", timeout=0.5):
        out("   ❌ 原生通道没接上（日志里有「屏幕状态通道不可用」）")
        return 1

    failures = []
    counting = False

    # ── 测试 1：短息屏，期望「未超出宽限期 → 保留进度」──
    step("② 短息屏 3 秒 → 期望「计时暂停，回来接着算」")
    off, back = fake_sleep_cycle(hwnd, 3)

    if off:
        out(f"   ✅ {off.strip()}")
    else:
        failures.append("没收到「屏幕熄灭」")
        out("   ❌ 没等到「屏幕熄灭」—— 原生 → Dart 这段就断了")

    if back:
        out(f"   ✅ {back.strip()}")
        if "只记录不处理" in back:
            out("      （App 当时在待启动页，所以只走了一遍判定、没动计时）")
        else:
            counting = True
            out("      → 主界面此刻该短暂出现「屏幕已关闭 · 计时暂停」胶囊")
    else:
        failures.append("没等到宽限期判定")
        out("   ❌ 没等到宽限期判定那行日志")

    # ── 测试 2：真实关屏（可选）──
    if real:
        step("③ 真实关一次显示器 4 秒")
        out("   这一路走 GUID_CONSOLE_DISPLAY_STATE 电源通知，")
        out("   和上面伪造的系统睡眠不是同一条通路 —— 验证的才是主力那条。")
        out("   屏幕会真的黑 4 秒，别慌。")
        time.sleep(1.0)
        off_r, back_r = real_display_cycle(hwnd, 4)
        if off_r:
            out(f"   ✅ 真关屏收到了：{off_r.strip()}")
        else:
            failures.append("真实关屏没收到电源通知")
            out("   ❌ 真关屏没收到 —— 可能是这台机器的显卡驱动不上报")
        if back_r:
            out(f"   ✅ 亮回来也收到了：{back_r.strip()}")
        else:
            failures.append("真关屏后没收到「屏幕亮起」")
            out("   ❌ 没收到「屏幕亮起」—— 通知丢了（看门狗 10 分钟后才兜底）")
        time.sleep(1.0)

    # ── 测试 3：让 App 真的在计时，重测一遍 ──
    step("④ 在「计时中」重测一遍（这才能验证计时真的没多算）")
    if not counting and auto_click:
        out("   先试着自动点一下「开始」…")
        y = auto_click_start(hwnd)
        if y is not None:
            counting = True
            out(f"   ✅ 点中了（窗口高度 {y}px 处），已进入计时")
        else:
            out("   没点中 —— 需要你手动点一下")

    if not counting:
        out("   eye眼 现在停在启动页，不计时。")
        out("   请切到 eye眼 窗口点一下「开始」——脚本最多等你 60 秒…")
        if wait_for("计时开始", timeout=60):
            counting = True
            out("   ✅ 已经在计时了，继续")
        else:
            out("   ⏭  没等到，这一步跳过（不影响 ② 的结论）")

    if counting:
        # ⚠️ 必须先让「已亮屏」涨起来再测。
        #    否则它是 0，比对就成了 0 == 0 —— 万一时钟压根没在走（永远停在 0），
        #    这一段照样会"通过"，等于什么都没验。
        out(f"   先亮屏计时 {AWAKE_WAIT} 秒，让「已亮屏」涨起来（不然后面比对没意义）…")
        time.sleep(AWAKE_WAIT)

        off2, back2 = fake_sleep_cycle(hwnd, 3)
        if back2:
            out(f"   {back2.strip()}")
            if "只记录不处理" in back2:
                out("   ⚠️  还是没在计时，跳过")
                counting = False
            elif "保留进度" in back2:
                e1, e2 = parse_elapsed(off2), parse_elapsed(back2)
                if e1 is None or e2 is None:
                    out("   ⚠️  没解析到「已亮屏」秒数，无法逐秒比对")
                else:
                    # ① 时钟有没有在走
                    if e1 < AWAKE_WAIT - 5:
                        failures.append(
                            f"计时没在走：亮屏等了 {AWAKE_WAIT} 秒，「已亮屏」才 {e1} 秒"
                        )
                        out(
                            f"   ❌ 亮屏等了 {AWAKE_WAIT} 秒，「已亮屏」却只有 {e1} 秒"
                            f" —— 计时根本没在正常走"
                        )
                    else:
                        out(f"   ✅ 计时在正常走：亮屏 {AWAKE_WAIT} 秒 → 「已亮屏」{e1} 秒")

                    # ② 黑屏那 3 秒有没有被算进去
                    gap = e2 - e1
                    if gap < 0:
                        failures.append(f"短息屏后时长反而变短：{e1} → {e2}")
                        out(f"   ❌ 熄屏前 {e1} 秒、回来后 {e2} 秒 —— 反而变短了")
                    elif gap >= 3:
                        failures.append(f"黑屏那 3 秒被算进去了：{e1} → {e2}")
                        out(
                            f"   ❌ 熄屏前 {e1} 秒、回来后 {e2} 秒 —— "
                            f"黑屏那 3 秒被加进去了"
                        )
                    elif gap <= 1:
                        out(
                            f"   ✅ 熄屏前后 {e1} → {e2} 秒（几乎没变）—— "
                            f"黑屏那 3 秒确实没算进去"
                        )
                    else:
                        out(f"   ⚠️  熄屏前后 {e1} → {e2} 秒，涨了 {gap} 秒（可能取整误差）")
            else:
                failures.append("短息屏竟然归零了")
                out("   ❌ 短息屏不该归零")

    # ── 测试 4：长息屏归零（可选）──
    if long_test:
        step("⑤ 息屏 70 秒（超过 60 秒宽限期）→ 期望「归零重来」")
        if not counting:
            out("   ⏭  当前不在计时中，这一步没意义，跳过")
        else:
            out("   这期间屏幕上不会有变化，稍等 70 秒…")
            off3, back3 = fake_sleep_cycle(hwnd, 70)
            if back3:
                out(f"   {back3.strip()}")
                e3 = parse_elapsed(back3)
                if "超出，归零" in back3:
                    if e3 in (0, None):
                        out("   ✅ 超时息屏后计时归零了")
                        out("      → 主界面该弹一条「本轮计时已重新开始」")
                    else:
                        failures.append(f"归零后时长不是 0（是 {e3}）")
                        out(f"   ❌ 归零后时长不是 0，是 {e3} 秒")
                else:
                    failures.append("超时息屏没有归零")
                    out("   ❌ 没等到归零")
            else:
                failures.append("超时息屏没有任何日志")
                out("   ❌ 连宽限期判定都没等到")

    # ── 测试 6：真·关屏超时归零（可选，--real-long）──
    if real_long:
        step("⑥ 真实关屏 70 秒（超过 60 秒宽限期）→ 期望「归零重来」")
        if not counting:
            failures.append("没在计时，「真·超时归零」这一步根本没跑到")
            out("   ❌ 当前不在计时中 —— 这一步没跑到。")
            out("      它需要你先在 eye眼 主界面点一下「开始」；")
            out("      没点的话，这次运行就等于**没验**真·超时归零。")
        else:
            out(f"   先亮屏计时 {AWAKE_WAIT} 秒，让「已亮屏」涨起来 ——")
            out("   不这么做的话它一直是 0，归零前后都是 0，等于没验。")
            time.sleep(AWAKE_WAIT)
            out()
            out("   ⚠️  接下来屏幕会**真的黑 70 秒**，别慌：")
            out("       脚本会自己把它开回来；想提前唤醒，动一下鼠标就行。")
            out()
            off6, back6 = real_display_cycle(hwnd, 70)
            if not off6:
                failures.append("真关屏 70 秒没收到「屏幕熄灭」")
                out("   ❌ 没收到「屏幕熄灭」—— 显卡驱动不上报？")
            if not back6:
                failures.append("真关屏 70 秒后没等到苏醒判定")
                out("   ❌ 没等到「息屏 N 秒」判定 —— 屏幕亮回来了吗？通知丢了？")
            else:
                out(f"   {back6.strip()}")
                e6 = parse_elapsed(back6)
                if "超出，归零" not in back6:
                    failures.append("真·超时关屏没有归零")
                    out("   ❌ 没等到「超出，归零」")
                elif e6 not in (0, None):
                    failures.append(f"真·超时归零后时长不是 0（是 {e6}）")
                    out(f"   ❌ 归零后「已亮屏」不是 0，是 {e6} 秒")
                else:
                    out("   ✅ 真·超时关屏后计时归零了")
                    out("      → 主界面该弹一条「本轮计时已重新开始」")

    # ── 结论 ──
    step("结论")
    if not failures:
        out("✅ 全部通过 —— 息屏检测的链路是通的。")
        out()
        if real_long:
            out("涵盖范围：")
            out("  · 伪造电源消息（系统睡眠那条路）")
            out("  · 真实关屏（GUID_CONSOLE_DISPLAY_STATE，主力那条路）")
            out("  · 短息屏保留进度 / 超时息屏归零 / 计时确实在走")
            out()
            out("还想再保险一层，就自己手动走一遍（可选）：")
            out("  1. 电源设置里把「关闭显示器」改成 1 分钟")
            out("  2. 主界面点「开始」，然后什么都不动")
            out("  3. 等屏幕自己黑 → 动一下鼠标，看主界面有没有出现")
            out("     「屏幕已关闭 · 计时暂停」")
        else:
            out("想验「真·超时归零」那条路（屏幕会真的黑 70 秒）：")
            out("    python D:\\dev\\verify_screen_off.py --start --real-long")
            out()
            out("想看「真实关屏」短测：python D:\\dev\\verify_screen_off.py --real")
            out("想看「超时归零」伪造版：python D:\\dev\\verify_screen_off.py --long")
    else:
        out("❌ 有项目没过：")
        for f in failures:
            out(f"   · {f}")

    logs = collected()
    if logs:
        out()
        out("─" * 62)
        out("程序日志（末尾 30 行）：")
        out("─" * 62)
        for line in logs[-30:]:
            out("  " + line)

    out()
    out("（eye眼 还在后台跑着，可以继续用）")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
