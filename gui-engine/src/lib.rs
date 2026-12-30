mod inventory;
use std::ffi::{c_char, c_void};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use sd_300::collectors::disk_health::DiskHealthStatus;
use sd_300::collectors::{self, DiagnosticWarning, SystemSnapshot};
use sd_300::types::ProcessSortKey;
use serde::Serialize;
use serde_json::json;

pub const ABI_VERSION: u32 = sd_300::gui::ENGINE_ABI_VERSION;
pub const SCHEMA_VERSION: u32 = sd_300::gui::ENGINE_SCHEMA_VERSION;

pub const STATUS_OK: i32 = 0;
pub const STATUS_UNCHANGED: i32 = 1;
pub const STATUS_BUFFER_TOO_SMALL: i32 = 2;
pub const STATUS_ALREADY_RUNNING: i32 = 3;
pub const STATUS_INVALID_ARGUMENT: i32 = -1;
pub const STATUS_INVALID_TOPIC: i32 = -2;
pub const STATUS_NOT_RUNNING: i32 = -3;
pub const STATUS_INTERNAL_ERROR: i32 = -8;
pub const STATUS_PANIC: i32 = -9;

const TOPIC_COUNT: usize = 9;
const PROFILE_FOREGROUND: u8 = 0;
const PROFILE_HIDDEN: u8 = 1;
const PROFILE_OVERVIEW: u8 = 2;
const PROFILE_PROCESSES: u8 = 3;
const PROCESS_SORT_CPU: u8 = 0;
const PROCESS_SORT_MEMORY: u8 = 1;
const PROCESS_SORT_PID: u8 = 2;
const PROCESS_SORT_NAME: u8 = 3;
const PROCESS_SUMMARY_ROWS: usize = 16;
const PROCESS_NAME_BYTES: usize = 96;
const PROCESS_STATUS_BYTES: usize = 32;
const EXPORT_NONE: u8 = 0;
const EXPORT_SNAPSHOT: u8 = 1;
const EXPORT_CAPABILITIES: u8 = 2;

#[repr(u32)]
#[derive(Clone, Copy)]
pub enum Topic {
    Static = 0,
    Fast = 1,
    Medium = 2,
    Slow = 3,
    Diagnostics = 4,
    Health = 5,
    Drivers = 6,
    Warnings = 7,
    Capabilities = 8,
}

impl Topic {
    fn from_raw(value: u32) -> Option<Self> {
        match value {
            0 => Some(Self::Static),
            1 => Some(Self::Fast),
            2 => Some(Self::Medium),
            3 => Some(Self::Slow),
            4 => Some(Self::Diagnostics),
            5 => Some(Self::Health),
            6 => Some(Self::Drivers),
            7 => Some(Self::Warnings),
            8 => Some(Self::Capabilities),
            _ => None,
        }
    }

    fn name(self) -> &'static str {
        match self {
            Self::Static => "static",
            Self::Fast => "fast",
            Self::Medium => "medium",
            Self::Slow => "slow",
            Self::Diagnostics => "diagnostics",
            Self::Health => "health",
            Self::Drivers => "drivers",
            Self::Warnings => "warnings",
            Self::Capabilities => "capabilities",
        }
    }

    fn provenance(self) -> &'static str {
        match self {
            Self::Static => "SD-300 system, display, memory, and network collectors",
            Self::Fast => "SD-300 platform live collectors",
            Self::Medium => "SD-300 platform connection collector",
            Self::Slow => "SD-300 disk, GPU, and thermal collectors",
            Self::Diagnostics => "SD-300 gateway, DNS, and internet collectors",
            Self::Health => "SD-300 platform disk-health collector",
            Self::Drivers => "SD-300 platform device provider",
            Self::Warnings => "SD-300 warning deduplication pipeline",
            Self::Capabilities => "SD-300 capability and provenance matrix",
        }
    }
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FastSummary {
    pub sequence: u64,
    pub captured_unix_ms: u64,
    pub cpu_percent: f32,
    pub memory_percent: f32,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    pub logical_processors: u32,
    pub warning_count: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct TraySummary {
    pub sequence: u64,
    pub gpu_percent: f32,
    pub storage_free_percent: f32,
    pub gpu_available: u32,
    pub storage_available: u32,
    pub disk_health: u32,
    pub reserved: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ProcessRowSummary {
    pub pid: u32,
    pub cpu_percent: f32,
    pub memory_bytes: u64,
    pub memory_percent: f64,
    pub name_len: u32,
    pub friendly_name_len: u32,
    pub status_len: u32,
    pub availability_flags: u32,
    pub start_time_unix_ms: u64,
    pub name: [u8; PROCESS_NAME_BYTES],
    pub friendly_name: [u8; PROCESS_NAME_BYTES],
    pub status: [u8; PROCESS_STATUS_BYTES],
}

impl Default for ProcessRowSummary {
    fn default() -> Self {
        Self {
            pid: 0,
            cpu_percent: 0.0,
            memory_bytes: 0,
            memory_percent: 0.0,
            name_len: 0,
            friendly_name_len: 0,
            status_len: 0,
            availability_flags: 0,
            start_time_unix_ms: 0,
            name: [0; PROCESS_NAME_BYTES],
            friendly_name: [0; PROCESS_NAME_BYTES],
            status: [0; PROCESS_STATUS_BYTES],
        }
    }
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ProcessSummary {
    pub sequence: u64,
    pub captured_unix_ms: u64,
    pub total_count: u32,
    pub total_threads: u32,
    pub row_count: u32,
    pub matched_count: u32,
    pub page_offset: u32,
    /// 0 available, 1 unavailable, 2 unsupported, 3 denied, 4 error, 5 contradictory.
    pub observation_status: u32,
    pub rows: [ProcessRowSummary; PROCESS_SUMMARY_ROWS],
}

impl Default for ProcessSummary {
    fn default() -> Self {
        Self {
            sequence: 0,
            captured_unix_ms: 0,
            total_count: 0,
            total_threads: 0,
            row_count: 0,
            observation_status: 1,
            matched_count: 0,
            page_offset: 0,
            rows: [ProcessRowSummary::default(); PROCESS_SUMMARY_ROWS],
        }
    }
}

#[derive(Default)]
struct LatestTopic {
    sequence: u64,
    json: Vec<u8>,
}

#[derive(Default)]
struct ProcessQuery {
    filter: String,
    offset: usize,
}

/// One pending signal covers any number of latest-value publications or commands.
/// Retain a wake that arrives between draining the slots and starting the wait.
#[derive(Default)]
struct Wake {
    pending: Mutex<bool>,
    ready: Condvar,
}

impl Wake {
    fn signal(&self) {
        *self.pending.lock().unwrap_or_else(|e| e.into_inner()) = true;
        self.ready.notify_one();
    }

    fn wait(&self, active: bool) {
        let pending = self.pending.lock().unwrap_or_else(|e| e.into_inner());
        let mut pending = if active {
            self.ready
                .wait_timeout_while(pending, Duration::from_millis(50), |p| !*p)
                .unwrap_or_else(|e| e.into_inner())
                .0
        } else {
            self.ready
                .wait_while(pending, |p| !*p)
                .unwrap_or_else(|e| e.into_inner())
        };
        *pending = false;
    }
}

struct Shared {
    analyzer: Mutex<sd_300::analyzer::Controller>,
    stop: AtomicBool,
    running: AtomicBool,
    driver_request: AtomicBool,
    export_request: AtomicU8,
    profile: AtomicU8,
    process_sort: AtomicU8,
    process_query: Mutex<ProcessQuery>,
    process_query_dirty: AtomicBool,
    inventory_queries: Mutex<[inventory::Query; 2]>,
    inventory_dirty: AtomicU8,
    storage_request: Mutex<Option<(u8, String)>>,
    storage_cancel: AtomicBool,
    storage_busy: AtomicBool,
    companion_request: AtomicU8,
    companion_busy: AtomicBool,
    companion_cancel: AtomicBool,
    wake: Arc<Wake>,
    topics: Mutex<[LatestTopic; TOPIC_COUNT]>,
    summary: Mutex<FastSummary>,
    tray_summary: Mutex<TraySummary>,
    process_summary: Mutex<ProcessSummary>,
    last_error: Mutex<Vec<u8>>,
    export_status: Mutex<Vec<u8>>,
}

impl Default for Shared {
    fn default() -> Self {
        Self {
            analyzer: Mutex::default(),
            stop: AtomicBool::new(false),
            running: AtomicBool::new(false),
            driver_request: AtomicBool::new(false),
            export_request: AtomicU8::new(EXPORT_NONE),
            profile: AtomicU8::new(PROFILE_FOREGROUND),
            process_sort: AtomicU8::new(PROCESS_SORT_CPU),
            process_query: Mutex::new(ProcessQuery::default()),
            process_query_dirty: AtomicBool::new(false),
            inventory_queries: Mutex::new(std::array::from_fn(|_| inventory::Query::default())),
            inventory_dirty: AtomicU8::new(0),
            storage_request: Mutex::new(None),
            storage_cancel: AtomicBool::new(false),
            storage_busy: AtomicBool::new(false),
            companion_request: AtomicU8::new(0),
            companion_busy: AtomicBool::new(false),
            companion_cancel: AtomicBool::new(false),
            wake: Arc::default(),
            topics: Mutex::new(std::array::from_fn(|_| LatestTopic::default())),
            summary: Mutex::new(FastSummary::default()),
            tray_summary: Mutex::new(TraySummary::default()),
            process_summary: Mutex::new(ProcessSummary::default()),
            last_error: Mutex::new(Vec::new()),
            export_status: Mutex::new(br#"{"state":"idle"}"#.to_vec()),
        }
    }
}

struct Engine {
    shared: Arc<Shared>,
    worker: Mutex<Option<JoinHandle<()>>>,
}

impl Engine {
    fn new() -> Self {
        Self {
            shared: Arc::new(Shared::default()),
            worker: Mutex::new(None),
        }
    }

    fn start(&self) -> i32 {
        let mut worker = match self.worker.lock() {
            Ok(worker) => worker,
            Err(_) => return STATUS_INTERNAL_ERROR,
        };
        if worker.is_some() || self.shared.running.swap(true, Ordering::AcqRel) {
            return STATUS_ALREADY_RUNNING;
        }
        self.shared.stop.store(false, Ordering::Release);
        let shared = Arc::clone(&self.shared);
        *worker = Some(thread::spawn(move || worker_main(shared)));
        STATUS_OK
    }

    fn stop(&self) -> i32 {
        self.shared.stop.store(true, Ordering::Release);
        self.shared.wake.signal();
        let handle = match self.worker.lock() {
            Ok(mut worker) => worker.take(),
            Err(_) => return STATUS_INTERNAL_ERROR,
        };
        if let Some(handle) = handle {
            if handle.join().is_err() {
                self.shared.running.store(false, Ordering::Release);
                set_error(&self.shared, "collector worker panicked");
                return STATUS_PANIC;
            }
            STATUS_OK
        } else {
            STATUS_NOT_RUNNING
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Release);
        self.shared.wake.signal();
        if let Ok(worker) = self.worker.get_mut() {
            if let Some(handle) = worker.take() {
                let _ = handle.join();
            }
        }
    }
}

#[derive(Serialize)]
struct StaticProjection<'a> {
    system: &'a collectors::system_info::SystemInfoData,
    displays: &'a collectors::display::DisplayData,
    memory_modules: &'a [collectors::memory::MemoryModule],
    memory_module_status: &'a sd_300::observation::Observation,
    network_adapters: &'a [collectors::network::NetworkAdapterInfo],
    network_adapter_status: &'a sd_300::observation::Observation,
}

#[derive(Serialize)]
struct FastProjection<'a> {
    findings: Vec<sd_300::findings::Finding>,
    disk_activity: &'a collectors::disk_activity::DiskActivity,
    activity_sample: Option<&'a collectors::sampling::SampleMeta>,
    cpu: &'a collectors::cpu::CpuData,
    memory: &'a collectors::memory::MemoryData,
    network: &'a collectors::network::NetworkData,
    processes: ProcessProjection<'a>,
}

#[derive(Serialize)]
struct ProcessProjection<'a> {
    top_cpu: Option<&'a collectors::processes::ProcessInfo>,
    top_memory: Option<&'a collectors::processes::ProcessInfo>,
    observation: &'a sd_300::observation::Observation,
    list: &'a [collectors::processes::ProcessInfo],
    total_count: usize,
    total_threads: usize,
}

#[derive(Serialize)]
struct SlowProjection<'a> {
    disk: &'a collectors::disk::DiskData,
    gpu: &'a collectors::gpu::GpuData,
    thermals: &'a collectors::thermals::ThermalData,
}

