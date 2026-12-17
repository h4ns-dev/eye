import 'dart:io';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/eye_log.dart';

/// 开机自启动 —— 设置页里那枚开关背后真正干活的人
///
/// ## 它把「自启」写在哪里
///
/// Windows 上落在**注册表**：
/// ```
/// HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run
///     eye眼 = D:\...\eye.exe
/// ```
/// 这是 `launch_at_startup` 的实现（纯 Dart 调 Win32 API，不走命令行，
/// 所以不会被安全策略拦）。
///
/// **用户能自己看见、自己改**：任务管理器 →「启动应用」里就有这一条
/// （Windows 把 Run 项和「启动」文件夹里的快捷方式列在同一张表里）。
/// 关掉它也只是改注册表里同一个键，不会有什么「删不掉的暗桩」。
///
/// ## 和「启动」文件夹那套的区别（2026-09-15 换的）
///
/// 之前是用脚本把快捷方式塞进「开始菜单 → 程序 → 启动」文件夹。
/// 那套没法在 App 里开关 —— 用 Dart 写 `.lnk` 文件得走 COM，成本太高。
/// 换成注册表以后，设置页里就能直接给用户一枚开关。
/// 换的过程中那条 `Startup\eye眼.lnk` 已经删掉，避免开机启动两份。
///
/// ## 开机自启 ≠ 自动开始计时
///
/// 按 FR-00，程序起来后仍然停在**启动确认页**，用户不点「开始」就不计时。
/// 自启只是省掉「去找图标双击」这一步。
class AutoStartService {
  AutoStartService._();

  static final AutoStartService instance = AutoStartService._();

  /// 注册表里的项名，也是任务管理器「启动应用」里显示的名字
  static const String appName = 'eye眼';

  /// 目前只在 Windows 上接了。macOS / Linux 的实现方式完全不同，暂不做。
  static bool get isSupported => Platform.isWindows;

  bool _ready = false;

  bool get isReady => _ready;

  /// App 启动时调一次。
  ///
  /// [appPath] 默认取当前跑着的 exe 路径 —— 也就是说，
  /// **从 Release 版里打开开关，自启指向的就是 Release 版**，
  /// 不会莫名其妙指向开发用的 Debug 版。
  Future<void> init() async {
    if (!isSupported || _ready) return;
    try {
      launchAtStartup.setup(
        appName: appName,
        appPath: Platform.resolvedExecutable,
      );
      _ready = true;
    } catch (e, s) {
      eyeLog('开机自启初始化失败：$e\n$s');
      _ready = false;
    }
  }

  /// 现在是否已经开着开机自启。
  ///
  /// 直接问系统（读注册表 + 看有没有被任务管理器禁用），**不缓存** ——
  /// 用户可能在任务管理器里改过，缓存了就会跟界面显示对不上。
  Future<bool> isEnabled() async {
    if (!_ready) await init();
    if (!_ready) return false;
    try {
      return await launchAtStartup.isEnabled();
    } catch (e, s) {
      eyeLog('读取开机自启状态失败：$e\n$s');
      return false;
    }
  }

  /// 开 / 关开机自启，返回是否改成功
  Future<bool> setEnabled(bool value) async {
    if (!_ready) await init();
    if (!_ready) return false;
    try {
      if (value) {
        await launchAtStartup.enable();
      } else {
        await launchAtStartup.disable();
      }
      return true;
    } catch (e, s) {
      eyeLog('设置开机自启失败：$e\n$s');
      return false;
    }
  }

  // ── 一次性迁移（2026-09-15 换实现时留下的）────────────────

  static const String _kMigratedKey = 'autostart_migrated_to_registry';

  /// 把老办法（启动文件夹快捷方式）换成新办法（注册表项）时的一次性收尾。
  ///
  /// 老办法是在「开始菜单 → 程序 → 启动」里放一条 `.lnk`，App 管不了它，
  /// 所以设置页没法给开关。换成注册表以后那条 `.lnk` 已经删掉，
  /// 但用户之前是**开着**自启的 —— 直接删掉等于把他的设置悄悄关了。
  ///
  /// 所以第一次跑新版时，如果注册表那边还没开，就照旧打开一次，
  /// 然后记个标记。有标记之后完全由设置页那枚开关说了算，
  /// 用户哪天在任务管理器里禁用了，也不会被这里重新打开。
  Future<void> migrateOnce() async {
    if (!isSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_kMigratedKey) == true) return;

      if (!await isEnabled()) {
        await setEnabled(true);
      }
      await prefs.setBool(_kMigratedKey, true);
    } catch (e, s) {
      eyeLog('开机自启迁移失败：$e\n$s');
    }
  }
}
