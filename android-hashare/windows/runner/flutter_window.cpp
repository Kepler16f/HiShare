#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "desktop_toast.h"
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayCallbackMsg = WM_APP + 101;
constexpr UINT kQuitAppMsg = WM_APP + 102;
constexpr UINT kRestoreAppMsg = WM_APP + 103;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kMenuOpenWindow = 2001;
constexpr UINT_PTR kMenuOpenRecvDir = 2002;
constexpr UINT_PTR kMenuExitApp = 2003;
constexpr UINT_PTR kExitFallbackTimerId = 3001;
constexpr UINT_PTR kDropSubclassId = 1;

constexpr wchar_t kAutostartRegPath[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kAutostartValueName[] = L"hAshare";
constexpr wchar_t kWindowStateRegPath[] =
    L"Software\\Kepler16f\\hAshare\\Window";

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), len);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int len = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                  static_cast<int>(wide.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        out.data(), len, nullptr, nullptr);
  return out;
}

std::string GetStringArg(const flutter::EncodableMap* map,
                         const std::string& key) {
  if (!map) return "";
  auto it = map->find(flutter::EncodableValue(key));
  if (it != map->end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) {
      return *s;
    }
  }
  return "";
}

bool GetBoolArg(const flutter::EncodableMap* map, const std::string& key,
                bool fallback) {
  if (!map) return fallback;
  auto it = map->find(flutter::EncodableValue(key));
  if (it != map->end()) {
    if (const auto* b = std::get_if<bool>(&it->second)) {
      return *b;
    }
  }
  return fallback;
}

std::vector<std::string> PickItemsDialog(HWND owner, bool folders_only,
                                         bool allow_multi) {
  std::vector<std::string> results;
  IFileOpenDialog* dialog = nullptr;
  HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (FAILED(hr) || !dialog) return results;

  DWORD opts = 0;
  if (SUCCEEDED(dialog->GetOptions(&opts))) {
    opts |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
    if (folders_only) {
      opts |= FOS_PICKFOLDERS;
    } else {
      opts |= FOS_FILEMUSTEXIST;
    }
    if (allow_multi) {
      opts |= FOS_ALLOWMULTISELECT;
    }
    dialog->SetOptions(opts);
  }

  if (folders_only) {
    dialog->SetTitle(allow_multi ? L"选择要发送的文件夹" : L"选择文件保存目录");
  } else {
    dialog->SetTitle(L"选择要发送的文件");
  }

  if (SUCCEEDED(dialog->Show(owner))) {
    if (allow_multi) {
      IShellItemArray* items = nullptr;
      if (SUCCEEDED(dialog->GetResults(&items)) && items) {
        DWORD count = 0;
        items->GetCount(&count);
        for (DWORD i = 0; i < count; ++i) {
          IShellItem* item = nullptr;
          if (SUCCEEDED(items->GetItemAt(i, &item)) && item) {
            PWSTR path = nullptr;
            if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) &&
                path) {
              results.push_back(WideToUtf8(path));
              ::CoTaskMemFree(path);
            }
            item->Release();
          }
        }
        items->Release();
      }
    } else {
      IShellItem* item = nullptr;
      if (SUCCEEDED(dialog->GetResult(&item)) && item) {
        PWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) && path) {
          results.push_back(WideToUtf8(path));
          ::CoTaskMemFree(path);
        }
        item->Release();
      }
    }
  }

  dialog->Release();
  return results;
}

bool GetAutostartEnabled() {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kAutostartRegPath, 0, KEY_READ,
                      &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  LONG rc = ::RegQueryValueExW(key, kAutostartValueName, nullptr, &type,
                               nullptr, &size);
  ::RegCloseKey(key);
  return rc == ERROR_SUCCESS && (type == REG_SZ || type == REG_EXPAND_SZ) &&
         size > sizeof(wchar_t);
}

