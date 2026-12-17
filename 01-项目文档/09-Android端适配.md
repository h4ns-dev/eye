# 09 · Android 端适配

> 阶段 6（路线图里的「移植 Android」）。**Windows 端的代码逻辑一行没动** —— 只把几处「Windows 专有」的
> 文案改成了平台中立的说法（`reminder_strength.dart`、设置页）。
>
> 代码改动集中在三层：`android/app/src/main/kotlin/`（新建 4 个桥 + 1 个前台服务）、
> `lib/services/`（4 个门面）、以及少量平台分流。

---

## 1 · 一句话架构

Android 端**不新建一套 UI，也不复制一份计时逻辑**。整个 App 的业务代码
（计时内核、免打扰、应急额度、三级提醒、设置）**两边完全共用**，只在
「必须跟操作系统打交道」的那几处按平台分流。

```
                    ┌──────────────────────────────┐
                    │   Dart（两端共用，占 95%）      │
                    │   TimerController / Settings / │
                    │   EscapeQuota / 页面 / 弹窗     │
                    └──────────────┬───────────────┘
                                   │  四个 MethodChannel
        ┌───────────────┬──────────┴──────────┬───────────────┐
        │               │                     │               │
 eye/screen_state  eye/notifications    eye/foreground    eye/android
        │               │                     │               │
  ┌─────┴─────┐   ┌─────┴─────┐        ┌──────┴──────┐  ┌─────┴─────┐
  │  Windows  │   │  Windows  │        │  Windows    │  │  Windows  │
  │ flutter_  │   │  local_   │        │  —— 没有     │  │  window_  │
  │ window.cpp│   │  notifier │        │  对应物      │  │  manager  │
  │ (电源通知) │   │           │        │  (窗口一直在) │  │ tray/自启  │
  ├───────────┤   ├───────────┤        ├─────────────┤  ├───────────┤
  │  Android  │   │  Android  │        │  Android    │  │  Android  │
  │ ScreenState│  │Notification│       │ Foreground  │  │ Android   │
  │  Bridge.kt│   │  Bridge.kt│        │ Bridge.kt + │  │ Bridge.kt │
  │ (亮灭广播) │   │ (通知渠道) │        │EyeForeground│  │(权限/跳转) │
  │           │   │           │        │Service.kt   │  │           │
  └───────────┘   └───────────┘        └─────────────┘  └───────────┘
```

**通道名、方法名、参数格式两边一致** —— 所以 Dart 侧的 `ScreenStateService`
里没有一句「如果平台是 Android 就……」，只有 `getScreenState` /
`screenStateChanged` 两个约定。

`eye/foreground` 是四个里唯一**桌面端没有对应物**的：Windows 上窗口一直在，
用户抬眼就能看到剩余时间，不需要往通知栏挂一条。它的 Dart 侧门面
（`ForegroundService.isSupported`）在非 Android 上直接返回 `false`，
所以 `app.dart` 里只有一行 `if`，业务代码完全不知情。

---

## 2 · 三个原生桥

### 2.1 `ScreenStateBridge.kt` → 通道 `eye/screen_state`

| | |
|---|---|
| **方法** | `getScreenState` → `"on"` / `"off"` |
| **回调** | `screenStateChanged("on" / "off")` |
| **信号源** | `ACTION_SCREEN_ON` / `ACTION_SCREEN_OFF` 动态广播 |
| **当前状态** | `PowerManager.isInteractive()` |

三个必须知道的点：

1. **接收器挂在 `applicationContext` 上，而且**永不注销**。
   挂在 Activity 上的话，系统因内存压力销毁后台 Activity 之后就没了 ——
   计时会悄悄退化成「手机开了多久」。挂在 application 上，
   只要进程活着就一直能收到，正好对上「进程就是计时器本身」这个模型。

2. **Android 13+（API 33）`registerReceiver` 必须显式声明导出行为。**
   这里用 `RECEIVER_EXPORTED` 而不是 `NOT_EXPORTED`：
   `ACTION_SCREEN_ON/OFF` 是 **protected broadcast**（只有系统 uid 能发），
   第三方伪造不出来，导出没有安全风险；反过来 `NOT_EXPORTED` 会因为
   「发送方 uid ≠ 应用 uid」把系统广播一起挡掉，直接收不到。

