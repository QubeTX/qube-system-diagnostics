//! Read-only AppleSMC fan telemetry. Keys and encodings vary by model.
//! Keep the user-client connection inside the bounded thermal worker.
use super::thermals::FanInfo;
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

pub fn fans() -> (Vec<FanInfo>, Observation) {
    let connection = match Connection::open(c"AppleSMC") {
        Ok(c) => c,
        Err(e) => return (vec![], e),
    };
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
            rows.push(FanInfo {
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
    fn fan_units_and_invalid_samples() {
        assert_eq!(rpm(*b"flt ", &2974.0f32.to_le_bytes()), Some(2974));
        assert_eq!(rpm(*b"fpe2", &11996u16.to_be_bytes()), Some(2999));
        assert_eq!(rpm(*b"flt ", &0f32.to_le_bytes()), Some(0));
        assert_eq!(rpm(*b"flt ", &f32::NAN.to_le_bytes()), None);
        assert_eq!(rpm(*b"flt ", &[0; 2]), None);
        assert_eq!(rpm(*b"ui32", &[0; 4]), None);
    }
}
