# 验证、构建与两个「看着像 bug、其实不是」的发现

> 本篇记录**怎么确认改动真的进了包**，以及排查过程中差点误判的两件事。
> 对任何 Flutter 项目都适用，已抽成可复用技能（见 `06-可复用技能/`）。

---

## 1 · 怎么确认「这一版到底有没有我的改动」

时间戳和文件大小**都不可靠**，这次两个陷阱同时踩到了。

### 1.1 三个证据的可靠性排序

| 方法 | 可靠性 | 说明 |
|---|---|---|
| `strings -a libapp.so \| grep <新方法名>` | ★★★ 最硬 | Dart AOT 会保留方法名符号 |
| `md5sum libapp.so` | ★★★ | 内容任何变化都会变 |
| `app.so` 文件大小 | ★★ | **可能完全一样**（本次就踩到，见 1.3） |
| APK / exe 时间戳 | ★ | Windows 的 exe 只在 C++ 改了才重链 |

```bash
# 标准做法
unzip -o -q app-release.apk "lib/arm64-v8a/libapp.so"
strings -a lib/arm64-v8a/libapp.so | grep -i revealMinutes   # 应能搜到
```

### 1.2 构建成功 ≈ `dart analyze` 通过

Dart 的 AOT 编译会做完整符号解析。`Undefined name`、类型错误之类
**会让构建直接失败**，不会产出 APK。所以「构建成功」是比「跑没跑 analyze」
更强的证据 —— 前提是它真的产出了新包（见 1.3）。

### 1.3 ⚠️ 本次真踩到：两个 APK 的 `libapp.so` **大小完全相同**

| 包 | `libapp.so` 大小 | md5 | 含 `bringToFront` |
|---|---|---|---|
| `20260928.apk` | **5243784** | `d61e64a4…` | ❌ 0 处 |
| `20261212.apk` | **5243784** | `fd42eee6…` | ✅ 1 处 |

大小一模一样，内容完全不同 —— 这是 Dart AOT 快照**分段对齐**造成的。

> 📌 **教训：同大小 ≠ 同内容。判断版本必须用 md5 或符号。**

### 1.4 清单要单独验（别信源码）

```bash
# 只有 build-tools 36.0.0 这一个版本可用
"/d/dev/android-sdk/build-tools/36.0.0/aapt2.exe" dump xmltree \
  app-release.apk --file AndroidManifest.xml | grep -iE "permission|versionCode"
```

本次核对结果：`versionCode=1`、`versionName="1.0.0"`、`compileSdkVersion=36`、
`minSdkVersion=24`、`targetSdkVersion=36`、权限全部在包里、
`foregroundServiceType=0x40000000`（specialUse）+ `PROPERTY_SPECIAL_USE_FGS_SUBTYPE`。

---

## 2 · 发现 A：`MaterialIcons` 从 1.6MB 裁到 6KB 不是 bug

### 2.1 当时的误判

构建日志：

```
Font asset "MaterialIcons-Regular.otf" was tree-shaken,
reducing it from 1645184 to 6412 bytes (99.6% reduction).
```

6412 字节小得可疑 → 我一度以为「图标被大面积误裁」，**甚至先告诉用户
「你手机上会看到两个空框」—— 这句话是错的**。

### 2.2 真正的机制：平台死代码消除

```dart
// lib/pages/settings_page.dart
// Android 上压根没有「托盘」这个概念，整张卡片都不显示；
if (WindowPresenter.isSupported) ...<Widget>[
  _TraySection(settings: settings),   // 用了 minimize_rounded / power_settings_new_rounded
],
```

编译 Android 目标时：

```
Platform.isWindows  →  编译期常量 false
  →  WindowPresenter.isSupported  →  折叠成 false
  →  整段 _TraySection  →  判定为永不可达，直接删除
  →  它用的两个图标  →  被 tree-shaking 裁掉
```

**这是正确行为。** 用户手机上根本不会渲染那块界面，也就永远看不到那两个图标。

### 2.3 三条独立证据

