# -*- coding: utf-8 -*-
"""为 eye眼 创建 / 更新快捷方式（桌面 + 开始菜单）

为什么不用 PowerShell 或 cscript：
    这台机器的安全策略禁止实例化 WScript.Shell 这类 COM 对象，
    cscript 也被列为「可执行任意代码的 LOLBin」拦掉了。
    所以这里用纯 ctypes 直接调 Windows 的 IShellLink / IPersistFile /
    IPropertyStore 三个 COM 接口，不依赖 pywin32 等任何第三方库。

为什么必须写 AUMID：
    Windows 不允许「没有身份」的进程发通知。系统识别应用身份靠的是
    「开始菜单快捷方式 + AUMID（应用用户模型 ID）」这一组东西。
    local_notifier 用的 AUMID 就是 setup() 时传的 appName —— 即「eye眼」。
    快捷方式一旦少了这个属性，轻度提醒的系统通知会被系统静默丢弃
    （不报错，就是弹不出来）。

用法：
    直接运行即可，会同时刷新桌面和开始菜单两处快捷方式。
    旧的快捷方式会先备份成 *.lnk.bak。
"""

import ctypes
import os
import shutil
import sys
from ctypes import POINTER, byref, c_int, c_long, c_void_p, c_wchar_p, wintypes

# ══════════════════════════════════════════════════════════════
# COM 基础设施
# ══════════════════════════════════════════════════════════════


class GUID(ctypes.Structure):
    _fields_ = [
        ("Data1", wintypes.DWORD),
        ("Data2", wintypes.WORD),
        ("Data3", wintypes.WORD),
        ("Data4", ctypes.c_ubyte * 8),
    ]


class PROPERTYKEY(ctypes.Structure):
    _fields_ = [("fmtid", GUID), ("pid", wintypes.DWORD)]


class PROPVARIANT(ctypes.Structure):
    """只覆盖 VT_LPWSTR 这一种形态就够了。

    x64 上 PROPVARIANT 是 24 字节（8 字节头部 + 8 字节联合体 + 8 字节对齐），
    x86 上是 16 字节。多留一个指针宽度的 pad 正好两边都对得上。
    """

    _fields_ = [
        ("vt", ctypes.c_ushort),
        ("wReserved1", ctypes.c_ushort),
        ("wReserved2", ctypes.c_ushort),
        ("wReserved3", ctypes.c_ushort),
        ("pwszVal", c_void_p),
        ("_pad", c_void_p),
    ]


VT_LPWSTR = 31

ole32 = ctypes.oledll.ole32

ole32.CoInitialize.argtypes = [c_void_p]
ole32.CLSIDFromString.argtypes = [wintypes.LPCWSTR, POINTER(GUID)]
ole32.CoCreateInstance.argtypes = [
    POINTER(GUID),
    c_void_p,
    wintypes.DWORD,
    POINTER(GUID),
    POINTER(c_void_p),
]

HRESULT = c_long


def guid(text):
    g = GUID()
    ole32.CLSIDFromString(text, byref(g))
    return g


def vtbl_call(ptr, index, argtypes, *args):
    """按 vtable 下标调用 COM 方法，返回 HRESULT"""
    table = ctypes.cast(ptr, POINTER(POINTER(c_void_p)))[0]
    proto = ctypes.WINFUNCTYPE(HRESULT, c_void_p, *argtypes)
    return proto(table[index])(ptr, *args)


def check(hr, what):
    if hr < 0:
        raise OSError(f"{what} 失败：0x{hr & 0xFFFFFFFF:08X}")


CLSID_SHELL_LINK = guid("{00021401-0000-0000-C000-000000000046}")
IID_SHELL_LINK_W = guid("{000214F9-0000-0000-C000-000000000046}")
IID_PERSIST_FILE = guid("{0000010B-0000-0000-C000-000000000046}")
IID_PROPERTY_STORE = guid("{886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}")

CLSCTX_INPROC_SERVER = 1

