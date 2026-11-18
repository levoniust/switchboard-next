#include "crash_log.h"

#include <windows.h>
// windows.h first
#include <dbghelp.h>
#include <intrin.h>
#include <io.h>
#include <psapi.h>

#include <algorithm>
#include <atomic>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <exception>
#include <string>
#include <vector>

#ifndef FLUTTER_VERSION
#define FLUTTER_VERSION "?"
#endif

namespace crash_log {
namespace {

// ---- state ---------------------------------------------------------------------------------------------------
// Everything the crash path touches is preallocated: a crash handler must not depend on the heap or the loader.

wchar_t g_dir[MAX_PATH] = L"";
bool g_ready = false;

constexpr int kRing = 128;  // last events kept in memory for the crash report
constexpr int kLine = 256;
char g_ring[kRing][kLine];
std::atomic<unsigned> g_ring_next{0};

std::atomic<int> g_report_owner{0};  // the first fatal exception writes the report; later ones add a line
wchar_t g_report_txt[MAX_PATH] = L"";
std::atomic<int> g_first_chance_lines{0};

LPTOP_LEVEL_EXCEPTION_FILTER g_prev_filter = nullptr;

using MiniDumpWriteDumpFn = BOOL(WINAPI*)(HANDLE, DWORD, HANDLE, MINIDUMP_TYPE, PMINIDUMP_EXCEPTION_INFORMATION,
                                          PMINIDUMP_USER_STREAM_INFORMATION, PMINIDUMP_CALLBACK_INFORMATION);
MiniDumpWriteDumpFn g_minidump = nullptr;  // resolved at Install, not inside the crash

char g_report[96 * 1024];  // crash report text is built here
size_t g_report_len = 0;

// ---- small helpers -------------------------------------------------------------------------------------------

void Stamp(char* buf, size_t n) {
  SYSTEMTIME t;
  GetLocalTime(&t);
  snprintf(buf, n, "%04u-%02u-%02u %02u:%02u:%02u.%03u", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond,
           t.wMilliseconds);
}

void PathOf(wchar_t* out, size_t n, const wchar_t* name) { swprintf(out, n, L"%ls\\%ls", g_dir, name); }

void AppendFile(const wchar_t* path, const char* text, size_t len) {
  HANDLE h = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                         OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  WriteFile(h, text, static_cast<DWORD>(len), &written, nullptr);
  CloseHandle(h);
}

void AppendLog(const char* text, size_t len) {
  if (!g_ready) return;
  wchar_t p[MAX_PATH];
  PathOf(p, MAX_PATH, L"switchboard.log");
  AppendFile(p, text, len);
}

void VNote(bool to_file, const char* fmt, va_list ap) {
  char msg[kLine - 40];
  vsnprintf(msg, sizeof msg, fmt, ap);
  char ts[32];
  Stamp(ts, sizeof ts);
  char line[kLine];
  int n = snprintf(line, sizeof line, "%s %s\r\n", ts, msg);
  if (n < 0) return;
  n = std::min(n, kLine - 1);
  unsigned i = g_ring_next.fetch_add(1) % kRing;
  memcpy(g_ring[i], line, n);
  g_ring[i][n] = 0;
  if (to_file) AppendLog(line, n);
}

void Add(const char* fmt, ...) {
  if (g_report_len >= sizeof g_report - 1) return;
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(g_report + g_report_len, sizeof g_report - g_report_len, fmt, ap);
  va_end(ap);
  if (n > 0) g_report_len = std::min(g_report_len + n, sizeof g_report - 1);
}

// "flutter_windows.dll+0x3e4e8" for an address.
void ModuleOf(DWORD64 addr, char* out, size_t n) {
  HMODULE m = nullptr;
  if (addr && GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                 reinterpret_cast<LPCWSTR>(addr), &m) &&
      m) {
    wchar_t w[MAX_PATH];
    DWORD len = GetModuleFileNameW(m, w, MAX_PATH);
    const wchar_t* base = w;
    for (DWORD i = 0; i < len; i++)
      if (w[i] == L'\\') base = w + i + 1;
    snprintf(out, n, "%ls+0x%llx", base, static_cast<unsigned long long>(addr - reinterpret_cast<DWORD64>(m)));
  } else {
    snprintf(out, n, "0x%llx (no module)", static_cast<unsigned long long>(addr));
  }
}

const char* CodeName(DWORD c) {
  switch (c) {
    case EXCEPTION_ACCESS_VIOLATION: return "ACCESS_VIOLATION";
    case EXCEPTION_STACK_OVERFLOW: return "STACK_OVERFLOW";
    case EXCEPTION_ILLEGAL_INSTRUCTION: return "ILLEGAL_INSTRUCTION";
    case EXCEPTION_PRIV_INSTRUCTION: return "PRIVILEGED_INSTRUCTION";
    case EXCEPTION_INT_DIVIDE_BY_ZERO: return "INT_DIVIDE_BY_ZERO";
    case EXCEPTION_IN_PAGE_ERROR: return "IN_PAGE_ERROR";
    case EXCEPTION_DATATYPE_MISALIGNMENT: return "DATATYPE_MISALIGNMENT";
    case 0xC0000374: return "HEAP_CORRUPTION";
    case 0xC000041D: return "FATAL_USER_CALLBACK_EXCEPTION (crash inside a window message handler)";
    case 0xC0000409: return "STACK_BUFFER_OVERRUN / fail fast";
    case 0xE06D7363: return "C++ exception";
    case 0x40000015: return "abort()";
    default: return "?";
  }
}

bool IsFatal(DWORD c) {
  switch (c) {
    case EXCEPTION_ACCESS_VIOLATION:
    case EXCEPTION_STACK_OVERFLOW:
    case EXCEPTION_ILLEGAL_INSTRUCTION:
    case EXCEPTION_PRIV_INSTRUCTION:
    case EXCEPTION_INT_DIVIDE_BY_ZERO:
    case EXCEPTION_IN_PAGE_ERROR:
    case 0xC0000374:
    case 0xC000041D:
      return true;
    default:
      return false;
  }
}

DWORD64 PcOf(const CONTEXT& c) {
#if defined(_M_ARM64)
  return c.Pc;
#else
  return c.Rip;
#endif
}

DWORD64 SpOf(const CONTEXT& c) {
#if defined(_M_ARM64)
  return c.Sp;
#else
  return c.Rsp;
#endif
}

// Unwinds a copy of |start| using the unwind tables (works on ARM64 and x64 without symbols). SEH-guarded: a
// broken stack only cuts the list short. No C++ objects in here (required for __try).
int WalkStack(const CONTEXT* start, DWORD64* pcs, int max) {
  int n = 0;
  __try {
    CONTEXT ctx;
    memcpy(&ctx, start, sizeof ctx);
    DWORD64 last_pc = 0, last_sp = 0;
    while (n < max) {
      DWORD64 pc = PcOf(ctx), sp = SpOf(ctx);
      if (!pc || (pc == last_pc && sp == last_sp)) break;
      pcs[n++] = pc;
      last_pc = pc;
      last_sp = sp;
      DWORD64 image_base = 0;
      PRUNTIME_FUNCTION fe = RtlLookupFunctionEntry(pc, &image_base, nullptr);
      if (!fe) {  // leaf function: return address is in LR (ARM64) or on top of the stack (x64)
#if defined(_M_ARM64)
        ctx.Pc = ctx.Lr;
#else
        ctx.Rip = *reinterpret_cast<DWORD64*>(ctx.Rsp);
        ctx.Rsp += 8;
#endif
      } else {
        PVOID handler_data = nullptr;
        DWORD64 establisher = 0;
        RtlVirtualUnwind(UNW_FLAG_NHANDLER, image_base, pc, fe, &ctx, &handler_data, &establisher, nullptr);
      }
    }
  } __except (EXCEPTION_EXECUTE_HANDLER) {
  }
  return n;
}

void AddSystemInfo() {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  OSVERSIONINFOW v{sizeof v};
  if (auto f = reinterpret_cast<RtlGetVersionFn>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion")))
    f(&v);
#if defined(_M_ARM64)
  const char* arch = "arm64";
#else
  const char* arch = "x64";
#endif
  Add("App:      Switchboard %s (%s), pid %lu\r\n", FLUTTER_VERSION, arch, GetCurrentProcessId());
  Add("Windows:  %lu.%lu build %lu\r\n", v.dwMajorVersion, v.dwMinorVersion, v.dwBuildNumber);
  DISPLAY_DEVICEW dd{sizeof dd};
  for (DWORD i = 0; EnumDisplayDevicesW(nullptr, i, &dd, 0); i++) {
    if (dd.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) Add("GPU:      %ls\r\n", dd.DeviceString);
    dd.cb = sizeof dd;
  }
}

void AddEvents() {
  Add("\r\nLast events (oldest first):\r\n");
  unsigned next = g_ring_next.load();
  unsigned first = next > kRing ? next - kRing : 0;
  for (unsigned i = first; i < next; i++) Add("  %s", g_ring[i % kRing]);
}

void AddModules() {
  HMODULE mods[512];
  DWORD needed = 0;
  if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof mods, &needed)) return;
  Add("\r\nLoaded modules:\r\n");
  DWORD count = std::min<DWORD>(static_cast<DWORD>(needed / sizeof(HMODULE)), 512);
  for (DWORD i = 0; i < count; i++) {
    wchar_t w[MAX_PATH];
    MODULEINFO mi{};
    GetModuleInformation(GetCurrentProcess(), mods[i], &mi, sizeof mi);
    if (GetModuleFileNameW(mods[i], w, MAX_PATH))
      Add("  %p %8lx %ls\r\n", mi.lpBaseOfDll, mi.SizeOfImage, w);
  }
}

