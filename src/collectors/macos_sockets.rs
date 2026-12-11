//! Read Internet sockets for accessible processes through Darwin's libproc.
use super::network_diag::{ConnectionInfo, ConnectionState, Protocol};
use std::net::{Ipv4Addr, Ipv6Addr};

#[repr(C)]
#[derive(Default)]
struct Endpoint {
    local: [u8; 16],
    remote: [u8; 16],
    local_port: u16,
    remote_port: u16,
    address_bytes: u8,
    tcp: u8,
    state: u8,
}

unsafe extern "C" {
    fn sd_mac_socket(pid: i32, fd: i32, out: *mut Endpoint) -> i32;
}

// Darwin returns the required byte count for a null buffer. Retry if a live
// list filled the allocation, and fall back to the other provider on overflow.
fn list<T: Copy>(initial: T, read: impl Fn(*mut libc::c_void, i32) -> i32) -> Option<Vec<T>> {
    let width = std::mem::size_of::<T>();
    let bytes = usize::try_from(read(std::ptr::null_mut(), 0)).ok()?;
    let mut count = (bytes / width).checked_add(16)?;
    loop {
        if count > 131_072 {
            return None;
        }
        let mut items = vec![initial; count];
        let capacity = i32::try_from(count * width).ok()?;
        let used = read(items.as_mut_ptr().cast(), capacity);
        if used < 0 || !(used as usize).is_multiple_of(width) {
            return None;
        }
        if used < capacity {
            items.truncate(used as usize / width);
            return Some(items);
        }
        count *= 2;
    }
}

fn state(code: u8) -> ConnectionState {
    use ConnectionState::*;
    match code {
        0 => Unknown("CLOSED".into()),
        1 => Listening,
        2 => SynSent,
        3 => SynReceived,
        4 => Established,
        5 => CloseWait,
        6 => FinWait1,
        7 => Closing,
        8 => LastAck,
        9 => FinWait2,
        10 => TimeWait,
        other => Unknown(format!("TCP state {other}")),
    }
}

pub(super) fn collect() -> Option<Vec<ConnectionInfo>> {
    // Enumerate current-user PIDs. libproc can still deny individual processes.
    const PROC_UID_ONLY: u32 = 4;
    const PROX_FDTYPE_SOCKET: u32 = 2;
    let pids = list(0_i32, |ptr, size| unsafe {
        libc::proc_listpids(PROC_UID_ONLY, libc::getuid(), ptr, size)
    })?;
    let mut rows = Vec::new();
    for pid in pids.into_iter().filter(|pid| *pid > 0) {
        let empty = libc::proc_fdinfo {
            proc_fd: -1,
            proc_fdtype: 0,
        };
        let Some(fds) = list(empty, |ptr, size| unsafe {
            libc::proc_pidinfo(pid, libc::PROC_PIDLISTFDS, 0, ptr, size)
        }) else {
            continue;
        };
        for fd in fds
            .into_iter()
            .filter(|fd| fd.proc_fdtype == PROX_FDTYPE_SOCKET)
        {
            let mut endpoint = Endpoint::default();
            if unsafe { sd_mac_socket(pid, fd.proc_fd, &mut endpoint) } != 1 {
                continue;
            }
            let addr = |bytes: [u8; 16]| {
                if endpoint.address_bytes == 4 {
                    Ipv4Addr::new(bytes[0], bytes[1], bytes[2], bytes[3]).to_string()
                } else {
                    Ipv6Addr::from(bytes).to_string()
                }
            };
            rows.push(ConnectionInfo {
                protocol: if endpoint.tcp == 1 {
                    Protocol::Tcp
                } else {
                    Protocol::Udp
                },
                local_addr: addr(endpoint.local),
                local_port: endpoint.local_port,
                remote_addr: addr(endpoint.remote),
                remote_port: endpoint.remote_port,
                state: if endpoint.tcp == 1 {
                    state(endpoint.state)
                } else {
                    ConnectionState::Unknown("connectionless".into())
                },
                pid: Some(pid as u32),
                process_name: None,
            });
        }
    }
    Some(rows)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{TcpListener, UdpSocket};

    #[test]
    fn returns_the_owners_ipv4_listener_and_ipv6_datagram_port() {
        let tcp = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let udp = UdpSocket::bind(("::1", 0)).unwrap();
        let tcp_port = tcp.local_addr().unwrap().port();
        let udp_port = udp.local_addr().unwrap().port();
        let owned = collect()
            .unwrap()
            .into_iter()
            .filter(|row| row.pid == Some(std::process::id()))
            .collect::<Vec<_>>();
        assert!(owned.iter().any(|row| row.local_addr == "127.0.0.1"
            && row.local_port == tcp_port
            && row.state == ConnectionState::Listening));
        assert!(owned.iter().any(|row| row.local_addr == "::1"
            && row.local_port == udp_port
            && row.protocol == Protocol::Udp));
    }
}