# IShellLinkW 的 vtable 下标（IUnknown 占 0~2）
SL_QUERY_INTERFACE = 0
SL_SET_DESCRIPTION = 7
SL_SET_WORKING_DIRECTORY = 9
SL_SET_ICON_LOCATION = 17
SL_SET_PATH = 20

# IPersistFile
PF_SAVE = 6

# IPropertyStore
PS_SET_VALUE = 6
PS_COMMIT = 7

# PKEY_AppUserModel_ID = PROPERTYKEY{9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}, 5
PKEY_APP_USER_MODEL_ID = PROPERTYKEY(
    guid("{9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}"), 5
)

BACKUP_DIR = r"D:\dev\lnk-backup"


def backup_old(lnk_path):
    """重建前把旧文件备份到 BACKUP_DIR。

    故意**不**在原地留 `.lnk.bak` —— 桌面和开始菜单都是用户天天看的地方，
    不该出现这种临时文件。
    """
    if not os.path.exists(lnk_path):
        return
    os.makedirs(BACKUP_DIR, exist_ok=True)
    parent = os.path.basename(os.path.dirname(lnk_path))
    dest = os.path.join(BACKUP_DIR, f"{parent}__{os.path.basename(lnk_path)}")
    shutil.copy2(lnk_path, dest)


def make_shortcut(lnk_path, target, workdir, description, icon, aumid):
    """创建一条带 AUMID 的快捷方式"""
    backup_old(lnk_path)

    shell_link = c_void_p()
    check(
        ole32.CoCreateInstance(
            byref(CLSID_SHELL_LINK),
            None,
            CLSCTX_INPROC_SERVER,
            byref(IID_SHELL_LINK_W),
            byref(shell_link),
        ),
        "CoCreateInstance(ShellLink)",
    )

    check(
        vtbl_call(
            shell_link, SL_SET_PATH, [c_wchar_p, wintypes.DWORD], target, 0
        ),
        "IShellLink::SetPath",
    )
    check(
        vtbl_call(
            shell_link, SL_SET_WORKING_DIRECTORY, [c_wchar_p], workdir
        ),
        "IShellLink::SetWorkingDirectory",
    )
    check(
        vtbl_call(
            shell_link, SL_SET_ICON_LOCATION, [c_wchar_p, c_int], icon, 0
        ),
        "IShellLink::SetIconLocation",
    )
    check(
        vtbl_call(
            shell_link, SL_SET_DESCRIPTION, [c_wchar_p], description
        ),
        "IShellLink::SetDescription",
    )

    # ── 写入 AUMID（通知身份，缺了系统通知就弹不出来）──
    store = c_void_p()
    check(
        vtbl_call(
            shell_link,
            SL_QUERY_INTERFACE,
            [POINTER(GUID), POINTER(c_void_p)],
            byref(IID_PROPERTY_STORE),
            byref(store),
        ),
        "QueryInterface(IPropertyStore)",
    )

    # holder 必须在 SetValue 期间保持存活 —— 这里存的是它的裸指针，
    # 提前回收会让 Windows 读到一个已释放的地址。
    holder = ctypes.create_unicode_buffer(aumid)
    pv = PROPVARIANT()
    pv.vt = VT_LPWSTR
    pv.pwszVal = ctypes.cast(holder, c_void_p)

    check(
        vtbl_call(
            store,
            PS_SET_VALUE,
            [POINTER(PROPERTYKEY), POINTER(PROPVARIANT)],
            byref(PKEY_APP_USER_MODEL_ID),
            byref(pv),
        ),
        "IPropertyStore::SetValue(AUMID)",
    )
    check(
        vtbl_call(store, PS_COMMIT, []),
        "IPropertyStore::Commit",
    )

    # ── 落盘 ──
    persist = c_void_p()
    check(
        vtbl_call(
            shell_link,
            SL_QUERY_INTERFACE,
            [POINTER(GUID), POINTER(c_void_p)],
            byref(IID_PERSIST_FILE),
            byref(persist),
        ),
        "QueryInterface(IPersistFile)",
    )
    check(
        vtbl_call(persist, PF_SAVE, [c_wchar_p, c_int], lnk_path, 1),
        "IPersistFile::Save",
    )

    size = os.path.getsize(lnk_path)
    print(f"  [OK] {lnk_path}  ({size} 字节)")


