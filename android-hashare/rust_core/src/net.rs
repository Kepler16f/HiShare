use std::net::Ipv4Addr;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Nic {
    pub ip: Ipv4Addr,
    pub mask: Ipv4Addr,
    pub broadcast: Ipv4Addr,
}

const MAX_NICS: usize = 16;

impl Nic {
    pub fn network(&self) -> u32 {
        u32::from(self.ip) & u32::from(self.mask)
    }

    pub fn contains(&self, ip: Ipv4Addr) -> bool {
        let mask = u32::from(self.mask);
        mask != 0 && (u32::from(ip) & mask) == self.network()
    }
}

pub fn nic_from_row(addr: u32, mask: u32) -> Option<Nic> {
    let ip = Ipv4Addr::from(addr.to_ne_bytes());
    let mask = Ipv4Addr::from(mask.to_ne_bytes());
    let bits = u32::from(mask);
    if bits == 0 || bits == u32::MAX {
        return None;
    }
    if ip.is_unspecified() || ip.is_loopback() || ip.is_link_local() {
        return None;
    }
    Some(Nic {
        ip,
        mask,
        broadcast: Ipv4Addr::from(u32::from(ip) | !bits),
    })
}

pub fn nics_from_rows(rows: &[(u32, u32)]) -> Vec<Nic> {
    let mut out: Vec<Nic> = Vec::new();
    for (addr, mask) in rows {
        let Some(nic) = nic_from_row(*addr, *mask) else {
            continue;
        };
        if out.iter().any(|seen| seen.network() == nic.network()) {
            continue;
        }
        out.push(nic);
        if out.len() >= MAX_NICS {
            break;
        }
    }
    out
}

#[cfg(windows)]
pub fn nics() -> Vec<Nic> {
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        GetIpAddrTable, MIB_IPADDRROW_XP, MIB_IPADDRTABLE,
    };

    let mut size = 0u32;
    unsafe {
        GetIpAddrTable(std::ptr::null_mut(), &mut size, 0);
    }
    if size < std::mem::size_of::<MIB_IPADDRTABLE>() as u32 {
        return Vec::new();
    }
    let mut buf = vec![0u32; (size as usize + 3) / 4];
    let table = buf.as_mut_ptr().cast::<MIB_IPADDRTABLE>();
    let rows: Vec<(u32, u32)> = unsafe {
        if GetIpAddrTable(table, &mut size, 0) != 0 {
            return Vec::new();
        }
        let count = (*table).dwNumEntries as usize;
        std::slice::from_raw_parts(
            std::ptr::addr_of!((*table).table).cast::<MIB_IPADDRROW_XP>(),
            count,
        )
        .iter()
        .map(|row| (row.dwAddr, row.dwMask))
        .collect()
    };
    nics_from_rows(&rows)
}

#[cfg(not(windows))]
static EXTERNAL_NICS: std::sync::Mutex<Vec<Nic>> = std::sync::Mutex::new(Vec::new());

#[cfg(not(windows))]
pub fn set_external_nics(rows: &[(u32, u32)]) {
    let parsed = nics_from_rows(rows);
    if let Ok(mut guard) = EXTERNAL_NICS.lock() {
        *guard = parsed;
    }
}

#[cfg(not(windows))]
pub fn nics() -> Vec<Nic> {
    EXTERNAL_NICS
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default()
}

static CAMPUS_MODE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static WIFI_SSID: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());

pub fn remember_wifi_ssid(ssid: &str) {
    let trimmed = ssid.trim();
    if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("true")
        || trimmed.eq_ignore_ascii_case("false")
        || trimmed.eq_ignore_ascii_case("<unknown ssid>")
    {
        return;
    }
    if let Ok(mut slot) = WIFI_SSID.lock() {
        if *slot != trimmed {
            *slot = trimmed.to_string();
            let path = crate::store::home().join("wifi_ssid.txt");
            let _ = std::fs::write(path, trimmed);
        }
    }
}

pub fn wifi_ssid() -> String {
    if let Ok(mut slot) = WIFI_SSID.lock() {
        if slot.is_empty() {
            let path = crate::store::home().join("wifi_ssid.txt");
            if let Ok(saved) = std::fs::read_to_string(path) {
                let t = saved.trim();
                if !t.is_empty() {
                    *slot = t.to_string();
                }
            }
        }
        return slot.clone();
    }
    String::new()
}

