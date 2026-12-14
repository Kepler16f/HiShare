use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use rand::RngCore;
use serde_json::Value;

use crate::{Error, Result};

pub const PORT: u16 = 5684;

pub const MULTICAST: Ipv4Addr = Ipv4Addr::new(224, 0, 0, 1);

static SCAN_NOW: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub fn request_scan() {
    SCAN_NOW.store(true, std::sync::atomic::Ordering::Relaxed);
}

pub fn take_scan_request() -> bool {
    SCAN_NOW.swap(false, std::sync::atomic::Ordering::Relaxed)
}
pub const SHARE_CAPABILITY_BIT: u64 = 256;

#[derive(Debug, Clone)]
pub struct Peer {
    pub id: String,
    pub host: String,
    pub port: u16,
    pub name: String,
    pub brand: String,
    pub kind: String,
    pub last_seen: Instant,

    pub accepts: bool,
    pub explicit_off: bool,
}

pub fn is_discovery_packet(data: &[u8]) -> bool {
    data.len() >= 32 && data.windows(15).any(|w| w == b"device_discover")
}

pub fn discovery_beacon(local_ip: &str, port: u16, identity: &str, name: &str, discovering: bool) -> Vec<u8> {

    let seq_no = (rand::random::<u16>()) as u32;
    let device_id = format!(r#"{{"UDID":"{identity}"}}"#);
    let mode = if discovering { 1 } else { 10 };

    let mut json = if discovering {
        format!(
            concat!(
                r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":{},"#,
                r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"summary:{},nbVer:9,OH:1,icon:1,abl:31,rssi:-58","#,
                r#""wlanIp":"{}","capabilityBitmap":[{}],"bType":5,"seqNo":{}"#
            ),
            json_string(&device_id),
            json_string(crate::clip_chars(name, 60)),
            DEVICE_TYPE_PC,
            mode,
            port,
            summary_hex(identity),
            local_ip,
            CAPABILITY_BITS,
            seq_no
        )
    } else {
        format!(
            concat!(
                r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":{},"#,
                r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"osType:2,nbVer:9,rssi:-58,abl:8","#,
                r#""wlanIp":"{}","capabilityBitmap":[{}],"bType":5,"seqNo":{}"#
            ),
            json_string(&device_id),
            json_string(crate::clip_chars(name, 60)),
            DEVICE_TYPE_PC,
            mode,
            port,
            local_ip,
            CAPABILITY_BITS,
            seq_no
        )
    };
    json.push('}');

    let mut out = Vec::with_capacity(32 + json.len());
    if discovering {
        out.extend_from_slice(&[0x50, 0x02]);
        out.extend_from_slice(&(rand::random::<u16>()).to_be_bytes());
        push_option(&mut out, 3, local_ip.as_bytes());
        push_option(&mut out, 8, b"device_discover");
        out.push(0xFF);
    } else {
        let mut token = [0u8; 4];
        rand::rngs::OsRng.fill_bytes(&mut token);
        out.extend_from_slice(&[0x42, 0x02]);
        out.extend_from_slice(&token);
        out.extend_from_slice(&[0xBD, 0x02]);
        out.extend_from_slice(b"device_discover");
        out.extend_from_slice(&[0x11, 0x32]);
        out.push(0xFF);
    }
    out.extend_from_slice(json.as_bytes());
    crate::trace::discovery_build(local_ip, port, name, DEVICE_TYPE_PC);
    out
}

/// Builds a goodbye discovery packet signaling that local sharing has been turned off.
pub fn discovery_goodbye(local_ip: &str, port: u16, identity: &str, name: &str) -> Vec<u8> {
    let seq_no = (rand::random::<u16>()) as u32;
    let device_id = format!(r#"{{"UDID":"{identity}"}}"#);
    let json = format!(
        concat!(
            r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":10,"#,
            r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"osType:2,nbVer:9,shareOff:1","#,
            r#""wlanIp":"{}","capabilityBitmap":[0],"bType":5,"seqNo":{}}}"#
        ),
        json_string(&device_id),
        json_string(crate::clip_chars(name, 60)),
        DEVICE_TYPE_PC,
        port,
        local_ip,
        seq_no
    );

    let mut out = Vec::with_capacity(32 + json.len());
    let mut token = [0u8; 4];
    rand::rngs::OsRng.fill_bytes(&mut token);
    out.extend_from_slice(&[0x42, 0x02]);
    out.extend_from_slice(&token);
    out.extend_from_slice(&[0xBD, 0x02]);
    out.extend_from_slice(b"device_discover");
    out.extend_from_slice(&[0x11, 0x32]);
    out.push(0xFF);
    out.extend_from_slice(json.as_bytes());
    out
}

fn push_option(out: &mut Vec<u8>, delta: u8, value: &[u8]) {
    let len = value.len();
    if len < 13 {
        out.push((delta << 4) | len as u8);
    } else {
        out.push((delta << 4) | 13);
        out.push((len - 13) as u8);
    }
    out.extend_from_slice(value);
}

pub fn advertisement_query_harmony(local_ip: &str, port: u16, identity: &str, name: &str) -> Vec<u8> {
    let mut token = [0u8; 4];
    rand::rngs::OsRng.fill_bytes(&mut token);
    let seq_no = (rand::random::<u16>()) as u32;
    let device_id = format!(r#"{{"UDID":"{identity}"}}"#);
    let json = format!(
        concat!(
            r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":1,"#,
            r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"osType:2,nbVer:9,rssi:-58,abl:8","#,
            r#""wlanIp":"{}","capabilityBitmap":[{}],"bType":5,"seqNo":{},"#,
            r#""coapUri":"coap://{}/device_discover""#
        ),
        json_string(&device_id),
        json_string(crate::clip_chars(name, 60)),
        DEVICE_TYPE_PC,
        port,
        local_ip,
        CAPABILITY_BITS,
        seq_no,
        local_ip
    ) + "}";

    let mut out = Vec::with_capacity(32 + json.len());
    out.extend_from_slice(&[0x42, 0x02]);
    out.extend_from_slice(&token);
    out.extend_from_slice(&[0xBD, 0x02]);
    out.extend_from_slice(b"device_discover");
    out.extend_from_slice(&[0x11, 0x32]);
    out.push(0xFF);
    out.extend_from_slice(json.as_bytes());
    out
}

fn summary_hex(identity: &str) -> String {
    use sha1::{Digest, Sha1};
    let mut hasher = Sha1::new();
    hasher.update(identity.as_bytes());
    hasher.finalize().iter().map(|b| format!("{b:02X}")).collect()
}

const CAPABILITY_BITS: u64 = 455;

const DEVICE_TYPE_PC: u32 = 12;

fn json_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn parse_options(data: &[u8]) -> Result<(usize, HashMap<u64, Vec<u8>>)> {
    let mut offset = 0usize;
    let mut number = 0u64;
    let mut options: HashMap<u64, Vec<u8>> = HashMap::new();

    let read_extended = |nibble: u8, offset: &mut usize| -> Result<u64> {
        match nibble {
            n if n < 13 => Ok(n as u64),
            13 => {
                if *offset >= data.len() {
                    return Err(Error::Truncated);
                }
                let v = data[*offset] as u64 + 13;
                *offset += 1;
                Ok(v)
            }
            14 => {
                if *offset + 2 > data.len() {
                    return Err(Error::Truncated);
                }
                let v = u16::from_be_bytes([data[*offset], data[*offset + 1]]) as u64 + 269;
                *offset += 2;
                Ok(v)
            }
            _ => Err(Error::Format),
        }
    };

    while offset < data.len() && data[offset] != 0xFF {
        let initial = data[offset];
        offset += 1;
        number += read_extended(initial >> 4, &mut offset)?;
        let length = read_extended(initial & 0x0F, &mut offset)? as usize;
        if offset + length > data.len() || options.len() >= 16 {
            return Err(Error::Truncated);
        }
        options.insert(number, data[offset..offset + length].to_vec());
        offset += length;
    }
    Ok((offset, options))
}

pub fn discovery_ack(message_id: [u8; 2]) -> [u8; 4] {
    [0x60, 0x00, message_id[0], message_id[1]]
}

pub fn parse_discovery_beacon(
    data: &[u8],
    host: &str,
    lans: &[crate::net::Nic],
) -> Result<(Peer, bool, [u8; 2])> {
    parse_discovery_beacon_with_policy(
        data,
        host,
        lans,
        crate::net::campus_mode,
        crate::net::is_peer_ip_allowed,
    )
}

fn parse_discovery_beacon_with_policy(
    data: &[u8],
    host: &str,
    lans: &[crate::net::Nic],
    campus_enabled: impl Fn() -> bool,
    peer_is_allowed: impl FnOnce(Ipv4Addr) -> bool,
) -> Result<(Peer, bool, [u8; 2])> {
    let src: Ipv4Addr = host.parse().map_err(|_| Error::Format)?;
    if crate::net::is_fake_tun_ip(src) {
        return Err(Error::Protocol("忽略虚拟 VPN / Fake-IP 地址".into()));
    }
    if lans.iter().any(|nic| nic.ip == src) {
        return Err(Error::Protocol("本机自己的广播".into()));
    }
    let known_peer = peer_is_allowed(src);
    if !crate::net::campus_allows_with(lans, src, known_peer, &campus_enabled) {
        return Err(Error::Protocol("源地址不在本网段".into()));
    }
    if data.len() < 4 || data[0] >> 6 != 1 || (data[0] & 0x0F) > 8 {
        return Err(Error::Format);
    }
    let message_type = (data[0] >> 4) & 3;
    let token_size = (data[0] & 0x0F) as usize;
    if message_type > 1 || data[1] != 2 || 4 + token_size > data.len() {
        return Err(Error::Format);
    }

    let mut offset = 4 + token_size;
    let (payload_marker, options) = parse_options(&data[offset..])?;
    offset += payload_marker;

    match options.get(&11) {
        Some(v) if v == b"device_discover" => {}
        _ => return Err(Error::Format),
    }
    if offset >= data.len() {
        return Err(Error::Truncated);
    }
    let mut payload = &data[offset + 1..];
    if payload.last() == Some(&0) {
        payload = &payload[..payload.len() - 1];
    }

    let value: Value = serde_json::from_slice(payload).map_err(|_| Error::Format)?;
    let obj = value.as_object().ok_or(Error::Format)?;

    let wlan_ip = obj.get("wlanIp").and_then(|v| v.as_str()).unwrap_or("");
    if wlan_ip != host {
        let cross_ok = (campus_enabled() || known_peer) && wlan_ip.parse::<Ipv4Addr>().is_ok();
        if !cross_ok {
            return Err(Error::Protocol("广播地址与源 IP 不一致".into()));
        }
    }
    if obj.get("bType").and_then(|v| v.as_u64()) != Some(5) {
        return Err(Error::Format);
    }

    let caps = obj
        .get("capabilityBitmap")
        .and_then(|v| v.as_array())
        .ok_or(Error::Format)?;
    if caps.is_empty() || caps.len() > 4 {
        return Err(Error::Format);
    }
    let first_cap = caps[0].as_u64().unwrap_or(0);

    let kind = match obj.get("type").and_then(|v| v.as_u64()) {
        Some(12) => "computer",
        Some(14) => "phone",
        Some(17) => "tablet",
        _ => "unknown",
    };

    let extend = obj
        .get("extendServiceData")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let explicit_off = extend
        .split(',')
        .any(|item| item.trim().eq_ignore_ascii_case("shareOff:1"));
    let accepts = !explicit_off && (first_cap & SHARE_CAPABILITY_BIT != 0);

    let service = obj.get("serviceData").and_then(|v| v.as_str()).unwrap_or("");
    let port = service
        .split(',')
        .find_map(|item| item.trim().strip_prefix("port:"))
        .and_then(|s| s.parse::<u16>().ok())
        .ok_or(Error::Format)?;

    let name = obj.get("devicename").and_then(|v| v.as_str()).unwrap_or("Huawei").to_string();

    let device_id = obj
        .get("deviceId")
        .and_then(|v| v.as_str())
        .and_then(|s| serde_json::from_str::<Value>(s).ok())
        .and_then(|v| v.get("UDID").and_then(|u| u.as_str()).map(|s| s.trim().to_string()))
        .unwrap_or_default();

    let peer = Peer {
        id: device_id,
        host: host.to_string(),
        port,
        name,
        brand: "Huawei".to_string(),
        kind: kind.to_string(),
        last_seen: Instant::now(),
        accepts,
        explicit_off,
    };

    let confirmable = message_type == 0;
    let message_id = [data[2], data[3]];
    crate::trace::discovery_rx(&peer);
    Ok((peer, confirmable, message_id))
}

fn unicast_target(target: &str) -> Result<Ipv4Addr> {
    target.parse().map_err(|_| Error::Argument)
}

pub struct DiscoverySocket {
    socket: UdpSocket,
}

impl DiscoverySocket {
    pub fn bind() -> Result<Self> {
        let socket = UdpSocket::bind(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), PORT))
            .map_err(|e| Error::Io(format!("绑定 0.0.0.0:{PORT} 失败: {e}")))?;
        socket
            .set_broadcast(true)
            .map_err(|e| Error::Io(format!("开启广播失败: {e}")))?;
        socket
            .set_read_timeout(Some(Duration::from_millis(120)))
            .map_err(|e| Error::Io(e.to_string()))?;
        #[cfg(windows)]
        {
            let lans = crate::net::lans();
            if lans.is_empty() {
                let _ = socket.join_multicast_v4(&MULTICAST, &Ipv4Addr::UNSPECIFIED);
            } else {
                for nic in &lans {
                    let _ = socket.join_multicast_v4(&MULTICAST, &nic.ip);
                }
            }
        }
        #[cfg(not(windows))]
        let _ = socket.join_multicast_v4(&MULTICAST, &Ipv4Addr::UNSPECIFIED);
        Ok(Self { socket })
    }

    pub fn try_clone(&self) -> Result<Self> {
        let socket = self
            .socket
            .try_clone()
            .map_err(|e| Error::Io(format!("克隆发现套接字失败: {e}")))?;
        Ok(Self { socket })
    }

    pub fn send(&self, dst: Ipv4Addr, data: &[u8]) -> Result<()> {
        self.send_to_port(dst, PORT, data)
    }

    pub fn send_to_port(&self, dst: Ipv4Addr, port: u16, data: &[u8]) -> Result<()> {
        let p = if port == 0 { PORT } else { port };
        #[cfg(windows)]
        crate::net::bind_udp_to_physical_if(&self.socket, dst);
        self.socket
            .send_to(data, SocketAddr::new(IpAddr::V4(dst), p))
            .map_err(|e| Error::Io(format!("发送到 {dst}:{p} 失败: {e}")))?;
        crate::trace::discovery_tx(&dst.to_string(), data);
        Ok(())
    }

    pub fn transmit(&self, target: &str, data: &[u8]) -> Result<()> {
        self.send(unicast_target(target)?, data)
    }

    pub fn transmit_port(&self, target: &str, port: u16, data: &[u8]) -> Result<()> {
        self.send_to_port(unicast_target(target)?, port, data)
    }

    pub fn recv(&self) -> Option<(String, Vec<u8>)> {
        self.recv_with_port().map(|(h, _, d)| (h, d))
    }

    pub fn recv_with_port(&self) -> Option<(String, u16, Vec<u8>)> {
        let mut buf = vec![0u8; 8192];
        match self.socket.recv_from(&mut buf) {
            Ok((n, addr)) => {
                buf.truncate(n);
                let host = addr.ip().to_string();
                crate::trace::discovery_rx_raw(&host, &buf);
                Some((host, addr.port(), buf))
            }
            Err(_) => None,
        }
    }

    pub fn recv_batch(&self, max: usize) -> Vec<(String, Vec<u8>)> {
        self.recv_batch_with_port(max)
            .into_iter()
            .map(|(h, _, d)| (h, d))
            .collect()
    }

    pub fn recv_batch_with_port(&self, max: usize) -> Vec<(String, u16, Vec<u8>)> {
        let mut out = Vec::new();
        let Some(first) = self.recv_with_port() else {
            return out;
        };
        out.push(first);
        if max <= 1 {
            return out;
        }
        if self.socket.set_nonblocking(true).is_ok() {
            while out.len() < max {
                let mut buf = vec![0u8; 8192];
                match self.socket.recv_from(&mut buf) {
                    Ok((n, addr)) => {
                        buf.truncate(n);
                        let host = addr.ip().to_string();
                        crate::trace::discovery_rx_raw(&host, &buf);
                        out.push((host, addr.port(), buf));
                    }
                    Err(_) => break,
                }
            }
            let _ = self.socket.set_nonblocking(false);
            let _ = self
                .socket
                .set_read_timeout(Some(Duration::from_millis(120)));
        }
        out
    }
}

struct ProbeStore {
    ips: Mutex<Vec<Ipv4Addr>>,
    subnets: Mutex<Vec<[u8; 3]>>,
    sweep_requested: std::sync::atomic::AtomicBool,
}

fn probe_store() -> &'static ProbeStore {
    static STORE: OnceLock<ProbeStore> = OnceLock::new();
    STORE.get_or_init(|| {
        let ips = load_probe_ips_disk();
        for ip in &ips {
            crate::net::allow_peer_ip(*ip);
        }
        let subnets = load_probe_subnets_disk();
        ProbeStore {
            ips: Mutex::new(ips),
            subnets: Mutex::new(subnets),
            sweep_requested: std::sync::atomic::AtomicBool::new(true),
        }
    })
}

