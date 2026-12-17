#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // 只允许开一个 eye眼。
  //
  // 加了「关窗口缩到托盘」以后，软件平时就常驻在后台了。这时候再双击一次
  // 图标，如果又起来一份新进程，就会出现两个托盘图标、两份计时各算各的 ——
  // 用户既搞不清哪个是真的，也退不干净。
  //
  // 做法是经典的「命名互斥体」：抢到名字的进程正常启动，第二个进程
  // CreateMutexW 会返回 ERROR_ALREADY_EXISTS。后者不启动，转而把已经在跑的
  // 那个窗口从托盘里叫回来（FindWindowW 连隐藏的窗口也能找到），然后自己退出。
  //
  // 注意窗口类名 "FLUTTER_RUNNER_WIN32_WINDOW" 是 Flutter 模板在
  // win32_window.cpp 里写死的常量（那边是匿名 namespace，这里没法 include，
  // 所以是手抄的 —— 如果哪天改了模板，这里要一起改）。
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, FALSE, L"eyeeye_single_instance_mutex");
  if (single_instance_mutex == nullptr ||
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
    if (existing != nullptr) {
      ::ShowWindow(existing, SW_SHOW);
      ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"eye", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
