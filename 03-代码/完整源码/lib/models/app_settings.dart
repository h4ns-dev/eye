import 'package:flutter/material.dart';

import 'reminder_strength.dart';

/// eye眼 · 全部可持久化的设置项
///
/// 默认值依据已冻结的需求：
///   - 默认时长 45 分钟（Q8）
///   - 深色模式默认关闭（用户指定）
///   - 字体缩放 1.0（原始大小）
///
/// 注意：**「怎么抢占屏幕」不在这里** —— 它由提醒强度固定绑定
/// （中度 = 最大化 + 置顶，重度 = 全屏接管），不再是一项设置。
/// 见 `models/takeover_mode.dart` 的 `TakeoverMode.forStrength()`。
@immutable
class AppSettings {
  const AppSettings({
    this.durationMinutes = 45,
    this.strength = ReminderStrength.medium,
    this.fontScale = 1.0,
    this.darkModeEnabled = false,
    this.scheduledDarkModeEnabled = false,
    this.darkModeStart = const TimeOfDay(hour: 22, minute: 0),
    this.darkModeEnd = const TimeOfDay(hour: 7, minute: 0),
    this.quietHoursEnabled = false,
    this.quietHoursStart = const TimeOfDay(hour: 22, minute: 0),
    this.quietHoursEnd = const TimeOfDay(hour: 7, minute: 0),
    this.closeToTray = true,
    this.alertWithSound = false,
  });

  /// 提醒间隔（分钟），默认 45
  final int durationMinutes;

  /// 提醒强度，默认中度
  final ReminderStrength strength;

  /// 全局字体缩放（0.85 ~ 1.5）
  final double fontScale;

  /// 深色模式 —— 手动开关，默认关闭
  final bool darkModeEnabled;

  /// 定时深色模式 —— 总开关，默认关闭
  final bool scheduledDarkModeEnabled;

  /// 定时深色 —— 开始时间（默认 22:00）
  final TimeOfDay darkModeStart;

  /// 定时深色 —— 结束时间（默认 07:00）
  final TimeOfDay darkModeEnd;

  // ── 免打扰时段（Q6）────────────────────────────────────────

  /// 免打扰总开关，默认关闭
  final bool quietHoursEnabled;

  /// 免打扰开始时间（默认 22:00）
  final TimeOfDay quietHoursStart;

  /// 免打扰结束时间（默认 07:00）
  final TimeOfDay quietHoursEnd;

  // ── 托盘 ────────────────────────────────────────────────

  /// 点窗口右上角的 × 时缩到系统托盘（而不是退出程序），默认开启
  ///
  /// 关掉它就恢复成「点 × 直接退出」的老行为。
  /// 注意：**光有这个开关还不能退出** —— 真正退出走托盘菜单里的
  /// 「退出 eye眼」，或者把这个开关关掉再点 ×。
  final bool closeToTray;

  // ── 提醒时的声音 / 震动（Q7）─────────────────────────────

  /// 提醒弹出时发出声音（Android 上同时震动），**默认关闭**。
  ///
  /// 需求 Q7 定的默认值就是「纯视觉」—— 提醒的目的是打断，不是吓人一跳；
  /// 在办公室、图书馆这类地方突然响一声，用户下次就不敢开着它了。
  ///
  /// 两个平台的落地方式不一样，但语义一致：
  ///   - **Android**：在 `NotificationBridge` 里预建了两条通知渠道
  ///     （`eye_reminder_silent` / `eye_reminder_alert`），按这个开关切换。
  ///     之所以要两条渠道，是因为 Android 8.0 起**渠道的声音设定创建后就
  ///     改不了**，只能用「换渠道」代替「改渠道」。
  ///   - **Windows**：`local_notifier` 的 `silent` 参数，一条通知一个值，
  ///     没有渠道这层麻烦。
  ///
  /// ⚠️ 重度提醒**没有任何开关可以绕过它** —— 这个开关只决定「响不响」，
  /// 不决定「弹不弹」。
  final bool alertWithSound;

  /// 时长的合法范围
  static const int minMinutes = 1;
  static const int maxMinutes = 600;

  /// 字体缩放的合法范围
  static const double minFontScale = 0.85;
  static const double maxFontScale = 1.5;

  AppSettings copyWith({
    int? durationMinutes,
    ReminderStrength? strength,
    double? fontScale,
    bool? darkModeEnabled,
    bool? scheduledDarkModeEnabled,
    TimeOfDay? darkModeStart,
    TimeOfDay? darkModeEnd,
    bool? quietHoursEnabled,
    TimeOfDay? quietHoursStart,
    TimeOfDay? quietHoursEnd,
    bool? closeToTray,
    bool? alertWithSound,
  }) {
    return AppSettings(
      durationMinutes: durationMinutes ?? this.durationMinutes,
      strength: strength ?? this.strength,
      fontScale: fontScale ?? this.fontScale,
      darkModeEnabled: darkModeEnabled ?? this.darkModeEnabled,
      scheduledDarkModeEnabled:
          scheduledDarkModeEnabled ?? this.scheduledDarkModeEnabled,
      darkModeStart: darkModeStart ?? this.darkModeStart,
      darkModeEnd: darkModeEnd ?? this.darkModeEnd,
      quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
      quietHoursStart: quietHoursStart ?? this.quietHoursStart,
      quietHoursEnd: quietHoursEnd ?? this.quietHoursEnd,
      closeToTray: closeToTray ?? this.closeToTray,
      alertWithSound: alertWithSound ?? this.alertWithSound,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AppSettings &&
        other.durationMinutes == durationMinutes &&
        other.strength == strength &&
        other.fontScale == fontScale &&
        other.darkModeEnabled == darkModeEnabled &&
        other.scheduledDarkModeEnabled == scheduledDarkModeEnabled &&
        other.darkModeStart == darkModeStart &&
        other.darkModeEnd == darkModeEnd &&
        other.quietHoursEnabled == quietHoursEnabled &&
        other.quietHoursStart == quietHoursStart &&
        other.quietHoursEnd == quietHoursEnd &&
        other.closeToTray == closeToTray &&
        other.alertWithSound == alertWithSound;
  }

  @override
  int get hashCode => Object.hash(
        durationMinutes,
        strength,
        fontScale,
        darkModeEnabled,
        scheduledDarkModeEnabled,
        darkModeStart,
        darkModeEnd,
        quietHoursEnabled,
        quietHoursStart,
        quietHoursEnd,
        closeToTray,
        alertWithSound,
      );
}
