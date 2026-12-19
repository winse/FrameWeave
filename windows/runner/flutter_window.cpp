#include "flutter_window.h"

#include <bitsdojo_window_windows/bitsdojo_window_plugin.h>
#include <commdlg.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <optional>
#include <string>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {
// Bind the picker to this editor, even in full screen. The extension mask
// comes from the same ASCII list as the Dart workspace media scanner.
void PickMedia(HWND owner, const flutter::EncodableValue* arguments,
               flutter::MethodResult<>* result) {
  const auto* mask = std::get_if<std::string>(arguments);
  if (!mask || mask->empty()) {
    result->Error("invalid_argument", "Expected a media file mask");
    return;
  }
  const std::wstring pattern(mask->begin(), mask->end());
  const std::wstring filter = L"Media (" + pattern + L")" + L'\0' + pattern + L'\0';
  std::vector<wchar_t> path(32768);
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter.c_str();
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST |
                 OFN_NOCHANGEDIR | OFN_DONTADDTORECENT;
  if (GetOpenFileNameW(&dialog)) {
    result->Success(flutter::EncodableValue(Utf8FromUtf16(path.data())));
  } else if (CommDlgExtendedError() != 0) {
    result->Error("picker_error", "Could not open the media picker");
  } else {
    result->Success();  // Cancelled.
  }
}

// The custom frame adjusts the client rect to the work area and reserves
// resize hit targets at the edges. Neither belongs on a fullscreen window.
void ConfigureFrame(bool fullscreen) {
  bitsdojo_window_configure(BDW_HIDE_ON_STARTUP |
                            (fullscreen ? 0 : BDW_CUSTOM_FRAME));
}

// The window is already DPI-scaled and on the monitor chosen by bitsdojo.
// Clamp each axis before the first frame so the title bar stays reachable.
void FitInitialWindow(HWND window) {
  const HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  RECT bounds{};
  if (!GetMonitorInfo(monitor, &info) || !GetWindowRect(window, &bounds)) {
    return;
  }
  const RECT& work = info.rcWork;
  const LONG width = std::min(bounds.right - bounds.left, work.right - work.left);
  const LONG height = std::min(bounds.bottom - bounds.top, work.bottom - work.top);
  SetWindowPos(window, nullptr, work.left + (work.right - work.left - width) / 2,
               work.top + (work.bottom - work.top - height) / 2, width, height,
               SWP_NOACTIVATE | SWP_NOZORDER);
}

bool FillMonitor(HWND window, HMONITOR monitor, UINT flags) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) {
    return false;
  }
  const RECT& bounds = info.rcMonitor;
  return SetWindowPos(window, HWND_TOP, bounds.left, bounds.top,
                      bounds.right - bounds.left, bounds.bottom - bounds.top,
                      flags | SWP_NOOWNERZORDER) != FALSE;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {
  ConfigureFrame(false);
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  FitInitialWindow(GetHandle());
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter::MethodChannel<> window_channel(
      flutter_controller_->engine()->messenger(), "frameweave_studio/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "pickMedia") {
      PickMedia(GetHandle(), call.arguments(), result.get());
      return;
    }
    if (call.method_name() != "setFullscreen") {
      result->NotImplemented();
      return;
    }
    const auto* fullscreen = std::get_if<bool>(call.arguments());
    if (!fullscreen) {
      result->Error("invalid_argument", "Expected a boolean");
    } else if (!SetFullscreen(*fullscreen)) {
      result->Error("window_error", "Could not change the window mode");
    } else {
      result->Success();
    }
  });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

bool FlutterWindow::SetFullscreen(bool fullscreen) {
  if (fullscreen == fullscreen_) {
    return true;
  }
  if (fullscreen) {
    const HWND window = GetHandle();
    windowed_placement_.length = sizeof(windowed_placement_);
    if (IsIconic(window) || !GetWindowPlacement(window, &windowed_placement_)) {
      return false;
    }
    // Let SetWindowPlacement restore both the zoom state and normal bounds.
    // Leaving WS_MAXIMIZE set would make Windows skip the re-maximize.
    windowed_style_ = GetWindowLongPtr(window, GWL_STYLE) & ~WS_MAXIMIZE;
  }
  if (ApplyWindowMode(fullscreen)) {
    return true;
  }
  // A failed resize must not leave a borderless window with no exit control.
  if (fullscreen_ == fullscreen) {
    ApplyWindowMode(!fullscreen);
  }
  return false;
}

bool FlutterWindow::ApplyWindowMode(bool fullscreen) {
  const HWND window = GetHandle();
  const LONG_PTR style = fullscreen
                             ? (windowed_style_ & ~WS_OVERLAPPEDWINDOW) | WS_POPUP
                             : windowed_style_;
  if (!SetWindowLongPtr(window, GWL_STYLE, style)) {
    return false;
  }
  fullscreen_ = fullscreen;
  ConfigureFrame(fullscreen);
  if (fullscreen) {
    return FillMonitor(window, MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                       SWP_FRAMECHANGED);
  }
  return SetWindowPlacement(window, &windowed_placement_) &&
         SetWindowPos(window, nullptr, 0, 0, 0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                          SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      if (fullscreen_ && !IsIconic(hwnd)) {
        const HMONITOR monitor = message == WM_DPICHANGED
            ? MonitorFromRect(reinterpret_cast<RECT*>(lparam),
                              MONITOR_DEFAULTTONEAREST)
            : MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        if (FillMonitor(hwnd, monitor, SWP_NOACTIVATE | SWP_NOZORDER)) {
          return 0;
        }
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
