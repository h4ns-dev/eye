import 'package:flutter/material.dart';

import 'app_colors.dart';

/// eye眼 · 主题
///
/// 两套主题：
///   - 亮色：Windows 风格淡蓝（主色 #1D69B4）
///   - 暗色：近黑（背景 #141414）
///
/// 字体大小不在这里处理 —— 它通过根部的 MediaQuery.textScaler 全局缩放，
/// 见 `lib/app.dart`。
class AppTheme {
  const AppTheme._();

  /// 亮色主题
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      brightness: Brightness.light,
    ).copyWith(
      primary: AppColors.primary,
      onPrimary: Colors.white,
      surface: AppColors.lightSurface,
      onSurface: AppColors.lightText,
      outlineVariant: AppColors.lightBorder,
    );

    return _build(
      scheme: scheme,
      background: AppColors.lightBg,
      border: AppColors.lightBorder,
    );
  }

  /// 暗色主题
  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: AppColors.primaryLight,
      onPrimary: const Color(0xFF06121D),
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkText,
      outlineVariant: AppColors.darkBorder,
    );

    return _build(
      scheme: scheme,
      background: AppColors.darkBg,
      border: AppColors.darkBorder,
    );
  }

  static ThemeData _build({
    required ColorScheme scheme,
    required Color background,
    required Color border,
  }) {
    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      dividerColor: border,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          foregroundColor: scheme.primary,
          side: BorderSide(color: scheme.primary, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}
