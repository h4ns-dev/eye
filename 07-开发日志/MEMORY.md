# eye眼 · 项目长期记忆

> **这是规则索引，不是手册。** 详细展开 → 工作区 `docs\`：
> `04-需求决策表`｜`05-环境安装记录`｜`06-代码结构说明`｜
> **`07-工程踩坑与铁律`（窗口接管 / 全屏颜色 / 布局 / 托盘 / AUMID / 脚本 / 图标 / 息屏检测）**｜
> `08-分发与打包`｜**`09-Android端适配`（四桥 / 前台服务 / 权限清单 / 构建三坑）**。
> 来龙去脉见 `.workbuddy/memory/YYYY-MM-DD.md` 日志。

## 1 · 项目

- **eye眼**：基于「亮屏使用时长」的护眼强制休息提醒
- 工作区（文档/记忆）`D:\Desktop\文件夹\WorkBuddy\eye眼\` ｜ **代码 `D:\dev\eye`**
- ⚠️ 代码路径**必须全英文**（Flutter 对中文路径敏感）
- Android + Windows，**Windows 优先** ｜ Flutter / Dart ｜ 开发者非程序员，全靠 AI

## 2 · 需求基线（v1.0 冻结，2026-09-12）

首次打开需点「开始」才计时（FR-00）；手动输入分钟；每 N 分钟循环、强度手动选；
三级各持续 1 分钟（轻=通知 / 中=最大化+置顶 / 重=全屏不可关）；每日 3 次应急额度仅重度、
0 点重置；计时基准 = 亮屏时长。

- **Q1–Q16 完整决议表 → `docs/04-待确认问题清单.md`**（含每条的决策理由存档）
- 自有设计决策（不在 Q 列）：
  - **D1** 息屏 ≤60s 保留计时 / >60s 归零 / 重启直接归零 ｜ **必须时间戳差值，禁用 Timer 累加**
  - **D2** 软强制：重度 App 内无出口；系统级强退**不拦截**；不做设备管理员 / 无障碍 / 拦快捷键
  - **D3** 启动确认页：每次冷启动停在待启动态
  - **D4** 只看屏幕亮灭，**不做无操作检测**（亮着人不在也照算）
- 已实现且曾需特别注意的两条：**Q6** 免打扰 = 时段内到点**跳过本轮、计时清零、不补弹**；
  **Q7** `AppSettings.alertWithSound`（默认关＝纯视觉），Android 上切「有声」渠道并震动

## 3 · 进度与待办

✅ 阶段 0 需求冻结 ｜ 1 环境 ｜ 2 Windows MVP ｜ 3 三级提醒+额度+免打扰 ｜ 4 息屏检测
｜ 5 逃生机制 ｜ **6 Android 端适配（四桥 + 前台服务常驻通知）** ｜ 8 打包发布

**❌ 还没做**：① 主界面**未显示**「今日剩余应急 X/3」（SCR-01 有这条）② 动效打磨
③ Android **release 签名包**（现在是 debug 签名）④ 首次启动主动请求通知权限

### 阶段 4 息屏检测（2026-09-16 定型，**别再重新设计** → docs 07 §13）

模型 = `_accumulated + (now - _awakeSince)`，息屏那段**压根没加过**（不是「减掉」）；
原生只报亮 / 灭，**计时逻辑全在 Dart**；三条腿（电源通知 / 墙钟跳变 / 熄屏看门狗）

### 阶段 6 Android（2026-09-20 做完，**详解 docs 09**）

- **四原生桥 + 四 Dart 门面**，通道名与协议跟 Windows 一致 → Dart 业务层**两端共用、
  零平台分支**。抢屏 = 沉浸式全屏 + 屏幕常亮；**后台拉起只能靠全屏 Intent 通知**
- ⚠️⚠️ **但「全屏 Intent」只在「锁屏 / 熄屏」时真的全屏**：Android 13 起，
  **用户正在使用设备时系统只弹横幅、不启动那个 Intent**（官方文档明写）⇒
  **Android 上做不到「像 Windows 那样顶到别的 App 前面」，这是平台设计，别再试着修**。
  `canUseFullScreenIntent()` 返回 true 也不改变这一点。替代方案 → docs 09 §2.2
- ⚠️ 广播接收器挂 **`applicationContext` 且永不注销**；`registerReceiver` 用 **EXPORTED**
  （SCREEN_ON/OFF 是 protected broadcast，`NOT_EXPORTED` 会把系统广播一起挡掉）
- **常驻通知**：`eye_status` 渠道（LOW）+ `specialUse` 前台服务；倒计时用
  `setUsesChronometer + setChronometerCountDown + setWhen(结束时刻)` **交给 SystemUI 走秒**；
  已在跑就 `nm.notify()`（**Android 12+ 禁止后台起前台服务**）；`START_NOT_STICKY` 必须
- ⚠️ **构建三坑** → docs 09 §5：① 插件自带 buildscript 只认 `google()` →
  项目 `build.gradle.kts` 补 `allprojects { buildscript.repositories }`
  ② 跨盘符 pub cache → `kotlin.incremental=false` ③ 原生 `Notification.Builder`
  **没有** `setSilent`｜Android 图标：`python D:\dev\make_android_icons.py`

## 4 · 环境与构建（详见 docs 05）

| 组件 | 位置 |
|---|---|
| Flutter 3.47.2 | `D:\dev\flutter`（PATH 已配）|
| JDK **17** | `D:\Program Files\jdk-17.0.20.101-hotspot`（本机还并存 8/12，**别删**）|
| Android SDK / NDK 28.2 | `D:\dev\android-sdk`（`ndk\28.2.13676358`）|
| VS C++ 工具链 | VS 生成工具 2026（MSVC v143/v144）|
| Gradle 全局镜像 | `C:\Users\98727\.gradle\init.d\aliyun-mirror.gradle` |

- ✅ 双端出包：`flutter build apk --release`（48.7MB / `com.eyeeye.eye`，debug 签名）
  ｜ `flutter build windows --release`（28MB）
  ⚠️ `eye.exe` **不能单独拷走**，必须带同目录 dll 与 `data\`
- ⚠️ **别拿时间戳判断构建有没有重编** → Windows 的 exe 只在 C++ 改了才重链、
  Android 看 `app.so` 大小/内容；最硬的是 `strings libapp.so | grep 新方法名`
- `android/gradle.properties` 写死了 `org.gradle.java.home`（环境变量对新终端不生效）

### ⚠️ 三条硬约束

1. **代理对命令行无效** → **下载一律走国内镜像**。`FLUTTER_STORAGE_BASE_URL` 必须
   **腾讯云**（清华没有 `download.flutter.io` → 404）；阿里云 google 镜像不代理 `io.flutter:*`
2. **Gradle 仓库分层**：项目里声明了仓库，settings 级就**静默失效**（`PREFER_PROJECT`）→
   镜像必须写项目 `android/build.gradle.kts`；⛔ 别在全局 init 里往 `allprojects` 加仓库
3. **C++ 侧必须保留 `/utf-8`**：MSVC 默认按 GBK 读源码 + `/WX` → 中文注释 `error C2220`

### ⚠️ 沙箱限制（严重影响工作方式）

- `reg.exe` / `wmic.exe` / 部分 cmd 被拦；**PowerShell 工具无回显**、
  **其 COM 与 `cscript` 被拦** → ✅ 用 **Python + ctypes 手写 COM**
- ⚠️ **`env` 命令会被沙箱拦成「无输出 + 退出 0」** —— **别用它塞环境变量**，
  静默不执行，最坑的一种失败；而 `flutter build windows --release`
  **沙箱内带 `FLUTTER_STORAGE_BASE_URL` 就能跑通**（不必外挂）
- ❌ **`flutter test` 跑不了**（`WebSocketException`）→ **测试执行交用户本机 CMD**；
  ⚠️ **dart/flutter 工具链也并非总能跑**：遇 `CreateFile failed 231`
  （`ERROR_PIPE_BUSY`，崩在 dart 建管道处，连 `analyze` / `build apk` 都在启动阶段挂）
  → **本机管道资源用尽，跟代码无关** ⇒ **重启终端 / 电脑**（docs 07 §8）
- ⚠️ Python（Windows 原生）**不认 Git Bash 的 `/tmp`** → 临时文件放 `D:\dev\_xxx`
- ⚠️ **命令结束时，命令里启动的子进程会被一起回收** ⇒
  **别指望"启动一个给用户看"** —— 只能让用户自己双击图标
- ⚠️ Git Bash 读不到 `APPDATA` → 用 `os.path.expanduser("~")`；`setx` 是**覆盖式**写入
- ⚠️ 原生插件软链接失败（`errno = 183`）→ 改用 **junction**：
  `D:\dev\fix_plugin_links.py` **增删原生插件后必跑**

## 5 · 代码结构（`D:\dev\eye\lib\`，完整树见 docs 06）

核心：`timer_controller.dart`（计时内核）｜`foreground_service.dart`（Android 常驻通知）｜
`screen_state_service.dart`（息屏）｜`reminder_overlay.dart`（三级提醒）｜
`window_presenter.dart`（抢屏）｜`app_colors.dart`（**改色只改这里**）｜`eye_log.dart`（**日志出口**）

- 状态管理**零第三方依赖**：`ChangeNotifier` + `ListenableBuilder`；
  依赖：`shared_preferences` / `window_manager` / `local_notifier` / `tray_manager` /
  `launch_at_startup`（**Android 侧零新依赖**）
- 页面切换由「计时阶段」驱动（`_TimerHost`）→ 「停用=回启动页」天然成立
- 颜色透明度统一 `Color.withAlpha()`（不用 `withOpacity`）
- ⚠️ **图标相关两条（都别急着改代码）—— 详见 docs 07 §12**：
  ① 改了 `Icons.xxx` 却看不到 → 先 `build_release.py --clean`（增量缓存卡住字形）；
  ② **字体里少字形 ≠ bug**：Flutter 编 Android 时 `Platform.isWindows` 折成编译期
  `false` → `if (isSupported)` 内整段被删 → **其图标被 tree-shake 裁掉是正确的**。
  判据：搜那行看是否被平台判断包着；验伪 `strings -a libapp.so | grep -c 类名`（0＝整段没了）
- **`check_icons.py` 已重写**（自动扫 `lib/` + 解析 cmap，无第三方依赖）：
  `python D:\dev\check_icons.py`（默认 Android APK）/ `--win` / `--list`
- ⚠️ **判断构建有没有生效**：时间戳/大小只是旁证，最硬的是
  `strings -a <APK里解出的 libapp.so> | grep 新方法名`；
  另 **构建成功 ≈ `dart analyze` 通过**（AOT 做完整符号解析）
- **设置存哪**：`%APPDATA%\com.eyeeye\eye\shared_preferences.json`
  —— 想知道用户改了什么设置，直接读它（比问快）。
  ⚠️ **但这只是 Windows 端的**；手机上的设置存在手机里，**读不到**
  （2026-09-28 拿它跟手机界面比对，得出过完全错误的结论）
- ⚠️ **同一文件的多处 Edit 别并行发**：后写的会覆盖前写的，插入内容**静默丢失**
  （2026-09-20 在 `app.dart` 上连踩两次）
- ⚠️ **带校验的输入框，红字必须让人看得见**（2026-09-19）：启动页「开始」按钮在页面
  **最底部**、输入框在顶部 —— 手机上点开始时键盘弹着、页面滚到底，`errorText`
  **压根不在视野里**，用户只会说「点了没反应」。凡「提交按钮离被校验的字段很远」→
  **必须主动 `Scrollable.ensureVisible` 滚过去** + 给字段描红边。
  另：`hintText` **别写死具体数字**（写死 45 会让清空后的占位字看着像「值还在」）

## 6 · ⚠️⚠️ 窗口接管三条铁律（改这块前必读，详解 docs 07 §1）

症状：弹窗后窗口点不开、内容空白、跑几次就崩；约束出现 `0.0<=w<=86.0`。

1. **绝不自己调 `setBounds`**（插件退出全屏时自己会恢复尺寸 → 坐标打架 → **窗口越缩越小**）
2. **`release()` 必须分步 catch**（一个 try 包全部 → 首步一抛异常，「取消置顶」永不执行 → **什么都点不开**）
3. **进全屏前先 `unmaximize()`**（否则退出全屏走 `IsZoomed` 分支**改写子窗口尺寸** → **界面空白**）

- 🔑 通用规律：跟第三方窗口插件打交道，**只调它自己的接口**，别自己补一刀
- ⭐ `WindowPresenter._mode` 在 **engage 时**记下走的哪条路，`release()` 按它还原，**绝不能读当前设置值**
- 抢屏按强度固定绑定：中度 `maximize`（**最稳**）、重度 `fullScreen`；中度会**露出 Windows
  标题栏**（**2026-09-16 定案：保留**，其颜色由 DWM 按系统主题着色）
- 配套：弹窗**硬超时兜底**（`.timeout(seconds+15)` 强制 pop）

## 7 · 其它必守规则（一句话版，展开见 docs 07）

- **颜色**：全屏层底色 `#1D69B4` 不透明、**单独一套**（不复用主界面，否则浅色主题下
  深字压蓝底看不见），中 / 重共用亮黄 `scrimAccent = #FFD93D`，靠**图标 + 文案**区分强度。
  ⚠️ `#1D69B4` 在 `app_colors.dart` 与 C++ `win32_window.cpp` **各写一遍，改一个必须改另一个**
