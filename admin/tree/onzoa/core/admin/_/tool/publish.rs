use std::fs::{self, File};
use std::io;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::filesystem::{find_named_entry, is_contended, open_exclusive};

use super::{PLATFORM, tree};

// Coordinate with the Bootstrap publisher. Never hold this lock during discovery.
pub(super) fn acquire(library: &Path) -> Result<File, String> {
    let name = format!(".publish-{PLATFORM}.lock");
    let path = library.join(&name);
    if let Some(existing) = find_named_entry(library, &name)? {
        let meta = fs::symlink_metadata(existing).map_err(|e| e.to_string())?;
        if !meta.is_file() || !tree::regular(&meta) {
            return Err("invalid tool publication lock".into());
        }
    }
    let start = Instant::now();
    loop {
        match open_exclusive(&path) {
            Ok(file) => {
                let meta = file.metadata().map_err(|e| e.to_string())?;
                if !meta.is_file() || !tree::regular(&meta) {
                    return Err("invalid opened tool publication lock".into());
                }
                return Ok(file);
            }
            Err(e) if is_contended(&e) && start.elapsed() < Duration::from_secs(30) => {
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(e) => return Err(format!("cannot acquire tool publication lock: {e}")),
        }
    }
}

pub(super) struct Stage(pub(super) PathBuf);

impl Stage {
    pub(super) fn new(library: &Path) -> Result<Self, String> {
        let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map_err(|e| e.to_string())?;
        let path = library.join(format!(".sync-{}-{}.tmp", std::process::id(), stamp.as_nanos()));
        fs::create_dir(&path).map_err(|e| format!("cannot create sync stage: {e}"))?;
        Ok(Self(path))
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        if let Err(error) = fs::remove_dir_all(&self.0) {
            eprintln!("cannot clean sync stage '{}': {error}", self.0.display());
        }
    }
}

// Only descend through canonical, ordinary directories. Create missing parents
// at commit time so failed validation does not leave tool identities behind.
pub(super) fn existing(
    library: &Path,
    relative: &Path,
    create_parents: bool,
) -> Result<Option<PathBuf>, String> {
    let mut dir = library.to_owned();
    let mut parts = relative.iter().peekable();
    while let Some(part) = parts.next() {
        let name = part.to_str().ok_or("invalid Tool Release path")?;
        match find_named_entry(&dir, name)? {
            Some(child) => dir = child,
            None if create_parents && parts.peek().is_some() => {
                dir.push(name);
                fs::create_dir(&dir)
                    .map_err(|e| format!("cannot create '{}': {e}", dir.display()))?;
            }
            None => return Ok(None),
        }
        tree::directory(&dir).map_err(|e| e.to_string())?;
    }
    Ok(Some(dir))
}

pub(super) fn commit(library: &Path, relative: &Path, stage: &Path) -> Result<(), String> {
    if existing(library, relative, true)?.is_some() {
        return Err(format!("destination appeared during sync: {}", relative.display()));
    }
    let destination = library.join(relative);
    move_new(stage, &destination)
        .map_err(|e| format!("cannot publish '{}': {e}", destination.display()))
}

#[cfg(windows)]
fn move_new(source: &Path, target: &Path) -> io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::MoveFileW;

    let wide = |path: &Path| path.as_os_str().encode_wide().chain([0]).collect::<Vec<_>>();
    let (from, to) = (wide(source), wide(target));
    // MoveFileW never replaces an existing destination.
    if unsafe { MoveFileW(from.as_ptr(), to.as_ptr()) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

#[cfg(not(windows))]
fn move_new(source: &Path, target: &Path) -> io::Result<()> {
    fs::rename(source, target)
}
