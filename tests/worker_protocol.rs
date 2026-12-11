use sd_300::collectors::command::{CommandError, WorkerProcess};
use std::{
    sync::atomic::AtomicBool,
    time::{Duration, Instant},
};
#[cfg(windows)]
#[test]
fn native_gpu_counter_worker_warms_and_resets_without_inventing_utilization() {
    let mut worker =
        WorkerProcess::spawn(std::ffi::OsStr::new(env!("CARGO_BIN_EXE_sd300")), "slow").unwrap();
    let mut native_available = 0;
    for (index, reset) in [false, false, true].into_iter().enumerate() {
        if index == 1 {
            std::thread::sleep(Duration::from_millis(1200));
        }
        let bytes = worker
            .request(reset, Duration::from_secs(25), &AtomicBool::new(false))
            .unwrap();
        let result: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        for adapter in result["data"]["data"]["gpu"]["adapters"]
            .as_array()
            .unwrap()
        {
            let observation = &adapter["fields"]["utilization_percent"];
            if observation["source"]
                .as_str()
                .is_some_and(|s| s.starts_with("WDDM native PDH"))
            {
                if index == 0 || reset {
                    assert!(
                        adapter["utilization_percent"].is_null(),
                        "An unprimed native counter reported utilization"
                    );
                    assert_eq!(observation["status"], "unavailable");
                } else if observation["status"] == "available" {
                    let value = adapter["utilization_percent"].as_f64().unwrap();
                    assert!((0.0..=100.0).contains(&value));
                    assert!(observation["source"].as_str().unwrap().contains("interval"));
                    native_available += 1;
                } else {
                    assert_ne!(observation["status"], "error", "{}", observation);
                }
            }
        }
    }
    eprintln!("Native GPU counter fixture: {native_available} adapters supplied a valid second sample; absent hardware retains provider fixtures/fallback");
}
#[test]
fn collector_session_reuses_one_process_then_cancels_cleanly() {
    let mut worker = WorkerProcess::spawn(
        std::ffi::OsStr::new(env!("CARGO_BIN_EXE_sd300")),
        "activity",
    )
    .unwrap();
    let pid = worker.process_id();
    for (index, reset) in [false, false, true].into_iter().enumerate() {
        let output = worker
            .request(reset, Duration::from_secs(10), &AtomicBool::new(false))
            .unwrap();
        let value: serde_json::Value = serde_json::from_slice(&output).unwrap();
        assert_eq!(value["version"], env!("CARGO_PKG_VERSION"));
        assert_eq!(value["data"]["topic"], "activity");
        assert!(value["captured_unix_ms"].as_u64().unwrap() > 0);
        assert!(value["interval_ms"].is_u64());
        if index == 0 || reset {
            assert_eq!(value["interval_ms"], 0);
            for device in value["data"]["data"]["devices"].as_array().unwrap() {
                assert!(device["read_bytes_per_sec"].is_null());
            }
        }
        assert_eq!(worker.process_id(), pid);
    }
    assert!(matches!(
        worker.request(false, Duration::from_secs(1), &AtomicBool::new(true)),
        Err(CommandError::Cancelled)
    ));
    let started = Instant::now();
    drop(worker);
    assert!(started.elapsed() < Duration::from_secs(2));
}