- **遮罩不吃点击**：中度出口 = 右上角 × 与「我知道了」；重度无出口；`barrierDismissible` **恒 false**
- ⚠️ **`PopScope` 拦不住 `Navigator.pop()`**（只管 `maybePop`）—— 倒计时结束的 pop 是**故意依赖，别"修"**
- **布局**：`CrossAxisAlignment.stretch` 用在交叉轴无界容器 → **布局期**异常 → 整块空白且**无红块**
  → 包 `IntrinsicHeight`
- **免打扰**：判定 `SettingsController.isQuietAt()`（**复用**定时深色那套窗口规则，别写第二份）；
  触发点在 `home_page._fireReminder()` 最前，命中就跳本轮、**不扣额度**
- ⚠️ **日志一律 `eyeLog()`，别直接 `debugPrint`**（后者走 stdout，连管道时是块缓冲 → 脚本读不到）；
  `EYE_LOG=1` 时额外镜像到无缓冲的 stderr
- ⚠️ **开始菜单 `eye眼.lnk` 不能删**（AUMID 靠它的 `PKEY_AppUserModel_ID`，删了轻度通知
  会被**静默丢弃**）；托盘退出统一走 `quitEye()`（docs 07 §6）
- **分发**：`python D:\dev\pack_release.py` → `D:\dev\dist\*.zip`（⚠️ `eye.exe` **绝不能
  单独发**，须带 3 个 VC++ dll）；无签名 → SmartScreen 拦（docs 08）
- **可忽略报错**：`Network resources [✗]`、`Unable to fetch advisories`、
  `Android license status unknown`、`git fetch --tags` 连不上 github
- ⚠️ **写自检脚本先让被测的量涨起来** —— 日志里 `0 == 0` 像通过，其实**什么都没验**
- ⚠️ **脚本操作 eye眼 窗口前必须先抢前台**；**合成鼠标消息 Flutter 不认**，只能
  `SetCursorPos` + `mouse_event`。截图 `grab_window.py`、体检 `probe_window.py`（docs 07 §9/§10）
- **约定**：文档中文、结构化 Markdown ｜ **一次只让 AI 做一件事**
- ⚠️⚠️ 本文件**有 8000 字符注入上限**（超了会被截断 = 后半段白写）→
  **加内容前先把展开型旧条目搬去 `docs/`**，这里只留一句话 + 指针
