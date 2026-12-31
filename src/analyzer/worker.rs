//! Private, one-request worker. Only file metadata is read. No paths on the
//! command line or in diagnostics. Parent owns the deadline and cancellation.
use super::{Frame, Item, Location, Request, Size, Skip, MAX_ITEMS};
use std::{
    collections::HashSet,
    io::{self, Read, Write},
    path::PathBuf,
    time::{Duration, Instant},
};

#[cfg(unix)]
#[path = "unix.rs"]
mod platform;
#[cfg(windows)]
#[path = "windows.rs"]
mod platform;

pub(super) fn serve() -> io::Result<()> {
    let req: Request = serde_json::from_reader(io::stdin().lock().take(4096))?;
    let mut out = io::BufWriter::new(io::stdout().lock());
    let mut send = |frame: &Frame| -> io::Result<()> {
        serde_json::to_writer(&mut out, frame)?;
        out.write_all(b"\n")?;
        out.flush()
    };
    run(req, &mut send)
}

struct Volume {
    location: Location,
    network: bool,
    offer: bool,
}

fn volume(path: PathBuf, identity: impl std::hash::Hash, network: bool, offer: bool) -> Volume {
    use std::hash::{DefaultHasher, Hash, Hasher};
    let mut h = DefaultHasher::new();
    identity.hash(&mut h);
    path.hash(&mut h);
    Volume {
        location: Location {
            root: path,
            identity: h.finish(),
            relative: PathBuf::new(),
        },
        network,
        offer,
    }
}

// Resolve Home inside the isolated worker, using the same mount validation
// and no-follow walk as manual navigation. Never promote a home request to a scan.
fn home_location(volumes: &[Volume], path: &std::path::Path) -> Option<Location> {
    if !path.is_absolute() {
        return None;
    }
    let volume = volumes
        .iter()
        .filter(|v| path.starts_with(&v.location.root))
        .max_by_key(|v| v.location.root.components().count())?;
    if volume.network || !volume.offer {
        return None;
    }
    let mut loc = volume.location.clone();
    loc.relative = path.strip_prefix(&loc.root).ok()?.to_owned();
    // The read-only system volume exposes these directories as firmlinks.
    #[cfg(target_os = "macos")]
    if loc.root == std::path::Path::new("/")
        && (loc.relative.starts_with("Users") || loc.relative.starts_with("private"))
    {
        let data = volumes.iter().find(|v| {
            v.offer && !v.network && v.location.root == std::path::Path::new("/System/Volumes/Data")
        })?;
        loc.root = data.location.root.clone();
        loc.identity = data.location.identity;
    }
    Some(loc)
}

fn run(mut req: Request, send: &mut dyn FnMut(&Frame) -> io::Result<()>) -> io::Result<()> {
    let volumes = platform::volumes(req.network)?;
    let mut frame = Frame::default();
    if req.home {
        if req.location.is_some() || req.network || req.scan {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let home = std::env::home_dir()
            .and_then(|path| {
                // macOS temporary homes commonly use the /var or /tmp alias.
                #[cfg(target_os = "macos")]
                let path = if path.starts_with("/var") || path.starts_with("/tmp") {
                    PathBuf::from("/private").join(path.strip_prefix("/").ok()?)
                } else {
                    path
                };
                home_location(&volumes, &path)
            })
            .ok_or(io::ErrorKind::NotFound)?;
        frame.home = Some(home.clone());
        req.location = Some(home);
    }
    let Some(loc) = req.location else {
        for v in volumes
            .into_iter()
            .filter(|v| v.offer && v.network == req.network)
        {
            let Some(name) = v.location.root.to_str() else {
                frame.skip.other += 1;
                continue;
            };
            if frame.items.len() >= MAX_ITEMS || name.len() > 1024 {
                frame.skip.limit += 1;
                continue;
            }
            frame.items.push(Item {
                name: name.into(),
                directory: true,
                mount: Some(v.location.identity),
                ..Default::default()
            });
        }
        frame.done = true;
        return send(&frame);
    };
    // Re-resolve a connected mount on every browse, scan and retry.
    if !volumes.iter().any(|v| {
        v.offer
            && v.network == req.network
            && v.location.root == loc.root
            && v.location.identity == loc.identity
    }) || loc
        .relative
        .components()
        .any(|c| !matches!(c, std::path::Component::Normal(_)))
    {
        return Err(io::ErrorKind::NotFound.into());
    }
    let mut s = Scan {
        frame,
        send,
        last: Instant::now(),
        links: HashSet::new(),
        scan: req.scan,
        #[cfg(unix)]
        boundaries: volumes.into_iter().map(|v| v.location.root).collect(),
        current: None,
        kind: 7,
        network: req.network,
        sent_file: false,
    };
    platform::walk(&loc, &mut s)?;
    s.compact(true);
    s.frame.done = true;
    (s.send)(&s.frame)
}

struct Scan<'a> {
    frame: Frame,
    last: Instant,
    send: &'a mut dyn FnMut(&Frame) -> io::Result<()>,
    links: HashSet<(u64, u64)>,
    #[cfg(unix)]
    boundaries: HashSet<PathBuf>,
    scan: bool,
    current: Option<usize>,
    kind: usize,
    sent_file: bool,
    network: bool,
}

