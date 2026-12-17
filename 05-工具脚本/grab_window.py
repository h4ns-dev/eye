# -*- coding: utf-8 -*-
"""把 eye眼 的窗口截下来存成 PNG；顺带提供一个「强行激活窗口」的函数。

两种抓法：
  - `printwindow`：`PrintWindow(PW_RENDERFULLCONTENT)`。**对 Flutter 无效** ——
    Flutter 的内容是 D3D/DComp 渲染的，不在窗口 DC 里，只能抓到窗口底色。
  - `screen`（默认）：先把窗口强行拉到前台，再从屏幕 DC 直接 BitBlt。
    读的是最终合成结果，Flutter 的内容抓得到。

⚠️ `force_foreground()` 是重点：Windows 只允许**前台进程**调
`SetForegroundWindow`，后台脚本调用会被**静默拒绝**（返回 False，前台纹丝不动）。
经典绕法是把本线程的输入队列「挂」到当前前台线程上，让系统觉得我们是一伙的。
"""
import ctypes
import sys
import time
from ctypes import wintypes

from PIL import Image

u = ctypes.WinDLL("user32", use_last_error=True)
g = ctypes.WinDLL("gdi32", use_last_error=True)
k = ctypes.WinDLL("kernel32", use_last_error=True)

u.FindWindowW.restype = wintypes.HWND
u.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
u.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
u.GetWindowDC.restype = wintypes.HDC
u.GetWindowDC.argtypes = [wintypes.HWND]
u.GetDC.restype = wintypes.HDC
u.GetDC.argtypes = [wintypes.HWND]
u.ReleaseDC.argtypes = [wintypes.HWND, wintypes.HDC]
u.PrintWindow.argtypes = [wintypes.HWND, wintypes.HDC, wintypes.UINT]
u.GetForegroundWindow.restype = wintypes.HWND
u.GetWindowThreadProcessId.restype = wintypes.DWORD
u.GetWindowThreadProcessId.argtypes = [
    wintypes.HWND, ctypes.POINTER(wintypes.DWORD)
]
u.AttachThreadInput.restype = wintypes.BOOL
u.AttachThreadInput.argtypes = [wintypes.DWORD, wintypes.DWORD, wintypes.BOOL]
u.SetForegroundWindow.restype = wintypes.BOOL
u.SetForegroundWindow.argtypes = [wintypes.HWND]
u.BringWindowToTop.argtypes = [wintypes.HWND]
u.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]
k.GetCurrentThreadId.restype = wintypes.DWORD

g.CreateCompatibleDC.restype = wintypes.HDC
g.CreateCompatibleDC.argtypes = [wintypes.HDC]
g.CreateCompatibleBitmap.restype = wintypes.HBITMAP
g.CreateCompatibleBitmap.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int]
g.SelectObject.restype = wintypes.HGDIOBJ
g.SelectObject.argtypes = [wintypes.HDC, wintypes.HGDIOBJ]
g.DeleteObject.argtypes = [wintypes.HGDIOBJ]
g.DeleteDC.argtypes = [wintypes.HDC]
g.BitBlt.argtypes = [
    wintypes.HDC, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,
    wintypes.HDC, ctypes.c_int, ctypes.c_int, wintypes.DWORD,
]
g.GetDIBits.argtypes = [
    wintypes.HDC, wintypes.HBITMAP, wintypes.UINT, wintypes.UINT, ctypes.c_void_p,
    ctypes.c_void_p, wintypes.UINT,
]

SRCCOPY = 0x00CC0020
DIB_RGB_COLORS = 0
SW_RESTORE = 9


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [
        ("biSize", wintypes.DWORD),
        ("biWidth", ctypes.c_long),
        ("biHeight", ctypes.c_long),
        ("biPlanes", wintypes.WORD),
        ("biBitCount", wintypes.WORD),
        ("biCompression", wintypes.DWORD),
        ("biSizeImage", wintypes.DWORD),
        ("biXPelsPerMeter", ctypes.c_long),
        ("biYPelsPerMeter", ctypes.c_long),
        ("biClrUsed", wintypes.DWORD),
        ("biClrImportant", wintypes.DWORD),
    ]


