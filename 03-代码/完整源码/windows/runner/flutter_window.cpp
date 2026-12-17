// 电源通知用的 PBT_POWERSETTINGCHANGE 要求 _WIN32_WINNT >= Win7(0x0601)。
// 现代 Windows SDK 的 windows.h 默认就给 Win10，这里显式钉一遍兜底，
// 免得哪天换工具链被带偏。注意必须在第一个 windows.h 之前定义。
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0601
#endif

#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

// ── 阶段 4 · 息屏检测 ──────────────────────────────────────────
//
// 计时基准是「亮屏时长」，所以原生层要回答一个问题：
// **屏幕现在是亮的还是灭的？**
//
// Windows 上拿这个信号有两条路，我们两条都用上：
//
//   ① `GUID_CONSOLE_DISPLAY_STATE` 电源通知（主路）
//      显示器开 / 关 / 变暗状态变化时会发 WM_POWERBROADCAST。
//      覆盖：电源计划到点自动关屏、手动待机、睡眠前系统关屏。
//
//   ② WM_POWERBROADCAST 的 PBT_APMSUSPEND / PBT_APMRESUME*（副路）
//      不需要注册、所有顶层窗口都收得到，纯属白送。
//      ⚠️ Windows 8 之后不再保证广播，所以只当保险用。
//
// 还有第三条腿在 Dart 那边：`TimerController` 的「墙钟跳变」检测
// （tick 间隔突然变成好几十秒 → 进程刚被系统冻结过）。
//
// 📌 拿不到的情况（任何软件都拿不到，不是我们的锅）：
//    直接按显示器上那颗**物理电源键** —— 显示器直接断电，系统根本不知道。
//
// ⚠️ 这份 GUID 在部分 Windows SDK 版本里没被 winnt.h 暴露出来，
//    干脆手写一份，免得被 SDK 版本卡住。
const GUID kGuidConsoleDisplayState = {
    0x6fe69556, 0x704a, 0x47a0,
    {0x8f, 0x24, 0xc2, 0x8d, 0x93, 0x6f, 0xda, 0x47}};

constexpr char kChannelName[] = "eye/screen_state";

// 显示器状态 —— POWERBROADCAST_SETTING::Data 里那个 DWORD 的取值
constexpr DWORD kDisplayOff = 0;
constexpr DWORD kDisplayOn = 1;
constexpr DWORD kDisplayDimmed = 2;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // ── 阶段 4 · 息屏检测：把屏幕亮灭推给 Dart ────────────────────
  //
  // 这里只是「开通道 + 登记监听」，一个字节的计时逻辑都不在这边 ——
  // 宽限期怎么算、要不要清零，全在 Dart 的 TimerController 里。
  screen_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kChannelName,
          &flutter::StandardMethodCodec::GetInstance());

  screen_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "getScreenState") {
          // Dart 刚起来时会主动来问一次当前状态。
          // 顺序很重要：它先挂上监听、再问我们 —— 这样中间那段时间
          // 真的发生了关屏也漏不掉（事件会先到，这里再补一个已知值）。
          result->Success(flutter::EncodableValue(screen_on_));
        } else {
          result->NotImplemented();
        }
      });

  // 主路：显示器开关 / 变暗状态通知
  display_state_notify_ = RegisterPowerSettingNotification(
      GetHandle(), &kGuidConsoleDisplayState, DEVICE_NOTIFY_WINDOW_HANDLE);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // 注销电源通知 —— 不注销的话窗口都没了系统还往这儿发消息
  if (display_state_notify_ != nullptr) {
    UnregisterPowerSettingNotification(display_state_notify_);
    display_state_notify_ = nullptr;
  }
  screen_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SendScreenState(const char* state) {
  const bool on = std::string(state) == "on";

  // 状态没变就别打扰 Dart：电源通知在某些场景（比如快速切换电源计划）
  // 下会连发好几次同样的事件。
  if (on == screen_on_) {
    return;
  }
  screen_on_ = on;

  if (!screen_channel_) {
    return;
  }
  screen_channel_->InvokeMethod(
      "screenStateChanged",
      std::make_unique<flutter::EncodableValue>(std::string(state)));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_POWERBROADCAST:
      // ① 显示器开关 / 变暗
      if (wparam == PBT_POWERSETTINGCHANGE && lparam != 0) {
        auto* setting = reinterpret_cast<POWERBROADCAST_SETTING*>(lparam);
        if (IsEqualGUID(setting->PowerSetting, kGuidConsoleDisplayState) &&
            setting->DataLength >= sizeof(DWORD)) {
          const DWORD state = *reinterpret_cast<const DWORD*>(setting->Data);
          // 「变暗」（kDisplayDimmed）算**亮着** —— 屏幕还在显示内容，
          // 人还看得见，计时不该停。只有真正黑掉才暂停。
          SendScreenState(state == kDisplayOff ? "off" : "on");
          return 1;  // 文档要求：处理了就该回 TRUE
        }
        break;
      }

      // ② 睡眠 / 唤醒（Win8 之后不保证广播，纯保险）
      if (wparam == PBT_APMSUSPEND) {
        SendScreenState("off");
        return 1;
      }
      if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
        SendScreenState("on");
        return 1;
      }
      break;

    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
