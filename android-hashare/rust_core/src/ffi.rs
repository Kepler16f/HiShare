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

struct PendingP2p {
    id: u64,
    ssid: String,
    passphrase: String,
    go_ip: String,
}

struct P2pResult {
    id: u64,
    ok: bool,
    local_ip: String,
    error: String,
}

struct Engine {
    running: AtomicBool,
    discovery_alive: AtomicBool,
    tcp_alive: AtomicBool,
    port: AtomicU16,
    udp_port: AtomicU16,
    udp_bound_port: AtomicU16,
    udp_fallback: AtomicBool,
    auto_accept: AtomicBool,
    sweep_requested: AtomicBool,
    quick_sweep_active: AtomicBool,
    deep_scan_active: AtomicBool,
    deep_scan_cancel: AtomicBool,
    deep_scan_done: AtomicU64,
    deep_scan_total: AtomicU64,
    deep_scan_prefix: Mutex<String>,
    discovery_tx: Mutex<Option<discovery::DiscoverySocket>>,
    device_name: Mutex<String>,
    dest_dir: Mutex<PathBuf>,
    identity_short: Mutex<String>,
    probe_ips: Mutex<Vec<Ipv4Addr>>,
    probe_subnets: Mutex<Vec<[u8; 3]>>,
    dismissed_subnets: Mutex<Vec<[u8; 3]>>,
    peer_udp_ports: Mutex<std::collections::HashMap<Ipv4Addr, u16>>,
    pending_confirm: Mutex<Option<PendingConfirm>>,
    next_confirm_id: AtomicU64,
    pending_p2p: Mutex<Option<PendingP2p>>,
    p2p_result: Mutex<Option<P2pResult>>,
    next_p2p_id: AtomicU64,
    p2p_disconnect_seq: AtomicU64,
    events: Mutex<Vec<serde_json::Value>>,
    active_conns: Arc<AtomicUsize>,
}

