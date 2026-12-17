# -*- coding: utf-8 -*-
"""诊断：为什么脚本点不中 eye眼 的「开始」按钮。

只探测，**不点击、不挪鼠标**。看完就知道是「窗口没在前台」还是「坐标算错了」。
"""
import ctypes
import time
from ctypes import wintypes

u = ctypes.WinDLL("user32", use_last_error=True)
u.FindWindowW.restype = wintypes.HWND
u.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
u.FindWindowExW.restype = wintypes.HWND
u.FindWindowExW.argtypes = [
    wintypes.HWND, wintypes.HWND, wintypes.LPCWSTR, wintypes.LPCWSTR
]
u.GetForegroundWindow.restype = wintypes.HWND
u.WindowFromPoint.restype = wintypes.HWND
u.WindowFromPoint.argtypes = [wintypes.POINT]
u.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
u.GetClientRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
u.ClientToScreen.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.POINT)]
u.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
u.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
u.SetForegroundWindow.restype = wintypes.BOOL
u.SetForegroundWindow.argtypes = [wintypes.HWND]


def cls(h):
    b = ctypes.create_unicode_buffer(256)
    u.GetClassNameW(h, b, 256)
    return b.value


def title(h):
    b = ctypes.create_unicode_buffer(512)
    u.GetWindowTextW(h, b, 512)
    return b.value


def size(h):
    r = wintypes.RECT()
    u.GetWindowRect(h, ctypes.byref(r))
    return r


hwnd = u.FindWindowW("FLUTTER_RUNNER_WIN32_WINDOW", None)
if not hwnd:
    raise SystemExit("eye眼 没在跑 —— 先启动它再跑本脚本")

print("主窗口      :", hwnd)
print("  可见      :", bool(u.IsWindowVisible(hwnd)))
print("  标题      :", repr(title(hwnd)))

view = u.FindWindowExW(hwnd, None, "FLUTTERVIEW", None)
print("渲染子窗口  :", view, "| 类名:", cls(view) if view else "(没找到)")
target = view or hwnd

r = size(hwnd)
print(f"窗口矩形    : ({r.left},{r.top}) - ({r.right},{r.bottom})"
      f"  = {r.right - r.left} x {r.bottom - r.top}")

cr = wintypes.RECT()
u.GetClientRect(hwnd, ctypes.byref(cr))
print(f"主窗口客户区: {cr.right - cr.left} x {cr.bottom - cr.top}")

vr = wintypes.RECT()
u.GetClientRect(target, ctypes.byref(vr))
vw, vh = vr.right - vr.left, vr.bottom - vr.top
print(f"view 客户区 : {vw} x {vh}")

fg = u.GetForegroundWindow()
print()
print("当前前台窗口:", fg)
print("  类名      :", cls(fg))
print("  标题      :", repr(title(fg)))
print("  eye眼在前台吗:", fg in (hwnd, view))

print()
print("--- 试着激活 eye眼 ---")
ok = u.SetForegroundWindow(hwnd)
time.sleep(0.6)
fg2 = u.GetForegroundWindow()
print("SetForegroundWindow 返回:", bool(ok))
print("激活后前台  :", fg2, "| 类名:", cls(fg2))
print("现在 eye眼在前台吗:", fg2 in (hwnd, view))

print()
print("--- 屏幕那个点上到底是谁 ---")
for pct in (88, 80, 70, 60, 50):
    pt = wintypes.POINT(vw // 2, vh * pct // 100)
    u.ClientToScreen(target, ctypes.byref(pt))
    h2 = u.WindowFromPoint(pt)
    print(f"  竖线 {pct:>2}%  -> 屏幕({pt.x},{pt.y}) 上是 {h2} [{cls(h2)}]"
          f"  {'✅ 是 eye眼' if h2 in (hwnd, view) else '❌ 不是 eye眼'}")

print()
print("注意：Windows 只允许**前台进程**抢前台。")
print("如果上面「激活后前台」仍然不是 eye眼，那说明 SetForegroundWindow 被系统拒绝了 ——")
print("这才是脚本点不中的真正原因（点击落到了别的窗口上）。")