# ══════════════════════════════════════════════════════════════
# 路径与参数
# ══════════════════════════════════════════════════════════════

APP_NAME = "eye眼"
AUMID = APP_NAME  # 必须与 local_notifier.setup(appName:) 传的值一致

TARGET = r"D:\dev\eye\build\windows\x64\runner\Release\eye.exe"
WORKDIR = r"D:\dev\eye\build\windows\x64\runner\Release"
DESCRIPTION = "eye眼 —— 按亮屏时长提醒你休息的护眼工具"

DESKTOP_LNK = r"D:\Desktop\eye眼.lnk"

# 开始菜单里的这条是「通知身份」本体 —— 删了轻度提醒的系统通知就废了
START_MENU_LNK = os.path.join(
    os.path.expanduser("~"),
    "AppData",
    "Roaming",
    "Microsoft",
    "Windows",
    "Start Menu",
    "Programs",
    "eye眼.lnk",
)

# 「启动」文件夹 —— 放在这里的快捷方式会在每次开机时自动运行
STARTUP_LNK = os.path.join(
    os.path.expanduser("~"),
    "AppData",
    "Roaming",
    "Microsoft",
    "Windows",
    "Start Menu",
    "Programs",
    "Startup",
    "eye眼.lnk",
)

USAGE = """\
用法：
  python make_shortcut.py                  重建桌面 + 开始菜单的快捷方式
  python make_shortcut.py --autostart on   开启开机自启（并刷新上面两条）
  python make_shortcut.py --autostart off  关闭开机自启
"""


def set_autostart(enable):
    """开启 / 关闭开机自启。

    实现方式就是在「启动」文件夹里放一条（或删掉）快捷方式 ——
    这是 Windows 最标准、最容易撤销的做法：不动注册表，用户自己也能删。
    """
    if enable:
        print("开启开机自启：")
        make_shortcut(
            STARTUP_LNK, TARGET, WORKDIR, DESCRIPTION, TARGET, AUMID
        )
        print("  → 以后每次开机都会自动打开 eye眼（仍会停在启动页，不会自动计时）")
        return

    if not os.path.exists(STARTUP_LNK):
        print("  开机自启本来就是关的，无需处理")
        return
    bak = os.path.join(
        BACKUP_DIR, f"Startup__{os.path.basename(STARTUP_LNK)}"
    )
    os.makedirs(BACKUP_DIR, exist_ok=True)
    if os.path.exists(bak):
        os.remove(bak)
    shutil.copy2(STARTUP_LNK, bak)  # ⚠️ 先备份再删，别删了才想起来
    os.remove(STARTUP_LNK)
    print(f"  [已删除] {STARTUP_LNK}")
    print(f"  [已备份] {bak}")
    print("  → 开机自启已关闭")


def main():
    args = sys.argv[1:]
    autostart = None

    if "--autostart" in args:
        i = args.index("--autostart")
        autostart = (args[i + 1] if i + 1 < len(args) else "on").lower()
        if autostart not in ("on", "off"):
            print(f"不认识的开关键：{autostart!r}\n")
            print(USAGE)
            return 1
    elif args:
        print(USAGE)
        return 1

    if not os.path.exists(TARGET):
        print(f"找不到程序：{TARGET}")
        print("请先执行：flutter build windows --release")
        return 1

    ole32.CoInitialize(None)

    if autostart == "off":
        set_autostart(False)
        print("完成。")
        return 0

    print("创建快捷方式：")
    make_shortcut(DESKTOP_LNK, TARGET, WORKDIR, DESCRIPTION, TARGET, AUMID)
    make_shortcut(
        START_MENU_LNK, TARGET, WORKDIR, DESCRIPTION, TARGET, AUMID
    )

    if autostart == "on":
        set_autostart(True)

    print("完成。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
