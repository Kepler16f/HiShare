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

pub fn is_fake_tun_ip(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    // RFC 2544 benchmark range (198.18.0.0/15), commonly used by Clash / FlClash / Mihomo Fake-IP & TUN
    o[0] == 198 && (o[1] & 0xFE) == 18
}

#[cfg(any(windows, test))]
fn is_vpn_or_tun_adapter(if_type: u32, friendly: &str, desc: &str) -> bool {
    // 23 = PPP, 24 = LOOPBACK, 53 = PROP_VIRTUAL (Wintun / WireGuard / Tailscale / Clash TUN), 131 = TUNNEL
    if matches!(if_type, 23 | 24 | 53 | 131) {
        return true;
    }
    let f = friendly.to_ascii_lowercase();
    let d = desc.to_ascii_lowercase();
    let combined = format!(" {f} | {d} ");
    const VPN_KEYWORDS: &[&str] = &[
        "wintun",
        "wireguard",
        "utun",
        "tunnel",
        "tap-windows",
        "tap-",
        "clash",
        "flclash",
        "mihomo",
        "sing-box",
        "singbox",
        "v2ray",
        "nekobox",
        "nekoray",
        "hiddify",
        "tailscale",
        "zerotier",
        "openvpn",
        "nordlynx",
        "warp",
        "cloudflare",
        "vpn",
        "shadowsocks",
        "proxifier",
        "npcap",
        "loopback",
        " tun ",
        "-tun",
        "_tun",
        ".tun",
        "tun0",
        "tun1",
    ];
    if f == "tun" || f.starts_with("tun ") || f.starts_with("tun-") || f.starts_with("tun_") {
        return true;
    }
    VPN_KEYWORDS.iter().any(|kw| combined.contains(kw))
}

#[cfg(any(windows, test))]
fn is_virtual_hypervisor_adapter(friendly: &str, desc: &str) -> bool {
    let combined = format!(
        "{} | {}",
        friendly.to_ascii_lowercase(),
        desc.to_ascii_lowercase()
    );
    const VIRT_KEYWORDS: &[&str] = &[
        "vethernet",
        "hyper-v",
        "wsl",
        "vmware",
        "virtualbox",
        "vbox",
        "mumu",
        "bluetooth",
        "蓝牙",
        "default switch",
        "docker",
        "podman",
        "virtual",
    ];
    VIRT_KEYWORDS.iter().any(|kw| combined.contains(kw))
}

#[cfg(windows)]
unsafe fn wide_ptr_to_string(ptr: *const u16) -> String {
    if ptr.is_null() {
        return String::new();
    }
    let mut len = 0usize;
    while len < 512 && *ptr.add(len) != 0 {
        len += 1;
    }
    String::from_utf16_lossy(std::slice::from_raw_parts(ptr, len))
}

#[cfg(windows)]
#[derive(Clone, Copy)]
struct WinNicEntry {
    nic: Nic,
    if_index: u32,
}

#[cfg(windows)]
static WIN_NIC_CACHE: std::sync::Mutex<Option<(std::time::Instant, Vec<WinNicEntry>)>> =
    std::sync::Mutex::new(None);

