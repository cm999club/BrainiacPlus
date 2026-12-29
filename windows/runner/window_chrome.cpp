#include "window_chrome.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>

#include <cmath>
#include <string>
#include <vector>

namespace {

constexpr UINT_PTR kSubclassId = 1;

// Windows 11 only, and newer than some SDKs.
constexpr DWORD kCornerPreference = 33;  // DWMWA_WINDOW_CORNER_PREFERENCE
constexpr int kCornerRound = 2;          // DWMWCP_ROUND

// What is left of a maximized window at the edge where a taskbar hides
// itself: with none the taskbar would not come back.
constexpr int kHiddenTaskbarEdge = 2;

double ScaleOf(HWND window) {
  return FlutterDesktopGetDpiForHWND(window) / 96.0;
}

// The band at the top that resizes the window: as thick as the other borders.
int ResizeBand(HWND window) {
  const UINT dpi = FlutterDesktopGetDpiForHWND(window);
  return ::GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) +
         ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

bool TaskbarHidesAt(UINT edge, const RECT& monitor) {
  APPBARDATA data{};
  data.cbSize = sizeof(data);
  data.uEdge = edge;
  data.rc = monitor;
  return ::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &data) != 0;
}

}  // namespace

WindowChrome::WindowChrome(HWND window) : window_(window) {
  ::DwmSetWindowAttribute(window_, kCornerPreference, &kCornerRound,
                          sizeof(kCornerRound));
  // Asks for WM_NCCALCSIZE again, now that somebody answers it.
  ::SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

WindowChrome::~WindowChrome() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  if (view_ != nullptr) ::RemoveWindowSubclass(view_, ViewProc, kSubclassId);
}

void WindowChrome::Attach(flutter::BinaryMessenger* messenger, HWND view) {
  view_ = view;
  ::SetWindowSubclass(view_, ViewProc, kSubclassId,
                      reinterpret_cast<DWORD_PTR>(this));
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "brainiac/window_chrome",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    OnCall(call, std::move(result));
  });
}

void WindowChrome::OnCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "state") {
    maximized_ = ::IsZoomed(window_) != FALSE;
    result->Success(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("custom"), flutter::EncodableValue(true)},
        {flutter::EncodableValue("maximized"),
         flutter::EncodableValue(maximized_)},
    }));
  } else if (method == "startDrag") {
    StartDrag();
    result->Success();
  } else if (method == "minimize") {
    ::PostMessage(window_, WM_SYSCOMMAND, SC_MINIMIZE, 0);
    result->Success();
  } else if (method == "toggleMaximize" || method == "titleDoubleClick") {
    ToggleMaximize();
    result->Success();
  } else if (method == "showWindowMenu") {
    ::PostMessage(window_, kMenuMessage, 0, 0);
    result->Success();
  } else if (method == "maximizeZone") {
    maximize_zone_.reset();
    const auto* list =
        std::get_if<flutter::EncodableList>(call.arguments());
    if (list != nullptr && list->size() == 4) {
      std::vector<double> at;
      for (const auto& value : *list) {
        const auto* number = std::get_if<double>(&value);
        if (number != nullptr) at.push_back(*number);
      }
      if (at.size() == 4) {
        maximize_zone_ = RECT{std::lround(at[0]), std::lround(at[1]),
                              std::lround(at[0] + at[2]),
                              std::lround(at[1] + at[3])};
      }
    }
    if (!maximize_zone_) SetHovered(false);
    result->Success();
  } else if (method == "close") {
    // The same road as the system's X and Alt+F4.
    ::PostMessage(window_, WM_CLOSE, 0, 0);
    result->Success();
  } else {
    result->NotImplemented();
  }
}

std::optional<LRESULT> WindowChrome::Handle(UINT message, WPARAM wparam,
                                            LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      return OnCalcSize(wparam, lparam);

    case WM_NCHITTEST:
      return OnHitTest(lparam);

    case WM_NCMOUSEMOVE:
      if (wparam == HTMAXBUTTON) {
        SetHovered(true);
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE | TME_NONCLIENT,
                              window_, 0};
        ::TrackMouseEvent(&track);
      } else {
        SetHovered(false);
      }
      return std::nullopt;

    case WM_NCMOUSELEAVE:
      SetHovered(false);
      pressed_ = false;
      return std::nullopt;

    // Left to itself Windows would draw a button of its own here, the old
    // grey one, and wait for the release inside the press.
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
      if (wparam != HTMAXBUTTON) return std::nullopt;
      pressed_ = true;
      return 0;

    case WM_NCLBUTTONUP:
      if (wparam != HTMAXBUTTON) return std::nullopt;
      if (pressed_) ToggleMaximize();
      pressed_ = false;
      return 0;

    case WM_SIZE: {
      const bool maximized = wparam == SIZE_MAXIMIZED;
      if (wparam != SIZE_MINIMIZED && maximized != maximized_) {
        maximized_ = maximized;
        if (channel_) {
          channel_->InvokeMethod(
              "maximizedChanged",
              std::make_unique<flutter::EncodableValue>(maximized));
        }
      }
      return std::nullopt;
    }

    case kMenuMessage:
      ShowWindowMenu();
      return 0;
  }
  return std::nullopt;
}