3. **不能用粘性广播读当前状态。** `ACTION_SCREEN_ON/OFF` 不是 sticky 的，
   注册后拿不到「最后一条」，必须问 `PowerManager.isInteractive()`。

### 2.2 `NotificationBridge.kt` → 通道 `eye/notifications`

| | |
|---|---|
| **方法** | `init`（建渠道）、`show`（发通知） |
| **`show` 参数** | `title` / `body` / `silent` / `fullScreen` |
| **返回** | `bool` —— 系统收下了吗（`false` 时 Dart 侧退回应用内横幅） |

**渠道是两条，不是一条：**

| 渠道 ID | 横幅 | 声音 | 震动 |
|---|---|---|---|
| `eye_reminder_silent` | ✅ | ❌ | ❌ |
| `eye_reminder_alert` | ✅ | ✅ | ✅ |

**为什么要两条**：Android 8.0 起「声音 / 震动」属于渠道属性，
**渠道一旦创建就改不了**（用户手改的除外）。需求 Q7 要求声音做成设置项，
只有一个渠道的话这个开关就是失效的 —— 所以「改渠道」变成「换渠道」。

**`fullScreen` 只负责锁屏 / 熄屏时把界面拉起来。**
Android 10 起禁止后台应用直接 `startActivity`，而且拦下来是不报错的。
`setFullScreenIntent()` 是锁屏那条路。少了它，锁屏时中 / 重度提醒
就只是一条普通横幅。

**亮屏、人正在用别的 App 时，走悬浮窗豁免，不走全屏通知。**
用户授予 `SYSTEM_ALERT_WINDOW`（「显示在其他应用上层」）之后，
`AndroidBridge.bringToFront()` 可以用 `startActivity` 把 `MainActivity`
拉到最前面。没授予时 `bringToFront` 直接返回 false，再退回这条全屏通知。

#### ⚠️⚠️ 但这条路**只在「屏幕锁着 / 熄屏」时真的全屏**（2026-09-19 查证）

这是全项目最重要的一条 Android 限制，**别再试图用 `setFullScreenIntent`
实现「用户正在用别的 App 时强势弹全屏」—— 系统不给**。

官方 `Notification.Builder#setFullScreenIntent` 文档原文：

> 从 `Build.VERSION_CODES.TIRAMISU`（**Android 13 / API 33**）开始，
> **当用户正在使用设备时，系统 UI 会显示一条横幅通知（heads-up），
> 而不会启动这个 Intent。**

所以真实行为是：

| 屏幕状态 | `setFullScreenIntent` 的实际表现 |
|---|---|
| **锁定 / 熄屏** | ✅ 真的全屏拉起界面 |
| **亮着且用户正在用** | ❌ **降级成横幅通知**，`PendingIntent` 不启动 |

再叠上 Android 14（API 34）的收紧：`USE_FULL_SCREEN_INTENT`
**只默认授予「闹钟」和「通话」类应用**，其余应用要用户手动放行；
而且 `canUseFullScreenIntent()` 返回 `true` **只代表开关是开的**，
**不代表系统在「用户正在使用」状态下会真的拉起界面**。

> 用户实测环境：**Android 16**，设置页四项清单**全绿**
> （`canUseFullScreenIntent()` == true）。但仍然只在锁屏时全屏 ——
> 证实了上面这条限制，而不是权限没给。

**结论**（2026-12-11 起按这个做）：

全屏通知**做不到**「人正在用别的 App 时把界面顶上来」。这条限制还在，
别再改 `setFullScreenIntent` 去修它。亮屏抢前台改走悬浮窗豁免：

1. **`SYSTEM_ALERT_WINDOW` + `bringToFront()`**（现状）—— 用户开一次
   「显示在其他应用上层」，到点由前台服务把 `MainActivity` 拉上来，
   然后铺现有的全屏提醒。锁屏 / 没给悬浮窗时，仍退回全屏通知。
2. 国产 ROM 往往另有「后台弹出界面」，查不到状态。悬浮窗已开但界面
   仍不上来时，去设置页那一行，不要再改全屏通知。

