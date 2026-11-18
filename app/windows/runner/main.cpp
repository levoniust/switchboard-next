#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "crash_log.h"
#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  bool has_console = ::AttachConsole(ATTACH_PARENT_PROCESS) != 0;
  if (!has_console && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
    has_console = true;
  }

  // Switchboard: error + crash recorder (%LOCALAPPDATA%\Switchboard\logs, see crash_log.h)
  crash_log::Install(has_console);

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1100, 800);
  if (!window.Create(L"Switchboard", origin, size)) {
    crash_log::Note("error  window or Flutter engine could not be created");
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  crash_log::CleanExit();
  return EXIT_SUCCESS;
}
