import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'tray_service.dart';
import 'window_lifecycle.dart';
import 'window_presenter.dart';
import '../utils/eye_log.dart';

/// 应用级动作 —— 「在 Widget 树之外」的地方要用到的几件事
///
/// 托盘菜单、关窗事件都不是由界面触发的：它们在手势 / 原生回调里发生，
/// 拿不到 `BuildContext`，也就 `Navigator.of(context)` 不了。
/// 所以这里放一个全局的 [navigatorKey] 和几个固定动作，
/// 谁需要谁调。
class AppRuntime {
  AppRuntime._();

  /// 给 MaterialApp 用的全局导航 key —— 托盘菜单想推设置页就靠它
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  // ── 前台 / 后台（Android 需要）───────────────────────────

  /// App 当前是不是在前台。
  ///
  /// **由 [EyeApp] 里的 `WidgetsBindingObserver` 负责刷新**，
  /// 别的地方只读不写 —— 写的地方多了，状态迟早对不上。
  ///
  /// 桌面端用不到它（窗口一直在，只是可能被盖住），
  /// Android 上则必须有：只有知道自己在后台，才知道提醒前得先想办法
  /// 把界面弄回前台来，见 [waitForForeground]。
  static final ValueNotifier<bool> foreground = ValueNotifier<bool>(true);

  /// App 现在是不是在前台
  static bool get isForeground => foreground.value;

  /// 等 App 回到前台，最多等 [timeout]。
  ///
  /// 返回 `true` = 真的回来了；`false` = 超时（用户没理那条通知，
  /// 或者全屏 Intent 权限没给，系统压根没拉起界面）。
  ///
  /// ## 它解决的是什么问题
  ///
  /// Android 上「App 在后台时到点了」的流程是这样的：
  ///
  /// ```
  /// 计时到点
  ///   → 有悬浮窗权限：直接把 MainActivity 拉到前台
  ///   → 没有：发一条全屏通知（锁屏能拉起，亮屏只剩横幅）
  ///   → 这里等到「前台」这个事实
  ///   → 才开始弹那一分钟的提醒界面
  /// ```
  ///
  /// 少了这一步的话，提醒会在后台就开始倒计时 —— 用户切回来时
  /// 可能只剩十几秒，甚至已经结束了。
  ///
  /// 超时返回 `false` 而不是抛异常：拉不起来是很正常的情况
  /// （没给悬浮窗、国产 ROM 的「后台弹出界面」关着、或锁屏那条
  /// 全屏通知没放行），这时照常提醒即可，只是用户得自己切回来才看得见。
  static Future<bool> waitForForeground({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (foreground.value) return true;

    final completer = Completer<bool>();

    void onChange() {
      if (foreground.value && !completer.isCompleted) {
        completer.complete(true);
      }
    }

    foreground.addListener(onChange);
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) completer.complete(false);
    });

    try {
      return await completer.future;
    } finally {
      // ⚠️ 两样都必须收干净：监听漏了会随着每轮提醒越积越多，
      // 定时器漏了会在 8 秒后对着一个已经完成的 future 干吼
      foreground.removeListener(onChange);
      timer.cancel();
    }
  }

  /// 由 [EyeApp] 装上的「推设置页」动作
  /// （设置页要 timer / settings 两个实例，只有 App 那一层拿得到）
  static Future<void> Function()? _openSettings;

  static void bindOpenSettings(Future<void> Function() action) {
    _openSettings = action;
  }

  /// 把主窗口弄回用户眼前：可能是被藏进托盘了，也可能是被最小化了
  static Future<void> showWindow() async {
    if (!WindowPresenter.isSupported) return;
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      eyeLog('唤醒窗口失败：$e');
    }
  }

  /// 托盘菜单「打开 eye眼」
  static Future<void> openWindow() => showWindow();

  /// 托盘菜单「更改设置」：先把窗口叫回来，再推设置页
  ///
  /// 顺序不能反 —— 窗口还藏着的话，推出来的页面谁也看不见。
  static Future<void> openSettings() async {
    await showWindow();
    await _openSettings?.call();
  }

  /// 托盘菜单「退出 eye眼」
  static Future<void> quit() => quitEye();

  /// 托盘里那个图标还在不在（设置页用来提示用户）
  static bool get trayReady => TrayService.instance.isReady;
}
