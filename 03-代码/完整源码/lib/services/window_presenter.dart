import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../models/takeover_mode.dart';
import '../utils/eye_log.dart';
import 'android_platform.dart';

/// eye眼 · 提醒时的「抢屏」—— 让中 / 重度提醒真的能「盖住用户正在用的东西」
///
/// ## 为什么需要这个类
///
/// 原来的提醒只画在 eye眼 自己的窗口里。用户一旦切到浏览器 / 编辑器，
/// eye眼 的窗口在后台，弹窗根本看不到 —— 等于没有提醒。
///
/// ## 两个平台，两条完全不同的路
///
/// | | Windows | Android |
/// |---|---|---|
/// | 手段 | 把窗口撑大 + 置顶 | 藏掉状态栏导航栏（沉浸式）+ 屏幕常亮 |
/// | 平台机制 | 系统窗口管理器 | 当前 Activity 的系统栏可见性 |
/// | 「后台怎么顶上来」 | 无需处理（窗口一直在） | **全屏 Intent 通知**，见 [NotificationService] |
///
/// 手机上压根没有「窗口」这回事，也就不存在最大化 / 全屏 / 置顶；但
/// 「提醒要盖住用户正在用的东西」这个目标一样成立 —— 事实上还更好达成：
/// 只要提醒界面在，它就是全屏的，不像桌面上还得跟别的窗口抢层级。
///
/// ## Windows：两条路，按强度固定绑定
///
/// ```
/// 全屏接管
///   engage()   取消最小化 → 记原状 → 取消最大化 → 置顶 → 真全屏 → 抢焦点 → 等重排
///   release()  退全屏 → 还原置顶 → 还原最大化 → 等重排 → 归还焦点
///
/// 最大化 + 置顶
///   engage()   取消最小化 → 记原状 → 置顶 → 最大化 → 抢焦点 → 等重排
///   release()  还原置顶 → 取消最大化 → 等重排 → 归还焦点
/// ```
///
/// 用哪种模式由**提醒强度**固定决定（[TakeoverMode.forStrength]）：
/// 中度 → 最大化 + 置顶，重度 → 全屏接管。
///
/// 另外 [engage] 顺手记下「窗口这会儿是不是露在外面的」，
/// [release] 末尾原样还回去：提醒前就缩在托盘里的话，提醒结束后继续缩着，
/// 不会在用户屏幕上多留一个窗口。
///
/// **走哪条路必须在 [engage] 时记下来**，[release] 才知道该逆着哪个方向还原 ——
/// 这条记性不能省：一次接管可能持续 1 分钟，期间外部状态完全可能变。
///
/// 两个方法都幂等，提醒流程里用 `try / finally` 包住，就一定能还原。
///
/// ## ⚠️ 踩过的坑（2026-09-14，改这个文件前务必先读）
///
/// 第一版想在恢复时「亲手把窗口摆回原位」，于是额外调了一次
/// `windowManager.setBounds(进入前保存的矩形)`。结果**越用越坏**：
/// 窗口尺寸一路漂到极小值 → 布局溢出刷屏 → 界面一片空白、窗口点不动，
/// 跑几次之后直接崩。
///
/// 原因有两层：
///
/// 1. **重复恢复，两套坐标打架。** `window_manager` 的 `setFullScreen(false)`
///    在 C++ 侧自己就会把窗口摆回 `g_frame_before_fullscreen`（进入全屏前
///    它自己存的那份）。我们再 `setBounds` 一次纯属多余，而且两份矩形
///    只要差一点，窗口就会在下一次进入 / 退出里被越缩越小。
///
/// 2. **最大化会让全屏退出走进危险分支。** `window_manager` 退出全屏时，
///    如果发现窗口正处于最大化，会走一条特殊路径，在里面**手动改写 Flutter
///    子窗口的尺寸**。这条路径会让引擎记的尺寸和真实窗口对不上 ——
///    表现就是「界面一片空白」。所以走全屏前先 `unmaximize` 避开它。
///
/// **结论：不要跟插件抢方向盘。** 只用插件自己的接口，中间绝不手动
/// `setBounds`。如果想彻底绕开这条危险路径，就走「最大化 + 置顶」——
/// 那条路**从不调用 setFullScreen**，天然没有分支风险
/// （现在**中度**提醒走的正是这条）。
class WindowPresenter {
  WindowPresenter._();

  static final WindowPresenter instance = WindowPresenter._();

  /// 当前平台能不能「抢屏」。
  ///
  /// ⚠️ 这里的 `true` 指的是**桌面平台**（有 `window_manager` 可用）——
  /// 类里凡是调 `windowManager.xxx` 的分支都靠它把关。
  /// Android **不在这条路上**：它有自己的 [_engageAndroid]，
  /// 在 [engage] 里最先分流走掉，根本不会碰到 `window_manager`。
  static bool get isSupported =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  bool _savedMaximized = false;
  bool _savedAlwaysOnTop = false;
  bool _engaged = false;

