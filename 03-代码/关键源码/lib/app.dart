import 'dart:async';

import 'package:flutter/material.dart';

import 'pages/home_page.dart';
import 'pages/settings_page.dart';
import 'pages/start_page.dart';
import 'services/app_runtime.dart';
import 'services/foreground_service.dart';
import 'services/screen_state_service.dart';
import 'services/settings_controller.dart';
import 'services/timer_controller.dart';
import 'theme/app_theme.dart';

/// 应用根组件
///
/// 职责有三：
///   1. 按 [SettingsController] 决定亮色 / 暗色主题
///   2. 按字体缩放比例全局缩放文字（[TextScaler]）
///   3. 按计时阶段决定显示启动页还是主界面 —— 于是「停用 = 回到启动页」
///      这件事天然成立，不需要手工管理导航栈
class EyeApp extends StatefulWidget {
  const EyeApp({super.key, required this.settings});

  final SettingsController settings;

  @override
  State<EyeApp> createState() => _EyeAppState();
}

class _EyeAppState extends State<EyeApp> with WidgetsBindingObserver {
  late final TimerController _timer;

  /// 设置页是不是已经推出来了。
  /// 托盘菜单可以被连点，没这个标记会推出好几层一样的页面。
  bool _settingsOpen = false;

  @override
  void initState() {
    super.initState();
    // 监听前台 / 后台切换 —— Android 上「App 在后台时到点了，得先想办法
    // 把界面弄回前台」这套流程全靠它，见 AppRuntime.waitForForeground
    WidgetsBinding.instance.addObserver(this);

    _timer = TimerController(
      targetMinutes: widget.settings.settings.durationMinutes,
    );

    // ── 阶段 4：把平台送来的「屏幕灭了 / 亮了」转给计时器 ──
    //
    // 计时的基准是**亮屏时长**，所以这件事必须接上；不接的话息屏
    // 期间照样在算，软件就退化成「电脑开了多久」了。
    ScreenStateService.instance.addListener(_onScreenStateChanged);

    // 极少数情况：App 起来的那一刻屏幕就是灭的
    // （比如「唤醒后自启」），这时通知早就发过去了，得自己补上
    if (!ScreenStateService.instance.isOn) {
      _timer.onScreenOff();
    }

    // 托盘菜单的「更改设置」不在 Widget 树里，拿不到 context ——
    // 只能把「怎么推这个页面」交出去，让它有事时回来找我们
    AppRuntime.bindOpenSettings(_openSettings);

    // ── Android：通知栏那条常驻的「还剩 XX:XX」──
    //
    // 计时器和设置都听：计时每秒会响一次，但真正的过滤在
    // ForegroundService.sync 里做（内容没变就不推），这里不用操心频率。
    // 听设置是因为「改时长」「开关免打扰」都会立刻改变通知该显示什么。
    _timer.addListener(_syncForegroundStatus);
    widget.settings.addListener(_syncForegroundStatus);
    // 冷启动先同步一次：万一有上一轮进程留下的常驻通知，这一次会把它收掉
    _syncForegroundStatus();
  }

  /// App 在前台还是后台。
  ///
  /// Android 上这件事必须知道：用户正在刷别的软件时到点了，提醒得先用
  /// 「全屏 Intent 通知」把界面拉回来，而「拉回来没有」就是靠这里判断的。
  /// 详见 [AppRuntime.waitForForeground]。
  ///
  /// `inactive` 不算前台 —— 那一刻窗口已经没焦点（下拉通知栏、来电、
  /// 分屏切换都会这样），而且它紧接着要么回 `resumed`、要么去 `paused`。
  /// 统一按「不是 resumed 就当后台」处理，宁可多发一次通知
  /// （通知用固定 ID，重复发是覆盖，不会堆积），也不要漏掉一次提醒。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppRuntime.foreground.value = state == AppLifecycleState.resumed;
  }

  void _onScreenStateChanged() {
    if (ScreenStateService.instance.isOn) {
      _timer.onScreenOn();
    } else {
      _timer.onScreenOff();
    }
  }

  /// 把「此刻通知栏该显示什么」推给 Android 的前台服务。
  ///
  /// 桌面端 [ForegroundService.isSupported] 为 false，这里第一行就返回 ——
  /// 平台分支只存在这一个地方，不会往业务代码里扩散。
  ///
  /// 「该不该真的推」由 [ForegroundService.sync] 自己按内容判断，
  /// 所以这里可以放心地挂在每秒 tick 上。
  void _syncForegroundStatus() {
    if (!ForegroundService.isSupported) return;
    unawaited(
      ForegroundService.instance.sync(
        ForegroundStatus.from(timer: _timer, settings: widget.settings),
      ),
    );
  }

  /// 供托盘菜单调用：推出设置页
  Future<void> _openSettings() async {
    final navigator = AppRuntime.navigatorKey.currentState;
    if (navigator == null || _settingsOpen) return;

    _settingsOpen = true;
    try {
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsPage(
            timer: _timer,
            settings: widget.settings,
          ),
        ),
      );
    } finally {
      _settingsOpen = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ScreenStateService.instance.removeListener(_onScreenStateChanged);
    _timer.removeListener(_syncForegroundStatus);
    widget.settings.removeListener(_syncForegroundStatus);
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final s = widget.settings.settings;

        return MaterialApp(
          title: 'eye眼',
          debugShowCheckedModeBanner: false,
          navigatorKey: AppRuntime.navigatorKey,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode:
              widget.settings.isDarkNow ? ThemeMode.dark : ThemeMode.light,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(
                textScaler: TextScaler.linear(s.fontScale),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: _TimerHost(timer: _timer, settings: widget.settings),
        );
      },
    );
  }
}

/// 在「启动确认页」和「主界面」之间切换。
///
/// 刻意只在 **待启动 ↔ 计时中** 这个边界重建，
/// 不去理会每秒一次的计时跳动 —— 否则整个页面会被无意义地重建。
class _TimerHost extends StatefulWidget {
  const _TimerHost({required this.timer, required this.settings});

  final TimerController timer;
  final SettingsController settings;

  @override
  State<_TimerHost> createState() => _TimerHostState();
}

class _TimerHostState extends State<_TimerHost> {
  late bool _lastIdle;

  @override
  void initState() {
    super.initState();
    _lastIdle = widget.timer.isIdle;
    widget.timer.addListener(_onTimerChanged);
  }

  @override
  void dispose() {
    widget.timer.removeListener(_onTimerChanged);
    super.dispose();
  }

  void _onTimerChanged() {
    final idle = widget.timer.isIdle;
    if (idle == _lastIdle) return;
    _lastIdle = idle;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.timer.isIdle) {
      return StartPage(timer: widget.timer, settings: widget.settings);
    }
    return HomePage(timer: widget.timer, settings: widget.settings);
  }
}
