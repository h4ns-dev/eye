# -*- coding: utf-8 -*-
"""
修复 Flutter Windows 构建时 .plugin_symlinks 出错的问题。

━━━ 这台机器上的真实表现（2026-09-14 实测确认）━━━

Flutter 打 Windows 包时会为每个插件在
    windows/flutter/ephemeral/.plugin_symlinks/<插件名>
建一个软链接，指向 pub 缓存里的插件源码。

但本机调用 CreateSymbolicLinkW **会静默失败** —— 不报错、不抛异常，
而是在那个位置留下一个【普通空目录】（实测：attrs=0x10，reparse tag=0x0）。
官方文档说这需要「开发者模式」或管理员权限，本机两者都没有，
于是系统把创建请求"吃"掉了。

后果有两个，都会让构建挂掉：
  1. CMake 顺着这个链接找不到插件的 CMakeLists.txt → 构建失败；
  2. 若残留了普通目录，Dart 的 Link.existsSync() 会认为"链接不存在"，
     于是继续尝试创建 —— 但路径确实被占着，报 errno 183
     （"当文件已存在时，无法创建该文件"）。

━━━ 本脚本做的事 ━━━

  1. 读 .flutter-plugins-dependencies，拿到 windows 平台需要哪些插件；
  2. 清掉 .plugin_symlinks 下的残留（区分"重解析点"和"普通空目录"；
     断链的 junction 也能正确摘掉，不会跟随链接误删 pub 缓存）；
  3. 改用 **junction（目录联接）** 接上。junction 不需要管理员权限，
     也不需要开发者模式，而且 Dart 会把它识别为 link
     （Link.existsSync() == true），于是 Flutter 会跳过创建。

━━━ 什么时候要重跑 ━━━

⚠️ Flutter 只在【插件列表发生变化】时才会清空重建这个目录
   （见 flutter_tools 的 _createPlatformPluginSymlinks，force=true 时会
    deleteIfExists 整个目录）。也就是说：
       每新增或删除一个原生插件 → 这个目录会被推倒重来 → 需要重跑本脚本。

用法（幂等，随时可以重跑）：
    python D:\\dev\\fix_plugin_links.py
    python D:\\dev\\fix_plugin_links.py D:\\dev\\eye      # 指定项目根目录

想彻底摆脱这个脚本：打开 Windows「开发人员模式」
（设置 → 系统 → 开发者选项，或运行 `start ms-settings:developers`），
之后系统允许普通用户创建真符号链接，Flutter 就能自己搞定。
"""

import ctypes
import json
import os
import shutil
import sys

DEFAULT_PROJECT = r"D:\dev\eye"

FILE_ATTRIBUTE_REPARSE_POINT = 0x400


def remove_any(path):
    """删除路径，且【不跟随链接】——断链的 junction 也能正确删除。"""
    st = os.lstat(path)
    if st.st_file_attributes & FILE_ATTRIBUTE_REPARSE_POINT:
        # 是链接 / junction：用 RemoveDirectoryW 直接摘掉重解析点本身
        ok = ctypes.windll.kernel32.RemoveDirectoryW(ctypes.c_wchar_p(path))
        if not ok:
            raise OSError("RemoveDirectoryW 失败: %s" % path)
        return "removed link"
    # 普通目录
    shutil.rmtree(path)
    return "removed dir"


def is_good_link(path, target):
    """路径是否已经是"指向 target 的有效链接"。"""
    if not os.path.lexists(path):
        return False
    st = os.lstat(path)
    if not (st.st_file_attributes & FILE_ATTRIBUTE_REPARSE_POINT):
        return False
    try:
        pointed = os.path.normpath(os.readlink(path).lstrip("\\?\\"))
    except OSError:
        return False
    return pointed.lower() == os.path.normpath(target).lower()


def main():
    project = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_PROJECT
    deps_file = os.path.join(project, ".flutter-plugins-dependencies")
    symlink_dir = os.path.join(project, "windows", "flutter", "ephemeral", ".plugin_symlinks")

    if not os.path.isfile(deps_file):
        print("找不到 %s" % deps_file)
        print("请先在项目目录执行一次：flutter pub get")
        return 1

    with open(deps_file, encoding="utf-8") as f:
        deps = json.load(f)

    plugins = deps.get("plugins", {}).get("windows", [])
    print("项目: %s" % project)
    print("windows 平台插件: %d 个" % len(plugins))
    os.makedirs(symlink_dir, exist_ok=True)

    failed = 0
    for plugin in plugins:
        name = plugin["name"]
        target = os.path.normpath(plugin["path"].rstrip("\\/"))   # 结尾反斜杠会导致 junction 创建失败
        link = os.path.join(symlink_dir, name)

        if not os.path.isdir(target):
            print("  !! %-28s 插件源码不存在: %s" % (name, target))
            failed += 1
            continue

        if is_good_link(link, target):
            print("  ok %-28s 已是有效链接" % name)
            continue

        if os.path.lexists(link):
            action = remove_any(link)
            print("  -- %-28s 清理残留 (%s)" % (name, action))

        try:
            ctypes.windll.kernel32.CreateSymbolicLinkW  # 仅探测可用性，不用它
        except AttributeError:
            pass

        import _winapi
        try:
            _winapi.CreateJunction(target, link)
        except Exception as e:                                   # noqa: BLE001
            print("  !! %-28s 创建失败: %s %s" % (name, type(e).__name__, e))
            failed += 1
            continue

        try:
            count = len(os.listdir(link))
        except OSError:
            print("  !! %-28s 创建后无法穿透读取，可能仍是断链" % name)
            failed += 1
            continue
        print("  ok %-28s 已接上，可见 %d 项" % (name, count))

    print()
    if failed:
        print("完成，但有 %d 个插件需要人工处理。" % failed)
        return 1
    print("完成：全部插件链接就绪，可以执行 flutter run -d windows")
    return 0


if __name__ == "__main__":
    sys.exit(main())