bool WriteDump(const wchar_t* path, EXCEPTION_POINTERS* ep) {
  if (!g_minidump) return false;
  HANDLE h = CreateFileW(path, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  MINIDUMP_EXCEPTION_INFORMATION mei{GetCurrentThreadId(), ep, FALSE};
  auto type = static_cast<MINIDUMP_TYPE>(MiniDumpWithIndirectlyReferencedMemory | MiniDumpWithDataSegs |
                                         MiniDumpWithThreadInfo | MiniDumpWithUnloadedModules |
                                         MiniDumpWithHandleData);
  BOOL ok = g_minidump(GetCurrentProcess(), GetCurrentProcessId(), h, type, ep ? &mei : nullptr, nullptr, nullptr);
  CloseHandle(h);
  return ok != FALSE;
}

// The full report. |why|: how it was caught. |ep| may be null (abort / terminate): then |ctx| is the caller's.
void WriteReport(const char* why, DWORD code, DWORD64 addr, const CONTEXT* ctx, EXCEPTION_POINTERS* ep,
                 const char* detail) {
  SYSTEMTIME t;
  GetLocalTime(&t);
  wchar_t name[64];
  swprintf(name, 64, L"crash-%04u%02u%02u-%02u%02u%02u", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  wchar_t txt[MAX_PATH], dmp[MAX_PATH], file[80];
  swprintf(file, 80, L"%ls.txt", name);
  PathOf(txt, MAX_PATH, file);
  swprintf(file, 80, L"%ls.dmp", name);
  PathOf(dmp, MAX_PATH, file);
  wcscpy_s(g_report_txt, txt);

  char where[MAX_PATH + 32];
  ModuleOf(addr, where, sizeof where);
  char ts[32];
  Stamp(ts, sizeof ts);

  g_report_len = 0;
  Add("Switchboard crash report\r\n");
  Add("Time:     %s\r\n", ts);
  AddSystemInfo();
  Add("Caught:   %s\r\n", why);
  Add("Error:    0x%08lX %s\r\n", code, CodeName(code));
  Add("Where:    %s\r\n", where);
  if (detail && *detail) Add("Detail:   %s\r\n", detail);
  Add("Thread:   %lu\r\n", GetCurrentThreadId());

  if (ctx) {
    DWORD64 pcs[64];
    int n = WalkStack(ctx, pcs, 64);
    Add("\r\nStack (newest first; module+offset, symbols via the .dmp):\r\n");
    for (int i = 0; i < n; i++) {
      char m[MAX_PATH + 32];
      ModuleOf(pcs[i], m, sizeof m);
      Add("  #%02d %s\r\n", i, m);
    }
  }
  AddEvents();
  AddModules();
  bool dumped = WriteDump(dmp, ep);
  Add("\r\nMinidump: %ls\r\n", dumped ? dmp : L"(could not be written)");
  AppendFile(txt, g_report, g_report_len);

  char line[MAX_PATH * 2];
  int n = snprintf(line, sizeof line, "%s CRASH 0x%08lX %s at %s (%s) -> report %ls\r\n", ts, code, CodeName(code),
                   where, why, txt);
  if (n > 0) AppendLog(line, std::min<size_t>(n, sizeof line - 1));
}

// Adds a line to the report already written in this run (the AV, then the 0xC000041D that follows it, ...).
void AddToReport(const char* fmt, ...) {
  char buf[512];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof buf, fmt, ap);
  va_end(ap);
  if (n <= 0) return;
  n = std::min<int>(n, sizeof buf - 1);
  if (g_report_txt[0]) AppendFile(g_report_txt, buf, n);
  AppendLog(buf, n);
}

void Report(const char* why, EXCEPTION_POINTERS* ep) {
  const EXCEPTION_RECORD* r = ep->ExceptionRecord;
  DWORD64 addr = reinterpret_cast<DWORD64>(r->ExceptionAddress);
  char detail[128] = "";
  if ((r->ExceptionCode == EXCEPTION_ACCESS_VIOLATION || r->ExceptionCode == EXCEPTION_IN_PAGE_ERROR) &&
      r->NumberParameters >= 2) {
    ULONG_PTR op = r->ExceptionInformation[0];
    snprintf(detail, sizeof detail, "%s address 0x%llx", op == 0 ? "reading" : op == 1 ? "writing" : "executing",
             static_cast<unsigned long long>(r->ExceptionInformation[1]));
  }
  if (g_report_owner.exchange(1) == 0) {
    WriteReport(why, r->ExceptionCode, addr, ep->ContextRecord, ep, detail);
  } else {
    char where[MAX_PATH + 32];
    ModuleOf(addr, where, sizeof where);
    char ts[32];
    Stamp(ts, sizeof ts);
    AddToReport("%s then: 0x%08lX %s at %s (%s) %s\r\n", ts, r->ExceptionCode, CodeName(r->ExceptionCode), where,
                why, detail);
  }
}

// ---- handlers ------------------------------------------------------------------------------------------------

// Last stop before Windows closes the app. Afterwards Windows Error Reporting runs as before.
LONG WINAPI TopFilter(EXCEPTION_POINTERS* ep) {
  Report("unhandled -> Switchboard closed", ep);
  return g_prev_filter ? g_prev_filter(ep) : EXCEPTION_CONTINUE_SEARCH;
}

// First look at every exception, before any handler. Needed because a crash inside a window message (resize!)
// crosses a kernel callback and may never reach TopFilter. Only fatal kinds are recorded; the first one writes
// the full report (marked first-chance: something could still handle it).
LONG WINAPI Vectored(EXCEPTION_POINTERS* ep) {
  DWORD code = ep->ExceptionRecord->ExceptionCode;
  if (!IsFatal(code)) return EXCEPTION_CONTINUE_SEARCH;
  if (g_first_chance_lines.fetch_add(1) < 20) Report("first chance (before any handler)", ep);
  return EXCEPTION_CONTINUE_SEARCH;
}

void ReportHere(const char* why, DWORD code) {
  CONTEXT ctx;
  RtlCaptureContext(&ctx);
  if (g_report_owner.exchange(1) == 0) {
    WriteReport(why, code, PcOf(ctx), &ctx, nullptr, "");
  } else {
    char ts[32];
    Stamp(ts, sizeof ts);
    AddToReport("%s then: %s\r\n", ts, why);
  }
}

void OnTerminate() {
  const char* what = "std::terminate (uncaught C++ exception)";
  ReportHere(what, 0xE06D7363);
  std::abort();
}

void OnAbort(int) { ReportHere("abort()", 0x40000015); }

void OnPureCall() {
  ReportHere("pure virtual function call", 0);
  std::abort();
}

// Recoverable: when this returns, the C runtime call just fails with EINVAL. So only note it (with the caller),
// never end the app here.
void OnInvalidParameter(const wchar_t*, const wchar_t*, const wchar_t*, unsigned int, uintptr_t) {
  char where[MAX_PATH + 32];
  ModuleOf(reinterpret_cast<DWORD64>(_ReturnAddress()), where, sizeof where);
  Note("crt    invalid parameter in a C runtime call (it returned an error), from %s", where);
}

// ---- setup ---------------------------------------------------------------------------------------------------

void RotateIfBig(const wchar_t* name, const wchar_t* old_name, LONGLONG limit) {
  wchar_t p[MAX_PATH], o[MAX_PATH];
  PathOf(p, MAX_PATH, name);
  PathOf(o, MAX_PATH, old_name);
  WIN32_FILE_ATTRIBUTE_DATA a;
  if (!GetFileAttributesExW(p, GetFileExInfoStandard, &a)) return;
  LONGLONG size = (static_cast<LONGLONG>(a.nFileSizeHigh) << 32) | a.nFileSizeLow;
  if (size >= limit) MoveFileExW(p, o, MOVEFILE_REPLACE_EXISTING);
}

// Keeps the newest |keep| crash reports (+ their dumps).
void PruneReports(size_t keep) {
  wchar_t pattern[MAX_PATH];
  PathOf(pattern, MAX_PATH, L"crash-*.txt");
  std::vector<std::wstring> names;
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(pattern, &fd);
  if (h == INVALID_HANDLE_VALUE) return;
  do names.emplace_back(fd.cFileName);
  while (FindNextFileW(h, &fd));
  FindClose(h);
  if (names.size() <= keep) return;
  std::sort(names.begin(), names.end());  // names carry the time, so this is oldest first
  for (size_t i = 0; i + keep < names.size(); i++) {
    wchar_t p[MAX_PATH];
    PathOf(p, MAX_PATH, names[i].c_str());
    DeleteFileW(p);
    std::wstring dmp = names[i].substr(0, names[i].size() - 4) + L".dmp";
    PathOf(p, MAX_PATH, dmp.c_str());
    DeleteFileW(p);
  }
}

void RedirectOutput() {
  RotateIfBig(L"engine.log", L"engine.old.log", 0);  // one file per run, the previous run kept
  wchar_t p[MAX_PATH];
  PathOf(p, MAX_PATH, L"engine.log");
  // Each step is checked: output redirection is a nice-to-have and must never stop the app from starting.
  // stdout opens the file; stderr can't open it a second time (sharing), so it gets a valid descriptor on NUL
  // first and then shares stdout's. Do NOT call FlutterDesktopResyncOutputStreams here: it reopens CONOUT$,
  // which fails without a console and makes the engine's C runtime end the process (fail fast, no report).
  // The engine uses the same C runtime (ucrtbase), so this redirect covers its output too.
  FILE* f = nullptr;
  errno_t out_err = _wfreopen_s(&f, p, L"a", stdout);
  int out_fd = (out_err == 0 && f) ? _fileno(stdout) : -1;
  if (out_fd >= 0) setvbuf(stdout, nullptr, _IONBF, 0);
  f = nullptr;
  errno_t err_err = _wfreopen_s(&f, L"NUL", L"w", stderr);
  int err_fd = (err_err == 0 && f) ? _fileno(stderr) : -1;
  if (out_fd >= 0 && err_fd >= 0 && _dup2(out_fd, err_fd) == 0) setvbuf(stderr, nullptr, _IONBF, 0);
  else err_fd = -1;
  if (out_fd >= 0) SetStdHandle(STD_OUTPUT_HANDLE, reinterpret_cast<HANDLE>(_get_osfhandle(out_fd)));
  if (err_fd >= 0) SetStdHandle(STD_ERROR_HANDLE, reinterpret_cast<HANDLE>(_get_osfhandle(err_fd)));
  if (out_fd < 0 || err_fd < 0)
    Note("note   engine output only partly redirected (stdout err %d fd %d, stderr err %d fd %d)", out_err, out_fd,
         err_err, err_fd);
}

}  // namespace