fn load_probe_ips_disk() -> Vec<Ipv4Addr> {
    let mut out = Vec::new();
    if let Ok(text) = std::fs::read_to_string(crate::store::path("probe_ips.json")) {
        if let Ok(arr) = serde_json::from_str::<Vec<String>>(&text) {
            for s in arr {
                if let Ok(ip) = s.trim().parse::<Ipv4Addr>() {
                    if !out.contains(&ip) && out.len() < 32 {
                        out.push(ip);
                    }
                }
            }
        }
    }
    if let Ok(env_val) = std::env::var("HISHARE_PROBE_IPS") {
        for part in env_val.split(|c: char| c == ',' || c == ';' || c.is_whitespace()) {
            if let Ok(ip) = part.trim().parse::<Ipv4Addr>() {
                if !out.contains(&ip) && out.len() < 32 {
                    out.push(ip);
                }
            }
        }
    }
    out
}

fn save_probe_ips_disk(ips: &[Ipv4Addr]) {
    let list: Vec<String> = ips.iter().map(|ip| ip.to_string()).collect();
    if let Ok(text) = serde_json::to_string(&list) {
        let _ = std::fs::write(crate::store::path("probe_ips.json"), text);
    }
}

fn load_probe_subnets_disk() -> Vec<[u8; 3]> {
    let Ok(text) = std::fs::read_to_string(crate::store::path("probe_subnets.json")) else {
        return Vec::new();
    };
    let Ok(arr) = serde_json::from_str::<Vec<String>>(&text) else {
        return Vec::new();
    };
    arr.into_iter().filter_map(|s| parse_subnet24(&s)).take(16).collect()
}

