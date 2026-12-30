use serde::Serialize;
use sysinfo::Disks;

#[derive(Debug, Clone, Default, Serialize, serde::Deserialize)]
pub struct DiskData {
    pub partitions: Vec<PartitionInfo>,
}

#[derive(Debug, Clone, Serialize, serde::Deserialize)]
pub struct PartitionInfo {
    pub name: String,
    pub mount_point: String,
    pub filesystem: String,
    pub total_bytes: u64,
    pub used_bytes: u64,
    pub available_bytes: u64,
    pub is_removable: bool,
    pub disk_type: DiskType,
}

#[derive(Debug, Clone, PartialEq, Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiskType {
    Ssd,
    Hdd,
    Unknown,
}

impl std::fmt::Display for DiskType {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            DiskType::Ssd => write!(f, "SSD"),
            DiskType::Hdd => write!(f, "HDD"),
            DiskType::Unknown => write!(f, "Unknown"),
        }
    }
}

impl PartitionInfo {
    pub fn usage_percent(&self) -> f64 {
        if self.total_bytes == 0 {
            return 0.0;
        }
        (self.used_bytes as f64 / self.total_bytes as f64) * 100.0
    }
}

/// Use the same purgeable-space policy as Disk, without requesting I/O or
/// hardware properties, in the isolated analyzer worker.
#[cfg(target_os = "macos")]
pub(crate) fn local_capacity(mount: &std::path::Path) -> Option<(u64, u64)> {
    let _pool = super::apple_inventory::Pool::new();
    let mut disks = Disks::new();
    disks.refresh_specifics(true, sysinfo::DiskRefreshKind::nothing());
    let disk = disks
        .list_mut()
        .iter_mut()
        .find(|disk| disk.mount_point() == mount)?;
    disk.refresh_specifics(sysinfo::DiskRefreshKind::nothing().with_storage())
        .then(|| (disk.total_space(), disk.available_space()))
}

pub fn collect(disks: &mut Disks) -> DiskData {
    // Physical I/O has its own one-second sampler. Capacity views do not use
    // sysinfo's I/O counters; querying them here repeats costly IOKit discovery.
    #[cfg(target_os = "macos")]
    {
        // macOS also lists hidden APFS mounts. Query their inexpensive volume
        // attributes first, then request purgeable capacity only for local,
        // browsable volumes accepted by the same sysinfo discovery rules.
        // Fresh volume URLs prevent resource values from surviving a remount.
        let _pool = super::apple_inventory::Pool::new();
        let mut visible = Disks::new();
        visible.refresh_specifics(true, sysinfo::DiskRefreshKind::nothing().with_kind());
        let storage = sysinfo::DiskRefreshKind::nothing().with_storage();
        if visible
            .list_mut()
            .iter_mut()
            .all(|disk| disk.refresh_specifics(storage) && disk.total_space() > 0)
        {
            *disks = visible;
        } else {
            disks.refresh_specifics(true, storage.with_kind());
        }
    }
    #[cfg(not(target_os = "macos"))]
    disks.refresh_specifics(
        true,
        sysinfo::DiskRefreshKind::nothing()
            .with_kind()
            .with_storage(),
    );

    let partitions = disks
        .iter()
        .map(|d| {
            let total = d.total_space();
            let available = d.available_space();
            let used = total.saturating_sub(available);

            let disk_type = match d.kind() {
                sysinfo::DiskKind::SSD => DiskType::Ssd,
                sysinfo::DiskKind::HDD => DiskType::Hdd,
                _ => DiskType::Unknown,
            };

            PartitionInfo {
                name: d.name().to_string_lossy().to_string(),
                mount_point: d.mount_point().to_string_lossy().to_string(),
                filesystem: d.file_system().to_string_lossy().to_string(),
                total_bytes: total,
                used_bytes: used,
                available_bytes: available,
                is_removable: d.is_removable(),
                disk_type,
            }
        })
        .collect();

    DiskData { partitions }
}