#[derive(Serialize)]
struct DiagnosticsProjection<'a> {
    #[serde(flatten)]
    network: &'a collectors::network_diag::NetworkDiagData,
    companion: &'a sd_300::companion::State,
    companion_lines: Vec<String>,
    optional_setup: &'a sd_300::optional_tools::State,
    storage_probe: &'a sd_300::storage_probe::State,
    storage_probe_lines: Vec<String>,
    setup_network_notice: String,
    setup_smart_notice: &'static str,
}
fn publish_diagnostics(shared: &Shared, snapshot: &SystemSnapshot) {
    publish_sample(
        shared,
        Topic::Diagnostics,
        &DiagnosticsProjection {
            network: &snapshot.network_diag,
            companion: &snapshot.companion,
            companion_lines: snapshot.companion.lines(),
            optional_setup: &snapshot.optional_setup,
            storage_probe: &snapshot.storage_probe,
            storage_probe_lines: snapshot.storage_probe.lines(),
            setup_network_notice: format!(
                "{} Destination: {}",
                sd_300::optional_tools::NETWORK_NOTICE,
                sd_300::optional_tools::network_directory()
                    .map(|p| p.display().to_string())
                    .unwrap_or_else(|e| e)
            ),
            setup_smart_notice: sd_300::smart_setup::notice(),
        },
        &snapshot.warnings,
        snapshot.samples.get("diagnostics"),
    );
}

#[derive(Serialize)]
struct TopicEnvelope<'a, T: ?Sized> {
    schema_version: u32,
    product_version: &'static str,
    target: &'static str,
    topic: &'static str,
    sequence: u64,
    captured_unix_ms: u64,
    freshness_ms: Option<u64>,
    freshness: &'static str,
    availability: &'static str,
    provenance: &'static str,
    sample: Option<&'a collectors::sampling::SampleMeta>,
    warnings: &'a [DiagnosticWarning],
    data: &'a T,
}

fn target_label() -> &'static str {
    match (std::env::consts::ARCH, std::env::consts::OS) {
        ("x86_64", "windows") => "x86_64-windows",
        ("x86_64", "macos") => "x86_64-macos",
        ("aarch64", "macos") => "aarch64-macos",
        ("x86_64", "linux") => "x86_64-linux",
        ("aarch64", "linux") => "aarch64-linux",
        _ => "unsupported-target",
    }
}

fn unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .try_into()
        .unwrap_or(u64::MAX)
}

fn publish<T: Serialize>(shared: &Shared, topic: Topic, data: &T, warnings: &[DiagnosticWarning]) {
    publish_sample(shared, topic, data, warnings, None);
}

fn publish_sample<T: Serialize>(
    shared: &Shared,
    topic: Topic,
    data: &T,
    warnings: &[DiagnosticWarning],
    sample: Option<&collectors::sampling::SampleMeta>,
) {
    let mut topics = match shared.topics.lock() {
        Ok(topics) => topics,
        Err(_) => return,
    };
    let state = &mut topics[topic as usize];
    state.sequence = state.sequence.saturating_add(1);
    let now = unix_ms();
    let captured_unix_ms = sample.map_or(now, |sample| sample.captured_unix_ms);
    let envelope = TopicEnvelope {
        schema_version: SCHEMA_VERSION,
        product_version: env!("CARGO_PKG_VERSION"),
        target: target_label(),
        topic: topic.name(),
        sequence: state.sequence,
        captured_unix_ms,
        freshness_ms: sample.map_or(Some(0), |sample| sample.age_ms_at(now)),
        freshness: sample.map_or("current", |sample| sample.freshness_at(now)),
        availability: sample.map_or("available", |sample| match sample.observation.status {
            sd_300::observation::ObservationStatus::Available => "available",
            sd_300::observation::ObservationStatus::Unavailable => "unavailable",
            sd_300::observation::ObservationStatus::Unsupported => "unsupported",
            sd_300::observation::ObservationStatus::PermissionDenied => "permission_denied",
            sd_300::observation::ObservationStatus::Error => "error",
            sd_300::observation::ObservationStatus::Contradictory => "contradictory",
        }),
        provenance: topic.provenance(),
        sample,
        warnings,
        data,
    };
    match serde_json::to_vec(&envelope) {
        Ok(json) => state.json = json,
        Err(error) => set_error(
            shared,
            &format!("{} serialization failed: {error}", topic.name()),
        ),
    }
}

