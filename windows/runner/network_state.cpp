// winsock2.h goes before windows.h, which network_state.h brings.
#include <winsock2.h>
#include <ws2ipdef.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include "network_state.h"

#include <flutter/standard_method_codec.h>

namespace {

using GetHint = DWORD(WINAPI*)(NL_NETWORK_CONNECTIVITY_HINT*);
using HintChanged = VOID(WINAPI*)(PVOID, NL_NETWORK_CONNECTIVITY_HINT);
using NotifyHint = DWORD(WINAPI*)(HintChanged, PVOID, BOOLEAN, PHANDLE);
using CancelNotify = DWORD(WINAPI*)(HANDLE);

template <typename Function>
Function Lookup(const char* name) {
  // iphlpapi.dll is a system library: from System32 only.
  static const HMODULE library =
      ::LoadLibraryExW(L"iphlpapi.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (library == nullptr) return nullptr;
  return reinterpret_cast<Function>(
      reinterpret_cast<void*>(::GetProcAddress(library, name)));
}

VOID WINAPI OnHintChanged(PVOID context, NL_NETWORK_CONNECTIVITY_HINT) {
  ::PostMessage(static_cast<HWND>(context), NetworkState::kChangedMessage, 0,
                0);
}

}  // namespace

NetworkState::NetworkState(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "brainiac/network_state",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "start") {
      result->NotImplemented();
      return;
    }
    Start();
    told_ = Current();
    if (told_.empty()) {
      result->Success();
    } else {
      result->Success(flutter::EncodableValue(told_));
    }
  });
}

NetworkState::~NetworkState() {
  channel_->SetMethodCallHandler(nullptr);
  if (notification_ != nullptr) {
    const auto cancel = Lookup<CancelNotify>("CancelMibChangeNotify2");
    if (cancel != nullptr) cancel(notification_);
  }
}

void NetworkState::Start() {
  if (started_) return;
  started_ = true;
  const auto notify = Lookup<NotifyHint>("NotifyNetworkConnectivityHintChange");
  if (notify == nullptr) return;
  notify(OnHintChanged, window_, FALSE, &notification_);
}

std::string NetworkState::Current() const {
  const auto get = Lookup<GetHint>("GetNetworkConnectivityHint");
  NL_NETWORK_CONNECTIVITY_HINT hint{};
  if (get == nullptr || get(&hint) != NO_ERROR) return "";
  switch (hint.ConnectivityLevel) {
    case NetworkConnectivityLevelHintNone:
      return "offline";
    case NetworkConnectivityLevelHintLocalAccess:
    case NetworkConnectivityLevelHintConstrainedInternetAccess:
      return "limited";
    case NetworkConnectivityLevelHintInternetAccess:
      return "online";
    // A network Windows hides, or one it knows nothing about.
    default:
      return "";
  }
}

void NetworkState::OnChanged() {
  const std::string state = Current();
  if (state == told_) return;
  told_ = state;
  channel_->InvokeMethod("changed",
                         std::make_unique<flutter::EncodableValue>(
                             state.empty() ? flutter::EncodableValue()
                                           : flutter::EncodableValue(state)));
}
