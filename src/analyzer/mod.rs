//! Storage analysis is independent of SystemSnapshot and all report formats.
//! Each frontend owns one controller and at most one private worker.
mod worker;
use crate::ui::common::format_bytes;
use serde::{Deserialize, Serialize};
use std::{
    io::{self, Read, Write},
    path::PathBuf,
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};

const MAX_ITEMS: usize = 1024;
const MAX_FRAME: usize = 2 * 1024 * 1024;
const PAGE: usize = 8;
const DEADLINE: Duration = Duration::from_secs(15);

#[derive(Clone, Serialize, Deserialize)]
struct Location {
    root: PathBuf,
    identity: u64,
    relative: PathBuf,
}
#[derive(Default, Clone, Serialize, Deserialize)]
struct Request {
    network: bool,
    location: Option<Location>,
    scan: bool,
}
#[derive(Clone, Copy, Serialize, Deserialize)]
struct Size {
    logical: u64,
    allocated: Option<u64>,
}
impl Default for Size {
    fn default() -> Self {
        Self {
            logical: 0,
            allocated: Some(0),
        }
    }
}
impl Size {
    fn add(&mut self, other: Size) {
        self.logical = self.logical.saturating_add(other.logical);
        self.allocated = self
            .allocated
            .zip(other.allocated)
            .and_then(|(a, b)| a.checked_add(b));
    }
    fn rank(self, allocated: bool) -> u64 {
        if allocated {
            self.allocated.unwrap_or_default()
        } else {
            self.logical
        }
    }
}
#[derive(Default, Serialize, Deserialize)]
struct Item {
    name: String,
    directory: bool,
    mount: Option<u64>,
    size: Size,
}
#[derive(Default, Serialize, Deserialize)]
struct Skip {
    errors: u64,
    links: u64,
    duplicate: u64,
    mount: u64,
    cloud: u64,
    other: u64,
    limit: u64,
}
#[derive(Default, Serialize, Deserialize)]
struct Frame {
    done: bool,
    visited: u64,
    files: u64,
    hidden: u64,
    total: Size,
    items: Vec<Item>,
    skip: Skip,
}
#[derive(Default)]
struct Page {
    request: Request,
    has_request: bool,
    frame: Frame,
    filter: String,
    selected: Option<String>,
    status: &'static str,
    order: Vec<usize>,
}
impl Page {
    fn position(&self) -> usize {
        self.order
            .iter()
            .position(|i| Some(&self.frame.items[*i].name) == self.selected.as_ref())
            .unwrap_or_default()
    }
    fn sort(&mut self) {
        let filter = self.filter.to_lowercase();
        let items = &self.frame.items;
        self.order = (0..items.len())
            .filter(|i| filter.is_empty() || items[*i].name.to_lowercase().contains(&filter))
            .collect();
        let allocated = self.frame.total.allocated.is_some();
        self.order.sort_unstable_by(|a, b| {
            let (a, b) = (&items[*a], &items[*b]);
            b.size
                .rank(allocated)
                .cmp(&a.size.rank(allocated))
                .then_with(|| a.name.cmp(&b.name))
        });
        self.select(self.position());
    }
    fn select(&mut self, index: usize) {
        self.selected = self
            .order
            .get(index.min(self.order.len().saturating_sub(1)))
            .map(|i| self.frame.items[*i].name.clone());
    }
}
struct Job {
    child: Child,
    bytes: Vec<u8>,
    progress: Instant,
    stopping: bool,
}
impl Job {
    fn start(request: &Request) -> io::Result<Self> {
        let bytes = serde_json::to_vec(request)?;
        if bytes.len() > 4096 {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let exe = crate::collectors::probe::executable().ok_or(io::ErrorKind::NotFound)?;
        let mut cmd = Command::new(exe);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000);
        }
        let child = cmd
            .arg("analyze-worker")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()?;
        let mut job = Job {
            child,
            bytes: Vec::new(),
            progress: Instant::now(),
            stopping: false,
        };
        job.child.stdin.take().unwrap().write_all(&bytes)?;
        Ok(job)
    }
    fn stop(&mut self) {
        self.stopping = true;
        self.child.stdout.take();
        let _ = self.child.kill();
    }
    fn receive(&mut self) -> io::Result<Option<Frame>> {
        let pipe = self.child.stdout.as_mut().unwrap();
        let mut latest = None;
        let mut buffer = [0; 32768];
        for _ in 0..64 {
            let available = crate::collectors::command::ready_bytes(pipe)?.min(buffer.len());
            if available == 0 {
                break;
            }
            let n = pipe.read(&mut buffer[..available])?;
            if n == 0 {
                break;
            }
            self.bytes.extend_from_slice(&buffer[..n]);
            if self.bytes.len() > MAX_FRAME {
                return Err(io::ErrorKind::InvalidData.into());
            }
            if buffer[..n].contains(&b'\n') {
                while let Some(i) = self.bytes.iter().position(|v| *v == b'\n') {
                    let frame: Frame = serde_json::from_slice(&self.bytes[..i])?;
                    if frame.items.len() > MAX_ITEMS * 3 {
                        return Err(io::ErrorKind::InvalidData.into());
                    }
                    self.bytes.drain(..=i);
                    self.progress = Instant::now();
                    latest = Some(frame);
                }
            }
        }
        Ok(latest)
    }
}
impl Drop for Job {
    fn drop(&mut self) {
        if self.child.try_wait().ok().flatten().is_none() {
            self.stop();
            // Never block engine unload on an uninterruptible file server.
            for _ in 0..20 {
                if self.child.try_wait().ok().flatten().is_some() {
                    break;
                }
                std::thread::sleep(Duration::from_millis(2));
            }
        }
    }
}