const MAX_DEPTH: usize = 128;
const MAX_LINKS: usize = 131072;

impl Scan<'_> {
    // At the next top-level entry the previous subtree is complete. Keep
    // the largest rows even if they were encountered late. Retain candidates
    // under both size measures until the server's allocation support is known.
    fn compact(&mut self, done: bool) {
        let items = &mut self.frame.items;
        if items.len() <= MAX_ITEMS {
            return;
        }
        let disk = self.frame.total.allocated.is_some();
        let order = |a: &Item, b: &Item| {
            b.size
                .rank(disk)
                .cmp(&a.size.rank(disk))
                .then_with(|| a.name.cmp(&b.name))
        };
        items.select_nth_unstable_by(MAX_ITEMS, order);
        let keep = if !done && disk {
            let tail = &mut items[MAX_ITEMS..];
            if tail.len() > MAX_ITEMS {
                tail.select_nth_unstable_by(MAX_ITEMS, |a, b| {
                    b.size
                        .logical
                        .cmp(&a.size.logical)
                        .then_with(|| a.name.cmp(&b.name))
                });
            }
            MAX_ITEMS * 2
        } else {
            MAX_ITEMS
        };
        self.frame.hidden += items.len().saturating_sub(keep) as u64;
        items.truncate(keep);
    }
    fn tick(&mut self) -> io::Result<()> {
        self.frame.visited += 1;
        if (!self.sent_file && self.frame.files > 0)
            || self.last.elapsed() >= Duration::from_millis(200)
        {
            self.sent_file |= self.frame.files > 0;
            (self.send)(&self.frame)?;
            self.last = Instant::now();
        }
        Ok(())
    }
    fn skip(&mut self) -> &mut Skip {
        &mut self.frame.skip
    }
    fn entry(&mut self, name: &std::ffi::OsStr, directory: bool, depth: usize) {
        if !directory {
            self.kind = super::breakdown::category(name);
        }
        if depth > 0 {
            return;
        }
        self.current = None;
        if self.frame.items.len() >= MAX_ITEMS * 3 {
            self.compact(false);
        }
        let Some(name) = name.to_str() else {
            self.frame.hidden += 1;
            return;
        };
        self.current = Some(self.frame.items.len());
        self.frame.items.push(Item {
            name: name.to_owned(),
            directory,
            ..Default::default()
        });
    }
    fn file(&mut self, logical: u64, allocated: Option<u64>, link: Option<(u64, u64)>) {
        if let Some(key) = link {
            if self.links.len() >= MAX_LINKS {
                self.skip().limit += 1;
                return;
            }
            if !self.links.insert(key) {
                self.skip().duplicate += 1;
                // A direct duplicate has no unique bytes. Omit its row rather
                // than presenting the link as a zero-length file.
                if self.current.is_some_and(|i| !self.frame.items[i].directory) {
                    self.frame.items.pop();
                    self.current = None;
                }
                return;
            }
        }
        // On a share, a zero allocation for nonempty content may be a server
        // with no block accounting. Rank the entire page by length in that case.
        let allocated = allocated.filter(|n| !self.network || *n > 0 || logical == 0);
        let bytes = Size { logical, allocated };
        self.frame.files += 1;
        self.frame.total.add(bytes);
        self.frame.types.add(self.kind, bytes);
        if let Some(i) = self.current {
            self.frame.items[i].size.add(bytes);
            self.frame.items[i].types.add(self.kind, bytes);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture(send: &mut dyn FnMut(&Frame) -> io::Result<()>) -> Scan<'_> {
        Scan {
            frame: Frame::default(),
            send,
            last: Instant::now(),
            links: HashSet::new(),
            scan: true,
            #[cfg(unix)]
            boundaries: HashSet::new(),
            current: None,
            kind: 7,
            sent_file: false,
            network: false,
        }
    }
    #[test]
    fn nested_types_are_aggregated_after_deduplication() {
        let mut send = |_: &Frame| Ok(());
        let mut s = fixture(&mut send);
        s.entry("camera".as_ref(), true, 0);
        s.entry("one.JPEG".as_ref(), false, 3);
        s.file(50, Some(4096), Some((1, 2)));
        s.entry("copy.jpg".as_ref(), false, 3);
        s.file(50, Some(4096), Some((1, 2)));
        s.entry("clip.mov".as_ref(), false, 2);
        s.file(80, None, None);
        assert_eq!(s.frame.items[0].matching_size(1).allocated, Some(4096));
        assert_eq!(s.frame.items[0].matching_size(2).logical, 80);
        assert_eq!(s.frame.total.allocated, None);
        assert_eq!(s.frame.total.logical, 130);
        assert_eq!(s.frame.skip.duplicate, 1);
    }

    #[cfg(unix)]
    #[test]
    fn home_uses_deepest_mount_and_never_falls_through_a_network_boundary() {
        let mounts = [
            volume("/".into(), 1, false, true),
            volume("/home".into(), 2, false, true),
            volume("/home/shared".into(), 3, true, true),
        ];
        let home = home_location(&mounts, "/home/test".as_ref()).unwrap();
        assert_eq!(home.root, PathBuf::from("/home"));
        assert_eq!(home.relative, PathBuf::from("test"));
        assert!(home_location(&mounts, "/home/shared/test".as_ref()).is_none());
        assert!(home_location(&mounts, "relative".as_ref()).is_none());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn home_firmlinks_match_whole_components_on_the_startup_volume_only() {
        let mounts = [
            volume("/".into(), 1, false, true),
            volume("/System/Volumes/Data".into(), 2, false, true),
            volume("/Volumes/Other".into(), 3, false, true),
        ];
        for relative in ["Users/test", "private/tmp/test"] {
            let home = home_location(&mounts, &std::path::Path::new("/").join(relative)).unwrap();
            assert_eq!(home.root, mounts[1].location.root);
            assert_eq!(home.identity, mounts[1].location.identity);
            assert_eq!(home.relative, std::path::Path::new(relative));
        }
        for (path, index) in [("/UsersArchive/test", 0), ("/Volumes/Other/Users/test", 2)] {
            let home = home_location(&mounts, path.as_ref()).unwrap();
            assert_eq!(home.root, mounts[index].location.root);
        }
    }

    #[test]
    fn large_directory_includes_late_large_files_and_preserves_totals() {
        let mut send = |_: &Frame| Ok(());
        let mut scan = fixture(&mut send);
        for i in 1..=4096 {
            scan.entry(std::ffi::OsStr::new(&i.to_string()), false, 0);
            scan.file(i, Some(4097 - i), None);
        }
        scan.compact(true);
        assert_eq!(scan.frame.items.len(), MAX_ITEMS);
        assert!(scan.frame.items.iter().all(|i| i.size.logical <= 1024));
        assert_eq!(scan.frame.hidden, 3072);
        assert_eq!(scan.frame.total.logical, 4096 * 4097 / 2);
        let mut scan = fixture(&mut send);
        scan.network = true;
        for i in 1..=4096 {
            scan.entry(std::ffi::OsStr::new(&i.to_string()), false, 0);
            scan.file(i, Some(4096 - i), None);
        }
        scan.compact(true);
        assert_eq!(scan.frame.total.allocated, None);
        assert!(scan.frame.items.iter().all(|i| i.size.logical > 3072));
    }
    #[cfg(unix)]
    #[test]
    fn walk_does_not_follow_links_cross_mounts_or_read_file_contents() {
        use std::{
            fs,
            os::unix::fs::{symlink, MetadataExt},
        };
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().canonicalize().unwrap();
        fs::create_dir(root.join("nested")).unwrap();
        fs::create_dir(root.join("share")).unwrap();
        fs::write(root.join("share/ignored"), b"not in scan").unwrap();
        fs::write(root.join("nested/file"), b"abc").unwrap();
        fs::hard_link(root.join("nested/file"), root.join("link")).unwrap();
        symlink(&root, root.join("loop")).unwrap();
        fs::File::create(root.join("sparse"))
            .unwrap()
            .set_len(1 << 30)
            .unwrap();
        let location = Location {
            root: root.clone(),
            identity: 0,
            relative: PathBuf::new(),
        };
        let mut send = |_: &Frame| Ok(());
        let mut s = fixture(&mut send);
        s.boundaries.insert(root.join("share"));
        platform::walk(&location, &mut s).unwrap();
        assert_eq!(s.frame.files, 2);
        assert_eq!(s.frame.total.logical, (1 << 30) + 3);
        let blocks = |p: &str| root.join(p).metadata().unwrap().blocks() * 512;
        assert_eq!(
            s.frame.total.allocated,
            Some(blocks("sparse") + blocks("link"))
        );
        assert_eq!(
            (
                s.frame.skip.duplicate,
                s.frame.skip.links,
                s.frame.skip.mount
            ),
            (1, 1, 1)
        );
        for bad in ["loop", "share", "missing"] {
            let mut l = location.clone();
            l.relative.push(bad);
            assert!(platform::walk(&l, &mut s).is_err());
        }
        let mut s = fixture(&mut send);
        s.scan = false;
        platform::walk(&location, &mut s).unwrap();
        assert_eq!(s.frame.files, 0);
        assert!(s.frame.items.iter().all(|item| item.directory));
    }
}