**原生 `Notification.Builder` 没有 `setSilent()`。** 那是 androidx 的
`NotificationCompat.Builder` 才有的方法，写上就是 `Unresolved reference`，
编译直接挂（2026-09-20 踩过，见 §5.3）。

### 2.3 `AndroidBridge.kt` → 通道 `eye/android`

| 方法 | 干什么 |
|---|---|
| `getStatus` | 一次返回能查到的状态：通知、电池、全屏通知、悬浮窗 |
| `requestNotifications` | 弹系统的通知授权对话框（Android 13+） |
| `openNotificationSettings` | 跳本应用的通知设置页 |
| `openIgnoreBatteryOptimizations` | 跳「是否允许电池优化」对话框 |
| `openOverlaySettings` | 跳「显示在其他应用上层」 |
| `bringToFront` | 有悬浮窗权限时把 `MainActivity` 拉到最前面；没有则返回 false |
| `openBackgroundPopupSettings` | 跳国产 ROM 的「后台弹出界面」（查不到状态，打不开就到应用详情） |
| `openFullScreenIntentSettings` | 跳「允许全屏通知」页（Android 14+，只服务锁屏 / 熄屏） |
| `openAutoStartSettings` | 跳自启动管理页（**挨个试各家 ROM 的组件名**） |
| `openAppSettings` | 跳本应用的应用详情页（最终兜底） |
| `setKeepScreenOn` | 提醒期间让屏幕别睡 |

**Activity 引用用 `WeakReference`** —— 这个 object 是进程级单例，
活的时间比任何 Activity 都长，强引用会在每次屏幕旋转时泄漏一个。

### 2.4 `ForegroundBridge.kt` + `EyeForegroundService.kt` → 通道 `eye/foreground`

| | |
|---|---|
| **方法** | `sync`（起服务或改内容）、`stop`（撤通知 + 停服务） |
| **`sync` 参数** | `title` / `text` / `countdownEndMs`（可选，有值就画倒计时） |
| **通知 ID** | `6649190`（提醒那条是 `6649189`，**刻意错开**） |
| **渠道** | `eye_status`，`IMPORTANCE_LOW` |

这是**四条通道里唯一桌面端没有对应物**的一条：Windows 上窗口一直在，
用户抬眼就能看到剩余时间，不需要往通知栏挂东西。
它解决的是另外两件事：

1. **看得见** —— 用户不点开 App 就知道还剩多久。
2. **活得久** —— 带前台服务的进程优先级接近前台应用，被系统冻结 /
   回收的概率显著降低。对「一整天在后台默默计时、到点必须弹出来」的应用
   来说，**第 2 条比第 1 条还重要**。

#### 通知栏上会出现的四种状态

| 时机 | 标题 | 正文 | 倒计时 |
|---|---|---|---|
| 正常计时中 | `eye眼 · 护眼中` | 每 45 分钟休息一次 · 已亮屏 12 分钟 | ✅ 走秒 |
| 屏幕熄灭 | `eye眼 · 已暂停` | 屏幕已关闭，计时暂停；亮起来接着算 | ❌ |
| 免打扰时段 | `eye眼 · 免打扰` | 22:00–07:00 期间到点不提醒，计时照常走 | ❌ |
| 提醒进行中 | `eye眼 · 该休息了` | 休息 1 分钟，等倒计时结束就自动继续 | ❌ |
| 停用 / 冷启动 | —— 通知消失，服务停掉 | | |

四种状态由 **Dart 侧**的 `ForegroundStatus.from()` 算出来，
原生侧只负责画。判断顺序就是优先级顺序（提醒 > 免打扰 > 熄屏 > 正常），
集中在一个函数里，散开了没人说得清哪个条件先判。

#### ⭐ 倒计时交给系统画，不每秒推通知

```kotlin
builder.setUsesChronometer(true)
builder.setWhen(结束时刻)
builder.setChronometerCountDown(true)
```

设置完之后，**SystemUI 会把这个字段渲染成一个自动走秒的倒计时**。
于是 App 只需要在「这句话变了」的时候推一次（大约一分钟一次），而不是
每秒推一次。省下的是每分钟 60 次跨进程调用，顺带还解决了
「进程被系统冻结时通知栏数字跟着停住」的观感问题 —— 因为走秒的是
SystemUI 自己，跟 App 进程死没死无关。

