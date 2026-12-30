#include "core_pipe.h"

#include <cstdint>
#include <utility>

namespace {

// A frame is a few KB; more than this is not ours.
constexpr uint32_t kMaxText = 8 * 1024 * 1024;

void Join(HANDLE thread) {
  if (!thread) return;
  // Out of a ReadFile or WriteFile it may be waiting in, or about to enter.
  while (WaitForSingleObject(thread, 20) == WAIT_TIMEOUT) {
    CancelSynchronousIo(thread);
  }
  CloseHandle(thread);
}

}  // namespace

CorePipe::CorePipe(HANDLE read, HANDLE write, HWND notify, WPARAM id)
    : read_(read), write_(write), notify_(notify), id_(id) {
  reader_ = CreateThread(nullptr, 0, ReadThread, this, 0, nullptr);
  writer_ = CreateThread(nullptr, 0, WriteThread, this, 0, nullptr);
}

CorePipe::~CorePipe() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stop_ = true;
  }
  wake_.notify_all();
  Join(reader_);
  Join(writer_);
  CloseHandle(read_);
  CloseHandle(write_);
}

void CorePipe::Send(CoreMessage message) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    // Only the last frame matters: a slow reader never piles them up.
    if (message.kind == CoreMessage::kFrame && !out_.empty() &&
        out_.back().kind == CoreMessage::kFrame) {
      out_.back() = std::move(message);
    } else {
      out_.push_back(std::move(message));
    }
  }
  wake_.notify_all();
}

std::vector<CoreMessage> CorePipe::Take() {
  std::lock_guard<std::mutex> lock(mutex_);
  return std::exchange(in_, {});
}

DWORD WINAPI CorePipe::ReadThread(void* self) {
  static_cast<CorePipe*>(self)->ReadLoop();
  return 0;
}

DWORD WINAPI CorePipe::WriteThread(void* self) {
  static_cast<CorePipe*>(self)->WriteLoop();
  return 0;
}

void CorePipe::ReadLoop() {
  for (;;) {
    char kind = 0;
    uint32_t size = 0;
    if (!ReadAll(&kind, 1) || !ReadAll(&size, sizeof(size)) ||
        size > kMaxText) {
      break;
    }
    std::string text(size, '\0');
    if (size > 0 && !ReadAll(text.data(), size)) break;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (stop_) return;
      in_.push_back({kind, std::move(text)});
    }
    PostMessage(notify_, kArrived, id_, 0);
  }
  PostMessage(notify_, kClosed, id_, 0);
}

void CorePipe::WriteLoop() {
  for (;;) {
    CoreMessage message;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait(lock, [this] { return stop_ || !out_.empty(); });
      if (stop_) return;
      message = std::move(out_.front());
      out_.pop_front();
    }
    const uint32_t size = static_cast<uint32_t>(message.text.size());
    if (!WriteAll(&message.kind, 1) || !WriteAll(&size, sizeof(size)) ||
        !WriteAll(message.text.data(), size)) {
      return;  // The other side is gone: the reader says so.
    }
  }
}

bool CorePipe::ReadAll(void* to, DWORD size) {
  auto* at = static_cast<char*>(to);
  while (size > 0) {
    DWORD done = 0;
    if (!ReadFile(read_, at, size, &done, nullptr) || done == 0) return false;
    at += done;
    size -= done;
  }
  return true;
}

bool CorePipe::WriteAll(const void* from, DWORD size) {
  const auto* at = static_cast<const char*>(from);
  while (size > 0) {
    DWORD done = 0;
    if (!WriteFile(write_, at, size, &done, nullptr)) return false;
    at += done;
    size -= done;
  }
  return true;
}
