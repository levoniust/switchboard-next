#include "flutter_window.h"

#include <optional>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "crash_log.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

// Switchboard: true while the user drags the window or its edge (window events then go to memory only).
bool g_in_size_move = false;

const char* SizeKind(WPARAM w) {
  switch (w) {
    case SIZE_MAXIMIZED: return "maximized";
    case SIZE_MINIMIZED: return "minimized";
    case SIZE_RESTORED: return "normal";
    default: return "other";
  }
}

// Window events for the crash log, recorded BEFORE the engine sees the message (so the last line of a crash
// report shows what the window was doing).
void RecordWindowEvent(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_SIZE:
      if (g_in_size_move)
        crash_log::Crumb("window size %dx%d (%s, dragging)", LOWORD(lparam), HIWORD(lparam), SizeKind(wparam));
      else
        crash_log::Note("window size %dx%d (%s)", LOWORD(lparam), HIWORD(lparam), SizeKind(wparam));
      break;
    case WM_SYSCOMMAND:
      switch (wparam & 0xFFF0) {
        case SC_MAXIMIZE: crash_log::Note("window maximize requested"); break;
        case SC_RESTORE: crash_log::Note("window restore requested"); break;
        case SC_MINIMIZE: crash_log::Note("window minimize requested"); break;
      }
      break;
    case WM_ENTERSIZEMOVE:
      g_in_size_move = true;
      crash_log::Note("window drag/resize started");
      break;
    case WM_EXITSIZEMOVE: {
      g_in_size_move = false;
      RECT r;
      GetClientRect(hwnd, &r);
      crash_log::Note("window drag/resize ended at %ldx%ld", r.right - r.left, r.bottom - r.top);
      break;
    }
    case WM_DPICHANGED:
      crash_log::Note("window DPI changed to %d", HIWORD(wparam));
      break;
    case WM_DISPLAYCHANGE:
      crash_log::Note("display changed to %dx%d", LOWORD(lparam), HIWORD(lparam));
      break;
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    crash_log::Note("error  Flutter engine failed to start (engine=%p view=%p)",
                    static_cast<void*>(flutter_controller_->engine()),
                    static_cast<void*>(flutter_controller_->view()));
    return false;
  }
  crash_log::Note("engine started, view %ldx%ld", frame.right - frame.left, frame.bottom - frame.top);
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Switchboard: "raise" brings the window to the front (clicking an alert toast); "log" adds a Dart line
  // (errors, see lib/core/crash_log.dart) to switchboard.log and the crash report's event list
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "switchboard/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [hwnd = GetHandle()](const flutter::MethodCall<flutter::EncodableValue>& call,
                           std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "raise") {
          if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
          SetForegroundWindow(hwnd);
          result->Success();
        } else if (call.method_name() == "log") {
          if (const auto* text = std::get_if<std::string>(call.arguments()))
            crash_log::Note("dart   %s", text->c_str());
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    crash_log::Note("first frame drawn, window shown");
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  RecordWindowEvent(hwnd, message, wparam, lparam);

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_GETMINMAXINFO: {
      // Switchboard: don't let the window get narrower than a phone screen (scaled for the monitor's DPI)
      UINT dpi = GetDpiForWindow(hwnd);
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = MulDiv(420, dpi, 96);
      info->ptMinTrackSize.y = MulDiv(560, dpi, 96);
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
