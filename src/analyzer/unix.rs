use super::*;
#[cfg(target_os = "macos")]
use std::path::Path;
use std::{
    ffi::{CStr, CString, OsStr},
    os::unix::{
        ffi::OsStrExt,
        io::{AsRawFd, FromRawFd, IntoRawFd, OwnedFd},
    },
};

#[cfg(target_os = "macos")]
pub(super) fn volumes(_network: bool) -> io::Result<Vec<Volume>> {
    unsafe extern "C" {
        fn setiopolicy_np(kind: i32, scope: i32, policy: i32) -> i32;
    }
    // IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, process scope, OFF.
    if unsafe { setiopolicy_np(3, 0, 1) } != 0 {
        return Err(io::Error::last_os_error());
    }
    let mut mounts = vec![unsafe { std::mem::zeroed::<libc::statfs>() }; 1024];
    let count = unsafe {
        libc::getfsstat(
            mounts.as_mut_ptr(),
            std::mem::size_of_val(&mounts[..]) as i32,
            libc::MNT_NOWAIT,
        )
    };
    if count < 0 || count as usize >= mounts.len() {
        return Err(io::Error::other("Mount inventory incomplete"));
    }
    let mut out = Vec::new();
    for m in &mounts[..count as usize] {
        let path = PathBuf::from(OsStr::from_bytes(
            unsafe { CStr::from_ptr(m.f_mntonname.as_ptr()) }.to_bytes(),
        ));
        let net = m.f_flags & libc::MNT_LOCAL as u32 == 0;
        let kind = unsafe { CStr::from_ptr(m.f_fstypename.as_ptr()) }.to_bytes();
        let local_mount = path.strip_prefix("/").is_ok_and(|relative| {
            relative.starts_with("Volumes")
                || relative.starts_with("Users")
                || relative.starts_with("mnt")
        });
        let offer = !matches!(kind, b"devfs" | b"autofs" | b"fdesc" | b"procfs")
            && (path == Path::new("/")
                || path == Path::new("/System/Volumes/Data")
                || !path.starts_with("/System") && (net || local_mount));
        out.push(volume(path, (m.f_fsid, m.f_mntfromname), net, offer));
    }
    Ok(out)
}

#[cfg(target_os = "linux")]
pub(super) fn volumes(_network: bool) -> io::Result<Vec<Volume>> {
    let mut text = String::new();
    std::fs::File::open("/proc/self/mountinfo")?
        .take(4 * 1024 * 1024)
        .read_to_string(&mut text)?;
    if !text.ends_with('\n') {
        return Err(io::ErrorKind::InvalidData.into());
    }
    text.lines()
        .map(|line| parse_mount(line).ok_or(io::ErrorKind::InvalidData.into()))
        .collect()
}

#[cfg(target_os = "linux")]
fn parse_mount(line: &str) -> Option<Volume> {
    let (a, b) = line.split_once(" - ")?;
    let mut fields = a.split_whitespace();
    let id = fields.next()?;
    let path = PathBuf::from(
        fields
            .nth(3)?
            .replace("\\040", " ")
            .replace("\\011", "\t")
            .replace("\\012", "\n")
            .replace("\\134", "\\"),
    );
    let mut fields = b.split_whitespace();
    let kind = fields.next()?;
    let source = fields.next()?;
    let network = matches!(
        kind,
        "nfs"
            | "nfs4"
            | "smb3"
            | "cifs"
            | "smbfs"
            | "ceph"
            | "9p"
            | "afs"
            | "davfs"
            | "fuse.sshfs"
            | "fuse.davfs"
            | "fuse.glusterfs"
    );
    // Unknown FUSE mounts may fetch cloud files on metadata access.
    let local = matches!(
        kind,
        "ext2"
            | "ext3"
            | "ext4"
            | "xfs"
            | "btrfs"
            | "vfat"
            | "exfat"
            | "ntfs"
            | "ntfs3"
            | "fuseblk"
            | "zfs"
            | "f2fs"
            | "hfsplus"
            | "iso9660"
            | "udf"
            | "overlay"
            | "bcachefs"
    );
    Some(volume(path, (id, kind, source), network, local || network))
}

