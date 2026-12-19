use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicU8, Ordering};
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

const DEVICE_TYPE_UNKNOWN: u8 = 0;
const DEVICE_TYPE_PC: u8 = 12;
const DEVICE_TYPE_PHONE: u8 = 14;
const DEVICE_TYPE_TABLET: u8 = 17;

static DEVICE_TYPE: AtomicU8 = AtomicU8::new(DEVICE_TYPE_PC);

fn device_type_for_kind(kind: &str) -> Option<u8> {
    match kind {
        "phone" => Some(DEVICE_TYPE_PHONE),
        "tablet" => Some(DEVICE_TYPE_TABLET),
        "android" => Some(DEVICE_TYPE_UNKNOWN),
        _ => None,
    }
}

pub(crate) fn set_device_kind(kind: &str) -> bool {
    let Some(device_type) = device_type_for_kind(kind) else { return false };
    DEVICE_TYPE.store(device_type, Ordering::Relaxed);
    true
}

fn finish_discovery_json(json: &mut String, device_type: u8) {
    if device_type == DEVICE_TYPE_UNKNOWN {
        json.push_str(r#","hishareDeviceKind":"android""#);
    }
    json.push('}');
}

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
    let device_type = DEVICE_TYPE.load(Ordering::Relaxed);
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
            device_type,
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
            device_type,
            mode,
            port,
            local_ip,
            CAPABILITY_BITS,
            seq_no
        )
    };
    finish_discovery_json(&mut json, device_type);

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
    crate::trace::discovery_build(local_ip, port, name, u32::from(device_type));
    out
}