def force_foreground(hwnd):
    """把窗口强行拉到前台。返回是否成功。

    ⚠️ 见文件头的说明：不挂输入队列的话，后台进程调 SetForegroundWindow
    会被系统**静默拒绝**（这是脚本点不中按钮的真正原因 —— 点击都落到了别处）。
    """
    if u.GetForegroundWindow() == hwnd:
        return True
    fg = u.GetForegroundWindow()
    t_fg = u.GetWindowThreadProcessId(fg, None) if fg else 0
    t_me = k.GetCurrentThreadId()
    attached = False
    if t_fg and t_fg != t_me:
        attached = bool(u.AttachThreadInput(t_fg, t_me, True))
    try:
        u.ShowWindow(hwnd, SW_RESTORE)
        u.BringWindowToTop(hwnd)
        u.SetForegroundWindow(hwnd)
        time.sleep(0.25)
    finally:
        if attached:
            u.AttachThreadInput(t_fg, t_me, False)
    return u.GetForegroundWindow() == hwnd


def grab(hwnd, via_printwindow=False):
    r = wintypes.RECT()
    u.GetWindowRect(hwnd, ctypes.byref(r))
    w, h = r.right - r.left, r.bottom - r.top

    src = u.GetWindowDC(hwnd) if via_printwindow else u.GetDC(None)
    mem = g.CreateCompatibleDC(src)
    bmp = g.CreateCompatibleBitmap(src, w, h)
    old = g.SelectObject(mem, bmp)

    if via_printwindow:
        u.PrintWindow(hwnd, mem, 2)      # 2 = PW_RENDERFULLCONTENT
    else:
        g.BitBlt(mem, 0, 0, w, h, src, r.left, r.top, SRCCOPY)

    bi = BITMAPINFOHEADER()
    bi.biSize = ctypes.sizeof(BITMAPINFOHEADER)
    bi.biWidth = w
    bi.biHeight = -h                     # 负数 = 从上往下的行序
    bi.biPlanes = 1
    bi.biBitCount = 32
    bi.biCompression = 0                 # BI_RGB
    buf = ctypes.create_string_buffer(w * h * 4)
    g.GetDIBits(mem, bmp, 0, h, buf, ctypes.byref(bi), DIB_RGB_COLORS)

    g.SelectObject(mem, old)
    g.DeleteObject(bmp)
    g.DeleteDC(mem)
    u.ReleaseDC(hwnd if via_printwindow else None, src)

    img = Image.frombuffer("RGB", (w, h), buf, "raw", "BGRX", 0, 1)
    return img.copy(), (r.left, r.top, w, h)


def colour_count(img, limit=12):
    """大致数一下图里有几种颜色（用来判断是不是"一片纯色"）"""
    small = img.resize((160, 90))
    return len(set(small.getdata())), small


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    out_path = args[0] if args else r"D:\dev\_shot.png"
    via_pw = "--printwindow" in sys.argv

    hwnd = u.FindWindowW("FLUTTER_RUNNER_WIN32_WINDOW", None)
    if not hwnd:
        raise SystemExit("eye眼 没在跑")

    if not via_pw:
        ok = force_foreground(hwnd)
        print("强行激活窗口:", "✅ 成功" if ok else "❌ 失败（前台仍是别的窗口）")
        time.sleep(0.4)

    img, rect = grab(hwnd, via_printwindow=via_pw)
    img.save(out_path)
    n, _ = colour_count(img)

    print(f"已保存: {out_path}")
    print(f"方式  : {'PrintWindow' if via_pw else '屏幕 BitBlt（已强制激活）'}")
    print(f"窗口  : 左上角 ({rect[0]},{rect[1]})  尺寸 {rect[2]}x{rect[3]}")
    print(f"配色数: {n} 种" + ("  ⚠️ 像是一片纯色，八成没抓到内容" if n < 8 else "  ✅ 有内容"))


if __name__ == "__main__":
    main()