impl Engine {
    fn new() -> Self {
        Self {
            running: AtomicBool::new(false),
            discovery_alive: AtomicBool::new(false),
            tcp_alive: AtomicBool::new(false),
            port: AtomicU16::new(discovery::PORT),
            udp_port: AtomicU16::new(discovery::PORT),
            udp_bound_port: AtomicU16::new(0),
            udp_fallback: AtomicBool::new(false),
            auto_accept: AtomicBool::new(false),
            sweep_requested: AtomicBool::new(true),
            quick_sweep_active: AtomicBool::new(false),
            deep_scan_active: AtomicBool::new(false),
            deep_scan_cancel: AtomicBool::new(false),
            deep_scan_done: AtomicU64::new(0),
            deep_scan_total: AtomicU64::new(0),
            deep_scan_prefix: Mutex::new(String::new()),
            discovery_tx: Mutex::new(None),
            device_name: Mutex::new("hAshare Android".to_string()),
            dest_dir: Mutex::new(PathBuf::from(".")),
            identity_short: Mutex::new(String::new()),
            probe_ips: Mutex::new(Vec::new()),
            probe_subnets: Mutex::new(Vec::new()),
            dismissed_subnets: Mutex::new(Vec::new()),
            peer_udp_ports: Mutex::new(std::collections::HashMap::new()),
            pending_confirm: Mutex::new(None),
            next_confirm_id: AtomicU64::new(1),
            pending_p2p: Mutex::new(None),
            p2p_result: Mutex::new(None),
            next_p2p_id: AtomicU64::new(1),
            p2p_disconnect_seq: AtomicU64::new(0),
            events: Mutex::new(Vec::new()),
            active_conns: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn probe_subnets_snapshot(&self) -> Vec<[u8; 3]> {
        self.probe_subnets
            .lock()
            .map(|v| v.clone())
            .unwrap_or_default()
    }

    fn save_probe_subnets(&self) {
        let list: Vec<String> = self
            .probe_subnets_snapshot()
            .into_iter()
            .map(|s| format!("{}.{}.{}", s[0], s[1], s[2]))
            .collect();
        let path = crate::store::path("probe_subnets.json");
        if let Ok(text) = serde_json::to_string(&list) {
            let _ = std::fs::write(path, text);
        }
    }

    fn load_probe_subnets(&self) {
        let path = crate::store::path("probe_subnets.json");
        let Ok(text) = std::fs::read_to_string(path) else {
            return;
        };
        let Ok(arr) = serde_json::from_str::<Vec<String>>(&text) else {
            return;
        };
        let parsed: Vec<[u8; 3]> = arr
            .into_iter()
            .filter_map(|s| parse_subnet24(&s))
            .take(16)
            .collect();
        if let Ok(mut guard) = self.probe_subnets.lock() {
            *guard = parsed;
        }
    }

    fn save_dismissed_subnets(&self) {
        let list: Vec<String> = self
            .dismissed_subnets
            .lock()
            .map(|v| v.iter().map(|s| format!("{}.{}.{}", s[0], s[1], s[2])).collect())
            .unwrap_or_default();
        let path = crate::store::path("dismissed_subnets.json");
        if let Ok(text) = serde_json::to_string(&list) {
            let _ = std::fs::write(path, text);
        }
    }

    fn load_dismissed_subnets(&self) {
        let path = crate::store::path("dismissed_subnets.json");
        let Ok(text) = std::fs::read_to_string(path) else {
            return;
        };
        let Ok(arr) = serde_json::from_str::<Vec<String>>(&text) else {
            return;
        };
        let parsed: Vec<[u8; 3]> = arr
            .into_iter()
            .filter_map(|s| parse_subnet24(&s))
            .take(64)
            .collect();
        if let Ok(mut guard) = self.dismissed_subnets.lock() {
            *guard = parsed;
        }
    }

    fn is_subnet_dismissed(&self, prefix: [u8; 3]) -> bool {
        self.dismissed_subnets
            .lock()
            .map(|list| list.contains(&prefix))
            .unwrap_or(false)
    }

    fn dismiss_subnet(&self, prefix: [u8; 3]) {
        let mut changed = false;
        if let Ok(mut list) = self.dismissed_subnets.lock() {
            if !list.contains(&prefix) {
                if list.len() >= 64 {
                    list.remove(0);
                }
                list.push(prefix);
                changed = true;
            }
        }
        if changed {
            self.save_dismissed_subnets();
        }
    }

    fn undismiss_subnet(&self, prefix: [u8; 3]) {
        let mut changed = false;
        if let Ok(mut list) = self.dismissed_subnets.lock() {
            let before = list.len();
            list.retain(|x| *x != prefix);
            changed = list.len() != before;
        }
        if changed {
            self.save_dismissed_subnets();
        }
    }

    fn learn_subnet24(&self, ip: Ipv4Addr) {
        if !crate::net::is_private_lan(ip) {
            return;
        }
        let o = ip.octets();
        let prefix = [o[0], o[1], o[2]];
        // Never silently re-add a subnet the user explicitly deleted!
        if self.is_subnet_dismissed(prefix) {
            return;
        }
        // If the user explicitly probes this exact single IP, don't pollute probe_subnets with all 254 IPs.
        if self
            .probe_ips
            .lock()
            .map(|list| list.contains(&ip))
            .unwrap_or(false)
        {
            return;
        }
        // No need to persist the exact same /24 as primary local NIC
        if crate::net::lans().iter().any(|n| {
            let lo = n.ip.octets();
            lo[0] == prefix[0] && lo[1] == prefix[1] && lo[2] == prefix[2]
        }) {
            return;
        }
        let mut added = false;
        if let Ok(mut list) = self.probe_subnets.lock() {
            if !list.contains(&prefix) {
                if list.len() >= 16 {
                    list.remove(0);
                }
                list.push(prefix);
                added = true;
            }
        }
        if added {
            self.save_probe_subnets();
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
        for ip in &parsed {
            crate::net::allow_peer_ip(*ip);
        }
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

fn parse_subnet24(raw: &str) -> Option<[u8; 3]> {
    let clean = raw
        .trim()
        .trim_end_matches("/24")
        .trim_end_matches(".*")
        .trim_end_matches('.');
    let parts: Vec<&str> = clean.split('.').collect();
    if parts.len() == 3 || parts.len() == 4 {
        let a = parts[0].parse::<u8>().ok()?;
        let b = parts[1].parse::<u8>().ok()?;
        let c = parts[2].parse::<u8>().ok()?;
        return Some([a, b, c]);
    }
    None
}

fn parse_subnet16(raw: &str) -> Option<[u8; 2]> {
    let clean = raw
        .trim()
        .trim_end_matches("/16")
        .trim_end_matches(".*.*")
        .trim_end_matches(".*")
        .trim_end_matches('.');
    let parts: Vec<&str> = clean.split('.').collect();
    if parts.len() == 2 {
        let a = parts[0].parse::<u8>().ok()?;
        let b = parts[1].parse::<u8>().ok()?;
        return Some([a, b]);
    }
    None
}

fn long_ago(secs: u64) -> Instant {
    Instant::now()
        .checked_sub(Duration::from_secs(secs))
        .unwrap_or_else(Instant::now)
}

fn foreign_peer(peer: &str) -> bool {
    match peer.parse::<Ipv4Addr>() {
        Ok(ip) => {
            if ip.is_loopback() {
                return false;
            }
            if crate::net::is_fake_tun_ip(ip) {
                return true;
            }
            if crate::net::allows(ip) || crate::net::is_private_lan(ip) {
                crate::net::allow_peer_ip(ip);
                return false;
            }
            true
        }
        Err(_) => false,
    }
}

struct ActivePermit(Arc<AtomicUsize>);

// Hold only during an actual connection attempt. Rediscovery before a send
// or between attempts must still be able to resolve a changed peer address.
#[cfg(windows)]
static OUTBOUND: std::sync::LazyLock<Arc<AtomicUsize>> =
    std::sync::LazyLock::new(|| Arc::new(AtomicUsize::new(0)));

#[cfg(windows)]
pub(crate) fn prioritize_outbound() -> impl Drop {
    ActivePermit::acquire(&OUTBOUND)
}

fn defer_bulk_discovery() -> bool {
    #[cfg(windows)]
    { OUTBOUND.load(Ordering::Relaxed) > 0 }
    #[cfg(not(windows))]
    { false }
}

#[cfg(all(test, windows))]
#[test]
fn outbound_priority_lasts_until_last_attempt_exits() {
    let first = prioritize_outbound();
    let second = prioritize_outbound();
    drop(first);
    assert!(defer_bulk_discovery());
    drop(second);
    assert!(!defer_bulk_discovery());
}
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

pub(crate) fn active_listen_port() -> u16 {
    let p = engine().port.load(Ordering::SeqCst);
    if p == 0 { discovery::PORT } else { p }
}

pub(crate) struct P2pSessionGuard;
impl Drop for P2pSessionGuard {
    fn drop(&mut self) {
        engine().p2p_disconnect_seq.fetch_add(1, Ordering::SeqCst);
    }
}

pub(crate) fn connect_p2p_for_recv(
    ssid: &str,
    passphrase: &str,
    go_ip: &str,
    timeout: Duration,
) -> std::result::Result<(String, P2pSessionGuard), String> {
    let eng = engine();
    let id = eng.next_p2p_id.fetch_add(1, Ordering::SeqCst);
    if let Ok(mut res_slot) = eng.p2p_result.lock() {
        *res_slot = None;
    }
    if let Ok(mut req_slot) = eng.pending_p2p.lock() {
        *req_slot = Some(PendingP2p {
            id,
            ssid: ssid.to_string(),
            passphrase: passphrase.to_string(),
            go_ip: go_ip.to_string(),
        });
    }

    let deadline = Instant::now() + timeout;
    let mut outcome: Option<std::result::Result<String, String>> = None;
    while Instant::now() < deadline {
        if !eng.running.load(Ordering::SeqCst) {
            outcome = Some(Err("service_stopped".to_string()));
            break;
        }
        if crate::receive::is_recv_cancelled() {
            outcome = Some(Err("cancelled".to_string()));
            break;
        }
        if let Ok(mut res_slot) = eng.p2p_result.lock() {
            if let Some(res) = res_slot.as_ref() {
                if res.id == id {
                    let out = if res.ok && !res.local_ip.is_empty() {
                        Ok(res.local_ip.clone())
                    } else {
                        Err(if res.error.is_empty() {
                            "p2p_failed".to_string()
                        } else {
                            res.error.clone()
                        })
                    };
                    *res_slot = None;
                    outcome = Some(out);
                    break;
                }
            }
        }
        std::thread::sleep(Duration::from_millis(50));
    }

    if let Ok(mut req_slot) = eng.pending_p2p.lock() {
        if req_slot.as_ref().map(|r| r.id) == Some(id) {
            *req_slot = None;
        }
    }

    match outcome {
        Some(Ok(ip)) => Ok((ip, P2pSessionGuard)),
        Some(Err(e)) => {
            eng.p2p_disconnect_seq.fetch_add(1, Ordering::SeqCst);
            Err(e)
        }
        None => {
            eng.p2p_disconnect_seq.fetch_add(1, Ordering::SeqCst);
            Err("bridge_timeout".to_string())
        }
    }
}

fn probe_stream(stream: &TcpStream, sink: &mut Vec<u8>) -> ProbeState {
    struct RestoreBlocking<'a>(&'a TcpStream);
    impl Drop for RestoreBlocking<'_> {
        fn drop(&mut self) {
            let _ = self.0.set_nonblocking(false);
        }
    }
    let _ = stream.set_nonblocking(true);
    let _restore = RestoreBlocking(stream);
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

static TRUSTED: Mutex<Vec<String>> = Mutex::new(Vec::new());
static LOCAL_KEY: Mutex<String> = Mutex::new(String::new());

#[no_mangle]
pub unsafe extern "C" fn hashare_set_trusted(raw: *const c_char) -> i32 {
    let Some(json) = cstr_to_string(raw) else { return -1 };
    let Ok(keys) = serde_json::from_str::<Vec<String>>(&json) else {return -1};
    if keys.iter().any(|k| k.len() != 64 || !k.bytes().all(|c| c.is_ascii_hexdigit())) {
        return -1;
    }
    *TRUSTED.lock().unwrap_or_else(|e| e.into_inner()) = keys;
    0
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

// Owned by the discovery worker, independent of the window lifecycle.
#[cfg(any(windows, target_os = "linux"))]
static SAVED_HOSTS: Mutex<Vec<Ipv4Addr>> = Mutex::new(Vec::new());

#[cfg(any(windows, target_os = "linux"))]
#[no_mangle]
pub unsafe extern "C" fn hashare_set_saved_hosts(raw: *const c_char) -> i32 {
    let Some(raw) = cstr_to_string(raw) else { return -1 };
    let Ok(hosts) = serde_json::from_str::<Vec<String>>(&raw) else { return -2 };
    let addresses = hosts.iter().filter_map(|h| h.parse::<Ipv4Addr>().ok())
        .filter(|ip| crate::net::is_private_lan(*ip)).collect();
    *SAVED_HOSTS.lock().unwrap_or_else(|e| e.into_inner()) = addresses;
    0
}

#[cfg(any(windows, target_os = "linux"))]
fn refresh_targets(targets: &mut Vec<Ipv4Addr>, lans: &[crate::net::Nic], hosts: &[Ipv4Addr]) {
    for &ip in hosts {
        if !targets.contains(&ip)
            && !lans.iter().any(|n| n.ip == ip || n.broadcast == ip || n.network() == u32::from(ip))
            && lans.iter().any(|n| n.contains(ip) || crate::net::same_campus_class(n.ip, ip))
        {
            targets.push(ip);
        }
    }
}

fn spawn_advertiser(identity: String, socket: discovery::DiscoverySocket) -> std::io::Result<()> {
    engine().discovery_alive.store(true, Ordering::SeqCst);
    std::thread::Builder::new()
        .name("hashare-discovery".to_string())
        .spawn(move || {
            struct AliveGuard;
            impl Drop for AliveGuard {
                fn drop(&mut self) {
                    if let Ok(mut slot) = engine().discovery_tx.lock() {
                        *slot = None;
                    }
                    engine().discovery_alive.store(false, Ordering::SeqCst);
                }
            }
            let _alive_guard = AliveGuard;

            let eng = engine();
            #[cfg(target_os = "android")]
            let mut socket = socket;

            if let Ok(cloned) = socket.try_clone() {
                if let Ok(mut slot) = eng.discovery_tx.lock() {
                    *slot = Some(cloned);
                }
            }

            eng.udp_bound_port.store(socket.bound_port, Ordering::SeqCst);
            eng.udp_fallback.store(socket.shared_fallback, Ordering::SeqCst);
            if socket.shared_fallback {
                eng.push_event(serde_json::json!({
                    "kind": "info",
                    "title": "已启用兼容发现模式",
                    "body": format!(
                        "UDP {} 被系统分享服务（如荣耀/华为分享）占用，已自动切换至兼容端口 {} 继续广播发现；若需完整发现可在系统关闭自带分享或在高级设置调整端口",
                        socket.target_port, socket.bound_port
                    ),
                    "timestamp_ms": crate::clock::now_millis(),
                }));
            }

            let mut lans = crate::net::lans();
            let mut last_broadcast = long_ago(10);
            let mut last_answer: Vec<(String, Instant)> = Vec::new();
            let mut peer_udp_ports: std::collections::HashMap<Ipv4Addr, u16> =
                std::collections::HashMap::new();
            let mut seen_hosts: Vec<String> = Vec::new();
            let mut last_query = long_ago(60);
            #[cfg(any(windows, target_os = "linux"))]
            let mut last_direct = long_ago(10);
            let mut last_cross_keepalive = long_ago(10);
            let mut fast_followup_at: Option<Instant> = None;

            while eng.running.load(Ordering::SeqCst) {
                let port = eng.port.load(Ordering::SeqCst);
                let name = eng.device_name();

                for (host, src_port, data) in socket.recv_batch_with_port(32) {
                    if let Ok(src) = host.parse::<Ipv4Addr>() {
                        let o = src.octets();
                        let src_sub = [o[0], o[1], o[2]];
                        let mine = lans.iter().any(|nic| nic.ip == src);
                        let dismissed = crate::net::campus_mode() && eng.is_subnet_dismissed(src_sub);
                        if !mine && !dismissed && discovery::is_discovery_packet(&data) {
                            if let Ok((peer, confirmable, message_id)) =
                                discovery::parse_discovery_beacon(&data, &host, &lans)
                            {
                                if peer.id.is_empty() || peer.id != identity {
                                    if src_port != 0 && src_port != socket.target_port {
                                        if peer_udp_ports.len() >= 64 {
                                            peer_udp_ports.clear();
                                        }
                                        peer_udp_ports.insert(src, src_port);
                                        if let Ok(mut map) = eng.peer_udp_ports.lock() {
                                            if map.len() >= 64 {
                                                map.clear();
                                            }
                                            map.insert(src, src_port);
                                        }
                                    }
                                    if confirmable {
                                        let ack = discovery::discovery_ack(message_id);
                                        let _ = socket.transmit_port(&host, src_port, &ack);
                                        if src_port != socket.target_port {
                                            let _ = socket.transmit(&host, &ack);
                                        }
                                    }
                                    if peer.explicit_off {
                                        crate::peers::mark_explicit_offline(&peer.id, &peer.host);
                                        continue;
                                    }
                                    crate::peers::upsert(
                                        &peer.id,
                                        &peer.name,
                                        &peer.host,
                                        peer.port,
                                        &peer.kind,
                                        peer.accepts,
                                    );
                                    if crate::net::campus_mode() {
                                        eng.learn_subnet24(src);
                                    }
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
                                        let me = crate::net::route_local_ip(src)
                                            .map(|ip| ip.to_string())
                                            .or_else(|| {
                                                lans.iter()
                                                    .find(|nic| nic.contains(src))
                                                    .or_else(|| {
                                                        lans.iter().find(|nic| {
                                                            crate::net::same_campus_class(
                                                                nic.ip, src,
                                                            )
                                                        })
                                                    })
                                                    .or_else(|| lans.first())
                                                    .map(|nic| nic.ip.to_string())
                                            });
                                        if let Some(me) = me {
                                            let answer = discovery::discovery_beacon(
                                                &me, port, &identity, &name, false,
                                            );
                                            let _ = socket.transmit_port(&host, src_port, &answer);
                                            if src_port != socket.target_port {
                                                let _ = socket.transmit(&host, &answer);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Keep servicing incoming discovery packets above. Leave pending
                // refresh requests intact until the sender releases the link.
                if defer_bulk_discovery() && crate::net::campus_mode() {
                    // Keep visibility without inviting a burst of replies.
                    if last_broadcast.elapsed() >= Duration::from_secs(6) {
                        for nic in &lans {
                            let beacon = discovery::discovery_beacon(
                                &nic.ip.to_string(), port, &identity, &name, true,
                            );
                            let _ = socket.send(nic.broadcast, &beacon);
                        }
                        last_broadcast = Instant::now();
                    }
                    continue;
                }
                let force = discovery::take_scan_request();
                let do_sweep = eng.sweep_requested.swap(false, Ordering::SeqCst);
                let followup_due = fast_followup_at
                    .map(|t| Instant::now() >= t)
                    .unwrap_or(false);
                if followup_due {
                    fast_followup_at = None;
                }
                if force || do_sweep {
                    fast_followup_at = Some(Instant::now() + Duration::from_millis(180));
                }

                if force
                    || do_sweep
                    || followup_due
                    || last_broadcast.elapsed() >= Duration::from_millis(900)
                {
                    let refreshed = crate::net::lans();
                    #[cfg(target_os = "android")]
                    {
                        if socket.needs_rebind(&refreshed) {
                            if let Ok(replacement) = discovery::DiscoverySocket::bind_on(socket.target_port) {
                                if let Ok(cloned) = replacement.try_clone() {
                                    if let Ok(mut slot) = eng.discovery_tx.lock() {
                                        *slot = Some(cloned);
                                    }
                                }
                                eng.udp_bound_port.store(replacement.bound_port, Ordering::SeqCst);
                                eng.udp_fallback.store(replacement.shared_fallback, Ordering::SeqCst);
                                socket = replacement;
                            }
                        }
                    }
                    let network_changed = lans != refreshed;
                    if network_changed || force {
                        socket.refresh_multicast(&lans, &refreshed);
                    }
                    lans = refreshed;
                    let campus = crate::net::campus_mode();
                    // Always probe explicitly saved probe IPs regardless of campus toggle
                    let probe_targets = eng.probe_ips_snapshot();

                    #[cfg(any(windows, target_os = "linux"))]
                    let probe_targets = {
                        let mut targets = probe_targets;
                        // Refresh before the shortest peer expiry (18s), without a subnet sweep.
                        if network_changed || force || last_direct.elapsed() >= Duration::from_secs(8) {
                            last_direct = Instant::now();
                            let saved = SAVED_HOSTS.lock().unwrap_or_else(|e| e.into_inner());
                            refresh_targets(&mut targets, &lans, &saved);
                            drop(saved);
                            let recent: Vec<_> = crate::peers::snapshot().into_iter()
                                .filter(|p| p.accepts && p.seen.elapsed() < Duration::from_secs(60))
                                .filter_map(|p| p.host.parse::<Ipv4Addr>().ok())
                                .filter(|ip| crate::net::is_private_lan(*ip) && lans.iter().any(|n| n.contains(*ip)))
                                .collect();
                            refresh_targets(&mut targets, &lans, &recent);
                        }
                        targets
                    };

                    // 1. Send LAN broadcasts + HarmonyOS CoAP broadcast query IMMEDIATELY first
                    // so same-subnet devices respond in <20ms without waiting behind any unicast sweep!
                    let query_every = if seen_hosts.is_empty() {
                        Duration::from_millis(1200)
                    } else {
                        Duration::from_secs(5)
                    };
                    let send_query_now =
                        force || do_sweep || followup_due || last_query.elapsed() >= query_every;

                    for nic in &lans {
                        let be = nic.ip.to_string();
                        let beacon =
                            discovery::discovery_beacon(&be, port, &identity, &name, true);
                        let _ = socket.send(nic.broadcast, &beacon);
                        let _ = socket.send(Ipv4Addr::BROADCAST, &beacon);
                        let _ = socket.send(discovery::MULTICAST, &beacon);

                        if send_query_now {
                            let query = discovery::advertisement_query_harmony(
                                &be, port, &identity, &name,
                            );
                            let _ = socket.send(nic.broadcast, &query);
                            let _ = socket.send(Ipv4Addr::BROADCAST, &query);
                        }
                    }

                    // Unicast probes to explicitly configured probe IPs using the exact OS-routed local IP
                    for target_ip in &probe_targets {
                        if lans.iter().any(|n| n.ip == *target_ip) {
                            continue;
                        }
                        crate::net::allow_peer_ip(*target_ip);
                        let me = crate::net::route_local_ip(*target_ip)
                            .map(|ip| ip.to_string())
                            .or_else(|| lans.first().map(|n| n.ip.to_string()));
                        if let Some(me) = me {
                            let beacon =
                                discovery::discovery_beacon(&me, port, &identity, &name, true);
                            let _ = socket.send(*target_ip, &beacon);
                            if let Some(&alt_port) = peer_udp_ports.get(target_ip) {
                                let _ = socket.send_to_port(*target_ip, alt_port, &beacon);
                            }
                            if send_query_now {
                                let query = discovery::advertisement_query_harmony(
                                    &me, port, &identity, &name,
                                );
                                let _ = socket.send(*target_ip, &query);
                                if let Some(&alt_port) = peer_udp_ports.get(target_ip) {
                                    let _ = socket.send_to_port(*target_ip, alt_port, &query);
                                }
                            }
                        }
                    }
                    if send_query_now {
                        last_query = Instant::now();
                    }

                    // 2. When campus mode is enabled, keep discovered cross-subnet peers warm
                    if campus
                        && (force
                            || do_sweep
                            || last_cross_keepalive.elapsed() >= Duration::from_secs(3))
                    {
                        for p in crate::peers::snapshot() {
                            if p.seen.elapsed() > Duration::from_secs(120) {
                                continue;
                            }
                            let Ok(dst) = p.host.parse::<Ipv4Addr>() else {
                                continue;
                            };
                            let o = dst.octets();
                            if eng.is_subnet_dismissed([o[0], o[1], o[2]]) {
                                continue;
                            }
                            if !lans.iter().any(|nic| nic.contains(dst))
                                && !probe_targets.contains(&dst)
                            {
                                let me = crate::net::route_local_ip(dst)
                                    .map(|ip| ip.to_string())
                                    .or_else(|| lans.first().map(|n| n.ip.to_string()));
                                if let Some(be) = me {
                                    let beacon = discovery::discovery_beacon(
                                        &be, port, &identity, &name, true,
                                    );
                                    let query = discovery::advertisement_query_harmony(
                                        &be, port, &identity, &name,
                                    );
                                    let _ = socket.send(dst, &beacon);
                                    let _ = socket.send(dst, &query);
                                    if let Some(&alt_port) = peer_udp_ports.get(&dst) {
                                        let _ = socket.send_to_port(dst, alt_port, &beacon);
                                        let _ = socket.send_to_port(dst, alt_port, &query);
                                    }
                                }
                            }
                        }
                        last_cross_keepalive = Instant::now();
                    }

                    // 3. When campus mode is enabled, run /24 unicast sweeps asynchronously on a
                    // separate thread so we NEVER block `socket.recv_batch()` on the discovery loop!
                    if campus && (force || do_sweep || network_changed) {
                        if let Some(primary) = lans.first().copied() {
                            let oct = primary.ip.octets();
                            let mut subnets: Vec<[u8; 3]> = Vec::new();
                            let local_sub = [oct[0], oct[1], oct[2]];
                            if !eng.is_subnet_dismissed(local_sub) {
                                subnets.push(local_sub);
                            }
                            for learned in eng.probe_subnets_snapshot() {
                                if !eng.is_subnet_dismissed(learned) && !subnets.contains(&learned) {
                                    subnets.push(learned);
                                }
                            }
                            if !subnets.is_empty()
                                && !eng.quick_sweep_active.swap(true, Ordering::SeqCst)
                            {
                                if let Ok(tx_sock) = socket.try_clone() {
                                    let id_clone = identity.clone();
                                    let name_clone = name.clone();
                                    let _ = std::thread::Builder::new()
                                        .name("hashare-quick-sweep".to_string())
                                        .spawn(move || {
                                            struct QuickGuard;
                                            impl Drop for QuickGuard {
                                                fn drop(&mut self) {
                                                    engine()
                                                        .quick_sweep_active
                                                        .store(false, Ordering::SeqCst);
                                                }
                                            }
                                            let _g = QuickGuard;
                                            let eng = engine();
                                            let be = primary.ip.to_string();
                                            let beacon = discovery::discovery_beacon(
                                                &be,
                                                port,
                                                &id_clone,
                                                &name_clone,
                                                true,
                                            );
                                            let query = discovery::advertisement_query_harmony(
                                                &be,
                                                port,
                                                &id_clone,
                                                &name_clone,
                                            );
                                            for sub in subnets {
                                                if !eng.running.load(Ordering::SeqCst)
                                                    || !crate::net::campus_mode()
                                                    || eng.is_subnet_dismissed(sub)
                                                {
                                                    continue;
                                                }
                                                for host_octet in 1u8..=254u8 {
                                                    if defer_bulk_discovery() {
                                                        eng.sweep_requested.store(true, Ordering::SeqCst);
                                                        return;
                                                    }
                                                    if !eng.running.load(Ordering::SeqCst)
                                                        || !crate::net::campus_mode()
                                                        || eng.is_subnet_dismissed(sub)
                                                    {
                                                        break;
                                                    }
                                                    if sub[0] == oct[0]
                                                        && sub[1] == oct[1]
                                                        && sub[2] == oct[2]
                                                        && host_octet == oct[3]
                                                    {
                                                        continue;
                                                    }
                                                    let dst = Ipv4Addr::new(
                                                        sub[0],
                                                        sub[1],
                                                        sub[2],
                                                        host_octet,
                                                    );
                                                    let _ = tx_sock.send(dst, &beacon);
                                                    let _ = tx_sock.send(dst, &query);
                                                    if host_octet % 32 == 0 {
                                                        std::thread::sleep(Duration::from_millis(2));
                                                    }
                                                }
                                            }
                                        });
                                } else {
                                    eng.quick_sweep_active.store(false, Ordering::SeqCst);
                                }
                            }
                        }
                    }

                    last_broadcast = Instant::now();
                }
            }
        })
        .map(|_| ())
}

fn serve_one(
    channel: &mut Channel,
    private: &rsa::RsaPrivateKey,
    dest: &std::path::Path,
    name: &str,
) {
    let eng = engine();
    let _busy_peer = crate::peers::BusyHostGuard::new(channel.peer());
    let mut session = match crate::receive::accept_connection(
        channel,
        private,
        true,
        Duration::from_secs(30),
    ) {
        Ok(s) => s,
        Err(_) => return,
    };

    // The encrypted offer has already proved possession of the peer private key.
    let trusted = TRUSTED.lock().map(|v| v.contains(&session.peer_fingerprint)).unwrap_or(false);
    let (accepted, drained) = if trusted { (true, Vec::new()) } else { ask_confirm(
        &session.peer,
        session.file_count,
        session.folders,
        session.total_bytes,
        channel.try_clone_stream().ok(),
    ) };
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
    #[allow(unused_variables)]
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
    eng.load_probe_subnets();
    eng.load_dismissed_subnets();

    if let Ok(private) = transmit::load_or_create_identity(None) {
        if let Ok(der) = crate::crypto::public_der(&private) {
            if let Ok(mut key) = LOCAL_KEY.lock() { *key = crate::pairing_fingerprint(&der); }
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
pub extern "C" fn hashare_set_udp_port(udp_port: u16) -> i32 {
    let p = if udp_port == 0 { discovery::PORT } else { udp_port };
    engine().udp_port.store(p, Ordering::SeqCst);
    0
}

#[no_mangle]
pub extern "C" fn hashare_start_service(port: u16) -> i32 {
    let eng = engine();
    if eng.running.swap(true, Ordering::SeqCst) {
        return 0;
    }

    // Wait briefly for any previous worker threads to drop sockets before re-binding
    let wait_deadline = Instant::now() + Duration::from_millis(800);
    while (eng.discovery_alive.load(Ordering::SeqCst) || eng.tcp_alive.load(Ordering::SeqCst))
        && Instant::now() < wait_deadline
    {
        std::thread::sleep(Duration::from_millis(25));
    }

    let listen_port = if port == 0 { discovery::PORT } else { port };
    let udp_port = eng.udp_port.load(Ordering::SeqCst);
    eng.port.store(listen_port, Ordering::SeqCst);
    eng.sweep_requested.store(true, Ordering::SeqCst);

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

    let mut tcp_fallback = false;
    let listener = match Listener::bind("0.0.0.0", listen_port) {
        Ok(l) => l,
        Err(_) => {
            // Requested TCP port busy (e.g. system share daemon); auto-bind an OS free port
            // because Huawei Share dynamically advertises the actual TCP port in serviceData!
            tcp_fallback = true;
            match Listener::bind("0.0.0.0", 0) {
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
            }
        }
    };

    eng.port.store(listener.port, Ordering::SeqCst);
    if tcp_fallback {
        eng.push_event(serde_json::json!({
            "kind": "info",
            "title": "TCP 端口自动切换",
            "body": format!("TCP {listen_port} 已被占用，已自动切换为空闲端口 {}（不影响鸿蒙/HiShare 互传）", listener.port),
            "timestamp_ms": crate::clock::now_millis(),
        }));
    }
    if let Err(e) = discovery::DiscoverySocket::bind_on(udp_port)
        .and_then(|socket| {
            spawn_advertiser(identity, socket).map_err(|e| crate::Error::Io(e.to_string()))
        })
    {
        eng.running.store(false, Ordering::SeqCst);
        eng.discovery_alive.store(false, Ordering::SeqCst);
        eng.udp_bound_port.store(0, Ordering::SeqCst);
        eng.push_event(serde_json::json!({
            "kind": "info",
            "title": "发现服务启动失败",
            "body": e.to_string(),
            "timestamp_ms": crate::clock::now_millis(),
        }));
        return -3;
    }

    eng.tcp_alive.store(true, Ordering::SeqCst);
    std::thread::Builder::new()
        .name("hashare-tcp-accept".to_string())
        .spawn(move || {
            struct TcpAliveGuard;
            impl Drop for TcpAliveGuard {
                fn drop(&mut self) {
                    engine().tcp_alive.store(false, Ordering::SeqCst);
                }
            }
            let _tcp_guard = TcpAliveGuard;

            let eng = engine();
            const MAX_CONCURRENT: usize = 16;
            while eng.running.load(Ordering::SeqCst) {
                let mut channel = match listener.accept(Duration::from_millis(350)) {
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

fn broadcast_goodbye(eng: &Engine) {
    let sock = eng
        .discovery_tx
        .lock()
        .ok()
        .and_then(|g| g.as_ref().and_then(|s| s.try_clone().ok()));
    let Some(sock) = sock else { return };

    let lans = crate::net::lans();
    let port = eng.port.load(Ordering::SeqCst);
    let name = eng.device_name();
    let identity = eng
        .identity_short
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default();
    let default_ip = lans
        .first()
        .map(|n| n.ip.to_string())
        .unwrap_or_else(|| "127.0.0.1".to_string());
    let udp_ports = eng
        .peer_udp_ports
        .lock()
        .map(|m| m.clone())
        .unwrap_or_default();

    let mut unicast_targets: Vec<Ipv4Addr> = eng.probe_ips_snapshot();
    for peer in crate::peers::snapshot()
        .into_iter()
        .chain(crate::peers::wanted().into_iter())
    {
        if let Ok(ip) = peer.host.parse::<Ipv4Addr>() {
            if !unicast_targets.contains(&ip) {
                unicast_targets.push(ip);
            }
        }
    }

    for burst in 0..2 {
        for nic in &lans {
            let ip = nic.ip.to_string();
            let bye = discovery::discovery_goodbye(&ip, port, &identity, &name);
            let _ = sock.send(nic.broadcast, &bye);
        }
        let bye_global = discovery::discovery_goodbye(&default_ip, port, &identity, &name);
        let _ = sock.send(Ipv4Addr::BROADCAST, &bye_global);
        let _ = sock.send(Ipv4Addr::new(224, 0, 0, 1), &bye_global);

        for dst in &unicast_targets {
            let me = crate::net::route_local_ip(*dst)
                .map(|ip| ip.to_string())
                .unwrap_or_else(|| default_ip.clone());
            let bye = discovery::discovery_goodbye(&me, port, &identity, &name);
            let host = dst.to_string();
            let _ = sock.transmit(&host, &bye);
            if let Some(&alt_port) = udp_ports.get(dst) {
                if alt_port != 0 && alt_port != sock.target_port {
                    let _ = sock.transmit_port(&host, alt_port, &bye);
                }
            }
        }
        if burst == 0 {
            std::thread::sleep(Duration::from_millis(15));
        }
    }
}

#[no_mangle]
pub extern "C" fn hashare_stop_service() -> i32 {
    let eng = engine();
    broadcast_goodbye(eng);
    eng.deep_scan_cancel.store(true, Ordering::SeqCst);
    eng.running.store(false, Ordering::SeqCst);
    if let Ok(mut slot) = eng.pending_confirm.lock() {
        if let Some(p) = slot.as_ref() {
            p.decision.store(0, Ordering::SeqCst);
        }
        *slot = None;
    }
    let deadline = Instant::now() + Duration::from_millis(800);
    while (eng.discovery_alive.load(Ordering::SeqCst) || eng.tcp_alive.load(Ordering::SeqCst))
        && Instant::now() < deadline
    {
        std::thread::sleep(Duration::from_millis(25));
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
    let trimmed = s.trim();
    if let Ok(addr) = trimmed.parse::<Ipv4Addr>() {
        let eng = engine();
        let o = addr.octets();
        eng.undismiss_subnet([o[0], o[1], o[2]]);
        crate::net::allow_peer_ip(addr);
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
        return 0;
    }
    if let Some(sub24) = parse_subnet24(trimmed) {
        let eng = engine();
        eng.undismiss_subnet(sub24);
        if let Ok(mut list) = eng.probe_subnets.lock() {
            if !list.contains(&sub24) {
                if list.len() >= 16 {
                    list.remove(0);
                }
                list.push(sub24);
            }
        }
        eng.save_probe_subnets();
        eng.sweep_requested.store(true, Ordering::SeqCst);
        discovery::request_scan();
        return 0;
    }
    -2
}

#[no_mangle]
pub unsafe extern "C" fn hashare_ping_ip(ip: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(ip) else {
        return -1;
    };
    let Ok(addr) = s.trim().parse::<Ipv4Addr>() else {
        return -2;
    };
    let eng = engine();
    if !eng.running.load(Ordering::SeqCst) {
        return -3;
    }
    crate::net::allow_peer_ip(addr);
    let tx_socket = eng
        .discovery_tx
        .lock()
        .ok()
        .and_then(|g| g.as_ref().and_then(|s| s.try_clone().ok()));
    let Some(tx_socket) = tx_socket else {
        return -4;
    };
    let lans = crate::net::lans();
    let local_ip = crate::net::route_local_ip(addr).or_else(|| {
        lans.iter()
            .find(|n| n.contains(addr))
            .or_else(|| {
                lans.iter()
                    .find(|n| crate::net::same_campus_class(n.ip, addr))
            })
            .or_else(|| lans.first())
            .map(|n| n.ip)
    });
    let Some(local_ip) = local_ip else {
        return -5;
    };
    if local_ip == addr {
        return 0;
    }
    let local_str = local_ip.to_string();
    let port = eng.port.load(Ordering::SeqCst);
    let name = eng.device_name();
    let identity = eng
        .identity_short
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default();
    let beacon = discovery::discovery_beacon(&local_str, port, &identity, &name, true);
    let query = discovery::advertisement_query_harmony(&local_str, port, &identity, &name);
    let _ = tx_socket.send(addr, &beacon);
    let _ = tx_socket.send(addr, &query);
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
    crate::peers::remove_host(&addr.to_string());
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_remove_probe_subnet(prefix: *const c_char) -> i32 {
    let Some(s) = cstr_to_string(prefix) else {
        return -1;
    };
    let Some(sub24) = parse_subnet24(&s) else {
        return -2;
    };
    let eng = engine();
    if let Ok(mut list) = eng.probe_subnets.lock() {
        list.retain(|x| *x != sub24);
    }
    eng.save_probe_subnets();
    eng.dismiss_subnet(sub24);

    // Also remove any single probe IPs inside the deleted /24 so it stops probing that subnet
    let mut removed_ip = false;
    if let Ok(mut ips) = eng.probe_ips.lock() {
        let before = ips.len();
        ips.retain(|ip| {
            let o = ip.octets();
            !(o[0] == sub24[0] && o[1] == sub24[1] && o[2] == sub24[2])
        });
        removed_ip = ips.len() != before;
    }
    if removed_ip {
        eng.save_probe_ips();
    }
    crate::peers::remove_subnet24(sub24);
    0
}

#[no_mangle]
pub extern "C" fn hashare_stop_deep_scan() -> i32 {
    engine().deep_scan_cancel.store(true, Ordering::SeqCst);
    0
}

#[no_mangle]
pub unsafe extern "C" fn hashare_start_deep_scan(prefix: *const c_char) -> i32 {
    let Some(raw) = cstr_to_string(prefix) else {
        return -1;
    };
    let trimmed = raw.trim();
    let eng = engine();
    if !eng.running.load(Ordering::SeqCst) {
        return -2;
    }

    // Parse "auto" (full paired /16 cross-subnet scan, e.g. 10.194 + 10.195), /16, or /24
    let (label, subnets): (String, Vec<[u8; 3]>) = if trimmed.eq_ignore_ascii_case("auto") {
        let Some(primary) = crate::net::lans().first().copied() else {
            return -6;
        };
        let o = primary.ip.octets();
        let a = o[0];
        let b = o[1];
        let seed_c = o[2];
        let mut all = Vec::with_capacity(512);
        if a == 10 || a == 172 || a == 100 {
            let peer_b = if b % 2 == 0 {
                b.saturating_add(1)
            } else {
                b.saturating_sub(1)
            };
            // Bidirectionally fan out from seed_c (ownsubnet first, then ±1, ±2...) across both /16s
            let push_pair = |c: u8, list: &mut Vec<[u8; 3]>| {
                if !list.contains(&[a, b, c]) {
                    list.push([a, b, c]);
                }
                if peer_b != b && !list.contains(&[a, peer_b, c]) {
                    list.push([a, peer_b, c]);
                }
            };
            push_pair(seed_c, &mut all);
            for delta in 1u16..=128u16 {
                push_pair(seed_c.wrapping_add(delta as u8), &mut all);
                push_pair(seed_c.wrapping_sub(delta as u8), &mut all);
            }
            let min_b = b.min(peer_b);
            let max_b = b.max(peer_b);
            let lbl = if min_b != max_b {
                format!("{a}.{min_b} / {a}.{max_b} 全量")
            } else {
                format!("{a}.{b}.*.*")
            };
            (lbl, all)
        } else {
            // Typical home/hotspot 192.168.x.y: sweep local /24 + nearby /24s
            all.push([a, b, seed_c]);
            for d in 1u8..=4u8 {
                if let Some(up) = seed_c.checked_add(d) {
                    all.push([a, b, up]);
                }
                if let Some(dn) = seed_c.checked_sub(d) {
                    all.push([a, b, dn]);
                }
            }
            (format!("{a}.{b}.{seed_c}.* 周边"), all)
        }
    } else if let Some([a, b]) = parse_subnet16(trimmed) {
        let mut all = Vec::with_capacity(256);
        // Start from our own third octet (mirror subnet first!) then fan out cleanly
        let seed_c = crate::net::lans()
            .first()
            .map(|n| n.ip.octets()[2])
            .unwrap_or(0);
        all.push([a, b, seed_c]);
        for delta in 1u16..=128u16 {
            let up = seed_c.wrapping_add(delta as u8);
            if !all.contains(&[a, b, up]) {
                all.push([a, b, up]);
            }
            let dn = seed_c.wrapping_sub(delta as u8);
            if !all.contains(&[a, b, dn]) {
                all.push([a, b, dn]);
            }
        }
        (format!("{a}.{b}.*.*"), all)
    } else if let Some(sub24) = parse_subnet24(trimmed) {
        eng.undismiss_subnet(sub24);
        if let Ok(mut list) = eng.probe_subnets.lock() {
            if !list.contains(&sub24) {
                if list.len() >= 16 {
                    list.remove(0);
                }
                list.push(sub24);
            }
        }
        eng.save_probe_subnets();
        (format!("{}.{}.{}.*", sub24[0], sub24[1], sub24[2]), vec![sub24])
    } else {
        return -3;
    };

    let subnets: Vec<[u8; 3]> = subnets
        .into_iter()
        .filter(|s| !eng.is_subnet_dismissed(*s))
        .collect();

    if eng.deep_scan_active.swap(true, Ordering::SeqCst) {
        return -4;
    }
    eng.deep_scan_cancel.store(false, Ordering::SeqCst);
    eng.deep_scan_done.store(0, Ordering::SeqCst);
    eng.deep_scan_total.store(subnets.len() as u64, Ordering::SeqCst);
    if let Ok(mut slot) = eng.deep_scan_prefix.lock() {
        *slot = label;
    }

    // Clone the live discovery socket so replies land directly on our UDP 5684 listener!
    let tx_socket = eng
        .discovery_tx
        .lock()
        .ok()
        .and_then(|g| g.as_ref().and_then(|s| s.try_clone().ok()));
    let Some(tx_socket) = tx_socket else {
        eng.deep_scan_active.store(false, Ordering::SeqCst);
        return -5;
    };

    let identity = eng
        .identity_short
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default();

    std::thread::Builder::new()
        .name("hashare-deep-scan".to_string())
        .spawn(move || {
            struct ScanGuard;
            impl Drop for ScanGuard {
                fn drop(&mut self) {
                    engine().deep_scan_active.store(false, Ordering::SeqCst);
                }
            }
            let _guard = ScanGuard;

            let eng = engine();
            let lans = crate::net::lans();
            let Some(primary) = lans.first() else {
                return;
            };
            let local_ip = primary.ip;
            let local_str = local_ip.to_string();
            let port = eng.port.load(Ordering::SeqCst);
            let name = eng.device_name();

            // Pre-build lightweight discovery & HarmonyOS query packets
            let beacon = discovery::discovery_beacon(&local_str, port, &identity, &name, true);
            let query = discovery::advertisement_query_harmony(&local_str, port, &identity, &name);

            for (idx, sub) in subnets.iter().enumerate() {
                if !eng.running.load(Ordering::SeqCst)
                    || eng.deep_scan_cancel.load(Ordering::SeqCst)
                {
                    break;
                }
                if eng.is_subnet_dismissed(*sub) {
                    eng.deep_scan_done.store((idx + 1) as u64, Ordering::SeqCst);
                    continue;
                }
                for host_octet in 1u8..=254u8 {
                    while defer_bulk_discovery() && eng.running.load(Ordering::SeqCst)
                        && !eng.deep_scan_cancel.load(Ordering::SeqCst)
                        && crate::net::campus_mode()
                    {
                        std::thread::sleep(Duration::from_millis(100));
                    }
                    if !eng.running.load(Ordering::SeqCst)
                        || eng.deep_scan_cancel.load(Ordering::SeqCst)
                        || eng.is_subnet_dismissed(*sub)
                    {
                        break;
                    }
                    let dst = Ipv4Addr::new(sub[0], sub[1], sub[2], host_octet);
                    if dst == local_ip {
                        continue;
                    }
                    let _ = tx_socket.send(dst, &beacon);
                    let _ = tx_socket.send(dst, &query);
                    if host_octet % 64 == 0 {
                        std::thread::sleep(Duration::from_millis(5));
                    }
                }
                eng.deep_scan_done.store((idx + 1) as u64, Ordering::SeqCst);
            }
        })
        .ok();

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
pub unsafe extern "C" fn hashare_complete_p2p(
    req_id: u64,
    ok: i32,
    local_ip: *const c_char,
    error: *const c_char,
) -> i32 {
    let eng = engine();
    let ip = cstr_to_string(local_ip).unwrap_or_default().trim().to_string();
    let err = cstr_to_string(error).unwrap_or_default().trim().to_string();
    if let Ok(mut req_slot) = eng.pending_p2p.lock() {
        if req_slot.as_ref().map(|r| r.id) == Some(req_id) {
            *req_slot = None;
        }
    }
    if let Ok(mut res_slot) = eng.p2p_result.lock() {
        *res_slot = Some(P2pResult {
            id: req_id,
            ok: ok != 0 && !ip.is_empty(),
            local_ip: ip,
            error: err,
        });
    }
    0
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
    let pin = val.get("pin").and_then(|p| p.as_str()).map(String::from);
    let recipient = val.get("recipient_id").and_then(|v| v.as_str())
        .filter(|v| !v.is_empty()).map(String::from);
    let Some(arr) = val.get("paths").unwrap_or(&val).as_array() else {
        return -4;
    };
    let paths: Vec<PathBuf> = arr
        .iter()
        .filter_map(|v| v.as_str().map(PathBuf::from))
        .filter(|p| p.exists())
        .collect();
    if paths.is_empty() || paths.len() != arr.len() {
        return -5;
    }

    let eng = engine();
    if let Ok(addr) = host_str.parse::<Ipv4Addr>() {
        crate::net::allow_peer_ip(addr);
    }
    let display_name = eng.device_name();
    let initial_port = if port == 0 {
        crate::peers::port_for_host(&host_str).unwrap_or(discovery::PORT)
    } else {
        port
    };

    let spawned = std::thread::Builder::new()
        .name("hashare-send".to_string())
        .spawn(move || {
            let eng = engine();
            let target_name =
                crate::peers::name_for_host(&host_str).unwrap_or_else(|| host_str.clone());
            crate::progress::set_target(&target_name);
            let log = |_line: &str| {};
            let result = crate::outbound::transmit_to(
                &host_str, initial_port, &paths, &display_name, &log, pin.as_deref(), recipient.as_deref(),
            );
            match result {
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

    let mut snap_peers = crate::peers::snapshot();
    snap_peers.retain(|p| crate::peers::online(p) || p.seen.elapsed() <= Duration::from_secs(180));
    snap_peers.sort_by(|a, b| {
        let ao = crate::peers::online(a);
        let bo = crate::peers::online(b);
        bo.cmp(&ao)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
            .then_with(|| a.host.cmp(&b.host))
    });
    let peers: Vec<serde_json::Value> = snap_peers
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

    let probe_subnets: Vec<String> = eng
        .probe_subnets_snapshot()
        .into_iter()
        .map(|s| format!("{}.{}.{}.*", s[0], s[1], s[2]))
        .collect();

    let deep_scan_prefix = eng
        .deep_scan_prefix
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default();

    let pending_p2p = eng
        .pending_p2p
        .lock()
        .ok()
        .and_then(|slot| {
            slot.as_ref().map(|r| {
                serde_json::json!({
                    "id": r.id,
                    "ssid": r.ssid,
                    "passphrase": r.passphrase,
                    "go_ip": r.go_ip,
                })
            })
        })
        .unwrap_or(serde_json::Value::Null);

    let payload = serde_json::json!({
        "running": eng.running.load(Ordering::SeqCst),
        "port": eng.port.load(Ordering::SeqCst),
        "udp_port": eng.udp_port.load(Ordering::SeqCst),
        "udp_bound_port": eng.udp_bound_port.load(Ordering::SeqCst),
        "udp_fallback": eng.udp_fallback.load(Ordering::SeqCst),
        "device_name": eng.device_name(),
        "dest_dir": eng.dest_dir().display().to_string(),
        "auto_accept": eng.auto_accept.load(Ordering::SeqCst),
        "campus_mode": crate::net::campus_mode(),
        "probe_ips": probe_ips,
        "probe_subnets": probe_subnets,
        "deep_scan_active": eng.deep_scan_active.load(Ordering::SeqCst),
        "deep_scan_prefix": deep_scan_prefix,
        "deep_scan_done": eng.deep_scan_done.load(Ordering::SeqCst),
        "deep_scan_total": eng.deep_scan_total.load(Ordering::SeqCst),
        "local_ips": local_ips,
        "identity_short": identity_short,
        "pairing_key": LOCAL_KEY.lock().map(|v| v.clone()).unwrap_or_default(),
        "peers": peers,
        "pending_confirm": pending_confirm,
        "pending_p2p": pending_p2p,
        "p2p_disconnect_seq": eng.p2p_disconnect_seq.load(Ordering::SeqCst),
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
        .enumerate()
        .map(|(index,line)| {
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
                "rowId": history_id(index,line),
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
    let _guard = crate::history::WRITE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = crate::history::log_file();
    let _ = std::fs::remove_file(&path);
    0
}

fn history_id(index: usize, line: &str) -> String {
    use sha2::{Digest, Sha256};
    format!("{index}:{:x}", Sha256::digest(line.as_bytes()))
}

#[no_mangle]
pub unsafe extern "C" fn hashare_delete_history(raw: *const c_char) -> i32 {
    let Some(json) = cstr_to_string(raw) else { return -1 };
    let Ok(mut ids) = serde_json::from_str::<std::collections::HashSet<String>>(&json) else { return -1 };
    let _guard = crate::history::WRITE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = crate::history::log_file();
    let Ok(text) = std::fs::read_to_string(&path) else { return -2 };
    let mut lines = text.lines();
    let Some(header) = lines.next() else { return -2 };
    let mut kept = format!("{header}\n");
    for (index,line) in lines.filter(|l| !l.trim().is_empty()).enumerate() {
        if !ids.remove(&history_id(index,line)) {
            kept.push_str(line);
            kept.push('\n');
        }
    }
    if !ids.is_empty() { return -3; }
    let temp = path.with_extension("log.new");
    match std::fs::write(&temp, kept).and_then(|_| std::fs::rename(&temp,&path)) {
        Ok(()) => 0,
        Err(_) => { let _ = std::fs::remove_file(temp); -4 }
    }
}


#[cfg(all(test, any(windows, target_os = "linux")))]
#[test]
fn desktop_keepalive_excludes_self_duplicates_and_unrelated_networks() {
    let ip = |s: &str| s.parse::<Ipv4Addr>().unwrap();
    let nic = crate::net::Nic {
        ip: ip("10.194.1.2"),
        mask: ip("255.255.255.0"),
        broadcast: ip("10.194.1.255"),
    };
    let mut targets = vec![ip("10.194.1.3")];
    let hosts = ["10.194.1.2", "10.194.1.3", "10.194.1.4", "10.194.1.4",
        "10.195.1.5", "10.194.1.255", "10.194.1.0", "192.168.0.1"].map(ip);
    refresh_targets(&mut targets, &[], &hosts);
    assert_eq!(targets.len(), 1);
    refresh_targets(&mut targets, &[nic], &hosts);
    assert_eq!(targets, [ip("10.194.1.3"), ip("10.194.1.4"), ip("10.195.1.5")]);
}
