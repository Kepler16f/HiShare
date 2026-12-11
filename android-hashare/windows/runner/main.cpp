#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\hAshare_Desktop_SingleInstance";
constexpr wchar_t kWindowTitle[] = L"hAshare";
constexpr wchar_t kWindowStateRegPath[] = L"Software\\Kepler16f\\hAshare\\Window";
constexpr UINT kRestoreAppMsg = WM_APP + 103;

struct SavedWindowState {
  bool valid = false;
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;
  bool maximized = false;
};

bool ReadRegDword(HKEY key, const wchar_t* name, DWORD* out) {
  DWORD type = 0;
  DWORD val = 0;
  DWORD size = sizeof(val);
  if (::RegQueryValueExW(key, name, nullptr, &type,
                         reinterpret_cast<BYTE*>(&val), &size) == ERROR_SUCCESS &&
      type == REG_DWORD) {
    *out = val;
    return true;
  }
  return false;
}

SavedWindowState LoadSavedWindowState() {
  SavedWindowState st;
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kWindowStateRegPath, 0, KEY_READ,
                      &key) != ERROR_SUCCESS) {
    return st;
  }
  DWORD dx = 0, dy = 0, dw = 0, dh = 0, dmax = 0;
  if (ReadRegDword(key, L"X", &dx) && ReadRegDword(key, L"Y", &dy) &&
      ReadRegDword(key, L"Width", &dw) && ReadRegDword(key, L"Height", &dh)) {
    st.x = static_cast<int>(dx);
    st.y = static_cast<int>(dy);
    st.width = static_cast<int>(dw);
    st.height = static_cast<int>(dh);
    if (ReadRegDword(key, L"Maximized", &dmax)) {
      st.maximized = (dmax != 0);
    }
    st.valid = (st.width >= 400 && st.height >= 300);
  }
  ::RegCloseKey(key);
  return st;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  // Single-instance check: if hAshare is already running with a live window,
  // restore & focus it; if no window exists (e.g. stale/deadlocked process),
  // proceed with startup so launching from desktop shortcut never silently fails.
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = nullptr;
    for (int attempt = 0; attempt < 12; ++attempt) {
      existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kWindowTitle);
      if (existing) break;
      ::Sleep(80);
    }
    if (existing) {
      ::AllowSetForegroundWindow(ASFW_ANY);
      ::PostMessageW(existing, kRestoreAppMsg, 0, 0);
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::SetForegroundWindow(existing);
      ::CloseHandle(mutex);
      return EXIT_SUCCESS;
    }
    ::CloseHandle(mutex);
    mutex = nullptr;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  bool start_minimized = false;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--minimized") {
      start_minimized = true;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  const SavedWindowState saved = LoadSavedWindowState();
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;

  if (saved.valid) {
    RECT candidate{saved.x, saved.y, saved.x + saved.width, saved.y + saved.height};
    HMONITOR mon = ::MonitorFromRect(&candidate, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    ::GetMonitorInfoW(mon, &mi);
    const RECT& wa = mi.rcWork;
    const int wa_w = std::max(400, static_cast<int>(wa.right - wa.left));
    const int wa_h = std::max(300, static_cast<int>(wa.bottom - wa.top));
    const UINT dpi = FlutterDesktopGetDpiForMonitor(mon);
    const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
    const int min_w = std::min(wa_w, static_cast<int>(std::round(640.0 * scale)));
    const int min_h = std::min(wa_h, static_cast<int>(std::round(460.0 * scale)));

    width = std::clamp(saved.width, min_w, wa_w);
    height = std::clamp(saved.height, min_h, wa_h);
    x = std::clamp(saved.x, static_cast<int>(wa.left), static_cast<int>(wa.right) - width);
    y = std::clamp(saved.y, static_cast<int>(wa.top), static_cast<int>(wa.bottom) - height);
  } else {
    const POINT origin_pt{0, 0};
    HMONITOR mon = ::MonitorFromPoint(origin_pt, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    ::GetMonitorInfoW(mon, &mi);
    const RECT& wa = mi.rcWork;
    const int wa_w = std::max(400, static_cast<int>(wa.right - wa.left));
    const int wa_h = std::max(300, static_cast<int>(wa.bottom - wa.top));
    const UINT dpi = FlutterDesktopGetDpiForMonitor(mon);
    const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;

    // Default logical size 1060x720 scaled once to physical pixels, clamped to work area.
    const int margin = static_cast<int>(std::round(32.0 * scale));
    const int max_w = std::max(400, wa_w - margin);
    const int max_h = std::max(300, wa_h - margin);
    width = std::min(max_w, static_cast<int>(std::round(1060.0 * scale)));
    height = std::min(max_h, static_cast<int>(std::round(720.0 * scale)));
    x = wa.left + (wa_w - width) / 2;
    y = wa.top + (wa_h - height) / 2;
  }

  FlutterWindow window(project, start_minimized, saved.valid && saved.maximized);
  if (!window.CreatePhysical(kWindowTitle, x, y, width, height)) {
    ::CoUninitialize();
    if (mutex) ::CloseHandle(mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (mutex) {
    ::ReleaseMutex(mutex);
    ::CloseHandle(mutex);
  }
  ::ExitProcess(EXIT_SUCCESS);
}
