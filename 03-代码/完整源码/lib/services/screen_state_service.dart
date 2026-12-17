import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../utils/eye_log.dart';

/// 显示器当前是亮着还是灭着
enum ScreenState {
  /// 亮着（含「变暗」—— 屏幕还在显示内容，人看得见）
  on,

  /// 黑掉了
  off;

  static ScreenState parse(Object? raw) =>
      raw == 'off' ? ScreenState.off : ScreenState.on;
}

/// eye眼 · 屏幕状态服务（阶段 4 / 阶段 6）
///
/// 这个类只干一件事：**把平台的「屏幕灭了 / 亮了」转成 Dart 事件**。
/// 至于亮度多久要清零、60 秒宽限期怎么算，全在 `TimerController` 里，
/// 这边一个字节的计时逻辑都没有。
///
/// ## 信号从哪来 —— 两个平台，同一条通道
///
/// | 平台 | 原生实现 | 通道名 |
/// |---|---|---|
/// | Windows | `windows/runner/flutter_window.cpp` 注册 `GUID_CONSOLE_DISPLAY_STATE` 电源通知 | `eye/screen_state` |
/// | Android | `android/.../ScreenStateBridge.kt` 动态注册 `ACTION_SCREEN_ON/OFF` 广播 | `eye/screen_state` |
///
/// **通道名、方法名（`getScreenState` / `screenStateChanged`）、参数
/// （`"on"` / `"off"`）两边完全一致**，所以这个文件不需要知道自己跑在哪儿 ——
/// 以后再有新平台，照着这份协议实现一遍就行。
///
/// ## 两边各自收得到什么
///
/// Windows 侧覆盖：
///
/// | 场景 | 收得到吗 |
/// |---|---|
/// | 电源计划到点自动关显示器 | ✅ |
/// | 手动待机（开始菜单 → 睡眠） | ✅ |
/// | 系统休眠 / 睡眠（睡前会关屏） | ✅ |
/// | 笔记本合盖进睡眠 | ✅ |
/// | **按显示器上那颗物理电源键** | ❌ 显示器直接断电，系统不知道 |
/// | 锁屏但屏幕没黑（没设超时） | ❌ 按需求，屏幕亮着就算在计时 |
///
/// Android 侧覆盖：
///
/// | 场景 | 收得到吗 |
/// |---|---|
/// | 用户按电源键息屏 | ✅ |
/// | 系统自动息屏（超时） | ✅ |
/// | 锁屏后息屏 | ✅ |
/// | **「屏幕变暗」但还没灭** | ❌ 按需求，亮着就算在计时（D4）|
/// | App 进程被系统回收之后再息屏 | ❌ 进程都没了，计时本来就该重来 |
///
/// 拿不到的那几种是任何软件都拿不到的，不折腾。真发生了，还有
/// `TimerController` 的「墙钟跳变 + 熄屏看门狗」两条兜底。
class ScreenStateService extends ChangeNotifier {
  ScreenStateService._();

  /// 全局单例 —— 它只是个信号中转站，不需要跟着 Widget 树走
  static final ScreenStateService instance = ScreenStateService._();

  /// 与 `windows/runner/flutter_window.cpp` 里的 `kChannelName` 必须一致
  static const MethodChannel _channel = MethodChannel('eye/screen_state');

  ScreenState _state = ScreenState.on;
  ScreenState get state => _state;

  /// 屏幕是不是亮着。
  ///
  /// 没接原生信号的平台（或原生接口缺失时）恒为 `true`，
  /// 等于「息屏检测没启用」，计时行为退化成只看 App 有没有开着。
  bool get isOn => _state == ScreenState.on;

  bool _initialized = false;

  /// 是否真的接上了平台信号。
  ///
  /// Windows 与 Android 上正常是 `true`；接口缺失（比如原生还没编进来）
  /// 会退化成 `false`，此时 [isOn] 永远是 `true`。
  bool _supported = false;
  bool get isSupported => _supported;

  /// 挂上监听并同步一次当前状态。
  ///
  /// **顺序不能反**：先 setMethodCallHandler，再问平台。
  /// 反过来的话，两次操作之间真的关了一次屏就漏掉了。
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    // 目前只有 Windows 和 Android 接了这条原生信号。
    // 别的平台静默跳过，[_supported] 保持 false。
    if (!Platform.isWindows && !Platform.isAndroid) return;

    _channel.setMethodCallHandler(_onPlatformCall);

    try {
      final raw = await _channel.invokeMethod<Object?>('getScreenState');
      _supported = true;
      _apply(ScreenState.parse(raw), source: '启动同步');
    } on MissingPluginException {
      // 原生侧没这个通道 —— 多半是平台代码没编进去，降级处理就好
      eyeLog('屏幕状态通道不可用，息屏检测已关闭');
    } on PlatformException catch (e) {
      eyeLog('读取屏幕状态失败：$e');
    }
  }

  Future<void> _onPlatformCall(MethodCall call) async {
    if (call.method != 'screenStateChanged') return;
    _apply(ScreenState.parse(call.arguments), source: '平台通知');
  }

  void _apply(ScreenState next, {required String source}) {
    if (next == _state) return;
    _state = next;
    eyeLog(
      '屏幕${next == ScreenState.on ? '亮起' : '熄灭'}（$source）',
    );
    notifyListeners();
  }

  /// 手动置位 —— 给「自检脚本 / 以后写测试」用，正常流程用不到。
  @visibleForTesting
  void overrideState(ScreenState next) => _apply(next, source: '手动覆盖');
}