pub fn is_cross_subnet(local: &str, peer_ip: &str) -> bool {
    let (Ok(loc), Ok(peer)) = (local.parse::<Ipv4Addr>(), peer_ip.parse::<Ipv4Addr>()) else {
        return false;
    };
    if loc.is_loopback() || peer.is_loopback() || loc.is_unspecified() {
        return false;
    }
    let lo = loc.octets();
    let po = peer.octets();
    !(lo[0] == po[0] && lo[1] == po[1] && lo[2] == po[2])
}

pub fn set_campus_mode(on: bool) {
    CAMPUS_MODE.store(on, std::sync::atomic::Ordering::SeqCst);
}

pub fn campus_mode() -> bool {
    CAMPUS_MODE.load(std::sync::atomic::Ordering::SeqCst)
}

pub fn is_private_lan(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    ip.is_private() || (o[0] == 100 && (o[1] & 0xC0) == 64)
}

pub fn same_campus_class(local: Ipv4Addr, peer: Ipv4Addr) -> bool {
    let a = local.octets();
    let b = peer.octets();
    // 10.0.0.0/8 campus networks (e.g. 10.194.x.x <-> 10.195.x.x) or 100.64.0.0/10 CGNAT
    (a[0] == 10 && b[0] == 10)
        || (a[0] == 100 && (a[1] & 0xC0) == 64 && b[0] == 100 && (b[1] & 0xC0) == 64)
}

pub fn lans() -> Vec<Nic> {
    nics()
}

pub fn allows(ip: Ipv4Addr) -> bool {
    if ip.is_loopback() {
        return true;
    }
    let list = nics();
    if list.iter().any(|nic| nic.contains(ip)) {
        return true;
    }
    if campus_mode() {
        if list.iter().any(|nic| same_campus_class(nic.ip, ip)) {
            return true;
        }
        return is_private_lan(ip);
    }
    list.is_empty() && is_private_lan(ip)
}

/// Pick the best real LAN IPv4 to advertise in protocol JSON payloads when talking to `peer_ip`.
/// Avoids leaking VPN TUN/cellular addresses (e.g. 198.18.x.x / 172.19.x.x) across campus subnets.
pub fn best_local_ipv4(peer_ip: &str, socket_local: Option<&str>) -> Option<String> {
    let list = lans();
    let sock_ip = socket_local
        .and_then(|s| s.parse::<Ipv4Addr>().ok())
        .filter(|ip| !ip.is_unspecified());
    if let Some(sip) = sock_ip {
        if sip.is_loopback() || list.iter().any(|n| n.ip == sip) {
            return Some(sip.to_string());
        }
    }
    if let Ok(peer) = peer_ip.parse::<Ipv4Addr>() {
        if peer.is_loopback() {
            return Some("127.0.0.1".to_string());
        }
        if let Some(nic) = list.iter().find(|n| n.contains(peer)) {
            return Some(nic.ip.to_string());
        }
        if let Some(nic) = list.iter().find(|n| same_campus_class(n.ip, peer)) {
            return Some(nic.ip.to_string());
        }
    }
    if let Some(sip) = sock_ip {
        if is_private_lan(sip) {
            return Some(sip.to_string());
        }
    }
    list.first()
        .map(|n| n.ip.to_string())
        .or_else(|| sock_ip.map(|ip| ip.to_string()))
}

/// HarmonyOS `IShare` application layer checks TLV 4 / TLV 5 / TLV 10 IPv4 strings against its own
/// `wlan0` subnet mask and immediately aborts WLAN mode (falling back to unsupported Wi-Fi Direct)
/// when two routable campus VLAN IPs (e.g. 10.194.x.x <-> 10.195.x.x) are in different subnets.
/// When cross-subnet, synthesize a non-colliding host address inside `peer_ip`'s /26../24 block for
/// TLV 4/5/10 while keeping the real routable IP for DSoftBus CH16/CH17 TCP data sockets.
pub fn same_subnet_alias(local: &str, peer_ip: &str) -> String {
    let (Ok(loc), Ok(peer)) = (local.parse::<Ipv4Addr>(), peer_ip.parse::<Ipv4Addr>()) else {
        return local.to_string();
    };
    if loc.is_loopback() || peer.is_loopback() || loc.is_unspecified() {
        return local.to_string();
    }
    let lo = loc.octets();
    let po = peer.octets();
    if lo[0] == po[0] && lo[1] == po[1] && lo[2] == po[2] {
        return local.to_string();
    }
    let base = po[3] & 0xC0;
    let off = po[3] & 0x3F;
    let pick_off = if off != 10 { 10 } else { 11 };
    Ipv4Addr::new(po[0], po[1], po[2], base + pick_off).to_string()
}

