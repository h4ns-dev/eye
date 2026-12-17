import 'package:window_manager/window_manager.dart';

import 'notification_service.dart';
import 'settings_controller.dart';
import 'tray_service.dart';
import 'window_presenter.dart';
import '../utils/eye_log.dart';

/// 窗口生命周期 —— 管「点右上角那个 ×」到底是什么意思
///
/// ## 规则
///
/// | 场景 | 行为 |
/// |---|---|
/// | 平时点 ×（默认设置） | **缩到托盘**，进程和计时都留着 |
/// | 平时点 ×（关了「缩到托盘」） | 退出程序 |
/// | **提醒正压着屏幕时**点 × | **什么都不做** —— 这一分钟只能用界面上的按钮收掉 |
///
/// 第三条是刻意加的：中 / 重度提醒的意义就在于「必须被看见」。
/// 如果这时候点 × 就能把窗口收进托盘，等于给了用户一个后门，
/// 那一分钟的强制休息就形同虚设了。提醒自己会在 1 分钟后结束，
/// 重度还有每天 3 次「紧急跳过」，并不会把人困住。
///
/// ## 为什么「拦截关闭」这条路更好走
///
/// `window_manager` 把「点 ×」拆成了两步：
///   1. 先把 `setPreventClose(true)` 交给原生层 —— 原生层收到 `WM_CLOSE`
///      时就不再往下走「销毁窗口」的默认流程，而是
///   2. 抛一个 `onWindowClose` 事件给 Dart，由 Dart 决定接下来干什么。
///
/// 所以我们既可以选择「藏起来」，也可以选择「真的退掉」，完全可控。
///
/// **拦截状态常开**，连「不缩托盘」那种情况也走同一条路 ——
/// 因为要退出时得先摘掉托盘图标（见 [TrayService.destroy]），
/// 让原生层直接销毁窗口的话，Dart 侧根本来不及收尾，
/// 托盘里会留下一具点不动的「尸体图标」。
class WindowLifecycle with WindowListener {
  WindowLifecycle._();

  static final WindowLifecycle instance = WindowLifecycle._();

  SettingsController? _settings;

  /// 只弹一次「已缩到托盘」的提示，别每关一次窗口就骚扰一次
  bool _toldAboutTray = false;

  Future<void> init(SettingsController settings) async {
    _settings = settings;
    if (!WindowPresenter.isSupported) return;

    windowManager.addListener(this);
    try {
      await windowManager.setPreventClose(true);
    } catch (e, s) {
      eyeLog('开启关闭拦截失败：$e\n$s');
    }
  }

  @override
  void onWindowClose() async {
    // ── 提醒进行中：这一分钟谁也别想靠关窗口溜走 ──
    if (WindowPresenter.instance.isEngaged) {
      eyeLog('提醒进行中，忽略本次关闭窗口请求');
      return;
    }

    final closeToTray = _settings?.settings.closeToTray ?? true;

    if (!closeToTray) {
      await quitEye();
      return;
    }

    // 托盘图标没挂上（初始化失败 / 不是 Windows）时**绝对不能**缩进去 ——
    // 缩进去就再也叫不回来了，用户只能去任务管理器杀进程。
    // 这种情况下老老实实退出，至少用户想开还能再双击一次图标。
    if (!TrayService.instance.isReady) {
      eyeLog('托盘不可用，改为直接退出');
      await quitEye();
      return;
    }

    try {
      await windowManager.hide();
    } catch (e, s) {
      eyeLog('缩到托盘失败：$e\n$s');
      return;
    }

    await _tellAboutTrayOnce();
  }

  /// 第一次缩到托盘时提示一句。
  ///
  /// 这一步很重要：用户点了 ×，界面却没了、进程还在跑 —— 不说明的话
  /// 会以为软件坏了，或者以为已经关掉了（于是再点一次图标，开出来第二个）。
  Future<void> _tellAboutTrayOnce() async {
    if (_toldAboutTray) return;
    _toldAboutTray = true;
    await NotificationService.instance.show(
      title: 'eye眼 还在后台运行',
      body: '计时没有中断。右键任务栏右下角的图标可以「更改设置」或「退出」。',
    );
  }
}

/// 真正退出：先摘托盘图标，再结束进程。
///
/// 托盘菜单的「退出 eye眼」和设置里关掉「缩到托盘」后的点 × 都走这里。
///
/// ⚠️ 顺序不能反。托盘图标是注册给系统的资源，进程先没了的话图标会留下
/// 一具「尸体」，得等鼠标扫过去才消失。
Future<void> quitEye() async {
  await TrayService.instance.destroy();
  if (WindowPresenter.isSupported) {
    // PostQuitMessage：直接结束消息循环，绕开 preventClose 的拦截
    await windowManager.destroy();
  }
}