#[cfg(windows)]
fn enumerate_windows_nics_uncached() -> Vec<WinNicEntry> {
    use windows_sys::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, NO_ERROR};
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        GetAdaptersAddresses, GAA_FLAG_INCLUDE_GATEWAYS, GAA_FLAG_INCLUDE_PREFIX,
        GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER, GAA_FLAG_SKIP_MULTICAST,
        IP_ADAPTER_ADDRESSES_LH,
    };
    use windows_sys::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};

    let flags = GAA_FLAG_INCLUDE_PREFIX
        | GAA_FLAG_INCLUDE_GATEWAYS
        | GAA_FLAG_SKIP_ANYCAST
        | GAA_FLAG_SKIP_MULTICAST
        | GAA_FLAG_SKIP_DNS_SERVER;

    let mut size: u32 = 32 * 1024;
    let mut buf: Vec<u8> = vec![0u8; size as usize];
    let rc = unsafe {
        let mut res = GetAdaptersAddresses(
            AF_INET as u32,
            flags,
            std::ptr::null(),
            buf.as_mut_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>(),
            &mut size,
        );
        if res == ERROR_BUFFER_OVERFLOW && size > 0 {
            buf.resize(size as usize, 0);
            res = GetAdaptersAddresses(
                AF_INET as u32,
                flags,
                std::ptr::null(),
                buf.as_mut_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>(),
                &mut size,
            );
        }
        res
    };

    if rc != NO_ERROR {
        return Vec::new();
    }

    // (priority_key, WinNicEntry) — lower priority_key is preferred
    let mut physical: Vec<((u8, u8, u32), WinNicEntry)> = Vec::new();
    let mut secondary: Vec<((u8, u8, u32), WinNicEntry)> = Vec::new();

    unsafe {
        let mut cur = buf.as_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>();
        while !cur.is_null() {
            let adapter = &*cur;
            // IfOperStatusUp == 1
            if adapter.OperStatus == 1 {
                let friendly = wide_ptr_to_string(adapter.FriendlyName);
                let desc = wide_ptr_to_string(adapter.Description);
                let if_type = adapter.IfType;

                if !is_vpn_or_tun_adapter(if_type, &friendly, &desc) {
                    let if_index = adapter.Anonymous1.Anonymous.IfIndex;
                    let has_gateway = !adapter.FirstGatewayAddress.is_null();
                    let is_virt = is_virtual_hypervisor_adapter(&friendly, &desc);
                    let is_wifi_or_eth = matches!(if_type, 6 | 71);
                    let gw_rank: u8 = if has_gateway { 0 } else { 1 };
                    let type_rank: u8 = if if_type == 71 {
                        0
                    } else if if_type == 6 {
                        1
                    } else {
                        2
                    };
                    let metric = adapter.Ipv4Metric;

                    let mut uni = adapter.FirstUnicastAddress;
                    while !uni.is_null() {
                        let u = &*uni;
                        let sa = u.Address.lpSockaddr;
                        if !sa.is_null() && (*sa).sa_family == AF_INET {
                            let sin = &*(sa.cast::<SOCKADDR_IN>());
                            let ip = Ipv4Addr::from(sin.sin_addr.S_un.S_addr.to_ne_bytes());
                            let prefix = u.OnLinkPrefixLength;
                            // Skip /30, /31, /32 point-to-point TUN subnets as well as invalid prefixes
                            if prefix >= 1 && prefix < 30 {
                                let mask_host = !0u32 << (32 - prefix);
                                let mask = Ipv4Addr::from(mask_host);
                                if !ip.is_unspecified()
                                    && !ip.is_loopback()
                                    && !ip.is_link_local()
                                    && !is_fake_tun_ip(ip)
                                {
                                    let nic = Nic {
                                        ip,
                                        mask,
                                        broadcast: Ipv4Addr::from(u32::from(ip) | !mask_host),
                                    };
                                    let entry = WinNicEntry { nic, if_index };
                                    let key = (gw_rank, type_rank, metric);
                                    if !is_virt && is_wifi_or_eth {
                                        physical.push((key, entry));
                                    } else if !is_virt {
                                        secondary.push(((gw_rank, 3, metric), entry));
                                    } else {
                                        secondary.push(((gw_rank + 2, 4, metric), entry));
                                    }
                                }
                            }
                        }
                        uni = u.Next;
                    }
                }
            }
            cur = adapter.Next;
        }
    }

    let mut chosen = if !physical.is_empty() {
        physical
    } else {
        secondary
    };
    chosen.sort_by_key(|(k, _)| *k);

    let mut out: Vec<WinNicEntry> = Vec::new();
    for (_, entry) in chosen {
        if out.iter().any(|seen| seen.if_index == entry.if_index && seen.nic.ip == entry.nic.ip) {
            continue;
        }
        out.push(entry);
        if out.len() >= MAX_NICS {
            break;
        }
    }
    out
}

#[cfg(windows)]
fn windows_nic_entries() -> Vec<WinNicEntry> {
    if let Ok(guard) = WIN_NIC_CACHE.lock() {
        if let Some((at, ref list)) = *guard {
            if at.elapsed() < std::time::Duration::from_secs(2) {
                return list.clone();
            }
        }
    }
    let fresh = enumerate_windows_nics_uncached();
    if let Ok(mut guard) = WIN_NIC_CACHE.lock() {
        *guard = Some((std::time::Instant::now(), fresh.clone()));
    }
    fresh
}

