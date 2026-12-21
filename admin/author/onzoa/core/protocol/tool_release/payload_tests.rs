use super::*;
use serde_json::{Value, json};

const TOOL: &str = "onzoa/toolchain/sample";
const ID: &str = "4856f575307902a48ac4d07e004f16310a5040e72bfa59d91eb2029d1e4b1ce2";

struct Fixture {
    root: PathBuf,
    logical: PathBuf,
    physical: PathBuf,
    release: Value,
    payload: Value,
}

impl Fixture {
    fn new() -> Self {
        let root = temporary_onzoa_root("payload");
        let logical = tool_platform_root(&root, TOOL).join("1.3.0");
        let physical = root.join("admin/tools/_").join(&ID[..8]);
        fs::create_dir_all(&logical).unwrap();
        fs::create_dir_all(physical.join("SDK Tools")).unwrap();
        let files: Vec<_> = ["cc.exe", "ld.exe"].iter().map(|name| {
            let path = format!("SDK Tools/{name}");
            fs::write(physical.join(&path), name).unwrap();
            json!({"path": path, "length": name.len(), "sha256": sha256_file(&physical.join(path)).unwrap()})
        }).collect();
        let release = json!({
            "schema": "onzoa.tool/v2", "tool": TOOL, "version": "1.3.0",
            "platformTargetId": PLATFORM_TARGET_ID,
            "payload": {"locator": &ID[..8], "payloadId": ID},
            "metadata": {"sdk": "demo"},
            "executables": {"cc.exe":"SDK Tools/cc.exe", "ld.exe":"SDK Tools/ld.exe"},
            "criticalFiles": files
        });
        let payload = json!({
            "schema": "onzoa.tool-payload/v1", "payloadId": ID, "hint": "demo",
            "platformTargetId": PLATFORM_TARGET_ID,
            "inventory": {"schema":"onzoa.file-inventory/v1", "fileCount":2,
                          "totalLength":12, "sha256":"a".repeat(64)}
        });
        Self { root, logical, physical, release, payload }
    }

    fn select(&self, name: &str) -> Result<ResolvedToolRelease, String> {
        fs::write(self.logical.join(TOOL_MANIFEST_NAME), self.release.to_string()).unwrap();
        fs::write(self.physical.join("onzoa.payload.json"), self.payload.to_string()).unwrap();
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
    fs::write(f.physical.join("SDK Tools/cc.exe"), b"badexe").unwrap();
    assert!(f.select("cc.exe").is_err());
    assert!(f.select("ld.exe").is_ok());
    fs::create_dir(f.logical.join("extra")).unwrap();
    assert!(f.select("ld.exe").is_err());
}

#[test]
fn both_manifests_and_all_bindings_are_strict() {
    let mut f = Fixture::new();
    let original = f.release.clone();
    for (key, value) in [
        ("/version", json!("1.2.0")),
        ("/platformTargetId", json!("other")),
        ("/payload/locator", json!("abcdef0")),
        ("/payload/payloadId", json!(format!("{}{}", &ID[..8], "b".repeat(56)))),
        ("/executables/ld.exe", json!("undeclared.exe")),
        ("/criticalFiles/1/path", json!("SDK Tools/cc.exe")),
        ("/metadata", json!(null)),
    ] {
        f.release = original.clone();
        *f.release.pointer_mut(key).unwrap() = value;
        assert!(f.select("cc.exe").is_err(), "{key}");
    }
    f.release = original;
    let original = f.payload.clone();
    for (key, value) in [
        ("/platformTargetId", json!("other")),
        ("/inventory/sha256", json!("b".repeat(64))),
        ("/payloadId", json!("c".repeat(64))),
        ("/schema", json!("other")),
    ] {
        f.payload = original.clone();
        *f.payload.pointer_mut(key).unwrap() = value;
        assert!(f.select("cc.exe").is_err(), "{key}");
    }
    f.payload = original;
    f.payload["extra"] = json!(false);
    assert!(f.select("cc.exe").is_err());
}

#[test]
fn invalid_paths_are_rejected_even_for_unselected_entries() {
    let mut f = Fixture::new();
    for path in ["../a", "a\\b", "/a", "x//y", "c:/x", "a:b", "nul.exe", "x./y", "COM1", "X~1/a"] {
        f.release["criticalFiles"][1]["path"] = json!(path);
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
    assert!(f.select("cc.exe").unwrap_err().contains("inline v1"));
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
