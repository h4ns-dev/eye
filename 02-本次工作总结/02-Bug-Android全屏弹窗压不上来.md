# Bug ②：切到别的应用后，全屏提醒弹窗不顶到最上层

> 状态：🟡 **不是代码 bug，是 Android 平台限制** → 已改用「悬浮窗豁免」路线
> 相关提交：无（该路线截至 2026-12-14 仍**未提交**，但已构建进 20261212 的 APK）

---

## 1 · 用户原话

> 「如果我切到别的应用后，他的全屏弹窗不会像电脑上一样直接弹到顶层。」

预期：时间到了，不管我在刷什么，提醒界面直接盖上来（Windows 上就是这样）。

---

## 2 · 根因：Android 13 起，系统**明确不允许**这条

排查一开始怀疑「全屏通知权限没放行」（Android 14 起普通应用默认不给
`USE_FULL_SCREEN_INTENT`）。但用户反馈两条关键信息，直接排除了这个嫌疑：

| 信息 | 结果 |
|---|---|
| 手机系统 | **Android 16** |
| 设置页权限清单 | **四项全绿** |

`AndroidBridge.collectStatus()` 里 `canUseFullScreenIntent()` 返回 `true`，
说明权限这一关**已经过了**。于是转向官方文档，找到了根因原文。

### 官方文档原文（`Notification.Builder#setFullScreenIntent`）

> 从 `Build.VERSION_CODES.TIRAMISU`（**Android 13 / API 33**）开始，
> **当用户正在使用设备时，系统 UI 会显示一条横幅通知（heads-up），
> 而不会启动这个 Intent。**

所以真实行为是一张表：

| 屏幕状态 | `setFullScreenIntent` 的实际表现 |
|---|---|
| **锁屏 / 熄屏** | ✅ 真的启动界面、全屏 |
| **亮屏、用户正在用别的 App** | ❌ **降级成一条横幅**，界面不启动 |

**用户手机 Android 16 上的表现完全正确、符合 Google 设计。**
`canUseFullScreenIntent() == true` 也改变不了这一点 —— 它只代表「开关是开的」，
不代表「你正在用手机时系统会真的拉起界面」。

> ⚠️ **结论：在 Android 上，「像 Windows 那样顶到正在用别的 App 的用户眼前」
> 用全屏 Intent 做不到。这条别再试着"修"。**

用户当时看到的正是「一条横幅：该休息一下了 · 重度提醒 · 点一下回到 eye眼」
—— 与此完全吻合。

---

## 3 · 三条可选路线（当时交给用户拍板）

| | 方案 | 效果 | 代价 |
|---|---|---|---|
| **A** | 接受现状：只留高优先级横幅 | 温和，符合 Google 意图 | 达不到「强制打断」 |
| **B** ⭐ | **悬浮窗豁免**：申请 `SYSTEM_ALERT_WINDOW`，用 `startActivity` 把界面拉到最前 | **亮屏时能真的盖住别的 App** | 需用户手动授予；国产 ROM 可能还有一道「后台弹出界面」 |
| **C** | `AlarmManager.setAlarmClock()` 走「闹钟」语义 | 系统允许全屏拉起，最强 | 需精确闹钟权限、更耗电、上架需声明用途、语义偏了 |

**用户选了 B**（技术上更贴合「护眼提醒」的语义，且不需要冒充闹钟）。

### 为什么 B 在技术上成立

Android 对「后台启动 Activity」的限制有一个**豁免**：
持有 `SYSTEM_ALERT_WINDOW`（显示在其他应用上层）的应用，
可以从后台 `startActivity` 把界面顶上来。这不是钻空子，
是系统为悬浮窗类应用留的正式通道。

---

## 4 · 顺手排除的另一条错误路径

`NotificationBridge.post()` 里 `contentIntent`（requestCode 1001）与
`fullIntent`（requestCode 1002）**共用同一个 `tapIntent` 对象**。
一度怀疑这是根因。核实后：`FLAG_UPDATE_CURRENT` 下不同 requestCode
不会互相覆盖，**这条不是问题**（但代码上仍建议未来各自新建 Intent 更清晰）。

---

## 5 · 遗留

- [ ] 「后台弹出界面」在部分国产 ROM 上与悬浮窗拆开，且**无法查询状态** →
      只能给入口，靠 `waitForForeground()` 超时兜底
- [ ] 若后续要「连国产 ROM 的二次开关也免掉」，只能评估方案 C
