#include "core_window.h"

#include <dwmapi.h>
#include <flutter/dart_project.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <variant>

namespace {

constexpr const char kChannel[] = "brainiac/control_center";
constexpr const wchar_t kClass[] = L"BRAINIACPLUS_CORE_WINDOW";

// kCoreWindowSize in lib/features/companion/window/core_window_layout.dart.
constexpr int kWidth = 620;
constexpr int kHeight = 460;

// The light around her that stays visible (see SetHits).
constexpr double kGlow = 30;
constexpr double kGlowRound = 96;

using flutter::EncodableMap;
using flutter::EncodableValue;

const EncodableValue* Find(const EncodableValue* args, const char* key) {
  const auto* map = args ? std::get_if<EncodableMap>(args) : nullptr;
  if (!map) return nullptr;
  const auto it = map->find(EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

double Number(const EncodableValue* args, const char* key) {
  const auto* value = Find(args, key);
  const auto* number = value ? std::get_if<double>(value) : nullptr;
  return number ? *number : 0;
}

bool Flag(const EncodableValue* args, const char* key) {
  const auto* value = Find(args, key);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag && *flag;
}

}  // namespace

CoreWindow::CoreWindow(flutter::BinaryMessenger* app, HWND main_window)
    : main_window_(main_window) {
  app_ = std::make_unique<Channel>(
      app, kChannel, &flutter::StandardMethodCodec::GetInstance());
  app_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        FromApp(call, std::move(result));
      });
}

CoreWindow::~CoreWindow() {
  app_->SetMethodCallHandler(nullptr);
  if (core_) core_->SetMethodCallHandler(nullptr);
  core_ = nullptr;
  controller_ = nullptr;
  if (window_) {
    SetWindowLongPtr(window_, GWLP_USERDATA, 0);
    DestroyWindow(window_);
    window_ = nullptr;
  }
}

// ── the app ────────────────────────────────────────────────────────────────

void CoreWindow::FromApp(const Call& call, std::unique_ptr<Result> result) {
  const std::string& method = call.method_name();
  if (method == "panelReady") {
    result->Success();
    app_->InvokeMethod("panelHost", std::make_unique<EncodableValue>(true));
  } else if (method == "core") {
    result->Success();
    const auto* frame =
        call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
    if (frame) Show(*frame);
  } else if (method == "showMain") {
    result->Success();
    ShowMain();
  } else {
    result->NotImplemented();
  }
}

void CoreWindow::Show(const std::string& frame) {
  last_frame_ = frame;
  // Written by jsonEncode in the same build: no spaces.
  on_ = frame.find("\"on\":true") != std::string::npos;
  if (on_ && !window_ && !Create()) return;
  if (!window_) return;
  if (core_) {
    core_->InvokeMethod("core", std::make_unique<EncodableValue>(frame));
  }
  const bool visible = IsWindowVisible(window_) != FALSE;
  if (on_ && placed_ && !visible) {
    ShowWindow(window_, SW_SHOWNOACTIVATE);
  } else if (!on_ && visible) {
    ShowWindow(window_, SW_HIDE);
  }
}

void CoreWindow::ShowMain() {
  if (IsIconic(main_window_)) ShowWindow(main_window_, SW_RESTORE);
  SetForegroundWindow(main_window_);
}

// ── the window ─────────────────────────────────────────────────────────────