配套的是 Dart 侧那个 [signature]：**判据里刻意不含 `countdownEndMs`**
（它每秒都在变），只比 `title + text`。而正文里的「已亮屏 X 分钟」
**只精确到分钟** —— 带上秒就又回到「每秒推一次」的老路了。

> `signature` 的实现见 `lib/services/foreground_service.dart`。

#### 更新的两条路（这是这个桥最绕的地方）

Android 12（API 31）起**禁止 App 在后台启动前台服务**，
违规抛 `ForegroundServiceStartNotAllowedException`。
而本应用最常见的场景恰恰是「用户把 eye眼 切到后台去干别的」——
每次内容更新都会撞上这条限制。

绕法是有的：**只要服务已经在跑，直接用 `NotificationManager.notify()`
更新同一个 ID 就行，`notify()` 完全不受后台限制**。所以 `sync` 分两条路：

```
服务在跑？ ── 是 ──→ nm.notify()             （后台也走得通）
             └─ 否 ──→ startForegroundService()（要求 App 在前台）
```

这就是原生侧要维护一个 `isRunning` 标记的**唯一**原因。

#### 另外三个细节

- **`START_NOT_STICKY`（必须）。** 若让系统在进程被杀后重启服务，
  起来的是一个**没有 Flutter 引擎**的空壳：通知栏会永远停在被杀那一刻的
  剩余时间上，比没有这条通知还糟。
- **`specialUse` 是 Android 14 强制要求的分类。** 这个应用既不是导航、
  通话，也不是数据同步，只能用兜底类。相应地清单里必须声明
  `FOREGROUND_SERVICE_SPECIAL_USE` 权限，`<service>` 里必须用
  `<property>` 说明用途 —— **缺了它 API 34+ 上 `startForeground`
  会抛 `MissingForegroundServiceTypeException`**。
- **`android:stopWithTask="false"`。** 用户从「最近任务」把 eye眼 划掉时
  不要顺手把服务也停了 —— 他划掉的只是那个界面，不是「不想被提醒了」。

---

## 3 · 三级提醒：两个平台的对照

| 强度 | Windows | Android |
|---|---|---|
| **轻度** | 右下角吐司（`local_notifier`） | 通知栏横幅（高优先级渠道） |
| **中度** | 最大化 + 置顶 + 可关弹窗 | 沉浸式全屏（藏状态栏/导航栏）+ 可关弹窗 |
| **重度** | 真全屏 + 不可关弹窗 | 同上 + 不可关弹窗 |

**Android 上没有「两种力度」这回事** —— 提醒界面在，它就是全屏的，
不用跟别的窗口抢层级。所以 `WindowPresenter._engageAndroid()` 不区分
`TakeoverMode`，统一做两件事：

1. `SystemChrome.setEnabledSystemUIMode(immersiveSticky)` —— 藏掉系统栏
2. `AndroidPlatform.setKeepScreenOn(true)` —— 别让屏幕自己睡过去

第 2 条容易被忽略但很关键：用户盯着提醒看、没碰手机，系统到点会自己息屏；
屏幕一灭 `ScreenStateService` 就判成「用户离开了」，计时暂停，
界面上还会跳出「屏幕已关闭 · 计时暂停」，观感很怪。

**「App 在后台时怎么把界面顶上来」是另一件事**，在 `HomePage._fireReminder`
里做，不属于 `WindowPresenter`：

```
计时到点（中 / 重度）
  → 判断 App 在不在前台
  → 不在、屏幕亮着、有悬浮窗：bringToFront()
  → 否则（锁屏 / 没给悬浮窗）：发 fullScreenIntent 通知
         锁屏能拉起，亮屏只剩横幅
  → AppRuntime.waitForForeground()（最长 8 秒）
  → 等到（或超时）才开始弹那 1 分钟
```

**为什么要等**：不等的话提醒会在**后台**就开始走秒，用户切回来可能只剩
十几秒甚至已经结束了，等于白提醒一轮。超时返回 `false` 而不是抛异常 ——
拉不起来（没给悬浮窗，或「后台弹出界面」还关着）是很正常的情况，照常提醒即可。