#[cfg(windows)]
pub fn best_physical_if_for(target: Ipv4Addr) -> Option<(u32, Ipv4Addr)> {
    let entries = windows_nic_entries();
    if entries.is_empty() {
        return None;
    }
    if let Some(e) = entries.iter().find(|e| e.nic.contains(target) || e.nic.broadcast == target) {
        return Some((e.if_index, e.nic.ip));
    }
    if let Some(e) = entries.iter().find(|e| same_campus_class(e.nic.ip, target)) {
        return Some((e.if_index, e.nic.ip));
    }
    entries.first().map(|e| (e.if_index, e.nic.ip))
}

/// Pin a wildcard-bound UDP socket's outbound packet to the physical LAN interface on Windows,
/// preventing VPN TUN default routes (e.g. Clash / FlClash Fake-IP TUN) from hijacking LAN traffic.
#[cfg(windows)]
pub fn bind_udp_to_physical_if(sock: &std::net::UdpSocket, dst: Ipv4Addr) {
    if dst.is_loopback() {
        return;
    }
    let Some((if_index, local_ip)) = best_physical_if_for(dst) else {
        return;
    };
    if if_index == 0 {
        return;
    }
    use std::os::windows::io::AsRawSocket;
    use windows_sys::Win32::Networking::WinSock::{
        setsockopt, IPPROTO_IP, IP_MULTICAST_IF, IP_UNICAST_IF, SOCKET,
    };
    let raw = sock.as_raw_socket() as SOCKET;
    let be_index = if_index.to_be();
    unsafe {
        let _ = setsockopt(
            raw,
            IPPROTO_IP,
            IP_UNICAST_IF,
            (&be_index as *const u32).cast(),
            std::mem::size_of::<u32>() as i32,
        );
        if dst.is_multicast() || dst.is_broadcast() {
            let ip_net = u32::from_ne_bytes(local_ip.octets());
            let _ = setsockopt(
                raw,
                IPPROTO_IP,
                IP_MULTICAST_IF,
                (&ip_net as *const u32).cast(),
                std::mem::size_of::<u32>() as i32,
            );
        }
    }
}

#[cfg(windows)]
fn set_tcp_interface(socket: usize, index: u32) -> std::io::Result<()> {
    use windows_sys::Win32::Networking::WinSock::{
        setsockopt, WSAGetLastError, IPPROTO_IP, IP_UNICAST_IF,
    };

    let index = index.to_be();
    let result = unsafe {
        setsockopt(socket, IPPROTO_IP, IP_UNICAST_IF, (&index as *const u32).cast(), 4)
    };
    if result == 0 {
        Ok(())
    } else {
        Err(std::io::Error::from_raw_os_error(unsafe { WSAGetLastError() }))
    }
}

#[cfg(windows)]
pub(crate) fn pin_accepted_tcp_to_lan(stream: &std::net::TcpStream) -> std::io::Result<()> {
    use std::net::IpAddr;
    use std::os::windows::io::AsRawSocket;

    if let IpAddr::V4(local) = stream.local_addr()?.ip() {
        if let Some(entry) = windows_nic_entries()
            .into_iter()
            .find(|entry| entry.if_index != 0 && entry.nic.ip == local)
        {
            set_tcp_interface(stream.as_raw_socket() as usize, entry.if_index)?;
        }
    }
    Ok(())
}

#[cfg(windows)]
fn tcp_lan_interface(
    entries: &[WinNicEntry],
    target: Ipv4Addr,
    preferred: Option<Ipv4Addr>,
) -> Option<WinNicEntry> {
    // Once the control socket has established a working source, do not
    // migrate the byte/file channels to another adapter with a narrower mask.
    if let Some(source) = preferred {
        return entries.iter().find(|e| e.if_index != 0 && e.nic.ip == source).copied();
    }
    entries.iter()
        .filter(|e| e.if_index != 0 && e.nic.contains(target))
        .min_by_key(|e| std::cmp::Reverse(u32::from(e.nic.mask).count_ones()))
        .or_else(|| entries.iter().find(|e| e.if_index != 0 && same_campus_class(e.nic.ip, target)))
        .or_else(|| entries.iter().find(|e| e.if_index != 0))
        .copied()
}

