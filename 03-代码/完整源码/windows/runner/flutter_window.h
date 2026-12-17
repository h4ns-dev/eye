#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // 把「显示器亮 / 灭」推给 Dart 层（见 lib/services/screen_state_service.dart）。
  //
  // |state| 只取 "on" / "off"。状态没变化时直接返回 —— 电源通知在
  // 某些场景下会连发好几次，没必要来回打扰 Dart。
  void SendScreenState(const char* state);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // ── 阶段 4 · 息屏检测 ──────────────────────────────────────
  //
  // 计时基准是「亮屏时长」，所以必须知道屏幕什么时候灭、什么时候亮。
  // 原生这头只负责**把信号采下来送出去**，怎么用由 Dart 决定。
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      screen_channel_;

  // RegisterPowerSettingNotification 返回的通知句柄（显示器开关状态）。
  HDEVNOTIFY display_state_notify_ = nullptr;

  // 原生侧自己记一份当前状态。Dart 启动时会来「同步」一次 ——
  // 因为从注册通知到 Dart 就绪之间，可能已经有事件发生过了。
  bool screen_on_ = true;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
