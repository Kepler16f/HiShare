use crate::ui::text::wide;
use std::path::{Path, PathBuf};
use windows_sys::Win32::Foundation::HWND;
use windows_sys::Win32::UI::Shell::ShellExecuteW;
use windows_sys::Win32::UI::WindowsAndMessaging::*;

use super::{alert, device_name, log_line, message_box, notify, set_dest};

pub fn open_or_pick_dest(owner: HWND) {
    let dest = crate::config::current();
    if dest.is_dir() {
        let text = dest.display().to_string();
        unsafe { open_folder(&text) };
        return;
    }
    log_line(&format!(
        "接收目录不存在：{}，弹选择框",
        dest.display()
    ));
    unsafe {

        let _ = windows_sys::Win32::System::Com::CoInitializeEx(
            std::ptr::null(),
            windows_sys::Win32::System::Com::COINIT_APARTMENTTHREADED as u32,
        );
        let Some(path) = pick_folder(owner) else {
            log_line("用户取消了重新选择接收目录");
            return;
        };
        let text = path.display().to_string();
        if let Err(e) = crate::config::set_dest(&path) {
            log_line(&format!("保存接收目录失败: {e}"));
        }
        if let Err(e) = std::fs::create_dir_all(&path) {
            log_line(&format!("创建接收目录失败: {e}"));
        }
        set_dest(&text);
        notify("接收目录已更新", &text);
        log_line(&format!("接收目录 -> {text}（原目录不存在）"));
        open_folder(&text);
    }
}

pub fn send_clipboard_now(owner: HWND) {
    let targets = crate::peers::selected();
    if targets.is_empty() {
        let hint = if crate::peers::wanted().is_empty() {
            "右键托盘图标 →「发送目标」里勾一台或多台，再发剪贴板。"
        } else {
            "勾着的设备当前都离线（15 秒没回发现包）。\n\
             在手机上打开「华为分享」并保持亮屏，它会自动回到目标里。"
        };
        alert("没有可用的发送目标", hint);
        return;
    }
    unsafe {
        let Some((path, summary)) = clipboard_file(owner) else {
            return;
        };
        match crate::dispatch::send_many(targets, vec![path], device_name()) {
            Ok(_) => notify("正在发送剪贴板", &summary),
            Err(e) => {
                message_box(owner, &e, MB_OK | MB_ICONWARNING);
            }
        }
    }
}

pub(super) unsafe fn open_folder(dest: &str) {
    if dest.is_empty() {
        return;
    }
    let op = wide("open");
    let path = wide(dest);
    ShellExecuteW(
        std::ptr::null_mut(),
        op.as_ptr(),
        path.as_ptr(),
        std::ptr::null(),
        std::ptr::null(),
        1,
    );
}

pub(super) unsafe fn open_file(path: &str) {
    if path.is_empty() {
        return;
    }
    let op = wide("open");
    let wide_path = wide(path);
    let r = ShellExecuteW(
        std::ptr::null_mut(),
        op.as_ptr(),
        wide_path.as_ptr(),
        std::ptr::null(),
        std::ptr::null(),
        1,
    ) as isize;
    if r > 32 {
        return;
    }
    let notepad = wide("notepad.exe");
    ShellExecuteW(
        std::ptr::null_mut(),
        notepad.as_ptr(),
        wide_path.as_ptr(),
        std::ptr::null(),
        std::ptr::null(),
        1,
    );
}

unsafe fn pick_folder(owner: HWND) -> Option<std::path::PathBuf> {
    use windows_sys::Win32::System::Com::CoTaskMemFree;
    use windows_sys::Win32::UI::Shell::{
        SHBrowseForFolderW, SHGetPathFromIDListW, BIF_NEWDIALOGSTYLE, BIF_RETURNONLYFSDIRS,
        BROWSEINFOW,
    };

    let mut display = [0u16; 260];
    let title = wide("选择接收文件夹");
    let mut info = BROWSEINFOW {
        hwndOwner: owner,
        pidlRoot: std::ptr::null_mut(),
        pszDisplayName: display.as_mut_ptr(),
        lpszTitle: title.as_ptr(),
        ulFlags: BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE,
        lpfn: None,
        lParam: 0,
        iImage: 0,
    };

    let pidl = SHBrowseForFolderW(&mut info);
    if pidl.is_null() {
        return None;
    }
    let mut buffer = [0u16; 1024];
    let ok = SHGetPathFromIDListW(pidl, buffer.as_mut_ptr());
    CoTaskMemFree(pidl as *const core::ffi::c_void);
    if ok == 0 {
        return None;
    }
    let len = buffer.iter().position(|&c| c == 0).unwrap_or(buffer.len());
    Some(std::path::PathBuf::from(String::from_utf16_lossy(
        &buffer[..len],
    )))
}