bool SetAutostartEnabled(bool enabled) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kAutostartRegPath, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH] = {};
    DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring cmd = L"\"";
      cmd += exe_path;
      cmd += L"\" --minimized";
      ok = ::RegSetValueExW(
               key, kAutostartValueName, 0, REG_SZ,
               reinterpret_cast<const BYTE*>(cmd.c_str()),
               static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t))) ==
           ERROR_SUCCESS;
    }
  } else {
    LONG rc = ::RegDeleteValueW(key, kAutostartValueName);
    ok = (rc == ERROR_SUCCESS || rc == ERROR_FILE_NOT_FOUND);
  }
  ::RegCloseKey(key);
  return ok;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized,
                             bool start_maximized)
    : project_(project),
      start_minimized_(start_minimized),
      start_maximized_(start_maximized),
      is_maximized_(start_maximized) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  taskbar_created_message_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  HWND flutter_view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view);
  ::DragAcceptFiles(GetHandle(), TRUE);
  if (::SetWindowSubclass(flutter_view, DropWindowProc, kDropSubclassId,
                          reinterpret_cast<DWORD_PTR>(this))) {
    ::DragAcceptFiles(flutter_view, TRUE);
  }

  SetupNativeChannel();
  SetupTrayIcon();
  CaptureNormalBounds();

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!start_minimized_) {
      if (start_maximized_) {
        this->ShowMaximized();
      } else {
        this->Show();
      }
    }
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  SaveWindowBounds();
  if (HWND hwnd = GetHandle()) {
    ::KillTimer(hwnd, kExitFallbackTimerId);
  }
  desktop_toast::Shutdown();
  RemoveTrayIcon();
  native_channel_.reset();
  if (flutter_controller_) {
    if (auto* view = flutter_controller_->view()) {
      if (HWND flutter_view = view->GetNativeWindow(); ::IsWindow(flutter_view)) {
        ::DragAcceptFiles(flutter_view, FALSE);
        ::RemoveWindowSubclass(flutter_view, DropWindowProc, kDropSubclassId);
      }
    }
    flutter_controller_ = nullptr;
  }
  pending_shared_files_.clear();
  shared_files_ready_ = false;
  Win32Window::OnDestroy();
}

void FlutterWindow::SetupTrayIcon() {
  if (tray_added_) return;
  if (!tray_data_.hWnd) {
    tray_data_.cbSize = sizeof(NOTIFYICONDATAW);
    tray_data_.hWnd = GetHandle();
    tray_data_.uID = kTrayIconId;
    tray_data_.uCallbackMessage = kTrayCallbackMsg;
    tray_data_.hIcon = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR));
    if (tray_data_.szTip[0] == L'\0') {
      ::wcsncpy_s(tray_data_.szTip, L"hAshare - 局域网快传", _TRUNCATE);
    }
  }
  tray_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_data_) ||
                ::Shell_NotifyIconW(NIM_MODIFY, &tray_data_);
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_data_);
  }
  if (tray_data_.hIcon) {
    ::DestroyIcon(tray_data_.hIcon);
  }
  tray_data_ = {};
  tray_added_ = false;
}

void FlutterWindow::RestoreFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (is_maximized_ && !::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOWMAXIMIZED);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
    if (::IsIconic(hwnd)) {
      ::ShowWindow(hwnd, SW_RESTORE);
    }
  }
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::SetDarkTitleBar(bool dark) {
  desktop_toast::SetDarkMode(dark);
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  BOOL value = dark ? TRUE : FALSE;
  // DWMWA_USE_IMMERSIVE_DARK_MODE = 20 (Windows 10 2004+ / Windows 11)
  ::DwmSetWindowAttribute(hwnd, 20, &value, sizeof(value));
}

void FlutterWindow::CaptureNormalBounds() {
  HWND hwnd = GetHandle();
  if (!hwnd || !::IsWindow(hwnd)) return;
  if (::IsIconic(hwnd)) return;
  if (::IsZoomed(hwnd)) {
    is_maximized_ = true;
    return;
  }
  RECT r{};
  if (::GetWindowRect(hwnd, &r)) {
    const int w = r.right - r.left;
    const int h = r.bottom - r.top;
    if (w >= 400 && h >= 300) {
      normal_bounds_ = r;
      has_normal_bounds_ = true;
      is_maximized_ = false;
    }
  }
}

void FlutterWindow::SaveWindowBounds() {
  CaptureNormalBounds();
  if (!has_normal_bounds_) return;
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kWindowStateRegPath, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  const DWORD dx = static_cast<DWORD>(normal_bounds_.left);
  const DWORD dy = static_cast<DWORD>(normal_bounds_.top);
  const DWORD dw = static_cast<DWORD>(normal_bounds_.right - normal_bounds_.left);
  const DWORD dh = static_cast<DWORD>(normal_bounds_.bottom - normal_bounds_.top);
  const DWORD dmax = is_maximized_ ? 1u : 0u;
  ::RegSetValueExW(key, L"X", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dx), sizeof(dx));
  ::RegSetValueExW(key, L"Y", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dy), sizeof(dy));
  ::RegSetValueExW(key, L"Width", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dw), sizeof(dw));
  ::RegSetValueExW(key, L"Height", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dh), sizeof(dh));
  ::RegSetValueExW(key, L"Maximized", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dmax), sizeof(dmax));
  ::RegCloseKey(key);
}

