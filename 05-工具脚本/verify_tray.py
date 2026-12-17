# -*- coding: utf-8 -*-
"""
托盘版自检脚本（2026-09-16 加）。

干三件事，全自动、不用人盯着点：
  1. 启动 Release 版 eye眼
  2. 给它发一个 WM_CLOSE（等于用户点了右上角的 ×）
     然后看窗口是不是「藏起来了但进程还活着」—— 这就是「缩到托盘」
  3. 再启动第二个实例，看它是不是老老实实退出、
     并且把第一个实例的窗口从托盘里叫了回来（单实例保护）
  4. 最后读注册表，确认开机自启那条 Run 项已经写上

用完会把测试进程关掉。

用法：python D:\\dev\\verify_tray.py
"""

import ctypes
import json
import os
import subprocess
import sys
import time
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

EXE = r"D:\dev\eye\build\windows\x64\runner\Release\eye.exe"
WINDOW_CLASS = "FLUTTER_RUNNER_WIN32_WINDOW"
WM_CLOSE = 0x0010

# ⚠️ 64 位句柄必须显式声明返回类型，否则会被截断成 32 位
user32.FindWindowW.restype = wintypes.HWND
user32.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
user32.IsWindowVisible.restype = wintypes.BOOL
user32.IsWindowVisible.argtypes = [wintypes.HWND]

TH32CS_SNAPPROCESS = 0x00000002
PROCESS_TERMINATE = 0x0001


class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", wintypes.DWORD),
        ("cntUsage", wintypes.DWORD),
        ("th32ProcessID", wintypes.DWORD),
        ("th32DefaultHeapID", ctypes.POINTER(ctypes.c_ulong)),
        ("th32ModuleID", wintypes.DWORD),
        ("cntThreads", wintypes.DWORD),
        ("th32ParentProcessID", wintypes.DWORD),
        ("pcPriClassBase", ctypes.c_long),
        ("dwFlags", wintypes.DWORD),
        ("szExeFile", ctypes.c_wchar * 260),
    ]


kernel32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
kernel32.Process32FirstW.argtypes = [
    wintypes.HANDLE,
    ctypes.POINTER(PROCESSENTRY32W),
]
kernel32.Process32NextW.argtypes = [
    wintypes.HANDLE,
    ctypes.POINTER(PROCESSENTRY32W),
]
kernel32.OpenProcess.restype = wintypes.HANDLE


def eye_pids():
    """列出所有 eye.exe 的进程号"""
    snap = kernel32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    entry = PROCESSENTRY32W()
    entry.dwSize = ctypes.sizeof(PROCESSENTRY32W)
    pids = []
    if kernel32.Process32FirstW(snap, ctypes.byref(entry)):
        while True:
            if entry.szExeFile.lower() == "eye.exe":
                pids.append(entry.th32ProcessID)
            if not kernel32.Process32NextW(snap, ctypes.byref(entry)):
                break
    kernel32.CloseHandle(snap)
    return pids


def kill_all():
    for pid in eye_pids():
        h = kernel32.OpenProcess(PROCESS_TERMINATE, False, pid)
        if h:
            kernel32.TerminateProcess(h, 0)
            kernel32.CloseHandle(h)


def window_state():
    hwnd = user32.FindWindowW(WINDOW_CLASS, None)
    if not hwnd:
        return None, None
    return hwnd, bool(user32.IsWindowVisible(hwnd))


def check(label, ok, detail=""):
    mark = "OK  " if ok else "失败"
    print(f"  [{mark}] {label}" + (f" —— {detail}" if detail else ""))
    return ok


def main():
    if not os.path.exists(EXE):
        print(f"找不到 {EXE}，先编译：flutter build windows --release")
        return 1

    print("准备：关掉所有已经跑着的 eye眼")
    kill_all()
    time.sleep(1)

    print("\n① 启动 Release 版")
    subprocess.Popen([EXE], close_fds=True)
    time.sleep(6)
    pids = eye_pids()
    results = [check("进程起来了", len(pids) == 1, f"pid={pids}")]
    hwnd, visible = window_state()
    results.append(check("窗口找得到且可见", hwnd is not None and visible))

    print("\n② 发一个 WM_CLOSE（= 用户点右上角的 ×）")
    user32.PostMessageW(hwnd, WM_CLOSE, 0, 0)
    time.sleep(2)
    hwnd2, visible2 = window_state()
    results.append(
        check(
            "窗口缩起来了（没退出）",
            len(eye_pids()) == 1 and hwnd2 == hwnd and not visible2,
            f"进程数={len(eye_pids())}，可见={visible2}",
        )
    )

    print("\n③ 再启动第二个实例（模拟又双击了一次桌面图标）")
    subprocess.Popen([EXE], close_fds=True)
    time.sleep(6)
    hwnd3, visible3 = window_state()
    results.append(
        check(
            "没有开出第二个进程",
            len(eye_pids()) == 1,
            f"进程数={len(eye_pids())}",
        )
    )
    results.append(
        check("第一个窗口被叫回来了", bool(visible3), f"可见={visible3}")
    )

    print("\n④ 开机自启的注册表项")
    try:
        import winreg

        key = winreg.OpenKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Run",
        )
        value, _ = winreg.QueryValueEx(key, "eye眼")
        winreg.CloseKey(key)
        results.append(
            check(
                "Run 项已写上",
                os.path.normcase(value.strip('"')) == os.path.normcase(EXE),
                value,
            )
        )
    except FileNotFoundError:
        results.append(check("Run 项已写上", False, "注册表里没有 eye眼 这一条"))
    except OSError as e:
        results.append(check("Run 项已写上", False, str(e)))

    print("\n清理：关掉测试用的进程")
    kill_all()
    time.sleep(1)
    results.append(check("进程已全部退出", len(eye_pids()) == 0))

    ok = all(results)
    print(f"\n{'全部通过 ✅' if ok else '有项目没通过 ❌'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
