#ifndef RUNNER_CORE_WINDOW_H_
#define RUNNER_CORE_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "core_pipe.h"

// The Core on the desktop of Windows: a transparent window above every app,
// with a Flutter engine of its own (spec
// docs/superpowers/specs/2026-12-29-one-core-design.md), in a process of its
// own (core_process.h says why). It passes the app's frames to that engine
// and what is asked there back to the app; all it knows itself is where a
// window goes and what of it is there.
//
// Names of lib/features/dashboard/control_center/control_center_wire.dart.
class CoreWindow {
 public:
  // Carries a message to the app.
  using Tell = std::function<void(CoreMessage)>;

  explicit CoreWindow(Tell tell);
  ~CoreWindow();

  CoreWindow(const CoreWindow&) = delete;
  CoreWindow& operator=(const CoreWindow&) = delete;

  // A frame of the app; false when the window cannot be made.
  bool Show(const std::string& frame);

 private:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;
  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept;
  LRESULT Handle(UINT message, WPARAM wparam, LPARAM lparam) noexcept;

  void FromCore(const Call& call, std::unique_ptr<Result> result);

  bool Create();
  void Move(double x, double y);
  void Report();
  void Drag(const std::string& phase);
  void SetHits(const std::vector<double>& flat);
  void Keyboard(bool on, bool now);

  double Scale() const;
  RECT Area() const;

  Tell tell_;

  HWND window_ = nullptr;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<Channel> core_;

  std::string last_frame_;
  std::vector<double> hits_;
  bool on_ = false;
  // Dart has said where it goes: before that it is not shown.
  bool placed_ = false;
  bool keyboard_ = false;
  HWND before_ = nullptr;
  POINT grab_ = {0, 0};
  bool dragging_ = false;
};

#endif  // RUNNER_CORE_WINDOW_H_
