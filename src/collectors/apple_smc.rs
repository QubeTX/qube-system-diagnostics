//! Read-only AppleSMC fan telemetry. Keys and encodings vary by model.
//! Keep the user-client connection inside the bounded thermal worker.
use super::thermals::{FanInfo, SensorInfo, SensorKind};
use crate::observation::Observation;
use std::ffi::{c_void, CStr};

const SOURCE: &str = "AppleSMC fan keys (model-specific)";
#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
    fn IOServiceMatching(name: *const i8) -> *const c_void;
    fn IOServiceGetMatchingService(port: u32, matching: *const c_void) -> u32;
    fn IOObjectRelease(object: u32) -> i32;
    fn IOServiceOpen(service: u32, task: u32, kind: u32, connection: *mut u32) -> i32;
    fn IOServiceClose(connection: u32) -> i32;
    fn IOConnectCallStructMethod(
        connection: u32,
        selector: u32,
        input: *const c_void,
        input_size: usize,
        output: *mut c_void,
        output_size: *mut usize,
    ) -> i32;
    static mach_task_self_: u32;
}

struct Connection(u32);
impl Drop for Connection {
    fn drop(&mut self) {
        unsafe {
            IOServiceClose(self.0);
        }
    }
}

impl Connection {
    fn open(service: &CStr) -> Result<Self, Observation> {
        let matching = unsafe { IOServiceMatching(service.as_ptr()) };
        if matching.is_null() {
            return Err(Observation::unavailable(
                SOURCE,
                "AppleSMC matching is unavailable",
            ));
        }
        let service = unsafe { IOServiceGetMatchingService(0, matching) };
        if service == 0 {
            return Err(Observation::unavailable(
                SOURCE,
                "No AppleSMC service was reported",
            ));
        }
        let mut connection = 0;
        let status = unsafe { IOServiceOpen(service, mach_task_self_, 0, &mut connection) };
        unsafe {
            IOObjectRelease(service);
        }
        match status as u32 {
            0 => Ok(Self(connection)),
            0xe00002c1 | 0xe00002e2 => {
                Err(Observation::permission_denied(SOURCE, "Read access denied"))
            }
            code => Err(Observation::error(
                SOURCE,
                format!("IOServiceOpen returned {code:#x}"),
            )),
        }
    }

    fn read_call(&self, key: [u8; 4], command: u8, size: u32) -> Result<[u8; 80], String> {
        // SMCParamStruct v1: key, keyInfo.dataSize, command, result and bytes.
        let mut input = [0u8; 80];
        input[..4].copy_from_slice(&u32::from_be_bytes(key).to_ne_bytes());
        input[28..32].copy_from_slice(&size.to_ne_bytes());
        input[42] = command;
        let mut output = [0u8; 80];
        let mut length = output.len();
        let status = unsafe {
            IOConnectCallStructMethod(
                self.0,
                2,
                input.as_ptr().cast(),
                input.len(),
                output.as_mut_ptr().cast(),
                &mut length,
            )
        };
        if status != 0 || length != output.len() || output[40] != 0 {
            return Err(format!(
                "{} read returned IOKit {status:#x}, {length} bytes, SMC {}",
                String::from_utf8_lossy(&key),
                output[40]
            ));
        }
        Ok(output)
    }

    fn read(&self, key: [u8; 4]) -> Result<([u8; 4], Vec<u8>), String> {
        let info = self.read_call(key, 9, 0)?;
        let size = u32::from_ne_bytes(info[28..32].try_into().unwrap());
        if !(1..=32).contains(&size) {
            return Err("Invalid AppleSMC value size".into());
        }
        let kind = u32::from_ne_bytes(info[32..36].try_into().unwrap()).to_be_bytes();
        let data = self.read_call(key, 5, size)?;
        Ok((kind, data[48..48 + size as usize].to_vec()))
    }
}

fn rpm(kind: [u8; 4], bytes: &[u8]) -> Option<u64> {
    let value = match &kind {
        b"flt " => f32::from_le_bytes(bytes.try_into().ok()?),
        b"fpe2" => u16::from_be_bytes(bytes.try_into().ok()?) as f32 / 4.0,
        _ => return None,
    };
    (value.is_finite() && (0.0..=65535.0).contains(&value)).then(|| value.round() as u64)
}

fn fan_percent(actual: u64, maximum: Option<u64>) -> Option<f64> {
    maximum
        .filter(|max| *max > 0 && actual <= *max)
        .map(|max| 100.0 * actual as f64 / max as f64)
}

// Readable float channels verified on Mac18,1. Keep the firmware key in the
// label; cluster temperature sensors do not correspond one-to-one to cores.
const M6_CPU: &[&[u8; 4]] = &[
    b"Te07", b"Te08", b"Te09", b"Te0c", b"Te0e", b"Te0f", b"Te0g", b"Te0h", b"Te0i", b"Tp05",
    b"Tp07", b"Tp09", b"Tp0A", b"Tp0E", b"Tp0G", b"Tp0I", b"Tp0L", b"Tp0b", b"Tp0d", b"Tp0g",
    b"Tp0j", b"Tp0m", b"Tp0o", b"Tp0r", b"Tp0t", b"Tp0u", b"Tp0w", b"Tp0x", b"Tp0y", b"Tp0z",
];
const M6_GPU: &[&[u8; 4]] = &[
    b"Tg01", b"Tg07", b"Tg08", b"Tg09", b"Tg0a", b"Tg0b", b"Tg0c", b"Tg0d", b"Tg10", b"Tg17",
    b"Tg1a", b"Tg1b", b"Tg1c", b"Tg1d", b"Tg1e", b"Tg1f", b"Tg1g", b"Tg1h",
];

