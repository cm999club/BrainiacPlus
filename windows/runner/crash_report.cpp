#include "crash_report.h"

#include <windows.h>

#include <cstdarg>
#include <cstdio>
#include <cwchar>

namespace {

constexpr int kMaxFrames = 48;

wchar_t g_folder[MAX_PATH];
LONG g_written = 0;

void Line(HANDLE file, const char* format, ...) {
  char text[512];
  va_list args;
  va_start(args, format);
  const int length = vsnprintf(text, sizeof(text), format, args);
  va_end(args);
  if (length <= 0) return;
  const DWORD size = length < static_cast<int>(sizeof(text))
                         ? static_cast<DWORD>(length)
                         : static_cast<DWORD>(sizeof(text) - 1);
  DWORD done = 0;
  WriteFile(file, text, size, &done, nullptr);
}

// «flutter_windows.dll+0xc1afbf»: the file's name alone, never its folder,
// which has the person's name in it.
void Place(HANDLE file, const char* before, DWORD64 address) {
  void* base = nullptr;
  RtlPcToFileHeader(reinterpret_cast<void*>(address), &base);
  wchar_t path[MAX_PATH] = L"?";
  if (base) {
    GetModuleFileNameW(static_cast<HMODULE>(base), path, ARRAYSIZE(path));
    path[ARRAYSIZE(path) - 1] = L'\0';
  }
  const wchar_t* slash = wcsrchr(path, L'\\');
  Line(file, "%s%ls+0x%llx\r\n", before, slash ? slash + 1 : path,
       static_cast<unsigned long long>(
           address - reinterpret_cast<DWORD64>(base)));
}

#if defined(_M_X64) || defined(__x86_64__)
bool Readable(DWORD64 address) {
  MEMORY_BASIC_INFORMATION info{};
  return VirtualQuery(reinterpret_cast<void*>(address), &info, sizeof(info)) &&
         info.State == MEM_COMMIT &&
         !(info.Protect & (PAGE_NOACCESS | PAGE_GUARD));
}

void Stack(HANDLE file, CONTEXT context) {
  for (int i = 0; i < kMaxFrames && context.Rip != 0; i++) {
    Place(file, "  ", context.Rip);
    if (!Readable(context.Rsp)) return;
    DWORD64 base = 0;
    auto* function = RtlLookupFunctionEntry(context.Rip, &base, nullptr);
    if (!function) {
      // A leaf: its return address is on top.
      context.Rip = *reinterpret_cast<DWORD64*>(context.Rsp);
      context.Rsp += 8;
      continue;
    }
    void* handler = nullptr;
    DWORD64 frame = 0;
    RtlVirtualUnwind(UNW_FLAG_NHANDLER, base, context.Rip, function, &context,
                     &handler, &frame, nullptr);
  }
}
#endif

LONG WINAPI Report(EXCEPTION_POINTERS* error) {
  // Once: a second thread falling meanwhile adds nothing.
  if (InterlockedExchange(&g_written, 1) != 0) return EXCEPTION_CONTINUE_SEARCH;
  SYSTEMTIME now;
  GetLocalTime(&now);
  wchar_t path[MAX_PATH + 64];
  swprintf_s(path, ARRAYSIZE(path),
             L"%ls\\crash-%04d%02d%02d-%02d%02d%02d-%lu.txt", g_folder,
             now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
             now.wSecond, GetCurrentProcessId());
  const HANDLE file = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                                  CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return EXCEPTION_CONTINUE_SEARCH;
  const EXCEPTION_RECORD* record = error->ExceptionRecord;
  Line(file, "BrainiacPlus, Flutter %s\r\n", FLUTTER_VERSION);
  Line(file, "%s\r\n",
       wcsstr(GetCommandLineW(), L"--brainiac-core") ? "the Core's process"
                                                     : "the app");
  Line(file, "error 0x%08lx, thread %lu\r\n", record->ExceptionCode,
       GetCurrentThreadId());
  if (record->ExceptionCode == EXCEPTION_ACCESS_VIOLATION &&
      record->NumberParameters >= 2) {
    // 0 reads, 1 writes, 8 runs.
    const ULONG_PTR what = record->ExceptionInformation[0];
    Line(file, "%s 0x%llx\r\n",
         what == 0 ? "reading" : what == 1 ? "writing" : "running",
         static_cast<unsigned long long>(record->ExceptionInformation[1]));
  }
#if defined(_M_X64) || defined(__x86_64__)
  Stack(file, *error->ContextRecord);
#else
  Place(file, "  ", reinterpret_cast<DWORD64>(record->ExceptionAddress));
#endif
  CloseHandle(file);
  // Windows goes on with its own report.
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

void InstallCrashReport() {
  wchar_t home[MAX_PATH];
  const DWORD length =
      GetEnvironmentVariableW(L"USERPROFILE", home, ARRAYSIZE(home));
  if (length == 0 || length > MAX_PATH - 32) return;
  swprintf_s(g_folder, ARRAYSIZE(g_folder), L"%ls\\.brainiac", home);
  CreateDirectoryW(g_folder, nullptr);
  swprintf_s(g_folder, ARRAYSIZE(g_folder), L"%ls\\.brainiac\\logs", home);
  CreateDirectoryW(g_folder, nullptr);
  SetUnhandledExceptionFilter(Report);
}
