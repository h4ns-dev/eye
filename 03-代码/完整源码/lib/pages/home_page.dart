import 'dart:io';

import 'package:flutter/material.dart';

import '../models/reminder_strength.dart';
import '../services/android_platform.dart';
import '../services/app_runtime.dart';
import '../services/notification_service.dart';
import '../services/screen_state_service.dart';
import '../services/settings_controller.dart';
import '../services/timer_controller.dart';
import '../utils/duration_format.dart';
import '../widgets/circular_timer.dart';
import '../widgets/reminder_overlay.dart';
import 'settings_page.dart';
import '../utils/eye_log.dart';

/// 主界面（计时中）
///
/// 只显示「还剩多久」和「已经亮屏多久」，加一个停用按钮。
/// **没有暂停按钮** —— 按需求只有「启用 / 停用」两种状态（Q13）。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.timer,
    required this.settings,
  });

  final TimerController timer;
  final SettingsController settings;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// 防止提醒被重复触发
  bool _reminderShowing = false;

  @override
  void initState() {
    super.initState();
    widget.timer.addListener(_onTimerChanged);
  }

  @override
  void dispose() {
    widget.timer.removeListener(_onTimerChanged);
    super.dispose();
  }

  void _onTimerChanged() {
    if (!mounted) return;

    // 计时刚刚被归零了（息屏超时 / 系统睡眠）—— 必须说一句。
    // 不然用户回到电脑前只会看到剩余时间莫名其妙变回满格。
    final cause = widget.timer.consumeResetCause();
    if (cause != null) {
      // 通知可能是在 build 过程中发出来的，弹提示要等这一帧画完
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _explainReset(cause);
      });
    }

    if (widget.timer.phase == TimerPhase.reminding && !_reminderShowing) {
      _reminderShowing = true;
      // 计时器可能是在 build 过程中通知的，弹窗必须等这一帧画完
      WidgetsBinding.instance.addPostFrameCallback((_) => _fireReminder());
    }
  }

  /// 解释一次「计时被归零」
  void _explainReset(ResetCause cause) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final text = switch (cause) {
      ResetCause.screenOffTimeout =>
        '屏幕关闭超过 ${TimerController.sleepGrace.inSeconds} 秒，'
            '本轮计时已重新开始',
      ResetCause.clockJump => '检测到设备睡眠过，本轮计时已重新开始',
    };

    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 6),
        ),
      );
  }

  Future<void> _fireReminder() async {
    if (!mounted) {
      _reminderShowing = false;
      return;
    }

    // ── Q6 免打扰时段：跳过这一轮 ──
    //
    // 用户选定的语义：免打扰期间到点**完全不提醒**，计时清零重新开始。
    // 效果上等于这段时间「白过」——不会攒着等到时段结束再一起弹出来。
    if (widget.settings.isQuietNow) {
      final s = widget.settings.settings;
      eyeLog(
        '处于免打扰时段（${formatHm(s.quietHoursStart.hour, s.quietHoursStart.minute)}'
        ' – ${formatHm(s.quietHoursEnd.hour, s.quietHoursEnd.minute)}），跳过本轮提醒',
      );
      _reminderShowing = false;
      if (!mounted) return;
      widget.timer.beginNextRound();
      return;
    }

    final s = widget.settings.settings;

    // ── Android：提醒之前，先把界面弄回前台 ──
    //
    // 两条路，别混：
    //
    // 1. 亮屏、人正在用别的 App：全屏通知从 Android 13 起只剩横幅，
    //    不会启动界面。用户授予「显示在其他应用上层」之后，
    //    `bringToFront` 走的是这条豁免，直接把 MainActivity 拉上来。
    // 2. 屏幕关着，或没给悬浮窗：发全屏通知。锁屏 / 熄屏时它能把界面
    //    拉起来；亮屏又没悬浮窗时，则只剩一条横幅。
    //    屏幕关着时不要改走 bringToFront —— 那条拉不起锁屏界面。
    //
    // 这一步只对中 / 重度做。轻度的定义就是不打断，给一条通知就够。
    // 桌面端窗口一直在，`WindowPresenter.engage()` 一句置顶就解决。
    if (Platform.isAndroid &&
        !AppRuntime.isForeground &&
        s.strength != ReminderStrength.light) {
      final brought = ScreenStateService.instance.isOn &&
          await AndroidPlatform.bringToFront();
      if (brought) {
        eyeLog('已请求把 eye眼 拉到前台（悬浮窗已授予）');
      } else {
        eyeLog('悬浮窗未授予，改走全屏通知');
        await NotificationService.instance.show(
          title: '该休息一下了',
          body: '${s.strength.label}提醒 · 点一下回到 eye眼',
          silent: !s.alertWithSound,
          fullScreen: true,
        );
      }

      // 等界面真的回到前台，再开始那 1 分钟倒计时。
      //
      // 不等的话，提醒会在后台就开始走秒 —— 用户切回来时可能只剩
      // 十几秒，甚至已经结束了。拉不起来（没给悬浮窗，或国产 ROM 的
      // 「后台弹出界面」还关着）会在这里超时：照常提醒，用户至少
      // 看到了通知横幅，切回来也能看到这一轮。
      final back = await AppRuntime.waitForForeground();
      eyeLog(
        back
            ? 'eye眼 已回到前台，开始提醒'
            : '等待回到前台超时，照常提醒',
      );
      if (!mounted) {
        _reminderShowing = false;
        return;
      }
    }

    try {
      await showReminder(
        context,
        strength: s.strength,
        seconds: TimerController.reminderSeconds,
        soundEnabled: s.alertWithSound,
      );
    } catch (e, s2) {
      // 提醒流程出错也不能把计时器永久卡在「提醒中」——
      // 否则界面上再也不会有下一轮提醒了
      eyeLog('提醒流程出错：$e\n$s2');
    } finally {
      _reminderShowing = false;
    }

    if (!mounted) return;

    // Q2：提醒持续的那 1 分钟不计入下一轮 —— 从此刻重新起算
    widget.timer.beginNextRound();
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
  }

  Future<void> _confirmStop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('停用提醒？'),
        content: const Text(
          '停用后本轮计时会清零，回到启动页。想继续时再点一次「开始」即可。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('继续计时'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('停用'),
          ),
        ],
      ),
    );

    if (ok == true) widget.timer.stop();
  }

  /// 底部那行说明 —— 三种状态下说的话不一样
  String _footerText({required bool quiet, required bool screenOff}) {
    if (quiet) {
      return '免打扰时段内到点会跳过本轮提醒，计时清零重新开始';
    }
    if (screenOff) {
      return '屏幕熄灭了，计时已暂停；亮起来会接着算，'
          '离开超过 ${TimerController.sleepGrace.inSeconds} 秒则归零重来';
    }
    return '提醒会在 ${TimerController.reminderSeconds} 秒后自动结束，'
        '这段时间不计入下一轮';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 20,
        title: Row(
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
          ],
        ),
        actions: <Widget>[
          IconButton(
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined),
            tooltip: '设置',
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListenableBuilder(
        // 设置也要监听：免打扰时段一到点，这里要立刻显示提示条
        listenable: Listenable.merge(<Listenable>[widget.timer, widget.settings]),
        builder: (context, _) {
          final timer = widget.timer;
          final settings = widget.settings.settings;
          final accent = accentOf(settings.strength);
          final quiet = widget.settings.isQuietNow;

          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    CircularTimer(
                      progress: timer.progress,
                      ringColor: scheme.primary,
                      trackColor: isDark
                          ? const Color(0xFF2C2C2C)
                          : const Color(0xFFE2EAF3),
                      center: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            formatClock(timer.remaining),
                            style: TextStyle(
                              fontSize: 46,
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '后提醒休息',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),

                    // 关键信息一览
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: <Widget>[
                        // 息屏时排在最前 —— 它解释了「为什么倒计时不走了」。
                        // 这是阶段 4 唯一的可见反馈，没有它用户会以为卡住了。
                        if (timer.isScreenOff)
                          _Pill(
                            icon: Icons.bedtime_outlined,
                            text: '屏幕已关闭 · 计时暂停',
                            color: scheme.primary,
                          ),
                        _Pill(
                          icon: Icons.timer_outlined,
                          text: '已亮屏 ${formatHuman(timer.elapsed)}',
                        ),
                        _Pill(
                          icon: Icons.flag_outlined,
                          text: '目标 ${formatMinutes(settings.durationMinutes)}',
                        ),
                        _Pill(
                          icon: settings.strength.icon,
                          text:
                              '${settings.strength.label} · ${settings.strength.short}',
                          color: accent,
                        ),
                      ],
                    ),
                    if (quiet) ...<Widget>[
                      const SizedBox(height: 20),
                      _QuietNotice(
                        range: '${formatHm(
                          settings.quietHoursStart.hour,
                          settings.quietHoursStart.minute,
                        )} – ${formatHm(
                          settings.quietHoursEnd.hour,
                          settings.quietHoursEnd.minute,
                        )}',
                      ),
                    ],
                    const SizedBox(height: 32),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: _confirmStop,
                          icon: const Icon(Icons.stop_circle_outlined, size: 20),
                          label: const Text('停用'),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton.icon(
                          onPressed: _openSettings,
                          icon: const Icon(Icons.tune_rounded, size: 20),
                          label: const Text('设置'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(
                      _footerText(quiet: quiet, screenOff: timer.isScreenOff),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurfaceVariant,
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

/// 免打扰时段提示条
///
/// 只在真的处于免打扰时段时出现。存在的意义是**避免用户误以为软件坏了** ——
/// 按 Q6 的语义，这段时间到点是完全静默的，没有任何提醒，界面上不说明一下
/// 很容易让人以为提醒功能失效了。
class _QuietNotice extends StatelessWidget {
  const _QuietNotice({required this.range});

  /// 已格式化的时段，如「22:00 – 07:00」
  final String range;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '正在免打扰（$range）',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '这段时间到点不会弹任何提醒，计时清零重新开始',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 一枚小信息胶囊
class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 15, color: c),
          const SizedBox(width: 6),
          // 窗口被拉得很窄时（全屏切换的中间态就会出现），这一行会装不下。
          // 用 Flexible + ellipsis 兜底：宁可文字省略，也不要抛 overflow 异常
          // —— 布局异常在 debug 下会刷一整屏报错，还会把界面画成黄黑条纹。
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
