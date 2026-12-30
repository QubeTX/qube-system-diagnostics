use serde::Serialize;
use sysinfo::System;

use crate::observation::Observation;

#[derive(Debug, Clone, Default, Serialize, serde::Deserialize)]
pub struct MemoryData {
    pub used_bytes: u64,
    pub total_bytes: u64,
    pub available_bytes: u64,
    pub swap_used_bytes: u64,
    pub swap_total_bytes: u64,
    pub pressure: Option<String>,
    pub pressure_status: Observation,
    pub swap_status: Observation,
    pub modules: Vec<MemoryModule>,
    pub module_status: Observation,
}

#[derive(Debug, Clone, Serialize, serde::Deserialize)]
pub struct MemoryModule {
    pub capacity_bytes: u64,
    pub configured_speed_mt_s: Option<u32>,
    pub rated_speed_mt_s: Option<u32>,
    pub manufacturer: Option<String>,
    pub part_number: Option<String>,
    pub locator: Option<String>,
    pub memory_type: Option<String>,
}

impl MemoryData {
    pub fn usage_percent(&self) -> f64 {
        if self.total_bytes == 0 {
            return 0.0;
        }
        (self.used_bytes as f64 / self.total_bytes as f64) * 100.0
    }

    pub fn swap_percent(&self) -> f64 {
        if self.swap_total_bytes == 0 {
            return 0.0;
        }
        (self.swap_used_bytes as f64 / self.swap_total_bytes as f64) * 100.0
    }
}

pub fn collect(sys: &System) -> MemoryData {
    let mut data = MemoryData::default();
    refresh_usage(&mut data, sys);
    data
}

/// Refresh only the volatile capacity counters while preserving the slower
/// physical-module inventory and its observation state. GUI collection
/// profiles use this to keep their persistent summary live without cloning or
/// reallocating the hardware projection every second.
pub fn refresh_usage(data: &mut MemoryData, sys: &System) {
    data.used_bytes = sys.used_memory();
    data.total_bytes = sys.total_memory();
    data.available_bytes = sys.available_memory();
    (data.pressure, data.pressure_status) = pressure();
    #[cfg(not(windows))]
    {
        data.swap_used_bytes = sys.used_swap();
        data.swap_total_bytes = sys.total_swap();
        data.swap_status = Observation::available("sysinfo OS swap counters");
    }
    #[cfg(windows)]
    {
        let pages = pagefile_bytes();
        (data.swap_used_bytes, data.swap_total_bytes) = pages.unwrap_or_default();
        data.swap_status = if pages.is_some() {
            Observation::available("K32EnumPageFilesW")
        } else {
            Observation::unavailable("K32EnumPageFilesW", "Page file enumeration failed")
        };
    }
}

