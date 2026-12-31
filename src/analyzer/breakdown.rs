//! Count each file once, by extension, without reading its contents.
use super::{Item, Size};
use serde::{Deserialize, Serialize};
use std::{ffi::OsStr, path::Path};

pub(super) const TYPES: [&str; 8] = [
    "All types",
    "Images",
    "Video",
    "Audio",
    "Documents",
    "Archives",
    "Code",
    "Other",
];

pub(super) fn category(name: &OsStr) -> usize {
    let ext = Path::new(name)
        .extension()
        .and_then(OsStr::to_str)
        .unwrap_or("");
    match ext.to_ascii_lowercase().as_str() {
        "jpg" | "jpeg" | "png" | "avif" | "heic" | "gif" | "webp" | "bmp" | "tiff" | "tif"
        | "svg" | "dng" | "raw" => 1,
        "mp4" | "mov" | "m4v" | "mkv" | "avi" | "webm" | "wmv" | "mpg" | "mpeg" => 2,
        "mp3" | "m4a" | "wav" | "aac" | "flac" | "aiff" | "ogg" | "opus" => 3,
        "pdf" | "doc" | "docx" | "odt" | "txt" | "md" | "rtf" | "csv" | "xlsx" | "xls" | "ppt"
        | "pptx" | "pages" | "key" | "numbers" | "epub" => 4,
        "zip" | "gz" | "bz2" | "xz" | "7z" | "rar" | "tar" | "zst" | "iso" | "dmg" | "pkg"
        | "msi" => 5,
        "rs" | "c" | "h" | "cpp" | "swift" | "zig" | "js" | "ts" | "tsx" | "jsx" | "py" | "go"
        | "java" | "css" | "html" | "rb" | "sh" | "ps1" | "json" => 6,
        _ => 7,
    }
}

#[derive(Clone, Copy, Default, Serialize, Deserialize)]
pub(super) struct Breakdown([Option<Size>; TYPES.len() - 1]);

impl Breakdown {
    pub(super) fn add(&mut self, kind: usize, value: Size) {
        self.0[kind - 1].get_or_insert_default().add(value);
    }

    pub(super) fn get(&self, kind: usize, all: Size) -> Option<Size> {
        if kind == 0 {
            Some(all)
        } else {
            self.0[kind - 1]
        }
    }
}

impl Item {
    pub(super) fn matching_size(&self, kind: usize) -> Size {
        self.types.get(kind, self.size).unwrap_or_default()
    }
}

#[derive(Clone, Copy, Serialize, Deserialize)]
pub struct Capacity {
    pub total: u64,
    pub free: u64,
}

impl Capacity {
    pub(super) fn new(total: u64, free: u64) -> Option<Self> {
        (total > 0 && free <= total).then_some(Self { total, free })
    }
}

pub(super) fn percent(bytes: u64, total: u64) -> String {
    let value = bytes as f64 * 100.0 / total as f64;
    if bytes > 0 && value < 0.1 {
        "<0.1%".into()
    } else {
        format!("{value:.1}%")
    }
}

// Pass a selected absolute path as data, without a shell. Linux file managers
// don't share a selection argument, so only ask them to open the parent.
pub(super) fn reveal(path: &Path) -> std::io::Result<std::process::Child> {
    use std::process::{Command, Stdio};
    if !path.is_absolute() {
        return Err(std::io::ErrorKind::InvalidInput.into());
    }
    #[cfg(target_os = "macos")]
    let mut cmd = Command::new("/usr/bin/open");
    #[cfg(target_os = "macos")]
    cmd.arg("-R").arg(path);
    #[cfg(target_os = "linux")]
    let mut cmd = Command::new("xdg-open");
    #[cfg(target_os = "linux")]
    cmd.arg(path.parent().unwrap_or(path));
    #[cfg(windows)]
    let mut cmd = {
        let system = std::env::var_os("SystemRoot").ok_or(std::io::ErrorKind::NotFound)?;
        let mut explorer = Command::new(Path::new(&system).join("explorer.exe"));
        explorer.arg("/select,").arg(path);
        explorer
    };
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
}