void FlutterWindow::RequestGracefulExit() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (force_quit_) {
    ::DestroyWindow(hwnd);
    return;
  }
  if (exit_requested_) {
    return;
  }
  exit_requested_ = true;
  if (native_channel_) {
    native_channel_->InvokeMethod("onRequestExit", nullptr);
    ::SetTimer(hwnd, kExitFallbackTimerId, 750, nullptr);
  } else {
    force_quit_ = true;
    ::DestroyWindow(hwnd);
  }
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  ::AppendMenuW(menu, MF_STRING, kMenuOpenWindow, L"打开 hAshare");
  if (!recv_dir_path_.empty()) {
    ::AppendMenuW(menu, MF_STRING, kMenuOpenRecvDir, L"打开接收文件夹");
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuExitApp, L"退出 hAshare");

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  UINT cmd = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd,
      nullptr);
  ::DestroyMenu(menu);

  if (cmd == kMenuOpenWindow) {
    RestoreFromTray();
  } else if (cmd == kMenuOpenRecvDir && !recv_dir_path_.empty()) {
    ::ShellExecuteW(nullptr, L"open", recv_dir_path_.c_str(), nullptr, nullptr,
                    SW_SHOWNORMAL);
  } else if (cmd == kMenuExitApp) {
    RequestGracefulExit();
  }
}

void FlutterWindow::SetupNativeChannel() {
  native_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.hashare.app/native",
          &flutter::StandardMethodCodec::GetInstance());

  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());

        if (method == "takePendingSharedFiles") {
          shared_files_ready_ = true;
          result->Success(flutter::EncodableValue(std::move(pending_shared_files_)));
          pending_shared_files_.clear();
          return;
        }

        if (method == "pickFiles") {
          auto paths = PickItemsDialog(GetHandle(), false, true);
          flutter::EncodableList list;
          for (const auto& p : paths) {
            list.emplace_back(p);
          }
          result->Success(flutter::EncodableValue(list));
          return;
        }

        if (method == "pickFolders") {
          auto paths = PickItemsDialog(GetHandle(), true, true);
          flutter::EncodableList list;
          for (const auto& p : paths) {
            list.emplace_back(p);
          }
          result->Success(flutter::EncodableValue(list));
          return;
        }

        if (method == "pickSaveDirectory") {
          auto paths = PickItemsDialog(GetHandle(), true, false);
          if (paths.empty()) {
            result->Success(flutter::EncodableValue());
            return;
          }
          recv_dir_path_ = Utf8ToWide(paths.front());
          flutter::EncodableMap out;
          out[flutter::EncodableValue("path")] =
              flutter::EncodableValue(paths.front());
          out[flutter::EncodableValue("label")] =
              flutter::EncodableValue(paths.front());
          result->Success(flutter::EncodableValue(out));
          return;
        }

        if (method == "setRecvDirPath") {
          recv_dir_path_ = Utf8ToWide(GetStringArg(args, "path"));
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "openFile" || method == "openFolder") {
          std::wstring wide = Utf8ToWide(GetStringArg(args, "path"));
          if (wide.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          HINSTANCE rc = ::ShellExecuteW(nullptr, L"open", wide.c_str(),
                                         nullptr, nullptr, SW_SHOWNORMAL);
          result->Success(flutter::EncodableValue(
              reinterpret_cast<INT_PTR>(rc) > 32));
          return;
        }

        if (method == "openUrl") {
          std::wstring wide = Utf8ToWide(GetStringArg(args, "url"));
          if (wide.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          HINSTANCE rc = ::ShellExecuteW(nullptr, L"open", wide.c_str(),
                                         nullptr, nullptr, SW_SHOWNORMAL);
          result->Success(flutter::EncodableValue(
              reinterpret_cast<INT_PTR>(rc) > 32));
          return;
        }

        if (method == "setWindowDarkMode") {
          SetDarkTitleBar(GetBoolArg(args, "dark", false));
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "setMinimizeToTray") {
          minimize_to_tray_ = GetBoolArg(args, "enabled", true);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "setTrayTooltip") {
          const std::wstring tip = Utf8ToWide(GetStringArg(args, "text"));
          ::wcsncpy_s(tray_data_.szTip, tip.c_str(), _TRUNCATE);
          if (tray_added_) {
            NOTIFYICONDATAW update = tray_data_;
            update.uFlags = NIF_TIP;
            ::Shell_NotifyIconW(NIM_MODIFY, &update);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "showTrayNotification") {
          std::wstring title = Utf8ToWide(GetStringArg(args, "title"));
          std::wstring body = Utf8ToWide(GetStringArg(args, "body"));
          bool is_error = GetBoolArg(args, "isError", false);
          std::wstring open_path = Utf8ToWide(GetStringArg(args, "path"));
          desktop_toast::Show(GetHandle(), title, body, is_error, open_path);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "bringToFront") {
          RestoreFromTray();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "getAutostart") {
          result->Success(flutter::EncodableValue(GetAutostartEnabled()));
          return;
        }

        if (method == "setAutostart") {
          bool ok = SetAutostartEnabled(GetBoolArg(args, "enabled", false));
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "exitApp") {
          result->Success(flutter::EncodableValue(true));
          force_quit_ = true;
          if (HWND hwnd = GetHandle()) {
            ::KillTimer(hwnd, kExitFallbackTimerId);
            ::PostMessageW(hwnd, kQuitAppMsg, 0, 0);
          }
          return;
        }

        result->NotImplemented();
      });
}