pub fn text() -> String {
    let list = lans();
    if list.is_empty() {
        return "无可用网卡".to_string();
    }
    list.iter()
        .map(|nic| nic.ip.to_string())
        .collect::<Vec<_>>()
        .join("、")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(ip: &str, mask: &str) -> (u32, u32) {
        let addr = ip.parse::<Ipv4Addr>().unwrap();
        let mask = mask.parse::<Ipv4Addr>().unwrap();
        (
            u32::from_ne_bytes(addr.octets()),
            u32::from_ne_bytes(mask.octets()),
        )
    }

    #[test]
    fn row_is_matched_in_network_byte_order() {
        let (addr, mask) = row("192.168.123.3", "255.255.255.0");
        let nic = nic_from_row(addr, mask).expect("应当解析出一块网卡");
        assert_eq!(nic.ip, Ipv4Addr::new(192, 168, 123, 3));
        assert_eq!(nic.broadcast, Ipv4Addr::new(192, 168, 123, 255));
        assert_eq!(
            nic_from_row(u32::from_ne_bytes([192, 168, 123, 4]), mask).map(|n| n.ip),
            Some(Ipv4Addr::new(192, 168, 123, 4)),
            "IP 表里是网络字节序，按主机序解会得到倒过来的地址"
        );
    }

    #[test]
    fn unusable_rows_are_dropped() {
        assert!(nic_from_row(u32::from_ne_bytes([127, 0, 0, 1]), u32::from_ne_bytes([255, 0, 0, 0])).is_none(), "回环");
        assert!(nic_from_row(u32::from_ne_bytes([169, 254, 3, 9]), u32::from_ne_bytes([255, 255, 0, 0])).is_none(), "自动私有地址");
        assert!(nic_from_row(u32::from_ne_bytes([10, 0, 0, 5]), 0).is_none(), "掩码为 0");
        assert!(nic_from_row(u32::from_ne_bytes([10, 0, 0, 5]), u32::MAX).is_none(), "掩码全 1");
    }

    #[test]
    fn table_keeps_one_entry_per_subnet() {
        let rows = vec![
            row("192.168.123.3", "255.255.255.0"),
            row("192.168.123.9", "255.255.255.0"),
            row("10.8.0.2", "255.255.0.0"),
            row("169.254.1.1", "255.255.0.0"),
        ];
        let list = nics_from_rows(&rows);
        assert_eq!(list.len(), 2, "同子网只留一条，链路本地丢掉：{list:?}");
        assert_eq!(list[0].ip, Ipv4Addr::new(192, 168, 123, 3));
        assert_eq!(list[1].broadcast, Ipv4Addr::new(10, 8, 255, 255));
    }

    #[test]
    fn contains_uses_the_real_mask() {
        let (addr, mask) = row("10.8.3.4", "255.255.0.0");
        let nic = nic_from_row(addr, mask).unwrap();
        assert!(nic.contains("10.8.99.7".parse().unwrap()));
        assert!(!nic.contains("10.9.0.1".parse().unwrap()));
        assert!(!nic.contains("192.168.123.7".parse().unwrap()));
    }

    #[test]
    fn mixed_subnets_are_all_recognized() {
        let rows = vec![
            row("192.168.123.3", "255.255.255.0"),
            row("10.8.3.4", "255.255.0.0"),
        ];
        let list = nics_from_rows(&rows);
        let inside = |ip: &str| list.iter().any(|nic| nic.contains(ip.parse().unwrap()));
        assert!(inside("192.168.123.7"), "Wi-Fi 上的手机");
        assert!(inside("10.8.9.9"), "网线上的手机");
        assert!(!inside("172.16.0.2"), "别的网段不许进");
    }

    #[test]
    fn nic_count_is_capped_to_keep_broadcast_bounded() {
        let rows: Vec<(u32, u32)> = (1..=20u8)
            .map(|i| row(&format!("10.{i}.0.1"), "255.255.0.0"))
            .collect();
        assert_eq!(nics_from_rows(&rows).len(), MAX_NICS);
    }
}
