import 'package:flutter/material.dart';

import 'reminder_strength.dart';

/// eye眼 提醒时「抢占屏幕」的两种方式
///
/// 两种方式达到的效果是一样的 —— **提醒盖住用户正在用的软件**，
/// 区别在于「盖得多彻底」和「对窗口动得多狠」：
///
/// | 方式 | 盖住范围 | 对窗口做了什么 | 稳定性 |
/// |---|---|---|---|
/// | 全屏接管 | 整块屏幕，连任务栏一起盖 | 记忆原状态 → 退出最大化 → 置顶 → 真全屏 | 稍低（几帧切换） |
/// | 最大化 + 置顶 | 整个工作区，任务栏那一条留着 | 记忆原状态 → 置顶 → 最大化 | 最高（Windows 最原生） |
///
/// ## 哪个强度用哪种 —— 固定绑定，不由用户选（2026-09-14 用户拍板）
///
/// 见 [forStrength]：
///
/// - **中度 → 最大化 + 置顶**：中度是日常最常用的那一档，走最稳的路，
///   底部留一条任务栏（还能看见时间、顺手点两下），压迫感刚好
/// - **重度 → 全屏接管**：重度是「强制」那一档，铺满整块屏幕，一丝缝隙不留
///
/// 之所以从「用户设置项」改成「按强度固定」：两种方式用户都实测通过了，
/// 于是「哪档强度配多大力度」就成了产品规则，不该再让用户操心一个
/// 只有两格、还看不懂差别的开关。
///
/// 两种实现都完整保留在 [WindowPresenter] 里 —— 哪天想改回来（或者想再给
/// 用户一个开关），只要改 [forStrength] 一行。
enum TakeoverMode {
  fullScreen(
    label: '全屏接管',
    short: '全屏',
    description: '窗口真正铺满整块屏幕，连任务栏也盖住。最彻底，'
        '切换瞬间可能有一两帧闪烁',
    icon: Icons.fullscreen_rounded,
  ),
  maximize(
    label: '最大化 + 置顶',
    short: '最大化',
    description: '窗口最大化后置于最上层，盖住所有其他软件，'
        '只留底部任务栏一条。最稳妥，出问题的概率最低',
    icon: Icons.crop_square_rounded,
  );

  const TakeoverMode({
    required this.label,
    required this.short,
    required this.description,
    required this.icon,
  });

  /// 中文名，如「全屏接管」
  final String label;

  /// 极简名，如「全屏」
  final String short;

  /// 一句话说明
  final String description;

  final IconData icon;

  /// 各强度固定使用的抢占方式。
  ///
  /// 轻度压根不抢屏（它走系统通知），这里给它返回什么都无所谓 ——
  /// 之所以不返回 `null`，是为了让调用方少一个判空分支。
  static TakeoverMode forStrength(ReminderStrength strength) {
    switch (strength) {
      case ReminderStrength.light:
      case ReminderStrength.medium:
        return TakeoverMode.maximize;
      case ReminderStrength.heavy:
        return TakeoverMode.fullScreen;
    }
  }
}
