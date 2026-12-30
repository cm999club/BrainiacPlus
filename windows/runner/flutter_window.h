#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "core_process.h"
#include "network_state.h"
#include "window_chrome.h"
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
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The title bar the app draws. After the controller: it goes away first.
  std::unique_ptr<WindowChrome> window_chrome_;

  // Whether the internet works. After the controller, too.
  std::unique_ptr<NetworkState> network_state_;

  // The Core on the desktop, in a process of its own. It goes away first too.
  std::unique_ptr<CoreProcess> core_process_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
