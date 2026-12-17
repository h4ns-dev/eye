import 'package:flutter/material.dart';

import '../models/reminder_strength.dart';

/// 强度选择器（轻 / 中 / 重）
///
/// 宽度够就横排三张卡，窄了就竖排 —— 方便窗口被拖窄时仍然好看。
class StrengthSelector extends StatelessWidget {
  const StrengthSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final ReminderStrength value;
  final ValueChanged<ReminderStrength> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 480;
        final items = ReminderStrength.values
            .map(
              (s) => _StrengthCard(
                strength: s,
                selected: s == value,
                compact: compact,
                onTap: () => onChanged(s),
              ),
            )
            .toList();

        if (wide) {
          // 三张卡排一行，且高度一致。
          //
          // ⚠️ 这里必须用 IntrinsicHeight 包一层，不能直接用 stretch：
          //   Row 的 crossAxisAlignment.stretch 意味着「子项拉满交叉轴（高度）」，
          //   Flutter 会据此给子项算出"无限高度"的约束。
          //   而本组件经常被放在 SingleChildScrollView 里 —— 那里高度是无上限的，
          //   于是布局期直接抛异常。
          //
          //   更坑的是：这类异常发生在【布局阶段】而非 build 阶段，
          //   Flutter 只会把它打到控制台，界面上不会出现红色错误块，
          //   表现就是「整块界面空白」——非常难查。
          //
          //   IntrinsicHeight 会先算出这行内容需要多高，高度就变确定了，
          //   stretch 于是可以安全工作，三张卡也就自然等高。
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < items.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: items[i]),
                ],
              ],
            ),
          );
        }

        return Column(
          children: <Widget>[
            for (int i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 10),
              items[i],
            ],
          ],
        );
      },
    );
  }
}

class _StrengthCard extends StatelessWidget {
  const _StrengthCard({
    required this.strength,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final ReminderStrength strength;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final Color background = selected
        ? scheme.primary.withAlpha(isDark ? 48 : 26)
        : (isDark ? const Color(0xFF1E1E1E) : Colors.white);

    final Color foreground = selected ? scheme.primary : scheme.onSurface;

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: compact ? 12 : 16,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(strength.icon, size: 20, color: foreground),
                  const SizedBox(width: 8),
                  Text(
                    strength.label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                  const Spacer(),
                  if (selected)
                    Icon(Icons.check_circle, size: 18, color: scheme.primary),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                strength.description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
