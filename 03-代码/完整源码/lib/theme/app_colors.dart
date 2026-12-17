import 'package:flutter/material.dart';

/// eye眼 · 调色板
///
/// ⚠️ 主色与深色背景由用户指定，勿随意更改：
///   - 主色（Windows 风格淡蓝）: #1D69B4
///   - 深色模式背景（近黑）    : #141414
///
/// 想调整配色，只改这个文件即可，其他文件都从这里取色。
class AppColors {
  const AppColors._();

  // ── 主色 ────────────────────────────────────────────────
  /// 主色 —— Windows 风格淡蓝（用户指定色样）
  static const Color primary = Color(0xFF1D69B4);

  /// 主色浅变体：暗色模式下的强调色
  static const Color primaryLight = Color(0xFF4D9FE3);

  /// 主色深变体：按下态 / 深色描边
  static const Color primaryDark = Color(0xFF15507F);

  // ── 亮色模式（Windows 风格淡蓝）─────────────────────────
  /// 页面背景 —— 极淡蓝灰
  static const Color lightBg = Color(0xFFF2F6FB);

  /// 卡片 / 面板
  static const Color lightSurface = Color(0xFFFFFFFF);

  /// 更浅的一层（输入框、次级面板）
  static const Color lightSurfaceAlt = Color(0xFFE9F0F9);

  /// 描边
  static const Color lightBorder = Color(0xFFD8E3F0);

  /// 文字
  static const Color lightText = Color(0xFF16202B);
  static const Color lightTextSecondary = Color(0xFF5A6A7C);

  // ── 暗色模式（近黑）─────────────────────────────────────
  /// 页面背景 —— 用户指定近黑
  static const Color darkBg = Color(0xFF141414);

  /// 卡片 / 面板
  static const Color darkSurface = Color(0xFF1E1E1E);

  /// 更浅的一层
  static const Color darkSurfaceAlt = Color(0xFF272727);

  /// 描边
  static const Color darkBorder = Color(0xFF353535);

  /// 文字
  static const Color darkText = Color(0xFFEDEDED);
  static const Color darkTextSecondary = Color(0xFF9AA4B0);

  // ── 语义色 ──────────────────────────────────────────────
  /// 中度提醒 —— 淡琥珀
  static const Color warn = Color(0xFFE8A33D);

  /// 重度提醒 —— 沉稳红
  static const Color danger = Color(0xFFD9534F);

  /// 轻度提醒 —— 主色系的青蓝
  static const Color info = Color(0xFF2E8BC0);

  /// 「已就位」—— 权限检查清单上那个绿勾
  ///
  /// 挑的是明度居中的一支绿：浅色底（#FFFFFF）上对比度 3.9:1、
  /// 深色底（#141414）上 5.3:1，两边都立得住，不用分两套。
  static const Color ok = Color(0xFF2E9E5B);

  // ── 全屏提醒（中 / 重度）─────────────────────────────────
  /// 中 / 重度提醒铺满屏幕的那层背景 —— **Windows 蓝屏那种蓝**。
  ///
  /// 用户指定色样（就是主色 [primary] 的 `#1D69B4`）。
  ///
  /// 演进的三个阶段：
  ///   1. 纯黑 `0xE6000000` —— 像「程序崩了 / 画面没渲染出来」
  ///   2. 深蓝 `#123E66` —— 稳定但用户嫌「有点难看」
  ///   3. 现在这个 Windows 蓝 —— 用户要的就是「蓝屏时的那种淡蓝」
  ///
  /// **完全不透明**（`0xFF`）：这层就是整块画面的底色，提醒内容直接排在
  /// 它上面（不套卡片），所以必须盖得严实，不能透出底下的主界面。
  ///
  /// ⚠️ 改这个值时要同步改 `windows/runner/win32_window.cpp` 里的
  /// `CreateSolidBrush(RGB(0x1D, 0x69, 0xB4))` —— 窗口类底色要跟着一起变，
  /// 否则全屏切换的那一两帧还是会露出别的颜色。
  static const Color scrim = Color(0xFF1D69B4);

  /// 全屏提醒上的正文色 —— **固定的近白，不跟主题走**
  ///
  /// 这层界面恒为蓝底，所以文字必须是浅色。如果偷懒用
  /// `colorScheme.onSurface`，用户把 App 切到**浅色主题**时就会变成
  /// 深色文字压在蓝底上 —— 基本看不见。
  static const Color scrimText = Color(0xFFF5FAFF);

  /// 全屏提醒上的次级文字（说明、单位、描边按钮文字）
  ///
  /// 对 `scrim` 的对比度约 4.2:1 —— 够用，再浅就糊在背景里了。
  static const Color scrimTextSecondary = Color(0xFFCFE1F4);

  /// 全屏提醒上的描边（半透明白）
  static const Color scrimBorder = Color(0x47FFFFFF);

  /// 全屏提醒上的浅色填充块（按钮悬停底、进度条槽，半透明白）
  static const Color scrimFill = Color(0x30FFFFFF);

  /// 全屏提醒上的深色文字 —— 用在**实心强调色按钮**上。
  ///
  /// 亮黄底上压白字对比度只有 1.6:1，字会"化"在按钮里；
  /// 换成这个深蓝就有 8.4:1，清清楚楚。
  static const Color scrimOnAccent = Color(0xFF0B2E4F);

  // ── 全屏提醒专用强调色 ─────────────────────────────────
  //
  // ⚠️ 为什么不能直接用 [warn] / [danger]：
  //   背景是中等明度的 Windows 蓝（[scrim]），那两个颜色的对比度塌了 ——
  //   - 琥珀 #E8A33D 对 #1D69B4 只有 2.6:1
  //   - 红   #D9534F 对 #1D69B4 只有 **1.4:1** —— 96px 的倒计时几乎看不见
  //
  // ⚠️ 2026-09-16 用户定案：**中度和重度都用这一支亮黄**，不再分两色。
  //   所以全屏提醒这层看不出强度色差（靠图标和文案区分），
  //   主界面（浅色/深色底）仍然走 [warn] / [danger]，那边对比度够。

  /// 全屏提醒 · 强调色（亮黄）—— 倒计时数字、图标、进度条、实心按钮
  ///
  /// 对 [scrim] 的对比度约 **4.1:1**，比原来的琥珀（3.7:1）还好一点。
  static const Color scrimAccent = Color(0xFFFFD93D);
}