/// A LAN connection that selected a physical interface reports its own errors.
#[cfg(windows)]
pub fn connect_tcp_bypass_vpn(
    target: std::net::SocketAddrV4,
    timeout: std::time::Duration,
    preferred: Option<Ipv4Addr>,
) -> Option<std::io::Result<std::net::TcpStream>> {
    let dst_ip = *target.ip();
    if dst_ip.is_loopback() || !is_private_lan(dst_ip) {
        return None;
    }
    let Some(entry) = tcp_lan_interface(&windows_nic_entries(), dst_ip, preferred) else {
        // No silent VPN/default-route fallback when a pinned source vanishes.
        return preferred.map(|_| Err(std::io::Error::new(
            std::io::ErrorKind::AddrNotAvailable, "局域网接口已更改，请重新连接",
        )));
    };
    Some(connect_tcp_on_interface(target, timeout, entry))
}

#[cfg(windows)]
fn connect_tcp_on_interface(
    target: std::net::SocketAddrV4,
    timeout: std::time::Duration,
    entry: WinNicEntry,
) -> std::io::Result<std::net::TcpStream> {
    use std::io::{Error, ErrorKind};
    use std::net::{TcpStream, UdpSocket};
    use std::os::windows::io::{FromRawSocket, RawSocket};
    use windows_sys::Win32::Networking::WinSock::{
        bind, connect, getsockopt, socket, WSAGetLastError, WSAPoll, AF_INET, INVALID_SOCKET,
        IN_ADDR, IN_ADDR_0, IPPROTO_TCP, POLLWRNORM, SOCKADDR, SOCKADDR_IN, SOCK_STREAM,
        SOL_SOCKET, SO_ERROR, WSAEWOULDBLOCK, WSAPOLLFD,
    };

    // Initialize Winsock before opening the raw socket.
    drop(UdpSocket::bind((Ipv4Addr::LOCALHOST, 0))?);
    let last_error = || Error::from_raw_os_error(unsafe { WSAGetLastError() });
    let sockaddr = |ip: Ipv4Addr, port: u16| SOCKADDR_IN {
        sin_family: AF_INET,
        sin_port: port.to_be(),
        sin_addr: IN_ADDR { S_un: IN_ADDR_0 { S_addr: u32::from_ne_bytes(ip.octets()) } },
        sin_zero: [0; 8],
    };
    const ADDR_LEN: i32 = std::mem::size_of::<SOCKADDR_IN>() as i32;

    let raw = unsafe { socket(AF_INET as i32, SOCK_STREAM, IPPROTO_TCP) };
    if raw == INVALID_SOCKET {
        return Err(last_error());
    }
    let stream = unsafe { TcpStream::from_raw_socket(raw as RawSocket) };
    set_tcp_interface(raw, entry.if_index)?;
    let local = sockaddr(entry.nic.ip, 0);
    if unsafe { bind(raw, (&local as *const SOCKADDR_IN).cast::<SOCKADDR>(), ADDR_LEN) } != 0 {
        return Err(last_error());
    }
    stream.set_nonblocking(true)?;

    let remote = sockaddr(*target.ip(), target.port());
    if unsafe { connect(raw, (&remote as *const SOCKADDR_IN).cast::<SOCKADDR>(), ADDR_LEN) } != 0 {
        let error = last_error();
        if error.raw_os_error() != Some(WSAEWOULDBLOCK) {
            return Err(error);
        }
        let mut descriptor = WSAPOLLFD { fd: raw, events: POLLWRNORM, revents: 0 };
        let wait_ms = timeout.as_millis().clamp(1, i32::MAX as u128) as i32;
        match unsafe { WSAPoll(&mut descriptor, 1, wait_ms) } {
            0 => return Err(Error::from(ErrorKind::TimedOut)),
            n if n < 0 => return Err(last_error()),
            _ => {}
        }
        let mut socket_error = 0i32;
        let mut len = std::mem::size_of::<i32>() as i32;
        if unsafe {
            getsockopt(raw, SOL_SOCKET, SO_ERROR, (&mut socket_error as *mut i32).cast(), &mut len)
        } != 0 {
            return Err(last_error());
        }
        if socket_error != 0 {
            return Err(Error::from_raw_os_error(socket_error));
        }
        if descriptor.revents & POLLWRNORM == 0 {
            return Err(Error::from(ErrorKind::ConnectionAborted));
        }
    }

    stream.set_nonblocking(false)?;
    Ok(stream)
}

