#ifndef RUNNER_CRASH_LOG_H_
#define RUNNER_CRASH_LOG_H_

// Switchboard error and crash recorder for the Windows app (2026-11-17: the Surface build closed on every resize
// with an access violation inside flutter_windows.dll and left no trace).
//
// Everything stays on this computer, in %LOCALAPPDATA%\Switchboard\logs (outside the install folder, so a
// reinstall keeps it):
//   switchboard.log        start/stop, window events (resize, maximize, DPI), errors; rotated at 1 MB
//   engine.log             stdout/stderr of the engine and Dart print() (only when started without a console)
//   crash-<time>.txt       crash report: exception, module+offset, stack, last window events, loaded modules
//   crash-<time>.dmp       minidump of the same crash, for WinDbg / Visual Studio
// The newest 10 crash reports are kept. The Dart side (lib/core/crash_log.dart) writes dart.log in the same folder.
namespace crash_log {

// Call first in wWinMain, after the console is set up. |has_console|: started from a terminal or a debugger,
// so stdout/stderr stay on the console instead of going to engine.log.
void Install(bool has_console);

// Call at the end of wWinMain: marks the run as a normal exit.
void CleanExit();

// Event line: goes to switchboard.log and to the in-memory list that a crash report includes. printf style.
void Note(const char* fmt, ...);

// Same, but memory only (for frequent events such as every step of a drag-resize).
void Crumb(const char* fmt, ...);

}  // namespace crash_log

#endif  // RUNNER_CRASH_LOG_H_