**轻度不做这一步**：轻度的定义就是「不打断」，给一条通知横幅就够，
不该把用户从手头的事里拽出来。

---

## 4 · 设置页的检查清单（仅 Android）

App 内的设置用户能自己改，但这几项**是系统的开关，App 改不了**，
只能引导。所以设置页上做成一张清单：哪项没就位、为什么需要、去哪儿开。

| 项 | 不做的后果 |
|---|---|
| **通知** | 轻度提醒等于不存在（系统静默丢弃，不报错） |
| **后台不被冻结** | 息屏后进程被冻住，计时原地停摆，早上也不提醒 |
| **显示在其他应用上层** | 亮屏且正在用别的 App 时，中 / 重度提醒靠它把界面拉到最前面。没开就只剩通知横幅 |
| **全屏通知** | **只在锁屏 / 熄屏时**把界面拉起来。屏幕亮着时系统仍只弹横幅（详见 §2.2） |
| **后台弹出界面** | 部分国产 ROM 把这项和悬浮窗拆开。查不到状态，只能给入口。悬浮窗已开仍拉不起来时先看它 |
| **开机自启动** | 开机后不会自己跑起来（这一项各家都不开放查询，只能给入口） |
| **常驻状态通知** | —— 这一项**不是权限**，App 自己开的，恒为「已就位」。放在清单里纯粹是**告知**：不说清楚通知栏那条常驻的东西是什么，用户会以为手机中招了 |

两个设计要点：

1. **每次回到前台都重查一遍。** 用户点「去设置」离开 App、在系统设置里
   点完再回来 —— 到底点成了没有只有系统知道，App 猜不得。所以
   `_AndroidSystemSectionState` 挂了 `WidgetsBindingObserver`。
   这也是 `requestNotificationPermission` **刻意不做回执**的原因：
   少维护一条「挂起的回调」，就少一处能出错的地方。

2. **状态是三态的。** `_PermissionRow` 的 `ok` 是 `bool?`：
   `true` 绿勾 / `false` 橙叹号 + 按钮 / **`null` 灰问号 + 按钮**。
   `null` 用在「查不到」的情况（各家 ROM 的自启动、后台弹出界面）。
   老实说「我不知道」比假装「已开启」强 —— 假装开启会让用户以为万事俱备，
   实际上一声不吭。

---

## 5 · 构建踩的三个坑（2026-09-20）

### 5.1 Flutter 插件自带的 buildscript 绕过了项目级镜像

**症状**（构建在**配置阶段**就挂，压根走不到编译）：

```
Could not resolve com.android.tools.build:gradle:8.13.1.
   > Could not GET 'https://dl.google.com/dl/android/maven2/...'
```

**原因**：Flutter 的插件（`shared_preferences_android` 这一类）**每个都自带
一份 buildscript 块**，里面写死了自己要的 AGP / Kotlin 插件版本：

```groovy
buildscript {
    repositories { google(); mavenCentral() }          // ← 它自己声明的
    dependencies { classpath "com.android.tools.build:gradle:8.13.1" }
}
```

这份 `repositories` 跟 `android/build.gradle.kts` 里 `allprojects { repositories }`
那份**毫无关系**，所以照样直奔 `dl.google.com`。

**解药** —— 在项目 `android/build.gradle.kts` 里补一层：

```kotlin
allprojects {
    buildscript.repositories.apply {          // ← 插件自己的构建脚本 classpath
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
    }
    repositories { /* 原本那份 */ }
}
```

root 在配置阶段先替所有子项目塞进去，插件自己那份 `google()` 只能追加在后面。

> 💡 往 `buildscript.repositories` 加仓库**不会**踩到「PREFER_SETTINGS」那个坑
> —— 那个限制只管 `dependencyResolutionManagement` / `project.repositories`。

> ⏱️ 阿里云 google 镜像响应偏慢（实测单文件 11~15 秒），首次解析整条插件链
> 要几分钟，**别当成卡死**。

### 5.2 Kotlin 增量编译跨盘符，直接判 task 失败

**症状**：

