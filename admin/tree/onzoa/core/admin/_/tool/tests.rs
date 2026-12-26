use super::*;
use std::sync::atomic::{AtomicU64, Ordering};

static NUMBER: AtomicU64 = AtomicU64::new(0);

// Get-OnzoaInlineInventory for a.exe containing the three bytes "abc".
const MANIFEST: &str = r#"{
    "schema":"onzoa.tool/v3","tool":"demo/test/a","version":"1.0.0",
    "platformTargetId":"x86_64-pc-windows-msvc",
    "executables":{"a.exe":"a.exe"},
    "inventory":{"schema":"onzoa.file-inventory/v1","fileCount":1,"totalLength":3,
        "sha256":"0659156c2496dc40bb9bed2ce6e5fc797a5cfd4c7f588f0ad425ce25714b87d1"}
}"#;

struct Fixture {
    root: PathBuf,
    home: PathBuf,
    library: PathBuf,
    package: PathBuf,
}

impl Fixture {
    fn new() -> Self {
        // Keep the fixture under Cargo's test output with a traversable parent chain.
        let executable = std::env::current_exe().unwrap();
        let root = executable.parent().unwrap().join(format!(
            "onzoa-sync-{}-{}", std::process::id(), NUMBER.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&root).unwrap();
        let home = root.join("admin");
        let library = home.join("tool");
        let package = root.join("bundle").join("one");
        fs::create_dir_all(&library).unwrap();
        fs::create_dir_all(&package).unwrap();
        fs::write(package.join("a.exe"), b"abc").unwrap();
        fs::write(package.join("onzoa.tool.json"), MANIFEST).unwrap();
        Self { root, home, library, package }
    }

    fn import(&self, source: &str) -> Result<(), String> {
        sync(&self.home, &self.root, Path::new(source))
    }

    fn installed(&self) -> PathBuf {
        self.library.join("demo/test/a").join(PLATFORM).join("1.0.0")
    }

    fn no_staging(&self) {
        for entry in fs::read_dir(&self.library).unwrap() {
            assert!(!entry.unwrap().file_name().to_string_lossy().starts_with(".sync-"));
        }
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.root).unwrap();
    }
}

#[test]
fn concurrent_sync_reuses_one_independent_copy() {
    let fixture = Fixture::new();
    let barrier = std::sync::Barrier::new(4);
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                barrier.wait();
                fixture.import("bundle").unwrap();
            });
        }
    });
    fs::write(fixture.package.join("a.exe"), b"bad").unwrap();
    assert!(fixture.import("bundle").is_err());
    assert_eq!(fs::read(fixture.installed().join("a.exe")).unwrap(), b"abc");
    fixture.no_staging();
}

#[test]
fn repeated_identity_must_match_even_within_a_collection() {
    let f = Fixture::new();
    let second = f.root.join("bundle/two");
    fs::create_dir(&second).unwrap();
    fs::write(second.join("a.exe"), b"abc").unwrap();
    let manifest = second.join("onzoa.tool.json");
    fs::write(&manifest, MANIFEST.replace(r#""a.exe":"#, r#""b.exe":"#)).unwrap();
    assert!(f.import("bundle").unwrap_err().contains("conflicting manifest"));
    assert!(!f.installed().exists());
    f.no_staging();
    fs::write(&manifest, MANIFEST).unwrap();
    f.import("bundle").unwrap();
    assert!(f.installed().join("a.exe").is_file());
}

#[test]
fn oversized_tool_id_fails_before_publishing_any_release() {
    let f = Fixture::new();
    let second = f.root.join("bundle/two");
    fs::create_dir(&second).unwrap();
    fs::write(second.join("a.exe"), b"abc").unwrap();
    for id in [format!("demo/test/{}", "z".repeat(256)), format!("_/{}", "z".repeat(256))] {
        fs::write(second.join("onzoa.tool.json"), MANIFEST.replace("demo/test/a", &id)).unwrap();
        assert!(f.import("bundle").unwrap_err().contains("255"));
        assert!(!f.installed().exists());
        f.no_staging();
    }
}

#[test]
fn rejects_invalid_sources_and_noncanonical_destinations() {
    let f = Fixture::new();
    fs::create_dir(f.root.join("empty")).unwrap();
    for input in ["", ".", "admin/tool", "empty", "missing", "bundle/one/a.exe", "https://invalid"] {
        assert!(f.import(input).is_err(), "{input}");
    }
    fs::create_dir(f.library.join("Demo")).unwrap();
    assert!(f.import("bundle").unwrap_err().contains("non-canonical"));
    assert!(!f.installed().exists());
    f.no_staging();
}

#[test]
fn checks_every_entry_and_rejects_extra_files() {
    let f = Fixture::new();
    let manifest = f.package.join("onzoa.tool.json");
    fs::write(&manifest, MANIFEST.replace(
        r#""a.exe":"a.exe""#, r#""a.exe":"a.exe","z.exe":"missing.exe""#
    )).unwrap();
    assert!(f.import("bundle").unwrap_err().contains("missing.exe"));
    fs::write(&manifest, MANIFEST).unwrap();
    fs::write(f.package.join("extra.txt"), b"unexpected").unwrap();
    assert!(f.import("bundle").is_err());
    assert!(!f.installed().exists());
    f.no_staging();
}

#[cfg(windows)]
#[test]
fn junctions_cannot_redirect_discovery_copy_or_publication() {
    let f = Fixture::new();
    let outside = f.root.join("outside");
    fs::create_dir(&outside).unwrap();
    for link in [f.root.join("bundle").join("link"), f.package.join("link"), f.library.join("demo")] {
        let output = std::process::Command::new("cmd.exe")
            .args(["/d", "/c", "mklink", "/j"])
            .arg(&link).arg(&outside).output().unwrap();
        assert!(output.status.success(), "{output:?}");
        assert!(f.import("bundle").is_err());
        assert!(!f.installed().exists());
        assert_eq!(fs::read_dir(&outside).unwrap().count(), 0);
        fs::remove_dir(link).unwrap();
        f.no_staging();
    }
}
