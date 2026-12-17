import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../models/reminder_strength.dart';
import 'settings_service.dart';

/// 设置的运行时控制器（ChangeNotifier）
///
/// 除了托管 [AppSettings]，它还负责两件有状态的事：
/// **定时深色模式**和**免打扰时段**。用一个 30 秒的定时器判断当前状态，
/// 翻转时才通知界面重绘。
///
/// 深色模式的最终判定规则：
///   1. 若「定时深色」已开启，且当前时间落在 [开始, 结束) 区间内 → 深色
///   2. 否则看「手动开关」→ 开则深色，关则浅色
///
/// 这样「定时」负责自动开与自动关，时段外仍由手动开关说了算。
///
/// 免打扰时段（Q6）的判定规则：
///   - 开关开启 **且** 当前时间落在 [开始, 结束) 区间内 → 处于免打扰
///   - 期间到点**跳过这一轮提醒**，计时清零重新开始（用户选定的语义）
///   - 起止时间相同 → 视为不生效（避免「全天免打扰」这种意外）
class SettingsController extends ChangeNotifier {
  SettingsController(this._service, {required AppSettings initial})
      : _settings = initial {
    _lastDark = isDarkNow;
    _lastQuiet = isQuietNow;
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) => _checkTimeBased());
  }

  final SettingsService _service;
  AppSettings _settings;

  Timer? _ticker;
  late bool _lastDark;
  late bool _lastQuiet;

  AppSettings get settings => _settings;

  /// 当前是否应该显示深色主题
  bool get isDarkNow => _computeIsDark(DateTime.now());

  /// 当前是否处于免打扰时段（到点不弹任何提醒）
  bool get isQuietNow => isQuietAt(DateTime.now(), _settings);

  /// 免打扰的判定（抽成静态方法，便于对任意时间点做单元测试）
  static bool isQuietAt(DateTime now, AppSettings s) {
    if (!s.quietHoursEnabled) return false;
    return isInScheduledWindow(now, s.quietHoursStart, s.quietHoursEnd);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }

  // ── 单项更新（全部自动落盘）──────────────────────────────

  Future<void> setDurationMinutes(int minutes) {
    final v = minutes.clamp(AppSettings.minMinutes, AppSettings.maxMinutes);
    return _update(_settings.copyWith(durationMinutes: v));
  }

  Future<void> setStrength(ReminderStrength value) {
    return _update(_settings.copyWith(strength: value));
  }

  Future<void> setFontScale(double value) {
    final v = value.clamp(
      AppSettings.minFontScale,
      AppSettings.maxFontScale,
    );
    return _update(_settings.copyWith(fontScale: v));
  }

  Future<void> setDarkModeEnabled(bool value) {
    return _update(_settings.copyWith(darkModeEnabled: value));
  }

  Future<void> setScheduledDarkModeEnabled(bool value) {
    return _update(_settings.copyWith(scheduledDarkModeEnabled: value));
  }

  Future<void> setDarkModeStart(TimeOfDay value) {
    return _update(_settings.copyWith(darkModeStart: value));
  }

  Future<void> setDarkModeEnd(TimeOfDay value) {
    return _update(_settings.copyWith(darkModeEnd: value));
  }

  Future<void> setQuietHoursEnabled(bool value) {
    return _update(_settings.copyWith(quietHoursEnabled: value));
  }

  Future<void> setQuietHoursStart(TimeOfDay value) {
    return _update(_settings.copyWith(quietHoursStart: value));
  }

  Future<void> setQuietHoursEnd(TimeOfDay value) {
    return _update(_settings.copyWith(quietHoursEnd: value));
  }

  Future<void> setCloseToTray(bool value) {
    return _update(_settings.copyWith(closeToTray: value));
  }

  /// 提醒时是否发出声音（Android 上顺带震动，见 [AppSettings.alertWithSound]）
  Future<void> setAlertWithSound(bool value) {
    return _update(_settings.copyWith(alertWithSound: value));
  }

  // ── 内部 ────────────────────────────────────────────────

  Future<void> _update(AppSettings next) async {
    if (next == _settings) return;
    _settings = next;
    _lastDark = isDarkNow;
    _lastQuiet = isQuietNow;
    notifyListeners();
    await _service.save(next);
  }

  /// 定时器回调：只在「深色 / 免打扰」状态真的翻转时通知，避免无意义重绘
  void _checkTimeBased() {
    final dark = isDarkNow;
    final quiet = isQuietNow;
    if (dark == _lastDark && quiet == _lastQuiet) return;
    _lastDark = dark;
    _lastQuiet = quiet;
    notifyListeners();
  }

  bool _computeIsDark(DateTime now) {
    if (_settings.scheduledDarkModeEnabled &&
        isInScheduledWindow(now, _settings.darkModeStart, _settings.darkModeEnd)) {
      return true;
    }
    return _settings.darkModeEnabled;
  }

  /// 判断某个时刻是否落在 [start, end) 内，**支持跨午夜**（如 22:00 → 07:00）
  ///
  /// 抽成静态方法是为了能直接对任意时间点做单元测试，
  /// 见 `test/` 目录。
  static bool isInScheduledWindow(
    DateTime now,
    TimeOfDay start,
    TimeOfDay end,
  ) {
    final n = now.hour * 60 + now.minute;
    final s = start.hour * 60 + start.minute;
    final e = end.hour * 60 + end.minute;

    // 起止时间相同 → 视为不生效，避免「全天都是深色」这种意外
    if (s == e) return false;

    if (s < e) return n >= s && n < e;
    // 跨午夜：如 22:00 → 07:00
    return n >= s || n < e;
  }
}
