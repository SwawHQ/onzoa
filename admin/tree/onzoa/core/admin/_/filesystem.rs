use std::fs::{self, File, OpenOptions};
use std::io;
use std::path::{Path, PathBuf};

pub(super) fn find_named_entry(parent: &Path, expected: &str) -> Result<Option<PathBuf>, String> {
    let mut result = None;
    for entry in fs::read_dir(parent)
        .map_err(|error| format!("cannot enumerate '{}': {error}", parent.display()))?
    {
        let entry =
            entry.map_err(|error| format!("cannot enumerate '{}': {error}", parent.display()))?;
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if name.eq_ignore_ascii_case(expected) {
            if name != expected {
                return Err(format!(
                    "non-canonical name '{name}'; expected '{expected}': {}",
                    entry.path().display()
                ));
            }
            if result.replace(entry.path()).is_some() {
                return Err(format!(
                    "ambiguous entries named '{expected}' in '{}'",
                    parent.display()
                ));
            }
        }
    }
    Ok(result)
}

#[cfg(windows)]
pub(super) fn open_exclusive(path: &Path) -> io::Result<File> {
    use std::os::windows::fs::OpenOptionsExt;

    use windows_sys::Win32::Storage::FileSystem::FILE_FLAG_OPEN_REPARSE_POINT;

    OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .share_mode(0)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)
}

#[cfg(not(windows))]
pub(super) fn open_exclusive(path: &Path) -> io::Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .open(path)?;
    file.try_lock()?;
    Ok(file)
}

pub(super) fn is_contended(error: &io::Error) -> bool {
    #[cfg(windows)]
    {
        matches!(error.raw_os_error(), Some(32 | 33))
    }
    #[cfg(not(windows))]
    {
        error.kind() == io::ErrorKind::WouldBlock
    }
}