fn pressure() -> (Option<String>, Observation) {
    #[cfg(target_os = "macos")]
    let (source, value) = {
        let key = "kern.memorystatus_vm_pressure_level";
        let level = super::apple_inventory::sysctl_value(key)
            .and_then(|b| b.try_into().ok())
            .map(u32::from_ne_bytes);
        (
            key,
            match level {
                Some(1) => Some("Normal".into()),
                Some(2) => Some("Warning".into()),
                Some(4) => Some("Critical".into()),
                _ => None,
            },
        )
    };
    #[cfg(target_os = "linux")]
    let (source, value) = {
        let path = "/proc/pressure/memory";
        (
            path,
            std::fs::read_to_string(path)
                .ok()
                .as_deref()
                .and_then(parse_psi),
        )
    };
    #[cfg(any(target_os = "macos", target_os = "linux"))]
    match value {
        Some(value) => (Some(value), Observation::available(source)),
        None => (
            None,
            Observation::unavailable(source, "No valid pressure reading"),
        ),
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    (
        None,
        Observation::unsupported("platform", "No OS memory pressure reader"),
    )
}

#[cfg(any(test, target_os = "linux"))]
fn parse_psi(text: &str) -> Option<String> {
    let avg = |kind: &str| {
        let mut fields = text
            .lines()
            .find(|l| l.starts_with(kind))?
            .split_whitespace();
        let n = fields
            .find_map(|s| s.strip_prefix("avg10="))?
            .parse::<f64>()
            .ok()?;
        (0.0..=100.0).contains(&n).then_some(n)
    };
    let some = avg("some ")?;
    let full = avg("full ")?;
    (full <= some).then(|| format!("10s stalls · some {some:.2}% / all {full:.2}%"))
}

#[cfg(test)]
#[test]
fn pressure_needs_a_consistent_pair_of_stall_fractions() {
    assert_eq!(
        parse_psi("some avg10=2.60 avg60=0.0\nfull avg10=0.10").unwrap(),
        "10s stalls · some 2.60% / all 0.10%"
    );
    for bad in [
        "",
        "some avg10=2",
        "some avg10=NaN\nfull avg10=0",
        "some avg10=1\nfull avg10=2",
    ] {
        assert!(parse_psi(bad).is_none());
    }
}

#[cfg(windows)]
fn pagefile_bytes() -> Option<(u64, u64)> {
    use winapi::um::{
        psapi::{K32EnumPageFilesW, PENUM_PAGE_FILE_INFORMATION},
        sysinfoapi::{GetSystemInfo, SYSTEM_INFO},
    };
    type Pages = Option<(u64, u64)>;
    unsafe extern "system" fn sum(
        context: winapi::shared::minwindef::LPVOID,
        info: PENUM_PAGE_FILE_INFORMATION,
        _: *const u16,
    ) -> i32 {
        // K32EnumPageFilesW calls us synchronously with a live context.
        let pages = unsafe { &mut *context.cast::<Pages>() };
        *pages = pages.and_then(|(used, total)| {
            let row = unsafe { info.as_ref()? };
            if row.TotalInUse > row.TotalSize {
                return None;
            }
            Some((
                used.checked_add(row.TotalInUse as u64)?,
                total.checked_add(row.TotalSize as u64)?,
            ))
        });
        i32::from(pages.is_some())
    }
    let mut pages: Pages = Some((0, 0));
    let mut info: SYSTEM_INFO = unsafe { std::mem::zeroed() };
    unsafe {
        GetSystemInfo(&mut info);
        if K32EnumPageFilesW(Some(sum), std::ptr::from_mut(&mut pages).cast()) == 0
            || info.dwPageSize == 0
        {
            return None;
        }
    }
    let size = u64::from(info.dwPageSize);
    let (used, total) = pages?;
    Some((used.checked_mul(size)?, total.checked_mul(size)?))
}

pub fn refresh_hardware(data: &mut MemoryData) {
    #[cfg(windows)]
    {
        let (modules, status) = collect_windows_modules();
        data.modules = modules;
        data.module_status = status;
    }

    #[cfg(not(windows))]
    {
        data.module_status = Observation::unsupported(
            "platform",
            "Physical memory module inventory is not implemented on this platform",
        );
    }
}

#[cfg(windows)]
#[derive(serde::Deserialize, Debug)]
#[serde(rename = "Win32_PhysicalMemory")]
#[serde(rename_all = "PascalCase")]
struct WmiPhysicalMemory {
    capacity: Option<u64>,
    configured_clock_speed: Option<u32>,
    speed: Option<u32>,
    manufacturer: Option<String>,
    part_number: Option<String>,
    device_locator: Option<String>,
    #[serde(rename = "SMBIOSMemoryType")]
    smbios_memory_type: Option<u16>,
}

#[cfg(windows)]
fn collect_windows_modules() -> (Vec<MemoryModule>, Observation) {
    use wmi::{COMLibrary, WMIConnection};

    let com = match COMLibrary::new() {
        Ok(com) => com,
        Err(error) => {
            return (
                Vec::new(),
                Observation::error(
                    "Win32_PhysicalMemory",
                    format!("COM initialization failed: {error}"),
                ),
            )
        }
    };
    let connection = match WMIConnection::new(com) {
        Ok(connection) => connection,
        Err(error) => {
            return (
                Vec::new(),
                Observation::error(
                    "Win32_PhysicalMemory",
                    format!("WMI connection failed: {error}"),
                ),
            )
        }
    };
    let rows = match connection.raw_query::<WmiPhysicalMemory>(
        "SELECT Capacity, ConfiguredClockSpeed, Speed, Manufacturer, PartNumber, DeviceLocator, SMBIOSMemoryType FROM Win32_PhysicalMemory",
    ) {
        Ok(rows) => rows,
        Err(error) => {
            return (
                Vec::new(),
                Observation::error("Win32_PhysicalMemory", format!("WMI query failed: {error}")),
            )
        }
    };

    let modules = rows
        .into_iter()
        .filter_map(|row| {
            let capacity_bytes = row.capacity?;
            Some(MemoryModule {
                capacity_bytes,
                configured_speed_mt_s: row.configured_clock_speed,
                rated_speed_mt_s: row.speed,
                manufacturer: clean_wmi_string(row.manufacturer),
                part_number: clean_wmi_string(row.part_number),
                locator: clean_wmi_string(row.device_locator),
                memory_type: row.smbios_memory_type.map(smbios_memory_type),
            })
        })
        .collect::<Vec<_>>();

    let status = if modules.is_empty() {
        Observation::unavailable(
            "Win32_PhysicalMemory",
            "The provider returned no populated memory modules",
        )
    } else {
        Observation::available("Win32_PhysicalMemory")
    };
    (modules, status)
}

#[cfg(windows)]
fn clean_wmi_string(value: Option<String>) -> Option<String> {
    value.and_then(|value| {
        let trimmed = value.trim().to_string();
        (!trimmed.is_empty()).then_some(trimmed)
    })
}

#[cfg(windows)]
fn smbios_memory_type(value: u16) -> String {
    match value {
        20 => "DDR".into(),
        21 => "DDR2".into(),
        24 => "DDR3".into(),
        26 => "DDR4".into(),
        34 => "DDR5".into(),
        _ => format!("SMBIOS {value}"),
    }
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn deserializes_exact_smbios_memory_type_property() {
        let row: WmiPhysicalMemory =
            serde_json::from_value(serde_json::json!({ "SMBIOSMemoryType": 34 })).unwrap();

        assert_eq!(row.smbios_memory_type, Some(34));
    }
}
