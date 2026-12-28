#ifndef RUNNER_NETWORK_STATE_H_
#define RUNNER_NETWORK_STATE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

// Whether the internet works, as Windows knows it, for the dot on the chat's
// browser button: `brainiac/network_state`, the same contract as the Linux
// runner (linux/runner/network_state.h). Windows checks by itself and says
// when the answer changes; the app never contacts a server.
//
// The functions are there since Windows 10 2004 and are looked up at run
// time: before that `start` answers null, and the app shows no dot.
class NetworkState {
 public:
  // Posted to the window when Windows says something changed: the callback
  // comes on another thread, the channel lives on the window's.
  static constexpr UINT kChangedMessage = WM_APP + 0x4E;

  NetworkState(flutter::BinaryMessenger* messenger, HWND window);
  ~NetworkState();

  NetworkState(const NetworkState&) = delete;
  NetworkState& operator=(const NetworkState&) = delete;

  // The window received kChangedMessage.
  void OnChanged();

 private:
  void Start();
  // Empty: Windows does not say.
  std::string Current() const;

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HANDLE notification_ = nullptr;
  bool started_ = false;
  std::string told_;
};

#endif  // RUNNER_NETWORK_STATE_H_
