import 'dart:io';

import 'package:tray_manager/tray_manager.dart';
import '../utils/eye_log.dart';

/// 系统托盘 —— 任务栏右下角那个小眼睛
///
/// ## 为什么需要它
///
/// 加了「关窗口不退出、缩到托盘继续计时」以后，软件会长时间待在后台。
/// 一个看不见的常驻程序必须给用户留一个**看得见、点得到**的出口，
/// 否则就变成「关不掉的东西」了。托盘就是那个出口：
///
/// ```
/// 左键单击      → 把主窗口叫回来
/// 右键单击      → 弹出菜单
///                  · 打开 eye眼
///                  · 更改设置
///                  · ─────────
///                  · 退出 eye眼
/// ```
///
/// 跟微信 / QQ 一个路子，用户不用学。
///
/// ## 图标为什么必须放成「资源文件」
///
/// [TrayManager.setIcon] 收到的**不是文件绝对路径**，而是一个相对
/// Flutter 资源目录的路径 —— 插件内部会自己拼成
/// `<exe 所在目录>/data/flutter_assets/<你传的路径>`。
/// 所以图标得先声明在 `pubspec.yaml` 的 `assets:` 里
/// （见 `assets/tray_icon.ico`），传 `'assets/tray_icon.ico'` 就行。
///
/// ⚠️ Windows 端的托盘只认 `.ico`，传 `.png` 会得到一个空白图标。
class TrayService with TrayListener {
  TrayService._();

  static final TrayService instance = TrayService._();

  /// 目前只有 Windows 端接了托盘。
  /// Android 没有「托盘」这个概念 —— 它那边靠「前台服务 + 常驻通知」保证进程
  /// 不被系统回收，而且用户不需要一个托盘入口（见 docs 09）；
  /// macOS / Linux 虽然 tray_manager 也支持，但需要另一份 .png 图标，暂不做。
  static bool get isSupported => Platform.isWindows;

  // 菜单项的 key，和下面的回调一一对应
  static const String _keyOpen = 'open';
  static const String _keySettings = 'settings';
  static const String _keyQuit = 'quit';

  bool _ready = false;

  /// 托盘图标是否已经挂上去
  bool get isReady => _ready;

  /// 菜单「打开 eye眼」/ 左键单击托盘图标
  Future<void> Function()? onOpenWindow;

  /// 菜单「更改设置」
  Future<void> Function()? onOpenSettings;

  /// 菜单「退出 eye眼」
  Future<void> Function()? onQuit;

  /// 挂上托盘图标并装好菜单。
  ///
  /// 重复调用无副作用。**失败绝不抛异常** —— 托盘挂不上顶多是少一个入口，
  /// 不该连累 App 启动。
  Future<void> init({
    Future<void> Function()? onOpenWindow,
    Future<void> Function()? onOpenSettings,
    Future<void> Function()? onQuit,
  }) async {
    this.onOpenWindow = onOpenWindow ?? this.onOpenWindow;
    this.onOpenSettings = onOpenSettings ?? this.onOpenSettings;
    this.onQuit = onQuit ?? this.onQuit;

    if (!isSupported || _ready) return;

    try {
      trayManager.addListener(this);

      await trayManager.setIcon('assets/tray_icon.ico');
      await trayManager.setToolTip('eye眼 · 护眼提醒（双击这里的图标可以回到主界面）');

      await trayManager.setContextMenu(
        Menu(
          items: <MenuItem>[
            MenuItem(key: _keyOpen, label: '打开 eye眼'),
            MenuItem(key: _keySettings, label: '更改设置'),
            MenuItem.separator(),
            MenuItem(key: _keyQuit, label: '退出 eye眼'),
          ],
        ),
      );

      _ready = true;
    } catch (e, s) {
      eyeLog('托盘图标初始化失败：$e\n$s');
      _ready = false;
    }
  }

  /// 左键单击托盘图标 → 把主窗口叫回来
  @override
  void onTrayIconMouseDown() {
    onOpenWindow?.call();
  }

  /// 右键单击托盘图标 → 弹出菜单
  ///
  /// 菜单内容在 [init] 里设过一次就够了，这里只负责把它弹出来。
  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case _keyOpen:
        onOpenWindow?.call();
      case _keySettings:
        onOpenSettings?.call();
      case _keyQuit:
        onQuit?.call();
    }
  }

  /// 退出前把图标摘掉。
  ///
  /// **不能省这一步**：托盘图标是注册给系统的，进程直接退掉的话，
  /// 那个图标会变成一具「尸体」赖在托盘里，除非鼠标扫过去才消失。
  Future<void> destroy() async {
    if (!isSupported || !_ready) return;
    try {
      trayManager.removeListener(this);
      await trayManager.destroy();
    } catch (e, s) {
      eyeLog('移除托盘图标失败：$e\n$s');
    }
    _ready = false;
  }
}