pub fn nic_from_row(addr: u32, mask: u32) -> Option<Nic> {
    let ip = Ipv4Addr::from(addr.to_ne_bytes());
    let mask = Ipv4Addr::from(mask.to_ne_bytes());
    let bits = u32::from(mask);
    if bits == 0 || bits == u32::MAX {
        return None;
    }
    if ip.is_unspecified() || ip.is_loopback() || ip.is_link_local() || is_fake_tun_ip(ip) {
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
    let entries = enumerate_windows_nics_uncached();
    if let Ok(mut guard) = WIN_NIC_CACHE.lock() {
        *guard = Some((std::time::Instant::now(), entries.clone()));
    }
    if !entries.is_empty() {
        let mut networks = std::collections::HashSet::new();
        return entries
            .into_iter()
            .map(|entry| entry.nic)
            .filter(|nic| networks.insert(nic.network()))
            .collect();
    }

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
static ALLOWED_PEER_IPS: std::sync::Mutex<Vec<Ipv4Addr>> = std::sync::Mutex::new(Vec::new());

pub fn allow_peer_ip(ip: Ipv4Addr) {
    if !is_private_lan(ip) || is_fake_tun_ip(ip) {
        return;
    }
    if let Ok(mut list) = ALLOWED_PEER_IPS.lock() {
        if !list.contains(&ip) {
            if list.len() >= 64 {
                list.remove(0);
            }
            list.push(ip);
        }
    }
}

pub fn is_peer_ip_allowed(ip: Ipv4Addr) -> bool {
    ALLOWED_PEER_IPS
        .lock()
        .map(|list| list.contains(&ip))
        .unwrap_or(false)
}

/// Pick the local physical LAN IPv4 source address for talking to `target`.
/// Never returns VPN TUN / Fake-IP addresses even when a VPN installs a lower-metric default route.
pub fn route_local_ip(target: Ipv4Addr) -> Option<Ipv4Addr> {
    let list = lans();
    if let Some(nic) = list.iter().find(|n| n.contains(target)) {
        return Some(nic.ip);
    }
    if let Ok(sock) = std::net::UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)) {
        if sock.connect((target, 5684)).is_ok() {
            if let Ok(addr) = sock.local_addr() {
                if let std::net::IpAddr::V4(ip) = addr.ip() {
                    if !ip.is_unspecified()
                        && !ip.is_loopback()
                        && !is_fake_tun_ip(ip)
                        && (list.is_empty() || list.iter().any(|n| n.ip == ip))
                    {
                        return Some(ip);
                    }
                }
            }
        }
    }
    list.iter()
        .find(|n| same_campus_class(n.ip, target))
        .or_else(|| list.first())
        .map(|n| n.ip)
}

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

fn is_cross_subnet_with_nics(loc: Ipv4Addr, peer: Ipv4Addr, nics: &[Nic]) -> bool {
    if loc.is_loopback() || peer.is_loopback() || loc.is_unspecified() {
        return false;
    }
    if let Some(nic) = nics.iter().find(|n| n.ip == loc) {
        return !nic.contains(peer);
    }
    if let Some(nic) = nics.iter().find(|n| n.contains(loc)) {
        return !nic.contains(peer);
    }
    let lo = loc.octets();
    let po = peer.octets();
    !(lo[0] == po[0] && lo[1] == po[1] && lo[2] == po[2])
}

