// Standalone Win32 regression test. Link win32_window.cpp, flutter_windows.dll.lib,
// comctl32, dwmapi, advapi32 and user32. Neither window needs to be visible.
#include "win32_window.h"

#include <commctrl.h>
#include <cassert>
#include <cstdio>

static int sizes = 0;

static LRESULT CALLBACK CountSizes(HWND hwnd, UINT message, WPARAM wp,
                                   LPARAM lp, UINT_PTR, DWORD_PTR) {
  if (message == WM_SIZE) ++sizes;
  return DefSubclassProc(hwnd, message, wp, lp);
}

int main() {
  Win32Window frame;
  if (!frame.CreatePhysical(L"Resize test", 0, 0, 720, 480)) return 1;
  HWND parent = frame.GetHandle();
  HWND child = CreateWindowW(L"STATIC", L"", WS_CHILD, 0, 0, 1, 1, parent,
                             nullptr, GetModuleHandle(nullptr), nullptr);
  if (!child || !SetWindowSubclass(child, CountSizes, 1, 0)) return 2;
  frame.SetChildContent(child);
  auto resize = [parent](int width) {
    SetWindowPos(parent, nullptr, 0, 0, width, 520,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  };
  auto aligned = [&]() {
    RECT a = frame.GetClientArea(), b{};
    return GetClientRect(child, &b) && EqualRect(&a, &b);
  };
  sizes = 0;
  SendMessage(parent, WM_ENTERSIZEMOVE, 0, 0);
  for (int i = 0; i < 120; ++i) resize(760 + i);
  SendMessage(parent, WM_EXITSIZEMOVE, 0, 0);
  std::printf("120 updates -> %d child resizes\n", sizes);
  assert(sizes > 0 && sizes < 120);
  assert(aligned());

  // Stop moving without releasing the mouse. The trailing timer must catch up.
  SendMessage(parent, WM_ENTERSIZEMOVE, 0, 0);
  resize(730);
  resize(740);
  const auto deadline = GetTickCount64() + 500;
  while (!aligned() && GetTickCount64() < deadline) {
    MSG msg{};
    while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessage(&msg);
    Sleep(1);
  }
  assert(aligned());
  SendMessage(parent, WM_EXITSIZEMOVE, 0, 0);
  resize(850);
  assert(aligned());
  const int previous = sizes;
  SendMessage(parent, WM_SIZE, SIZE_RESTORED, 0);
  SendMessage(parent, WM_SIZE, SIZE_MINIMIZED, 0);
  assert(sizes == previous);
  return 0;
}
