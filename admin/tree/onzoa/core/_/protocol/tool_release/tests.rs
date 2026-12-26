use super::*;
use crate::SkillTree;
use sha2::{Digest, Sha256};
use std::time::{SystemTime, UNIX_EPOCH};

const PLATFORM_TARGET_ID: &str = "x86_64-pc-windows-msvc";
const TEST_ONZOA_ROOT_VARIABLE: &str = "ONZOA_TEST_ONZOA_ROOT";
const TEST_DEV_VERSION_VARIABLE: &str = "ONZOA_TEST_DEV_VERSION";
const TEST_HELLOWORLD_VERSION_VARIABLE: &str = "ONZOA_TEST_HELLOWORLD_VERSION";
const TEST_PLATFORM_TARGET_VARIABLE: &str = "ONZOA_TEST_PLATFORM_TARGET_ID";

#[test]
fn repository_skill_pins_the_workspace_version_even_with_newer_releases() {
    let onzoa_root = temporary_onzoa_root("pinned");
    write_release(
        &onzoa_root,
        "onzoa/core/dev",
        "1.0.0",
        "onzoa-dev.exe",
        b"one",
    );
    let expected_root = fs::canonicalize(write_release(
        &onzoa_root,
        "onzoa/core/dev",
        env!("CARGO_PKG_VERSION"),
        "onzoa-dev.exe",
        b"pinned",
    ))
    .unwrap();
    write_release(
        &onzoa_root,
        "onzoa/core/dev",
        "2.0.0",
        "onzoa-dev.exe",
        b"two",
    );

    let tree_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../core");
    let skill = SkillTree::open(tree_root)
        .unwrap()
        .find("dev/bun/mode")
        .unwrap();
    let declaration = skill.declaration();
    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let selected = installed
        .select(
            declaration.tool(),
            declaration.version(),
            PLATFORM_TARGET_ID,
            declaration.executable(),
        )
        .unwrap();

    assert_eq!(selected.tool(), declaration.tool());
    assert_eq!(selected.version().to_string(), env!("CARGO_PKG_VERSION"));
    assert_eq!(selected.platform_target_id(), PLATFORM_TARGET_ID);
    assert_eq!(selected.root(), expected_root);
    assert_eq!(
        selected.manifest_path(),
        expected_root.join(TOOL_MANIFEST_NAME)
    );
    assert_eq!(
        selected.executable_path(),
        expected_root.join("onzoa-dev.exe")
    );
    assert_eq!(selected.executable_length(), 6);
    let manifest: serde_json::Value =
        serde_json::from_slice(&fs::read(selected.manifest_path()).unwrap()).unwrap();
    assert_eq!(selected.declared_inventory_sha256(), manifest["inventory"]["sha256"]);

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn exact_minor_and_major_selectors_choose_only_matching_versions() {
    let onzoa_root = temporary_onzoa_root("selectors");
    for version in ["1.2.0", "1.2.7", "1.3.0"] {
        write_release(
            &onzoa_root,
            "onzoa/core/dev",
            version,
            "dev.exe",
            version.as_bytes(),
        );
    }
    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let tool = ToolId::parse("onzoa/core/dev").unwrap();

    let major = installed
        .select(
            &tool,
            VersionSelector::parse("1.*").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap();
    assert_eq!(major.version().to_string(), "1.3.0");

    let minor = installed
        .select(
            &tool,
            VersionSelector::parse("1.2.*").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap();
    assert_eq!(minor.version().to_string(), "1.2.7");

    let exact = installed
        .select(
            &tool,
            VersionSelector::parse("1.2.0").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap();
    assert_eq!(exact.version().to_string(), "1.2.0");
    assert!(
        installed
            .select(
                &tool,
                VersionSelector::parse("2.0.0").unwrap(),
                PLATFORM_TARGET_ID,
                "dev.exe",
            )
            .is_err()
    );

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn missing_highest_entry_fails_instead_of_falling_back() {
    let onzoa_root = temporary_onzoa_root("corrupt-highest");
    write_release(
        &onzoa_root,
        "onzoa/core/dev",
        "1.0.0",
        "dev.exe",
        b"valid-old",
    );
    let corrupt_root = write_release(
        &onzoa_root,
        "onzoa/core/dev",
        "1.1.0",
        "dev.exe",
        b"valid-new",
    );
    fs::remove_file(corrupt_root.join("dev.exe")).unwrap();

    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let tool = ToolId::parse("onzoa/core/dev").unwrap();
    let error = installed
        .select(
            &tool,
            VersionSelector::parse("1.*").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap_err();
    assert!(error.contains("1.1.0"), "{error}");

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn manifest_identity_and_executable_selection_must_match() {
    let onzoa_root = temporary_onzoa_root("identity");
    let release_root = write_release(&onzoa_root, "onzoa/core/dev", "1.0.0", "dev.exe", b"dev");
    let manifest_path = release_root.join(TOOL_MANIFEST_NAME);
    let original = fs::read_to_string(&manifest_path).unwrap();
    fs::write(
        &manifest_path,
        original.replace("onzoa/core/dev", "onzoa/core/admin"),
    )
    .unwrap();

    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let tool = ToolId::parse("onzoa/core/dev").unwrap();
    let error = installed
        .select(
            &tool,
            VersionSelector::parse("1.0.0").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap_err();
    assert!(error.contains("does not match selected tool"), "{error}");

    fs::write(&manifest_path, original).unwrap();
    let error = installed
        .select(
            &tool,
            VersionSelector::parse("1.0.0").unwrap(),
            PLATFORM_TARGET_ID,
            "other.exe",
        )
        .unwrap_err();
    assert!(
        error.contains("does not match selected executable"),
        "{error}"
    );

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn unrelated_platform_directory_members_do_not_block_selection() {
    let root = temporary_onzoa_root("extra-members");
    let id = ToolId::parse("onzoa/core/dev").unwrap();
    write_release(&root, id.as_str(), "1.0.0", "dev.exe", b"dev");
    let platform = tool_platform_root(&root, id.as_str());
    for name in ["latest", "backup", "1.00.9", "1.0.2-beta"] {
        fs::create_dir(platform.join(name)).unwrap();
    }
    for name in ["desktop.ini", "1.0.9"] {
        fs::write(platform.join(name), b"extra").unwrap();
    }
    let tools = InstalledTools::open(&root).unwrap();
    for selector in ["1.0.0", "1.*", "1.0.*"] {
        let release = tools.select(&id, VersionSelector::parse(selector).unwrap(),
            PLATFORM_TARGET_ID, "dev.exe").unwrap();
        assert_eq!(release.version().to_string(), "1.0.0");
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn tool_selection_rejects_noncanonical_identity_directory_spelling() {
    let onzoa_root = temporary_onzoa_root("tool-case");
    let release_root = write_release(&onzoa_root, "Onzoa/core/dev", "1.0.0", "dev.exe", b"dev");
    let manifest_path = release_root.join(TOOL_MANIFEST_NAME);
    let manifest = fs::read_to_string(&manifest_path)
        .unwrap()
        .replace("Onzoa/core/dev", "onzoa/core/dev");
    fs::write(manifest_path, manifest).unwrap();

    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let error = installed
        .select(
            &ToolId::parse("onzoa/core/dev").unwrap(),
            VersionSelector::parse("1.*").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap_err();
    assert!(
        error.contains("non-canonical tool identity directory name 'Onzoa'"),
        "{error}"
    );
    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn extra_tool_release_members_are_rejected() {
    let onzoa_root = temporary_onzoa_root("extra-release-member");
    let release_root = write_release(&onzoa_root, "onzoa/core/dev", "1.0.0", "dev.exe", b"dev");
    fs::write(release_root.join("untracked.dll"), b"not in manifest").unwrap();

    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let error = installed
        .select(
            &ToolId::parse("onzoa/core/dev").unwrap(),
            VersionSelector::parse("1.0.0").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap_err();
    assert!(error.contains("membership is invalid"), "{error}");

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[cfg(windows)]
#[test]
fn reparse_release_directories_cannot_enter_selection() {
    let onzoa_root = temporary_onzoa_root("reparse");
    let target_home = temporary_onzoa_root("reparse-target");
    let target_release = write_release(
        &target_home,
        "onzoa/core/dev",
        "1.0.0",
        "dev.exe",
        b"outside",
    );
    let platform_root = tool_platform_root(&onzoa_root, "onzoa/core/dev");
    fs::create_dir_all(&platform_root).unwrap();
    create_junction(&platform_root.join("1.0.0"), &target_release);

    let installed = InstalledTools::open(&onzoa_root).unwrap();
    let error = installed
        .select(
            &ToolId::parse("onzoa/core/dev").unwrap(),
            VersionSelector::parse("1.*").unwrap(),
            PLATFORM_TARGET_ID,
            "dev.exe",
        )
        .unwrap_err();
    assert!(error.contains("non-regular release directory"), "{error}");

    fs::remove_dir(platform_root.join("1.0.0")).unwrap();
    fs::remove_dir_all(onzoa_root).unwrap();
    fs::remove_dir_all(target_home).unwrap();
}

#[path = "manifest_tests.rs"]
mod manifest_tests;

#[cfg(windows)]
#[path = "installed_tests.rs"]
mod installed_tests;

fn temporary_onzoa_root(label: &str) -> PathBuf {
    let unique = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let onzoa_root = std::env::temp_dir().join(format!(
        "onzoa-installed-tools-{label}-{}-{unique}",
        std::process::id()
    ));
    fs::create_dir_all(onzoa_root.join("admin").join("tool")).unwrap();
    onzoa_root
}

fn temporary_user_home(label: &str) -> PathBuf {
    let unique = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let user_home = std::env::temp_dir().join(format!(
        "onzoa-user-home-{label}-{}-{unique}",
        std::process::id()
    ));
    fs::create_dir(&user_home).unwrap();
    user_home
}

fn write_release(
    onzoa_root: &Path,
    tool: &str,
    version: &str,
    executable_name: &str,
    executable: &[u8],
) -> PathBuf {
    let release_root = tool_platform_root(onzoa_root, tool).join(version);
    fs::create_dir_all(&release_root).unwrap();
    let executable_path = release_root.join(executable_name);
    fs::write(&executable_path, executable).unwrap();
    let sha256 = format!("{:x}", Sha256::digest(executable));
    let length = executable.len();
    let record = format!(
        "onzoa.file-inventory/v1\npath={}:{executable_name}\nkind=4:file\ntarget=0:\nlength={}:{length}\nsha256=64:{sha256}\n",
        executable_name.len(), length.to_string().len()
    );
    let digest = format!("{:x}", Sha256::digest(record.as_bytes()));
    let manifest = serde_json::json!({
        "schema": "onzoa.tool/v3", "tool": tool, "version": version,
        "platformTargetId": PLATFORM_TARGET_ID,
        "executables": { (executable_name): executable_name },
        "inventory": {
            "schema": "onzoa.file-inventory/v1", "fileCount": 1,
            "totalLength": executable.len(), "sha256": digest
        }
    });
    fs::write(release_root.join(TOOL_MANIFEST_NAME), manifest.to_string()).unwrap();
    release_root
}

fn tool_platform_root(onzoa_root: &Path, tool: &str) -> PathBuf {
    let mut root = onzoa_root.join("admin").join("tool");
    for segment in tool.split('/') {
        root.push(segment);
    }
    root.join(PLATFORM_TARGET_ID)
}

#[cfg(windows)]
fn create_junction(junction: &Path, target: &Path) {
    let target = fs::canonicalize(target).unwrap();
    let output = std::process::Command::new("cmd.exe")
        .args(["/d", "/c", "mklink", "/j"])
        .arg(junction)
        .arg(&target)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "failed to create junction '{}' -> '{}': stdout='{}', stderr='{}'",
        junction.display(),
        target.display(),
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
