import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../models/reminder_strength.dart';
import '../services/android_platform.dart';
import '../services/settings_controller.dart';
import '../services/timer_controller.dart';
import '../utils/duration_format.dart';
import '../widgets/section_card.dart';
import '../widgets/strength_selector.dart';
import 'settings_page.dart';

/// 启动确认页（FR-00）
///
/// 每次冷启动都停在这里。
/// **不点「开始」就永远不计时、永远不提醒** —— 这是用户明确要求的
/// 「用户主动开启」语义，也顺带避免了开机自启时的突然打扰。
class StartPage extends StatefulWidget {
  const StartPage({
    super.key,
    required this.timer,
    required this.settings,
  });

  final TimerController timer;
  final SettingsController settings;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  /// 快捷预设（分钟）
  static const List<int> _presets = <int>[25, 45, 60, 90];

  late final TextEditingController _minutesController;
  late ReminderStrength _strength;
  String? _error;

  /// 输入框和「开始」按钮所在的滚动视图 —— 校验失败时要把红字滚进视野。
  ///
  /// 没有它的话，输入框在手机键盘弹起时可能被顶到屏幕上方看不见的位置，
  /// 用户点了「开始」只会觉得「没反应」（详见 [_start] 里的说明）。
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _minutesFieldKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final s = widget.settings.settings;
    _minutesController = TextEditingController(
      text: s.durationMinutes.toString(),
    );
    _strength = s.strength;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  /// 把时长输入框滚到可见位置，并让用户看清红字。
  ///
  /// 输入框里没内容时点「开始」→ 走校验失败分支 → 红字出在**输入框上**，
  /// 但那时用户很可能已经滚到页面底部（「开始」按钮在底部），
  /// 而且手机上键盘正弹着，其实看不见上面的输入框。
  /// 不主动滚过去的话，这件事在用户眼里就是「点了没反应」。
  void _revealMinutesField() {
    final ctx = _minutesFieldKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: 0.4,
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          timer: widget.timer,
          settings: widget.settings,
        ),
      ),
    );
    if (!mounted) return;
    // 从设置页回来后，把最新的默认值同步回输入框
    setState(() {
      _minutesController.text =
          widget.settings.settings.durationMinutes.toString();
      _strength = widget.settings.settings.strength;
    });
  }

  Future<void> _start() async {
    final raw = _minutesController.text.trim();
    final value = int.tryParse(raw);

    // ⚠️ 输入框为**空**是单独一支。
    //
    // 它和「输了个不合法的数」不是一回事：空输入是用户明确把默认值删掉了、
    // 还没想好填多少，这时该做的是让他看见输入框、看见提示，
    // 而不是拿一句「请输入 1 ~ 600 之间的整数分钟数」去糊他一脸
    // （何况那个提示还贴在底部弹不出来的位置）。
    final problem = raw.isEmpty
        ? '请先填一个提醒间隔'
        : (value == null ||
              value < AppSettings.minMinutes ||
              value > AppSettings.maxMinutes)
        ? '请输入 ${AppSettings.minMinutes} ~ '
              '${AppSettings.maxMinutes} 之间的整数分钟数'
        : null;

    if (problem != null) {
      setState(() => _error = problem);
      // 让红字真的被看见 —— 这一条空了整段校验才有意义
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealMinutesField();
      });
      return;
    }

    setState(() => _error = null);

    // 把输入框归一化成用户真正输入的数字（顺手吃掉前导 0 之类的写法）
    final normalized = value!.toString();
    if (_minutesController.text != normalized) {
      _minutesController.text = normalized;
    }

    // 记住这一次的选择，下次打开就是它
    await widget.settings.setDurationMinutes(value);
    await widget.settings.setStrength(_strength);
    if (!mounted) return;

    // 中 / 重度要在用别的 App 时盖上来，靠的是「显示在其他应用上层」。
    // 没开就说一声，并给过去开的按钮。不拦住开始 —— 没开时到点仍退回通知横幅。
    if (Platform.isAndroid && _strength != ReminderStrength.light) {
      final status = await AndroidPlatform.getStatus();
      if (!mounted) return;
      if (status != null && !status.canDrawOverlays) {
        final open = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('还不能从别的软件上面弹出来'),
            content: const Text(
              '中度和重度提醒要盖住你正在用的软件，需要先打开'
              '「显示在其他应用上层」。\n\n'
              '现在不打开也可以开始计时，时间到了只会出一条通知。',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('先开始'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('去开启'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (open == true) {
          await AndroidPlatform.openOverlaySettings();
        }
      }
    }
    if (!mounted) return;

    widget.timer.startWith(minutes: value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final settings = widget.settings.settings;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // ── 顶部：右侧设置入口 ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.visibility_outlined,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'eye眼',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings_outlined),
                    tooltip: '设置',
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),

            // ── 主体 ──
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const SizedBox(height: 8),

                        // Hero 区
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: scheme.primary.withAlpha(
                                isDark ? 46 : 26,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.remove_red_eye_outlined,
                              size: 44,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          '看得越久，越该歇一会儿',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            height: 1.3,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '按亮屏时长计时，到点提醒你让眼睛离开屏幕 1 分钟',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 28),

                        // ── 提醒间隔 ──
                        SectionCard(
                          title: '提醒间隔',
                          subtitle: '每累计亮屏这么久，就提醒一次',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: TextField(
                                      key: _minutesFieldKey,
                                      controller: _minutesController,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: <TextInputFormatter>[
                                        FilteringTextInputFormatter.digitsOnly,
                                        LengthLimitingTextInputFormatter(3),
                                      ],
                                      onChanged: (_) {
                                        if (_error != null) {
                                          setState(() => _error = null);
                                        }
                                      },
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      decoration: InputDecoration(
                                        suffixText: '分钟',
                                        // ⚠️ 这里**不能**写死 '45'。
                                        //
                                        // 默认值是设置里存的时长（可能是 20、60…），
                                        // 写死 45 时用户把内容删空，框里会浮出一个
                                        // 浅灰的「45」—— 看着就像「值还在」，
                                        // 而它其实只是占位提示，跟真正会生效的数字无关。
                                        // 给一句明确是提示语的文案，歧义就没了。
                                        hintText: '输入分钟数',
                                        errorText: _error,
                                        // 校验没通过时给输入框描一圈红边 ——
                                        // 光靠下面那行小字，手机上容易漏看
                                        enabledBorder: _error == null
                                            ? null
                                            : OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                borderSide: BorderSide(
                                                  color: scheme.error,
                                                  width: 1.6,
                                                ),
                                              ),
                                        focusedBorder: _error == null
                                            ? null
                                            : OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                borderSide: BorderSide(
                                                  color: scheme.error,
                                                  width: 1.6,
                                                ),
                                              ),
                                        filled: true,
                                        fillColor: scheme.surface,
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _presets
                                    .map(
                                      (m) => ActionChip(
                                        label: Text(formatMinutes(m)),
                                        onPressed: () => setState(() {
                                          _minutesController.text =
                                              m.toString();
                                          _error = null;
                                        }),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // ── 提醒强度 ──
                        SectionCard(
                          title: '提醒强度',
                          subtitle: '三级都持续 1 分钟；强度随时可以在设置里改',
                          child: StrengthSelector(
                            value: _strength,
                            onChanged: (v) => setState(() => _strength = v),
                          ),
                        ),
                        const SizedBox(height: 28),

                        // 处在免打扰时段时先说清楚，免得用户点了开始却一直等不到提醒
                        if (widget.settings.isQuietNow) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: scheme.outlineVariant),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Icon(
                                  Icons.notifications_off_outlined,
                                  size: 17,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '现在在免打扰时段（'
                                    '${formatHm(settings.quietHoursStart.hour, settings.quietHoursStart.minute)}'
                                    ' – '
                                    '${formatHm(settings.quietHoursEnd.hour, settings.quietHoursEnd.minute)}'
                                    '），这段时间到点不会提醒',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.45,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],

                        // ── 开始按钮 ──
                        SizedBox(
                          height: 58,
                          child: FilledButton.icon(
                            onPressed: _start,
                            icon: const Icon(Icons.play_arrow_rounded, size: 26),
                            label: const Text(
                              '开始',
                              style: TextStyle(fontSize: 19),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '只有点了「开始」才会计时，在那之前不会有任何提醒',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
