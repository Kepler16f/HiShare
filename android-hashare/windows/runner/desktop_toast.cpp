#include "desktop_toast.h"

#include <shellapi.h>

#include <algorithm>
#include <cmath>
#include <vector>

namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus

#pragma warning(push, 0)
#include <gdiplus.h>
#pragma warning(pop)

namespace desktop_toast {
namespace {

constexpr wchar_t kToastClassName[] = L"hAshareFloatingToastWindow";
constexpr UINT_PTR kAnimTimerId = 1;
constexpr UINT kAnimIntervalMs = 16;
constexpr UINT kMaxToasts = 4;
constexpr DWORD kHoldDurationMs = 4500;
constexpr DWORD kFadeInMs = 180;
constexpr DWORD kFadeOutMs = 240;

struct ToastEntry {
  HWND hwnd = nullptr;
  HWND owner = nullptr;
  std::wstring title;
  std::wstring body;
  std::wstring open_path;
  bool is_error = false;
  bool dark = true;
  bool hovered = false;
  bool closing = false;
  int width = 340;
  int height = 88;
  float scale = 1.0f;
  ULONGLONG created_tick = 0;
  ULONGLONG hold_elapsed_ms = 0;
  ULONGLONG last_tick = 0;
  ULONGLONG close_tick = 0;
  BYTE current_alpha = 0;
};

ULONG_PTR g_gdiplus_token = 0;
bool g_class_registered = false;
bool g_dark_mode = true;
std::vector<ToastEntry*> g_toasts;

void EnsureGdiplus() {
  if (g_gdiplus_token != 0) return;
  Gdiplus::GdiplusStartupInput input;
  ::Gdiplus::GdiplusStartup(&g_gdiplus_token, &input, nullptr);
}

float GetScaleForScreen(HWND ref_hwnd) {
  UINT dpi = 96;
  if (ref_hwnd && ::IsWindow(ref_hwnd)) {
    dpi = ::GetDpiForWindow(ref_hwnd);
  } else {
    dpi = ::GetDpiForSystem();
  }
  if (dpi == 0) dpi = 96;
  return static_cast<float>(dpi) / 96.0f;
}

void AddRoundedRect(Gdiplus::GraphicsPath& path,
                    Gdiplus::RectF rect,
                    float radius) {
  float d = std::min(radius * 2.0f, std::min(rect.Width, rect.Height));
  path.Reset();
  if (d <= 0.5f) {
    path.AddRectangle(rect);
    return;
  }
  path.AddArc(rect.X, rect.Y, d, d, 180.0f, 90.0f);
  path.AddArc(rect.X + rect.Width - d, rect.Y, d, d, 270.0f, 90.0f);
  path.AddArc(rect.X + rect.Width - d, rect.Y + rect.Height - d, d, d, 0.0f, 90.0f);
  path.AddArc(rect.X, rect.Y + rect.Height - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

void LayoutToasts() {
  if (g_toasts.empty()) return;
  RECT wa{};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);

  int gap = static_cast<int>(std::round(10.0f * g_toasts.front()->scale));
  int margin = static_cast<int>(std::round(16.0f * g_toasts.front()->scale));
  int bottom_y = wa.bottom - margin;

  for (auto it = g_toasts.rbegin(); it != g_toasts.rend(); ++it) {
    ToastEntry* t = *it;
    if (!t || !::IsWindow(t->hwnd)) continue;
    int x = wa.right - margin - t->width;
    int y = bottom_y - t->height;
    ::SetWindowPos(t->hwnd, HWND_TOPMOST, x, y, t->width, t->height,
                   SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    bottom_y = y - gap;
  }
}

void RenderToast(ToastEntry* t, BYTE master_alpha) {
  if (!t || !::IsWindow(t->hwnd)) return;
  EnsureGdiplus();

  const int w = t->width;
  const int h = t->height;
  const float s = t->scale;

  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = w;
  bmi.bmiHeader.biHeight = -h;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP dib = ::CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib) {
    ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return;
  }

  HGDIOBJ old_bmp = ::SelectObject(mem_dc, dib);

  {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    const float pad = 4.0f * s;
    const float card_w = static_cast<float>(w) - pad * 2.0f;
    const float card_h = static_cast<float>(h) - pad * 2.0f;
    const float radius = 14.0f * s;

    // Subtle soft ambient halo around card
    for (int i = 3; i >= 1; --i) {
      float expand = static_cast<float>(i) * 1.1f * s;
      Gdiplus::RectF sr(pad - expand * 0.5f, pad - expand * 0.25f + 1.0f * s,
                        card_w + expand, card_h + expand);
      Gdiplus::GraphicsPath sp;
      AddRoundedRect(sp, sr, radius + expand * 0.4f);
      Gdiplus::SolidBrush sb(Gdiplus::Color(static_cast<BYTE>(16 / i), 0, 0, 0));
      g.FillPath(&sb, &sp);
    }

    Gdiplus::RectF card_rect(pad, pad, card_w, card_h);
    Gdiplus::GraphicsPath card_path;
    AddRoundedRect(card_path, card_rect, radius);

    const Gdiplus::Color bg_color = t->dark
        ? Gdiplus::Color(242, 26, 33, 48)
        : Gdiplus::Color(246, 250, 252, 255);
    const Gdiplus::Color border_color = t->hovered
        ? (t->dark ? Gdiplus::Color(92, 130, 178, 255) : Gdiplus::Color(96, 22, 119, 255))
        : (t->dark ? Gdiplus::Color(46, 255, 255, 255) : Gdiplus::Color(28, 15, 23, 42));
    const Gdiplus::Color accent_color = t->is_error
        ? Gdiplus::Color(255, 239, 68, 68)
        : Gdiplus::Color(255, 22, 119, 255);
    const Gdiplus::Color title_color = t->dark
        ? Gdiplus::Color(255, 244, 247, 252)
        : Gdiplus::Color(255, 17, 24, 39);
    const Gdiplus::Color body_color = t->dark
        ? Gdiplus::Color(220, 198, 208, 224)
        : Gdiplus::Color(220, 75, 85, 99);
    const Gdiplus::Color sub_color = t->dark
        ? Gdiplus::Color(220, 118, 174, 255)
        : Gdiplus::Color(220, 22, 119, 255);

    Gdiplus::SolidBrush bg_brush(bg_color);
    g.FillPath(&bg_brush, &card_path);

    // Clip to card interior for specular highlight and accent bar
    Gdiplus::Region prev_clip;
    g.GetClip(&prev_clip);
    g.SetClip(&card_path);

    // Accent strip on left edge
    Gdiplus::SolidBrush accent_brush(accent_color);
    g.FillRectangle(&accent_brush, card_rect.X, card_rect.Y, 4.0f * s, card_rect.Height);

    // Soft top highlight line
    Gdiplus::Pen top_hl(
        t->dark ? Gdiplus::Color(40, 255, 255, 255) : Gdiplus::Color(150, 255, 255, 255),
        1.0f * s);
    g.DrawLine(&top_hl, card_rect.X + radius * 0.5f, card_rect.Y + 0.8f * s,
               card_rect.X + card_rect.Width - radius * 0.5f, card_rect.Y + 0.8f * s);

    g.SetClip(&prev_clip);

    // Crisp outer rim
    Gdiplus::Pen border_pen(border_color, 1.0f * s);
    g.DrawPath(&border_pen, &card_path);

    // Icon badge
    const float badge_size = 22.0f * s;
    const float content_x = card_rect.X + 14.0f * s;
    const float title_y = card_rect.Y + 12.0f * s;
    Gdiplus::RectF badge_rect(content_x, title_y + 1.0f * s, badge_size, badge_size);
    Gdiplus::SolidBrush badge_bg(
        t->is_error
            ? Gdiplus::Color(36, 239, 68, 68)
            : Gdiplus::Color(36, 22, 119, 255));
    g.FillEllipse(&badge_bg, badge_rect);

    Gdiplus::Pen mark_pen(accent_color, 2.0f * s);
    mark_pen.SetStartCap(Gdiplus::LineCapRound);
    mark_pen.SetEndCap(Gdiplus::LineCapRound);
    if (t->is_error) {
      float cx = badge_rect.X + badge_size * 0.5f;
      float cy = badge_rect.Y + badge_size * 0.5f;
      float r = 4.2f * s;
      g.DrawLine(&mark_pen, cx - r, cy - r, cx + r, cy + r);
      g.DrawLine(&mark_pen, cx + r, cy - r, cx - r, cy + r);
    } else {
      float x0 = badge_rect.X + 6.0f * s;
      float y0 = badge_rect.Y + 11.2f * s;
      float x1 = badge_rect.X + 9.8f * s;
      float y1 = badge_rect.Y + 14.8f * s;
      float x2 = badge_rect.X + 16.2f * s;
      float y2 = badge_rect.Y + 7.5f * s;
      g.DrawLine(&mark_pen, x0, y0, x1, y1);
      g.DrawLine(&mark_pen, x1, y1, x2, y2);
    }

    // Typography
    Gdiplus::FontFamily font_family(L"Microsoft YaHei UI");
    Gdiplus::Font title_font(&font_family, 13.5f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::Font body_font(&font_family, 12.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::Font hint_font(&font_family, 11.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);

    const float text_x = content_x + badge_size + 10.0f * s;
    const float text_w = card_rect.X + card_rect.Width - text_x - 24.0f * s;

    Gdiplus::StringFormat sf;
    sf.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    sf.SetLineAlignment(Gdiplus::StringAlignmentNear);

    Gdiplus::SolidBrush title_brush(title_color);
    Gdiplus::RectF title_rect(text_x, title_y, text_w, 20.0f * s);
    sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
    g.DrawString(t->title.c_str(), -1, &title_font, title_rect, &sf, &title_brush);

    // Subtle close glyph (top-right)
    Gdiplus::Pen close_pen(
        t->dark ? Gdiplus::Color(150, 180, 192, 210) : Gdiplus::Color(150, 100, 116, 139),
        1.4f * s);
    close_pen.SetStartCap(Gdiplus::LineCapRound);
    close_pen.SetEndCap(Gdiplus::LineCapRound);
    float cx = card_rect.X + card_rect.Width - 15.0f * s;
    float cy = card_rect.Y + 15.0f * s;
    float cr = 3.6f * s;
    g.DrawLine(&close_pen, cx - cr, cy - cr, cx + cr, cy + cr);
    g.DrawLine(&close_pen, cx + cr, cy - cr, cx - cr, cy + cr);

    // Body text
    sf.SetFormatFlags(0);
    float body_y = title_y + 22.0f * s;
    float hint_reserve = t->open_path.empty() ? 10.0f * s : 24.0f * s;
    float body_h = std::max(18.0f * s, card_rect.Y + card_rect.Height - body_y - hint_reserve);
    Gdiplus::SolidBrush body_brush(body_color);
    Gdiplus::RectF body_rect(text_x, body_y, text_w + 10.0f * s, body_h);
    g.DrawString(t->body.c_str(), -1, &body_font, body_rect, &sf, &body_brush);

    if (!t->open_path.empty()) {
      Gdiplus::SolidBrush sub_brush(sub_color);
      Gdiplus::RectF hint_rect(text_x, card_rect.Y + card_rect.Height - 21.0f * s, text_w, 16.0f * s);
      sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
      g.DrawString(L"点击打开位置", -1, &hint_font, hint_rect, &sf, &sub_brush);
    }
  }

  POINT src_pt{0, 0};
  SIZE sz{w, h};
  BLENDFUNCTION bf{};
  bf.BlendOp = AC_SRC_OVER;
  bf.SourceConstantAlpha = master_alpha;
  bf.AlphaFormat = AC_SRC_ALPHA;

  ::UpdateLayeredWindow(t->hwnd, screen_dc, nullptr, &sz, mem_dc, &src_pt, 0, &bf, ULW_ALPHA);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(dib);
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

void MeasureToast(ToastEntry* t) {
  EnsureGdiplus();
  t->scale = GetScaleForScreen(t->owner);
  const float s = t->scale;
  t->width = static_cast<int>(std::round(344.0f * s));

  HDC screen_dc = ::GetDC(nullptr);
  {
    Gdiplus::Graphics g(screen_dc);
    Gdiplus::FontFamily font_family(L"Microsoft YaHei UI");
    Gdiplus::Font body_font(&font_family, 12.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    const float text_w = (344.0f - 8.0f - 14.0f - 22.0f - 10.0f - 14.0f) * s;
    Gdiplus::RectF layout(0, 0, text_w, 80.0f * s);
    Gdiplus::RectF bound;
    Gdiplus::StringFormat sf;
    g.MeasureString(t->body.c_str(), -1, &body_font, layout, &sf, &bound);
    float body_h = std::clamp(bound.Height, 18.0f * s, 54.0f * s);
    float extra = t->open_path.empty() ? 14.0f * s : 30.0f * s;
    t->height = static_cast<int>(std::round(8.0f * s + 12.0f * s + 22.0f * s + body_h + extra));
  }
  ::ReleaseDC(nullptr, screen_dc);
}

void DestroyToast(ToastEntry* t) {
  if (!t) return;
  auto it = std::find(g_toasts.begin(), g_toasts.end(), t);
  if (it != g_toasts.end()) {
    g_toasts.erase(it);
  }
  if (t->hwnd && ::IsWindow(t->hwnd)) {
    ::DestroyWindow(t->hwnd);
  }
  delete t;
  LayoutToasts();
}

LRESULT CALLBACK ToastWndProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  auto* t = reinterpret_cast<ToastEntry*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  switch (msg) {
    case WM_MOUSEMOVE:
      if (t && !t->hovered) {
        t->hovered = true;
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
        ::TrackMouseEvent(&tme);
        RenderToast(t, t->current_alpha);
      }
      return 0;

    case WM_MOUSELEAVE:
      if (t && t->hovered) {
        t->hovered = false;
        t->last_tick = ::GetTickCount64();
        RenderToast(t, t->current_alpha);
      }
      return 0;

    case WM_LBUTTONUP:
      if (t) {
        int px = static_cast<short>(LOWORD(lparam));
        int py = static_cast<short>(HIWORD(lparam));
        const int close_zone = static_cast<int>(std::round(28.0f * t->scale));
        const bool hit_close =
            (px >= t->width - close_zone) && (py <= close_zone);
        if (!hit_close) {
          if (!t->open_path.empty()) {
            ::ShellExecuteW(nullptr, L"open", t->open_path.c_str(), nullptr,
                            nullptr, SW_SHOWNORMAL);
          } else if (t->owner && ::IsWindow(t->owner)) {
            ::ShowWindow(t->owner, SW_SHOW);
            if (::IsIconic(t->owner)) {
              ::ShowWindow(t->owner, SW_RESTORE);
            }
            ::SetForegroundWindow(t->owner);
          }
        }
        t->closing = true;
        t->close_tick = ::GetTickCount64();
      }
      return 0;

    case WM_RBUTTONUP:
      if (t) {
        t->closing = true;
        t->close_tick = ::GetTickCount64();
      }
      return 0;

    case WM_TIMER:
      if (t && wparam == kAnimTimerId) {
        ULONGLONG now = ::GetTickCount64();
        ULONGLONG dt = now >= t->last_tick ? (now - t->last_tick) : 0;
        t->last_tick = now;

        BYTE alpha = 255;
        if (!t->closing) {
          ULONGLONG age = now - t->created_tick;
          if (age < kFadeInMs) {
            alpha = static_cast<BYTE>((age * 255) / kFadeInMs);
          } else if (!t->hovered) {
            t->hold_elapsed_ms += dt;
            if (t->hold_elapsed_ms >= kHoldDurationMs) {
              t->closing = true;
              t->close_tick = now;
            }
          }
        }
        if (t->closing) {
          ULONGLONG fade = now >= t->close_tick ? (now - t->close_tick) : 0;
          if (fade >= kFadeOutMs) {
            ::KillTimer(hwnd, kAnimTimerId);
            DestroyToast(t);
            return 0;
          }
          alpha = static_cast<BYTE>(255 - (fade * 255) / kFadeOutMs);
        }
        if (alpha != t->current_alpha) {
          t->current_alpha = alpha;
          RenderToast(t, alpha);
        }
      }
      return 0;

    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case WM_NCDESTROY:
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      return 0;
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

void RegisterToastClass() {
  if (g_class_registered) return;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = ToastWndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hCursor = ::LoadCursorW(nullptr, IDC_HAND);
  wc.lpszClassName = kToastClassName;
  ::RegisterClassExW(&wc);
  g_class_registered = true;
}

}  // namespace

void SetDarkMode(bool dark) {
  g_dark_mode = dark;
  for (ToastEntry* t : g_toasts) {
    if (t && ::IsWindow(t->hwnd)) {
      t->dark = dark;
      RenderToast(t, t->current_alpha);
    }
  }
}

void Show(HWND owner,
          const std::wstring& title,
          const std::wstring& body,
          bool is_error,
          const std::wstring& open_path) {
  RegisterToastClass();
  while (g_toasts.size() >= kMaxToasts) {
    ToastEntry* oldest = g_toasts.front();
    ::KillTimer(oldest->hwnd, kAnimTimerId);
    DestroyToast(oldest);
  }

  auto* t = new ToastEntry();
  t->owner = owner;
  t->title = title.empty() ? L"hAshare" : title;
  t->body = body;
  t->open_path = open_path;
  t->is_error = is_error;
  t->dark = g_dark_mode;
  t->created_tick = ::GetTickCount64();
  t->last_tick = t->created_tick;
  t->current_alpha = 20;

  MeasureToast(t);

  HWND hwnd = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kToastClassName,
      L"",
      WS_POPUP,
      0, 0, t->width, t->height,
      nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  if (!hwnd) {
    delete t;
    return;
  }

  t->hwnd = hwnd;
  ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(t));
  g_toasts.push_back(t);

  LayoutToasts();
  RenderToast(t, t->current_alpha);
  ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  ::SetTimer(hwnd, kAnimTimerId, kAnimIntervalMs, nullptr);
}

void Shutdown() {
  std::vector<ToastEntry*> copy = g_toasts;
  g_toasts.clear();
  for (ToastEntry* t : copy) {
    if (t && t->hwnd && ::IsWindow(t->hwnd)) {
      ::KillTimer(t->hwnd, kAnimTimerId);
      ::DestroyWindow(t->hwnd);
    }
    delete t;
  }
  if (g_gdiplus_token != 0) {
    ::Gdiplus::GdiplusShutdown(g_gdiplus_token);
    g_gdiplus_token = 0;
  }
}

}  // namespace desktop_toast