fn save_probe_subnets_disk(subnets: &[[u8; 3]]) {
    let list: Vec<String> = subnets
        .iter()
        .map(|s| format!("{}.{}.{}", s[0], s[1], s[2]))
        .collect();
    if let Ok(text) = serde_json::to_string(&list) {
        let _ = std::fs::write(crate::store::path("probe_subnets.json"), text);
    }
}

pub fn parse_subnet24(raw: &str) -> Option<[u8; 3]> {
    let clean = raw
        .trim()
        .trim_end_matches("/24")
        .trim_end_matches(".*")
        .trim_end_matches('.');
    let parts: Vec<&str> = clean.split('.').collect();
    if parts.len() != 3 {
        return None;
    }
    let a = parts[0].parse::<u8>().ok()?;
    let b = parts[1].parse::<u8>().ok()?;
    let c = parts[2].parse::<u8>().ok()?;
    if a == 0 || a == 127 || a >= 224 {
        return None;
    }
    Some([a, b, c])
}

pub fn request_campus_sweep() {
    probe_store()
        .sweep_requested
        .store(true, std::sync::atomic::Ordering::SeqCst);
    request_scan();
}

pub fn take_campus_sweep() -> bool {
    probe_store()
        .sweep_requested
        .swap(false, std::sync::atomic::Ordering::SeqCst)
}

