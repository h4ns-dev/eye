package com.eyeeye.eye

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * eye眼 · Android 端入口
 *
 * 跟 Windows 侧 `windows/runner/` 的角色一样：**只做接线，不放业务逻辑**。
 * 计时的全部规则仍然在 Dart 侧的 `TimerController` 里，这边负责：
 *
 * | 桥 | 通道 | 干什么 | 对应的 Windows 实现 |
 * |---|---|---|---|
 * | [ScreenStateBridge] | `eye/screen_state` | 屏幕亮灭广播 | `flutter_window.cpp` 的电源通知 |
 * | [NotificationBridge] | `eye/notifications` | 系统通知 / 全屏 Intent | `local_notifier` |
 * | [ForegroundBridge] | `eye/foreground` | 通知栏常驻状态（前台服务） | 无对应物（桌面端窗口一直在） |
 * | [AndroidBridge] | `eye/android` | 权限查询、系统设置跳转、屏幕常亮 | `window_manager` + `tray_manager` |
 *
 * 四个桥都是 `object` 单例：屏幕旋转、Activity 重建时 `configureFlutterEngine`
 * 会再调一次，桥内部自己处理「换掉旧 channel、复用旧接收器」。
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // 亮灭屏广播挂的是 applicationContext —— 只要进程活着就一直有效，
        // 详见 ScreenStateBridge 的类注释
        ScreenStateBridge.attach(messenger, applicationContext)

        // 通知也用 applicationContext：App 在后台时发通知的正是它
        NotificationBridge.attach(messenger, applicationContext)

        // 常驻通知同理：App 在后台时「更新那条通知」的调用正是从这儿来的
        ForegroundBridge.attach(messenger, applicationContext)

        // 权限与系统跳转需要 Activity（requestPermissions、window flags）
        AndroidBridge.attach(messenger, this)
    }
}
