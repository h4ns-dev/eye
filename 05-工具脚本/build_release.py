# -*- coding: utf-8 -*-
"""编译 eye眼 的 Windows 正式版 —— 一条命令搞定三件容易忘的麻烦事。

本机编译 eye眼 有三个坑，少做一步就会失败：

  1. **exe 被占用** —— 如果 eye眼 正在运行（它现在会缩在托盘里，很容易忘），
     链接阶段会报 `LNK1104: 无法打开文件 ...\\Release\\eye.exe`。
  2. **插件软链接** —— Flutter 给每个原生插件在 `.plugin_symlinks\\` 建软链接，
     本机（没有开发者模式）建不了，会静默留下一个空目录，
     于是报 `PathExistsException ... errno = 183`。
     **每次新增 / 删除一个原生插件（改 pubspec.yaml 的依赖）之后必踩。**
  3. **构建环境变量** —— 这台机器上 flutter 需要 `FLUTTER_ROOT` 和
     `ProgramFiles(x86)` 才找得到自己的 SDK 和 Visual Studio。

所以别直接敲 `flutter build`，用这个脚本：

    python D:\\dev\\build_release.py
    python D:\\dev\\build_release.py --clean     # 先 flutter clean 再来
    python D:\\dev\\build_release.py --no-tree-shake-icons

⚠️ **`--clean` 什么时候必须用**：改了**图标**（`Icons.xxx`）却没看到变化时。

2026-09-19 踩过：提醒弹窗里新增了四个图标，连着编译三次、
`data\\app.so` 每次都更新了，但 `MaterialIcons-Regular.otf` 一直卡在旧的
子集上（时间戳纹丝不动）—— 运行时那几个图标就是**一片空白**。
原因是**图标子集化这一步被增量构建缓存住了**，Dart 代码变了它也不重跑。

排查手法（很好用，抄下来）：
    对比 `data\\app.so` 和 `data\\flutter_assets\\fonts\\MaterialIcons-Regular.otf`
    的修改时间 —— 前者新、后者旧，就是这个问题。
    确认字形有没有真的进字体：`python D:\\dev\\check_icons.py`

成功后产物在：
    D:\\dev\\eye\\build\\windows\\x64\\runner\\Release\\eye.exe

想跑托盘功能的自检（缩托盘 / 单实例 / 开机自启）：
    python D:\\dev\\verify_tray.py
"""

import os
import subprocess
import sys
import time

DEV = os.path.dirname(os.path.abspath(__file__))
PROJECT = r"D:\dev\eye"
FLUTTER = r"D:\dev\flutter\bin\flutter.bat"
EXE = os.path.join(PROJECT, r"build\windows\x64\runner\Release\eye.exe")
PY = sys.executable


def step(title):
    print(f"\n{'=' * 60}\n{title}\n{'=' * 60}")


def run(cmd, **kwargs):
    return subprocess.run(cmd, **kwargs)


def build_env():
    env = dict(os.environ)
    env["FLUTTER_ROOT"] = r"D:\dev\flutter"
    env["PUB_HOSTED_URL"] = "https://mirrors.tuna.tsinghua.edu.cn/dart-pub"
    env["FLUTTER_STORAGE_BASE_URL"] = "https://mirrors.cloud.tencent.com/flutter"
    env["ProgramFiles(x86)"] = r"C:\Program Files (x86)"
    return env


def main():
    do_clean = "--clean" in sys.argv
    extra = [a for a in sys.argv[1:] if a.startswith("--") and a != "--clean"]

    step("① 关掉正在运行的 eye眼（它随时可能在托盘里跑着）")
    run([PY, os.path.join(DEV, "kill_eye.py")])

    env = build_env()

    if do_clean:
        step("② 清掉全部构建缓存（`flutter clean`，会慢一些）")
        code = run([FLUTTER, "clean"], cwd=PROJECT, env=env).returncode
        if code != 0:
            print(f"\n❌ flutter clean 失败（退出码 {code}）")
            return code

    step("③ 修复插件软链接")
    run([PY, os.path.join(DEV, "fix_plugin_links.py")])

    step("④ 编译 Release 版" + ("（附加选项：" + " ".join(extra) + "）" if extra else ""))
    before = os.path.getmtime(EXE) if os.path.exists(EXE) else 0
    code = run(
        [FLUTTER, "build", "windows", "--release", *extra],
        cwd=PROJECT,
        env=env,
    ).returncode

    if code != 0:
        print(f"\n❌ 编译失败（退出码 {code}）")
        print("   常见原因：")
        print("   · exe 被占用 → 先 python D:\\dev\\kill_eye.py")
        print("   · 软链接残留 → 先 python D:\\dev\\fix_plugin_links.py")
        print("   · 缓存作怪   → 加 --clean 再来一次")
        return code

    after = os.path.getmtime(EXE) if os.path.exists(EXE) else 0
    exe_mb = os.path.getsize(EXE) / 1024 / 1024 if os.path.exists(EXE) else 0
    out_dir = os.path.dirname(EXE)
    total = sum(
        os.path.getsize(os.path.join(r, f))
        for r, _, fs in os.walk(out_dir)
        for f in fs
    ) / 1024 / 1024
    print(f"\n✅ 编译完成：{EXE}")
    print(f"   eye.exe {exe_mb:.1f} MB，整个 Release 文件夹 {total:.0f} MB")
    if after <= before:
        print("   （只改了 Dart 代码时，eye.exe 不重新链接是正常的 ——")
        print("     Dart 编译结果在旁边的 data\\app.so 里，才是真正装你代码的地方）")
    print("\n下一步：双击桌面「eye眼」图标；想自检就跑 python D:\\dev\\verify_tray.py")
    return 0


if __name__ == "__main__":
    time.sleep(0.1)
    sys.exit(main())
