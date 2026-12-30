#include "core_process.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <cstdlib>
#include <utility>
#include <variant>

#include "core_window.h"

namespace {

constexpr const char kChannel[] = "brainiac/control_center";
constexpr const wchar_t kInboxClass[] = L"BRAINIACPLUS_CORE_INBOX";
constexpr const char kArgument[] = "--brainiac-core";

constexpr UINT_PTR kRestartTimer = 1;
constexpr UINT kRestartAfter = 2000;
constexpr int kMaxDeaths = 3;

using flutter::EncodableValue;

// A window that nobody sees, for messages alone.
HWND CreateInbox(WNDPROC proc, void* self) {
  const HINSTANCE instance = GetModuleHandle(nullptr);
  WNDCLASS window_class{};
  window_class.lpszClassName = kInboxClass;
  window_class.hInstance = instance;
  window_class.lpfnWndProc = proc;
  RegisterClass(&window_class);  // Already there the second time: fine.
  const HWND inbox = CreateWindowEx(0, kInboxClass, L"", 0, 0, 0, 0, 0,
                                    HWND_MESSAGE, nullptr, instance, nullptr);
  if (inbox) {
    SetWindowLongPtr(inbox, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  }
  return inbox;
}

}  // namespace

// ── the app's side ─────────────────────────────────────────────────────────

CoreProcess::CoreProcess(flutter::BinaryMessenger* app, HWND main_window)
    : main_window_(main_window) {
  inbox_ = CreateInbox(CoreProcess::WndProc, this);
  app_ = std::make_unique<Channel>(
      app, kChannel, &flutter::StandardMethodCodec::GetInstance());
  app_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        FromApp(call, std::move(result));
      });
}

CoreProcess::~CoreProcess() {
  app_->SetMethodCallHandler(nullptr);
  if (inbox_) {
    SetWindowLongPtr(inbox_, GWLP_USERDATA, 0);
    DestroyWindow(inbox_);
  }
  Stop();
}