bool CoreWindow::Create() {
  const HINSTANCE instance = GetModuleHandle(nullptr);
  WNDCLASS window_class{};
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = kClass;
  window_class.hInstance = instance;
  window_class.lpfnWndProc = CoreWindow::WndProc;
  RegisterClass(&window_class);  // Already there the second time: fine.

  RECT area{};
  SystemParametersInfo(SPI_GETWORKAREA, 0, &area, 0);
  window_ = CreateWindowEx(
      WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE, kClass,
      L"BrainiacPlus Core", WS_POPUP | WS_CLIPCHILDREN, area.right - kWidth,
      area.bottom - kHeight, kWidth, kHeight, nullptr, nullptr, instance,
      this);
  if (!window_) return false;

  // What the engine leaves transparent shows the desktop: the whole client
  // area is «glass», and the blur region is empty so that nothing is blurred.
  const MARGINS margins = {-1, -1, -1, -1};
  DwmExtendFrameIntoClientArea(window_, &margins);
  const HRGN nothing = CreateRectRgn(0, 0, -1, -1);
  DWM_BLURBEHIND blur{};
  blur.dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION;
  blur.fEnable = TRUE;
  blur.hRgnBlur = nothing;
  DwmEnableBlurBehindWindow(window_, &blur);
  DeleteObject(nothing);

  const double scale = Scale();
  const int width = static_cast<int>(std::lround(kWidth * scale));
  const int height = static_cast<int>(std::lround(kHeight * scale));
  SetWindowPos(window_, HWND_TOPMOST, area.right - width, area.bottom - height,
               width, height, SWP_NOACTIVATE);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(
      {"multi_window", "core", "{\"panel\":\"core\"}"});
  controller_ =
      std::make_unique<flutter::FlutterViewController>(width, height, project);
  if (!controller_->engine() || !controller_->view()) {
    controller_ = nullptr;
    DestroyWindow(window_);
    window_ = nullptr;
    return false;
  }
  const HWND view = controller_->view()->GetNativeWindow();
  SetParent(view, window_);
  MoveWindow(view, 0, 0, width, height, TRUE);

  core_ = std::make_unique<Channel>(
      controller_->engine()->messenger(), kChannel,
      &flutter::StandardMethodCodec::GetInstance());
  core_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        FromCore(call, std::move(result));
      });
  return true;
}

void CoreWindow::FromCore(const Call& call, std::unique_ptr<Result> result) {
  const std::string& method = call.method_name();
  const EncodableValue* args = call.arguments();
  if (method == "panelReady") {
    Report();
    if (!last_frame_.empty()) {
      core_->InvokeMethod("core",
                          std::make_unique<EncodableValue>(last_frame_));
    }
  } else if (method == "panelAction") {
    if (args) {
      app_->InvokeMethod("panelAction", std::make_unique<EncodableValue>(*args));
    }
  } else if (method == "coreMove") {
    Move(Number(args, "x"), Number(args, "y"));
  } else if (method == "coreDrag") {
    const auto* phase = args ? std::get_if<std::string>(args) : nullptr;
    if (phase) Drag(*phase);
  } else if (method == "coreHit") {
    std::vector<double> flat;
    if (const auto* list =
            args ? std::get_if<flutter::EncodableList>(args) : nullptr) {
      for (const auto& value : *list) {
        if (const auto* number = std::get_if<double>(&value)) {
          flat.push_back(*number);
        }
      }
    }
    SetHits(flat);
  } else if (method == "coreKeyboard") {
    Keyboard(Flag(args, "on"), Flag(args, "now"));
  } else if (method == "showMain") {
    ShowMain();
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

// ── where it is ────────────────────────────────────────────────────────────

double CoreWindow::Scale() const {
  return FlutterDesktopGetDpiForHWND(window_) / 96.0;
}

RECT CoreWindow::Area() const {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST), &info);
  return info.rcWork;
}

void CoreWindow::Move(double x, double y) {
  const RECT area = Area();
  const double scale = Scale();
  SetWindowPos(window_, HWND_TOPMOST,
               area.left + static_cast<int>(std::lround(x * scale)),
               area.top + static_cast<int>(std::lround(y * scale)), 0, 0,
               SWP_NOSIZE | SWP_NOACTIVATE);
  placed_ = true;
  if (on_ && !IsWindowVisible(window_)) {
    ShowWindow(window_, SW_SHOWNOACTIVATE);
  }
}

void CoreWindow::Report() {
  if (!core_) return;
  const RECT area = Area();
  RECT frame{};
  GetWindowRect(window_, &frame);
  const double scale = Scale();
  core_->InvokeMethod(
      "coreScreen",
      std::make_unique<EncodableValue>(EncodableMap{
          {EncodableValue("x"), EncodableValue((frame.left - area.left) / scale)},
          {EncodableValue("y"), EncodableValue((frame.top - area.top) / scale)},
          {EncodableValue("width"),
           EncodableValue((area.right - area.left) / scale)},
          {EncodableValue("height"),
           EncodableValue((area.bottom - area.top) / scale)},
      }));
}