pub fn probe_ips_snapshot() -> Vec<Ipv4Addr> {
    probe_store()
        .ips
        .lock()
        .map(|v| v.clone())
        .unwrap_or_default()
}

pub fn probe_subnets_snapshot() -> Vec<[u8; 3]> {
    probe_store()
        .subnets
        .lock()
        .map(|v| v.clone())
        .unwrap_or_default()
}

pub fn learn_subnet24(ip: Ipv4Addr) {
    if !crate::net::is_private_lan(ip) {
        return;
    }
    let store = probe_store();
    if store.ips.lock().map(|l| l.contains(&ip)).unwrap_or(false) {
        return;
    }
    let o = ip.octets();
    let prefix = [o[0], o[1], o[2]];
    let lans = crate::net::lans();
    if lans.iter().any(|nic| {
        let no = nic.ip.octets();
        no[0] == prefix[0] && no[1] == prefix[1] && no[2] == prefix[2]
    }) {
        return;
    }
    let mut added = false;
    if let Ok(mut list) = store.subnets.lock() {
        if !list.contains(&prefix) {
            if list.len() >= 16 {
                list.remove(0);
            }
            list.push(prefix);
            added = true;
        }
        if added {
            save_probe_subnets_disk(&list);
        }
    }
}

pub fn add_probe_target(raw: &str) -> std::result::Result<String, String> {
    let trimmed = raw.trim();
    if let Ok(addr) = trimmed.parse::<Ipv4Addr>() {
        if !crate::net::is_private_lan(addr) {
            return Err("请输入局域网 / 校园网私网 IPv4 地址（如 10.195.12.88）".to_string());
        }
        crate::net::allow_peer_ip(addr);
        let store = probe_store();
        if let Ok(mut list) = store.ips.lock() {
            if !list.contains(&addr) {
                if list.len() >= 32 {
                    list.remove(0);
                }
                list.push(addr);
            }
            save_probe_ips_disk(&list);
        }
        request_scan();
        return Ok(addr.to_string());
    }
    if let Some(sub24) = parse_subnet24(trimmed) {
        let store = probe_store();
        if let Ok(mut list) = store.subnets.lock() {
            if !list.contains(&sub24) {
                if list.len() >= 16 {
                    list.remove(0);
                }
                list.push(sub24);
            }
            save_probe_subnets_disk(&list);
        }
        request_campus_sweep();
        return Ok(format!("{}.{}.{}.*", sub24[0], sub24[1], sub24[2]));
    }
    Err("格式无效：请输入单 IP（如 10.195.12.88）或 /24 网段（如 10.195.12）".to_string())
}