void Note(const char* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  VNote(true, fmt, ap);
  va_end(ap);
}

void Crumb(const char* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  VNote(false, fmt, ap);
  va_end(ap);
}

void Install(bool has_console) {
  // Handlers first, so even a failure to make the folder below leaves the in-memory list working.
  if (HMODULE dbghelp = LoadLibraryW(L"dbghelp.dll"))
    g_minidump = reinterpret_cast<MiniDumpWriteDumpFn>(GetProcAddress(dbghelp, "MiniDumpWriteDump"));
  g_prev_filter = SetUnhandledExceptionFilter(TopFilter);
  AddVectoredExceptionHandler(1, Vectored);
  std::set_terminate(OnTerminate);
  signal(SIGABRT, OnAbort);
  _set_purecall_handler(OnPureCall);
  _set_invalid_parameter_handler(OnInvalidParameter);

  wchar_t base[MAX_PATH];
  DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH);
  if (n == 0 || n >= MAX_PATH - 32) return;
  swprintf(g_dir, MAX_PATH, L"%ls\\Switchboard", base);
  CreateDirectoryW(g_dir, nullptr);
  wcscat_s(g_dir, L"\\logs");
  CreateDirectoryW(g_dir, nullptr);
  if (GetFileAttributesW(g_dir) == INVALID_FILE_ATTRIBUTES) return;
  g_ready = true;

  RotateIfBig(L"switchboard.log", L"switchboard.old.log", 1 << 20);
  PruneReports(10);
  if (!has_console) RedirectOutput();

  // A run that never reached CleanExit (crash, killed in Task Manager, power loss) leaves running.flag behind.
  wchar_t flag[MAX_PATH];
  PathOf(flag, MAX_PATH, L"running.flag");
  bool unclean = GetFileAttributesW(flag) != INVALID_FILE_ATTRIBUTES;
  HANDLE h = CreateFileW(flag, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h != INVALID_HANDLE_VALUE) CloseHandle(h);

  g_report_len = 0;
  AddSystemInfo();
  char* tok = nullptr;
  for (char* line = strtok_s(g_report, "\r\n", &tok); line; line = strtok_s(nullptr, "\r\n", &tok))
    Note("start  %s", line);
  g_report_len = 0;
  if (unclean) Note("note   the previous run did not close normally (crash, killed or power loss)");
}

void CleanExit() {
  Note("exit   normal");
  if (!g_ready) return;
  wchar_t flag[MAX_PATH];
  PathOf(flag, MAX_PATH, L"running.flag");
  DeleteFileW(flag);
}

}  // namespace crash_log
