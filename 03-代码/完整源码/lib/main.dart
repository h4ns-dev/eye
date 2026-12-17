import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'services/app_runtime.dart';
import 'services/auto_start_service.dart';
import 'services/escape_quota_service.dart';
import 'services/notification_service.dart';
import 'services/screen_state_service.dart';
import 'services/settings_controller.dart';
import 'services/settings_service.dart';
import 'services/tray_service.dart';
import 'services/window_lifecycle.dart';
import 'services/window_presenter.dart';

/// eye眼 —— 基于亮屏时长的护眼强制休息提醒
///
/// 启动顺序：
///   1. 初始化 Flutter 绑定（读设置要走平台通道，必须先初始化）
///   2. 打开桌面能力：
///      - **窗口接管** —— 中 / 重度提醒要能把窗口铺满屏幕并置顶
///      - **系统通知** —— 轻度提醒走 Windows 通知中心
///      - **系统托盘** —— 关掉窗口后照样在后台计时，右键托盘能退出
///      - **开机自启** —— 设置页那枚开关
///   3. 从本地读出上次保存的设置与今日应急额度
///   4. 交给 [SettingsController] 托管，启动 App
///
/// 注意：计时器**不会**在这里启动。按 FR-00，每次冷启动都停在
/// 启动确认页，等用户点了「开始」才计时。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // window_manager 只在桌面平台注册，Android 上调会抛 MissingPluginException
  if (WindowPresenter.isSupported) {
    await windowManager.ensureInitialized();
  }

  // 内部已自行判断平台并对失败做了兜底，不会阻塞启动
  await NotificationService.instance.init();

  // 息屏检测（阶段 4）：接上平台电源通知，把「屏幕灭 / 亮」变成
  // Dart 事件。计时基准是亮屏时长，全靠它。
  // ⚠️ 必须早于 runApp —— 它要先挂好监听，再和平台同步一次当前状态；
  // 晚挂的话这段时间真的关过屏就漏掉了。
  await ScreenStateService.instance.init();

  // 把今天已经用掉的应急额度读回来（跨天会自动清零）
  await EscapeQuotaService.instance.init();

  final service = SettingsService();
  final loaded = await service.load();
  final settings = SettingsController(service, initial: loaded);

  if (WindowPresenter.isSupported) {
    // 托盘图标 + 右键菜单。菜单里的三个动作都指向 [AppRuntime]，
    // 它是唯一能在 Widget 树之外干活的地方（托盘回调里没有 BuildContext）
    await TrayService.instance.init(
      onOpenWindow: AppRuntime.openWindow,
      onOpenSettings: AppRuntime.openSettings,
      onQuit: AppRuntime.quit,
    );

    // 接管「点 ×」：默认缩到托盘，提醒进行中则直接忽略（见 WindowLifecycle）
    await WindowLifecycle.instance.init(settings);

    // 开机自启：只是把 setup 装好，真正改注册表要等用户动设置页那枚开关
    await AutoStartService.instance.init();

    // 把「启动文件夹快捷方式」那套老实现收尾掉（只跑一次，见方法注释）
    await AutoStartService.instance.migrateOnce();
  }

  runApp(EyeApp(settings: settings));
}
