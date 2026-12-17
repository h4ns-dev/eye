import 'dart:async';

import 'package:flutter/material.dart';

import '../models/reminder_strength.dart';
import '../models/takeover_mode.dart';
import '../services/escape_quota_service.dart';
import '../services/notification_service.dart';
import '../services/window_presenter.dart';
import '../theme/app_colors.dart';
import '../utils/eye_log.dart';

/// 按强度弹出提醒 —— 三种强度走三条完全不同的路
///
/// | 强度 | 表现 | 实现方式 | 会不会挡住别的软件 |
/// |---|---|---|---|
/// | 轻度 | **系统通知**（Windows 右下角吐司 / Android 通知栏横幅）| [NotificationService] | **不会**，也不抢焦点 |
/// | 中度 | 抢占屏幕 + 可关弹窗 | 先 [WindowPresenter.engage] 抢屏，再弹覆盖层 | 会，持续 1 分钟 |
/// | 重度 | 抢占屏幕 + 不可关弹窗 | 同上，但 App 内没有任何关闭入口 | 会，持续 1 分钟 |
///
/// 「抢屏」在桌面端是「最大化 + 置顶」/「真全屏」，在 Android 上是
/// 「隐藏系统栏的沉浸式全屏 + 屏幕常亮」—— 同一件事的两种落地方式。
///
/// 三级都持续 [seconds] 秒（默认 60）。
///
/// [soundEnabled] 决定提醒要不要发出声音（Android 上顺带震动）。
/// 默认 `false` —— 按 Q7，默认是纯视觉提醒。
///
/// 返回的 Future 在**提醒真正结束**时完成 —— 调用方据此决定何时开下一轮，
/// 这样「提醒的 1 分钟不计入下一轮」（Q2）对三级强度都成立。
Future<void> showReminder(
  BuildContext context, {
  required ReminderStrength strength,
  int seconds = 60,
  bool soundEnabled = false,
}) {
  switch (strength) {
    case ReminderStrength.light:
      return _showSystemNotification(
        context: context,
        seconds: seconds,
        soundEnabled: soundEnabled,
      );
    case ReminderStrength.medium:
    case ReminderStrength.heavy:
      return _showTakingOverReminder(
        context,
        strength: strength,
        seconds: seconds,
      );
  }
}

/// 轻度：系统通知
///
/// 发一条系统通知 —— 桌面端是右下角吐司、Android 是通知栏横幅，
/// 应用窗口一动不动，用户切到任何软件都不受影响。
/// 这正是「轻度 = 通知」该有的样子。
///
/// 万一这条路过不去（系统关闭了通知 / 用户没给通知权限 / 平台不支持），
/// 退回应用内顶部横幅：那条横幅同样不抢焦点、不阻塞操作，
/// 只是用户切走后就看不到了。
Future<void> _showSystemNotification({
  required BuildContext context,
  required int seconds,
  required bool soundEnabled,
}) async {
  final delivered = await NotificationService.instance.show(
    title: '该让眼睛歇一下了',
    body: '已经连续用眼一段时间 · 抬头看看远处，放松 1 分钟',
    // Q7：默认纯视觉。开关打开后才走「有声音 + 有震动」那条通知渠道
    silent: !soundEnabled,
  );

  if (!delivered) {
    if (!context.mounted) return;
    return showLightBanner(context: context, seconds: seconds);
  }

  // 轻度没有「关闭」这个动作可控，但按 Q2，这 1 分钟同样不计入下一轮
  await Future<void>.delayed(Duration(seconds: seconds));
}

