#ifndef RUNNER_DESKTOP_TOAST_H_
#define RUNNER_DESKTOP_TOAST_H_

#include <windows.h>

#include <string>

namespace desktop_toast {

void SetDarkMode(bool dark);
void Show(HWND owner,
          const std::wstring& title,
          const std::wstring& body,
          bool is_error,
          const std::wstring& open_path);
void Shutdown();

}  // namespace desktop_toast

#endif  // RUNNER_DESKTOP_TOAST_H_