pub(super) unsafe fn choose_dir(owner: HWND) {
    let Some(path) = pick_folder(owner) else {
        return;
    };
    let text = path.display().to_string();
    if let Err(e) = crate::config::set_dest(&path) {
        log_line(&format!("保存接收目录失败: {e}"));
    }
    let _ = std::fs::create_dir_all(&path);
    set_dest(&text);
    notify("接收目录已更新", &text);
    log_line(&format!("接收目录 -> {text}"));
}

pub(super) unsafe fn clipboard_file(owner: HWND) -> Option<(PathBuf, String)> {
    let Some(text) = crate::clipboard::read_text() else {
        message_box(
            owner,
            "剪贴板里没有文本。\n\n目前只支持纯文本，图片和文件请用「发送文件到手机」。",
            MB_OK | MB_ICONINFORMATION,
        );
        return None;
    };
    let path = match crate::clipboard::write_temp(&text) {
        Ok(path) => path,
        Err(e) => {
            message_box(owner, &format!("写入临时文件失败：{e}"), MB_OK | MB_ICONERROR);
            return None;
        }
    };
    Some((path, crate::clipboard::preview(&text, 24)))
}

pub(super) unsafe fn send_clipboard(owner: HWND, peer: crate::peers::PeerInfo) {
    let Some((path, summary)) = clipboard_file(owner) else {
        return;
    };
    match crate::dispatch::send_to(peer, vec![path], device_name()) {
        Ok(_) => notify("正在发送剪贴板", &summary),
        Err(e) => {
            message_box(owner, &e, MB_OK | MB_ICONWARNING);
        }
    }
}

pub(super) unsafe fn pick_files(owner: HWND) -> Vec<PathBuf> {
    use windows_sys::Win32::UI::Controls::Dialogs::{
        GetOpenFileNameW, OFN_ALLOWMULTISELECT, OFN_EXPLORER, OFN_FILEMUSTEXIST, OFN_NOCHANGEDIR,
        OFN_PATHMUSTEXIST, OPENFILENAMEW,
    };

    let mut buffer = vec![0u16; 64 * 1024];
    let filter: Vec<u16> =
        "所有文件\0*.*\0图片\0*.jpg;*.jpeg;*.png;*.gif;*.webp;*.bmp\0视频\0*.mp4;*.mov;*.mkv\0\0"
            .encode_utf16()
            .collect();
    let title = wide("选择要发送的文件");
    let mut ofn: OPENFILENAMEW = std::mem::zeroed();
    ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
    ofn.hwndOwner = owner;
    ofn.lpstrFilter = filter.as_ptr();
    ofn.lpstrFile = buffer.as_mut_ptr();
    ofn.nMaxFile = buffer.len() as u32;
    ofn.lpstrTitle = title.as_ptr();
    ofn.Flags = OFN_ALLOWMULTISELECT
        | OFN_EXPLORER
        | OFN_FILEMUSTEXIST
        | OFN_PATHMUSTEXIST
        | OFN_NOCHANGEDIR;
    if GetOpenFileNameW(&mut ofn) == 0 {
        return Vec::new();
    }
    parse_multi(&buffer)
}

fn parse_multi(buffer: &[u16]) -> Vec<PathBuf> {
    let end = buffer.iter().position(|&c| c == 0).unwrap_or(0);
    let first = String::from_utf16_lossy(&buffer[..end]);
    let rest = &buffer[(end + 1).min(buffer.len())..];
    if rest.first().copied().unwrap_or(0) == 0 {
        return if first.is_empty() {
            Vec::new()
        } else {
            vec![PathBuf::from(first)]
        };
    }
    let dir = Path::new(&first);
    let mut names = Vec::new();
    let mut index = 0usize;
    while index < rest.len() && rest[index] != 0 {
        let len = rest[index..].iter().position(|&c| c == 0).unwrap_or(0);
        if len == 0 {
            break;
        }
        names.push(String::from_utf16_lossy(&rest[index..index + len]));
        index += len + 1;
    }
    names.into_iter().map(|name| dir.join(name)).collect()
}

