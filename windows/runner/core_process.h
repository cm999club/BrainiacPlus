#ifndef RUNNER_CORE_PROCESS_H_
#define RUNNER_CORE_PROCESS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "core_pipe.h"

// The app's side of the Core on the desktop: it runs in a process of its own
// (this same program, see RunCoreIfAsked).
//
// Never in the app's: two Flutter engines in one process share one ANGLE
// display, so one D3D11 renderer whose state has no lock, and each draws from
// a thread of its own. On a real PC the app died in it a few seconds after
// the dashboard opened (2026-12-30, StateManager11 and Renderer11).
//
// If that process dies it is started again, a few times; then the app is told
// (`panelHost` false) and draws its own Core: never two, never none.
class CoreProcess {
 public:
  CoreProcess(flutter::BinaryMessenger* app, HWND main_window);
  ~CoreProcess();

  CoreProcess(const CoreProcess&) = delete;
  CoreProcess& operator=(const CoreProcess&) = delete;

 private:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;
  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept;

  void FromApp(const Call& call, std::unique_ptr<Result> result);
  void Host(bool there);
  void Show(const std::string& frame);
  bool Start();
  void Stop();
  void OnArrived();
  void OnClosed();
  void ShowMain();

  HWND main_window_;
  std::unique_ptr<Channel> app_;

  // Only receives messages: the pipe's, and the timer of the next start.
  HWND inbox_ = nullptr;

  // Kills the process when the app ends, however it ends.
  HANDLE job_ = nullptr;
  DWORD process_id_ = 0;
  std::unique_ptr<CorePipe> pipe_;
  WPARAM pipe_id_ = 0;
  int deaths_ = 0;
  std::string last_frame_;
};

// The other side: if |arguments| ask for the Core, is the Core until the app
// closes the pipe, and returns the exit code.
std::optional<int> RunCoreIfAsked(const std::vector<std::string>& arguments);

#endif  // RUNNER_CORE_PROCESS_H_