pub fn collect(sensors: &mut Vec<SensorInfo>) -> (Vec<FanInfo>, Observation) {
    let connection = match Connection::open(c"AppleSMC") {
        Ok(connection) => connection,
        Err(status) => return (Vec::new(), status),
    };
    static M6: std::sync::LazyLock<bool> = std::sync::LazyLock::new(|| {
        super::apple_inventory::sysctl_value("hw.model").as_deref() == Some(b"Mac18,1\0")
    });
    if *M6 {
        for (keys, group, kind) in [
            (M6_CPU, "CPU", SensorKind::Cpu),
            (M6_GPU, "GPU", SensorKind::Gpu),
        ] {
            for &key in keys {
                let Ok((ty, bytes)) = connection.read(*key) else {
                    continue;
                };
                let Ok(raw) = <[u8; 4]>::try_from(bytes.as_slice()) else {
                    continue;
                };
                let temperature = f32::from_le_bytes(raw);
                if &ty != b"flt " || temperature == 0.0 {
                    continue;
                }
                let Some(temperature) = super::thermals::mac_temperature(f64::from(temperature))
                else {
                    continue;
                };
                let key = String::from_utf8_lossy(key);
                sensors.push(SensorInfo {
                    device_id: Some(format!("smc:temp:{key}")),
                    label: format!("{group} {key}"),
                    temperature,
                    critical: None,
                    kind,
                    source: "AppleSMC temperature channel (Mac18,1)".into(),
                });
            }
        }
    }
    let count = match connection.read(*b"FNum") {
        Ok((kind, bytes)) if &kind == b"ui8 " && bytes.len() == 1 && bytes[0] <= 10 => bytes[0],
        Ok(_) => {
            return (
                vec![],
                Observation::unavailable(SOURCE, "Unrecognized fan count format"),
            )
        }
        Err(e) => return (vec![], Observation::unavailable(SOURCE, e)),
    };
    if count == 0 {
        return (
            vec![],
            Observation::unsupported(SOURCE, "Firmware reports zero fans"),
        );
    }
    let mut rows = Vec::new();
    let mut missing = Vec::new();
    for i in 0..count {
        let key = [b'F', b'0' + i, b'A', b'c'];
        let value = connection
            .read(key)
            .ok()
            .and_then(|(kind, bytes)| rpm(kind, &bytes));
        if let Some(speed) = value {
            let max_rpm = connection
                .read([b'F', b'0' + i, b'M', b'x'])
                .ok()
                .and_then(|(kind, bytes)| rpm(kind, &bytes))
                .filter(|max| *max > 0);
            rows.push(FanInfo {
                max_rpm,
                speed_percent: fan_percent(speed, max_rpm),
                device_id: Some(format!("smc:fan:{i}")),
                label: format!("Fan {}", i + 1),
                rpm: speed,
                source: SOURCE.into(),
            });
        } else {
            missing.push((i + 1).to_string());
        }
    }
    let status = if missing.is_empty() {
        Observation::available(SOURCE)
    } else {
        Observation::unavailable(
            SOURCE,
            format!("Missing actual RPM for fan {}", missing.join(", ")),
        )
    };
    (rows, status)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reject_mac_firmware_sentinels_before_reporting_or_aggregation() {
        use crate::collectors::thermals::mac_temperature;
        for value in [-9202.9, f64::NAN, f64::INFINITY, 65535.0] {
            assert_eq!(mac_temperature(value), None);
        }
        for value in [-10.0, 0.0, 51.1, 112.0] {
            assert_eq!(mac_temperature(value), Some(value));
        }
    }

    #[test]
    fn percent_of_reported_maximum() {
        assert_eq!(fan_percent(0, Some(8250)), Some(0.0));
        assert_eq!(fan_percent(4125, Some(8250)), Some(50.0));
        assert_eq!(fan_percent(8250, Some(8250)), Some(100.0));
        assert_eq!(fan_percent(8300, Some(8250)), None);
        assert_eq!(fan_percent(0, Some(0)), None);
        assert_eq!(fan_percent(3000, None), None);
    }
    #[test]
    fn fan_units_and_invalid_samples() {
        assert_eq!(rpm(*b"flt ", &2974.0f32.to_le_bytes()), Some(2974));
        assert_eq!(rpm(*b"fpe2", &11996u16.to_be_bytes()), Some(2999));
        assert_eq!(rpm(*b"flt ", &0f32.to_le_bytes()), Some(0));
        assert_eq!(rpm(*b"flt ", &f32::NAN.to_le_bytes()), None);
        assert_eq!(rpm(*b"flt ", &[0; 2]), None);
        assert_eq!(rpm(*b"ui32", &[0; 4]), None);
    }
}
