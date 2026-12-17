---
name: flutter-android-foreground-notification
description: 给 Flutter 项目的 Android 端加「前台服务 + 常驻通知」（通知栏显示剩余时间/倒计时/状态），并顺带提升进程存活率。当用户要求"通知栏常驻显示"、"前台服务"、"保活"、"息屏后计时别停"、"显示倒计时通知"，或在 Android 上遇到"进程被冻结导致定时器不走"时使用。
agent_created: true
---

# Flutter · Android 前台服务 + 常驻通知

## 何时用

Flutter 应用需要在 Android 上**常驻通知栏显示一个实时状态**（倒计时、剩余时长、
进度），并且顺带要求进程别被系统冻结 —— 典型是计时器 / 专注 / 提醒类应用。

> 不要引 `flutter_foreground_task` 之类的包。需求通常只有「起、改文案、停」三件事，
> 自己写 ~150 行原生反而更清楚，还省掉一份版本冲突与镜像下载。

## 四个必须先知道的结论

### 1. ⭐ 倒计时交给系统画，不要每秒推通知

```kotlin
builder.setUsesChronometer(true)
builder.setWhen(结束时刻的时间戳)      // System.currentTimeMillis() + remaining
builder.setChronometerCountDown(true)  // API 24+
```

**SystemUI 会把这个字段渲染成自动走秒的倒计时**，App 只在文案变化时推一次
（约一分钟一次）。不这么做只能二选一：每分钟 60 次跨进程调用，
或者进程被冻结时通知栏数字跟着停住。

配套约束（差一个就退化成每秒一推）：
- Dart 侧的判重签名只比 `title + text`，**绝不能把「结束时刻」放进签名**
- 正文里不要出现秒数（「已亮屏 12 分 30 秒」改成「已亮屏 12 分钟」）
- 没有倒计时可走的时刻（暂停 / 结束）记得 `setShowWhen(false)`，别显示一个没意义的「刚刚」

### 2. ⚠️ Android 12+ 禁止**后台**启动前台服务

最容易踩的场景恰恰是主场：用户把 App 切走之后还要更新通知。
`startForegroundService()` 会抛 `ForegroundServiceStartNotAllowedException`。

**绕法：服务已经在跑就 `NotificationManager.notify(同一个ID, 通知)`** ——
`notify()` 完全不受后台限制。所以原生侧要维护一个 `@Volatile var isRunning`，
同步逻辑分两条路：

```
在跑？ → nm.notify(id, buildNotification(...))   （后台也走得通）
  └ 否 → startForegroundService(intent)          （要求 App 在前台）
```

### 3. ⚠️ 必须 `START_NOT_STICKY`

让系统在进程被杀后重启服务，起来的是一个**没有 Flutter 引擎的空壳** ——
通知栏会永远停在被杀那一刻的剩余时间上，比没有这条通知还糟。

### 4. ⚠️ Android 14 的 `specialUse` 要三件套齐全

`specialUse` 是「不匹配任何既有分类」的兜底类型，用它的代价是：

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
...
<service
    android:name=".XxxForegroundService"
    android:exported="false"
    android:stopWithTask="false"
    android:foregroundServiceType="specialUse">
    <property
        android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
        android:value="用英文说清楚这个服务到底干什么" />
</service>
```

**缺 `<property>` 时 API 34+ 上 `startForeground` 直接抛
`MissingForegroundServiceTypeException`**；上架 Google Play 会被人工审核这一条。

`android:stopWithTask="false"` 表示用户从最近任务划掉时**不要**顺手停服务。

## 落地步骤

1. **清单**：上面那三件套 + `POST_NOTIFICATIONS`（无它通知会被静默丢弃）。
2. **原生 Service**：`onStartCommand` 里第一时间
   `startForeground(id, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)`
   （API 34+ 用三参版，以下用两参版）；`ACTION_STOP` 走
   `stopForeground(STOP_FOREGROUND_REMOVE)` + `stopSelf()`。
3. **通知渠道**：单独建一条 `IMPORTANCE_LOW` 渠道（`setSound(null)`、关震动、
   关灯、`setShowBadge(false)`）。别复用「提醒」那条高重要度渠道 ——
   常驻通知一直弹横幅就是骚扰。
   ⚠️ 渠道必须**早于** `startForeground` 建好，否则 Android 8+ 静默丢弃通知。
4. **通知本体**：`setOngoing(true)` + `setOnlyAlertOnce(true)` +
   `setCategory(Notification.CATEGORY_STATUS)` + `setShowWhen(false)`；
   通知 ID 与「提醒类」通知**必须错开**，撞号会互相覆盖。
5. **Bridge**：MethodChannel 只暴露 `sync(title, text, countdownEndMs?)` 和 `stop`，
   参数用平铺的具名参数，别传 Map（省一次 unchecked cast）。
6. **Dart 侧**：一个 `ForegroundStatus`（快照 + `signature` 判重）+
   一个 `ForegroundService`（`isSupported => Platform.isAndroid`）。
   把 `sync()` 挂在计时器/设置的监听上，**判重放在 Dart 里**，
   这样调用方可以放心地每秒调一次。

## 可选：`setForegroundServiceBehavior`（API 31+）

```kotlin
builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
```

不加的话系统可能**延迟 10 秒**才把前台通知显示出来。

## 验证

```bash
dart analyze lib
FLUTTER_STORAGE_BASE_URL=<镜像> flutter build apk --release
```

⚠️ **别靠肉眼检查清单**，看**合并后**的清单：

```
build/app/intermediates/merged_manifest/release/processReleaseMainManifest/AndroidManifest.xml
```

权限、`<service>`、`<property>` 三处都要在。

⚠️ 同时记得跑一次桌面端构建做回归：Flutter 项目里 Dart 代码是共用的，
`Platform.isAndroid` 判断错误会两端一起坏。**桌面端 `eye.exe` 的时间戳通常不变**
（C++ 没改就不重新链接），判断有没有重编要看 `data/app.so`。

## 常见坑速查

| 症状 | 原因 |
|---|---|
| 通知栏一直显示错误的时间 | 用了 `START_STICKY`，重启的是没有 Dart 的空壳 |
| 更新通知在后台静默失败 | 后台又调了一次 `startForegroundService` |
| 通知栏数字卡住不动 | 没用 chronometer，自己在推；或签名里带了倒计时结束时刻 |
| 服务起不来且无日志 | 缺 `FOREGROUND_SERVICE_SPECIAL_USE` 权限或 `<property>` |
| 渠道设置改了没生效 | Android 8+ 渠道创建后声音/震动不可改（只能新建渠道或让用户手改） |
| 通知栏出现两条一样的 | 前台服务通知与提醒通知 ID 撞号 |
