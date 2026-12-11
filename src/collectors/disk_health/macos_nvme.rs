use super::{empty_drive, DiskHealthStatus, DriveHealth, MediaType};
use crate::collectors::{macos::valid_disk_id, thermals::mac_temperature};
use std::ffi::{CStr, CString};

pub(super) const SOURCE: &str = "IOKit NVMe SMART health log";

#[derive(Clone, Copy)]
#[repr(C)]
struct RawDrive {
    bsd: [u8; 64],
    model: [u8; 256],
    kelvin: u16,
    critical_warning: u8,
}

impl RawDrive {
    const EMPTY: Self = Self {
        bsd: [0; 64],
        model: [0; 256],
        kelvin: 0,
        critical_warning: 0,
    };

    fn drive(&self) -> Option<DriveHealth> {
        let id = CStr::from_bytes_until_nul(&self.bsd).ok()?.to_str().ok()?;
        let model = CStr::from_bytes_until_nul(&self.model)
            .ok()?
            .to_str()
            .ok()?
            .trim();
        if !valid_disk_id(id) || model.is_empty() {
            return None;
        }
        let mut drive = empty_drive(format!("/dev/{id}"), model.into(), MediaType::NVMe);
        drive.health_source = SOURCE.into();
        drive.health_status = if self.critical_warning == 0 {
            DiskHealthStatus::Healthy
        } else {
            DiskHealthStatus::Critical
        };
        drive.temperature_celsius = mac_temperature(f64::from(self.kelvin) - 273.15);
        Some(drive)
    }
}

unsafe extern "C" {
    fn sd_macos_nvme_inventory(rows: *mut RawDrive, capacity: usize) -> i32;
    fn sd_macos_nvme_named_disk(name: *const std::ffi::c_char, out: *mut RawDrive) -> bool;
}

pub(super) fn inventory() -> Option<Vec<DriveHealth>> {
    let mut rows = [RawDrive::EMPTY; 64];
    // The native provider accepts caller-owned rows and rejects incomplete inventories.
    let count = unsafe { sd_macos_nvme_inventory(rows.as_mut_ptr(), rows.len()) };
    let drives: Vec<_> = rows
        .get(..usize::try_from(count).ok()?)?
        .iter()
        .map(RawDrive::drive)
        .collect::<Option<_>>()?;
    (!drives.is_empty()).then_some(drives)
}

pub(super) fn named(id: &str) -> Option<DriveHealth> {
    if !valid_disk_id(id) {
        return None;
    }
    let name = CString::new(id).ok()?;
    let mut row = RawDrive::EMPTY;
    // The native call verifies the whole disk and returns after releasing its IOKit objects.
    if unsafe { sd_macos_nvme_named_disk(name.as_ptr(), &mut row) } {
        row.drive()
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires a Mac with readable native NVMe storage"]
    fn native_whole_drives_match_diskutil_on_this_mac() {
        let mut native = inventory().expect("native inventory unavailable");
        native.sort_by(|a, b| a.device_id.cmp(&b.device_id));
        let list = crate::collectors::macos::command_plist(
            "/usr/sbin/diskutil",
            &["list", "-plist", "physical"],
        )
        .unwrap();
        let mut expected = crate::collectors::macos::physical_disks(&list);
        expected.sort();
        assert_eq!(native.len(), expected.len());
        for (drive, bsd) in native.iter().zip(expected) {
            assert_eq!(drive.device_id, format!("/dev/{bsd}"));
            let direct = named(&bsd).expect("existing whole disk must also match by BSD name");
            assert_eq!(drive.model, direct.model);
            assert_eq!(drive.health_status, direct.health_status);
            let info = crate::collectors::macos::command_plist(
                "/usr/sbin/diskutil",
                &["info", "-plist", &bsd],
            )
            .unwrap();
            let reference = super::super::parse_diskutil_info(&bsd, &info).unwrap();
            assert_eq!(drive.model, reference.model);
            if reference.health_status != DiskHealthStatus::Unknown {
                assert_eq!(drive.health_status, reference.health_status);
            }
        }
        let mut buffer = RawDrive::EMPTY;
        assert_eq!(unsafe { sd_macos_nvme_inventory(&mut buffer, 0) }, -1);
        assert!(named("disk0s1").is_none());
    }

    #[test]
    fn preserves_supported_readings_and_rejects_sentinels_and_partitions() {
        let mut row = RawDrive::EMPTY;
        row.bsd[..5].copy_from_slice(b"disk3");
        row.model[..4].copy_from_slice(b"Test");
        row.kelvin = 306;
        let drive = row.drive().unwrap();
        assert_eq!(drive.device_id, "/dev/disk3");
        assert!((drive.temperature_celsius.unwrap() - 32.85).abs() < 1e-9);
        assert_eq!(drive.health_status, DiskHealthStatus::Healthy);
        row.critical_warning = 1;
        row.kelvin = 0;
        let drive = row.drive().unwrap();
        assert_eq!(drive.health_status, DiskHealthStatus::Critical);
        assert!(drive.temperature_celsius.is_none());
        row.kelvin = u16::MAX;
        assert!(row.drive().unwrap().temperature_celsius.is_none());
        row.bsd[5..7].copy_from_slice(b"s2");
        assert!(row.drive().is_none());
    }
}
