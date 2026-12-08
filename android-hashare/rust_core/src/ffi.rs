use std::ffi::{CStr, CString};
use std::io::Read;
use std::net::{Ipv4Addr, TcpStream};
use std::os::raw::c_char;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU16, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use crate::channel::{Channel, Listener};
use crate::discovery;
use crate::transmit;

const CONFIRM_TIMEOUT_SECS: u64 = 30;
const DRAIN_MAX: usize = 64 * 1024;

struct PendingConfirm {
    id: u64,
    peer_ip: String,
    peer_name: String,
    file_count: u32,
    folders: u32,
    total_bytes: u64,
    created: Instant,
    decision: Arc<AtomicI32>,
}

struct Engine {
    running: AtomicBool,
    port: AtomicU16,
    auto_accept: AtomicBool,
    sweep_requested: AtomicBool,
    device_name: Mutex<String>,
    dest_dir: Mutex<PathBuf>,
    identity_short: Mutex<String>,
    probe_ips: Mutex<Vec<Ipv4Addr>>,
    pending_confirm: Mutex<Option<PendingConfirm>>,
    next_confirm_id: AtomicU64,
    events: Mutex<Vec<serde_json::Value>>,
    active_conns: Arc<AtomicUsize>,
}

impl Engine {
    fn new() -> Self {
        Self {
            running: AtomicBool::new(false),
            port: AtomicU16::new(discovery::PORT),
            auto_accept: AtomicBool::new(false),
            sweep_requested: AtomicBool::new(true),
            device_name: Mutex::new("hAshare Android".to_string()),
            dest_dir: Mutex::new(PathBuf::from(".")),
            identity_short: Mutex::new(String::new()),
            probe_ips: Mutex::new(Vec::new()),
            pending_confirm: Mutex::new(None),
            next_confirm_id: AtomicU64::new(1),
            events: Mutex::new(Vec::new()),
            active_conns: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn probe_ips_snapshot(&self) -> Vec<Ipv4Addr> {
        self.probe_ips
            .lock()
            .map(|v| v.clone())
            .unwrap_or_default()
    }

    fn save_probe_ips(&self) {
        let ips: Vec<String> = self
            .probe_ips_snapshot()
            .into_iter()
            .map(|ip| ip.to_string())
            .collect();
        let path = crate::store::path("probe_ips.json");
        if let Ok(text) = serde_json::to_string(&ips) {
            let _ = std::fs::write(path, text);
        }
    }

    fn load_probe_ips(&self) {
        let path = crate::store::path("probe_ips.json");
        let Ok(text) = std::fs::read_to_string(path) else {
            return;
        };
        let Ok(arr) = serde_json::from_str::<Vec<String>>(&text) else {
            return;
        };
        let parsed: Vec<Ipv4Addr> = arr
            .into_iter()
            .filter_map(|s| s.trim().parse::<Ipv4Addr>().ok())
            .take(32)
            .collect();
        if let Ok(mut guard) = self.probe_ips.lock() {
            *guard = parsed;
        }
    }

    fn device_name(&self) -> String {
        self.device_name
            .lock()
            .map(|s| s.clone())
            .unwrap_or_else(|_| "hAshare Android".to_string())
    }

    fn dest_dir(&self) -> PathBuf {
        self.dest_dir
            .lock()
            .map(|p| p.clone())
            .unwrap_or_else(|_| crate::config::current())
    }

    fn push_event(&self, ev: serde_json::Value) {
        if let Ok(mut list) = self.events.lock() {
            if list.len() >= 64 {
                list.remove(0);
            }
            list.push(ev);
        }
    }
}

fn engine() -> &'static Engine {
    static ENGINE: OnceLock<Engine> = OnceLock::new();
    ENGINE.get_or_init(Engine::new)
}

unsafe fn cstr_to_string(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok().map(|s| s.to_string())
}

fn string_to_c(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(cs) => cs.into_raw(),
        Err(_) => CString::new("{}").unwrap().into_raw(),
    }
}

fn long_ago(secs: u64) -> Instant {
    Instant::now()
        .checked_sub(Duration::from_secs(secs))
        .unwrap_or_else(Instant::now)
}

fn foreign_peer(peer: &str) -> bool {
    match peer.parse::<Ipv4Addr>() {
        Ok(ip) => !crate::net::allows(ip),
        Err(_) => false,
    }
}

