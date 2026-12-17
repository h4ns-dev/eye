import 'package:flutter/material.dart';

/// 提醒强度（FR-03）
///
/// | 强度 | 表现 | 是否可关闭 | 会挡住别的软件吗 |
/// |------|------|-----------|-----------------|
/// | 轻度 | 系统通知（Windows 右下角吐司 / Android 通知栏横幅）| 不用关，自己散去 | **不会**，也不抢焦点 |
/// | 中度 | 抢占屏幕 + 弹窗 | 可关（「我知道了」或右上角 ×）| 会，持续 1 分钟 |
/// | 重度 | 抢占屏幕 + 弹窗 | **1 分钟内不可关**（走每日 3 次逃生额度）| 会，持续 1 分钟 |
///
/// 三级都持续 1 分钟。
///
/// 「抢占屏幕」在桌面端是「最大化 + 置顶」/「真全屏」，在 Android 上是
/// 「隐藏状态栏与导航栏的沉浸式全屏」—— 见 `WindowPresenter`。
/// 下面的 [description] 都写成平台中立的说法，不偏向哪一边。
enum ReminderStrength {
  light(
    label: '轻度',
    short: '系统通知',
    description: '发一条系统通知，弹出横幅但不打断当前操作',
    icon: Icons.notifications_none_rounded,
  ),
  medium(
    label: '中度',
    short: '可关弹窗',
    description: '盖住其他软件（桌面端会留一条任务栏），'
        '只能点「我知道了」或右上角 × 关闭',
    icon: Icons.crop_free_rounded,
  ),
  heavy(
    label: '重度',
    short: '不可关弹窗',
    description: '铺满整块屏幕（桌面端连任务栏一起盖），'
        '1 分钟内没有关闭入口',
    icon: Icons.lock_outline_rounded,
  );

  const ReminderStrength({
    required this.label,
    required this.short,
    required this.description,
    required this.icon,
  });

  /// 中文名，如「中度」
  final String label;

  /// 简短说明，如「可关弹窗」
  final String short;

  /// 一句话描述
  final String description;

  final IconData icon;

  /// 弹窗是否**存在**关闭入口（顶部 × 或主按钮）。
  ///
  /// ⚠️ 它只回答「有没有出口」，**不代表点哪都能关** ——
  /// 别把它当成「遮罩可点穿」，见 [barrierDismissible]。
  bool get closable => this != ReminderStrength.heavy;

  /// 点弹窗外面的遮罩，能不能关掉提醒 —— **恒为 `false`**，三级强度都不行。
  ///
  /// 曾经这里直接用了 [closable]，于是中度提醒（可关）变成「随手点哪都消失」：
  /// 用户浏览时误触一下提醒就没了，还立刻开始下一轮倒计时，等于白提醒一次。
  /// 提醒的目的就是**打断**，所以遮罩一律不吃点击 ——
  /// 要关只能点明确标出来的那两个入口（右上角 × 或「我知道了」）。
  ///
  /// 单独拎成 getter 是为了让这条规则**可被测试锁住**，防止哪天又被改回去。
  bool get barrierDismissible => false;

  /// 持久化用的 key
  String get storageKey => name;

  /// 从持久化值还原，非法值回落到「中度」
  static ReminderStrength fromStorage(String? key) {
    for (final v in ReminderStrength.values) {
      if (v.name == key) return v;
    }
    return ReminderStrength.medium;
  }
}
