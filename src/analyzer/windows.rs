use super::*;
use std::path::Path;
use std::{
    fs::{self, OpenOptions},
    os::windows::{
        ffi::OsStrExt,
        fs::{MetadataExt, OpenOptionsExt},
        io::AsRawHandle,
    },
    ptr,
};
use winapi::um::{
    fileapi::{
        GetDriveTypeW, GetFileInformationByHandle, GetLogicalDrives, GetVolumeInformationW,
        BY_HANDLE_FILE_INFORMATION, FILE_STANDARD_INFO,
    },
    minwinbase::FileStandardInfo,
    winbase::{
        GetFileInformationByHandleEx, FILE_FLAG_BACKUP_SEMANTICS, FILE_FLAG_OPEN_REPARSE_POINT,
    },
};

#[repr(C)]
struct Resource {
    scope: u32,
    kind: u32,
    display: u32,
    usage: u32,
    local: *const u16,
    remote: *const u16,
    comment: *const u16,
    provider: *const u16,
}
#[link(name = "mpr")]
unsafe extern "system" {
    fn WNetOpenEnumW(
        scope: u32,
        kind: u32,
        usage: u32,
        resource: *const Resource,
        handle: *mut *mut std::ffi::c_void,
    ) -> u32;
    fn WNetEnumResourceW(
        handle: *mut std::ffi::c_void,
        count: *mut u32,
        buffer: *mut std::ffi::c_void,
        size: *mut u32,
    ) -> u32;
    fn WNetCloseEnum(handle: *mut std::ffi::c_void) -> u32;
}
fn wide(path: &Path) -> Vec<u16> {
    path.as_os_str().encode_wide().chain([0]).collect()
}
fn serial(path: &Path) -> io::Result<u32> {
    let mut id = 0;
    if unsafe {
        GetVolumeInformationW(
            wide(path).as_ptr(),
            ptr::null_mut(),
            0,
            &mut id,
            ptr::null_mut(),
            ptr::null_mut(),
            ptr::null_mut(),
            0,
        )
    } == 0
    {
        return Err(io::Error::last_os_error());
    }
    Ok(id)
}

pub(super) fn volumes(network: bool) -> io::Result<Vec<Volume>> {
    let mut result = Vec::new();
    if !network {
        let drives = unsafe { GetLogicalDrives() };
        for n in 0..26 {
            if drives & (1 << n) == 0 {
                continue;
            }
            let path = PathBuf::from(format!("{}:\\", char::from(b'A' + n)));
            if matches!(
                unsafe { GetDriveTypeW(wide(&path).as_ptr()) },
                2 | 3 | 5 | 6
            ) {
                if let Ok(id) = serial(&path) {
                    result.push(volume(path, id, false, true));
                }
            }
        }
        return Ok(result);
    }
    // RESOURCE_CONNECTED and RESOURCETYPE_DISK only. No global enumeration,
    // connection attempts or credential prompts. Include deviceless UNC shares.
    let mut handle = ptr::null_mut();
    let rc = unsafe { WNetOpenEnumW(1, 1, 0, ptr::null(), &mut handle) };
    if rc == 0 {
        let mut buf = vec![0usize; 4096];
        loop {
            let mut size = std::mem::size_of_val(&buf[..]) as u32;
            let mut count = u32::MAX;
            let rc = unsafe {
                WNetEnumResourceW(handle, &mut count, buf.as_mut_ptr().cast(), &mut size)
            };
            if rc == 259 || count == 0 && rc == 0 {
                break;
            }
            if rc != 0 {
                unsafe { WNetCloseEnum(handle) };
                return Err(io::Error::from_raw_os_error(rc as i32));
            }
            let string = |p: *const u16| {
                if p.is_null() {
                    return None;
                }
                let end = buf.as_ptr() as usize + std::mem::size_of_val(&buf[..]);
                if (p as usize) < buf.as_ptr() as usize || p as usize >= end {
                    return None;
                }
                let v = unsafe { std::slice::from_raw_parts(p, (end - p as usize) / 2) };
                String::from_utf16(&v[..v.iter().position(|u| *u == 0)?]).ok()
            };
            for i in 0..count as usize {
                let entry = unsafe { &*buf.as_ptr().cast::<Resource>().add(i) };
                let Some(remote) = string(entry.remote) else {
                    continue;
                };
                if !remote.starts_with("\\\\") {
                    continue;
                }
                let path = string(entry.local)
                    .filter(|s| s.ends_with(':'))
                    .unwrap_or_else(|| remote.clone());
                result.push(volume(
                    PathBuf::from(format!("{}\\", path.trim_end_matches('\\'))),
                    remote,
                    true,
                    true,
                ));
            }
        }
        unsafe { WNetCloseEnum(handle) };
    } else if result.is_empty() {
        return Err(io::Error::from_raw_os_error(rc as i32));
    }
    Ok(result)
}

