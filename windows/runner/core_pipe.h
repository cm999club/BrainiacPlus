#ifndef RUNNER_CORE_PIPE_H_
#define RUNNER_CORE_PIPE_H_

#include <windows.h>

#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

// What the app and the Core's process say to each other: a letter for the
// kind and UTF-8 text.
struct CoreMessage {
  static constexpr char kFrame = 'F';     // app → Core: the frame to draw
  static constexpr char kAction = 'A';    // Core → app: what is asked
  static constexpr char kShowMain = 'M';  // Core → app: come to the front

  char kind;
  std::string text;
};

// One end of the pair of anonymous pipes between them. Only these two
// processes hold them: a window message could come from any program, and a
// question answered on the Core must come from the Core.
//
// Reading and writing have a thread each: a process that hangs never stops
// the other.
class CorePipe {
 public:
  // Posted to |notify| when Take has something, and when the other side is
  // gone; wparam is |id|.
  static constexpr UINT kArrived = WM_APP + 0x51;
  static constexpr UINT kClosed = WM_APP + 0x52;

  // Owns |read| and |write| from here.
  CorePipe(HANDLE read, HANDLE write, HWND notify, WPARAM id);
  ~CorePipe();

  CorePipe(const CorePipe&) = delete;
  CorePipe& operator=(const CorePipe&) = delete;

  void Send(CoreMessage message);
  std::vector<CoreMessage> Take();

 private:
  static DWORD WINAPI ReadThread(void* self);
  static DWORD WINAPI WriteThread(void* self);
  void ReadLoop();
  void WriteLoop();
  bool ReadAll(void* to, DWORD size);
  bool WriteAll(const void* from, DWORD size);

  HANDLE read_;
  HANDLE write_;
  HWND notify_;
  WPARAM id_;

  std::mutex mutex_;
  std::condition_variable wake_;
  std::deque<CoreMessage> out_;
  std::vector<CoreMessage> in_;
  bool stop_ = false;

  HANDLE reader_ = nullptr;
  HANDLE writer_ = nullptr;
};

#endif  // RUNNER_CORE_PIPE_H_