// Select from the complete capture, before the page projection is bounded.
fn top_consumer(
    data: &collectors::processes::ProcessData,
    memory: bool,
) -> Option<&collectors::processes::ProcessInfo> {
    if !data.observation.is_available() {
        return None;
    }
    data.list
        .iter()
        .filter(|p| {
            if memory {
                p.memory_observation.is_available()
            } else {
                p.cpu_observation.is_available() && p.cpu_percent.is_finite()
            }
        })
        .max_by(|a, b| {
            let order = if memory {
                a.memory_bytes.cmp(&b.memory_bytes)
            } else {
                a.cpu_percent.total_cmp(&b.cpu_percent)
            };
            order.then_with(|| b.pid.cmp(&a.pid))
        })
}

#[cfg(test)]
mod overview_summary_tests {
    use super::*;
    use sd_300::observation::Observation;

    #[test]
    fn consumer_selection_uses_full_inventory_and_field_availability() {
        let mut data = collectors::processes::ProcessData {
            observation: Observation::available("fixture"),
            ..Default::default()
        };
        for pid in 1..=40 {
            data.list.push(collectors::processes::ProcessInfo {
                pid,
                cpu_percent: (41 - pid) as f32,
                memory_bytes: u64::from(pid) * 1024,
                cpu_observation: Observation::available("fixture"),
                memory_observation: Observation::available("fixture"),
                ..Default::default()
            });
        }
        assert_eq!(top_consumer(&data, false).unwrap().pid, 1);
        assert_eq!(top_consumer(&data, true).unwrap().pid, 40);
        data.list[39].memory_observation = Observation::permission_denied("fixture", "denied");
        data.list[0].cpu_percent = f32::NAN;
        assert_eq!(top_consumer(&data, true).unwrap().pid, 39);
        assert_eq!(top_consumer(&data, false).unwrap().pid, 2);
        data.observation = Observation::error("fixture", "interrupted");
        assert!(top_consumer(&data, true).is_none());
    }
}

fn publish_fast(shared: &Shared, snapshot: &SystemSnapshot) {
    publish_sample(
        shared,
        Topic::Fast,
        &FastProjection {
            findings: sd_300::findings::for_snapshot(snapshot),
            disk_activity: &snapshot.disk_activity,
            activity_sample: snapshot.samples.get("activity"),
            cpu: &snapshot.cpu,
            memory: &snapshot.memory,
            network: &snapshot.network,
            processes: ProcessProjection {
                top_cpu: top_consumer(&snapshot.processes, false),
                top_memory: top_consumer(&snapshot.processes, true),
                observation: &snapshot.processes.observation,
                list: &snapshot.processes.list
                    [..snapshot.processes.list.len().min(PROCESS_SUMMARY_ROWS)],
                total_count: snapshot.processes.total_count,
                total_threads: snapshot.processes.total_threads,
            },
        },
        &snapshot.warnings,
        snapshot.samples.get("fast"),
    );
    update_fast_summary(shared, snapshot);
}

fn update_fast_summary(shared: &Shared, snapshot: &SystemSnapshot) {
    if snapshot
        .samples
        .get("fast")
        .is_some_and(|s| !s.observation.is_available())
    {
        return;
    }
    if let Ok(mut summary) = shared.summary.lock() {
        let sequence = snapshot
            .samples
            .get("fast")
            .map_or_else(|| summary.sequence.saturating_add(1), |s| s.sequence);
        *summary = FastSummary {
            sequence,
            captured_unix_ms: snapshot
                .samples
                .get("fast")
                .map_or(0, |s| s.captured_unix_ms),
            cpu_percent: snapshot.cpu.total_usage,
            memory_percent: snapshot.memory.usage_percent() as f32,
            memory_used_bytes: snapshot.memory.used_bytes,
            memory_total_bytes: snapshot.memory.total_bytes,
            logical_processors: snapshot.cpu.thread_count.try_into().unwrap_or(u32::MAX),
            warning_count: snapshot.warnings.len().try_into().unwrap_or(u32::MAX),
        };
    }
}

fn copy_summary_text<const N: usize>(destination: &mut [u8; N], text: &str) -> u32 {
    let mut length = text.len().min(N);
    while length > 0 && !text.is_char_boundary(length) {
        length -= 1;
    }
    destination[..length].copy_from_slice(&text.as_bytes()[..length]);
    length.try_into().unwrap_or(u32::MAX)
}

fn update_process_summary(shared: &Shared, snapshot: &SystemSnapshot) {
    let Ok(mut summary) = shared.process_summary.lock() else {
        return;
    };
    let Ok(query) = shared.process_query.lock() else {
        return;
    };
    let mut rows: Vec<_> = snapshot
        .processes
        .list
        .iter()
        .filter(|row| {
            query.filter.is_empty()
                || row.name.to_lowercase().contains(&query.filter)
                || row.friendly_name.to_lowercase().contains(&query.filter)
                || row.status.to_lowercase().contains(&query.filter)
                || row.pid.to_string().contains(&query.filter)
        })
        .collect();
    let sort = selected_process_sort(shared);
    rows.sort_by(|a, b| {
        use std::cmp::Ordering;
        let order = match sort {
            ProcessSortKey::Cpu => b
                .cpu_observation
                .is_available()
                .cmp(&a.cpu_observation.is_available())
                .then_with(|| {
                    if a.cpu_observation.is_available() && b.cpu_observation.is_available() {
                        b.cpu_percent.total_cmp(&a.cpu_percent)
                    } else {
                        Ordering::Equal
                    }
                }),
            ProcessSortKey::Memory => b
                .memory_observation
                .is_available()
                .cmp(&a.memory_observation.is_available())
                .then_with(|| {
                    if a.memory_observation.is_available() && b.memory_observation.is_available() {
                        b.memory_bytes.cmp(&a.memory_bytes)
                    } else {
                        Ordering::Equal
                    }
                }),
            ProcessSortKey::Pid => a.pid.cmp(&b.pid),
            ProcessSortKey::Name => a
                .friendly_name
                .to_lowercase()
                .cmp(&b.friendly_name.to_lowercase())
                .then_with(|| a.name.cmp(&b.name)),
        };
        order
            .then_with(|| a.pid.cmp(&b.pid))
            .then_with(|| a.start_time_unix_ms.cmp(&b.start_time_unix_ms))
    });
    let offset = query
        .offset
        .min(rows.len().saturating_sub(1) / PROCESS_SUMMARY_ROWS * PROCESS_SUMMARY_ROWS);
    let sample = snapshot.samples.get("fast");
    let mut next = ProcessSummary {
        sequence: summary.sequence.saturating_add(1),
        captured_unix_ms: sample.map_or(0, |sample| sample.captured_unix_ms),
        total_count: snapshot
            .processes
            .total_count
            .try_into()
            .unwrap_or(u32::MAX),
        total_threads: snapshot
            .processes
            .total_threads
            .try_into()
            .unwrap_or(u32::MAX),
        matched_count: rows.len().try_into().unwrap_or(u32::MAX),
        page_offset: offset.try_into().unwrap_or(u32::MAX),
        observation_status: match snapshot.processes.observation.status {
            sd_300::observation::ObservationStatus::Available => 0,
            sd_300::observation::ObservationStatus::Unavailable => 1,
            sd_300::observation::ObservationStatus::Unsupported => 2,
            sd_300::observation::ObservationStatus::PermissionDenied => 3,
            sd_300::observation::ObservationStatus::Error => 4,
            sd_300::observation::ObservationStatus::Contradictory => 5,
        },
        row_count: rows.len().saturating_sub(offset).min(PROCESS_SUMMARY_ROWS) as u32,
        ..ProcessSummary::default()
    };
    for (destination, source) in next.rows.iter_mut().zip(rows.into_iter().skip(offset)) {
        destination.pid = source.pid;
        destination.start_time_unix_ms = source.start_time_unix_ms.unwrap_or(0);
        destination.availability_flags = u32::from(source.cpu_observation.is_available())
            | (u32::from(source.memory_observation.is_available()) << 1)
            | (u32::from(source.start_time_unix_ms.is_some()) << 2);
        destination.cpu_percent = source.cpu_percent;
        destination.memory_bytes = source.memory_bytes;
        destination.memory_percent = source.memory_percent;
        destination.name_len = copy_summary_text(&mut destination.name, &source.name);
        destination.friendly_name_len =
            copy_summary_text(&mut destination.friendly_name, &source.friendly_name);
        destination.status_len = copy_summary_text(&mut destination.status, &source.status);
    }
    *summary = next;
}

