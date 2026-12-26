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
            "schema": "onzoa.tool/v4", "tool": TOOL, "version": "1.3.0",
            "platformTargetId": PLATFORM_TARGET_ID,
            "metadata": {"sdk": "demo"},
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
fn short_id_selects_latest_release_and_checks_only_the_requested_path() {
    let f = Fixture::new();
    fs::create_dir(f.directory.with_file_name("1.2.0")).unwrap();
    for name in ["cc.exe", "ld.exe"] {
        let selected = f.select(&format!("SDK Tools/{name}")).unwrap();
        assert_eq!(selected.root(), fs::canonicalize(&f.directory).unwrap());
        assert_eq!(selected.executable_path().file_name().unwrap(), name);
    }
    assert!(f.select("cc.exe").is_err());
    let cc = f.directory.join("SDK Tools/cc.exe");
    fs::write(&cc, b"badexe").unwrap();
    // Entry selection checks the path, not the installed file contents.
    assert!(f.select("SDK Tools/cc.exe").is_ok());
    fs::write(&cc, b"").unwrap();
    assert!(f.select("SDK Tools/cc.exe").is_err());
    fs::remove_file(cc).unwrap();
    assert!(f.select("SDK Tools/cc.exe").is_err());
    assert!(f.select("SDK Tools/ld.exe").is_ok());
}

#[test]
fn manifest_identity_and_inventory_are_strict() {
    let mut f = Fixture::new();
    let original = f.release.clone();
    for (key, value) in [
        ("/version", json!("1.2.0")),
        ("/platformTargetId", json!("other")),
        ("/schema", json!("onzoa.tool/v3")),
        ("/metadata", json!(null)),
        ("/inventory/sha256", json!("X".repeat(64))),
        ("/inventory/fileCount", json!(0)),
        ("/inventory/totalLength", json!(0)),
        ("/inventory/schema", json!("other")),
        ("/schema", json!("onzoa.tool/v2")),
    ] {
        f.release = original.clone();
        *f.release.pointer_mut(key).unwrap() = value;
        assert!(f.select("SDK Tools/cc.exe").is_err(), "{key}");
    }
    f.release = original.clone();
    f.release["executables"] = json!({"cc.exe":"SDK Tools/cc.exe"});
    assert!(f.select("SDK Tools/cc.exe").is_err());
    f.release = original;
    f.release["inventory"]["extra"] = json!(false);
    assert!(f.select("SDK Tools/cc.exe").is_err());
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
    assert_eq!(selected.executable_length(), 3);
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
        assert!(f.select("SDK Tools/cc.exe").is_err());
    }
    for bad in ["_", "_/", "_/MSVC", "_/../a", "_/a/b", "_/nul", "_/.", "_/a\\b", "a/b"] {
        assert!(ToolId::parse(bad).is_err(), "{bad}");
    }
}

#[test]
fn paths_are_relative_to_the_release_and_cannot_use_device_names_or_aliases() {
    for path in ["", ".", "../a", "a\\b", "/a", "x//y", "c:/x", "a:b", "nul.exe",
                 "x./y", "COM1", "X~1/a", "ONZOA.TOOL.JSON", "x/./a", "a /b", "foo/"] {
        assert!(validate_executable_path(path).is_err(), "{path}");
    }
}

#[test]
fn running_uses_the_skill_path_without_a_manifest_and_cannot_fall_back() {
    let f = Fixture::new();
    let tree = f.root.join("admin/tree/sample");
    fs::create_dir_all(tree.join("compile")).unwrap();
    fs::write(tree.join("compile/skill.toml"), r#"schema = "onzoa.skill/v4"
tool = "_/sample_x64"
version = "1.*"
executable = "SDK Tools/cc.exe"
arguments = []
"#).unwrap();
    let node = SkillTree::open(tree).unwrap().find("compile").unwrap();
    let run = || InstalledTools::locate(&f.root, node.declaration(), PLATFORM_TARGET_ID);
    assert_eq!(run().unwrap().executable_length(), 6);
    fs::write(f.directory.join(TOOL_MANIFEST_NAME), b"bad").unwrap();
    assert!(run().is_ok());
    #[cfg(windows)]
    {
        let bin = f.directory.join("SDK Tools");
        let target = f.root.join("outside");
        fs::rename(&bin, &target).unwrap();
        create_junction(&bin, &target);
        assert!(run().is_err());
        fs::remove_dir(&bin).unwrap();
        fs::rename(&target, &bin).unwrap();
    }
    fs::create_dir(f.directory.with_file_name("1.4.0")).unwrap();
    assert!(run().unwrap_err().contains("1.4.0"));
}

#[test]
fn host_requires_its_single_fixed_entry() {
    let mut f = Fixture::new();
    f.release["tool"] = json!("onzoa/core/host");
    f.directory = tool_platform_root(&f.root, "onzoa/core/host").join("1.3.0");
    fs::create_dir_all(&f.directory).unwrap();
    assert!(f.select("onzoa-host.exe").unwrap_err().contains("inline onzoa-host.exe"));
    f.release["inventory"]["fileCount"] = json!(1);
    fs::write(f.directory.join("wrong.exe"), b"wrong").unwrap();
    assert!(f.select("onzoa-host.exe").is_err());
    assert!(ToolManifest::read(&f.directory, PLATFORM_TARGET_ID).is_err());
    fs::rename(f.directory.join("wrong.exe"), f.directory.join("onzoa-host.exe")).unwrap();
    assert!(f.select("onzoa-host.exe").is_ok());
    assert!(f.select("wrong.exe").is_err());
}

#[cfg(windows)]
#[test]
fn short_release_subdirectory_cannot_be_a_junction() {
    let f = Fixture::new();
    let target = f.root.join("outside");
    let bin = f.directory.join("SDK Tools");
    fs::rename(&bin, &target).unwrap();
    create_junction(&bin, &target);
    assert!(f.select("SDK Tools/cc.exe").is_err());
    fs::remove_dir(bin).unwrap();
}
