import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';
import '../models/reminder_strength.dart';

/// 设置的读写（落地到 shared_preferences）
///
/// Windows 上落在 `%APPDATA%\<产品名>\shared_preferences.json`，
/// Android 上落在 SharedPreferences。
///
/// 所有读写都吞掉异常 —— 存储坏掉时退回默认值，绝不因为设置读不出来就崩掉 App。
class SettingsService {
  static const String _kDuration = 'duration_minutes';
  static const String _kStrength = 'strength';
  static const String _kFontScale = 'font_scale';
  static const String _kDarkMode = 'dark_mode_enabled';
  static const String _kScheduledDark = 'scheduled_dark_mode_enabled';
  static const String _kDarkStart = 'dark_mode_start_minutes';
  static const String _kDarkEnd = 'dark_mode_end_minutes';
  static const String _kQuietOn = 'quiet_hours_enabled';
  static const String _kQuietStart = 'quiet_hours_start_minutes';
  static const String _kQuietEnd = 'quiet_hours_end_minutes';
  static const String _kCloseToTray = 'close_to_tray';
  static const String _kAlertSound = 'alert_with_sound';

  /// 读取全部设置；任何异常都回落到默认值
  Future<AppSettings> load() async {
    const fallback = AppSettings();
    try {
      final prefs = await SharedPreferences.getInstance();

      final duration = prefs.getInt(_kDuration) ?? fallback.durationMinutes;
      final fontScale = prefs.getDouble(_kFontScale) ?? fallback.fontScale;

      return AppSettings(
        durationMinutes: duration.clamp(
          AppSettings.minMinutes,
          AppSettings.maxMinutes,
        ),
        strength: ReminderStrength.fromStorage(prefs.getString(_kStrength)),
        fontScale: fontScale.clamp(
          AppSettings.minFontScale,
          AppSettings.maxFontScale,
        ),
        darkModeEnabled: prefs.getBool(_kDarkMode) ?? fallback.darkModeEnabled,
        scheduledDarkModeEnabled:
            prefs.getBool(_kScheduledDark) ?? fallback.scheduledDarkModeEnabled,
        darkModeStart: _decodeTime(
          prefs.getInt(_kDarkStart),
          fallback.darkModeStart,
        ),
        darkModeEnd: _decodeTime(
          prefs.getInt(_kDarkEnd),
          fallback.darkModeEnd,
        ),
        quietHoursEnabled:
            prefs.getBool(_kQuietOn) ?? fallback.quietHoursEnabled,
        quietHoursStart: _decodeTime(
          prefs.getInt(_kQuietStart),
          fallback.quietHoursStart,
        ),
        quietHoursEnd: _decodeTime(
          prefs.getInt(_kQuietEnd),
          fallback.quietHoursEnd,
        ),
        closeToTray: prefs.getBool(_kCloseToTray) ?? fallback.closeToTray,
        alertWithSound:
            prefs.getBool(_kAlertSound) ?? fallback.alertWithSound,
      );
    } catch (_) {
      return fallback;
    }
  }

  /// 保存全部设置；写失败不影响内存中的值
  Future<void> save(AppSettings s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kDuration, s.durationMinutes);
      await prefs.setString(_kStrength, s.strength.storageKey);
      await prefs.setDouble(_kFontScale, s.fontScale);
      await prefs.setBool(_kDarkMode, s.darkModeEnabled);
      await prefs.setBool(_kScheduledDark, s.scheduledDarkModeEnabled);
      await prefs.setInt(_kDarkStart, _encodeTime(s.darkModeStart));
      await prefs.setInt(_kDarkEnd, _encodeTime(s.darkModeEnd));
      await prefs.setBool(_kQuietOn, s.quietHoursEnabled);
      await prefs.setInt(_kQuietStart, _encodeTime(s.quietHoursStart));
      await prefs.setInt(_kQuietEnd, _encodeTime(s.quietHoursEnd));
      await prefs.setBool(_kCloseToTray, s.closeToTray);
      await prefs.setBool(_kAlertSound, s.alertWithSound);
    } catch (_) {
      // 忽略：设置写不进去不算致命错误
    }
  }

  /// TimeOfDay → 当天第几分钟
  static int _encodeTime(TimeOfDay t) => t.hour * 60 + t.minute;

  /// 当天第几分钟 → TimeOfDay
  static TimeOfDay _decodeTime(int? minutes, TimeOfDay fallback) {
    if (minutes == null || minutes < 0 || minutes > 1439) return fallback;
    return TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  }
}
