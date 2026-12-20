use super::*;
use crate::SkillTree;
use std::time::{SystemTime, UNIX_EPOCH};

const PLATFORM_TARGET_ID: &str = "x86_64-pc-windows-msvc";
const TEST_ONZOA_ROOT_VARIABLE: &str = "ONZOA_TEST_ONZOA_ROOT";
const TEST_DEV_VERSION_VARIABLE: &str = "ONZOA_TEST_DEV_VERSION";
const TEST_HELLOWORLD_VERSION_VARIABLE: &str = "ONZOA_TEST_HELLOWORLD_VERSION";
const TEST_PLATFORM_TARGET_VARIABLE: &str = "ONZOA_TEST_PLATFORM_TARGET_ID";

#[test]
fn repository_skill_selects_highest_verified_tool_release() {
    let onzoa_root = temporary_onzoa_root("highest");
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
        "1.4.2",
        "onzoa-dev.exe",
        b"highest-one",
    ))
    .unwrap();
    write_release(
        &onzoa_root,
        "onzoa/core/dev",
        "2.0.0",
        "onzoa-dev.exe",
        b"two",
    );

    let tree_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../trees/core");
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
    assert_eq!(selected.version().to_string(), "1.4.2");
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
    assert_eq!(selected.executable_length(), 11);
    assert_eq!(
        selected.executable_sha256(),
        sha256_file(selected.executable_path()).unwrap()
    );

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[test]
fn exact_and_minor_selectors_choose_only_matching_versions() {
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
fn corrupt_highest_release_fails_instead_of_falling_back() {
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
    fs::write(corrupt_root.join("dev.exe"), b"evil!-new").unwrap();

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
    assert!(error.contains("SHA-256"), "{error}");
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
fn invalid_platform_directory_members_are_rejected() {
    let onzoa_root = temporary_onzoa_root("invalid-member");
    write_release(&onzoa_root, "onzoa/core/dev", "1.0.0", "dev.exe", b"dev");
    let platform_root = tool_platform_root(&onzoa_root, "onzoa/core/dev");
    fs::create_dir(platform_root.join("latest")).unwrap();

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
        error.contains("invalid Tool Release version directory"),
        "{error}"
    );

    fs::remove_dir_all(onzoa_root).unwrap();
}

#[cfg(windows)]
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

#[cfg(windows)]
#[test]
#[ignore = "requires Windows Bootstrap to materialize repository Tool Releases"]
fn isolated_installed_helloworld_skill_runs() {
    let onzoa_root = PathBuf::from(
        std::env::var_os(TEST_ONZOA_ROOT_VARIABLE)
            .unwrap_or_else(|| panic!("{TEST_ONZOA_ROOT_VARIABLE} is required")),
    );
    let platform_target_id = std::env::var(TEST_PLATFORM_TARGET_VARIABLE)
        .unwrap_or_else(|_| panic!("{TEST_PLATFORM_TARGET_VARIABLE} is required"));
    let expected_version = std::env::var(TEST_HELLOWORLD_VERSION_VARIABLE)
        .unwrap_or_else(|_| panic!("{TEST_HELLOWORLD_VERSION_VARIABLE} is required"));
    let skill = SkillTree::open(onzoa_root.join("admin").join("trees").join("core"))
        .unwrap()
        .find("helloworld")
        .unwrap();
    let declaration = skill.declaration();
    let selected = InstalledTools::open(&onzoa_root)
        .unwrap()
        .select(
            declaration.tool(),
            declaration.version(),
            &platform_target_id,
            declaration.executable(),
        )
        .unwrap();
    assert_eq!(selected.version().to_string(), expected_version);

    let output = std::process::Command::new(selected.executable_path())
        .args(declaration.arguments())
        .current_dir(selected.root())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(String::from_utf8(output.stdout).unwrap(), "Hello, World!\n");
}

#[cfg(windows)]
#[test]
#[ignore = "requires Windows Bootstrap to materialize repository Tool Releases"]
fn isolated_installed_dev_skill_runs_and_writes_export() {
    let onzoa_root = PathBuf::from(
        std::env::var_os(TEST_ONZOA_ROOT_VARIABLE)
            .unwrap_or_else(|| panic!("{TEST_ONZOA_ROOT_VARIABLE} is required")),
    );
    let platform_target_id = std::env::var(TEST_PLATFORM_TARGET_VARIABLE)
        .unwrap_or_else(|_| panic!("{TEST_PLATFORM_TARGET_VARIABLE} is required"));
    let expected_version = std::env::var(TEST_DEV_VERSION_VARIABLE)
        .unwrap_or_else(|_| panic!("{TEST_DEV_VERSION_VARIABLE} is required"));
    let skill = SkillTree::open(onzoa_root.join("admin").join("trees").join("core"))
        .unwrap()
        .find("dev/bun/mode")
        .unwrap();
    let declaration = skill.declaration();
    let selected = InstalledTools::open(&onzoa_root)
        .unwrap()
        .select(
            declaration.tool(),
            declaration.version(),
            &platform_target_id,
            declaration.executable(),
        )
        .unwrap();
    assert_eq!(selected.version().to_string(), expected_version);

    let user_home = temporary_user_home("installed-skill");
    let output = std::process::Command::new(selected.executable_path())
        .args(declaration.arguments())
        .arg("managed")
        .env(crate::USER_HOME_ENVIRONMENT_VARIABLE, &user_home)
        .current_dir(selected.root())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(String::from_utf8(output.stdout).unwrap(), "managed\n");
    assert_eq!(
        fs::read_to_string(user_home.join("export/dev/bun/mode/mode.json")).unwrap(),
        concat!(
            "{\n",
            "  \"schema\": \"onzoa.dev-bun-mode/v1\",\n",
            "  \"mode\": \"managed\"\n",
            "}\n"
        )
    );

    fs::remove_dir_all(user_home).unwrap();
}

fn temporary_onzoa_root(label: &str) -> PathBuf {
    let unique = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let onzoa_root = std::env::temp_dir().join(format!(
        "onzoa-installed-tools-{label}-{}-{unique}",
        std::process::id()
    ));
    fs::create_dir_all(onzoa_root.join("admin").join("tools")).unwrap();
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
    let sha256 = sha256_file(&executable_path).unwrap();
    fs::write(
        release_root.join(TOOL_MANIFEST_NAME),
        format!(
            concat!(
                "{{\n",
                "  \"schema\": \"onzoa.tool/v1\",\n",
                "  \"tool\": \"{}\",\n",
                "  \"version\": \"{}\",\n",
                "  \"platformTargetId\": \"{}\",\n",
                "  \"executable\": {{\n",
                "    \"name\": \"{}\",\n",
                "    \"length\": {},\n",
                "    \"sha256\": \"{}\"\n",
                "  }}\n",
                "}}\n"
            ),
            tool,
            version,
            PLATFORM_TARGET_ID,
            executable_name,
            executable.len(),
            sha256
        ),
    )
    .unwrap();
    release_root
}

fn tool_platform_root(onzoa_root: &Path, tool: &str) -> PathBuf {
    let mut root = onzoa_root.join("admin").join("tools");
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
