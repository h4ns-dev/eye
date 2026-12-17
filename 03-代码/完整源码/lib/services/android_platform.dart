import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/eye_log.dart';

/// eye眼 · Android 各项系统状态（阶段 5）
///
/// 每一项都从**用户视角**命名：`true` = 这一项不用管了。
/// 界面上直接拿来画勾或叉，不做二次推断 —— 推断散了就没人说得清
/// 「这一项到底算不算通过」。
@immutable
class AndroidSystemStatus {
  const AndroidSystemStatus({
    required this.notificationsEnabled,
    required this.notificationPermission,
    required this.batteryUnrestricted,
    required this.fullScreenIntent,
    required this.canDrawOverlays,
  });

  /// 通知**总开关**（系统设置里 eye眼的通知有没有被整个关掉）
  final bool notificationsEnabled;

  /// 通知的运行时权限（Android 13+ 才有这一层，更低版本恒为已授予）
  final bool notificationPermission;

  /// 已经在「电池优化白名单」里。
  ///
  /// 不在白名单里的话，国产 ROM 会在息屏后把进程冻住 —— 计时原地停摆，
  /// 早上醒来也不会有任何提醒。
  final bool batteryUnrestricted;

  /// 系统允许本应用使用「全屏通知」。
  ///
  /// Android 14（API 34）起这一项默认对普通应用关闭，要用户手动开。
  /// 它只在锁屏或熄屏时把界面拉起来。屏幕亮着、人正在用别的 App 时，
  /// 系统仍会把它降成横幅。
  final bool fullScreenIntent;

  /// 已授予「显示在其他应用上层」。
  ///
  /// 有它，后台才能把 eye眼 拉到正在用的软件前面。没有运行时弹窗，
  /// 只能跳系统设置让用户自己开。
  final bool canDrawOverlays;

  /// 通知这条路通不通 —— 轻度提醒能不能弹出来全看它
  bool get notificationsReady => notificationsEnabled && notificationPermission;

  /// 四项能查到状态的开关：通知、电池、全屏通知、悬浮窗。
  /// 自启动和「后台弹出界面」查不到，不进这里。
  bool get allGood =>
      notificationsReady &&
      batteryUnrestricted &&
      fullScreenIntent &&
      canDrawOverlays;

  /// 还有几项没搞定（用来决定设置页上要不要挂个红点）
  int get pendingCount => <bool>[
        notificationsReady,
        batteryUnrestricted,
        fullScreenIntent,
        canDrawOverlays,
      ].where((ok) => !ok).length;
}

/// eye眼 · Android 平台杂务门面（阶段 6）
///
/// 对应原生侧 `android/app/src/main/kotlin/com/eyeeye/eye/AndroidBridge.kt`。
/// 是三件事的入口，跟原生那个类一一对应：
///
/// | 干什么 | 方法 |
/// |---|---|
/// | 查各种权限状态 | [getStatus] |
/// | 跳到对应的系统设置页 | `openXxxSettings` 系列 |
/// | 提醒期间让屏幕保持亮着 | [setKeepScreenOn] |
///
/// ## 为什么全是「查」和「跳」，没有「申请」
///
/// 除了通知权限（`POST_NOTIFICATIONS`）能走标准运行时弹窗，其余几项
/// 在国产 ROM 上**没有统一的申请 API** —— 自启动、后台弹出界面、
/// 电池白名单，各家都在自己的设置里，而且大多不允许第三方直接跳转去申请。
/// 与其写一堆注定被拒的自动申请，不如老实给用户一张清单：
/// 每一项说明「为什么需要」+ 一个「去设置」按钮。
///
/// 所以这个类的用法固定是：**进设置页时 [getStatus] 查一次 → 用户点按钮
/// [openXxxSettings] 跳出去 → 回到前台时再 [getStatus] 查一次**。
/// 「回来时重新查」这一步不能省：用户到底有没有在系统设置里点成功，
/// 只有系统自己知道，App 这边猜不得。
class AndroidPlatform {
  AndroidPlatform._();

  /// 与 `AndroidBridge.kt` 里的 CHANNEL_NAME 必须一致
  static const MethodChannel _channel = MethodChannel('eye/android');

  /// 只有 Android 有这些东西
  static bool get isSupported => Platform.isAndroid;

  // ── 查状态 ──────────────────────────────────────────────

