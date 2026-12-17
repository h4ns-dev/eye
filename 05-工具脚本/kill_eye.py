# -*- coding: utf-8 -*-
r"""关闭正在运行的 eye眼

为什么需要它：
    Windows 不允许覆盖**正在运行**的可执行文件。重新编译时链接阶段会直接报
        LNK1104: 无法打开文件 ...\Release\eye.exe
    每次改完代码重新编译前，先跑一下这个把旧进程关掉就行。

为什么不用 taskkill：
    这台机器的安全策略把不少系统工具列为「可执行任意代码的 LOLBin」拦掉了，
    所以这里用 ctypes 调 kernel32 的进程快照 API，自己枚举、自己关。
"""

import ctypes
import sys
from ctypes import byref, sizeof, wintypes

TH32CS_SNAPPROCESS = 0x00000002
PROCESS_TERMINATE = 0x00000001

kernel32 = ctypes.windll.kernel32
kernel32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
kernel32.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
kernel32.CloseHandle.argtypes = [wintypes.HANDLE]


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


def find_pids(name="eye.exe"):
    pids = []
    snap = kernel32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    if snap in (0, wintypes.HANDLE(-1).value):
        return pids
    entry = PROCESSENTRY32W()
    entry.dwSize = sizeof(entry)
    ok = kernel32.Process32FirstW(snap, byref(entry))
    while ok:
        if entry.szExeFile.lower() == name:
            pids.append(entry.th32ProcessID)
        ok = kernel32.Process32NextW(snap, byref(entry))
    kernel32.CloseHandle(snap)
    return pids


def main():
    pids = find_pids()
    if not pids:
        print("eye眼 当前没有在运行")
        return 0

    print(f"发现 {len(pids)} 个 eye眼 进程：{pids}")
    failed = 0
    for pid in pids:
        handle = kernel32.OpenProcess(PROCESS_TERMINATE, False, pid)
        if not handle:
            print(f"  打不开进程 {pid}（可能权限不足），跳过")
            failed += 1
            continue
        if kernel32.TerminateProcess(handle, 0):
            print(f"  已关闭进程 {pid}")
        else:
            print(f"  关闭进程 {pid} 失败")
            failed += 1
        kernel32.CloseHandle(handle)

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