struct ActivePermit(Arc<AtomicUsize>);
impl ActivePermit {
    fn acquire(counter: &Arc<AtomicUsize>) -> Self {
        counter.fetch_add(1, Ordering::Relaxed);
        Self(counter.clone())
    }
}
impl Drop for ActivePermit {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::Relaxed);
    }
}

#[derive(PartialEq, Eq, Clone, Copy)]
enum ProbeState {
    Alive,
    Eof,
    Reset,
}

fn probe_stream(stream: &TcpStream, sink: &mut Vec<u8>) -> ProbeState {
    let _ = stream.set_nonblocking(true);
    let mut reader = stream;
    let mut buf = [0u8; 8192];
    let mut state = ProbeState::Alive;
    loop {
        if sink.len() >= DRAIN_MAX {
            break;
        }
        match stream.peek(&mut buf) {
            Ok(0) => {
                state = ProbeState::Eof;
                break;
            }
            Ok(n) => {
                let n = n.min(buf.len());
                match reader.read(&mut buf[..n]) {
                    Ok(0) => {
                        state = ProbeState::Eof;
                        break;
                    }
                    Ok(k) => sink.extend_from_slice(&buf[..k]),
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => {
                        state = ProbeState::Reset;
                        break;
                    }
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => {
                state = ProbeState::Reset;
                break;
            }
        }
    }
    state
}

fn ask_confirm(
    peer_ip: &str,
    file_count: u32,
    folders: u32,
    total_bytes: u64,
    stream: Option<TcpStream>,
) -> (bool, Vec<u8>) {
    let eng = engine();
    if eng.auto_accept.load(Ordering::SeqCst) {
        return (true, Vec::new());
    }

    let id = eng.next_confirm_id.fetch_add(1, Ordering::SeqCst);
    let decision = Arc::new(AtomicI32::new(-1));
    let peer_name = crate::peers::name_for_host(peer_ip).unwrap_or_else(|| peer_ip.to_string());

    if let Ok(mut slot) = eng.pending_confirm.lock() {
        *slot = Some(PendingConfirm {
            id,
            peer_ip: peer_ip.to_string(),
            peer_name,
            file_count,
            folders,
            total_bytes,
            created: Instant::now(),
            decision: decision.clone(),
        });
    }

    let deadline = Instant::now() + Duration::from_secs(CONFIRM_TIMEOUT_SECS);
    let mut drained = Vec::new();
    let mut accepted = false;

    while Instant::now() < deadline {
        if !eng.running.load(Ordering::SeqCst) {
            break;
        }
        let d = decision.load(Ordering::SeqCst);
        if d == 1 {
            accepted = true;
            break;
        }
        if d == 0 {
            accepted = false;
            break;
        }
        if let Some(ref s) = stream {
            if probe_stream(s, &mut drained) != ProbeState::Alive {
                accepted = false;
                break;
            }
        }
        std::thread::sleep(Duration::from_millis(50));
    }

    if let Ok(mut slot) = eng.pending_confirm.lock() {
        if slot.as_ref().map(|p| p.id) == Some(id) {
            *slot = None;
        }
    }

    (accepted, drained)
}

fn spawn_advertiser(identity: String) {
    std::thread::Builder::new()
        .name("hashare-discovery".to_string())
        .spawn(move || {
            let eng = engine();
            let socket = match discovery::DiscoverySocket::bind() {
                Ok(s) => s,
                Err(e) => {
                    eng.push_event(serde_json::json!({
                        "kind": "info",
                        "title": "发现服务提示",
                        "body": format!("绑定 UDP {} 失败：{e}", discovery::PORT),
                        "timestamp_ms": crate::clock::now_millis(),
                    }));
                    return;
                }
            };

            let mut lans = crate::net::lans();
            let mut last_broadcast = long_ago(10);
            let mut last_answer: Vec<(String, Instant)> = Vec::new();
            let mut seen_hosts: Vec<String> = Vec::new();
            let mut last_query = long_ago(60);

            while eng.running.load(Ordering::SeqCst) {
                let port = eng.port.load(Ordering::SeqCst);
                let name = eng.device_name();

                if let Some((host, data)) = socket.recv() {
                    if let Ok(src) = host.parse::<Ipv4Addr>() {
                        let mine = lans.iter().any(|nic| nic.ip == src);
                        if !mine && discovery::is_discovery_packet(&data) {
                            if let Ok((peer, confirmable, message_id)) =
                                discovery::parse_discovery_beacon(&data, &host, &lans)
                            {
                                if peer.id.is_empty() || peer.id != identity {
                                    if confirmable {
                                        let _ = socket.transmit(
                                            &host,
                                            &discovery::discovery_ack(message_id),
                                        );
                                    }
                                    crate::peers::upsert(
                                        &peer.id,
                                        &peer.name,
                                        &peer.host,
                                        peer.port,
                                        &peer.kind,
                                        peer.accepts,
                                    );
                                    if !seen_hosts.iter().any(|h| *h == peer.host) {
                                        if seen_hosts.len() >= 32 {
                                            seen_hosts.remove(0);
                                        }
                                        seen_hosts.push(peer.host.clone());
                                    }

                                    let due = last_answer
                                        .iter()
                                        .find(|(h, _)| *h == host)
                                        .map(|(_, at)| at.elapsed() >= Duration::from_secs(2))
                                        .unwrap_or(true);
                                    if due {
                                        if let Some(slot) =
                                            last_answer.iter_mut().find(|(h, _)| *h == host)
                                        {
                                            slot.1 = Instant::now();
                                        } else {
                                            if last_answer.len() > 64 {
                                                last_answer.remove(0);
                                            }
                                            last_answer.push((host.clone(), Instant::now()));
                                        }
                                        if let Some(nic) = lans
                                            .iter()
                                            .find(|nic| nic.contains(src))
                                            .or_else(|| lans.first())
                                        {
                                            let me = nic.ip.to_string();
                                            let answer = discovery::discovery_beacon(
                                                &me, port, &identity, &name, false,
                                            );
                                            let _ = socket.transmit(&host, &answer);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                let force = discovery::take_scan_request();
                let do_sweep = eng.sweep_requested.swap(false, Ordering::SeqCst);
                if force || do_sweep || last_broadcast.elapsed() >= Duration::from_millis(900) {
                    lans = crate::net::lans();
                    let probe_targets = eng.probe_ips_snapshot();

                    for nic in &lans {
                        let be = nic.ip.to_string();
                        let beacon =
                            discovery::discovery_beacon(&be, port, &identity, &name, true);
                        let _ = socket.send(nic.broadcast, &beacon);

                        // Unicast probe saved/manual campus target IPs every cycle
                        for target_ip in &probe_targets {
                            if *target_ip != nic.ip {
                                let _ = socket.send(*target_ip, &beacon);
                            }
                        }
                    }

                    // Campus Wi-Fi APs often drop L2 broadcast/multicast while allowing unicast.
                    // On explicit refresh or startup, rapidly unicast-sweep the local /24 subnet.
                    if (force || do_sweep) && crate::net::campus_mode() {
                        if let Some(primary) = lans.first() {
                            let oct = primary.ip.octets();
                            let be = primary.ip.to_string();
                            let beacon =
                                discovery::discovery_beacon(&be, port, &identity, &name, true);
                            let query = discovery::advertisement_query_harmony(
                                &be, port, &identity, &name,
                            );
                            for host_octet in 1u8..=254u8 {
                                if !eng.running.load(Ordering::SeqCst) {
                                    break;
                                }
                                if host_octet == oct[3] {
                                    continue;
                                }
                                let dst = Ipv4Addr::new(oct[0], oct[1], oct[2], host_octet);
                                let _ = socket.send(dst, &beacon);
                                let _ = socket.send(dst, &query);
                                if host_octet % 24 == 0 {
                                    std::thread::sleep(Duration::from_millis(2));
                                }
                            }
                        }
                    }

                    let query_every = if seen_hosts.is_empty() {
                        Duration::from_millis(1500)
                    } else {
                        Duration::from_secs(10)
                    };
                    if force || do_sweep || last_query.elapsed() >= query_every {
                        for nic in &lans {
                            let be = nic.ip.to_string();
                            let query = discovery::advertisement_query_harmony(
                                &be, port, &identity, &name,
                            );
                            let _ = socket.send(nic.broadcast, &query);
                            for target_ip in &probe_targets {
                                if *target_ip != nic.ip {
                                    let _ = socket.send(*target_ip, &query);
                                }
                            }
                        }
                        last_query = Instant::now();
                    }
                    last_broadcast = Instant::now();
                }
            }
        })
        .ok();
}

fn serve_one(
    channel: &mut Channel,
    private: &rsa::RsaPrivateKey,
    dest: &std::path::Path,
    name: &str,
) {
    let eng = engine();
    let mut session = match crate::receive::accept_connection(
        channel,
        private,
        true,
        Duration::from_secs(30),
    ) {
        Ok(s) => s,
        Err(_) => return,
    };

    let (accepted, drained) = ask_confirm(
        &session.peer,
        session.file_count,
        session.folders,
        session.total_bytes,
        channel.try_clone_stream().ok(),
    );
    session.accepted = accepted;
    crate::receive::record_drained(channel, &session, drained);

    let peer_label =
        crate::peers::name_for_host(&session.peer).unwrap_or_else(|| session.peer.clone());

    match crate::receive::run_session(&session, channel, dest, name, Duration::from_secs(600)) {
        Ok(_) if !session.accepted => {
            eng.push_event(serde_json::json!({
                "kind": "recv_rejected",
                "title": "已拒绝接收",
                "body": format!("已拒绝来自 {peer_label} 的文件"),
                "timestamp_ms": crate::clock::now_millis(),
            }));
        }
        Ok(result) => {
            #[cfg(not(windows))]
            for clip_text in crate::receive::take_pending_clips() {
                eng.push_event(serde_json::json!({
                    "kind": "clip",
                    "title": format!("收到来自 {peer_label} 的文本"),
                    "body": format!("已复制到剪贴板（{} 字）", clip_text.chars().count()),
                    "clip_text": clip_text,
                    "timestamp_ms": crate::clock::now_millis(),
                }));
            }

            let saved_paths: Vec<String> = result
                .saved
                .iter()
                .map(|p| p.display().to_string())
                .collect();

            if !saved_paths.is_empty() {
                eng.push_event(serde_json::json!({
                    "kind": "recv_ok",
                    "title": "接收完成",
                    "body": format!(
                        "来自 {}：{} 个文件（{}）",
                        peer_label,
                        saved_paths.len(),
                        crate::human::bytes(result.bytes)
                    ),
                    "saved_paths": saved_paths,
                    "bytes": result.bytes,
                    "timestamp_ms": crate::clock::now_millis(),
                }));
            }
        }
        Err(e) => {
            if session.accepted {
                eng.push_event(serde_json::json!({
                    "kind": "recv_err",
                    "title": e.kind().title_for(true),
                    "body": format!("{peer_label}：{}", e.user_message()),
                    "timestamp_ms": crate::clock::now_millis(),
                }));
            }
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn hashare_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = CString::from_raw(ptr);
    }
}

#[no_mangle]
pub unsafe extern "C" fn hashare_init(
    data_dir: *const c_char,
    dest_dir: *const c_char,
    device_name: *const c_char,
    tz_offset_secs: i64,
) -> i32 {
    let eng = engine();
    if let Some(dir) = cstr_to_string(data_dir) {
        if !dir.trim().is_empty() {
            crate::store::set_home(PathBuf::from(dir.trim()));
        }
    }
    #[cfg(not(windows))]
    crate::clock::set_local_offset_secs(tz_offset_secs);

    if let Some(dest) = cstr_to_string(dest_dir) {
        if !dest.trim().is_empty() {
            let p = PathBuf::from(dest.trim());
            let _ = std::fs::create_dir_all(&p);
            if let Ok(mut slot) = eng.dest_dir.lock() {
                *slot = p.clone();
            }
            let _ = crate::config::set_dest(&p);
        }
    }

    if let Some(name) = cstr_to_string(device_name) {
        let trimmed = name.trim();
        if !trimmed.is_empty() {
            if let Ok(mut slot) = eng.device_name.lock() {
                *slot = trimmed.to_string();
            }
        }
    }

    eng.auto_accept
        .store(crate::config::auto_accept(), Ordering::SeqCst);
    eng.load_probe_ips();

    if let Ok(private) = transmit::load_or_create_identity(None) {
        if let Ok(der) = crate::crypto::public_der(&private) {
            if let Ok(id) = crate::identity_v2(&der) {
                if let Ok(mut slot) = eng.identity_short.lock() {
                    *slot = id;
                }
            }
        }
    }

    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_set_nics(nics_json: *const c_char) -> i32 {
    let Some(raw) = cstr_to_string(nics_json) else {
        return -1;
    };
    let Ok(val) = serde_json::from_str::<serde_json::Value>(&raw) else {
        return -2;
    };
    let Some(arr) = val.as_array() else {
        return -3;
    };
    let mut rows: Vec<(u32, u32)> = Vec::new();
    for item in arr {
        let Some(ip_str) = item.get("ip").and_then(|v| v.as_str()) else {
            continue;
        };
        let Some(mask_str) = item.get("mask").and_then(|v| v.as_str()) else {
            continue;
        };
        let (Ok(ip), Ok(mask)) = (ip_str.parse::<Ipv4Addr>(), mask_str.parse::<Ipv4Addr>()) else {
            continue;
        };
        rows.push((
            u32::from_ne_bytes(ip.octets()),
            u32::from_ne_bytes(mask.octets()),
        ));
    }
    #[cfg(not(windows))]
    crate::net::set_external_nics(&rows);
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_set_device_name(name: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(name) else {
        return -1;
    };
    let trimmed = s.trim();
    if trimmed.is_empty() {
        return -2;
    }
    if let Ok(mut slot) = engine().device_name.lock() {
        *slot = trimmed.to_string();
    }
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_set_dest_dir(dest_dir: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(dest_dir) else {
        return -1;
    };
    let p = PathBuf::from(s.trim());
    if std::fs::create_dir_all(&p).is_err() {
        return -2;
    }
    if let Ok(mut slot) = engine().dest_dir.lock() {
        *slot = p.clone();
    }
    let _ = crate::config::set_dest(&p);
    0
}

#[no_mangle]
pub extern "C" fn hashare_set_auto_accept(on: i32) -> i32 {
    let enabled = on != 0;
    engine().auto_accept.store(enabled, Ordering::SeqCst);
    let _ = crate::config::set_auto_accept(enabled);
    0
}

#[no_mangle]
pub extern "C" fn hashare_start_service(port: u16) -> i32 {
    let eng = engine();
    if eng.running.swap(true, Ordering::SeqCst) {
        return 0;
    }
    let listen_port = if port == 0 { discovery::PORT } else { port };
    eng.port.store(listen_port, Ordering::SeqCst);

    let private = match transmit::load_or_create_identity(None) {
        Ok(k) => k,
        Err(_) => {
            eng.running.store(false, Ordering::SeqCst);
            return -1;
        }
    };
    let public_der = crate::crypto::public_der(&private).unwrap_or_default();
    let identity = crate::identity_v2(&public_der).unwrap_or_default();
    if let Ok(mut slot) = eng.identity_short.lock() {
        *slot = identity.clone();
    }

    let listener = match Listener::bind("0.0.0.0", listen_port) {
        Ok(l) => l,
        Err(e) => {
            eng.running.store(false, Ordering::SeqCst);
            eng.push_event(serde_json::json!({
                "kind": "info",
                "title": "监听启动失败",
                "body": format!("无法监听端口 {listen_port}：{e}"),
                "timestamp_ms": crate::clock::now_millis(),
            }));
            return -2;
        }
    };

    eng.port.store(listener.port, Ordering::SeqCst);
    spawn_advertiser(identity);

    std::thread::Builder::new()
        .name("hashare-tcp-accept".to_string())
        .spawn(move || {
            let eng = engine();
            const MAX_CONCURRENT: usize = 16;
            while eng.running.load(Ordering::SeqCst) {
                let mut channel = match listener.accept(Duration::from_millis(500)) {
                    Ok(c) => c,
                    Err(_) => continue,
                };
                if !eng.running.load(Ordering::SeqCst) {
                    break;
                }
                let peer = channel.peer().to_string();
                if foreign_peer(&peer) {
                    continue;
                }
                if eng.active_conns.load(Ordering::Relaxed) >= MAX_CONCURRENT {
                    continue;
                }
                let dest = eng.dest_dir();
                let name = eng.device_name();
                let key = private.clone();
                let permit = ActivePermit::acquire(&eng.active_conns);

                let _ = std::thread::Builder::new()
                    .name("hashare-recv".to_string())
                    .spawn(move || {
                        let _permit = permit;
                        serve_one(&mut channel, &key, &dest, &name);
                    });
            }
        })
        .ok();

    0
}

#[no_mangle]
pub extern "C" fn hashare_stop_service() -> i32 {
    let eng = engine();
    eng.running.store(false, Ordering::SeqCst);
    if let Ok(mut slot) = eng.pending_confirm.lock() {
        if let Some(p) = slot.as_ref() {
            p.decision.store(0, Ordering::SeqCst);
        }
        *slot = None;
    }
    0
}

#[no_mangle]
pub extern "C" fn hashare_trigger_scan() -> i32 {
    engine().sweep_requested.store(true, Ordering::SeqCst);
    discovery::request_scan();
    0
}

#[no_mangle]
pub extern "C" fn hashare_set_campus_mode(on: i32) -> i32 {
    crate::net::set_campus_mode(on != 0);
    if on != 0 {
        engine().sweep_requested.store(true, Ordering::SeqCst);
        discovery::request_scan();
    }
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_probe_ip(ip: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(ip) else {
        return -1;
    };
    let Ok(addr) = s.trim().parse::<Ipv4Addr>() else {
        return -2;
    };
    let eng = engine();
    if let Ok(mut list) = eng.probe_ips.lock() {
        if !list.contains(&addr) {
            if list.len() >= 32 {
                list.remove(0);
            }
            list.push(addr);
        }
    }
    eng.save_probe_ips();
    discovery::request_scan();
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_remove_probe_ip(ip: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(ip) else {
        return -1;
    };
    let Ok(addr) = s.trim().parse::<Ipv4Addr>() else {
        return -2;
    };
    let eng = engine();
    if let Ok(mut list) = eng.probe_ips.lock() {
        list.retain(|x| *x != addr);
    }
    eng.save_probe_ips();
    0
}

#[no_mangle]
pub extern "C" fn hashare_respond_confirm(confirm_id: u64, accept: i32) -> i32 {
    let eng = engine();
    if let Ok(slot) = eng.pending_confirm.lock() {
        if let Some(p) = slot.as_ref() {
            if p.id == confirm_id {
                p.decision.store(if accept != 0 { 1 } else { 0 }, Ordering::SeqCst);
                return 0;
            }
        }
    }
    -1
}

#[no_mangle]
pub extern "C" fn hashare_cancel_recv() -> i32 {
    crate::receive::request_cancel_recv();
    0
}

#[no_mangle]
pub extern "C" fn hashare_cancel_send() -> i32 {
    crate::outbound::request_cancel_send();
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_send_files(
    host: *const c_char,
    port: u16,
    paths_json: *const c_char,
) -> i32 {
    let Some(host_str) = cstr_to_string(host) else {
        return -1;
    };
    let Some(raw) = cstr_to_string(paths_json) else {
        return -2;
    };
    let Ok(val) = serde_json::from_str::<serde_json::Value>(&raw) else {
        return -3;
    };
    let Some(arr) = val.as_array() else {
        return -4;
    };
    let paths: Vec<PathBuf> = arr
        .iter()
        .filter_map(|v| v.as_str().map(PathBuf::from))
        .filter(|p| p.exists())
        .collect();
    if paths.is_empty() {
        return -5;
    }

    let eng = engine();
    let display_name = eng.device_name();
    let target_port = if port == 0 { discovery::PORT } else { port };

    let spawned = std::thread::Builder::new()
        .name("hashare-send".to_string())
        .spawn(move || {
            let eng = engine();
            let target_name =
                crate::peers::name_for_host(&host_str).unwrap_or_else(|| host_str.clone());
            crate::progress::set_target(&target_name);
            let log = |_line: &str| {};
            match crate::outbound::transmit(&host_str, target_port, &paths, &display_name, &log) {
                Ok(report) => {
                    eng.push_event(serde_json::json!({
                        "kind": "send_ok",
                        "title": "发送完成",
                        "body": format!(
                            "已发送给 {}：{} 个文件（{}）",
                            target_name,
                            report.files.len(),
                            crate::human::bytes(report.bytes)
                        ),
                        "files": report.files,
                        "bytes": report.bytes,
                        "timestamp_ms": crate::clock::now_millis(),
                    }));
                }
                Err(e) => {
                    eng.push_event(serde_json::json!({
                        "kind": "send_err",
                        "title": e.kind().title(),
                        "body": format!("{target_name}：{}", e.user_message()),
                        "timestamp_ms": crate::clock::now_millis(),
                    }));
                }
            }
        });

    if spawned.is_ok() { 0 } else { -6 }
}

#[no_mangle]
pub extern "C" fn hashare_poll_state() -> *mut c_char {
    let eng = engine();

    let local_ips: Vec<String> = crate::net::lans()
        .into_iter()
        .map(|n| n.ip.to_string())
        .collect();

    let peers: Vec<serde_json::Value> = crate::peers::snapshot()
        .into_iter()
        .map(|p| {
            let is_online = crate::peers::online(&p);
            serde_json::json!({
                "id": p.id,
                "short_id": crate::peers::short_id(&p.id),
                "name": p.name,
                "host": p.host,
                "port": p.port,
                "kind": p.kind,
                "online": is_online,
                "accepts": p.accepts,
                "seen_secs_ago": p.seen.elapsed().as_secs(),
            })
        })
        .collect();

    let pending_confirm = eng
        .pending_confirm
        .lock()
        .ok()
        .and_then(|slot| {
            slot.as_ref().map(|p| {
                let elapsed = p.created.elapsed().as_secs();
                let rem = CONFIRM_TIMEOUT_SECS.saturating_sub(elapsed);
                serde_json::json!({
                    "id": p.id,
                    "peer_ip": p.peer_ip,
                    "peer_name": p.peer_name,
                    "file_count": p.file_count,
                    "folders": p.folders,
                    "total_bytes": p.total_bytes,
                    "remaining_secs": rem,
                })
            })
        })
        .unwrap_or(serde_json::Value::Null);

    let active_transfers: Vec<serde_json::Value> = crate::progress::snapshot()
        .into_iter()
        .map(|t| {
            serde_json::json!({
                "outgoing": t.outgoing,
                "target": t.target,
                "label": t.label,
                "files": t.files,
                "written": t.written,
                "total": t.total,
                "speed_kb": t.speed_kb,
                "state": t.state,
            })
        })
        .collect();

    let events = eng
        .events
        .lock()
        .map(|mut list| std::mem::take(&mut *list))
        .unwrap_or_default();

    let identity_short = eng
        .identity_short
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default();

    let probe_ips: Vec<String> = eng
        .probe_ips_snapshot()
        .into_iter()
        .map(|ip| ip.to_string())
        .collect();

    let payload = serde_json::json!({
        "running": eng.running.load(Ordering::SeqCst),
        "port": eng.port.load(Ordering::SeqCst),
        "device_name": eng.device_name(),
        "dest_dir": eng.dest_dir().display().to_string(),
        "auto_accept": eng.auto_accept.load(Ordering::SeqCst),
        "campus_mode": crate::net::campus_mode(),
        "probe_ips": probe_ips,
        "local_ips": local_ips,
        "identity_short": identity_short,
        "peers": peers,
        "pending_confirm": pending_confirm,
        "active_transfers": active_transfers,
        "events": events,
    });

    string_to_c(payload.to_string())
}

#[no_mangle]
pub extern "C" fn hashare_get_history() -> *mut c_char {
    let path = crate::history::log_file();
    let content = std::fs::read_to_string(&path).unwrap_or_default();
    let mut rows: Vec<serde_json::Value> = content
        .lines()
        .skip(1)
        .filter(|l| !l.trim().is_empty())
        .map(|line| {
            let parts: Vec<&str> = line.split('\t').collect();
            let get = |i: usize| parts.get(i).copied().unwrap_or("").to_string();
            let raw_peer = get(2);
            let clean_host = match raw_peer.rsplit_once(':') {
                Some((h, port)) if !h.is_empty() && port.chars().all(|c| c.is_ascii_digit()) => h,
                _ => raw_peer.as_str(),
            };
            let display_peer = crate::peers::name_for_host(clean_host)
                .filter(|n| !n.trim().is_empty())
                .unwrap_or_else(|| clean_host.to_string());
            serde_json::json!({
                "time": get(0),
                "direction": get(1),
                "peer": display_peer,
                "status": get(3),
                "count": get(4),
                "size": get(5),
                "elapsed": get(6),
                "speed": get(7),
                "files": get(8),
                "note": get(9),
            })
        })
        .collect();
    rows.reverse();
    string_to_c(serde_json::Value::Array(rows).to_string())
}

#[no_mangle]
pub extern "C" fn hashare_clear_history() -> i32 {
    let path = crate::history::log_file();
    let _ = std::fs::remove_file(&path);
    0
}
