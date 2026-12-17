import 'dart:io' show Platform, stderr;

import 'package:flutter/foundation.dart';

/// 是否把日志**镜像到 stderr**。
///
/// 由环境变量 `EYE_LOG=1` 打开 —— `D:\dev\verify_screen_off.py`
/// 启动 App 时会带上它。平时是关着的。
///
/// ## 为什么要这么绕
///
/// 本机 `flutter test` 跑不起来（flutter_tester 的 WebSocket 问题，
/// 见 `docs/06-代码结构说明.md` 第八节 ③），所以这个项目**唯一的自动化
/// 验证手段**就是让脚本用管道启动 `eye.exe`、读它的输出来判断行为对不对。
///
/// 而 `debugPrint` 走的是 stdout —— **Dart 的 stdout 连到管道时是块缓冲**，
/// 几行零散的日志凑不满 4KB 就压在进程里不出来，脚本读了个空，
/// 明明功能是好的却验不出来（2026-09-16 真的被这个坑了一次）。
/// Dart 的 [stderr] 是**无缓冲**的，所以验证时改走它。
///
/// ## 为什么平时要关着
///
/// GUI 子系统程序正常运行时压根没有控制台，stdout / stderr 的句柄未必有效；
/// 而且启动脚本那边一旦退出、管道读端关掉，往里写就是往一个死管道写。
/// 这事**不该影响主程序**，所以干脆默认不写，只在验证时开。
final bool _mirrorToStderr = () {
  try {
    return Platform.environment['EYE_LOG'] == '1';
  } catch (_) {
    return false;
  }
}();

/// eye眼统一的日志出口
///
/// ```dart
/// eyeLog('屏幕熄灭，计时暂停');
/// ```
///
/// ⚠️ 消息里**不要再手写 `[eye眼]` 前缀**，这个函数会加。
void eyeLog(String message) {
  final line = '[eye眼] $message';

  // IDE / flutter run 里看得见（自带节流，不怕刷屏）
  debugPrint(line);

  if (!_mirrorToStderr) return;

  try {
    stderr.writeln(line);
  } catch (_) {
    // 对面读端可能已经关了 —— 日志绝不该影响主流程
  }
}
