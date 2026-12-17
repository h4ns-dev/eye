import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../utils/eye_log.dart';

/// 计时阶段
enum TimerPhase {
  /// 待启动 —— 停在启动确认页，不计时、不提醒（FR-00）
  idle,

  /// 计时中
  running,

  /// 提醒中 —— 弹窗已经弹出，计时已冻结
  reminding,
}

/// 计时被归零的原因。
///
/// 存在的意义是**给用户一句解释** —— 否则人回到电脑前只会看到
/// 剩余时间莫名其妙变回满格，很容易以为软件坏了。
enum ResetCause {
  /// 息屏超过 60 秒宽限期（D1）
  screenOffTimeout,

  /// 系统睡眠 / 冻结，且没收到息屏通知（靠墙钟跳变兜底发现）
  clockJump,
}

/// eye眼 · 计时内核
///
/// ## 原则一：计时靠「时间戳差值」，不靠 Timer 累加
///
/// [Timer] 只用来**驱动界面刷新**（每秒一次），
/// 真正的「已用时长」永远由时间戳现算。
///
/// 这样即使中途：
///   - 系统卡顿、Timer 掉帧
///   - 定时器被系统节流
/// 重新回到前台时算出来的时长依然准确，不会少算。
///
/// ## 原则二：只算「亮屏时长」（阶段 4）
///
/// 屏幕一黑就**停止计时的推进**，屏幕亮起来再接着算 —— 中间那段时间
/// 一秒都不计入。这正是这个软件名字里那件事：算的是「眼睛盯着屏幕
/// 看了多久」，不是「电脑开了多久」。
///
/// 计时状态因此拆成两半：
///
/// ```
/// 已亮屏时长 = _accumulated          // 之前若干个「亮屏段」结算下来的
///            + (现在 - _awakeSince)  // 当前这一段正在走的
/// ```
///
/// 屏幕熄灭时把当前段结算进 [_accumulated]，并把 [_awakeSince] 清空；
/// 屏幕亮起时重设 [_awakeSince]。于是息屏那段时间**天然不计入**。
///
/// 亮屏 / 熄屏信号来自 `ScreenStateService`（Windows 原生电源通知），
/// 另有两条兜底见 [_onTick] —— 都是为了防止「拿不到信号就一直算」
/// 或「信号丢了就永远卡住」。
///
/// ## 已落实的需求
/// - **Q1** 中途改时长 → 立即重置本轮计时
/// - **Q2** 提醒弹窗持续的 1 分钟**不计入**下一轮（[beginNextRound] 重新起算）
/// - **Q13** 只有「启用 / 停用」，没有暂停
/// - **D1** 息屏 ≤ 60 秒保留进度、> 60 秒归零
/// - **D4** 不做无操作检测 —— 屏幕亮着人不在，照样算
/// - 每次冷启动都从 [TimerPhase.idle] 开始 → 关机 / 重启天然归零
class TimerController extends ChangeNotifier {
  TimerController({int targetMinutes = 45})
      : _targetMinutes = targetMinutes.clamp(
          AppSettings.minMinutes,
          AppSettings.maxMinutes,
        );

  /// 提醒弹窗的固定时长：1 分钟（三级强度都一样）
  static const int reminderSeconds = 60;

  /// 界面刷新间隔。仅影响观感，不影响计时精度。
  static const Duration _uiTick = Duration(seconds: 1);

  /// **息屏宽限期**（D1）—— 这块整个计时逻辑的核心常数。
  ///
  /// 屏幕黑掉不超过这个时长，回来时**保留**已有进度；超过就归零重来。
  ///
  /// 为什么要这个宽限：显示器因为省电在几秒内闪一下（动了下鼠标
  /// 又没真醒、切换分辨率、显示器自己休眠一下），如果每次都清零，
  /// 用户可能一整天下不来一次提醒 —— 那就完全失去意义了。
  static const Duration sleepGrace = Duration(seconds: 60);

  /// 「墙钟跳变」的判定阈值。
  ///
  /// tick 正常是 1 秒一次。某次发现距上一次已经过去远超 1 秒，
  /// 说明进程刚被系统冻结过 —— 睡眠 / 休眠 / 内存压力下的换页都会这样。
  ///
  /// 这是拿不到原生息屏事件时的兜底，也是「合盖睡一夜、早上开机
  /// 第一个心跳就秒弹提醒」的解药。
  static const Duration _clockJumpThreshold = Duration(seconds: 90);

  /// 熄屏状态的「看门狗」超时。
  ///
  /// 正常情况屏幕亮起时会收到原生通知，用不到这个。它防的是一种
  /// 极端情况：系统漏发了「屏幕已亮」那条通知，于是计时永远停在
  /// 那儿 —— 软件看着还在跑，其实一辈子不会再提醒一次（静默失效）。
  ///
  /// 超过这个时长还是什么信号都没有，就保守地当作屏幕已经回来了：
  /// 宁可多算一点，也不要静默失效。
  static const Duration _screenOffWatchdog = Duration(minutes: 10);