#[test]
fn native_endpoint_inventory_matches_owned_tcp_and_udp_sockets() {
    use std::net::{TcpListener, TcpStream, UdpSocket};
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let client = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let (_accepted, _) = listener.accept().unwrap();
    let client_port = client.local_addr().unwrap().port();
    let udp = UdpSocket::bind("127.0.0.1:0").unwrap();
    let udp_port = udp.local_addr().unwrap().port();
    let ipv6 = TcpListener::bind("[::1]:0").ok();
    let mut worker = WorkerProcess::spawn(
        std::ffi::OsStr::new(env!("CARGO_BIN_EXE_sd300")),
        "connections",
    )
    .unwrap();
    let bytes = worker
        .request(false, Duration::from_secs(10), &AtomicBool::new(false))
        .unwrap();
    let result: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
    let data = &result["data"]["data"];
    assert_eq!(
        data["connections_observation"]["status"], "available",
        "{}",
        data["connections_observation"]
    );
    let rows = data["active_connections"].as_array().unwrap();
    let matches = |protocol: &str, address: &str, port: u16, state: Option<&str>| {
        rows.iter().any(|row| {
            row["protocol"] == protocol
                && row["local_addr"] == address
                && row["local_port"] == port
                && state.is_none_or(|state| row["state"] == state)
        })
    };
    assert!(
        matches("tcp", "127.0.0.1", port, Some("listening")),
        "owned TCP listener absent"
    );
    assert!(
        matches("tcp", "127.0.0.1", client_port, Some("established")),
        "owned TCP client absent"
    );
    assert!(
        matches("udp", "127.0.0.1", udp_port, None),
        "owned UDP endpoint absent"
    );
    if let Some(listener) = &ipv6 {
        assert!(
            matches(
                "tcp",
                "::1",
                listener.local_addr().unwrap().port(),
                Some("listening")
            ),
            "owned IPv6 listener absent"
        );
    }
    #[cfg(windows)]
    assert!(rows
        .iter()
        .any(|r| r["local_port"] == port && r["pid"] == std::process::id()));
    #[cfg(target_os = "linux")]
    {
        // A minimal host must still expose endpoints without iproute2. Do not
        // install a provider merely to make this availability test pass.
        let mut command = std::process::Command::new(env!("CARGO_BIN_EXE_sd300"));
        command
            .args(["collect-worker", "connections"])
            .env("PATH", "");
        let output = sd_300::collectors::command::run_memory_command(
            &mut command,
            sd_300::collectors::command::CommandTimeout::Custom(Duration::from_secs(10)),
            &AtomicBool::new(false),
        )
        .unwrap();
        assert!(output.failure.is_none());
        let value: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
        let data = &value["data"]["data"];
        assert_eq!(data["connections_observation"]["status"], "available");
        assert!(data["connections_observation"]["source"]
            .as_str()
            .unwrap()
            .contains("procfs"));
        assert!(data["active_connections"]
            .as_array()
            .unwrap()
            .iter()
            .any(|row| row["protocol"] == "tcp"
                && row["local_port"] == port
                && row["pid"].is_null()));
    }
}

#[cfg(any(target_os = "linux", target_os = "macos"))]
#[test]
fn cancelling_an_active_collector_reaps_its_helper() {
    use std::fs;
    use std::os::unix::fs::{symlink, PermissionsExt};
    use std::sync::atomic::Ordering;

    let dir = tempfile::tempdir().unwrap();
    symlink(env!("CARGO_BIN_EXE_sd300"), dir.path().join("sd300")).unwrap();
    let script = |name: &str, body: &str| {
        let path = dir.path().join(name);
        fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).unwrap();
        path
    };
    let launcher = script(
        "worker",
        r#"export PATH="${0%/*}:$PATH"
exec "${0%/*}/sd300" "$@""#,
    );
    script("route", "echo 'gateway: 127.0.0.1'");
    script("ip", "echo 'default via 127.0.0.1 dev lo'");
    script(
        "ping",
        r#"echo "$$" > "${0%/*}/helper-pid"
exec /bin/sleep 15"#,
    );

    let mut worker = WorkerProcess::spawn(launcher.as_os_str(), "diagnostics").unwrap();
    let cancelled = AtomicBool::new(false);
    std::thread::scope(|scope| {
        let request = scope.spawn(|| worker.request(false, Duration::from_secs(20), &cancelled));
        let deadline = Instant::now() + Duration::from_secs(10);
        let pid: libc::pid_t = loop {
            if let Some(pid) = fs::read_to_string(dir.path().join("helper-pid"))
                .ok()
                .and_then(|s| s.trim().parse().ok())
            {
                break pid;
            }
            assert!(
                Instant::now() < deadline,
                "worker never started its ping helper"
            );
            std::thread::sleep(Duration::from_millis(5));
        };
        cancelled.store(true, Ordering::Release);
        assert!(matches!(
            request.join().unwrap(),
            Err(CommandError::Cancelled)
        ));
        assert_eq!(
            unsafe { libc::kill(pid, 0) },
            -1,
            "helper survived cancellation"
        );
        assert_eq!(
            std::io::Error::last_os_error().raw_os_error(),
            Some(libc::ESRCH)
        );
    });
}