| 证据 | Windows 构建 | Android 构建 |
|---|---|---|
| 字体码点数 | 38 | 39 |
| 缺的图标 | `check_circle_rounded` / `error_rounded` / `help_rounded`（**只在 Android 权限清单里用**） | `minimize_rounded` / `power_settings_new_rounded`（**只在 Windows 托盘卡片里用**） |

**两个平台缺的正好互补** —— 这就是死代码消除的指纹。

再验「整段代码是不是真的没了」：

```bash
strings -a libapp.so | grep -c _TraySection          # → 0（整段消除）
strings -a libapp.so | grep -c _AndroidSystemSection # → 2（保留）
```

### 2.4 顺带的技术细节：解析字体必须读 format 12

Material 图标的码点分两片：

- **BMP 区**（`U+E000`–`U+FFFF`）→ cmap **format 4**
- **补充平面**（`> U+FFFF`，如 `play_arrow_rounded = U+F00A0`）→ cmap **format 12**

**只读 format 4 会漏报一大批 `_rounded` / `_outlined` 图标。**

### 2.5 落地

`D:\dev\check_icons.py` 彻底重写：

```cmd
python D:\dev\check_icons.py            :: 默认查 Android APK
python D:\dev\check_icons.py --win      :: 查 Windows 构建
python D:\dev\check_icons.py --list     :: 列出源码用到的所有图标
python D:\dev\check_icons.py --font <path>
```

能力：自动扫 `lib/` 抓 `Icons.xxx`、支持跨行定义、直接解析 cmap（stdlib 无依赖）、
支持 format 4 + 12。

> ⭐ **通用规律：看到「tree-shaking 少字形」，第一反应不是改代码，
> 而是问「用到它的那段代码在当前平台上跑得到吗」。**

---

## 3 · 发现 B：沙箱里的 `CreateFile failed 231`

### 3.1 症状

```
ProcessException: 所有的管道范例都在使用中。 (at process_win.cc:744)
CreateFile failed 231   ← ERROR_PIPE_BUSY
Command: ...\dartaotruntime.exe ...
```

`dart analyze`、`flutter build apk` 全部**在启动阶段**就崩，连编译都没开始。

### 3.2 判断方法（30 秒验伪）

```cmd
D:\dev\flutter\bin\cache\dart-sdk\bin\dartaotruntime.exe ^
  D:\dev\flutter\bin\cache\dart-sdk\bin\snapshots\analysis_server_aot.dart.snapshot --help
```

能打出用法 → **SDK 是好的**，问题在「本机管道句柄耗尽」，不是代码。

### 3.3 处理

**重启终端；不行就重启电脑。** 本次重启后用户在本机 CMD 构建一次通过。

> 📌 这是**环境病，不是代码病**。别在代码里找原因，也别重装 Flutter。

### 3.4 另一个沙箱坑：`env` 命令会被静默吞掉

```bash
env FLUTTER_STORAGE_BASE_URL=... flutter build apk   # ❌ 无输出 + 退出 0，静默不执行
```

必须用：

```bash
export FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter
flutter build apk --release
```

> ⚠️ `env` 这种「静默成功但什么都没做」的失败最坑 —— 你会以为命令跑了。

---

## 4 · 构建命令（可复制）

```cmd
cd /d D:\dev\eye
set FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter
flutter build apk --release
```

产出：`build\app\outputs\flutter-apk\app-release.apk`（约 48.7MB）

**可以忽略的报错**：

- `Could not resolve host: github.com`
- `Command exited with code 128: fetch --tags`
- `Network resources [✗]`、`Unable to fetch advisories`
- `Android license status unknown`
- `accessibility_bridge.cc ... AXTree` 刷屏

以上全部与构建结果无关。

---

## 5 · 本次构建的最终产物

| 项 | 值 |
|---|---|
| 文件 | `eye眼-Android-测试版-20261212.apk` |
| 大小 | 51,025,322 字节 |
| 时间 | 2026-12-12 10:33 |
| `libapp.so` md5 | `fd42eee60bbd3e9136da3b63f7a1950e` |
| 含悬浮窗路线 | ✅ `bringToFront` / `canDrawOverlays` / `openOverlaySettings` 均在 |
| 签名 | debug 签名（发布前需换 release 签名） |