fn update_tray_summary(shared: &Shared, snapshot: &SystemSnapshot) {
    let total_bytes = snapshot
        .disk
        .partitions
        .iter()
        .filter(|partition| !partition.is_removable)
        .map(|partition| partition.total_bytes)
        .sum::<u64>();
    let free_bytes = snapshot
        .disk
        .partitions
        .iter()
        .filter(|partition| !partition.is_removable)
        .map(|partition| partition.available_bytes)
        .sum::<u64>();
    let disk_health = snapshot
        .disk_health
        .drives
        .iter()
        .map(|drive| match drive.health_status {
            DiskHealthStatus::Healthy => 1,
            DiskHealthStatus::Warning => 2,
            DiskHealthStatus::Critical => 3,
            DiskHealthStatus::Unknown => 0,
        })
        .max()
        .unwrap_or(0);
    if let Ok(mut summary) = shared.tray_summary.lock() {
        let sequence = summary.sequence.saturating_add(1);
        *summary = TraySummary {
            sequence,
            gpu_percent: snapshot.gpu.utilization_percent,
            storage_free_percent: if total_bytes == 0 {
                0.0
            } else {
                (free_bytes as f64 / total_bytes as f64 * 100.0) as f32
            },
            gpu_available: u32::from(snapshot.gpu.utilization().is_some()),
            storage_available: u32::from(total_bytes > 0),
            disk_health,
            reserved: 0,
        };
    }
}

fn worker_main(shared: Arc<Shared>) {
    let result = catch_unwind(AssertUnwindSafe(|| collect_loop(&shared)));
    if result.is_err() {
        set_error(&shared, "collector worker panicked");
    }
    shared.running.store(false, Ordering::Release);
}

fn process_sort_from_raw(value: u32) -> Option<ProcessSortKey> {
    match value {
        value if value == u32::from(PROCESS_SORT_CPU) => Some(ProcessSortKey::Cpu),
        value if value == u32::from(PROCESS_SORT_MEMORY) => Some(ProcessSortKey::Memory),
        value if value == u32::from(PROCESS_SORT_PID) => Some(ProcessSortKey::Pid),
        value if value == u32::from(PROCESS_SORT_NAME) => Some(ProcessSortKey::Name),
        _ => None,
    }
}

fn selected_process_sort(shared: &Shared) -> ProcessSortKey {
    process_sort_from_raw(u32::from(shared.process_sort.load(Ordering::Acquire)))
        .unwrap_or(ProcessSortKey::Cpu)
}

fn collect_loop(shared: &Shared) {
    use sd_300::monitor::{Lane, Monitor, Profile};
    let profile = || match shared.profile.load(Ordering::Acquire) {
        PROFILE_OVERVIEW => Profile::Overview,
        PROFILE_HIDDEN => Profile::Hidden,
        PROFILE_PROCESSES => Profile::Processes,
        _ => Profile::Summary,
    };
    let wake = Arc::clone(&shared.wake);
    let monitor = Monitor::start_notifying(profile(), Some(Arc::new(move || wake.signal())));
    let mut companion = sd_300::companion::Controller::default();
    let mut optional_setup = sd_300::optional_tools::Controller::default();
    let mut storage_probe = sd_300::storage_probe::Controller::default();
    let mut exporter = sd_300::export::Controller::default();
    let mut snapshot = SystemSnapshot::default();
    while !shared.stop.load(Ordering::Acquire) {
        let storage_request = shared
            .storage_request
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take();
        let storage_cancelled = shared.storage_cancel.swap(false, Ordering::AcqRel);
        if storage_cancelled {
            storage_probe.cancel();
        }
        if let Some((action, device)) = &storage_request {
            if !storage_cancelled {
                match action {
                    1 => {
                        storage_probe.cancel();
                        if snapshot
                            .samples
                            .get("health")
                            .is_some_and(|m| m.observation.is_available() && !m.is_stale())
                        {
                            if let Some(drive) = snapshot
                                .disk_health
                                .drives
                                .iter()
                                .find(|d| d.device_id == *device)
                            {
                                storage_probe.prepare(drive);
                            } else {
                                storage_probe.state.message =
                                    "The selected drive is no longer in the current inventory"
                                        .into();
                            }
                        } else {
                            storage_probe.state.message = "Wait for a current storage inventory before requesting a privileged read".into();
                        }
                    }
                    2 => {
                        storage_probe.confirm(true);
                    }
                    _ => {}
                }
            }
        }
        let storage_changed = storage_probe.poll();
        if storage_request.is_some() || storage_cancelled || storage_changed {
            snapshot.storage_probe = storage_probe.state.clone();
            if !storage_probe.state.running {
                shared.storage_busy.store(false, Ordering::Release);
            }
            publish_diagnostics(shared, &snapshot);
        }
        let request = shared.companion_request.swap(0, Ordering::AcqRel);
        let consent = request & 16 != 0;
        use sd_300::companion::Action;
        let action = match request & 15 {
            1 => Some(Action::Standard),
            2 => Some(Action::Deep),
            3 => Some(Action::SpeedQuick),
            4 => Some(Action::SpeedDeep),
            _ => None,
        };
        if request == 5 {
            optional_setup.start_network(true);
        }
        if request == 6 {
            optional_setup.start_smart(true);
        }
        if let Some(action) = action {
            companion.start(action, consent);
        }
        if shared.companion_cancel.swap(false, Ordering::AcqRel) {
            companion.cancel();
            optional_setup.cancel();
        }
        let changed_companion = companion.poll();
        let changed_setup = optional_setup.poll();
        if changed_setup
            && optional_setup.state.succeeded
            && optional_setup.state.tool == "smartctl"
        {
            monitor.retry(Lane::Health);
        }
        if request != 0 || changed_companion || changed_setup {
            snapshot.companion = companion.state.clone();
            snapshot.optional_setup = optional_setup.state.clone();
            if !companion.state.running && !optional_setup.state.running {
                shared.companion_busy.store(false, Ordering::Release);
            }
            publish_diagnostics(shared, &snapshot);
        }
        monitor.set_profile(profile());
        monitor.set_sort(selected_process_sort(shared));
        if shared.driver_request.swap(false, Ordering::AcqRel) {
            monitor.retry(Lane::Drivers);
        }
        let changed = monitor.drain(&mut snapshot);
        if shared.process_query_dirty.swap(false, Ordering::AcqRel)
            && !changed.contains(&Lane::Fast)
        {
            update_process_summary(shared, &snapshot);
        }
        let inventory_dirty = shared.inventory_dirty.swap(0, Ordering::AcqRel);
        if inventory_dirty & 1 != 0 && !changed.contains(&Lane::Connections) {
            inventory::publish(shared, &snapshot, 0);
        }
        if inventory_dirty & 2 != 0 && !changed.contains(&Lane::Drivers) {
            inventory::publish(shared, &snapshot, 1);
        }
        for lane in &changed {
            let sample = snapshot.samples.get(lane.name());
            match lane {
                Lane::Activity => {} // Carried by the next fast projection.
                Lane::Fast => {
                    publish_fast(shared, &snapshot);
                    if shared.profile.load(Ordering::Acquire) == PROFILE_PROCESSES {
                        update_process_summary(shared, &snapshot);
                    }
                }
                Lane::Static => publish_sample(
                    shared,
                    Topic::Static,
                    &StaticProjection {
                        system: &snapshot.system,
                        displays: &snapshot.displays,
                        memory_modules: &snapshot.memory.modules,
                        memory_module_status: &snapshot.memory.module_status,
                        network_adapters: &snapshot.network.adapters,
                        network_adapter_status: &snapshot.network.adapter_status,
                    },
                    &snapshot.warnings,
                    sample,
                ),
                Lane::Slow => publish_sample(
                    shared,
                    Topic::Slow,
                    &SlowProjection {
                        disk: &snapshot.disk,
                        gpu: &snapshot.gpu,
                        thermals: &snapshot.thermals,
                    },
                    &snapshot.warnings,
                    sample,
                ),
                Lane::Connections => inventory::publish(shared, &snapshot, 0),
                Lane::Diagnostics => publish_diagnostics(shared, &snapshot),
                Lane::Health => publish_sample(
                    shared,
                    Topic::Health,
                    &snapshot.disk_health,
                    &snapshot.warnings,
                    sample,
                ),
                Lane::Drivers => inventory::publish(shared, &snapshot, 1),
            }
        }
        if !changed.is_empty() {
            update_tray_summary(shared, &snapshot);
            publish(
                shared,
                Topic::Warnings,
                &snapshot.warnings,
                &snapshot.warnings,
            );
            publish(
                shared,
                Topic::Capabilities,
                &sd_300::report::capabilities_for(&snapshot),
                &snapshot.warnings,
            );
        }
        service_export_request(shared, &snapshot, &mut exporter);
        let analyzing = shared.analyzer.lock().is_ok_and(|mut analyzer| {
            analyzer.poll();
            analyzer.busy()
        });
        // Only these asynchronous actions lack a completion notification.
        shared.wake.wait(
            exporter.running()
                || analyzing
                || storage_probe.state.running
                || companion.state.running
                || optional_setup.state.running,
        );
    }
    drop(companion);
    drop(optional_setup);
    drop(storage_probe);
    if let Ok(mut analyzer) = shared.analyzer.lock() {
        *analyzer = Default::default();
    }
    shared.storage_busy.store(false, Ordering::Release);
    shared.companion_busy.store(false, Ordering::Release);
    shared.companion_request.store(0, Ordering::Release);
    shared.companion_cancel.store(false, Ordering::Release);
    // Monitor Drop cancels process groups and joins every worker before the
    // engine can unload. No uninterruptible native probe runs in this DLL.
}
fn service_export_request(
    shared: &Shared,
    snapshot: &SystemSnapshot,
    exporter: &mut sd_300::export::Controller,
) {
    use sd_300::export::Kind;
    let request = shared.export_request.load(Ordering::Acquire);
    if request == EXPORT_NONE {
        return;
    }
    if !exporter.running() {
        let kind = if request == EXPORT_SNAPSHOT {
            Kind::Snapshot
        } else {
            Kind::Capabilities
        };
        exporter.start(snapshot, kind);
    }
    if !exporter.poll() {
        return;
    }
    let status = match exporter.result.as_ref() {
        Some(Ok(path)) => {
            json!({"state":"complete", "kind":exporter.kind.label(), "path":path.to_string_lossy()})
        }
        Some(Err(error)) => {
            set_error(shared, error);
            json!({"state":"error", "kind":exporter.kind.label(), "error":error})
        }
        None => return,
    };
    if let (Ok(bytes), Ok(mut destination)) =
        (serde_json::to_vec(&status), shared.export_status.lock())
    {
        *destination = bytes;
    }
    shared.export_request.store(EXPORT_NONE, Ordering::Release);
}