pub fn is_cross_subnet(local: &str, peer_ip: &str) -> bool {
    let (Ok(loc), Ok(peer)) = (local.parse::<Ipv4Addr>(), peer_ip.parse::<Ipv4Addr>()) else {
        return false;
    };
    is_cross_subnet_with_nics(loc, peer, &lans())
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
    if is_peer_ip_allowed(ip) {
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
        .filter(|ip| !ip.is_unspecified() && !is_fake_tun_ip(*ip));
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
        if let Some(routed) = route_local_ip(peer) {
            if is_private_lan(routed) {
                return Some(routed.to_string());
            }
        }
        if let Some(nic) = list.iter().find(|n| same_campus_class(n.ip, peer)) {
            return Some(nic.ip.to_string());
        }
    }
    if list.is_empty() {
        if let Some(sip) = sock_ip {
            if is_private_lan(sip) {
                return Some(sip.to_string());
            }
        }
        return sock_ip.map(|ip| ip.to_string());
    }
    list.first().map(|n| n.ip.to_string())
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

    #[cfg(windows)]
    #[test]
    fn tcp_selects_longest_prefix_then_keeps_the_control_interface() {
        let entry = |ip: &str, mask: &str, if_index| {
            let (addr, mask) = row(ip, mask);
            WinNicEntry { nic: nic_from_row(addr, mask).unwrap(), if_index }
        };
        let entries = [
            entry("10.2.2.1", "255.0.0.0", 3),
            entry("10.2.2.2", "255.255.255.0", 7),
            entry("10.2.2.3", "255.255.255.0", 9),
        ];
        let target = Ipv4Addr::new(10, 2, 2, 40);
        let select = |preferred| tcp_lan_interface(&entries, target, preferred).unwrap().if_index;
        assert_eq!(select(None), 7);
        assert_eq!(select(Some(entries[0].nic.ip)), 3);
        assert!(tcp_lan_interface(&entries[1..], target, Some(entries[0].nic.ip)).is_none());
        assert_eq!(select(Some(entries[2].nic.ip)), 9);
        let routed = Ipv4Addr::new(10, 31, 2, 40);
        assert_eq!(tcp_lan_interface(&entries[1..], routed, Some(entries[2].nic.ip)).unwrap().if_index, 9);
    }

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

    #[test]
    fn vpn_and_virtual_adapters_are_filtered() {
        assert!(is_fake_tun_ip(Ipv4Addr::new(198, 18, 0, 1)));
        assert!(is_fake_tun_ip(Ipv4Addr::new(198, 19, 255, 254)));
        assert!(!is_fake_tun_ip(Ipv4Addr::new(10, 194, 97, 127)));
        assert!(is_vpn_or_tun_adapter(53, "FlClash", "Wintun Userspace Tunnel"));
        assert!(is_vpn_or_tun_adapter(6, "Meta", "Clash Tunnel"));
        assert!(is_vpn_or_tun_adapter(6, "sing-box", "sing-tun"));
        assert!(is_vpn_or_tun_adapter(131, "VPN", "Any"));
        assert!(!is_vpn_or_tun_adapter(71, "WLAN", "Qualcomm WCN685x Wi-Fi 6E"));
        assert!(!is_vpn_or_tun_adapter(6, "以太网", "Realtek PCIe GbE Family Controller"));
        assert!(is_virtual_hypervisor_adapter("vEthernet (WSL (Hyper-V firewall))", "Hyper-V Virtual Ethernet Adapter"));
        assert!(is_virtual_hypervisor_adapter("vEthernet (MuMuProVNet)", "Hyper-V Virtual Ethernet Adapter"));
        assert!(!is_virtual_hypervisor_adapter("WLAN", "Qualcomm WCN685x Wi-Fi 6E"));
    }

    #[test]
    fn is_cross_subnet_uses_real_nic_mask_before_slash24_fallback() {
        let (addr16, mask16) = row("10.194.30.152", "255.255.0.0");
        let (addr24, mask24) = row("192.168.1.10", "255.255.255.0");
        let list = nics_from_rows(&[(addr16, mask16), (addr24, mask24)]);

        assert!(
            !is_cross_subnet_with_nics(
                Ipv4Addr::new(10, 194, 30, 152),
                Ipv4Addr::new(10, 194, 129, 65),
                &list,
            ),
            "same /16 campus subnet must not be misclassified as cross-subnet"
        );
        assert!(
            is_cross_subnet_with_nics(
                Ipv4Addr::new(10, 194, 30, 152),
                Ipv4Addr::new(10, 195, 175, 141),
                &list,
            ),
            "different /16 campus subnet must still be cross-subnet"
        );
        assert!(
            !is_cross_subnet_with_nics(
                Ipv4Addr::new(192, 168, 1, 10),
                Ipv4Addr::new(192, 168, 1, 99),
                &list,
            ),
            "same /24 subnet"
        );
        assert!(
            is_cross_subnet_with_nics(
                Ipv4Addr::new(192, 168, 1, 10),
                Ipv4Addr::new(192, 168, 2, 99),
                &list,
            ),
            "different /24 subnet"
        );
        assert!(
            is_cross_subnet_with_nics(
                Ipv4Addr::new(10, 194, 30, 152),
                Ipv4Addr::new(10, 194, 129, 65),
                &[],
            ),
            "without NIC metadata, fallback remains /24"
        );
    }

    #[cfg(windows)]
    #[test]
    fn windows_nics_excludes_fake_ip_and_hypervisor_when_physical_present() {
        let found = nics();
        for n in &found {
            assert!(!is_fake_tun_ip(n.ip), "fake-ip must never appear in nics(): {n:?}");
        }
    }
}
