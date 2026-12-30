#ifndef RUNNER_WINDOW_CHROME_H_
#define RUNNER_WINDOW_CHROME_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>

// The window's own title bar, drawn by the app (lib/core/window/, spec
// docs/superpowers/specs/2026-12-29-barra-unica-design.md): Windows' bar is
// gone, the resize borders, the shadow and the rounded corners stay.
// `brainiac/window_chrome`, the same contract as the Linux runner
// (linux/runner/my_application.cc).
//
// The square the app draws is Windows' maximize button too: the window
// answers HTMAXBUTTON there, so the panel with the layouts opens by itself
// when the pointer rests on it.
class WindowChrome {
 public:
  // Posted to the window by its own channel: the window menu runs a loop of
  // its own, which may not start inside a call from Dart.
  static constexpr UINT kMenuMessage = WM_APP + 0x4F;

  explicit WindowChrome(HWND window);
  ~WindowChrome();

  WindowChrome(const WindowChrome&) = delete;
  WindowChrome& operator=(const WindowChrome&) = delete;

  // Takes Windows' bar away: Windows asks for WM_NCCALCSIZE again. Only once
  // the window hands its messages to Handle, or nobody answers and the bar
  // stays.
  void TakeBar();

  // The Flutter view covers the whole window: some of its points must go
  // back to the window (the top border, the square).
  void Attach(flutter::BinaryMessenger* messenger, HWND view);

  // A message of the window; empty when it is not the bar's business.
  std::optional<LRESULT> Handle(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR self);

  void OnCall(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);

  LRESULT OnCalcSize(WPARAM wparam, LPARAM lparam) const;
  LRESULT OnHitTest(LPARAM lparam) const;

  // Where |screen| falls among the points the view gives back: HTTOP and its
  // corners, HTMAXBUTTON, or HTCLIENT for all the others.
  LRESULT PartAt(POINT screen) const;

  // The release of a mouse button that Windows is about to keep for itself:
  // without it Flutter would think the button is still down.
  void ReleaseToView(UINT message) const;

  void StartDrag();
  void ShowWindowMenu();
  void ToggleMaximize();
  void SetHovered(bool hovered);

  HWND window_;
  HWND view_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // The square, in logical pixels of the window; empty: none on screen.
  std::optional<RECT> maximize_zone_;
  bool hovered_ = false;
  bool pressed_ = false;
  bool maximized_ = false;
};

#endif  // RUNNER_WINDOW_CHROME_H_