#[derive(Default)]
pub struct Controller {
    pub open: bool,
    current: Page,
    history: Vec<Page>,
    job: Option<Job>,
    pending: Option<Request>,
}
#[derive(Serialize, Default)]
pub struct View {
    pub location: String,
    pub status: String,
    pub totals: String,
    pub skipped: String,
    pub detail: String,
    pub filter: String,
    pub rows: Vec<String>,
    pub running: bool,
    pub can_scan: bool,
    pub can_open: bool,
}
fn clean(text: &str) -> String {
    text.chars()
        .map(|c| {
            if c.is_control() || matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}') {
                '�'
            } else {
                c
            }
        })
        .collect()
}
impl Controller {
    pub fn busy(&self) -> bool {
        self.job.is_some() || self.pending.is_some()
    }
    pub fn waiting_for_first_result(&self) -> bool {
        self.pending.is_some()
            || self.job.as_ref().is_some_and(|j| {
                !j.stopping
                    && self.current.frame.visited == 0
                    && j.progress.elapsed() < Duration::from_millis(150)
            })
    }
    pub fn filter(&self) -> &str {
        &self.current.filter
    }
    fn cancel(&mut self) {
        if self.pending.take().is_some() {
            self.current.status = "Canceled";
        }
        if let Some(j) = &mut self.job {
            if !j.stopping {
                j.stop();
                self.current.status = "Canceled";
            }
        }
    }
    fn launch(&mut self, req: Request, remember: bool) {
        self.cancel();
        if remember {
            if self.history.len() == 16 {
                self.history.remove(0);
            }
            self.history.push(std::mem::take(&mut self.current));
        }
        self.current = Page {
            request: req.clone(),
            has_request: true,
            status: if req.scan {
                "Scanning"
            } else {
                "Loading locations"
            },
            ..Page::default()
        };
        self.pending = Some(req);
        self.poll();
    }
    pub fn poll(&mut self) -> bool {
        if let Some(j) = &mut self.job {
            if j.stopping {
                if j.child.try_wait().ok().flatten().is_none() {
                    return false;
                }
                self.job = None;
            } else {
                let exited = j.child.try_wait().ok().flatten().is_some();
                match j.receive() {
                    Ok(Some(frame)) => {
                        let skipped = &frame.skip;
                        if frame.done {
                            self.current.status = if skipped.errors + skipped.limit > 0 {
                                "Incomplete"
                            } else if self.current.request.scan {
                                "Complete"
                            } else {
                                "Choose a location"
                            };
                            j.stopping = true;
                        }
                        self.current.frame = frame;
                        self.current.sort();
                        return true;
                    }
                    Ok(None) if !exited && j.progress.elapsed() < DEADLINE => return false,
                    _ => {
                        j.stop();
                        self.current.status = if self.current.frame.visited > 0 {
                            "Incomplete · connection or read stopped"
                        } else {
                            "Unavailable · reconnect or check access, then retry"
                        };
                        return true;
                    }
                }
            }
        }
        if let Some(req) = self.pending.take() {
            match Job::start(&req) {
                Ok(j) => self.job = Some(j),
                Err(_) => self.current.status = "Unavailable · could not start the analyzer",
            }
            return true;
        }
        false
    }
    // Shared TUI/engine actions. Only Scan and Retry of a scan recurse.
    pub fn action(&mut self, code: u32, input: &str) {
        if code == 0 {
            self.cancel();
            self.open = false;
            self.current = Page::default();
            self.history.clear();
            return;
        }
        if code == 1 {
            if self.open {
                return;
            }
            self.open = true;
            self.current.status = "Choose Local or Network";
            return;
        }
        if !self.open {
            return;
        }
        let p = &mut self.current;
        match code {
            2 | 3 => {
                self.history.clear();
                self.launch(
                    Request {
                        network: code == 3,
                        ..Default::default()
                    },
                    false,
                );
            }
            15..=22 => {
                let idx = p.position() / PAGE * PAGE + (code - 15) as usize;
                if idx < p.order.len() {
                    p.select(idx);
                }
            }
            4..=7 => {
                let pos = p.position();
                p.select(match code {
                    4 => pos.saturating_sub(1),
                    5 => pos + 1,
                    6 => pos.saturating_sub(PAGE),
                    _ => pos + PAGE,
                });
            }
            8 => {
                let Some(row) = p.order.get(p.position()).map(|i| &p.frame.items[*i]) else {
                    return;
                };
                if !row.directory {
                    return;
                }
                let mut req = p.request.clone();
                if let Some(id) = row.mount {
                    req.location = Some(Location {
                        root: row.name.clone().into(),
                        identity: id,
                        relative: PathBuf::new(),
                    });
                } else if let Some(loc) = &mut req.location {
                    loc.relative.push(&row.name);
                }
                req.scan = false;
                self.launch(req, true);
            }
            9 | 10 => {
                if !p.has_request {
                    return;
                }
                if code == 9 && p.request.location.is_none() {
                    return;
                }
                let mut req = p.request.clone();
                req.scan |= code == 9;
                self.launch(req, false);
            }
            11 => self.cancel(),
            12 => {
                self.cancel();
                self.current = self.history.pop().unwrap_or_else(|| Page {
                    status: "Choose Local or Network",
                    ..Default::default()
                });
            }
            13 => {
                p.filter = clean(input).chars().take(64).collect();
                p.sort();
            }
            _ => {}
        }
    }
    pub fn view(&self) -> View {
        let p = &self.current;
        let f = &p.frame;
        let pos = p.position();
        let running = self.pending.is_some() || self.job.as_ref().is_some_and(|j| !j.stopping);
        let mut v = View {
            location: if !p.has_request {
                "Analyze space".into()
            } else {
                p.request
                    .location
                    .as_ref()
                    .map(|l| clean(&l.root.join(&l.relative).to_string_lossy()))
                    .unwrap_or_else(|| {
                        if p.request.network {
                            "Connected network shares".into()
                        } else {
                            "Local drives".into()
                        }
                    })
            },
            status: p.status.into(),
            filter: p.filter.clone(),
            running,
            can_scan: p.request.location.is_some(),
            ..Default::default()
        };
        let disk = f.total.allocated.is_some();
        if p.request.scan && (f.done || f.visited > 0) {
            v.totals = format!(
                "{} · {} · {} files",
                if disk {
                    "Space on disk"
                } else {
                    "File size · allocation unavailable"
                },
                format_bytes(f.total.rank(disk)),
                f.files
            );
        } else if f.done && f.items.is_empty() {
            v.totals = if v.can_scan {
                "No accessible subfolders"
            } else {
                "No matching drives or shares"
            }
            .into();
        }
        let k = &f.skip;
        let mut reasons = Vec::new();
        for (key, n) in [
            ("access/read", k.errors),
            ("links", k.links),
            ("duplicates", k.duplicate),
            ("mounts", k.mount),
            ("cloud", k.cloud),
            ("other", k.other),
            ("limit", k.limit),
            ("unlisted", f.hidden),
        ] {
            if n > 0 {
                reasons.push(format!("{key} {n}"));
            }
        }
        if !reasons.is_empty() {
            v.skipped = format!("Skipped · {}", reasons.join(" · "));
        }
        for (i, idx) in p
            .order
            .iter()
            .enumerate()
            .skip(pos / PAGE * PAGE)
            .take(PAGE)
        {
            let item = &f.items[*idx];
            let name = clean(&item.name);
            let mark = if pos == i { ">" } else { " " };
            let value = if p.request.scan {
                format_bytes(item.size.rank(disk))
            } else {
                String::new()
            };
            v.rows.push(format!(
                "{mark} {:>3} {value:>11}  {}{name}",
                i + 1,
                if item.directory { "[+] " } else { "" }
            ));
            if pos == i {
                v.can_open = item.directory;
                v.detail = format!("{} of {} · {name}", i + 1, p.order.len());
                if p.request.scan {
                    v.detail = format!(
                        "File size {} · On disk {} · {}",
                        format_bytes(item.size.logical),
                        item.size
                            .allocated
                            .map(format_bytes)
                            .unwrap_or_else(|| "unavailable".into()),
                        v.detail
                    );
                }
            }
        }
        v
    }
}
pub fn serve() {
    if worker::serve().is_err() {
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(name: &str, length: u64, allocated: Option<u64>) -> Item {
        Item {
            name: name.into(),
            size: Size {
                logical: length,
                allocated,
            },
            ..Default::default()
        }
    }

    #[test]
    fn open_is_idle_and_filter_preserves_identity_across_rank_updates() {
        let mut c = Controller::default();
        c.action(1, "");
        c.action(9, "");
        c.action(10, "");
        assert!(!c.busy());
        c.current.frame.items = vec![
            row("sparse", 1000000, Some(0)),
            row("dense", 1024, Some(1024)),
        ];
        c.current.sort();
        assert!(c.view().rows[0].contains("dense"));
        c.action(5, "");
        c.current.frame.items[0].size.allocated = Some(4096);
        c.current.sort();
        assert!(c.view().rows[0].starts_with('>'));
        c.action(13, "DENSE");
        assert_eq!(c.view().rows.len(), 1);
        c.history.push(std::mem::take(&mut c.current));
        c.action(12, "");
        assert!(c.view().rows[0].contains("dense"));
        assert!(!c.busy());
        c.action(0, "");
        assert!(!c.open && c.view().rows.is_empty() && c.filter().is_empty());
    }

    #[test]
    fn file_size_fallback_is_global_and_paths_cannot_inject_terminal_controls() {
        let mut c = Controller::default();
        c.current.request.scan = true;
        let frame = &mut c.current.frame;
        frame.items = vec![
            row("small", 1, Some(4096)),
            row("large\n\u{1b}[31m", 5000, None),
        ];
        for item in &frame.items {
            frame.total.add(item.size);
        }
        frame.done = true;
        c.current.sort();
        let v = c.view();
        assert!(v.totals.contains("File size") && v.totals.contains("4.9 KiB"));
        assert!(v.rows[0].contains("large") && !v.rows[0].contains(char::is_control));
        assert!(v.detail.contains("unavailable"));
    }

    #[cfg(unix)]
    fn stalled() -> Controller {
        let child = Command::new("/bin/sleep")
            .arg("30")
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let mut c = Controller {
            open: true,
            job: Some(Job {
                child,
                bytes: Vec::new(),
                progress: Instant::now(),
                stopping: false,
            }),
            ..Default::default()
        };
        c.current.request.scan = true;
        c.current.status = "Scanning";
        c
    }

    #[cfg(unix)]
    #[test]
    fn cancellation_and_timeout_keep_partial_results_and_reap_the_worker() {
        for (command, seen, status) in [
            (11, 1, "Canceled"),
            (14, 1, "Incomplete"),
            (14, 0, "Unavailable"),
        ] {
            let mut c = stalled();
            c.current.frame.visited = seen;
            if seen > 0 {
                c.current.frame.items.push(row("retained", 7, Some(8)));
                c.current.sort();
            }
            c.job.as_mut().unwrap().progress -= DEADLINE;
            c.action(command, "");
            c.poll();
            let v = c.view();
            assert!(v.status.starts_with(status));
            assert!(!v.running);
            assert_eq!(v.rows.len(), seen as usize);
            if seen == 0 {
                assert!(v.totals.is_empty());
            }
            for _ in 0..100 {
                if !c.busy() {
                    break;
                }
                std::thread::sleep(Duration::from_millis(2));
                c.poll();
            }
            assert!(!c.busy());
            assert_eq!(c.view().rows, v.rows);
        }
    }
}