void CoreWindow::Drag(const std::string& phase) {
  POINT mouse{};
  GetCursorPos(&mouse);
  if (phase == "start") {
    RECT frame{};
    GetWindowRect(window_, &frame);
    grab_ = {mouse.x - frame.left, mouse.y - frame.top};
    dragging_ = true;
  } else if (phase == "move") {
    if (!dragging_) return;
    SetWindowPos(window_, nullptr, mouse.x - grab_.x, mouse.y - grab_.y, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
  } else {
    dragging_ = false;
    Report();
  }
}

// What is not in the region is not there at all: not drawn, and a click goes
// to what is under it. The first rectangle is she (or the brain), and keeps
// some room for her light; the others are glass cards, whole as they are.
void CoreWindow::SetHits(const std::vector<double>& flat) {
  hits_ = flat;
  const double scale = Scale();
  const auto px = [scale](double v) {
    return static_cast<int>(std::lround(v * scale));
  };
  const HRGN region = CreateRectRgn(0, 0, 0, 0);
  for (size_t i = 0; i + 3 < flat.size(); i += 4) {
    const double grow = i == 0 ? kGlow : 0;
    const int round = px(i == 0 ? kGlowRound : 0);
    const int left = px(flat[i] - grow);
    const int top = px(flat[i + 1] - grow);
    const int right = px(flat[i + 2] + grow) + 1;
    const int bottom = px(flat[i + 3] + grow) + 1;
    const HRGN part =
        round > 0
            ? CreateRoundRectRgn(left, top, right, bottom, round, round)
            : CreateRectRgn(left, top, right, bottom);
    CombineRgn(region, region, part, RGN_OR);
    DeleteObject(part);
  }
  // The system owns the region from here.
  SetWindowRgn(window_, region, TRUE);
}

// ── the keyboard ───────────────────────────────────────────────────────────

void CoreWindow::Keyboard(bool on, bool now) {
  keyboard_ = on;
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_EXSTYLE);
  SetWindowLongPtr(window_, GWL_EXSTYLE,
                   on ? style & ~static_cast<LONG_PTR>(WS_EX_NOACTIVATE)
                      : style | WS_EX_NOACTIVATE);
  if (on && now) {
    before_ = GetForegroundWindow();
    SetForegroundWindow(window_);
  } else if (!on && GetForegroundWindow() == window_ && IsWindow(before_)) {
    SetForegroundWindow(before_);
  }
}

LRESULT CALLBACK CoreWindow::WndProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* self =
      reinterpret_cast<CoreWindow*>(GetWindowLongPtr(window, GWLP_USERDATA));
  if (self && self->window_ == window) {
    return self->Handle(message, wparam, lparam);
  }
  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT CoreWindow::Handle(UINT message, WPARAM wparam,
                           LPARAM lparam) noexcept {
  if (controller_) {
    const auto handled =
        controller_->HandleTopLevelWindowProc(window_, message, wparam, lparam);
    if (handled) return *handled;
  }
  switch (message) {
    case WM_CLOSE:
      // Alt+F4 on the Core is not the end of the app, nor of her.
      return 0;
    case WM_MOUSEACTIVATE:
      if (!keyboard_) return MA_NOACTIVATE;
      if (GetForegroundWindow() != window_) before_ = GetForegroundWindow();
      return MA_ACTIVATE;
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && controller_) {
        SetFocus(controller_->view()->GetNativeWindow());
      }
      return 0;
    case WM_DPICHANGED: {
      const auto* to = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(window_, nullptr, to->left, to->top, to->right - to->left,
                   to->bottom - to->top, SWP_NOZORDER | SWP_NOACTIVATE);
      SetHits(hits_);
      if (!dragging_) Report();
      return 0;
    }
    case WM_SIZE:
      if (controller_) {
        RECT client{};
        GetClientRect(window_, &client);
        MoveWindow(controller_->view()->GetNativeWindow(), 0, 0, client.right,
                   client.bottom, TRUE);
      }
      return 0;
    case WM_DISPLAYCHANGE:
      Report();
      return 0;
    case WM_SETTINGCHANGE:
      if (wparam == SPI_SETWORKAREA) Report();
      return 0;
  }
  return DefWindowProc(window_, message, wparam, lparam);
}