```
Execution failed for task ':shared_preferences_android:compileDebugKotlin'.
> Could not close incremental caches in ...\caches-jvm\...
  Suppressed: IllegalArgumentException:
      this and base files have different roots:
      C:\Users\98727\AppData\Local\Pub\Cache\...\shared_preferences_android-2.4.28\...
      and D:\dev\eye\android.
```

**原因**：pub cache 在 **C 盘**、项目在 **D 盘**。Kotlin 增量编译要把源文件
路径转成相对路径存缓存（`RelocatableFileToPathConverter`），跨盘符时
`relativeTo()` 算不出来 → 抛异常。

⚠️ **这不是「缓存没写进去」这么轻** —— 它会让那个 task 直接判 FAILED。

**解药** —— `android/gradle.properties` 加一行：

```properties
kotlin.incremental=false
```

代价只是每次全量编 Kotlin（本项目插件就那几个，实测多花几十秒）。

### 5.3 原生 `Notification.Builder` 没有 `setSilent()`

```
e: NotificationBridge.kt:217:29 Unresolved reference 'setSilent'.
```

`setSilent(boolean)` 是 **androidx 的 `NotificationCompat.Builder`** 才有的方法，
**原生 `Notification.Builder` 根本没有它**。

Android 8.0 以下没有渠道这一层，静音只能靠 `setDefaults(0)`；
8.0 及以上由渠道负责。别想着「双保险」再补一句 `setSilent`。

---

## 6 · 图标

`D:\dev\make_android_icons.py` —— 纯 Pillow 画的（圆底 + 杏仁形眼睛）。

- **传统图标** `mipmap-*/ic_launcher.png`（48/72/96/144/192）→ Android 8 以下
- **自适应图标** `mipmap-anydpi-v26/ic_launcher.xml` +
  `mipmap-*/ic_launcher_foreground.png`（108~432）→ Android 8 及以上

**为什么必须做自适应那套**：只有传统图标的话，Android 8+ 会把它缩小塞进
一个白底圆圈里，看着又小又脏。

**前景只画到 50% 宽**：系统的安全区是中间约 61%，而且滑动桌面时会让前景
做视差移动，画满了会被裁掉。

眼睛画成**杏仁形**（上下两道二次贝塞尔弧交汇）而不是椭圆 ——
椭圆在 48px 这种尺寸上看着像个胶囊。

配色 `#1D69B4` 与 `app_colors.dart` 的 primary / scrim 一致，
并单独写在 `res/values/colors.xml` 里供自适应图标引用。

---

## 7 · 构建命令

```bash
cd /d/dev/eye

# Android release（产物约 48.7MB）
FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter flutter build apk --release

# Windows release（回归用）
FLUTTER_STORAGE_BASE_URL=https://mirrors.cloud.tencent.com/flutter flutter build windows --release

# 产物
build/app/outputs/flutter-apk/app-release.apk      # 48.7MB，debug 签名
build/windows/x64/runner/Release/eye.exe
```

⚠️ `FLUTTER_STORAGE_BASE_URL` 必须显式带上（腾讯云镜像），
否则 Flutter 引擎构件会去 `storage.googleapis.com`（不通）。

⚠️ **`eye.exe` 的时间戳可能不更新** —— Windows 的 exe 只在 C++ 侧改动时才
重新链接。判断这次构建到底有没有生效，看 `data/app.so`（Dart AOT 快照）的
时间戳，别被固定不动的 `eye.exe` 骗了。

装到手机：

```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

分发包：把 release APK 复制成
`D:\dev\dist\eye眼-Android-测试版-<日期>.apk` 就能直接发给别人装
（都是 debug 签名，**同一个包名的新旧版本可以互相覆盖安装**）。

---

## 8 · 还没做的

| 待办 | 说明 |
|---|---|
| **主界面显示今日剩余应急次数** | SCR-01 里有这条，两边都还没做 |
| **动效打磨** | 进度环、弹窗出现动画 |
| **release 签名包** | 现在这个 release APK 用的还是 **debug 签名**；要上架 / 正式分发得配真正的 keystore |
| **首次启动主动请求通知权限** | 现在完全依赖用户自己进设置页看到那张清单 |
