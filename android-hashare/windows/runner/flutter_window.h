#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_minimized = false,
                         bool start_maximized = false);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupNativeChannel();
  void SetupTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayContextMenu();
  void RestoreFromTray();
  void SetDarkTitleBar(bool dark);
  void RequestGracefulExit();
  void CaptureNormalBounds();
  void SaveWindowBounds();
  void HandleFileDrop(HDROP drop);
  static LRESULT CALLBACK DropWindowProc(HWND window, UINT message,
                                         WPARAM wparam, LPARAM lparam,
                                         UINT_PTR subclass_id,
                                         DWORD_PTR ref_data);

  flutter::DartProject project_;
  bool start_minimized_ = false;
  bool start_maximized_ = false;
  bool minimize_to_tray_ = true;
  bool force_quit_ = false;
  bool exit_requested_ = false;
  bool tray_added_ = false;
  UINT taskbar_created_message_ = 0;
  bool has_normal_bounds_ = false;
  bool is_maximized_ = false;
  bool in_move_size_loop_ = false;
  RECT normal_bounds_{};
  NOTIFYICONDATAW tray_data_{};
  std::wstring recv_dir_path_;
  bool shared_files_ready_ = false;
  flutter::EncodableList pending_shared_files_;

  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      native_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
