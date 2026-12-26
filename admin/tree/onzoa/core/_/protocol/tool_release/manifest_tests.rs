use super::*;
use serde_json::{Value, json};

const TOOL: &str = "_/sample_x64";

struct Fixture {
    root: PathBuf,
    directory: PathBuf,
    release: Value,
}

impl Fixture {
    fn new() -> Self {
        let root = temporary_onzoa_root("short");
        let directory = root.join("admin/tool/_/sample_x64/1.3.0");
        fs::create_dir_all(directory.join("SDK Tools")).unwrap();
        for name in ["cc.exe", "ld.exe"] {
            fs::write(directory.join("SDK Tools").join(name), name).unwrap();
        }
        let release = json!({
            "schema": "onzoa.tool/v3", "tool": TOOL, "version": "1.3.0",
            "platformTargetId": PLATFORM_TARGET_ID,
            "metadata": {"sdk": "demo"},
            "executables": {"cc.exe":"SDK Tools/cc.exe", "ld.exe":"SDK Tools/ld.exe"},
            "inventory": {"schema":"onzoa.file-inventory/v1", "fileCount":2,
                          "totalLength":12, "sha256":"a".repeat(64)}
        });
        Self { root, directory, release }
    }

    fn select(&self, name: &str) -> Result<ResolvedToolRelease, String> {
        fs::write(self.directory.join(TOOL_MANIFEST_NAME), self.release.to_string()).unwrap();
        InstalledTools::open(&self.root)?.select(
            &ToolId::parse(self.release["tool"].as_str().unwrap())?,
            VersionSelector::parse("1.*")?,
            PLATFORM_TARGET_ID,
            name,
        )
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.root).unwrap();
    }
}

#[test]
fn short_id_selects_latest_release_and_checks_each_entry() {
    let f = Fixture::new();
    fs::create_dir(f.directory.with_file_name("1.2.0")).unwrap();
    for name in ["cc.exe", "ld.exe"] {
        let selected = f.select(name).unwrap();
        assert_eq!(selected.root(), fs::canonicalize(&f.directory).unwrap());
        assert_eq!(selected.metadata().unwrap()["sdk"], "demo");
        assert_eq!(selected.executable_path().file_name().unwrap(), name);
    }
    assert!(f.select("other.exe").is_err());
    let cc = f.directory.join("SDK Tools/cc.exe");
    fs::write(&cc, b"badexe").unwrap();
    // Entry selection checks the path, not the installed file contents.
    assert!(f.select("cc.exe").is_ok());
    fs::write(&cc, b"").unwrap();
    assert!(f.select("cc.exe").is_err());
    fs::remove_file(cc).unwrap();
    assert!(f.select("cc.exe").is_err());
    assert!(f.select("ld.exe").is_ok());
}

#[test]
fn manifest_inventory_and_all_bindings_are_strict() {
    let mut f = Fixture::new();
    let original = f.release.clone();
    for (key, value) in [
        ("/version", json!("1.2.0")),
        ("/platformTargetId", json!("other")),
        ("/executables/ld.exe", json!("onzoa.tool.json")),
        ("/metadata", json!(null)),
        ("/inventory/sha256", json!("X".repeat(64))),
        ("/inventory/fileCount", json!(0)),
        ("/inventory/totalLength", json!(0)),
        ("/inventory/schema", json!("other")),
        ("/schema", json!("onzoa.tool/v2")),
    ] {
        f.release = original.clone();
        *f.release.pointer_mut(key).unwrap() = value;
        assert!(f.select("cc.exe").is_err(), "{key}");
    }
    f.release = original;
    f.release["inventory"]["extra"] = json!(false);
    assert!(f.select("cc.exe").is_err());
}

#[test]
fn inline_release_rejects_legacy_schema_and_inconsistent_inventory() {
    let root = temporary_onzoa_root("inline-inventory");
    let id = ToolId::parse("onzoa/core/dev").unwrap();
    let release = write_release(&root, id.as_str(), "1.0.0", "dev.exe", b"dev");
    let path = release.join(TOOL_MANIFEST_NAME);
    let original: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    let installed = InstalledTools::open(&root).unwrap();
    fs::write(release.join("dev.exe"), b"new").unwrap();
    let selected = installed
        .select(&id, VersionSelector::parse("1.0.0").unwrap(), PLATFORM_TARGET_ID, "dev.exe")
        .unwrap();
    assert_eq!(selected.declared_inventory_sha256(), original["inventory"]["sha256"]);
    for (field, value) in [
        ("/schema", json!("onzoa.tool/v1")),
        ("/inventory/sha256", json!("invalid")),
        ("/inventory/totalLength", json!("3")),
    ] {
        let mut changed = original.clone();
        *changed.pointer_mut(field).unwrap() = value;
        fs::write(&path, changed.to_string()).unwrap();
        let version = VersionSelector::parse("1.0.0").unwrap();
        assert!(installed.select(&id, version, PLATFORM_TARGET_ID, "dev.exe").is_err(), "{field}");
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn rejects_detached_manifest_and_malformed_short_addresses() {
    let mut f = Fixture::new();
    for value in [json!(null), json!({"locator":"abcdef0","payloadId":"a".repeat(64)})] {
        f.release["payload"] = value;
        assert!(f.select("cc.exe").is_err());
    }
    for bad in ["_", "_/", "_/MSVC", "_/../a", "_/a/b", "_/nul", "_/.", "_/a\\b", "a/b"] {
        assert!(ToolId::parse(bad).is_err(), "{bad}");
    }
}

#[test]
fn invalid_paths_are_rejected_even_for_unselected_entries() {
    let mut f = Fixture::new();
    for path in ["../a", "a\\b", "/a", "x//y", "c:/x", "a:b", "nul.exe", "x./y", "COM1", "X~1/a"] {
        f.release["executables"]["ld.exe"] = json!(path);
        assert!(f.select("cc.exe").is_err(), "{path}");
    }
}

#[test]
fn host_requires_its_single_fixed_entry() {
    let mut f = Fixture::new();
    f.release["tool"] = json!("onzoa/core/host");
    f.directory = tool_platform_root(&f.root, "onzoa/core/host").join("1.3.0");
    fs::create_dir_all(&f.directory).unwrap();
    assert!(f.select("cc.exe").unwrap_err().contains("inline onzoa-host.exe"));
}

#[cfg(windows)]
#[test]
fn short_release_subdirectory_cannot_be_a_junction() {
    let f = Fixture::new();
    let target = f.root.join("outside");
    let bin = f.directory.join("SDK Tools");
    fs::rename(&bin, &target).unwrap();
    create_junction(&bin, &target);
    assert!(f.select("cc.exe").is_err());
    fs::remove_dir(bin).unwrap();
}