void CoreProcess::FromApp(const Call& call, std::unique_ptr<Result> result) {
  const std::string& method = call.method_name();
  if (method == "panelReady") {
    result->Success();
    Host(true);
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

void CoreProcess::Host(bool there) {
  app_->InvokeMethod("panelHost", std::make_unique<EncodableValue>(there));
}

void CoreProcess::Show(const std::string& frame) {
  last_frame_ = frame;
  if (!pipe_) {
    // Between a death and the next start, or given up.
    if (deaths_ > 0) return;
    // Nothing to start for a Core that is off (jsonEncode: no spaces).
    if (frame.find("\"on\":true") == std::string::npos) return;
    if (!Start()) {
      deaths_ = kMaxDeaths;
      Host(false);
      return;
    }
  }
  // «Core» in the app opens her ready to write: she may take the keyboard.
  AllowSetForegroundWindow(process_id_);
  pipe_->Send({CoreMessage::kFrame, frame});
}

bool CoreProcess::Start() {
  wchar_t program[MAX_PATH * 4];
  const DWORD length =
      GetModuleFileNameW(nullptr, program, ARRAYSIZE(program));
  if (!inbox_ || length == 0 || length == ARRAYSIZE(program)) return false;

  SECURITY_ATTRIBUTES inherited{sizeof(inherited), nullptr, TRUE};
  HANDLE core_read = nullptr, app_write = nullptr;
  HANDLE app_read = nullptr, core_write = nullptr;
  if (!CreatePipe(&core_read, &app_write, &inherited, 0)) return false;
  if (!CreatePipe(&app_read, &core_write, &inherited, 0)) {
    CloseHandle(core_read);
    CloseHandle(app_write);
    return false;
  }
  SetHandleInformation(app_write, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(app_read, HANDLE_FLAG_INHERIT, 0);

  // The process gets these two handles and no other of the app's.
  SIZE_T size = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
  std::vector<char> room(size);
  auto* list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(room.data());
  HANDLE handles[] = {core_read, core_write};
  bool started = false;
  PROCESS_INFORMATION process{};
  if (InitializeProcThreadAttributeList(list, 1, 0, &size)) {
    if (UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                  handles, sizeof(handles), nullptr,
                                  nullptr)) {
      STARTUPINFOEXW startup{};
      startup.StartupInfo.cb = sizeof(startup);
      startup.lpAttributeList = list;
      std::wstring command = L"\"" + std::wstring(program, length) +
                             L"\" --brainiac-core " +
                             std::to_wstring(HandleToULong(core_read)) + L" " +
                             std::to_wstring(HandleToULong(core_write));
      started = CreateProcessW(program, command.data(), nullptr, nullptr, TRUE,
                               CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT,
                               nullptr, nullptr, &startup.StartupInfo,
                               &process) != FALSE;
    }
    DeleteProcThreadAttributeList(list);
  }
  CloseHandle(core_read);
  CloseHandle(core_write);
  if (!started) {
    CloseHandle(app_read);
    CloseHandle(app_write);
    return false;
  }

  job_ = CreateJobObjectW(nullptr, nullptr);
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits,
                          sizeof(limits));
  AssignProcessToJobObject(job_, process.hProcess);
  ResumeThread(process.hThread);
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  process_id_ = process.dwProcessId;
  pipe_ = std::make_unique<CorePipe>(app_read, app_write, inbox_, ++pipe_id_);
  return true;
}

void CoreProcess::Stop() {
  // First the process, then the pipe it may be holding.
  if (job_) CloseHandle(job_);
  job_ = nullptr;
  pipe_ = nullptr;
  process_id_ = 0;
}

void CoreProcess::OnArrived() {
  for (const CoreMessage& message : pipe_->Take()) {
    if (message.kind == CoreMessage::kAction) {
      app_->InvokeMethod("panelAction",
                         std::make_unique<EncodableValue>(message.text));
    } else if (message.kind == CoreMessage::kShowMain) {
      ShowMain();
    }
  }
}

void CoreProcess::OnClosed() {
  Stop();
  // The app draws its own until she says hello again.
  Host(false);
  if (++deaths_ < kMaxDeaths) {
    SetTimer(inbox_, kRestartTimer, kRestartAfter, nullptr);
  }
}

void CoreProcess::ShowMain() {
  if (IsIconic(main_window_)) ShowWindow(main_window_, SW_RESTORE);
  SetForegroundWindow(main_window_);
}

LRESULT CALLBACK CoreProcess::WndProc(HWND window, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  auto* self =
      reinterpret_cast<CoreProcess*>(GetWindowLongPtr(window, GWLP_USERDATA));
  if (self) {
    // A message of a pipe that is gone is nobody's.
    const bool current = self->pipe_ && wparam == self->pipe_id_;
    switch (message) {
      case CorePipe::kArrived:
        if (current) self->OnArrived();
        return 0;
      case CorePipe::kClosed:
        if (current) self->OnClosed();
        return 0;
      case WM_TIMER:
        KillTimer(window, wparam);
        if (!self->pipe_ && self->Start()) {
          self->Host(true);
          self->pipe_->Send({CoreMessage::kFrame, self->last_frame_});
        }
        return 0;
    }
  }
  return DefWindowProc(window, message, wparam, lparam);
}

// ── the Core's side ────────────────────────────────────────────────────────

namespace {

struct CoreSide {
  std::unique_ptr<CorePipe> pipe;
  std::unique_ptr<CoreWindow> window;
};

LRESULT CALLBACK CoreSideProc(HWND window, UINT message, WPARAM wparam,
                              LPARAM lparam) noexcept {
  auto* side =
      reinterpret_cast<CoreSide*>(GetWindowLongPtr(window, GWLP_USERDATA));
  if (side && message == CorePipe::kArrived) {
    for (const CoreMessage& arrived : side->pipe->Take()) {
      if (arrived.kind != CoreMessage::kFrame) continue;
      // Without a window she is no Core: the app must know and draw its own.
      if (!side->window->Show(arrived.text)) PostQuitMessage(EXIT_FAILURE);
    }
    return 0;
  }
  if (message == CorePipe::kClosed) {
    PostQuitMessage(EXIT_SUCCESS);  // The app is gone.
    return 0;
  }
  return DefWindowProc(window, message, wparam, lparam);
}

HANDLE InheritedHandle(const std::string& text) {
  const HANDLE handle =
      ULongToHandle(std::strtoul(text.c_str(), nullptr, 10));
  // Not a pipe: somebody else wrote this command line.
  if (GetFileType(handle) != FILE_TYPE_PIPE) return nullptr;
  SetHandleInformation(handle, HANDLE_FLAG_INHERIT, 0);
  return handle;
}

}  // namespace

std::optional<int> RunCoreIfAsked(const std::vector<std::string>& arguments) {
  if (arguments.empty() || arguments[0] != kArgument) return std::nullopt;
  if (arguments.size() != 3) return EXIT_FAILURE;
  const HANDLE read = InheritedHandle(arguments[1]);
  const HANDLE write = InheritedHandle(arguments[2]);
  if (!read || !write) return EXIT_FAILURE;

  CoreSide side;
  const HWND inbox = CreateInbox(CoreSideProc, &side);
  if (!inbox) return EXIT_FAILURE;
  side.pipe = std::make_unique<CorePipe>(read, write, inbox, 0);
  side.window = std::make_unique<CoreWindow>([&side](CoreMessage message) {
    // The app may answer by coming to the front: only who has the
    // person's click can let it.
    AllowSetForegroundWindow(ASFW_ANY);
    side.pipe->Send(std::move(message));
  });

  MSG message;
  while (GetMessage(&message, nullptr, 0, 0)) {
    TranslateMessage(&message);
    DispatchMessage(&message);
  }
  SetWindowLongPtr(inbox, GWLP_USERDATA, 0);
  side.window = nullptr;
  side.pipe = nullptr;
  DestroyWindow(inbox);
  return static_cast<int>(message.wParam);
}