  int _targetMinutes;
  Timer? _ticker;
  TimerPhase _phase = TimerPhase.idle;

  // ── 亮屏计时状态 ────────────────────────────────────────

  /// 之前若干个「亮屏段」结算下来的时长
  Duration _accumulated = Duration.zero;

  /// 当前这个「亮屏段」的起点。熄屏时为 `null`。
  DateTime? _awakeSince;

  /// 熄屏时刻 —— 用来算「离开了多久」，判断有没有超过宽限期
  DateTime? _screenOffAt;

  /// 上一次 tick 的墙钟时间 —— 用来发现「进程被系统冻结过」
  DateTime? _lastTickAt;

  /// 屏幕当前是不是亮着
  bool _screenOn = true;

  ResetCause? _lastResetCause;

  // ── 只读状态 ────────────────────────────────────────────

  /// 本轮目标时长（分钟）
  int get targetMinutes => _targetMinutes;

  /// 本轮目标时长
  Duration get target => Duration(minutes: _targetMinutes);

  TimerPhase get phase => _phase;

  bool get isIdle => _phase == TimerPhase.idle;
  bool get isRunning => _phase == TimerPhase.running;
  bool get isReminding => _phase == TimerPhase.reminding;

  /// 屏幕当前是灭的 —— 计时已暂停，主界面该把这件事说出来
  bool get isScreenOff => !_screenOn;

  /// 已用时长（只含亮屏的部分）。**现算，不累加。**
  Duration get elapsed {
    switch (_phase) {
      case TimerPhase.idle:
        return Duration.zero;
      case TimerPhase.reminding:
        // 提醒期间冻结在目标值上
        return target;
      case TimerPhase.running:
        return _accumulated + _awakeSegment;
    }
  }

  /// 当前这个「亮屏段」走了多久。熄屏时恒为 0。
  Duration get _awakeSegment {
    final since = _awakeSince;
    if (since == null) return Duration.zero;
    final d = DateTime.now().difference(since);
    return d.isNegative ? Duration.zero : d;
  }

  /// 剩余时长
  Duration get remaining {
    final r = target - elapsed;
    return r.isNegative ? Duration.zero : r;
  }

  /// 进度 0.0 ~ 1.0
  double get progress {
    final total = target.inMilliseconds;
    if (total <= 0) return 0;
    return (elapsed.inMilliseconds / total).clamp(0.0, 1.0);
  }

  // ── 操作 ────────────────────────────────────────────────

  /// 从启动确认页点「开始」：设定时长并立刻起算
  void startWith({required int minutes}) {
    _targetMinutes = minutes.clamp(
      AppSettings.minMinutes,
      AppSettings.maxMinutes,
    );
    _phase = TimerPhase.running;
    eyeLog('计时开始，目标 $_targetMinutes 分钟');
    _restartRound();
  }

  /// 提醒结束后开新一轮。
  ///
  /// 关键：以「弹窗关闭的这一刻」为新的起点 —— 于是弹窗那 1 分钟
  /// 自然就不计入下一轮了（Q2）。
  void beginNextRound() {
    _phase = TimerPhase.running;
    _restartRound();
  }

  /// 停用 —— 回到启动确认页
  void stop() {
    _stopTicker();
    _phase = TimerPhase.idle;
    _accumulated = Duration.zero;
    _awakeSince = null;
    _screenOffAt = null;
    _lastTickAt = null;
    _lastResetCause = null;
    notifyListeners();
  }

  /// 修改目标时长。**运行中修改会立即重置本轮计时（Q1）。**
  void updateTargetMinutes(int minutes) {
    final v = minutes.clamp(AppSettings.minMinutes, AppSettings.maxMinutes);
    if (v == _targetMinutes) return;

    _targetMinutes = v;
    if (_phase == TimerPhase.running) {
      _accumulated = Duration.zero;
      _awakeSince = _screenOn ? DateTime.now() : null;
      _lastTickAt = DateTime.now();
    }
    notifyListeners();
  }

  /// 取走最近一次「计时被归零」的原因（取完即清空）。
  ///
  /// UI 拿它给用户一句解释。用「取走」而不是「读取」，是因为这本质
  /// 是个一次性事件，读第二遍就不该再有提示了。
  ResetCause? consumeResetCause() {
    final cause = _lastResetCause;
    _lastResetCause = null;
    return cause;
  }

  // ── 阶段 4 · 屏幕亮灭 ───────────────────────────────────

  /// 屏幕熄灭 —— 计时**暂停**（D4：只算亮屏时长）
  ///
  /// 这里不停 [Timer]：那个 ticker 还兼着两条兜底的活（发现系统冻结、
  /// 发现「亮起」通知丢了），停了就没人干活了。
  void onScreenOff() {
    if (!_screenOn) return;
    _screenOn = false;
    _screenOffAt = DateTime.now();

    if (_phase == TimerPhase.running) {
      // 把当前亮屏段结算掉。之后 [elapsed] 就冻在这儿：
      // _awakeSince 是 null，_awakeSegment 恒为 0。
      _accumulated = elapsed;
      _awakeSince = null;
    }

    eyeLog('屏幕熄灭，计时暂停（已亮屏 ${elapsed.inSeconds} 秒）');
    notifyListeners();
  }

