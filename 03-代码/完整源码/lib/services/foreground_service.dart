import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/duration_format.dart';
import '../utils/eye_log.dart';
import 'settings_controller.dart';
import 'timer_controller.dart';

/// eye眼 · 通知栏常驻状态的一份「快照」
///
/// 只回答一个问题：**此刻通知栏该显示什么**。
///
/// 做成独立的小对象而不是在推送的地方现拼字符串，是为了让
/// 「什么状态对应什么文案」这件事集中在一处 —— 它是一堆
/// if-else 的优先级排序，散开了没人说得清哪个条件先判。
@immutable
class ForegroundStatus {
  const ForegroundStatus({
    required this.title,
    required this.text,
    this.countdownEndMs,
  });

  final String title;
  final String text;

  /// 有值 → 交给系统画一个**实时倒计时**（原生侧 `setUsesChronometer`）。
  ///
  /// 这是整条链路上最值钱的一个设计：倒计时由 SystemUI 自己每秒重绘，
  /// App 不必每秒推一次通知。省掉的是每分钟 60 次跨进程调用，
  /// 顺带还解决了「进程被系统冻结时通知栏数字跟着停住」的观感问题。
  final int? countdownEndMs;

  /// 「这句话变了没有」的判据。
  ///
  /// ⚠️ **刻意不包含 [countdownEndMs]** —— 它每秒都在变，放进来就等于
  /// 每秒都推一次通知，那前面那套 chronometer 就白设计了。
  String get signature => '$title\n$text';

  /// 从计时器 + 设置算出此刻该显示什么。
  ///
  /// 返回 `null` 表示**不该有常驻通知**（没在计时）。调用方拿到 `null`
  /// 就通知原生侧把服务停掉 —— 用 `null` 而不是一个 `active` 布尔，
  /// 是为了让「停掉」在类型上就无法被忽略。
  static ForegroundStatus? from({
    required TimerController timer,
    required SettingsController settings,
  }) {
    // 待启动状态（含每次冷启动）—— 没在计时，通知栏不该有东西
    if (timer.isIdle) return null;

    // 判断顺序就是优先级顺序，从上往下越来越「不重要」
    if (timer.isReminding) {
      return const ForegroundStatus(
        title: 'eye眼 · 该休息了',
        text: '休息 1 分钟，等倒计时结束就自动继续',
      );
    }

    if (settings.isQuietNow) {
      final s = settings.settings;
      return ForegroundStatus(
        title: 'eye眼 · 免打扰',
        text: '${formatHm(s.quietHoursStart.hour, s.quietHoursStart.minute)}'
            '–${formatHm(s.quietHoursEnd.hour, s.quietHoursEnd.minute)}'
            ' 期间到点不提醒，计时照常走',
      );
    }

    if (timer.isScreenOff) {
      return const ForegroundStatus(
        title: 'eye眼 · 已暂停',
        text: '屏幕已关闭，计时暂停；亮起来接着算',
      );
    }

    // 正常计时中 —— 这一条带倒计时
    //
    // 文案里的「已亮屏」只精确到**分钟**：秒数交给系统那个 chronometer 走。
    // 带上秒的话这句话每秒都变，就又回到「每秒推一次」的老路了。
    final minutes = timer.elapsed.inMinutes;
    return ForegroundStatus(
      title: 'eye眼 · 护眼中',
      text: '每 ${formatMinutes(timer.targetMinutes)} 休息一次 · '
          '${minutes < 1 ? '刚刚开始计时' : '已亮屏 $minutes 分钟'}',
      countdownEndMs: DateTime.now().add(timer.remaining).millisecondsSinceEpoch,
    );
  }
}

/// eye眼 · Android 通知栏常驻通知（阶段 6 续）
///
/// 对应原生侧 `android/.../EyeForegroundService.kt` + `ForegroundBridge.kt`。
/// **业务判断全在这个文件里**，原生侧只负责画出来。
///
/// ## 它干什么
///
/// 计时开始后，在通知栏挂一条常驻通知显示「还剩 XX:XX」，直到停用为止。
/// 两个作用：
///   1. 用户不用点开 App 就知道还剩多久
///   2. **把进程优先级抬上去** —— 带前台服务的进程接近前台应用，被系统
///      冻结 / 回收的概率明显更低。对「一整天在后台默默计时、到点必须
///      弹出来」的应用来说，这一条比第 1 条还重要
///
/// ## 为什么不引 `flutter_foreground_task` 之类的包
///
/// 本应用需要原生服务的地方只有这一处，而且需求极简（起、改文案、停）。
/// 引一个包意味着多一份镜像下载、多一份版本冲突，还得迁就它的
/// 生命周期设计。自己写八十行反而更清楚。
///
/// ## 调用方式
///
/// 由 `EyeApp` 在「计时器或设置发生变化」时调用 [sync]，它自己会判断
/// 该不该真的发出去：
///
/// ```
/// 计时器每秒 tick ─→ sync(status)
///                      ├─ 内容没变 ──→ 直接返回（一秒一次调用，不能真发）
///                      └─ 内容变了 ──→ 推给原生
/// ```
class ForegroundService {
  ForegroundService._();

  static final ForegroundService instance = ForegroundService._();

  /// 与 `EyeForegroundService.kt` 里的 CHANNEL_NAME 必须一致
  static const MethodChannel _channel = MethodChannel('eye/foreground');

  /// 只有 Android 有「前台服务」这个东西
  static bool get isSupported => Platform.isAndroid;

  /// [sync] 传 `null` 时用的签名 —— 与任何真实文案都不会撞
  static const String _offSignature = '__off__';

  /// 上一次真正推过去的「那句话」。
  ///
  /// 初值是 `null`（而不是 [_offSignature]），于是**冷启动必定同步一次**：
  /// 万一服务是上一轮进程留下的（开发时热重启就会这样），这一次调用
  /// 会把它收掉。
  String? _lastSignature;

  /// 把当前状态推给通知栏。传 `null` = 撤下常驻通知并停掉服务。
  ///
  /// ⚠️ 这个方法**每秒都会被调用一次**（计时器的 tick），真正的过滤
  /// 靠 [_lastSignature] 完成，方法内部不做任何重活。
  Future<void> sync(ForegroundStatus? status) async {
    if (!isSupported) return;

    final signature = status?.signature ?? _offSignature;
    if (signature == _lastSignature) return;

    // 先记账再发：发失败（比如系统不让后台起服务）也不该每秒重试一次，
    // 那只会刷屏日志 —— 等下一个状态变化自然会再试
    _lastSignature = signature;

    try {
      if (status == null) {
        await _channel.invokeMethod<bool>('stop');
      } else {
        await _channel.invokeMethod<bool>('sync', <String, Object?>{
          'title': status.title,
          'text': status.text,
          if (status.countdownEndMs != null)
            'countdownEndMs': status.countdownEndMs,
        });
      }
    } on MissingPluginException {
      // 原生桥不在（比如误在别的平台走到这儿），静默跳过
    } on PlatformException catch (e) {
      eyeLog('更新常驻通知失败：$e');
    }
  }
}