/// 中 / 重度：抢占屏幕的提醒
///
/// 关键差别 —— 先让 eye眼 占住整块屏幕（见 [WindowPresenter]），
/// 弹窗才真的盖得住用户正在用的软件；提醒结束后再原样还回去。
///
/// 两个平台「占住屏幕」的方式不同，但对调用方是同一件事：
///
///   - **桌面端**：把窗口撑大并置顶。撑成什么样由强度决定
///     （[TakeoverMode.forStrength]）—— 中度「最大化 + 置顶」，
///     重度「真全屏」。
///   - **Android**：进入沉浸式全屏（藏掉状态栏与导航栏）并让屏幕常亮。
///     手机上不存在「两种力度」，但「提醒界面在，它就是全屏的」这件事
///     天然成立，不用跟别的窗口抢层级。
///
/// ⚠️ 要注意 Android 上**这一层只管「进了前台之后怎么显示」**。
/// 「App 在后台时怎么把界面弄回前台」是另一件事，必须走系统允许的
/// 全屏 Intent 通知，在 `HomePage._fireReminder` 里做 ——
/// 后台应用直接 `startActivity` 会被系统拦掉，而且不报错。
Future<void> _showTakingOverReminder(
  BuildContext context, {
  required ReminderStrength strength,
  required int seconds,
}) async {
  await WindowPresenter.instance.engage(
    mode: TakeoverMode.forStrength(strength),
  );
  try {
    // engage() 里有 await，期间页面可能已被销毁（例如用户在提醒前点了停用）
    if (!context.mounted) return;

    // ⚠️ 这里必须带超时兜底。
    //
    // 正常情况下弹窗自己会在倒计时结束时关掉。但如果它因为任何意外没能
    // 关掉（构建异常、计时器被销毁……），那层**全屏遮罩会一直挂在屏幕上，
    // 用户什么都点不了** —— 这是最糟的失败方式。
    // 所以给它一个宽松的硬上限，到点强制收尾。
    await _showReminderDialog(
      context,
      strength: strength,
      seconds: seconds,
    ).timeout(
      Duration(seconds: seconds + 15),
      onTimeout: () {
        eyeLog('提醒弹窗超时未自行关闭，强制收起');
        if (context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      },
    );
  } finally {
    await WindowPresenter.instance.release();
  }
}

/// 各强度对应的强调色 —— **主界面**用（浅色 / 深色底上都成立）
Color accentOf(ReminderStrength strength) {
  switch (strength) {
    case ReminderStrength.light:
      return AppColors.info;
    case ReminderStrength.medium:
      return AppColors.warn;
    case ReminderStrength.heavy:
      return AppColors.danger;
  }
}

// 全屏提醒那层不用上面这套，而是统一用 [AppColors.scrimAccent]（亮黄）——
// 背景是中等明度的 Windows 蓝，[accentOf] 给的琥珀 / 红压上去对比度会塌
// （红的只有 1.4:1，等于看不见）。中度和重度**共用同一个亮黄**，
// 强度靠图标和文案区分。理由见 AppColors.scrimAccent 的注释。

// ══════════════════════════════════════════════════════════════
// 轻度：顶部非阻塞横幅
// ══════════════════════════════════════════════════════════════

/// 在屏幕顶部弹出一条**不阻塞操作**的横幅。
///
/// 用 [OverlayEntry] 而不是 Dialog —— 这样它不会抢走焦点，
/// 用户该干嘛还能继续干嘛，符合「轻度 = 通知，不打断」的定位。
///
/// 返回的 Future 在横幅被关闭（手动或自动）后完成。
Future<void> showLightBanner({
  required BuildContext context,
  int seconds = 60,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return Future<void>.value();

  final completer = Completer<void>();
  late OverlayEntry entry;
  bool removed = false;

  void remove() {
    if (removed) return;
    removed = true;
    try {
      entry.remove();
    } catch (_) {
      // overlay 可能已经随页面一起销毁，忽略
    }
    if (!completer.isCompleted) completer.complete();
  }

  entry = OverlayEntry(
    builder: (_) => _LightBanner(seconds: seconds, onDone: remove),
  );
  overlay.insert(entry);
  return completer.future;
}

class _LightBanner extends StatefulWidget {
  const _LightBanner({required this.seconds, required this.onDone});

  final int seconds;
  final VoidCallback onDone;

  @override
  State<_LightBanner> createState() => _LightBannerState();
}

class _LightBannerState extends State<_LightBanner> {
  late int _left;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _left = widget.seconds;
    _ticker = Timer.periodic(const Duration(seconds: 1), _tick);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _tick(Timer _) {
    if (!mounted) return;
    if (_left <= 1) {
      widget.onDone();
      return;
    }
    setState(() => _left -= 1);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          // ⚠️ 必须是 Align(topCenter)，不能用 Center：
          //   Positioned 只给了 left/right，高度是"由父级撑开"的（等于整屏高），
          //   用 Center 会在这整屏高度里垂直居中 —— 横幅就跑到屏幕中间去了。
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(12),
                color: scheme.surface,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.info.withAlpha(120)),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.info.withAlpha(38),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.notifications_active_outlined,
                          size: 20,
                          color: AppColors.info,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              '该让眼睛歇一下了',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '轻度提醒 · $_left 秒后自动消失',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: widget.onDone,
                        icon: const Icon(Icons.close_rounded, size: 20),
                        tooltip: '关闭',
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 中 / 重度：全屏弹窗
// ══════════════════════════════════════════════════════════════

Future<void> _showReminderDialog(
  BuildContext context, {
  required ReminderStrength strength,
  required int seconds,
}) {
  return showGeneralDialog<void>(
    context: context,
    // ⚠️ 恒为 false，绝不能写成 strength.closable。
    //
    // 曾经就是绑了 closable，结果中度（可关）变成「点屏幕任何位置都消失」——
    // 用户误触一下提醒就没了，还直接开始下一轮倒计时。
    // 「可关」的正确含义是**有明确的关闭入口**，不是「点哪都能关」。
    barrierDismissible: strength.barrierDismissible,
    barrierLabel: '护眼提醒',
    // 遮罩用主色系的深蓝，不用纯黑 —— 见 [AppColors.scrim] 的说明
    barrierColor: AppColors.scrim,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) =>
        _ReminderDialogBody(strength: strength, seconds: seconds),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

class _ReminderDialogBody extends StatefulWidget {
  const _ReminderDialogBody({required this.strength, required this.seconds});

  final ReminderStrength strength;
  final int seconds;

  @override
  State<_ReminderDialogBody> createState() => _ReminderDialogBodyState();
}

class _ReminderDialogBodyState extends State<_ReminderDialogBody> {
  late int _left;
  Timer? _ticker;

  /// 今日还剩几次应急退出额度。
  ///
  /// `null` = 还在读（重度才有意义），读出来之前按钮先禁用，
  /// 免得用户点了个还没准备好状态的按钮。
  int? _quotaLeft;

  /// 正在处理一次应急退出（防止连点扣掉两次额度）
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    _left = widget.seconds;
    _ticker = Timer.periodic(const Duration(seconds: 1), _tick);

    if (!widget.strength.closable) {
      // 弹出前先跟存储对齐一次 —— 顺带处理「挂着 App 跨过 0 点」的重置
      EscapeQuotaService.instance.refresh().then((left) {
        if (mounted) setState(() => _quotaLeft = left);
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _tick(Timer _) {
    if (!mounted) return;
    if (_left <= 1) {
      _ticker?.cancel();
      // 用 pop 而非 maybePop —— 重度的 PopScope 拦不住它，时间到了必须能自动结束
      Navigator.of(context).pop();
      return;
    }
    setState(() => _left -= 1);
  }

  /// 重度专用的逃生口：扣掉一次额度，立刻关掉弹窗
  ///
  /// 额度用完（`consume` 返回 -1）时不关窗 —— 按钮这时本来就是禁用的，
  /// 走到这条分支只可能是并发点击，把剩余次数刷成 0 让用户看到实情即可。
  Future<void> _emergencyExit() async {
    if (_exiting) return;
    setState(() => _exiting = true);

    final left = await EscapeQuotaService.instance.consume();
    if (!mounted) return;

    if (left < 0) {
      setState(() {
        _quotaLeft = 0;
        _exiting = false;
      });
      return;
    }

    _ticker?.cancel();
    Navigator.of(context).pop();
  }

  /// 重度弹窗底部的「紧急跳过」——每日 3 次额度的唯一出口
  ///
  /// 刻意做**不显眼**（描边按钮而不是实心按钮）：它是万一有急事时的
  /// 逃生口，不该变成「随手一点就跳过」的日常按钮。
  Widget _buildEmergencyExit() {
    final left = _quotaLeft;
    final loading = left == null;
    final exhausted = !loading && left <= 0;

    final String label;
    if (loading) {
      label = '正在读取今日额度…';
    } else if (exhausted) {
      label = '今日 ${EscapeQuotaService.dailyLimit} 次额度已用完';
    } else {
      label = '紧急跳过（今日还剩 $left 次）';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              // 全屏背景是深蓝，按钮一律走固定的浅色系（见 AppColors.scrim*）
              foregroundColor: AppColors.scrimTextSecondary,
              disabledForegroundColor: AppColors.scrimTextSecondary.withAlpha(
                110,
              ),
              side: const BorderSide(color: AppColors.scrimBorder),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: (loading || exhausted || _exiting)
                ? null
                : _emergencyExit,
            icon: Icon(
              exhausted ? Icons.block_rounded : Icons.exit_to_app_rounded,
              size: 18,
            ),
            label: Text(label),
          ),
        ),
        if (exhausted) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            '额度用完后提醒不会缩短，请坚持到倒计时结束',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.scrimTextSecondary,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 全屏提醒统一用亮黄（中 / 重度同色），理由见 AppColors.scrimAccent
    const accent = AppColors.scrimAccent;
    final closable = widget.strength.closable;

    return PopScope(
      // 关闭出口只有两个：右上角 × 和「我知道了」。
      // ESC / 浏览器返回键一律拦下 —— 这也是防误触的一部分。
      // 注意：直接调 Navigator.pop() 不受它影响（PopScope 只管 maybePop），
      // 所以倒计时结束时仍能自己收尾。
      canPop: false,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: <Widget>[
            // ── 整屏底色上的一层极淡渐晕 ──
            // 内容不再套卡片，整块屏幕就是一片蓝。大面积纯色会显得很"板"，
            // 所以四角压一点点暗（到边角最多 14% 黑），让画面有点纵深。
            // 中心保持不变，所以整体读起来仍是"一整个统一的蓝"。
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -0.1),
                    radius: 1.15,
                    colors: <Color>[Color(0x00000000), Color(0x24000000)],
                  ),
                ),
              ),
            ),

            // ── 提醒内容：直接排在深蓝底上，居中 ──
            Positioned.fill(
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 48,
                    ),
                    child: ConstrainedBox(
                      // 400 → 450：加了底部那块护眼建议之后，15px 的字在 400
                      // 宽里排得有点挤（「远眺」那条会顶到折行边缘）
                      constraints: const BoxConstraints(maxWidth: 450),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _buildBadge(accent),
                          const SizedBox(height: 28),
                          const Text(
                            '该休息一下了',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 36,
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                              letterSpacing: 1,
                              // ⚠️ 固定浅色，不能取主题色 —— 见 AppColors.scrimText
                              color: AppColors.scrimText,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '${widget.strength.label}提醒 · '
                            '请让眼睛离开屏幕 1 分钟',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              height: 1.6,
                              color: AppColors.scrimTextSecondary,
                            ),
                          ),
                          const SizedBox(height: 44),
                          // 倒计时：整个画面上最醒目的一块
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: <Widget>[
                              Text(
                                '$_left',
                                style: TextStyle(
                                  fontSize: 96,
                                  fontWeight: FontWeight.w800,
                                  height: 1,
                                  color: accent,
                                  fontFeatures: const <FontFeature>[
                                    // 等宽数字：否则 60→59 时整块数字会左右抖动
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                '秒',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.scrimTextSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 28),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: 1 - (_left / widget.seconds),
                              minHeight: 6,
                              color: accent,
                              backgroundColor: AppColors.scrimFill,
                            ),
                          ),
                          const SizedBox(height: 34),
                          _buildEyeCareTips(accent),
                          const SizedBox(height: 40),
                          if (closable)
                            SizedBox(
                              width: double.infinity,
                              height: 52,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: accent,
                                  // 亮琥珀底上用深蓝字（7.5:1），不用白字 ——
                                  // 白字压在亮琥珀上只有 1.8:1，会"化"在按钮里
                                  foregroundColor: AppColors.scrimOnAccent,
                                  textStyle: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('我知道了'),
                              ),
                            )
                          else ...<Widget>[
                            // 重度：只留一句说明，不加底色块 —— 加了就又是
                            // 「深蓝底上贴一块别的东西」，正是这次要去掉的观感
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                const Icon(
                                  Icons.lock_outline_rounded,
                                  size: 17,
                                  color: AppColors.scrimTextSecondary,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  '$_left 秒内无法关闭',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: AppColors.scrimTextSecondary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            _buildEmergencyExit(),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── 右上角关闭入口：只在中度出现（重度没有任何出口）──
            // 以前贴在卡片右上角，现在没有卡片了，就贴屏幕右上角。
            if (closable)
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  minimum: const EdgeInsets.all(12),
                  child: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 24),
                    tooltip: '关闭提醒',
                    // 深蓝底上用浅色，悬停时给一层半透明白让点击目标看得见
                    color: AppColors.scrimTextSecondary,
                    style: IconButton.styleFrom(
                      highlightColor: AppColors.scrimFill,
                      hoverColor: AppColors.scrimFill,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 顶部那枚图标徽章 —— 描边圆环 + 强调色图标
  ///
  /// 用「圆环」而不是原来的「浅色实心圆」：实心圆放在蓝底上像贴了块补丁，
  /// 圆环则更像一枚印记，和统一背景融得更好。
  Widget _buildBadge(Color accent) {
    return Container(
      width: 104,
      height: 104,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withAlpha(20),
        border: Border.all(color: accent.withAlpha(170), width: 2),
      ),
      child: Icon(widget.strength.icon, size: 46, color: accent),
    );
  }

  /// 底部护眼建议 —— 回答「这 1 分钟到底该做什么」
  ///
  /// 内容源自用户给的一张眼科科普图，这里做了**大幅缩略**：
  /// 只留「现在就能照做」的动作，每条压进一行。
  ///
  /// 刻意**不套卡片、不加底色块** —— 全屏这层追求的是「一整片蓝」，
  /// 插一块色块就又变成「深蓝底上贴了别的东西」（同 [AppColors.scrim] 的注释）。
  /// 这里只借一条极淡的分隔线起头，其余靠图标和标签列的对齐撑起来。
  ///
  /// 「眼药水」那条单独压成脚注：它的性质是「**别**做错」，不属于
  /// 「现在做什么」，混进动作列表里会稀释重点。
  ///
  /// ⚠️⚠️ **每一行都必须写成 `const _TipRow(...)`，图标也得用 `const Icon(...)`。**
  ///
  /// 2026-09-19 踩过这个坑：一开始把四个图标塞进
  /// `const <(IconData, String, String)>[]` 再循环解构使用，只有「眨眼」那个
  /// 图标显示出来，另外三个位置**一片空白，编译期一句警告都没有**。
  ///
  /// 原因是 Flutter 打包时的**图标裁剪**（`--tree-shake-icons`）：它靠扫描
  /// kernel 里的 `IconData` **常量**来决定保留哪些字形，认不出这种间接引用，
  /// 于是把那几个字形从字体里剔掉了 —— 打包后的 `MaterialIcons-Regular.otf`
  /// 从 1.6 MB 缩到 **5.6 KB**，留下的正是它"看得见"的那几个。
  ///
  /// 查证方法（都是现成的，下次直接抄）：
  ///   1. `flutter/bin/cache/artifacts/material_fonts/codepoints` 是字体的
  ///      官方形形清单，`grep '^图标名 '` 就知道字形到底有没有
  ///   2. 用 Pillow 打开**打包后**的字体，`font.getmask(chr(码点)).getbbox()`
  ///      返回 `None` 就是被裁掉了
  ///
  /// 顺带：`water_drop_outlined` 的码点 `0xf0695` **超出 BMP**，本来就偏险，
  /// 这里统一换成 BMP 内的字形（见下面每个图标的码点）。
  Widget _buildEyeCareTips(Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // 「—— 小标题 ——」式的分隔线
        Row(
          children: <Widget>[
            const Expanded(child: _Rule()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '这 1 分钟可以做',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: accent.withAlpha(210),
                ),
              ),
            ),
            const Expanded(child: _Rule()),
          ],
        ),
        const _TipRow(
          // 火焰（0xf17a）
          icon: Icon(
            Icons.local_fire_department_outlined,
            size: 18,
            color: AppColors.scrimAccent,
          ),
          label: '热敷',
          text: '40℃ 左右毛巾敷 10~15 分钟，每天 1~2 次',
        ),
        const _TipRow(
          // 眼睛（0xf4a1）
          icon: Icon(
            Icons.visibility_outlined,
            size: 18,
            color: AppColors.scrimAccent,
          ),
          label: '眨眼',
          text: '用力闭眼 2 秒再睁开，重复 5~10 次',
        ),
        const _TipRow(
          // 山景（0xf14e）
          icon: Icon(
            Icons.landscape_outlined,
            size: 18,
            color: AppColors.scrimAccent,
          ),
          label: '远眺',
          text: '每 20 分钟看 6 米外 20 秒，单次别超 1 小时',
        ),
        const _TipRow(
          // 水波（0xf4b4）
          icon: Icon(
            Icons.water_outlined,
            size: 18,
            color: AppColors.scrimAccent,
          ),
          label: '加湿',
          text: '空调房里把湿度维持在 40%~60%',
        ),
        const SizedBox(height: 16),
        const Text(
          '眼干明显时，用不含防腐剂的人工泪液；别随意买「去红血丝」类眼药水',
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: AppColors.scrimTextSecondary,
          ),
        ),
      ],
    );
  }
}

/// 护眼建议的一行：图标 + 固定宽度的标签 + 说明。
///
/// 标签列定宽是为了让四行的说明文字**左边缘对齐** —— 不然中文两字标签
/// 和图标一起排，说明文字会参差不齐。
///
/// ⚠️ 这是个 `const` 构造函数 —— 调用处要写 `const _TipRow(...)`，
/// 理由见 [_buildEyeCareTips] 的说明。
class _TipRow extends StatelessWidget {
  const _TipRow({required this.icon, required this.label, required this.text});

  final Widget icon;
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 再包一层定宽容器 —— 图标宽度不一时，标签的起始位置才不会左右晃
          SizedBox(width: 22, child: Center(child: icon)),
          const SizedBox(width: 6),
          SizedBox(
            width: 38,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.5,
                color: AppColors.scrimText,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 15,
                height: 1.5,
                color: AppColors.scrimTextSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条极淡的分隔线 —— 全屏提醒里做视觉分区用。
///
/// 不用卡片、不用底色块，只借这根线把区域划开（理由见 [_buildEyeCareTips]）。
class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: AppColors.scrimBorder);
}