  /// 屏幕重新亮起 —— 按宽限期决定「接着算」还是「归零重来」（D1）
  void onScreenOn() {
    final now = DateTime.now();
    final offAt = _screenOffAt;

    // 本来就是亮的、也没有熄屏记录 → 多半是重复通知，直接忽略
    if (_screenOn && offAt == null) return;

    _screenOn = true;
    _screenOffAt = null;
    _lastTickAt = now;

    // 先算「离开了多久」，这一步和当前是不是在计时无关 ——
    // 排查问题时最怕的就是「日志里什么都没有」，所以无论如何都打一行
    var away = Duration.zero;
    var over = false;
    if (offAt != null) {
      away = now.difference(offAt);
      over = away > sleepGrace;
    }

    final counting = _phase == TimerPhase.running;

    if (counting) {
      if (offAt != null && over) {
        // D1：超过宽限期 → 归零重来
        _accumulated = Duration.zero;
        _lastResetCause = ResetCause.screenOffTimeout;
      }
      _awakeSince = now;
    }

    if (offAt != null) {
      // 带上「已亮屏 X 秒」是有讲究的：自检脚本靠比对这个数来确认
      // **黑屏那段时间真的没被算进去**（熄屏前后应该一模一样）。
      eyeLog(
        '息屏 ${away.inSeconds} 秒（宽限 ${sleepGrace.inSeconds} 秒）'
        '→ ${over ? '超出，归零' : '未超出，保留进度'}'
        '（已亮屏 ${elapsed.inSeconds} 秒）'
        '${counting ? '' : '｜当前不在计时中，只记录不处理'}',
      );
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }

  // ── 内部 ────────────────────────────────────────────────

  /// 从「现在」起算新一轮
  void _restartRound() {
    final now = DateTime.now();
    _accumulated = Duration.zero;
    _awakeSince = _screenOn ? now : null;
    _lastTickAt = now;
    if (_screenOn) _screenOffAt = null;
    _lastResetCause = null;
    _startTicker();
    notifyListeners();
  }

  void _startTicker() {
    _stopTicker();
    _ticker = Timer.periodic(_uiTick, _onTick);
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _onTick(Timer _) {
    if (_phase != TimerPhase.running) return;

    final now = DateTime.now();
    final last = _lastTickAt;
    _lastTickAt = now;

    // ── 兜底 ①：墙钟跳变 ──
    //
    // Timer 正常 1 秒一次。间隔异常大说明进程刚被系统冻结过
    // （睡眠 / 休眠 / 换页），而这段时间人肯定不在屏幕前 ——
    // 不能把它算进亮屏时长。
    if (last != null && now.difference(last) > _clockJumpThreshold) {
      _recoverFromClockJump(last: last, now: now);
      notifyListeners();
      return;
    }

    if (!_screenOn) {
      // ── 兜底 ②：熄屏看门狗 ──
      // 屏幕灭着却迟迟等不到「亮起」通知（系统漏发了），
      // 保守地当作屏幕已经回来，免得静默失效。
      final offAt = _screenOffAt;
      if (offAt != null &&
          now.difference(offAt) > _screenOffWatchdog) {
        eyeLog(
          '熄屏已超过 ${_screenOffWatchdog.inMinutes} 分钟仍未收到亮起信号，'
          '按屏幕已恢复处理（看门狗）',
        );
        onScreenOn();
        return;
      }

      // 屏幕灭着：不计时，也不提醒
      notifyListeners();
      return;
    }

    if (elapsed >= target) {
      _phase = TimerPhase.reminding;
      _stopTicker();
      notifyListeners();
      return;
    }
    notifyListeners();
  }

  /// 处理「tick 间隔异常大」—— 系统睡眠 / 冻结过，但没收到息屏通知
  void _recoverFromClockJump({
    required DateTime last,
    required DateTime now,
  }) {
    final gap = now.difference(last);
    eyeLog(
      'tick 间隔异常 ${gap.inSeconds} 秒'
      '（系统睡眠 / 冻结，且未收到息屏通知）',
    );

    // 先把「冻结之前」攒下的算清楚 —— 用 last 而不是 now，
    // 冻结的那段时间一秒都不能算进来
    final since = _awakeSince;
    if (since != null) {
      final seg = last.difference(since);
      if (!seg.isNegative) _accumulated += seg;
    }
    _awakeSince = now;

    if (gap > sleepGrace) {
      _accumulated = Duration.zero;
      _lastResetCause = ResetCause.clockJump;
      eyeLog(
        '冻结 ${gap.inSeconds} 秒（> ${sleepGrace.inSeconds} 秒），计时已归零',
      );
    }

    // 兜底路径走到这儿说明原生信号没来，把状态摆正
    _screenOn = true;
    _screenOffAt = null;
  }
}
