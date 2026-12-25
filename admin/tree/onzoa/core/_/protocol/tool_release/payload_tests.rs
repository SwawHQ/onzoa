use super::*;
use serde_json::{Value, json};

const TOOL: &str = "onzoa/toolchain/sample";
const ID: &str = "4856f575307902a48ac4d07e004f16310a5040e72bfa59d91eb2029d1e4b1ce2";

struct Fixture {
    root: PathBuf,
    logical: PathBuf,
    physical: PathBuf,
    release: Value,
}

impl Fixture {
    fn new() -> Self {
        let root = temporary_onzoa_root("payload");
        let logical = tool_platform_root(&root, TOOL).join("1.3.0");
        let physical = root.join("admin/tool/_").join(&ID[..8]);
        fs::create_dir_all(&logical).unwrap();
        fs::create_dir_all(physical.join("SDK Tools")).unwrap();
        for name in ["cc.exe", "ld.exe"] {
            fs::write(physical.join("SDK Tools").join(name), name).unwrap();
        }
        let release = json!({
            "schema": "onzoa.tool/v3", "tool": TOOL, "version": "1.3.0",
            "platformTargetId": PLATFORM_TARGET_ID,
            "payload": {"locator": &ID[..8], "payloadId": ID},
            "metadata": {"sdk": "demo"},
            "executables": {"cc.exe":"SDK Tools/cc.exe", "ld.exe":"SDK Tools/ld.exe"},
            "inventory": {"schema":"onzoa.file-inventory/v1", "fileCount":2,
                          "totalLength":12, "sha256":"a".repeat(64)}
        });
        Self { root, logical, physical, release }
    }

    fn select(&self, name: &str) -> Result<ResolvedToolRelease, String> {
        fs::write(self.logical.join(TOOL_MANIFEST_NAME), self.release.to_string()).unwrap();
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
fn selected_payload_has_separate_roots_and_verified_entries() {
    let f = Fixture::new();
    write_release(&f.root, TOOL, "1.2.0", "cc.exe", b"old");
    assert_eq!(payload::payload_id(PLATFORM_TARGET_ID, &"a".repeat(64)), ID);
    for name in ["cc.exe", "ld.exe"] {
        let selected = f.select(name).unwrap();
        assert_eq!(selected.root(), fs::canonicalize(&f.logical).unwrap());
        assert_eq!(selected.payload_root(), fs::canonicalize(&f.physical).unwrap());
        assert_eq!(selected.metadata().unwrap()["sdk"], "demo");
        assert_eq!(selected.executable_path().file_name().unwrap(), name);
    }
    assert!(f.select("other.exe").is_err());
    let cc = f.physical.join("SDK Tools/cc.exe");
    fs::write(&cc, b"badexe").unwrap();
    // Entry selection checks the path, not the installed file contents.
    assert!(f.select("cc.exe").is_ok());
    fs::write(&cc, b"").unwrap();
    assert!(f.select("cc.exe").is_err());
    fs::remove_file(cc).unwrap();
    assert!(f.select("cc.exe").is_err());
    assert!(f.select("ld.exe").is_ok());
    fs::create_dir(f.logical.join("extra")).unwrap();
    assert!(f.select("ld.exe").is_err());
}

#[test]
fn manifest_inventory_and_all_bindings_are_strict() {
    let mut f = Fixture::new();
    let original = f.release.clone();
    for (key, value) in [
        ("/version", json!("1.2.0")),
        ("/platformTargetId", json!("other")),
        ("/payload/locator", json!("abcdef0")),
        ("/payload/payloadId", json!(format!("{}{}", &ID[..8], "b".repeat(56)))),
        ("/executables/ld.exe", json!("onzoa.tool.json")),
        ("/metadata", json!(null)),
        ("/inventory/sha256", json!("b".repeat(64))),
        ("/inventory/fileCount", json!(0)),
        ("/inventory/totalLength", json!(0)),
        ("/inventory/schema", json!("other")),
        ("/schema", json!("onzoa.tool/v2")),
        ("/payload", json!(null)),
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
fn inline_tree_uses_the_same_entry_map_without_a_payload_reference() {
    let mut f = Fixture::new();
    f.release.as_object_mut().unwrap().remove("payload");
    fs::rename(f.physical.join("SDK Tools"), f.logical.join("SDK Tools")).unwrap();
    let selected = f.select("cc.exe").unwrap();
    assert_eq!(selected.root(), selected.payload_root());
    assert_eq!(selected.executable_path(), selected.root().join("SDK Tools/cc.exe"));
    f.release["payload"] = json!(null);
    assert!(f.select("cc.exe").is_err());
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
fn host_cannot_use_a_payload() {
    let mut f = Fixture::new();
    f.release["tool"] = json!("onzoa/core/host");
    f.logical = tool_platform_root(&f.root, "onzoa/core/host").join("1.3.0");
    fs::create_dir_all(&f.logical).unwrap();
    assert!(f.select("cc.exe").unwrap_err().contains("inline onzoa-host.exe"));
}

#[cfg(windows)]
#[test]
fn payload_subdirectory_cannot_be_a_junction() {
    let f = Fixture::new();
    let target = f.root.join("outside");
    let bin = f.physical.join("SDK Tools");
    fs::rename(&bin, &target).unwrap();
    create_junction(&bin, &target);
    assert!(f.select("cc.exe").is_err());
    fs::remove_dir(bin).unwrap();
}