fn open(parent: i32, name: &CStr) -> io::Result<OwnedFd> {
    let fd = unsafe {
        libc::openat(
            parent,
            name.as_ptr(),
            libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC,
        )
    };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { OwnedFd::from_raw_fd(fd) })
}
fn info(parent: i32, name: &CStr) -> io::Result<libc::stat> {
    let mut st = unsafe { std::mem::zeroed() };
    if unsafe { libc::fstatat(parent, name.as_ptr(), &mut st, libc::AT_SYMLINK_NOFOLLOW) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(st)
}
fn placeholder(st: &libc::stat) -> bool {
    #[cfg(target_os = "macos")]
    {
        st.st_flags & (0x40000000 | 0x00800000) != 0
    } // dataless or firmlink
    #[cfg(not(target_os = "macos"))]
    {
        let _ = st;
        false
    }
}
pub(super) fn walk(loc: &Location, scan: &mut Scan<'_>) -> io::Result<()> {
    let mut path = loc.root.clone();
    let mut fd = open(libc::AT_FDCWD, &CString::new(path.as_os_str().as_bytes())?)?;
    let root = info(fd.as_raw_fd(), c".")?;
    if placeholder(&root) {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    for part in loc.relative.iter() {
        path.push(part);
        if scan.boundaries.contains(&path) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        let name = CString::new(part.as_bytes())?;
        let st = info(fd.as_raw_fd(), &name)?;
        if st.st_dev != root.st_dev || placeholder(&st) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        fd = open(fd.as_raw_fd(), &name)?;
    }
    #[cfg(target_os = "macos")]
    let capacity = {
        let mut stats = unsafe { std::mem::zeroed::<libc::statfs>() };
        (unsafe { libc::fstatfs(fd.as_raw_fd(), &mut stats) } == 0).then_some((
            stats.f_blocks,
            stats.f_bavail,
            u64::from(stats.f_bsize),
        ))
    };
    #[cfg(target_os = "linux")]
    let capacity = {
        let mut stats = unsafe { std::mem::zeroed::<libc::statvfs>() };
        (unsafe { libc::fstatvfs(fd.as_raw_fd(), &mut stats) } == 0).then_some((
            stats.f_blocks,
            stats.f_bavail,
            stats.f_frsize,
        ))
    };
    scan.frame.capacity = capacity.and_then(|(blocks, available, unit)| {
        super::super::Capacity::new(blocks.checked_mul(unit)?, available.checked_mul(unit)?)
    });
    #[cfg(target_os = "macos")]
    if !scan.network {
        if let Some(capacity) = crate::collectors::disk::local_capacity(&loc.root)
            .and_then(|(total, free)| super::super::Capacity::new(total, free))
        {
            scan.frame.capacity = Some(capacity);
        }
    }
    visit(fd, root.st_dev, &mut path, 0, scan)
}

struct Dir(*mut libc::DIR);
impl Drop for Dir {
    fn drop(&mut self) {
        unsafe {
            libc::closedir(self.0);
        }
    }
}

fn visit(
    fd: OwnedFd,
    device: libc::dev_t,
    path: &mut PathBuf,
    depth: usize,
    s: &mut Scan<'_>,
) -> io::Result<()> {
    let raw = fd.as_raw_fd();
    if info(raw, c".")?.st_dev != device {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    let stream = unsafe { libc::fdopendir(raw) };
    if stream.is_null() {
        return Err(io::Error::last_os_error());
    }
    let _ = fd.into_raw_fd(); // closedir now owns the file descriptor
    let dir = Dir(stream);
    loop {
        nix::errno::Errno::clear();
        let entry = unsafe { libc::readdir(dir.0) };
        if entry.is_null() {
            if nix::errno::Errno::last_raw() != 0 {
                return Err(io::Error::last_os_error());
            }
            break;
        }
        // Valid until the next read on this directory.
        let name = unsafe { CStr::from_ptr((*entry).d_name.as_ptr()) };
        if name == c"." || name == c".." {
            continue;
        }
        s.tick()?;
        let part = OsStr::from_bytes(name.to_bytes());
        path.push(part);
        if s.boundaries.contains(path) {
            s.skip().mount += 1;
            path.pop();
            continue;
        }
        let Ok(st) = info(raw, name) else {
            s.skip().errors += 1;
            path.pop();
            continue;
        };
        if st.st_dev != device {
            s.skip().mount += 1;
        } else if placeholder(&st) {
            s.skip().cloud += 1;
        } else {
            match st.st_mode & libc::S_IFMT {
                libc::S_IFDIR => {
                    s.entry(part, true, depth);
                    if s.scan {
                        if depth >= MAX_DEPTH {
                            s.skip().limit += 1;
                        } else if open(raw, name)
                            .and_then(|child| visit(child, device, path, depth + 1, s))
                            .is_err()
                        {
                            s.skip().errors += 1;
                        }
                    }
                }
                libc::S_IFREG if s.scan => {
                    if let Ok(len) = u64::try_from(st.st_size) {
                        s.entry(part, false, depth);
                        let blocks = u64::try_from(st.st_blocks)
                            .ok()
                            .and_then(|n| n.checked_mul(512));
                        s.file(
                            len,
                            blocks,
                            // Every visited file has the selected device ID.
                            (st.st_nlink > 1).then_some((0, st.st_ino)),
                        );
                    } else {
                        s.skip().errors += 1;
                    }
                }
                libc::S_IFREG => {}
                libc::S_IFLNK => s.skip().links += 1,
                _ => s.skip().other += 1,
            }
        }
        path.pop();
    }
    Ok(())
}
