"""把 eye眼 的 Windows 正式版打包成「可以直接发给别人」的 zip。

为什么需要这个脚本 —— 直接把 build 出来的文件夹压缩发出去，别人多半用不了：

  1. **eye.exe 不能单独拷走。** 它必须和同目录的 5 个 dll、以及整个
     `data\\` 目录待在一起。常见翻车：文件以 exe 单独发出去 → 打不开。
     这里把它们裹进一层「eye眼」文件夹，解压出来就是完整一份，
     不会和桌面上的其他文件混在一起。

  2. **缺 VC++ 运行库。** eye.exe 和 4 个插件 dll 都依赖
     `MSVCP140.dll` / `VCRUNTIME140.dll` / `VCRUNTIME140_1.dll`
     —— 这三个**不是 Windows 自带的**（`api-ms-win-crt-*` 那种 UCRT 才是）。
     干净的系统上双击会报「找不到 MSVCP140.dll」。
     这三个属于微软允许随程序分发的可再发行组件，脚本自动补进包里，
     收件人就不用再装什么「VC++ 运行库」了。

  3. **未签名会被 SmartScreen 拦。** 这个脚本解决不了（要买证书），
     但会生成一份《使用说明.txt》教对方怎么点过去。

用法：

    python D:\\dev\\pack_release.py

产物：

    D:\\dev\\dist\\eye眼-测试版-<日期>.zip

发出去之前记得先跑一次 `python D:\\dev\\build_release.py`，否则打进包里
的还是上一次编译的版本。
"""

import os
import shutil
import sys
import zipfile
from datetime import datetime

DEV = os.path.dirname(os.path.abspath(__file__))
PROJECT = r"D:\dev\eye"
REL = os.path.join(PROJECT, r"build\windows\x64\runner\Release")
DIST = os.path.join(DEV, "dist")
SYS32 = r"C:\Windows\System32"

# eye.exe 和 4 个插件 dll 都会 import 这三个（实测扫过导入表）
NEEDED_DLLS = ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"]

APP_DIR = "eye眼"  # 解压出来的那一层文件夹
README_NAME = "使用说明.txt"


def step(t):
    print(f"\n{'=' * 62}\n{t}\n{'=' * 62}")


README = r"""eye眼 · 测试版使用说明
================================================================

这是什么
--------
一个按「亮屏使用时长」提醒你休息的护眼小工具。

电脑连续用满一段时间（默认 45 分钟），它会提醒你停下来歇 1 分钟。
提醒分三档，可以在设置里选：

    · 轻度 —— 右下角弹一条系统通知，不打断你手上正在做的事
    · 中度 —— 窗口最大化并置顶，盖住当前画面
    · 重度 —— 真全屏接管，1 分钟内关不掉（这是故意的）

只统计「屏幕亮着」的时间：合盖关屏、待机的那段不算数。


怎么装
------
   1. 把整个文件夹解压到任意位置（桌面、D 盘都行）。

      ⚠️ 不要把 eye.exe 单独拖出来用 —— 它必须和旁边的文件待在一起，
         否则打不开。

   2. 双击 eye.exe。

就这两步，不需要装任何东西。

   3. 解压完尽量别再挪动这个文件夹 —— 挪了之后开始菜单里那条自动建的
      「eye眼」快捷方式会指向旧位置（不影响使用，继续双击 exe 就行）。


第一次运行会被 Windows 拦一下（正常现象）
------------------------------------------
会弹出蓝色的「Windows 已保护你的电脑」。

原因：这个测试版**还没有买数字签名**（要花钱），不是有毒。
放心点「更多信息」→「仍要运行」即可。

另外，第一次运行它会在开始菜单里自动建一个「eye眼」快捷方式 ——
这是 Windows 发系统通知所必需的（没有它通知会被系统丢掉，还不报错）。
不是乱装东西，可以放着不管。


怎么用
------
   1. 打开后会停在开始页，**点一下「开始」才计时**。
      （每次重新打开都要点，这是设计如此，防止开机自启后悄悄计时）

   2. 到点了会弹提醒，持续 1 分钟。
      默认那一档叫「中度」：窗口最大化并盖住当前画面，点「我知道了」
      就能关掉。

   3. 如果在设置里换成了「重度」，弹窗就是真全屏、没有关闭按钮，
      1 分钟内关不掉 —— 这是这个软件的核心，不然拦不住你。
      实在必须马上脱身：弹窗里有个「紧急跳过（今日还剩 N 次）」，
      每天 3 次机会，过了 0 点自动恢复。

   4. 点窗口右上角的 × 不会退出，而是缩到右下角托盘里继续计时。
      想真正退出：右键托盘图标 →「退出 eye眼」。


设置在哪里改
------------
点界面右上角的齿轮。

    · 提醒间隔 —— 默认 45 分钟
    · 提醒强度 —— 上面说的三档
    · 免打扰时段 —— 比如 22:00~07:00 之间到点就不弹了
    · 开机自动启动 —— 默认关闭，想要自己开


怎么卸载
--------
删掉这个文件夹就行了，不会残留什么。

如果想把设置也一起清掉，再删掉这个目录：

    %APPDATA%\com.eyeeye

（在文件资源管理器地址栏直接粘贴 `%APPDATA%` 回车就能进，
 里面找到 com.eyeeye 这个文件夹删掉。）


现在还不完善的地方
------------------
    · 没有数字签名，所以每次换新版本都会被拦一次
    · 用显示器上那个**物理电源键**关屏时，系统收不到信号，
      计时不会暂停（Windows 的限制，不是 bug）
    · 只有 Windows 版，Android 还在做


遇到问题请告诉我这些
--------------------
    · 提醒强度选的是哪一档
    · 出问题前大概在做什么操作
    · 窗口是不是被盖住了、有没有缩到托盘里
"""