LRESULT CALLBACK FlutterWindow::DropWindowProc(HWND window, UINT message,
                                               WPARAM wparam, LPARAM lparam,
                                               UINT_PTR subclass_id,
                                               DWORD_PTR ref_data) {
  if (message == WM_DROPFILES) {
    auto* owner = reinterpret_cast<FlutterWindow*>(ref_data);
    owner->HandleFileDrop(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
  if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(window, DropWindowProc, subclass_id);
  }
  return ::DefSubclassProc(window, message, wparam, lparam);
}

void FlutterWindow::HandleFileDrop(HDROP drop) {
  flutter::EncodableList paths;
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT index = 0; index < count; ++index) {
    const UINT size = ::DragQueryFileW(drop, index, nullptr, 0);
    if (size == 0) continue;
    std::wstring path(size + 1, L'\0');
    if (::DragQueryFileW(drop, index, path.data(), size + 1) != size) continue;
    path.resize(size);
    auto utf8_path = WideToUtf8(path);
    if (!utf8_path.empty()) paths.emplace_back(std::move(utf8_path));
  }
  ::DragFinish(drop);
  if (paths.empty()) return;
  if (shared_files_ready_ && native_channel_) {
    native_channel_->InvokeMethod(
        "onSharedFiles",
        std::make_unique<flutter::EncodableValue>(std::move(paths)));
  } else {
    for (auto& path : paths) pending_shared_files_.push_back(std::move(path));
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (taskbar_created_message_ != 0 &&
      message == taskbar_created_message_) {
    if (!force_quit_) {
      tray_added_ = false;
      SetupTrayIcon();
    }
    return 0;
  }

  if (message == WM_DROPFILES) {
    HandleFileDrop(reinterpret_cast<HDROP>(wparam));
    return 0;
  }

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
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;

    case WM_GETMINMAXINFO: {
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      if (mmi) {
        UINT dpi = hwnd ? ::GetDpiForWindow(hwnd) : 96;
        if (dpi == 0) dpi = 96;
        mmi->ptMinTrackSize.x = static_cast<LONG>((640 * dpi) / 96);
        mmi->ptMinTrackSize.y = static_cast<LONG>((460 * dpi) / 96);
      }
      return 0;
    }

    case WM_ENTERSIZEMOVE:
      in_move_size_loop_ = true;
      break;

    case WM_EXITSIZEMOVE:
      in_move_size_loop_ = false;
      SaveWindowBounds();
      break;

    case WM_MOVE:
      if (!in_move_size_loop_ && ::IsWindowVisible(hwnd) && !::IsIconic(hwnd) &&
          !::IsZoomed(hwnd)) {
        CaptureNormalBounds();
      }
      break;

    case WM_SIZE:
      if (!in_move_size_loop_ && ::IsWindowVisible(hwnd)) {
        if (wparam == SIZE_MAXIMIZED) {
          is_maximized_ = true;
          SaveWindowBounds();
        } else if (wparam == SIZE_RESTORED) {
          CaptureNormalBounds();
          SaveWindowBounds();
        }
      }
      break;

    case kRestoreAppMsg:
      RestoreFromTray();
      return 0;

    case kQuitAppMsg:
      ::KillTimer(hwnd, kExitFallbackTimerId);
      force_quit_ = true;
      SaveWindowBounds();
      desktop_toast::Shutdown();
      RemoveTrayIcon();
      // Guard against GPU/ANGLE driver deadlocks during teardown.
      std::thread([]() {
        ::Sleep(1500);
        ::ExitProcess(EXIT_SUCCESS);
      }).detach();
      ::DestroyWindow(hwnd);
      return 0;

    case WM_TIMER:
      if (wparam == kExitFallbackTimerId) {
        ::KillTimer(hwnd, kExitFallbackTimerId);
        force_quit_ = true;
        ::PostMessageW(hwnd, kQuitAppMsg, 0, 0);
        return 0;
      }
      break;

    case WM_CLOSE:
      SaveWindowBounds();
      if (minimize_to_tray_ && !force_quit_ && tray_added_) {
        ::ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      if (!force_quit_ && native_channel_) {
        RequestGracefulExit();
        return 0;
      }
      break;

    case kTrayCallbackMsg: {
      UINT ev = LOWORD(lparam);
      if (ev == WM_LBUTTONUP || ev == WM_LBUTTONDBLCLK) {
        RestoreFromTray();
      } else if (ev == WM_RBUTTONUP || ev == WM_CONTEXTMENU) {
        ShowTrayContextMenu();
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