fn set_error(shared: &Shared, message: &str) {
    if let Ok(mut error) = shared.last_error.lock() {
        error.clear();
        error.extend_from_slice(message.as_bytes());
        if error.len() > 4096 {
            error.truncate(4096);
        }
    }
}

unsafe fn engine_from_handle<'a>(handle: *mut c_void) -> Option<&'a Engine> {
    if handle.is_null() {
        None
    } else {
        Some(unsafe { &*(handle.cast::<Engine>()) })
    }
}

fn copy_to_caller(bytes: &[u8], buffer: *mut u8, capacity: usize, required: *mut usize) -> i32 {
    if required.is_null() {
        return STATUS_INVALID_ARGUMENT;
    }
    let needed = bytes.len().saturating_add(1);
    unsafe { *required = needed };
    if buffer.is_null() || capacity < needed {
        return STATUS_BUFFER_TOO_SMALL;
    }
    unsafe {
        ptr::copy_nonoverlapping(bytes.as_ptr(), buffer, bytes.len());
        *buffer.add(bytes.len()) = 0;
    }
    STATUS_OK
}

#[no_mangle]
pub extern "C" fn sd300_engine_abi_version() -> u32 {
    ABI_VERSION
}

#[no_mangle]
pub extern "C" fn sd300_engine_schema_version() -> u32 {
    SCHEMA_VERSION
}