pub(super) unsafe fn prompt_campus_probe(owner: HWND) {
    use windows_sys::Win32::Foundation::{LPARAM, LRESULT, RECT, WPARAM};
    use windows_sys::Win32::Graphics::Gdi::{
        GetStockObject, COLOR_BTNFACE, DEFAULT_GUI_FONT, HBRUSH,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;

    const ID_EDIT: isize = 201;
    const ID_OK: isize = 202;
    const ID_CLEAR: isize = 203;
    const ID_CANCEL: isize = 204;

    enum ProbeAction {
        None,
        Submit(String),
        Clear,
    }

    struct DialogState {
        edit: HWND,
        action: ProbeAction,
        done: bool,
    }

    unsafe extern "system" fn dlg_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut DialogState;
        match msg {
            WM_COMMAND => {
                let id = (wparam & 0xFFFF) as isize;
                if !ptr.is_null() {
                    let st = &mut *ptr;
                    match id {
                        ID_OK | 1 => {
                            let mut buf = [0u16; 256];
                            let n = GetWindowTextW(st.edit, buf.as_mut_ptr(), buf.len() as i32);
                            let text = if n > 0 {
                                String::from_utf16_lossy(&buf[..n as usize])
                            } else {
                                String::new()
                            };
                            st.action = ProbeAction::Submit(text);
                            st.done = true;
                            DestroyWindow(hwnd);
                            return 0;
                        }
                        ID_CLEAR => {
                            st.action = ProbeAction::Clear;
                            st.done = true;
                            DestroyWindow(hwnd);
                            return 0;
                        }
                        ID_CANCEL | 2 => {
                            st.action = ProbeAction::None;
                            st.done = true;
                            DestroyWindow(hwnd);
                            return 0;
                        }
                        _ => {}
                    }
                }
                0
            }
            WM_CLOSE => {
                if !ptr.is_null() {
                    (*ptr).done = true;
                }
                DestroyWindow(hwnd);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }

    let hinst = GetModuleHandleW(std::ptr::null());
    let cls_name = wide("HiShareCampusProbeDlg");
    let wc = WNDCLASSW {
        style: CS_HREDRAW | CS_VREDRAW,
        lpfnWndProc: Some(dlg_proc),
        cbClsExtra: 0,
        cbWndExtra: 0,
        hInstance: hinst,
        hIcon: std::ptr::null_mut(),
        hCursor: LoadCursorW(std::ptr::null_mut(), IDC_ARROW),
        hbrBackground: (COLOR_BTNFACE as usize + 1) as HBRUSH,
        lpszMenuName: std::ptr::null(),
        lpszClassName: cls_name.as_ptr(),
    };
    let _ = RegisterClassW(&wc);

    let w = 440i32;
    let h = 215i32;
    let sx = GetSystemMetrics(SM_CXSCREEN);
    let sy = GetSystemMetrics(SM_CYSCREEN);
    let x = ((sx - w) / 2).max(20);
    let y = ((sy - h) / 2).max(20);

    let dlg = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_DLGMODALFRAME,
        cls_name.as_ptr(),
        wide("校园网单播探测 IP / 网段").as_ptr(),
        WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_VISIBLE,
        x,
        y,
        w,
        h,
        owner,
        std::ptr::null_mut(),
        hinst,
        std::ptr::null(),
    );
    if dlg.is_null() {
        return;
    }

    let mut rc = RECT { left: 0, top: 0, right: 0, bottom: 0 };
    GetClientRect(dlg, &mut rc);
    let cw = (rc.right - rc.left).max(380);
    let font = GetStockObject(DEFAULT_GUI_FONT as i32);

    let prompt_lbl = CreateWindowExW(
        0,
        wide("STATIC").as_ptr(),
        wide("输入对方单 IP（如 10.195.12.88）或 /24 网段（如 10.195.12）：").as_ptr(),
        WS_CHILD | WS_VISIBLE,
        16,
        14,
        cw - 32,
        22,
        dlg,
        std::ptr::null_mut(),
        hinst,
        std::ptr::null(),
    );
    SendMessageW(prompt_lbl, WM_SETFONT, font as WPARAM, 1);

    let edit = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        wide("EDIT").as_ptr(),
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL as u32,
        16,
        42,
        cw - 32,
        26,
        dlg,
        ID_EDIT as HMENU,
        hinst,
        std::ptr::null(),
    );
    SendMessageW(edit, WM_SETFONT, font as WPARAM, 1);

    let saved_text = format!("已保存：{}", crate::discovery::probe_summary());
    let saved_lbl = CreateWindowExW(
        0,
        wide("STATIC").as_ptr(),
        wide(&saved_text).as_ptr(),
        WS_CHILD | WS_VISIBLE,
        16,
        78,
        cw - 32,
        42,
        dlg,
        std::ptr::null_mut(),
        hinst,
        std::ptr::null(),
    );
    SendMessageW(saved_lbl, WM_SETFONT, font as WPARAM, 1);

    let btn_y = (rc.bottom - rc.top - 42).max(126);
    let btn_clear = CreateWindowExW(
        0,
        wide("BUTTON").as_ptr(),
        wide("清空已保存").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        16,
        btn_y,
        96,
        28,
        dlg,
        ID_CLEAR as HMENU,
        hinst,
        std::ptr::null(),
    );
    SendMessageW(btn_clear, WM_SETFONT, font as WPARAM, 1);

    let btn_ok = CreateWindowExW(
        0,
        wide("BUTTON").as_ptr(),
        wide("开始探测").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON as u32,
        cw - 196,
        btn_y,
        86,
        28,
        dlg,
        ID_OK as HMENU,
        hinst,
        std::ptr::null(),
    );
    SendMessageW(btn_ok, WM_SETFONT, font as WPARAM, 1);

    let btn_cancel = CreateWindowExW(
        0,
        wide("BUTTON").as_ptr(),
        wide("取消").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        cw - 102,
        btn_y,
        86,
        28,
        dlg,
        ID_CANCEL as HMENU,
        hinst,
        std::ptr::null(),
    );
    SendMessageW(btn_cancel, WM_SETFONT, font as WPARAM, 1);

    let mut state = DialogState {
        edit,
        action: ProbeAction::None,
        done: false,
    };
    SetWindowLongPtrW(dlg, GWLP_USERDATA, &mut state as *mut DialogState as isize);
    SetForegroundWindow(dlg);
    windows_sys::Win32::UI::Input::KeyboardAndMouse::SetFocus(edit);

    let mut msg: MSG = std::mem::zeroed();
    while !state.done && GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
        if msg.message == WM_KEYDOWN && msg.wParam == 0x0D {
            SendMessageW(dlg, WM_COMMAND, ID_OK as WPARAM, 0);
            continue;
        }
        if msg.message == WM_KEYDOWN && msg.wParam == 0x1B {
            SendMessageW(dlg, WM_COMMAND, ID_CANCEL as WPARAM, 0);
            continue;
        }
        if IsDialogMessageW(dlg, &msg) == 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }

    match state.action {
        ProbeAction::Submit(raw) => {
            let trimmed = raw.trim();
            if trimmed.is_empty() {
                return;
            }
            match crate::discovery::add_probe_target(trimmed) {
                Ok(added) => {
                    if !crate::net::campus_mode() {
                        let _ = crate::net::set_campus_mode(true);
                    }
                    crate::discovery::request_campus_sweep();
                    log_line(&format!("[校园网] 添加单播探测目标：{added}"));
                    notify(
                        "正在跨网段单播探测",
                        &format!("已添加目标 {added} 并开启校园网跨网段支持，请稍候查看设备列表"),
                    );
                }
                Err(err) => {
                    message_box(owner, &err, MB_OK | MB_ICONWARNING);
                }
            }
        }
        ProbeAction::Clear => {
            crate::discovery::clear_probe_targets();
            log_line("[校园网] 已清空单播探测目标");
            notify("已清空探测目标", "所有手动保存的跨网段 IP / 网段均已清除");
        }
        ProbeAction::None => {}
    }
}