LRESULT WindowChrome::OnCalcSize(WPARAM wparam, LPARAM lparam) const {
  if (wparam == FALSE) {
    return ::DefWindowProc(window_, WM_NCCALCSIZE, wparam, lparam);
  }
  auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
  RECT& client = params->rgrc[0];
  const LONG top = client.top;
  // Windows takes its borders from the left, the right and the bottom: they
  // resize the window and carry its shadow. Only the bar at the top goes.
  const LRESULT result =
      ::DefWindowProc(window_, WM_NCCALCSIZE, wparam, lparam);
  if (result != 0) return result;
  client.top = top;
  if (::IsZoomed(window_)) {
    // A maximized window is larger than the screen by its borders.
    client.top += ResizeBand(window_);
    MONITORINFO monitor{sizeof(monitor)};
    if (::GetMonitorInfo(::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                         &monitor)) {
      if (TaskbarHidesAt(ABE_TOP, monitor.rcMonitor)) {
        client.top += kHiddenTaskbarEdge;
      } else if (TaskbarHidesAt(ABE_BOTTOM, monitor.rcMonitor)) {
        client.bottom -= kHiddenTaskbarEdge;
      } else if (TaskbarHidesAt(ABE_LEFT, monitor.rcMonitor)) {
        client.left += kHiddenTaskbarEdge;
      } else if (TaskbarHidesAt(ABE_RIGHT, monitor.rcMonitor)) {
        client.right -= kHiddenTaskbarEdge;
      }
    }
  }
  return 0;
}

LRESULT WindowChrome::OnHitTest(LPARAM lparam) const {
  // The left, right and bottom borders are still Windows' own.
  const LRESULT part =
      ::DefWindowProc(window_, WM_NCHITTEST, 0, lparam);
  if (part != HTCLIENT) return part;
  return PartAt(POINT{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
}

LRESULT WindowChrome::PartAt(POINT screen) const {
  POINT at = screen;
  ::ScreenToClient(window_, &at);
  RECT client;
  ::GetClientRect(window_, &client);
  if (!::PtInRect(&client, at)) return HTCLIENT;
  if (!::IsZoomed(window_)) {
    const int band = ResizeBand(window_);
    if (at.y < band) {
      if (at.x < band) return HTTOPLEFT;
      if (at.x >= client.right - band) return HTTOPRIGHT;
      return HTTOP;
    }
  }
  if (maximize_zone_) {
    const double scale = ScaleOf(window_);
    const POINT logical = {std::lround(at.x / scale),
                           std::lround(at.y / scale)};
    if (::PtInRect(&*maximize_zone_, logical)) return HTMAXBUTTON;
  }
  return HTCLIENT;
}

// static
LRESULT CALLBACK WindowChrome::ViewProc(HWND view, UINT message, WPARAM wparam,
                                        LPARAM lparam, UINT_PTR id,
                                        DWORD_PTR self) {
  if (message == WM_NCHITTEST) {
    const auto* chrome = reinterpret_cast<const WindowChrome*>(self);
    const POINT at = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    // «Not mine»: Windows asks the window under the view.
    if (chrome->PartAt(at) != HTCLIENT) return HTTRANSPARENT;
  } else if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(view, ViewProc, id);
  }
  return ::DefSubclassProc(view, message, wparam, lparam);
}

void WindowChrome::ReleaseToView(UINT message) const {
  POINT at;
  if (view_ == nullptr || !::GetCursorPos(&at)) return;
  ::ScreenToClient(view_, &at);
  ::SendMessage(view_, message, 0, MAKELPARAM(at.x, at.y));
}

void WindowChrome::StartDrag() {
  POINT at;
  // Released meanwhile: nothing to move, and Windows would wait for a click.
  const int button =
      ::GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  if ((::GetAsyncKeyState(button) & 0x8000) == 0) return;
  if (!::GetCursorPos(&at)) return;
  ReleaseToView(WM_LBUTTONUP);
  ::ReleaseCapture();
  // As if the press were on Windows' own bar: it moves the window from here
  // to the release, with the snap to the edges. Posted: the move is a loop.
  ::PostMessage(window_, WM_NCLBUTTONDOWN, HTCAPTION,
                MAKELPARAM(at.x, at.y));
}

void WindowChrome::ToggleMaximize() {
  ::PostMessage(window_, WM_SYSCOMMAND,
                ::IsZoomed(window_) ? SC_RESTORE : SC_MAXIMIZE, 0);
}

void WindowChrome::ShowWindowMenu() {
  HMENU menu = ::GetSystemMenu(window_, FALSE);
  POINT at;
  if (menu == nullptr || !::GetCursorPos(&at)) return;
  const bool zoomed = ::IsZoomed(window_) != FALSE;
  const auto enable = [menu](UINT item, bool on) {
    ::EnableMenuItem(menu, item,
                     MF_BYCOMMAND | (on ? MF_ENABLED : MF_GRAYED));
  };
  enable(SC_RESTORE, zoomed);
  enable(SC_MOVE, !zoomed);
  enable(SC_SIZE, !zoomed);
  enable(SC_MINIMIZE, true);
  enable(SC_MAXIMIZE, !zoomed);
  enable(SC_CLOSE, true);
  ReleaseToView(WM_RBUTTONUP);
  const int align = ::GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN
                                                             : TPM_LEFTALIGN;
  const int command =
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | align, at.x,
                       at.y, 0, window_, nullptr);
  if (command != 0) {
    ::PostMessage(window_, WM_SYSCOMMAND, static_cast<WPARAM>(command), 0);
  }
}

void WindowChrome::SetHovered(bool hovered) {
  if (hovered == hovered_) return;
  hovered_ = hovered;
  if (channel_) {
    channel_->InvokeMethod("maximizeHovered",
                           std::make_unique<flutter::EncodableValue>(hovered));
  }
}
