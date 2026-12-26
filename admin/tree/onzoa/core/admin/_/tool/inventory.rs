use std::cmp::Ordering;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Error, Read};
use std::path::Path;

use onzoa_protocol::{TOOL_MANIFEST_NAME, ToolManifest};
use sha2::{Digest, Sha256};

use super::tree;

struct Record {
    path: String,
    sort_key: Vec<u16>,
    length: u64,
    sha256: String,
}

impl Record {
    fn compare(&self, other: &Self) -> Ordering {
        #[cfg(windows)]
        {
            use windows_sys::Win32::Globalization::{CompareStringOrdinal, CSTR_EQUAL};
            // The Bootstrap inventory sorts backslash paths before converting to '/'.
            let (a, b) = (&self.sort_key, &other.sort_key);
            let result = unsafe {
                CompareStringOrdinal(a.as_ptr(), a.len() as i32, b.as_ptr(), b.len() as i32, 1)
            };
            result.cmp(&CSTR_EQUAL)
        }
        #[cfg(not(windows))]
        self.sort_key.cmp(&other.sort_key)
    }

    fn append(&self, hash: &mut Sha256) {
        for (name, value) in [
            ("path", self.path.as_str()),
            ("kind", "file"),
            ("target", ""),
            ("length", &self.length.to_string()),
            ("sha256", &self.sha256),
        ] {
            hash.update(format!("{name}={}:{value}\n", value.len()));
        }
    }
}

fn open_regular(path: &Path) -> io::Result<File> {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        use windows_sys::Win32::Storage::FileSystem::FILE_FLAG_OPEN_REPARSE_POINT;
        options.custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    let file = options.open(path)?;
    let meta = file.metadata()?;
    if !meta.is_file() || !tree::regular(&meta) {
        return Err(Error::other(format!("expected a regular file: {}", path.display())));
    }
    Ok(file)
}

// Copy only ordinary file contents. Re-read and hash the finished stage before publication.
pub(super) fn copy(root: &Path, stage: &Path, manifest: &ToolManifest) -> io::Result<()> {
    walk(root, manifest, Some(stage))
}

pub(super) fn verify(root: &Path, manifest: &ToolManifest) -> io::Result<()> {
    walk(root, manifest, None)
}

fn walk(root: &Path, manifest: &ToolManifest, stage: Option<&Path>) -> io::Result<()> {
    let (count, total, expected) = manifest.inventory();
    let mut pending = vec![root.to_owned()];
    let mut records = Vec::new();
    let mut remaining_files = count;
    let mut remaining_bytes = total;
    let mut directories = 0;
    while let Some(dir) = pending.pop() {
        tree::directory(&dir)?;
        for (path, meta) in tree::children(&dir)? {
            let relative = path.strip_prefix(root).map_err(Error::other)?;
            let name = relative.to_str().ok_or_else(|| Error::other("non-Unicode release path"))?;
            if meta.is_dir() {
                directories += 1;
                if directories > 200_000 {
                    return Err(Error::other("too many directories in release"));
                }
                if let Some(stage) = stage {
                    fs::create_dir(stage.join(relative))?;
                }
                pending.push(path);
                continue;
            }
            let length = meta.len();
            let is_manifest = name == TOOL_MANIFEST_NAME;
            if !is_manifest {
                if remaining_files == 0 || length > remaining_bytes || length > 4 * 1024_u64.pow(3) {
                    return Err(Error::other(format!("inventory exceeded at {name}")));
                }
                remaining_files -= 1;
                remaining_bytes -= length;
            }
            let mut file = open_regular(&path)?.take(length + 1);
            if let Some(stage) = stage {
                let mut output = File::create_new(stage.join(relative))?;
                if io::copy(&mut file, &mut output)? != length {
                    return Err(Error::other(format!("source changed while copying {name}")));
                }
            } else if !is_manifest {
                let mut digest = Sha256::new();
                if io::copy(&mut file, &mut digest)? != length {
                    return Err(Error::other(format!("file changed while verifying {name}")));
                }
                let wire_path = name.replace('\\', "/");
                let key = wire_path.replace('/', "\\");
                #[cfg(not(windows))]
                let key = key.to_uppercase();
                records.push(Record {
                    path: wire_path,
                    sort_key: key.encode_utf16().collect(),
                    length,
                    sha256: format!("{:x}", digest.finalize()),
                });
            }
        }
    }
    if remaining_files != 0 || remaining_bytes != 0 {
        return Err(Error::other("inventory file count or total length mismatch"));
    }
    if stage.is_none() {
        records.sort_unstable_by(Record::compare);
        let mut hash = Sha256::new();
        hash.update(b"onzoa.file-inventory/v1\n");
        for (i, record) in records.iter().enumerate() {
            if i > 0 && record.compare(&records[i - 1]) == Ordering::Equal {
                return Err(Error::other(format!("duplicate inventory path: {}", record.path)));
            }
            record.append(&mut hash);
        }
        if format!("{:x}", hash.finalize()) != expected {
            return Err(Error::other("inventory SHA-256 mismatch"));
        }
    }
    Ok(())
}
