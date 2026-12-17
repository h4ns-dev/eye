# -*- coding: utf-8 -*-
"""读回刚才创建的快捷方式，确认目标路径与 AUMID 都写对了。

验证点：
  1. 目标指向 Release 版的 eye.exe
  2. PKEY_AppUserModel_ID == "eye眼"（系统通知的身份标识）
     这一项错了的话，轻度提醒的 Windows 通知会被静默丢弃。
"""

import ctypes
import os
from ctypes import POINTER, byref, c_int, c_void_p, c_wchar_p, wintypes

import make_shortcut as ms

# IShellLinkW::GetPath 的下标
SL_GET_PATH = 3

# IPropertyStore::GetValue 的下标
PS_GET_VALUE = 5

# IPersistFile::{Load, Save} 的下标
PF_LOAD = 5

STGM_READ = 0

MAX_PATH = 260


def read_back(lnk_path):
    ole32 = ms.ole32
    ole32.CoInitialize(None)

    shell_link = c_void_p()
    hr = ole32.CoCreateInstance(
        byref(ms.CLSID_SHELL_LINK),
        None,
        1,
        byref(ms.IID_SHELL_LINK_W),
        byref(shell_link),
    )
    ms.check(hr, "CoCreateInstance")

    # ── 必须先把 .lnk 文件 Load 进来，否则 GetPath 拿到的是空壳 ──
    persist = c_void_p()
    hr = ms.vtbl_call(
        shell_link,
        ms.SL_QUERY_INTERFACE,
        [POINTER(ms.GUID), POINTER(c_void_p)],
        byref(ms.IID_PERSIST_FILE),
        byref(persist),
    )
    ms.check(hr, "QueryInterface(IPersistFile)")

    hr = ms.vtbl_call(
        persist, PF_LOAD, [ctypes.c_wchar_p, wintypes.DWORD], lnk_path, STGM_READ
    )
    ms.check(hr, "IPersistFile::Load")

    # ── 目标路径 ──
    buf = ctypes.create_unicode_buffer(MAX_PATH)
    hr = ms.vtbl_call(
        shell_link,
        SL_GET_PATH,
        [ctypes.c_wchar_p, c_int, c_void_p, wintypes.DWORD],
        buf,
        MAX_PATH,
        None,
        0,
    )
    ms.check(hr, "IShellLink::GetPath")
    target = buf.value

    # ── AUMID ──
    store = c_void_p()
    hr = ms.vtbl_call(
        shell_link,
        ms.SL_QUERY_INTERFACE,
        [POINTER(ms.GUID), POINTER(c_void_p)],
        byref(ms.IID_PROPERTY_STORE),
        byref(store),
    )
    ms.check(hr, "QueryInterface(IPropertyStore)")

    pv = ms.PROPVARIANT()
    hr = ms.vtbl_call(
        store,
        PS_GET_VALUE,
        [POINTER(ms.PROPERTYKEY), POINTER(ms.PROPVARIANT)],
        byref(ms.PKEY_APP_USER_MODEL_ID),
        byref(pv),
    )

    if hr < 0:
        aumid = f"<读取失败 0x{hr & 0xFFFFFFFF:08X}>"
    elif pv.vt != ms.VT_LPWSTR:
        aumid = f"<类型不是 VT_LPWSTR，而是 {pv.vt}>"
    elif not pv.pwszVal:
        aumid = "<空>"
    else:
        aumid = ctypes.wstring_at(pv.pwszVal)

    return target, aumid


def main():
    expected_target = r"D:\dev\eye\build\windows\x64\runner\Release\eye.exe"
    expected_aumid = "eye眼"

    links = [
        r"D:\Desktop\eye眼.lnk",
        os.path.join(
            os.path.expanduser("~"),
            "AppData",
            "Roaming",
            "Microsoft",
            "Windows",
            "Start Menu",
            "Programs",
            "eye眼.lnk",
        ),
    ]

    ok = True
    for lnk in links:
        print(f"\n{lnk}")
        if not os.path.exists(lnk):
            print("  [X] 文件不存在")
            ok = False
            continue

        target, aumid = read_back(lnk)
        t_ok = target.lower() == expected_target.lower()
        a_ok = aumid == expected_aumid

        print(f"  {'[OK]' if t_ok else '[X] '} 目标  {target}")
        print(f"  {'[OK]' if a_ok else '[X] '} AUMID {aumid!r}")

        if not t_ok or not a_ok:
            ok = False

    print("\n" + ("全部通过" if ok else "有项目不合格，见上面 [X]"))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