  /// 读一次系统状态。
  ///
  /// 返回 `null` 表示**没读到**（不是 Android / 原生桥缺失 / 调用失败）。
  /// 界面拿 `null` 显示「读取失败」，而不是假装一切正常 ——
  /// 假装正常会让用户以为提醒是好的，实际上一声不吭。
  static Future<AndroidSystemStatus?> getStatus() async {
    if (!isSupported) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, bool>('getStatus');
      if (raw == null) return null;
      return AndroidSystemStatus(
        notificationsEnabled: raw['notificationsEnabled'] ?? false,
        notificationPermission: raw['notificationPermission'] ?? false,
        batteryUnrestricted: raw['batteryUnrestricted'] ?? false,
        fullScreenIntent: raw['fullScreenIntent'] ?? false,
        canDrawOverlays: raw['canDrawOverlays'] ?? false,
      );
    } on MissingPluginException {
      eyeLog('Android 平台通道不可用（原生桥没编进来？）');
      return null;
    } on PlatformException catch (e) {
      eyeLog('读取 Android 系统状态失败：$e');
      return null;
    }
  }

  // ── 跳系统设置 ──────────────────────────────────────────

  /// 弹系统的通知权限对话框（Android 13+；更低版本直接返回 true）。
  ///
  /// **不回执**是刻意的，见 `AndroidBridge.requestNotificationPermission`
  /// 的注释：调用方过一会儿重新 [getStatus] 就行。
  static Future<bool> requestNotificationPermission() =>
      _invoke('requestNotifications', '申请通知权限');

  /// 本应用的通知设置页
  static Future<bool> openNotificationSettings() =>
      _invoke('openNotificationSettings', '打开通知设置');

  /// 系统的「是否允许电池优化」对话框（点「允许」即进白名单）
  static Future<bool> openIgnoreBatteryOptimizations() =>
      _invoke('openIgnoreBatteryOptimizations', '打开电池优化设置');

  /// 「允许全屏通知」设置页（Android 14+）
  static Future<bool> openFullScreenIntentSettings() =>
      _invoke('openFullScreenIntentSettings', '打开全屏通知设置');

  /// 「显示在其他应用上层」
  static Future<bool> openOverlaySettings() =>
      _invoke('openOverlaySettings', '打开悬浮窗设置');

  /// 国产 ROM 的「后台弹出界面」。页面因厂商而异，打不开时返回 false。
  static Future<bool> openBackgroundPopupSettings() =>
      _invoke('openBackgroundPopupSettings', '打开后台弹出设置');

  /// 亮屏时把 eye眼 拉到最前面。
  ///
  /// 没有悬浮窗权限时返回 false，调用方应改发全屏通知。
  /// 返回 true 只表示启动请求已发出，界面是否真的到了最前面，
  /// 用 `AppRuntime.waitForForeground` 确认。
  static Future<bool> bringToFront() => _invoke('bringToFront', '拉到前台');

  /// 自启动管理页（各家 ROM 的页面都不一样，原生侧会挨个试）
  static Future<bool> openAutoStartSettings() =>
      _invoke('openAutoStartSettings', '打开自启动设置');

  /// 本应用的应用详情页 —— 什么都跳不过去时的最终兜底
  static Future<bool> openAppSettings() =>
      _invoke('openAppSettings', '打开应用设置');

  /// 统一走一遍异常兜底，省得每个方法抄一遍 try/catch
  static Future<bool> _invoke(String method, String what) async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      eyeLog('$what失败：原生桥不可用');
      return false;
    } on PlatformException catch (e) {
      eyeLog('$what失败：$e');
      return false;
    }
  }

  // ── 屏幕常亮 ────────────────────────────────────────────

  /// 提醒的那 1 分钟里让屏幕保持亮着。
  ///
  /// ⚠️ **开和关必须配平**（`WindowPresenter.release` 里会关掉）。
  /// 只开不关会一直吃电，而且用户完全察觉不到是谁干的。
  static Future<void> setKeepScreenOn(bool on) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', <String, Object?>{
        'on': on,
      });
    } on PlatformException catch (e) {
      // 拿不到就算了，最多是提醒期间屏幕可能自己黑掉
      eyeLog('设置屏幕常亮失败：$e');
    } on MissingPluginException {
      // 原生桥不在，静默跳过
    }
  }
}
