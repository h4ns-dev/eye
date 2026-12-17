import 'dart:io';

import 'package:flutter/services.dart';
import 'package:local_notifier/local_notifier.dart';
import '../utils/eye_log.dart';

/// eye眼 · 系统通知服务 —— 轻度提醒走这条路
///
/// 两个平台各有一套实现，但表现是一回事：**不抢焦点、不遮挡任何窗口**，
/// 用户正在用什么软件都不用停下来 —— 这正是「轻度 = 通知」该有的样子。
///
/// | 平台 | 底层实现 | 具体表现 |
/// |---|---|---|
/// | Windows / macOS / Linux | `local_notifier` | 右下角滑出的吐司，几秒后收进通知中心 |
/// | Android | 原生 `NotificationBridge.kt` | 通知栏横幅（heads-up），可下拉查看 |
///
/// 对比原来的做法（在 eye眼 自己的窗口里画一条横幅）：窗口一旦被切到后台，
/// 那条横幅谁也看不见，等于没提醒。
///
/// ## Windows：为什么用 `ShortcutPolicy.requireCreate`
///
/// Windows 不允许「没有身份」的进程发通知。系统识别身份靠的是
/// 「开始菜单里的快捷方式 + AUMID（应用用户模型 ID）」这组东西。
/// `flutter run` 跑出来的程序没有安装过程，也就没有这条快捷方式 ——
/// `local_notifier` 的默认策略 `requireCreate` 会替我们补一条，
/// 少了它通知会被系统静默丢弃（不报错，就是没有）。
///
/// ## Android：为什么自己写原生，不引 `flutter_local_notifications`
///
/// 那个包能干的活 `NotificationBridge` 都干了，而且更好控制：
/// 本应用还要做**前台服务常驻通知**（显示剩余时间），那时无论如何都得写
/// 原生 Service，索性把通知也放在原生层。少一个依赖就少一份镜像下载、
/// 版本冲突和 tree-shaking 的风险。
///
/// 另外 Android 8.0 起「通知的声音 / 震动」属于**渠道**属性，创建后改不了，
/// 所以原生侧预建了 `eye_reminder_silent` / `eye_reminder_alert` 两条渠道，
/// [show] 的 `silent` 参数就是在这两条之间切换（见 Q7）。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  /// Android 侧的原生通道，与 `NotificationBridge.kt` 里的常量必须一致
  static const MethodChannel _androidChannel = MethodChannel(
    'eye/notifications',
  );

  /// 有系统通知能力的平台。
  ///
  /// Android 从**阶段 6**（移植 Android）起接进来了：在此之前它是 `false`，
  /// 轻度提醒只能退回应用内横幅 —— 用户切走就看不见，等于没提醒。
  static bool get isSupported =>
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux ||
      Platform.isAndroid;

  bool _ready = false;

  /// 是否已经初始化成功、可以发通知
  bool get isReady => _ready;

  /// 程序启动时调用一次即可（重复调用无副作用）
  Future<void> init({String appName = 'eye眼'}) async {
    if (!isSupported || _ready) return;
    try {
      if (Platform.isAndroid) {
        // 原生侧顺带把两条通知渠道建好（静音 / 有声）
        await _androidChannel.invokeMethod<bool>('init');
      } else {
        await localNotifier.setup(appName: appName);
      }
      _ready = true;
    } catch (e, s) {
      // 通知发不出去不该让程序崩掉 —— [show] 会返回 false，
      // 由调用方退回应用内横幅兜底。
      eyeLog('系统通知初始化失败：$e\n$s');
      _ready = false;
    }
  }

  /// 弹一条系统通知。
  ///
  /// 返回 `true` 表示系统已经接收；返回 `false` 表示这条路走不通
  /// （平台不支持 / 初始化失败 / 系统关闭了通知 / 用户没给通知权限），
  /// 调用方应当兜底。
  ///
  /// [silent] `true` = 不发声（Android 上顺带不震动）。
  /// 由用户的「提醒时发出声音」设置决定，默认纯视觉（Q7）。
  ///
  /// [fullScreen] **仅 Android 有意义的**：附带「全屏 Intent」，
  /// 让系统在 App 处于后台时把提醒界面拉回前台。
  ///
  /// ⚠️ 这是 Android 10 起**唯一**被官方允许的后台拉起界面的方式：
  /// 后台应用直接 `startActivity` 会被系统拦掉（不报错，就是没反应）。
  /// 少了它，用户正在刷别的软件时，中 / 重度提醒就只剩一条通知 ——
  /// 「强制休息」也就无从谈起了。
  ///
  /// Android 14 起这一项还要用户单独放行，见 [AndroidPlatform]。
  ///
  /// Windows 侧忽略这个参数：那边中 / 重度提醒不需要「拉起」，
  /// 它们直接抢窗口（`WindowPresenter`）。
  Future<bool> show({
    required String title,
    String? body,
    bool silent = false,
    bool fullScreen = false,
  }) async {
    if (!isSupported) return false;
    if (!_ready) await init();
    if (!_ready) return false;

    if (Platform.isAndroid) {
      return _showAndroid(
        title: title,
        body: body,
        silent: silent,
        fullScreen: fullScreen,
      );
    }
    return _showDesktop(title: title, body: body, silent: silent);
  }

  // ── 桌面平台（local_notifier）────────────────────────────

  Future<bool> _showDesktop({
    required String title,
    String? body,
    required bool silent,
  }) async {
    try {
      final notification = LocalNotification(
        title: title,
        body: body,
        silent: silent,
      );
      await notification.show();
      // LocalNotification 构造时会把自己登记进 localNotifier 的监听表。
      // 每轮提醒都留一份的话会一直堆积，用完就摘掉。
      localNotifier.removeListener(notification);
      return true;
    } catch (e, s) {
      eyeLog('发送系统通知失败：$e\n$s');
      return false;
    }
  }

  // ── Android（原生通道）──────────────────────────────────

  Future<bool> _showAndroid({
    required String title,
    String? body,
    required bool silent,
    required bool fullScreen,
  }) async {
    try {
      final ok = await _androidChannel.invokeMethod<bool>(
        'show',
        <String, Object?>{
          'title': title,
          'body': body,
          'silent': silent,
          'fullScreen': fullScreen,
        },
      );
      return ok ?? false;
    } on MissingPluginException {
      eyeLog('Android 通知通道不可用（原生桥没编进来？）');
      return false;
    } on PlatformException catch (e) {
      eyeLog('发送 Android 通知失败：$e');
      return false;
    }
  }
}
