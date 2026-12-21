use super::*;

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

#[test]
#[ignore = "requires installed Windows Bootstrap toolchain payloads"]
fn isolated_installed_toolchain_entries() {
    let root = std::env::var_os("ONZOA_TEST_TOOLCHAIN_ROOT").unwrap();
    let tools = InstalledTools::open(root).unwrap();
    let mut roots = std::collections::HashSet::new();
    for (tool, variable, names) in [
        ("rust", "ONZOA_TEST_RUST_VERSION", &["cargo.exe", "rustc.exe", "rustdoc.exe"][..]),
        ("msvc", "ONZOA_TEST_MSVC_VERSION", &["cl.exe", "link.exe", "lib.exe", "rc.exe"][..]),
    ] {
        let version = std::env::var(variable).unwrap();
        let id = ToolId::parse(format!("onzoa/toolchain/{tool}")).unwrap();
        for name in names {
            let selected = tools.select(
                &id,
                VersionSelector::parse(&version).unwrap(),
                PLATFORM_TARGET_ID,
                name,
            ).unwrap();
            assert!(selected.metadata().unwrap().contains_key("definitionId"));
            assert_ne!(selected.root(), selected.payload_root());
            assert!(selected.executable_path().starts_with(selected.payload_root()));
            roots.insert(selected.payload_root().to_owned());
        }
    }
    assert_eq!(roots.len(), 2);
}
