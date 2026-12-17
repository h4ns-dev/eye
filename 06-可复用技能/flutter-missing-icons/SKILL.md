---
name: flutter-missing-icons
description: 排查 Flutter 应用里「图标显示成空框 / 豆腐块 / 一片空白」的问题。当用户说"图标不见了""图标显示不出来""某个按钮是个空框"，或者某个平台的界面缺图标而另一个平台正常时使用。核心是先区分三种原因：tree-shaking 误裁、平台死代码消除（正常现象）、增量构建缓存。
agent_created: true
---

# Flutter · 图标显示不出来（空框 / 豆腐块）

## 何时用

Flutter 应用界面上某个 `Icon` 渲染成**空框 / 豆腐块 / 一片空白**，
或者「A 平台正常、B 平台缺」这种平台不对称的现象。

## ⚠️ 第一条铁律：别急着改代码

看到「图标不见了」，**九成不是代码写错了**。按下面顺序排除，前两条都不用改代码。

---

## 三种原因，症状与判据

### ① tree-shaking 误裁（真的出 bug 了）

Flutter 打包时做 `--tree-shake-icons`：它从编译产物里找出用到的 `IconData`
常量，只把那些字形打进字体（`MaterialIcons-Regular.otf` 从 1.6MB 缩到几 KB）。
**被它"没识别到"的字形就直接没了，编译期一句警告都没有。**

已知会触发的情况：
- `IconData` 是**动态构造**的（`IconData(codePoint, fontFamily: 'MaterialIcons')`）
- 图标常量绕了几层间接引用，静态分析跟丢了

**修法**：让用到它的那行变成 `const`（整个 widget 成为常量实例），
或临时用 `--no-tree-shake-icons` 构建确认。

### ② 平台死代码消除（**正常现象，别管它**）⭐ 最容易误判的一条

Flutter 编译 Android 目标时，`Platform.isWindows` / `isMacOS` / `isLinux`
会被判成**编译期常量 `false`**。于是这类代码整段被消除：

```dart
// 在 Android 上 WindowPresenter.isSupported == false（编译期就定了）
if (WindowPresenter.isSupported) ...<Widget>[
  _TraySection(settings: settings),   // 安卓上没有托盘 → 整段永不可达 → 被删
],
```

**`_TraySection` 里用到的图标跟着从字体里消失 —— 这是正确行为。**

所以你会看到「Windows 字体里缺 3 个图标、Android 字体里缺另外 2 个」这种
**互补**现象。那不是 bug，是平台差异被正确优化了。

**判据**：去源码里搜那个图标所在的行，看它是不是被
`Platform.isXXX` / `isSupported` 这类平台判断包着。是 → 正常，跳过。

### ③ 增量构建缓存（字体没重新生成）

Dart 代码改了，但字体还停在几天前 —— 构建系统没重跑那一步。

**判据**：对比 `app.so` 与字体文件的 mtime。

```cmd
dir /T:W build\windows\x64\runner\Release\data\app.so
dir /T:W build\windows\x64\runner\Release\data\flutter_assets\fonts\MaterialIcons-Regular.otf
```

`app.so` 是新的、字体是旧的 → 就是这个。**修法**：clean 后重建。

---

## 诊断流程

### 第 1 步：跑脚本，列出「代码在用、字体里没有」的图标

```bash
python scripts/check_icons.py                 # 默认查 Android release APK
python scripts/check_icons.py --win           # 查 Windows 构建产物
python scripts/check_icons.py --list          # 只列出代码里用到的所有图标名
python scripts/check_icons.py --font <path>   # 直接指定字体文件
```

脚本会：
1. 扫 `lib/` 下所有 `.dart`，抓出全部 `Icons.xxx`
2. 从 Flutter SDK 的 `icons.dart` 读它们对应的码点（**支持跨行定义**）
3. 解析打包后字体的 `cmap`（**format 4 管 BMP、format 12 管补充平面，两个都读**）
4. 输出差集

> ⚠️ **必须读 format 12**：`_rounded` 系列很多落在补充平面
> （如 `play_arrow_rounded` = U+F00A0），只读 format 4 会全部误报。

> ⚠️ **别去查 Flutter SDK 里的 `codepoints` 文件** —— 那列的是**原始字体**
> 拥有的全部字形（8600+ 个），裁剪发生在打包阶段，只有**打包产物**才说得准。

脚本路径与常量按需改顶部几行（`LIB_DIR` / `APK` / `WIN_FONT` / `FLUTTER`）。

### 第 2 步：对每个缺失图标判断是 ② 还是 ①

```cmd
findstr /s /n "Icons.那个名字" <项目>\lib\*.dart
```

看它是不是被平台判断包着（② → 正常），不是 → ①，继续第 3 步。

### 第 3 步：验证死代码是否真被消除

把 APK 里的 `libapp.so` 解出来，查那个**类名**还在不在：

```cmd
:: APK 里路径通常是 lib/arm64-v8a/libapp.so
strings -a libapp.so | findstr /c:"_TraySection"
```

- 输出 **0 处** → 整段被删除了，图标被裁是**正确的**
- 有输出 → 代码还在，那就是真误裁（①）

（Linux/macOS/Git Bash 下：`strings -a libapp.so | grep -c 类名`）

---

## 已验证的实例（供对照）

同一个 Flutter 项目、同一份源码：

| 构建 | 字体码点 | 它"缺"的图标 | 原因 |
|---|---|---|---|
| Windows | 38 | `check_circle_rounded` / `error_rounded` / `help_rounded` | 都在 Android 专属的权限清单里 |
| Android | 39 | `minimize_rounded` / `power_settings_new_rounded` | 都在 Windows 专属的托盘卡片里 |

`strings -a libapp.so` 查证：Android 包里
`_TraySection` / `_TraySectionState` / `_SwitchRow` **全是 0 处**（整段没了），
而 `_AndroidSystemSection` / `_PermissionRow` 都在 —— 完全对得上。

**结论：两个平台都没 bug，界面正常。**

---

## 附带经验

- **原始字体里的码点数**（本项目 Flutter 3.47.2）：
  8667 个，其中 2230 个在补充平面。可用来判断某个码点是否本来就存在。
- **验证「这次构建到底有没有包含我的改动」**，最硬的证据是在 AOT 快照里
  找**新方法名**：
  ```bash
  strings -a libapp.so | grep -c _新方法名
  ```
  看时间戳/文件大小只能算旁证 —— exe 可能因为只有 Dart 变化而不重新链接。
- **构建成功 ≈ `dart analyze` 通过**：Dart 的 AOT 编译做完整符号解析，
  有 `Undefined name` 之类的错误会让构建直接失败。
- 若图标是用 `Icons.xxx` 以外的方式引用（动态构造 `IconData`），
  tree-shaker 一定识别不到 —— 这种要么改写成常量，要么关掉 tree-shaking。