def main():
    # ── ① 检查产物在不在 ──
    step("① 检查编译产物")
    exe = os.path.join(REL, "eye.exe")
    if not os.path.exists(exe):
        print(f"❌ 没找到 {exe}")
        print("   先跑一次：python D:\\dev\\build_release.py")
        return 1
    n_files = sum(len(fs) for _, _, fs in os.walk(REL))
    n_mb = sum(
        os.path.getsize(os.path.join(r, f))
        for r, _, fs in os.walk(REL)
        for f in fs
    ) / 1024 / 1024
    print(f"   ✅ {REL}")
    print(f"      {n_files} 个文件 / {n_mb:.1f} MB")

    # ── ② 补 VC++ 运行库 ──
    step("② 补上 VC++ 运行库（Windows 不自带，缺了双击就报错）")
    for name in NEEDED_DLLS:
        dst = os.path.join(REL, name)
        src = os.path.join(SYS32, name)
        if not os.path.exists(src):
            print(f"   ⚠️  {name}：本机也找不到，跳过")
            continue
        if os.path.exists(dst) and os.path.getsize(dst) == os.path.getsize(src):
            print(f"   ✅ {name}：已在包里")
            continue
        shutil.copy2(src, dst)
        print(f"   ✅ {name}：已补入（{os.path.getsize(dst) // 1024} KB）")

    # ── ③ 打包 ──
    step("③ 打包")
    os.makedirs(DIST, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d")
    zip_path = os.path.join(DIST, f"eye眼-测试版-{stamp}.zip")

    count = 0
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(REL):
            for f in files:
                real = os.path.join(root, f)
                rel = os.path.relpath(real, REL).replace(os.sep, "/")
                zf.write(real, f"{APP_DIR}/{rel}")
                count += 1
        # 说明文件放在和 exe 同级，双击文件夹就能看见
        zf.writestr(f"{APP_DIR}/{README_NAME}", README)

    size_mb = os.path.getsize(zip_path) / 1024 / 1024
    print(f"   ✅ {count} 个文件 + 1 份说明")
    print(f"   📦 {zip_path}")
    print(f"      压缩后 {size_mb:.1f} MB（原始 {n_mb:.1f} MB）")

    # ── ④ 自检：确认 zip 里的东西齐了 ──
    step("④ 自检")
    with zipfile.ZipFile(zip_path) as zf:
        names = zf.namelist()
        must_have = [
            f"{APP_DIR}/eye.exe",
            f"{APP_DIR}/flutter_windows.dll",
            f"{APP_DIR}/data/app.so",
            f"{APP_DIR}/data/icudtl.dat",
            f"{APP_DIR}/{README_NAME}",
        ] + [f"{APP_DIR}/{d}" for d in NEEDED_DLLS]
        bad = [m for m in must_have if m not in names]
        if bad:
            print("   ❌ 缺这些关键文件：")
            for b in bad:
                print(f"      · {b}")
            return 1
        print("   ✅ 关键文件都在（exe / Flutter 引擎 / 运行库 / 数据 / 说明）")
        print(f"   ✅ zip 内顶层是「{APP_DIR}/」文件夹，解压不会散落")

    print(f"\n{'=' * 62}")
    print("发出去就行：把上面那个 zip 直接发微信 / QQ 对方也能收。")
    print("对方解压 → 双击 eye.exe → 遇到拦截点「仍要运行」。")
    print("=" * 62)
    return 0


if __name__ == "__main__":
    sys.exit(main())
