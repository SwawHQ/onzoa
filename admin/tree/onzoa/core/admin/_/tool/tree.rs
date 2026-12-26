use std::fs::{self, Metadata};
use std::io::{self, Error};
use std::path::{Component, Path, PathBuf};

use onzoa_protocol::TOOL_MANIFEST_NAME;

pub(super) fn regular(metadata: &Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        use windows_sys::Win32::Storage::FileSystem::FILE_ATTRIBUTE_REPARSE_POINT;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return false;
        }
    }
    metadata.is_dir() || metadata.is_file()
}

pub(super) fn directory(path: &Path) -> io::Result<()> {
    let meta = fs::symlink_metadata(path)
        .map_err(|e| Error::new(e.kind(), format!("cannot inspect '{}': {e}", path.display())))?;
    if !regular(&meta) || !meta.is_dir() {
        return Err(Error::other(format!("expected non-reparse directory: {}", path.display())));
    }
    Ok(())
}

pub(super) fn source(cwd: &Path, input: &Path, library: &Path) -> io::Result<PathBuf> {
    if input.as_os_str().is_empty() || !cwd.is_absolute()
        || (!input.is_absolute() && (input.has_root()
            || matches!(input.components().next(), Some(Component::Prefix(_)))))
    {
        return Err(Error::other("expected a local directory path"));
    }
    let joined = cwd.join(input);
    #[cfg(windows)]
    {
        use std::path::Prefix;
        if !matches!(joined.components().next(), Some(Component::Prefix(p))
            if matches!(p.kind(), Prefix::Disk(_) | Prefix::VerbatimDisk(_)))
            || joined.components().any(|p| matches!(p, Component::Normal(s)
                if s.as_encoded_bytes().contains(&b':')))
        {
            return Err(Error::other("only local drive paths are supported"));
        }
    }
    let path = std::path::absolute(joined)?;
    let mut parent = PathBuf::new();
    for part in path.components() {
        parent.push(part);
        if parent.has_root() {
            directory(&parent)?;
        }
    }
    let path = path.canonicalize()?;
    // A collection cannot contain our own staging directory, or vice versa.
    if path.starts_with(library) || library.starts_with(&path) {
        return Err(Error::other("source and installed tool library must not overlap"));
    }
    Ok(path)
}

pub(super) fn children(root: &Path) -> io::Result<Vec<(PathBuf, Metadata)>> {
    let mut entries = Vec::new();
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        let meta = entry.metadata()?;
        if !regular(&meta) {
            return Err(Error::other(format!("link or special file: {}", entry.path().display())));
        }
        if entries.len() >= 200_001 {
            return Err(Error::other("too many entries in one directory"));
        }
        entries.push((entry.path(), meta));
    }
    entries.sort_unstable_by(|a, b| a.0.cmp(&b.0));
    Ok(entries)
}

pub(super) fn discover(root: PathBuf) -> io::Result<Vec<PathBuf>> {
    let mut pending = vec![(root, 0)];
    let mut found = Vec::new();
    let mut directories = 1;
    while let Some((dir, depth)) = pending.pop() {
        let entries = children(&dir)?;
        if entries.iter().any(|(path, _)| path.file_name().unwrap().eq_ignore_ascii_case(TOOL_MANIFEST_NAME)) {
            // read_for_install checks exact spelling, regular files and all entry paths.
            found.push(dir);
            continue;
        }
        for (path, meta) in entries.into_iter().rev() {
            if meta.is_dir() {
                directories += 1;
                if depth >= 64 || directories > 4096 {
                    return Err(Error::other("local tool discovery exceeds 64 levels or 4096 directories"));
                }
                pending.push((path, depth + 1));
            }
        }
    }
    if found.is_empty() {
        return Err(Error::other("no onzoa.tool.json found in the source directory"));
    }
    Ok(found)
}