  /// 接管前窗口是不是可见的。
  ///
  /// 缩在托盘里计时的时候窗口是「隐藏」的 —— 提醒结束后它应该**回到托盘**，
  /// 而不是赖在屏幕中间。见 [release] 最后那一段。
  bool _wasVisible = true;

  /// 本次接管用的是哪种模式（[release] 靠它决定怎么还原）
  TakeoverMode _mode = TakeoverMode.fullScreen;

  /// 当前是否正处于「接管屏幕」状态
  bool get isEngaged => _engaged;

  /// 当前接管用的模式（没接管时是上一次用的那个）
  TakeoverMode get engagedMode => _mode;

  /// 把窗口变成置顶遮罩（桌面）/ 进入沉浸式全屏（Android）。
  ///
  /// [mode] 决定盖住整块屏幕（含任务栏）还是只盖住工作区；
  /// 调用方按强度取值（`TakeoverMode.forStrength`）。
  /// 幂等：已经在接管状态时再调用直接返回。
  Future<void> engage({required TakeoverMode mode}) async {
    // Android 先分流 —— 它不碰 window_manager，也不需要记忆窗口状态
    if (Platform.isAndroid) {
      await _engageAndroid();
      return;
    }

    if (!isSupported || _engaged) return;

    // 先立旗子：即使下面某一步抛异常，[release] 也会老老实实去还原
    _engaged = true;
    _mode = mode;

    try {
      // 最小化状态下直接全屏 / 最大化，会得到一个「看不见的窗口」，先恢复出来
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }

      _savedMaximized = await windowManager.isMaximized();
      _savedAlwaysOnTop = await windowManager.isAlwaysOnTop();
      // 记下这会儿窗口是露着的还是缩在托盘里 —— release 时按原样还回去
      _wasVisible = await windowManager.isVisible();

      // 先置顶：无论全屏还是最大化，不置顶的话照样会被别的置顶窗口盖住
      await windowManager.setAlwaysOnTop(true);

      switch (mode) {
        case TakeoverMode.fullScreen:
          // ⚠️ 必须先进「非最大化」状态，见类注释里的第 2 条。
          if (_savedMaximized) {
            await windowManager.unmaximize();
          }
          await windowManager.setFullScreen(true);

        case TakeoverMode.maximize:
          // 这条路不碰 setFullScreen，所以也不用 unmaximize ——
          // 少动一次窗口，就少一次出岔子的机会
          await windowManager.maximize();
      }

      await windowManager.show();
      await windowManager.focus();

      // ⚠️ 这一步不能省。
      //
      // 全屏 / 最大化只是把**窗口**撑大；Flutter 引擎要等下一个 resize
      // 事件到达，才会按新尺寸重新布局。如果紧接着就把提醒遮罩画出来，
      // 遮罩会按**旧的窗口尺寸**铺开，四周露出窗口底色 —— 用户看到的就是
      // 一圈「大黑边」。等引擎把重排做完再返回，遮罩才能严丝合缝铺满。
      await _settleLayout();
    } catch (e, s) {
      // 窗口没抢成也要继续弹提醒本身（至少 App 内能看到）
      eyeLog('进入全屏提醒失败：$e\n$s');
    }
  }

  /// 把窗口还回原来的样子，并把焦点交还给用户。
  ///
  /// 幂等：没接管过就直接返回。
  ///
  /// 每一步单独兜异常 —— 前一步失败绝不能连累后一步。尤其是
  /// **「取消置顶」漏了的话，窗口会一直压在所有软件上面**，
  /// 用户什么都点不了。
  Future<void> release() async {
    if (!_engaged) return;
    _engaged = false;

    // Android：跟 engage 对称，这里把系统栏还回去、关掉屏幕常亮
    if (Platform.isAndroid) {
      await _releaseAndroid();
      return;
    }

    // 记下本次用的是哪条路，再复位默认值（下一次 engage 会重新设置）
    final mode = _mode;

    switch (mode) {
      case TakeoverMode.fullScreen:
        // 只调插件自己的接口，不要手动 setBounds —— 见类注释第 1 条
        await _attempt('退出全屏', () => windowManager.setFullScreen(false));
        await _attempt(
          '取消置顶',
          () => windowManager.setAlwaysOnTop(_savedAlwaysOnTop),
        );
        if (_savedMaximized) {
          await _attempt('恢复最大化', () => windowManager.maximize());
        }

      case TakeoverMode.maximize:
        await _attempt(
          '取消置顶',
          () => windowManager.setAlwaysOnTop(_savedAlwaysOnTop),
        );
        // 原来不是最大化 → 取消最大化，回到进入前的普通窗口尺寸
        // （插件的 Unmaximize 走的是系统 SC_RESTORE，会还原到最大化前的样子）
        if (!_savedMaximized) {
          await _attempt('取消最大化', () => windowManager.unmaximize());
        }
    }

    // 退出全屏 / 取消最大化同样是异步生效的，等引擎按新尺寸重排完再交还
    // 控制权。不等的话主界面会先按大尺寸排一次版 —— 那一瞬间窄约束下的
    // 信息胶囊（_Pill）装不下，会刷一片 overflow 报错。
    await _settleLayout();

    if (!_wasVisible) {
      // 提醒之前就缩在托盘里 → 还回托盘去，别在用户屏幕上多留一个窗口。
      // 这也是「关窗口缩到托盘」之后最常见的情形：平时根本不开着主界面。
      await _attempt('收回托盘', () => windowManager.hide());
      return;
    }

    // 把焦点还回去，尽量别打断用户手头的事
    await _attempt('归还焦点', () => windowManager.blur());
  }

  // ══════════════════════════════════════════════════════════
  // Android：沉浸式全屏 + 屏幕常亮
  // ══════════════════════════════════════════════════════════

  /// Android 的「接管屏幕」
  ///
  /// 手机上压根没有「窗口」这回事，也就不存在最大化 / 全屏 / 置顶 ——
  /// 但「提醒要盖住用户正在用的东西」这个目标一样成立，而且更好达成：
  /// 只要提醒界面在，它天然就是全屏的，不用跟别的窗口抢层级。
  ///
  /// 所以这里只做两件桌面端不需要的事：
  ///
  /// 1. **藏掉状态栏和导航栏**（沉浸式）—— 不然提醒只在「屏幕中间那一块」
  ///    铺开，上下留着系统栏，看着像个小弹窗，压迫感全无。
  ///    用 `immersiveSticky` 而不是 `immersive`：重度提醒期间用户一碰屏幕
  ///    系统栏就会冒出来，`sticky` 会让它几秒后自己再收回去。
  /// 2. **让屏幕保持常亮** —— 用户盯着提醒看、没碰手机，系统到点会自己息屏；
  ///    屏幕一灭 `ScreenStateService` 就判成「用户离开了」，计时暂停，
  ///    界面上还会跳出「屏幕已关闭 · 计时暂停」的提示，观感很怪。
  ///
  /// ⚠️ 至于「App 在后台时怎么把界面顶上来」，**不归这里管**。
  /// Android 不允许后台应用直接 `startActivity`（Android 10 起的后台启动
  /// 限制，而且拦下来是不报错的），唯一被系统允许的正门是
  /// 「高优先级通知 + 全屏 Intent」，见
  /// `NotificationService.show(fullScreen: true)`。
  Future<void> _engageAndroid() async {
    _engaged = true;
    // 手机上不存在「两种力度」，统一记成全屏 —— 让日志和状态与桌面端对齐
    _mode = TakeoverMode.fullScreen;

    await _attempt(
      '隐藏系统栏',
      () => SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
    await _attempt('开启屏幕常亮', () => AndroidPlatform.setKeepScreenOn(true));
  }

  /// Android 的「还回屏幕」—— 与 [_engageAndroid] 严格对称。
  ///
  /// 两步顺序不能反：先把系统栏还回来，用户才有地方点返回 / 回桌面；
  /// 屏幕常亮必须关掉，**只开不关会一直吃电**，而且用户完全查不到是谁干的。
  ///
  /// 每一步单独兜异常，跟桌面端 [release] 是同一个道理：
  /// 前一步失败绝不能连累后一步。
  Future<void> _releaseAndroid() async {
    await _attempt(
      '还原系统栏',
      () => SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      ),
    );
    await _attempt('关闭屏幕常亮', () => AndroidPlatform.setKeepScreenOn(false));
  }

  /// 等窗口尺寸变化真正传到 Flutter 引擎、并完成重排。
  ///
  /// 用「延迟 + 等帧」组合而不是裸 sleep：帧画完就立刻返回，不用白等。
  /// 每轮都带超时兜底 —— 万一某帧因为别的原因一直不来，也不能把提醒
  /// 流程卡死在这里。
  static Future<void> _settleLayout() async {
    for (int i = 0; i < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 250),
          onTimeout: () {},
        );
      } catch (_) {
        // 等帧失败不算错，继续下一轮
      }
    }
  }

  /// 跑一个窗口操作，失败只记日志不往外抛
  static Future<void> _attempt(
    String what,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (e, s) {
      eyeLog('$what 失败：$e\n$s');
    }
  }
}