pub fn clear_probe_targets() {
    let store = probe_store();
    if let Ok(mut ips) = store.ips.lock() {
        ips.clear();
        save_probe_ips_disk(&ips);
    }
    if let Ok(mut subs) = store.subnets.lock() {
        subs.clear();
        save_probe_subnets_disk(&subs);
    }
}

pub fn probe_summary() -> String {
    let mut items: Vec<String> = probe_subnets_snapshot()
        .into_iter()
        .map(|s| format!("{}.{}.{}.*", s[0], s[1], s[2]))
        .collect();
    items.extend(probe_ips_snapshot().into_iter().map(|ip| ip.to_string()));
    if items.is_empty() {
        "暂无已保存目标".to_string()
    } else {
        items.join("、")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keepalive_packet_is_not_discovery() {

        assert!(!is_discovery_packet(&[0x60, 0x00, 0xF5, 0x8E]));
        assert!(!is_discovery_packet(&[]));

        let pkt = discovery_beacon("192.168.1.5", 41234, "AABB", "PC", true);
        assert!(is_discovery_packet(&pkt));
        let answer = discovery_beacon("192.168.1.5", 41234, "AABB", "PC", false);
        assert!(is_discovery_packet(&answer));

        assert!(!is_discovery_packet(&vec![0u8; 100]));
    }

    #[test]
    fn advertisement_shape() {

        let query = discovery_beacon("192.168.1.5", 41234, "AABBCCDDEEFF", "我的电脑", true);
        assert_eq!(&query[0..2], &[0x50, 0x02]);
        assert!(query.windows(15).any(|w| w == b"device_discover"));
        assert_eq!(*query.last().unwrap(), b'}');
        let text = String::from_utf8_lossy(&query);
        assert!(text.contains(r#""wlanIp":"192.168.1.5""#));
        assert!(text.contains(r#""mode":1"#));
        assert!(text.contains("summary:"));

        assert!(text.contains(r#""type":12"#));

        let answer = discovery_beacon("192.168.1.5", 41234, "AABBCCDDEEFF", "我的电脑", false);
        assert_eq!(&answer[0..2], &[0x42, 0x02]);
        let text = String::from_utf8_lossy(&answer);
        assert!(text.contains(r#""mode":10"#));
        assert!(text.contains("osType:2"));
    }

    #[test]
    fn json_escaping() {
        assert_eq!(json_string(r#"a"b"#), r#""a\"b""#);
    }

    #[test]
    fn ack_frame_shape() {

        let ack = discovery_ack([0xD8, 0x3C]);
        assert_eq!(ack, [0x60, 0x00, 0xD8, 0x3C]);
        assert_eq!((ack[0] >> 4) & 3, 2);
        assert_eq!(ack[1], 0x00);
    }

    fn lans() -> Vec<crate::net::Nic> {
        let row = |ip: &str, mask: &str| -> (u32, u32) {
            let ip: Ipv4Addr = ip.parse().unwrap();
            let mask: Ipv4Addr = mask.parse().unwrap();
            (
                u32::from_ne_bytes(ip.octets()),
                u32::from_ne_bytes(mask.octets()),
            )
        };
        crate::net::nics_from_rows(&[
            row("192.168.123.3", "255.255.255.0"),
            row("10.8.3.4", "255.255.0.0"),
        ])
    }

    #[test]
    fn transmit_takes_only_a_real_ip() {
        assert_eq!(
            unicast_target("192.168.123.7").unwrap(),
            Ipv4Addr::new(192, 168, 123, 7)
        );
        assert!(unicast_target("broadcast").is_err(), "不许再走全局广播");
        assert!(unicast_target("multicast").is_err(), "不许再走组播发送");
    }

    #[test]
    fn phone_on_either_nic_is_accepted() {
        for ip in ["192.168.123.7", "10.8.9.7"] {
            let pkt = discovery_beacon(ip, 41234, "AABB", "nova", false);
            let got = parse_discovery_beacon(&pkt, ip, &lans());
            assert!(got.is_ok(), "{ip} 应当被接受：{got:?}");
        }
    }

    #[test]
    fn own_broadcast_is_dropped() {
        let ip = "192.168.123.3";
        let pkt = discovery_beacon(ip, 41234, "AABB", "PC", true);
        let err = parse_discovery_beacon(&pkt, ip, &lans()).unwrap_err();
        assert!(err.to_string().contains("本机"), "自己的广播会被回环收到，必须丢：{err}");
    }

    #[test]
    fn foreign_subnet_follows_campus_policy() {
        let ip = "172.16.0.9";
        let pkt = discovery_beacon(ip, 41234, "AABB", "nova", false);
        let lans = lans();
        let err = parse_discovery_beacon_with_policy(&pkt, ip, &lans, || false, |_| false)
            .unwrap_err();
        assert!(err.to_string().contains("网段"), "{err}");
        assert!(parse_discovery_beacon_with_policy(&pkt, ip, &lans, || true, |_| false).is_ok());
    }
}