#[no_mangle]
pub extern "C" fn sd300_engine_metadata(
    buffer: *mut u8,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let metadata = json!({
            "abi_version": ABI_VERSION,
            "schema_version": SCHEMA_VERSION,
            "product": "SD-300",
            "product_version": env!("CARGO_PKG_VERSION"),
            "target_os": std::env::consts::OS,
            "target_arch": std::env::consts::ARCH,
        });
        match serde_json::to_vec(&metadata) {
            Ok(bytes) => copy_to_caller(&bytes, buffer, capacity, required),
            Err(_) => STATUS_INTERNAL_ERROR,
        }
    }));
    result.unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_settings(
    buffer: *mut u8,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| match sd_300::settings::read_json() {
        Ok(bytes) => copy_to_caller(&bytes, buffer, capacity, required),
        Err(_) => STATUS_INTERNAL_ERROR,
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_write_settings(buffer: *const u8, length: usize) -> i32 {
    if buffer.is_null() || length == 0 || length > 256 * 1024 {
        return STATUS_INVALID_ARGUMENT;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let bytes = unsafe { std::slice::from_raw_parts(buffer, length) };
        match sd_300::settings::write_json(bytes) {
            Ok(()) => STATUS_OK,
            Err(_) => STATUS_INTERNAL_ERROR,
        }
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_set_launch_at_login(enabled: u32, start_hidden: u32) -> i32 {
    if enabled > 1 || start_hidden > 1 {
        return STATUS_INVALID_ARGUMENT;
    }
    catch_unwind(AssertUnwindSafe(
        || match sd_300::settings::set_launch_at_login(enabled == 1, start_hidden == 1) {
            Ok(()) => STATUS_OK,
            Err(_) => STATUS_INTERNAL_ERROR,
        },
    ))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_request_update(
    message: *mut u8,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (status, text) = match sd_300::gui::spawn_update_coordinator() {
            Ok(cli) => (STATUS_OK, cli.display().to_string()),
            Err(error) => (STATUS_INTERNAL_ERROR, error),
        };
        // The message is best-effort context for the caller's status line; the
        // return status alone is authoritative, so a small caller buffer must
        // not turn a spawned coordinator into an apparent failure.
        let _ = copy_to_caller(text.as_bytes(), message, capacity, required);
        status
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_create(out_handle: *mut *mut c_void) -> i32 {
    if out_handle.is_null() {
        return STATUS_INVALID_ARGUMENT;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let engine = Box::new(Engine::new());
        unsafe { *out_handle = Box::into_raw(engine).cast::<c_void>() };
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_start(handle: *mut c_void) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        engine_from_handle(handle)
            .map(Engine::start)
            .unwrap_or(STATUS_INVALID_ARGUMENT)
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_stop(handle: *mut c_void) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        engine_from_handle(handle)
            .map(Engine::stop)
            .unwrap_or(STATUS_INVALID_ARGUMENT)
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_destroy(handle: *mut c_void) -> i32 {
    if handle.is_null() {
        return STATUS_INVALID_ARGUMENT;
    }
    catch_unwind(AssertUnwindSafe(|| {
        unsafe { drop(Box::from_raw(handle.cast::<Engine>())) };
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_set_profile(handle: *mut c_void, profile: u32) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let profile = match profile {
            0 => PROFILE_FOREGROUND,
            1 => PROFILE_HIDDEN,
            2 => PROFILE_OVERVIEW,
            3 => PROFILE_PROCESSES,
            _ => return STATUS_INVALID_ARGUMENT,
        };
        engine.shared.profile.store(profile, Ordering::Release);
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_set_process_sort(handle: *mut c_void, sort: u32) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        if process_sort_from_raw(sort).is_none() {
            return STATUS_INVALID_ARGUMENT;
        }
        let sort = u8::try_from(sort).unwrap_or(PROCESS_SORT_CPU);
        engine.shared.process_sort.store(sort, Ordering::Release);
        engine
            .shared
            .process_query_dirty
            .store(true, Ordering::Release);
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

/// Re-project the captured full inventory; this does not manufacture a new sample.
#[no_mangle]
pub extern "C" fn sd300_engine_set_process_query(
    handle: *mut c_void,
    filter: *const u8,
    length: usize,
    offset: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        if length > 256 || (length != 0 && filter.is_null()) {
            return STATUS_INVALID_ARGUMENT;
        }
        let bytes = if length == 0 {
            &[][..]
        } else {
            std::slice::from_raw_parts(filter, length)
        };
        let Ok(filter) = std::str::from_utf8(bytes) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(mut query) = engine.shared.process_query.lock() else {
            return STATUS_PANIC;
        };
        *query = ProcessQuery {
            filter: filter.trim().to_lowercase(),
            offset: offset as usize / PROCESS_SUMMARY_ROWS * PROCESS_SUMMARY_ROWS,
        };
        engine
            .shared
            .process_query_dirty
            .store(true, Ordering::Release);
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

/// Full captured inventory query; bounded UTF-8 input and one replaceable request per table.
#[no_mangle]
pub extern "C" fn sd300_engine_set_inventory_query(
    handle: *mut c_void,
    topic: u32,
    filter: *const u8,
    length: usize,
    offset: u32,
    attention_only: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let index = match topic {
            2 => 0,
            6 => 1,
            _ => return STATUS_INVALID_TOPIC,
        };
        if length > 256 || (length != 0 && filter.is_null()) || attention_only > 1 {
            return STATUS_INVALID_ARGUMENT;
        }
        let bytes = if length == 0 {
            &[][..]
        } else {
            std::slice::from_raw_parts(filter, length)
        };
        let Ok(filter) = std::str::from_utf8(bytes) else {
            return STATUS_INVALID_ARGUMENT;
        };
        if filter.chars().any(char::is_control) {
            return STATUS_INVALID_ARGUMENT;
        }
        let Ok(mut queries) = engine.shared.inventory_queries.lock() else {
            return STATUS_PANIC;
        };
        queries[index] = inventory::Query {
            filter: filter.trim().to_lowercase(),
            offset: offset as usize,
            attention_only: attention_only == 1,
        };
        engine
            .shared
            .inventory_dirty
            .fetch_or(1 << index, Ordering::Release);
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

/// 0 cancels; 1/2 diagnostics; 3/4 confirmed bandwidth tests; 5/6 confirmed ND/SMART setup.
/// M-Lab consent is session-only and never inferred from another action.
#[no_mangle]
pub extern "C" fn sd300_engine_request_companion(
    handle: *mut c_void,
    action: u32,
    mlab_consent: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        if action > 6 || mlab_consent > 1 || (!(3..=4).contains(&action) && mlab_consent != 0) {
            return STATUS_INVALID_ARGUMENT;
        }
        if action == 0 {
            engine
                .shared
                .companion_cancel
                .store(true, Ordering::Release);
        } else {
            if engine.shared.companion_busy.swap(true, Ordering::AcqRel) {
                return STATUS_ALREADY_RUNNING;
            }
            engine.shared.companion_request.store(
                action as u8 | ((mlab_consent as u8) << 4),
                Ordering::Release,
            );
        }
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

/// Local analyzer session, separate from topics and redacted exports. Action 14 reads only.
/// Bit 16 requests a bounded full table. Action 13 accepts a UTF-8 filter,
/// 26/27/29 accept a row identifier, and 100+ pops parent components.
/// Paths never cross the ABI as commands.
#[no_mangle]
pub extern "C" fn sd300_engine_analyze_space(
    handle: *mut c_void,
    action: u32,
    input: *const u8,
    len: usize,
    buffer: *mut u8,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let listing = action & 0x10000 != 0;
        let action = action & !0x10000;
        if !matches!(action, 0..=37 | 100..=4095)
            || len > 256
            || (len > 0 && (input.is_null() || !matches!(action, 13 | 26 | 27 | 29)))
            || required.is_null()
        {
            return STATUS_INVALID_ARGUMENT;
        }
        let filter = if len == 0 {
            ""
        } else {
            let Ok(value) = std::str::from_utf8(std::slice::from_raw_parts(input, len)) else {
                return STATUS_INVALID_ARGUMENT;
            };
            value
        };
        if matches!(action, 26 | 27 | 29) && filter.parse::<u64>().is_err() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Ok(mut analyzer) = engine.shared.analyzer.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        if action != 14 {
            analyzer.action(action, filter);
            engine.shared.wake.signal();
        } else {
            // Let a visible client consume an early result between engine wakes.
            analyzer.poll();
        }
        let view = if listing {
            analyzer.listing()
        } else {
            analyzer.view()
        };
        match serde_json::to_vec(&view) {
            Ok(bytes) => copy_to_caller(&bytes, buffer, capacity, required),
            Err(_) => STATUS_INTERNAL_ERROR,
        }
    }))
    .unwrap_or(STATUS_INTERNAL_ERROR)
}

/// Actions: 0 cancel/decline, 1 prepare a current device, 2 confirm the prepared
/// operation. A confirm without preparation cannot launch an elevated process.
#[no_mangle]
pub extern "C" fn sd300_engine_request_storage_probe(
    handle: *mut c_void,
    action: u32,
    device: *const u8,
    len: usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        if action > 2
            || len > 128
            || (len > 0 && device.is_null())
            || (action != 1 && len != 0)
            || (action == 1 && len == 0)
        {
            return STATUS_INVALID_ARGUMENT;
        }
        if action == 0 {
            engine.shared.storage_cancel.store(true, Ordering::Release);
        } else {
            let value = if len == 0 {
                ""
            } else {
                let Ok(value) = std::str::from_utf8(std::slice::from_raw_parts(device, len)) else {
                    return STATUS_INVALID_ARGUMENT;
                };
                if value.chars().any(char::is_control) {
                    return STATUS_INVALID_ARGUMENT;
                }
                value
            };
            if engine.shared.storage_busy.swap(true, Ordering::AcqRel) {
                return STATUS_ALREADY_RUNNING;
            }
            *engine
                .shared
                .storage_request
                .lock()
                .unwrap_or_else(|p| p.into_inner()) = Some((action as u8, value.into()));
        }
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_request_driver_scan(handle: *mut c_void) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        engine.shared.driver_request.store(true, Ordering::Release);
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_request_export(handle: *mut c_void, kind: u32) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let kind = match kind {
            1 => EXPORT_SNAPSHOT,
            2 => EXPORT_CAPABILITIES,
            _ => return STATUS_INVALID_ARGUMENT,
        };
        if !engine.shared.running.load(Ordering::Acquire) {
            return STATUS_NOT_RUNNING;
        }
        if engine
            .shared
            .export_request
            .compare_exchange(EXPORT_NONE, kind, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return STATUS_ALREADY_RUNNING;
        }
        if let (Ok(bytes), Ok(mut status)) = (
            serde_json::to_vec(&json!({ "state": "pending" })),
            engine.shared.export_status.lock(),
        ) {
            *status = bytes;
        }
        engine.shared.wake.signal();
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_export_status(
    handle: *mut c_void,
    buffer: *mut u8,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(status) = engine.shared.export_status.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        copy_to_caller(&status, buffer, capacity, required)
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_topic_sequence(
    handle: *mut c_void,
    topic: u32,
    out_sequence: *mut u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        if out_sequence.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Some(topic) = Topic::from_raw(topic) else {
            return STATUS_INVALID_TOPIC;
        };
        let Ok(topics) = engine.shared.topics.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        *out_sequence = topics[topic as usize].sequence;
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_topic(
    handle: *mut c_void,
    topic: u32,
    after_sequence: u64,
    buffer: *mut u8,
    capacity: usize,
    required: *mut usize,
    out_sequence: *mut u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        if out_sequence.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Some(topic) = Topic::from_raw(topic) else {
            return STATUS_INVALID_TOPIC;
        };
        let Ok(topics) = engine.shared.topics.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        let state = &topics[topic as usize];
        *out_sequence = state.sequence;
        if state.sequence == 0 || state.sequence == after_sequence {
            if !required.is_null() {
                *required = 0;
            }
            return STATUS_UNCHANGED;
        }
        copy_to_caller(&state.json, buffer, capacity, required)
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_fast_summary(
    handle: *mut c_void,
    out_summary: *mut FastSummary,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        if out_summary.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(summary) = engine.shared.summary.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        *out_summary = *summary;
        if summary.sequence == 0 {
            STATUS_UNCHANGED
        } else {
            STATUS_OK
        }
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_tray_summary(
    handle: *mut c_void,
    out_summary: *mut TraySummary,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        if out_summary.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(summary) = engine.shared.tray_summary.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        *out_summary = *summary;
        if summary.sequence == 0 {
            STATUS_UNCHANGED
        } else {
            STATUS_OK
        }
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_read_process_summary(
    handle: *mut c_void,
    after_sequence: u64,
    out_summary: *mut ProcessSummary,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        if out_summary.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(summary) = engine.shared.process_summary.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        if summary.sequence == 0 || summary.sequence == after_sequence {
            return STATUS_UNCHANGED;
        }
        *out_summary = *summary;
        STATUS_OK
    }))
    .unwrap_or(STATUS_PANIC)
}

#[no_mangle]
pub extern "C" fn sd300_engine_last_error(
    handle: *mut c_void,
    buffer: *mut c_char,
    capacity: usize,
    required: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| unsafe {
        let Some(engine) = engine_from_handle(handle) else {
            return STATUS_INVALID_ARGUMENT;
        };
        let Ok(error) = engine.shared.last_error.lock() else {
            return STATUS_INTERNAL_ERROR;
        };
        copy_to_caller(&error, buffer.cast::<u8>(), capacity, required)
    }))
    .unwrap_or(STATUS_PANIC)
}

#[cfg(test)]
mod tests {
    use super::*;
    use sd_300::collectors::WarningSeverity;
    use std::time::Instant;

    #[test]
    fn wake_coalesces_publications_before_wait_and_wakes_an_idle_consumer() {
        let wake = Arc::new(Wake::default());
        wake.signal();
        wake.signal();
        let (send, recv) = std::sync::mpsc::channel();
        let consumer = Arc::clone(&wake);
        let worker = thread::spawn(move || {
            for _ in 0..2 {
                consumer.wait(false);
                send.send(()).unwrap();
            }
        });
        recv.recv_timeout(Duration::from_secs(2)).unwrap();
        assert!(recv.recv_timeout(Duration::from_millis(100)).is_err());
        wake.signal();
        recv.recv_timeout(Duration::from_secs(2)).unwrap();
        worker.join().unwrap();
    }

    #[test]
    fn active_actions_poll_even_without_a_provider_update() {
        let wake = Wake::default();
        let start = Instant::now();
        wake.wait(true);
        assert!(start.elapsed() >= Duration::from_millis(40));
    }

    #[test]
    fn collector_session_cancels_and_joins_on_shutdown() {
        let started = Instant::now();
        let monitor = sd_300::monitor::Monitor::start(sd_300::monitor::Profile::Overview);
        drop(monitor);
        assert!(started.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn metadata_uses_caller_owned_buffers() {
        let mut required = 0usize;
        assert_eq!(
            sd300_engine_metadata(ptr::null_mut(), 0, &mut required),
            STATUS_BUFFER_TOO_SMALL
        );
        assert!(required > 1);
        let mut buffer = vec![0u8; required];
        assert_eq!(
            sd300_engine_metadata(buffer.as_mut_ptr(), buffer.len(), &mut required),
            STATUS_OK
        );
        let metadata: serde_json::Value =
            serde_json::from_slice(&buffer[..required - 1]).expect("valid metadata JSON");
        assert_eq!(metadata["abi_version"], ABI_VERSION);
        assert_eq!(metadata["schema_version"], SCHEMA_VERSION);
        assert_eq!(metadata["product_version"], "4.4.0");
    }

    #[test]
    fn settings_write_rejects_invalid_caller_input() {
        assert_eq!(
            sd300_engine_write_settings(ptr::null(), 0),
            STATUS_INVALID_ARGUMENT
        );
        let invalid = b"{not-json";
        assert_eq!(
            sd300_engine_write_settings(invalid.as_ptr(), invalid.len()),
            STATUS_INTERNAL_ERROR
        );
    }

    #[test]
    fn invalid_topic_is_rejected_without_touching_the_buffer() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let mut sequence = 7;
        let mut required = 7;
        assert_eq!(
            sd300_engine_read_topic(
                handle,
                99,
                0,
                ptr::null_mut(),
                0,
                &mut required,
                &mut sequence,
            ),
            STATUS_INVALID_TOPIC
        );
        assert_eq!(sequence, 7);
        assert_eq!(required, 7);
    }

    #[test]
    fn typed_topic_envelope_preserves_the_versioned_json_contract() {
        let shared = Shared::default();
        let warnings = [DiagnosticWarning {
            source: "Test".into(),
            message: "bounded warning".into(),
            severity: WarningSeverity::Warning,
        }];
        let data = ["first", "second"];

        publish(&shared, Topic::Warnings, &data, &warnings);

        let topics = shared.topics.lock().expect("topic lock");
        let state = &topics[Topic::Warnings as usize];
        let envelope: serde_json::Value =
            serde_json::from_slice(&state.json).expect("valid topic JSON");
        assert_eq!(envelope["schema_version"], SCHEMA_VERSION);
        assert_eq!(envelope["product_version"], env!("CARGO_PKG_VERSION"));
        assert_eq!(envelope["target"], target_label());
        assert_eq!(envelope["topic"], "warnings");
        assert_eq!(envelope["sequence"], 1);
        assert_eq!(envelope["freshness_ms"], 0);
        assert_eq!(envelope["availability"], "available");
        assert_eq!(envelope["warnings"][0]["source"], "Test");
        assert_eq!(envelope["data"], serde_json::json!(["first", "second"]));
    }

    #[test]
    fn future_capture_keeps_its_observation_but_cannot_claim_zero_age() {
        let shared = Shared::default();
        let sample = collectors::sampling::SampleMeta {
            sequence: 3,
            captured_unix_ms: unix_ms() + 60_000,
            expected_interval_ms: 1000,
            observation: sd_300::observation::Observation::available("fixture"),
            ..Default::default()
        };
        publish_sample(&shared, Topic::Fast, &42, &[], Some(&sample));
        let topics = shared.topics.lock().unwrap();
        let envelope: serde_json::Value =
            serde_json::from_slice(&topics[Topic::Fast as usize].json).unwrap();
        assert_eq!(envelope["schema_version"], 2);
        assert!(envelope["freshness_ms"].is_null());
        assert_eq!(envelope["freshness"], "clock_changed");
        assert_eq!(envelope["availability"], "available");
        assert_eq!(envelope["captured_unix_ms"], sample.captured_unix_ms);
    }

    #[test]
    fn fast_summary_layout_is_fixed_for_the_zig_boundary() {
        assert_eq!(std::mem::size_of::<FastSummary>(), 48);
        assert_eq!(std::mem::align_of::<FastSummary>(), 8);
        assert_eq!(std::mem::size_of::<TraySummary>(), 32);
        assert_eq!(std::mem::align_of::<TraySummary>(), 8);
        assert_eq!(std::mem::size_of::<ProcessRowSummary>(), 272);
        assert_eq!(std::mem::align_of::<ProcessRowSummary>(), 8);
        assert_eq!(std::mem::size_of::<ProcessSummary>(), 4392);
        assert_eq!(std::mem::align_of::<ProcessSummary>(), 8);
    }

    #[test]
    fn process_query_searches_full_inventory_and_preserves_capture_time() {
        use collectors::processes::ProcessInfo;
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let mut snapshot = SystemSnapshot::default();
        snapshot.processes.list = (1..=250)
            .map(|pid| ProcessInfo {
                pid,
                name: format!("process-{pid}"),
                friendly_name: format!("Process {pid}"),
                start_time_unix_ms: Some(pid as u64),
                ..ProcessInfo::default()
            })
            .collect();
        snapshot.processes.total_count = 250;
        sd300_engine_set_process_sort(handle, PROCESS_SORT_PID.into());
        assert_eq!(
            sd300_engine_set_process_query(handle, b"PROCESS".as_ptr(), 7, 240),
            STATUS_OK
        );
        update_process_summary(&engine.shared, &snapshot);
        let first = *engine.shared.process_summary.lock().unwrap();
        assert_eq!(first.matched_count, 250);
        assert_eq!(first.page_offset, 240);
        assert_eq!(first.row_count, 10);
        assert_eq!(first.rows[0].pid, 241);
        assert_eq!(
            sd300_engine_set_process_query(handle, b"250".as_ptr(), 3, 0),
            STATUS_OK
        );
        update_process_summary(&engine.shared, &snapshot);
        let second = *engine.shared.process_summary.lock().unwrap();
        assert_eq!(second.matched_count, 1);
        assert_eq!(second.rows[0].pid, 250);
        assert!(second.sequence > first.sequence);
        assert_eq!(second.captured_unix_ms, first.captured_unix_ms);
        assert_eq!(
            sd300_engine_set_process_query(handle, ptr::null(), 257, 0),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_set_process_query(handle, [255].as_ptr(), 1, 0),
            STATUS_INVALID_ARGUMENT
        );
        // Empty filter with an out-of-range page clamps after process exit.
        assert_eq!(
            sd300_engine_set_process_query(handle, ptr::null(), 0, u32::MAX),
            STATUS_OK
        );
        update_process_summary(&engine.shared, &snapshot);
        assert_eq!(
            engine.shared.process_summary.lock().unwrap().page_offset,
            240
        );
    }

    #[test]
    fn process_summary_is_latest_only_and_caller_owned() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let mut source = ProcessSummary {
            sequence: 11,
            captured_unix_ms: 22,
            total_count: 3,
            total_threads: 4,
            row_count: 1,
            ..ProcessSummary::default()
        };
        source.rows[0].pid = 42;
        source.rows[0].name_len = copy_summary_text(&mut source.rows[0].name, "native.exe");
        *engine
            .shared
            .process_summary
            .lock()
            .expect("process summary lock") = source;

        let mut destination = ProcessSummary::default();
        assert_eq!(
            sd300_engine_read_process_summary(handle, 0, &mut destination),
            STATUS_OK
        );
        assert_eq!(destination.sequence, 11);
        assert_eq!(destination.rows[0].pid, 42);
        assert_eq!(
            &destination.rows[0].name[..destination.rows[0].name_len as usize],
            b"native.exe"
        );
        assert_eq!(
            sd300_engine_read_process_summary(handle, 11, &mut destination),
            STATUS_UNCHANGED
        );
    }

    #[test]
    fn process_inventory_failure_and_recovery_cross_the_fixed_summary() {
        let shared = Shared::default();
        let mut snapshot = SystemSnapshot::default();
        snapshot.processes.observation =
            sd_300::observation::Observation::permission_denied("fixture", "Denied");
        update_process_summary(&shared, &snapshot);
        assert_eq!(shared.process_summary.lock().unwrap().observation_status, 3);
        snapshot.processes.observation = sd_300::observation::Observation::available("fixture");
        update_process_summary(&shared, &snapshot);
        assert_eq!(shared.process_summary.lock().unwrap().observation_status, 0);
    }

    #[test]
    fn supported_profiles_are_accepted_and_unknown_profiles_fail_closed() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();

        assert_eq!(sd300_engine_set_profile(handle, 2), STATUS_OK);
        assert_eq!(
            engine.shared.profile.load(Ordering::Acquire),
            PROFILE_OVERVIEW
        );
        assert_eq!(sd300_engine_set_profile(handle, 3), STATUS_OK);
        assert_eq!(
            engine.shared.profile.load(Ordering::Acquire),
            PROFILE_PROCESSES
        );
        assert_eq!(
            sd300_engine_set_profile(handle, u32::MAX),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            engine.shared.profile.load(Ordering::Acquire),
            PROFILE_PROCESSES
        );
    }

    #[test]
    fn process_sort_setter_maps_all_keys_and_rejects_unknown_values() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let cases = [
            (0, ProcessSortKey::Cpu),
            (1, ProcessSortKey::Memory),
            (2, ProcessSortKey::Pid),
            (3, ProcessSortKey::Name),
        ];

        for (raw, expected) in cases {
            assert_eq!(sd300_engine_set_process_sort(handle, raw), STATUS_OK);
            assert_eq!(selected_process_sort(&engine.shared), expected);
        }
        assert_eq!(
            sd300_engine_set_process_sort(handle, u32::MAX),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(selected_process_sort(&engine.shared), ProcessSortKey::Name);
        assert_eq!(
            sd300_engine_set_process_sort(ptr::null_mut(), 0),
            STATUS_INVALID_ARGUMENT
        );
    }

    #[test]
    fn companion_requests_are_explicit_bounded_and_never_infer_consent() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        assert_eq!(engine.shared.companion_request.load(Ordering::Acquire), 0);
        assert_eq!(
            sd300_engine_request_companion(handle, 1, 1),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_companion(handle, 99, 0),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_companion(handle, 5, 1),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(sd300_engine_request_companion(handle, 3, 0), STATUS_OK);
        assert_eq!(engine.shared.companion_request.load(Ordering::Acquire), 3);
        assert_eq!(
            sd300_engine_request_companion(handle, 4, 1),
            STATUS_ALREADY_RUNNING
        );
        assert_eq!(sd300_engine_request_companion(handle, 0, 0), STATUS_OK);
        assert!(engine.shared.companion_cancel.load(Ordering::Acquire));
    }

    #[test]
    fn analyzer_is_private_idle_and_bounded_until_a_location_is_selected() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let mut buf = [0; 2048];
        let mut len = 0;
        for (code, text, status) in [
            (1, "", STATUS_OK),
            (29, "", STATUS_INVALID_ARGUMENT),
            (29, "/untrusted/path", STATUS_INVALID_ARGUMENT),
            (29, "18446744073709551615", STATUS_OK),
            (38, "", STATUS_INVALID_ARGUMENT),
            (9, "/untrusted/path", STATUS_INVALID_ARGUMENT),
            (13, "filter", STATUS_OK),
            (9, "", STATUS_OK),
            (14, "", STATUS_OK),
        ] {
            assert_eq!(
                sd300_engine_analyze_space(
                    handle,
                    code,
                    text.as_ptr(),
                    text.len(),
                    buf.as_mut_ptr(),
                    buf.len(),
                    &mut len
                ),
                status
            );
        }
        assert_eq!(buf[len - 1], 0);
        let view: serde_json::Value = serde_json::from_slice(&buf[..len - 1]).unwrap();
        assert_eq!(view["running"], false);
        assert_eq!(view["can_scan"], false);
        assert_eq!(view["filter"], "filter");
        assert_eq!(
            sd300_engine_analyze_space(handle, 14, ptr::null(), 0, ptr::null_mut(), 0, &mut len),
            STATUS_BUFFER_TOO_SMALL
        );
        assert_eq!(
            sd300_engine_analyze_space(
                handle,
                0,
                ptr::null(),
                0,
                buf.as_mut_ptr(),
                buf.len(),
                &mut len
            ),
            STATUS_OK
        );
        assert_eq!(engine.shared.analyzer.lock().unwrap().filter(), "");
        assert!(!engine.shared.analyzer.lock().unwrap().busy());
    }

    #[test]
    fn storage_probe_requests_are_bounded_and_cannot_smuggle_an_operation() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 3, ptr::null(), 0),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 1, ptr::null(), 1),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 1, ptr::null(), 129),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 2, b"x".as_ptr(), 1),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 1, b"bad\n".as_ptr(), 4),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 1, b"/dev/sda".as_ptr(), 8),
            STATUS_OK
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 2, ptr::null(), 0),
            STATUS_ALREADY_RUNNING
        );
        assert_eq!(
            sd300_engine_request_storage_probe(handle, 0, ptr::null(), 0),
            STATUS_OK
        );
        assert!(engine.shared.storage_cancel.load(Ordering::Acquire));
        assert!(!engine.shared.running.load(Ordering::Acquire));
    }

    #[test]
    fn export_status_is_caller_owned_and_requests_fail_closed() {
        let engine = Engine::new();
        let handle = (&engine as *const Engine).cast_mut().cast::<c_void>();
        let mut required = 0;
        assert_eq!(
            sd300_engine_read_export_status(handle, ptr::null_mut(), 0, &mut required),
            STATUS_BUFFER_TOO_SMALL
        );
        let mut buffer = vec![0; required];
        assert_eq!(
            sd300_engine_read_export_status(
                handle,
                buffer.as_mut_ptr(),
                buffer.len(),
                &mut required
            ),
            STATUS_OK
        );
        let status: serde_json::Value =
            serde_json::from_slice(&buffer[..required - 1]).expect("valid export status");
        assert_eq!(status["state"], "idle");
        assert_eq!(
            sd300_engine_request_export(handle, u32::MAX),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(sd300_engine_request_export(handle, 1), STATUS_NOT_RUNNING);
    }
}
