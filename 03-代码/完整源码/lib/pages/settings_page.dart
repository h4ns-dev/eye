import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../services/android_platform.dart';
import '../services/auto_start_service.dart';
import '../services/settings_controller.dart';
import '../services/timer_controller.dart';
import '../services/window_presenter.dart';
import '../theme/app_colors.dart';
import '../utils/duration_format.dart';
import '../widgets/section_card.dart';
import '../widgets/strength_selector.dart';

/// 设置页
///
/// 从启动页和主界面都能进来。
/// 改动立即生效并落盘，没有「保存」按钮。
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.timer,
    required this.settings,
  });

  final TimerController timer;
  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final s = settings.settings;

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // ── 提醒间隔 ──
                    SectionCard(
                      title: '提醒间隔',
                      subtitle: timer.isRunning
                          ? '⚠️ 正在计时中，改这里会立刻重新开始本轮计时'
                          : '每次启动时的默认值',
                      child: _MinutesPicker(
                        value: s.durationMinutes,
                        onChanged: (v) {
                          // Q1：中途改时长 → 立即重置
                          timer.updateTargetMinutes(v);
                          settings.setDurationMinutes(v);
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 提醒强度 ──
                    SectionCard(
                      title: '提醒强度',
                      subtitle: '三级都持续 1 分钟。轻度只发通知、不打断；'
                          '中度盖住屏幕但可以关；重度盖住屏幕，1 分钟内没有关闭入口',
                      child: StrengthSelector(
                        value: s.strength,
                        compact: true,
                        onChanged: settings.setStrength,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 提醒时的声音（Q7）──
                    SectionCard(
                      title: '提醒时的声音',
                      subtitle: '开启后提醒会发出声音'
                          '${AndroidPlatform.isSupported ? '并震动' : ''}，'
                          '默认关闭（纯视觉提醒）',
                      trailing: Switch(
                        value: s.alertWithSound,
                        onChanged: settings.setAlertWithSound,
                      ),
                      child: Text(
                        '提醒的目的是打断，不是吓人一跳 —— 在办公室、'
                        '图书馆这类地方突然响一声，用户下次就不敢开着它了，'
                        '所以默认是静音的。\n\n'
                        '轻度提醒走系统通知，这个开关决定那条通知响不响；'
                        '中 / 重度提醒是直接铺满屏幕的，屏幕一亮本来就躲不掉，'
                        '声音只是加一层保险。',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.65,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 外观 ──
                    SectionCard(
                      title: '字体大小',
                      subtitle: '影响整个界面的文字，立即生效',
                      trailing: Text(
                        '${(s.fontScale * 100).round()}%',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      child: Column(
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Text(
                                '小',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                              Expanded(
                                child: Slider(
                                  value: s.fontScale,
                                  min: AppSettings.minFontScale,
                                  max: AppSettings.maxFontScale,
                                  divisions: 13,
                                  label: '${(s.fontScale * 100).round()}%',
                                  onChanged: settings.setFontScale,
                                ),
                              ),
                              Text(
                                '大',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '示例：这就是当前字号下的正文效果',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 深色模式 ──
                    SectionCard(
                      title: '深色模式',
                      subtitle: '开启后界面变成近黑色（#141414），默认关闭',
                      trailing: Switch(
                        value: s.darkModeEnabled,
                        onChanged: settings.setDarkModeEnabled,
                      ),
                      child: _TimeRangeBlock(
                        title: '定时开启 / 关闭',
                        description: '在设定时段内自动使用深色，时段外以手动开关为准',
                        summaryTail: '自动切到深色',
                        enabled: s.scheduledDarkModeEnabled,
                        start: s.darkModeStart,
                        end: s.darkModeEnd,
                        onToggle: settings.setScheduledDarkModeEnabled,
                        onChanged: (bool isStart, TimeOfDay v) => isStart
                            ? settings.setDarkModeStart(v)
                            : settings.setDarkModeEnd(v),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 免打扰时段（Q6）──
                    SectionCard(
                      title: '免打扰时段',
                      subtitle: '这段时间里到点不弹任何提醒，也不会攒着事后补弹',
                      trailing: Switch(
                        value: s.quietHoursEnabled,
                        onChanged: settings.setQuietHoursEnabled,
                      ),
                      child: _TimeRangeBlock(
                        title: null,
                        description: null,
                        summaryTail: '期间完全不提醒',
                        enabled: s.quietHoursEnabled,
                        start: s.quietHoursStart,
                        end: s.quietHoursEnd,
                        onChanged: (bool isStart, TimeOfDay v) => isStart
                            ? settings.setQuietHoursStart(v)
                            : settings.setQuietHoursEnd(v),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── 托盘与开机启动（仅桌面端）──
                    // Android 上压根没有「托盘」这个概念，整张卡片都不显示；
                    // 它那边对应的是下面的「后台运行与提醒权限」
                    if (WindowPresenter.isSupported) ...<Widget>[
                      _TraySection(settings: settings),
                      const SizedBox(height: 16),
                    ],

                    // ── 后台运行与提醒权限（仅 Android）──
                    if (AndroidPlatform.isSupported) ...<Widget>[
                      const _AndroidSystemSection(),
                      const SizedBox(height: 16),
                    ],

                    // ── 说明 ──
                    SectionCard(
                      title: '关于当前版本',
                      subtitle: '阶段 6 已完成 · Windows + Android',
                      child: Text(
                        '已经能用的：启动确认、设定时长与强度、按亮屏时长计时、'
                        '到点循环提醒；轻度弹系统通知（不打断），中度盖住屏幕'
                        '但可以关，重度铺满屏幕且 1 分钟内不可关（每天有 3 次'
                        '「紧急跳过」）；可设免打扰时段；提醒可以出声'
                        '（默认纯视觉）；息屏自动暂停计时，回来时按 '
                        '${TimerController.sleepGrace.inSeconds} 秒宽限期'
                        '决定接着算还是重新开始。\n\n'
                        'Windows 上还有：关窗口缩到托盘继续计时，'
                        '托盘右键可退出或改设置；支持开机自启。\n\n'
                        'Android 上还有：App 在后台时用「全屏通知」'
                        '把提醒界面顶到前台（需要在系统里放行，见上一张卡片）；'
                        '计时期间通知栏常驻一条「还剩 XX:XX」，'
                        '既让您随时知道还剩多久，也顺带把进程优先级抬上去，'
                        '免得被系统冻住。\n\n'
                        '还没做的（后续阶段）：\n'
                        '· 主界面显示今日剩余应急次数\n'
                        '· 提醒弹窗的出现动画与进度环动效',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.7,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 时长选择：滑块 + 快捷预设
// ══════════════════════════════════════════════════════════════

class _MinutesPicker extends StatelessWidget {
  const _MinutesPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  static const int _max = 180;
  static const List<int> _presets = <int>[25, 45, 60, 90, 120];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = value.clamp(1, _max).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(
              '$value',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                height: 1,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '分钟',
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        Slider(
          value: v,
          min: 1,
          max: _max.toDouble(),
          divisions: _max - 1,
          label: formatMinutes(v.round()),
          onChanged: (d) => onChanged(d.round()),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _presets
              .map(
                (m) => ChoiceChip(
                  label: Text(formatMinutes(m)),
                  selected: value == m,
                  onSelected: (_) => onChanged(m),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 托盘 + 开机自启（仅 Windows 桌面端）
// ══════════════════════════════════════════════════════════════

/// 「托盘与开机启动」卡片
///
/// 两个开关长得一样，但**存的地方完全不同**：
///   - 「关闭窗口时缩到托盘」存在 App 自己的设置里（[AppSettings.closeToTray]）
///   - 「开机自启动」存的是**系统状态**（注册表 Run 项），每次进设置页
///     都重新问一遍系统，不做缓存 —— 用户可能在任务管理器里改过它
class _TraySection extends StatefulWidget {
  const _TraySection({required this.settings});

  final SettingsController settings;

  @override
  State<_TraySection> createState() => _TraySectionState();
}

class _TraySectionState extends State<_TraySection> {
  /// null = 还没问出来（读注册表是异步的）
  bool? _autoStart;
  bool _autoStartBusy = false;

  @override
  void initState() {
    super.initState();
    _loadAutoStart();
  }

  Future<void> _loadAutoStart() async {
    if (!AutoStartService.isSupported) return;
    final value = await AutoStartService.instance.isEnabled();
    if (!mounted) return;
    setState(() => _autoStart = value);
  }

  Future<void> _toggleAutoStart(bool value) async {
    setState(() => _autoStartBusy = true);
    final ok = await AutoStartService.instance.setEnabled(value);
    if (!mounted) return;

    // 读回来再确认一次 —— 写注册表有可能被安全软件拦掉，
    // 与其显示一个「骗人的开关」，不如照实说没改成
    final actual = ok ? await AutoStartService.instance.isEnabled() : null;
    if (!mounted) return;

    setState(() {
      _autoStart = ok ? actual : _autoStart;
      _autoStartBusy = false;
    });

    if (!ok || actual == null) {
      _toast('没能修改开机自启，可能是被安全软件拦下了');
    } else if (actual != value) {
      _toast(value ? '开机自启没能打开' : '开机自启没能关掉');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings.settings;
    final desktop = WindowPresenter.isSupported;

    return SectionCard(
      title: '托盘与开机启动',
      subtitle: desktop
          ? '点右上角的 × 不会退出程序，而是缩到任务栏右下角的托盘里'
              '继续计时；右键那个小图标可以「打开 / 更改设置 / 退出」'
          : '这两个功能是 Windows 桌面端专有的，手机上暂不支持',
      child: Column(
        children: <Widget>[
          _SwitchRow(
            icon: Icons.minimize_rounded,
            title: '关闭窗口时缩到托盘',
            description: '关掉就恢复成「点 × 直接退出」',
            value: s.closeToTray,
            enabled: desktop,
            onChanged: (v) => widget.settings.setCloseToTray(v),
          ),
          const SizedBox(height: 6),
          Divider(
            height: 20,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          const SizedBox(height: 6),
          _SwitchRow(
            icon: Icons.power_settings_new_rounded,
            title: '开机自动启动',
            description: '开机后自动运行（仍会停在启动页，点「开始」才计时）。'
                '在任务管理器 →「启动应用」里也能看到并关掉它',
            value: _autoStart ?? false,
            enabled: desktop && _autoStart != null && !_autoStartBusy,
            busy: _autoStartBusy || (desktop && _autoStart == null),
            onChanged: _toggleAutoStart,
          ),
        ],
      ),
    );
  }
}

/// 一行「图标 + 标题 + 说明 + 开关」
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final bool enabled;
  final bool busy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 19, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        if (busy)
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 8),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            ),
          )
        else
          Switch(
            value: value,
            onChanged: enabled ? onChanged : null,
          ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 定时深色模式
// ══════════════════════════════════════════════════════════════

// ══════════════════════════════════════════════════════════
// Android · 后台运行检查清单
// ══════════════════════════════════════════════════════════

/// 「后台运行与提醒权限」检查清单（仅 Android）
///
/// 这里几项**都不是 App 内的设置**，而是**系统级开关** —— App 自己改不了，
/// 只能引导用户去系统设置里点。所以做成一目了然的清单：
/// 哪项没就位、为什么需要它、去哪儿开。
///
/// ## 为什么每次回到前台都要重查一遍
///
/// 用户点「去设置」离开 App，在系统设置里点完再回来 —— 到底点成了没有，
/// **只有系统自己知道**，App 这边猜不得。所以挂了 `WidgetsBindingObserver`，
/// 一回到前台就重新读一次。
///
/// 这也正是 `AndroidPlatform.requestNotificationPermission` 刻意不做回执的
/// 原因：少维护一条「挂起的回调」，就少一处能出错的地方。
///
/// ## 为什么不能悄悄帮用户搞定
///
/// 除了通知权限（能弹标准运行时对话框），其余几项在国产 ROM 上
/// **没有统一的申请 API** —— 自启动、全屏通知、电池白名单，各家都藏在
/// 自己的设置里，而且大多不允许第三方直接跳转去申请。与其写一堆注定
/// 被拒的自动申请，不如老实给用户一张清单。
class _AndroidSystemSection extends StatefulWidget {
  const _AndroidSystemSection();

  @override
  State<_AndroidSystemSection> createState() => _AndroidSystemSectionState();
}

class _AndroidSystemSectionState extends State<_AndroidSystemSection>
    with WidgetsBindingObserver {
  /// `null` = 还没读到（正在读，或者读失败）
  AndroidSystemStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 用户可能刚从系统设置里回来 —— 重新确认一遍
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final status = await AndroidPlatform.getStatus();
    if (!mounted) return;
    setState(() => _status = status);
  }

  /// 跳一个系统设置页；跳不过去就退回应用详情页。
  ///
  /// 跳过去之后 App 会进入后台，回来时上面那个 lifecycle 回调会自动重查，
  /// 所以这里不需要（也不该）手动刷新 —— 手动刷新只会读到「还没改」的旧状态。
  Future<void> _go(Future<bool> Function() action) async {
    final ok = await action();
    if (!mounted || ok) return;
    // 目标页面在这台机器上不存在（部分 ROM 会砍掉）→ 退回应用详情页，
    // 用户至少还能自己翻到
    await AndroidPlatform.openAppSettings();
  }

  /// 清单项之间那条分隔线。
  ///
  /// 写成函数而不是共用一个变量 —— 同一个 Widget 实例插进树里多次虽然
  /// 不报错，但读代码的人会疑神疑鬼，不如每次都新建一个。
  Widget _divider(BuildContext context) => Divider(
        height: 26,
        color: Theme.of(context).colorScheme.outlineVariant,
      );

  @override
  Widget build(BuildContext context) {
    final status = _status;

    // 还没读到 —— 不假装一切正常（那会让人以为提醒是好的），
    // 也不先甩一屏红叉，就说正在读
    if (status == null) {
      return const SectionCard(
        title: '后台运行与提醒权限',
        subtitle: '正在读取系统状态…',
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    return SectionCard(
      title: '后台运行与提醒权限',
      subtitle: status.allGood
          ? '能查到的几项都已就位。亮屏盖住别的软件靠悬浮窗，锁屏拉起靠全屏通知'
          : '还有 ${status.pendingCount} 项没就位。这几项都是系统的开关，'
              'App 自己改不了，得您手动去点一下',
      child: Column(
        children: <Widget>[
          // ① 通知 —— 没有它，轻度提醒等于不存在
          _PermissionRow(
            title: '通知',
            description: '轻度提醒就是一条通知。'
                '没这个权限，通知会被系统直接丢掉 —— 不报错，就是没有。',
            ok: status.notificationsReady,
            actionLabel: '去开启',
            onAction: () => _go(
              status.notificationPermission
                  // 权限给了、但通知总开关被关了 → 去通知设置页
                  ? AndroidPlatform.openNotificationSettings
                  // 权限还没给 → 弹系统的授权对话框（Android 13+）
                  : AndroidPlatform.requestNotificationPermission,
            ),
          ),
          _divider(context),

          // ② 电池优化白名单 —— 没有它，息屏后计时会原地停摆
          _PermissionRow(
            title: '后台不被冻结',
            description: '手机息屏一会儿，系统就会把后台应用冻住。'
                '没加入白名单的话，eye眼 会在那一刻原地停摆 ——'
                '计时不走了，早上醒来也不会有提醒。',
            ok: status.batteryUnrestricted,
            actionLabel: '去放行',
            onAction: () =>
                _go(AndroidPlatform.openIgnoreBatteryOptimizations),
          ),
          _divider(context),

          // ③ 悬浮窗 —— 亮屏、正在用别的 App 时把界面拉上来
          _PermissionRow(
            title: '显示在其他应用上层',
            description: '亮屏、正在用别的 App 时，靠它把提醒盖上来。'
                '没开的话，时间到了只会出一条通知，点一下才能回来。',
            ok: status.canDrawOverlays,
            actionLabel: '去开启',
            onAction: () => _go(AndroidPlatform.openOverlaySettings),
          ),
          _divider(context),

          // ④ 全屏通知 —— 只在锁屏 / 熄屏时拉起界面
          _PermissionRow(
            title: '全屏通知',
            description: '只在锁屏或熄屏时把提醒界面拉起来。'
                '屏幕亮着、正在用别的 App 时，系统不会靠这一项把界面顶上来。'
                'Android 14 起需要单独放行。',
            ok: status.fullScreenIntent,
            actionLabel: '去放行',
            onAction: () => _go(AndroidPlatform.openFullScreenIntentSettings),
          ),
          _divider(context),

          // ⑤ 后台弹出界面 —— 国产 ROM 另有开关，状态查不到
          _PermissionRow(
            title: '后台弹出界面',
            description: '部分手机把这项和悬浮窗拆开。悬浮窗开了，'
                '时间到了仍可能被它拦住。各家系统都不开放查询，'
                '所以这里只能给个入口。',
            ok: null,
            actionLabel: '去设置',
            onAction: () => _go(AndroidPlatform.openBackgroundPopupSettings),
          ),
          _divider(context),

          // ⑥ 自启动 —— 状态查不到，只能给个入口
          _PermissionRow(
            title: '开机自动启动',
            description: '想让 eye眼 开机后自己跑起来就开它。'
                '这一项各家系统都不开放查询，所以这里只能给个入口，'
                '具体开没开成得您自己看一眼。',
            ok: null, // null = 查不到，见 _PermissionRow 的说明
            actionLabel: '去设置',
            onAction: () => _go(AndroidPlatform.openAutoStartSettings),
          ),
        ],
      ),
    );
  }
}

/// 检查清单里的一行：状态图标 + 标题 + 说明 +（没就位时）一个「去设置」
///
/// [ok] 是三态的，这是这个组件唯一值得说的地方：
///
///   - `true`  已就位，右侧标一个「已就位」
///   - `false` 需要用户处理，橙叹号 + 按钮
///   - `null`  **查不到**（比如各家 ROM 的自启动、后台弹出界面），灰问号 + 按钮。
///     老实说「我不知道」比假装「已开启」强 —— 假装开启会让用户
///     以为万事俱备，实际上一声不吭。
class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.title,
    required this.description,
    required this.ok,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String description;

  /// 三态，含义见类注释
  final bool? ok;

  final String actionLabel;
  final Future<void> Function() onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = ok == true;

    final Color statusColor;
    final IconData statusIcon;
    if (ok == true) {
      statusColor = AppColors.ok;
      statusIcon = Icons.check_circle_rounded;
    } else if (ok == false) {
      statusColor = AppColors.warn;
      statusIcon = Icons.error_rounded;
    } else {
      statusColor = scheme.onSurfaceVariant;
      statusIcon = Icons.help_rounded;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(statusIcon, size: 19, color: statusColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (ready)
                    Text(
                      '已就位',
                      style: TextStyle(fontSize: 12.5, color: statusColor),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (!ready) ...<Widget>[
                const SizedBox(height: 10),
                SizedBox(
                  height: 34,
                  child: OutlinedButton(
                    onPressed: () {
                      onAction();
                    },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      foregroundColor: scheme.primary,
                      side: BorderSide(color: scheme.primary.withAlpha(90)),
                      textStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(actionLabel),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _TimeRangeBlock extends StatelessWidget {
  const _TimeRangeBlock({
    required this.title,
    required this.description,
    required this.summaryTail,
    required this.enabled,
    required this.start,
    required this.end,
    required this.onChanged,
    this.onToggle,
  });

  /// 区块标题；传 null 表示不要标题行（开关挂在外层卡片上时用）
  final String? title;

  /// 标题下的一句说明
  final String? description;

  /// 时段说明的结尾，如「自动切到深色」
  final String summaryTail;

  final bool enabled;
  final TimeOfDay start;
  final TimeOfDay end;

  /// 开关变化；传 null 表示这块不带开关
  final ValueChanged<bool>? onToggle;

  /// 起止时间变化
  final void Function(bool isStart, TimeOfDay value) onChanged;

  Future<void> _pickTime(BuildContext context, {required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? start : end,
      // 桌面上用键盘输入比转盘好操作
      initialEntryMode: TimePickerEntryMode.input,
      helpText: isStart ? '选择开始时间' : '选择结束时间',
    );
    if (picked == null) return;
    onChanged(isStart, picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = enabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (title != null) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title!,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (description != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        description!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onToggle != null) Switch(value: on, onChanged: onToggle),
            ],
          ),
          const SizedBox(height: 14),
        ],

        // 起止时间
        Opacity(
          opacity: on ? 1 : 0.45,
          child: IgnorePointer(
            ignoring: !on,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _TimeBox(
                    label: '开始',
                    time: start,
                    onTap: () => _pickTime(context, isStart: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TimeBox(
                    label: '结束',
                    time: end,
                    onTap: () => _pickTime(context, isStart: false),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (on) ...<Widget>[
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Icon(
                Icons.schedule_rounded,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '每天 ${formatHm(start.hour, start.minute)}'
                  ' → ${formatHm(end.hour, end.minute)}'
                  ' $summaryTail',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _TimeBox extends StatelessWidget {
  const _TimeBox({
    required this.label,
    required this.time,
    required this.onTap,
  });

  final String label;
  final TimeOfDay time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.access_time_rounded,
                size: 17,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatHm(time.hour, time.minute),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