// Reject offline, recall-on-open and recall-on-data-access before a handle
// is opened. Junctions, symlinks and mount points are reparse points.
fn reject(attr: u32, s: &mut Scan<'_>) -> bool {
    if attr & (0x1000 | 0x40000 | 0x400000) != 0 {
        s.skip().cloud += 1;
    } else if attr & 0x400 != 0 {
        s.skip().links += 1;
    } else {
        return false;
    }
    true
}

pub(super) fn walk(loc: &Location, s: &mut Scan<'_>) -> io::Result<()> {
    let mut path = loc.root.clone();
    for part in loc.relative.iter() {
        path.push(part);
        if reject(fs::symlink_metadata(&path)?.file_attributes(), s) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
    }
    let (mut total, mut free) = (0u64, 0u64);
    if unsafe {
        winapi::um::fileapi::GetDiskFreeSpaceExW(
            wide(&path).as_ptr(),
            ptr::from_mut(&mut free).cast(),
            ptr::from_mut(&mut total).cast(),
            ptr::null_mut(),
        )
    } != 0
    {
        s.frame.capacity = super::super::Capacity::new(total, free);
    }
    visit(&path, 0, s)
}
fn visit(path: &Path, depth: usize, s: &mut Scan<'_>) -> io::Result<()> {
    let dir = fs::read_dir(path)?;
    for result in dir {
        s.tick()?;
        let Ok(entry) = result else {
            s.skip().errors += 1;
            continue;
        };
        let Ok(m) = entry.metadata() else {
            s.skip().errors += 1;
            continue;
        };
        if reject(m.file_attributes(), s) {
            continue;
        }
        if m.is_dir() {
            s.entry(&entry.file_name(), true, depth);
            if s.scan {
                if depth >= MAX_DEPTH {
                    s.skip().limit += 1;
                } else if visit(&entry.path(), depth + 1, s).is_err() {
                    s.skip().errors += 1;
                }
            }
        } else if s.scan && m.is_file() {
            let Ok(file) = OpenOptions::new()
                .access_mode(0)
                .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS)
                .open(entry.path())
            else {
                s.skip().errors += 1;
                continue;
            };
            let h = file.as_raw_handle().cast();
            let mut data: BY_HANDLE_FILE_INFORMATION = unsafe { std::mem::zeroed() };
            if unsafe { GetFileInformationByHandle(h, &mut data) } == 0 {
                s.skip().errors += 1;
                continue;
            }
            if reject(data.dwFileAttributes, s) {
                continue;
            }
            let id = (u64::from(data.nFileIndexHigh) << 32) | u64::from(data.nFileIndexLow);
            if data.nNumberOfLinks > 1 && id == 0 {
                s.skip().errors += 1;
                continue;
            }
            let mut standard: FILE_STANDARD_INFO = unsafe { std::mem::zeroed() };
            let allocated = if unsafe {
                GetFileInformationByHandleEx(
                    h,
                    FileStandardInfo,
                    ptr::from_mut(&mut standard).cast(),
                    std::mem::size_of_val(&standard) as u32,
                )
            } != 0
            {
                u64::try_from(unsafe { *standard.AllocationSize.QuadPart() }).ok()
            } else {
                None
            };
            s.entry(&entry.file_name(), false, depth);
            s.file(
                (u64::from(data.nFileSizeHigh) << 32) | u64::from(data.nFileSizeLow),
                allocated,
                (data.nNumberOfLinks > 1).then_some((data.dwVolumeSerialNumber.into(), id)),
            );
        }
    }
    Ok(())
}