/// Builds a goodbye discovery packet signaling that local sharing has been turned off.
pub fn discovery_goodbye(local_ip: &str, port: u16, identity: &str, name: &str) -> Vec<u8> {
    let seq_no = (rand::random::<u16>()) as u32;
    let device_type = DEVICE_TYPE.load(Ordering::Relaxed);
    let device_id = format!(r#"{{"UDID":"{identity}"}}"#);
    let mut json = format!(
        concat!(
            r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":10,"#,
            r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"osType:2,nbVer:9,shareOff:1","#,
            r#""wlanIp":"{}","capabilityBitmap":[0],"bType":5,"seqNo":{}"#
        ),
        json_string(&device_id),
        json_string(crate::clip_chars(name, 60)),
        device_type,
        port,
        local_ip,
        seq_no
    );
    finish_discovery_json(&mut json, device_type);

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
    let device_type = DEVICE_TYPE.load(Ordering::Relaxed);
    let device_id = format!(r#"{{"UDID":"{identity}"}}"#);
    let mut json = format!(
        concat!(
            r#"{{"deviceId":{},"devicename":{},"type":{},"hicomversion":"","mode":1,"#,
            r#""deviceHash":"","serviceData":"port:{},","extendServiceData":"osType:2,nbVer:9,rssi:-58,abl:8","#,
            r#""wlanIp":"{}","capabilityBitmap":[{}],"bType":5,"seqNo":{},"#,
            r#""coapUri":"coap://{}/device_discover""#
        ),
        json_string(&device_id),
        json_string(crate::clip_chars(name, 60)),
        device_type,
        port,
        local_ip,
        CAPABILITY_BITS,
        seq_no,
        local_ip
    );
    finish_discovery_json(&mut json, device_type);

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
    let src: Ipv4Addr = host.parse().map_err(|_| Error::Format)?;
    if crate::net::is_fake_tun_ip(src) {
        return Err(Error::Protocol("忽略虚拟 VPN / Fake-IP 地址".into()));
    }
    if lans.iter().any(|nic| nic.ip == src) {
        return Err(Error::Protocol("本机自己的广播".into()));
    }
    let in_local_lan = lans.iter().any(|nic| nic.contains(src));
    let in_campus_lan = crate::net::campus_mode()
        && (lans
            .iter()
            .any(|nic| crate::net::same_campus_class(nic.ip, src))
            || crate::net::is_private_lan(src));
    let explicitly_allowed = crate::net::is_peer_ip_allowed(src);
    if !in_local_lan && !in_campus_lan && !explicitly_allowed {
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
        // Multi-NIC / VPN / cross-subnet peers (e.g. Windows HiShare with virtual adapters)
        // may embed another local adapter IP in `wlanIp`; when cross-subnet or explicitly probed,
        // trust the real UDP source IP `host` as long as `wlanIp` is a valid IPv4 address.
        let cross_ok =
            (in_campus_lan || explicitly_allowed) && wlan_ip.parse::<Ipv4Addr>().is_ok();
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

    let kind = discovery_kind(obj);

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

fn discovery_kind(obj: &serde_json::Map<String, Value>) -> &'static str {
    match obj.get("hishareDeviceKind").and_then(Value::as_str) {
        Some("phone") => return "phone",
        Some("tablet") => return "tablet",
        Some("android") => return "android",
        _ => {}
    }
    let has_android_id = obj.get("hishareAndroidId").and_then(Value::as_str)
        .is_some_and(|id| id.len() == 64 && id.bytes().all(|byte| byte.is_ascii_hexdigit()));
    match obj.get("type").and_then(Value::as_u64) {
        Some(value) if value == u64::from(DEVICE_TYPE_PHONE) => "phone",
        Some(value) if value == u64::from(DEVICE_TYPE_TABLET) => "tablet",
        _ if has_android_id => "android",
        Some(value) if value == u64::from(DEVICE_TYPE_PC) => "computer",
        _ => "unknown",
    }
}

fn unicast_target(target: &str) -> Result<Ipv4Addr> {
    target.parse().map_err(|_| Error::Argument)
}

pub struct DiscoverySocket {
    socket: UdpSocket,
    pub target_port: u16,
    pub bound_port: u16,
    pub shared_fallback: bool,
}

#[cfg(unix)]
fn bind_udp_reusable(ip: Ipv4Addr, port: u16, reuse_port: bool) -> std::io::Result<UdpSocket> {
    use std::os::unix::io::FromRawFd;

    unsafe {
        let fd = libc::socket(libc::AF_INET, libc::SOCK_DGRAM, 0);
        if fd < 0 {
            return Err(std::io::Error::last_os_error());
        }
        let on: libc::c_int = 1;
        let _ = libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_REUSEADDR,
            &on as *const _ as *const libc::c_void,
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
        if reuse_port {
            let _ = libc::setsockopt(
                fd,
                libc::SOL_SOCKET,
                libc::SO_REUSEPORT,
                &on as *const _ as *const libc::c_void,
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
        }
        let buf_sz: libc::c_int = 512 * 1024;
        let _ = libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_RCVBUF,
            &buf_sz as *const _ as *const libc::c_void,
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
        let _ = libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_SNDBUF,
            &buf_sz as *const _ as *const libc::c_void,
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );

        let mut addr: libc::sockaddr_in = std::mem::zeroed();
        addr.sin_family = libc::AF_INET as libc::sa_family_t;
        addr.sin_port = port.to_be();
        addr.sin_addr = libc::in_addr {
            s_addr: u32::from_ne_bytes(ip.octets()),
        };

        let rc = libc::bind(
            fd,
            &addr as *const libc::sockaddr_in as *const libc::sockaddr,
            std::mem::size_of::<libc::sockaddr_in>() as libc::socklen_t,
        );
        if rc != 0 {
            let err = std::io::Error::last_os_error();
            libc::close(fd);
            return Err(err);
        }
        Ok(UdpSocket::from_raw_fd(fd))
    }
}

impl DiscoverySocket {
    pub fn bind() -> Result<Self> {
        Self::bind_on(PORT)
    }

    pub fn bind_on(discovery_port: u16) -> Result<Self> {
        let target_port = if discovery_port == 0 { PORT } else { discovery_port };
        let mut shared_fallback = false;

        #[cfg(unix)]
        let socket = {
            let primary = bind_udp_reusable(Ipv4Addr::UNSPECIFIED, target_port, true)
                .or_else(|_| bind_udp_reusable(Ipv4Addr::UNSPECIFIED, target_port, false));

            match primary {
                Ok(s) => s,
                Err(_) => {
                    // Try binding the specific LAN IP on target_port (can coexist with system wildcard/multicast listeners)
                    let nic_bound = crate::net::lans()
                        .into_iter()
                        .find_map(|nic| bind_udp_reusable(nic.ip, target_port, true).ok());
                    if let Some(s) = nic_bound {
                        s
                    } else {
                        // System daemon (e.g. Honor MagicOS HonorShare / MagicRing) exclusively holds target_port.
                        // Fall back to an ephemeral UDP port so active broadcast/unicast discovery STILL works!
                        shared_fallback = true;
                        bind_udp_reusable(Ipv4Addr::UNSPECIFIED, 0, false).map_err(|e| {
                            Error::Io(format!("绑定兼容发现端口失败: {e}"))
                        })?
                    }
                }
            }
        };

        #[cfg(not(unix))]
        let socket = UdpSocket::bind(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), target_port))
            .or_else(|_| {
                shared_fallback = true;
                UdpSocket::bind(SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), 0))
            })
            .map_err(|e| Error::Io(format!("绑定 0.0.0.0:{target_port} 失败: {e}")))?;

        let bound_port = socket.local_addr().map(|a| a.port()).unwrap_or(target_port);
        socket
            .set_broadcast(true)
            .map_err(|e| Error::Io(format!("开启广播失败: {e}")))?;
        socket
            .set_read_timeout(Some(Duration::from_millis(120)))
            .map_err(|e| Error::Io(e.to_string()))?;
        if !shared_fallback {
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
            #[cfg(target_os = "android")]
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
            #[cfg(not(any(windows, target_os = "android")))]
            {
                let _ = socket.join_multicast_v4(&MULTICAST, &Ipv4Addr::UNSPECIFIED);
            }
        }
        Ok(Self {
            socket,
            target_port,
            bound_port,
            shared_fallback,
        })
    }

    #[cfg(target_os = "android")]
    pub(crate) fn refresh_multicast(
        &self,
        previous: &[crate::net::Nic],
        current: &[crate::net::Nic],
    ) {
        if self.shared_fallback {
            return;
        }
        if previous.is_empty() && !current.is_empty() {
            let _ = self.socket.leave_multicast_v4(&MULTICAST, &Ipv4Addr::UNSPECIFIED);
        }
        for nic in previous {
            if !current.iter().any(|active| active.ip == nic.ip) {
                let _ = self.socket.leave_multicast_v4(&MULTICAST, &nic.ip);
            }
        }
        if current.is_empty() {
            let _ = self.socket.join_multicast_v4(&MULTICAST, &Ipv4Addr::UNSPECIFIED);
        } else {
            for nic in current {
                let _ = self.socket.join_multicast_v4(&MULTICAST, &nic.ip);
            }
        }
    }

    #[cfg(target_os = "android")]
    pub(crate) fn needs_rebind(&self, lans: &[crate::net::Nic]) -> bool {
        !lans.is_empty()
            && self.socket.local_addr().is_ok_and(|addr| {
                !addr.ip().is_unspecified()
                    && !lans.iter().any(|nic| addr.ip() == IpAddr::V4(nic.ip))
            })
    }

    pub fn send(&self, dst: Ipv4Addr, data: &[u8]) -> Result<()> {
        self.send_to_port(dst, self.target_port, data)
    }

    pub fn send_to_port(&self, dst: Ipv4Addr, port: u16, data: &[u8]) -> Result<()> {
        let p = if port == 0 { self.target_port } else { port };
        #[cfg(windows)]
        crate::net::bind_udp_to_physical_if(&self.socket, dst);
        self.socket
            .send_to(data, SocketAddr::new(IpAddr::V4(dst), p))
            .map_err(|e| Error::Io(format!("发送到 {dst}:{p} 失败: {e}")))?;
        crate::trace::discovery_tx(&dst.to_string(), data);
        Ok(())
    }

    pub fn try_clone(&self) -> Result<Self> {
        let socket = self
            .socket
            .try_clone()
            .map_err(|e| Error::Io(format!("克隆发现套接字失败: {e}")))?;
        Ok(Self {
            socket,
            target_port: self.target_port,
            bound_port: self.bound_port,
            shared_fallback: self.shared_fallback,
        })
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn advertised_type_matches_the_device_kind() {
        for (kind, wire_type) in [("phone", 14), ("tablet", 17), ("android", 0)] {
            let code = device_type_for_kind(kind).unwrap();
            let mut json = format!(r#"{{"type":{code}"#);
            finish_discovery_json(&mut json, code);
            let payload: Value = serde_json::from_str(&json).unwrap();
            assert_eq!(payload["type"], wire_type);
            assert_eq!(discovery_kind(payload.as_object().unwrap()), kind);
            assert_eq!(payload.get("hishareDeviceKind").is_some(), kind == "android");
        }
    }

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
    fn parser_uses_advertised_device_kind_before_the_legacy_wire_type() {
        let host = "192.168.123.7";
        let packet = discovery_beacon(host, 41234, "AABB", "Office desktop", true);
        let marker = packet.iter().rposition(|byte| *byte == 0xff).unwrap();
        let mut payload: Value = serde_json::from_slice(&packet[marker + 1..]).unwrap();
        let mut classify = |wire_type, kind: Option<&str>, android_id: Option<&str>| {
            payload["type"] = Value::from(wire_type);
            let obj = payload.as_object_mut().unwrap();
            obj.remove("hishareDeviceKind");
            obj.remove("hishareAndroidId");
            if let Some(kind) = kind {
                obj.insert("hishareDeviceKind".into(), Value::from(kind));
            }
            if let Some(id) = android_id {
                obj.insert("hishareAndroidId".into(), Value::from(id));
            }
            let mut beacon = packet[..=marker].to_vec();
            beacon.extend(serde_json::to_vec(&payload).unwrap());
            parse_discovery_beacon(&beacon, host, &lans()).unwrap().0.kind
        };
        for kind in ["phone", "tablet", "android"] {
            assert_eq!(classify(12, Some(kind), None), kind);
        }
        assert_eq!(classify(12, None, Some(&"a1".repeat(32))), "android");
        assert_eq!(classify(12, Some("unrecognized"), Some("invalid")), "computer");
        assert_eq!(classify(12, None, None), "computer");
        assert_eq!(classify(14, None, None), "phone");
        assert_eq!(classify(17, None, None), "tablet");
        assert_eq!(classify(99, None, None), "unknown");
    }

    #[test]
    fn own_broadcast_is_dropped() {
        let ip = "192.168.123.3";
        let pkt = discovery_beacon(ip, 41234, "AABB", "PC", true);
        let err = parse_discovery_beacon(&pkt, ip, &lans()).unwrap_err();
        assert!(err.to_string().contains("本机"), "自己的广播会被回环收到，必须丢：{err}");
    }

    #[test]
    fn foreign_subnet_is_dropped() {
        let ip = "172.16.0.9";
        let pkt = discovery_beacon(ip, 41234, "AABB", "nova", false);
        let err = parse_discovery_beacon(&pkt, ip, &lans()).unwrap_err();
        assert!(err.to_string().contains("网段"), "{err}");
    }

    #[test]
    fn goodbye_packet_sets_explicit_off_and_not_accepting() {
        let ip = "192.168.123.7";
        let pkt = discovery_goodbye(ip, 41234, "UDID-BYE", "PhoneBye");
        let (peer, _, _) = parse_discovery_beacon(&pkt, ip, &lans()).expect("goodbye parses");
        assert!(peer.explicit_off);
        assert!(!peer.accepts);
        assert_eq!(peer.id, "UDID-BYE");
    }
}
