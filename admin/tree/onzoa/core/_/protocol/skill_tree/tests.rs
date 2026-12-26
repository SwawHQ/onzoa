use super::*;
use std::time::{SystemTime, UNIX_EPOCH};

mod help_tests;
mod script_tests;
mod variable_tests;
mod visit_tests;

#[test]
fn repository_skill_tree_is_valid_and_skills_select_tools_directly() {
    let user_home = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../..");
    let skill_tree = SkillTree::open_core(user_home).unwrap();
    skill_tree.validate().unwrap();

    for (skill_path, tool, executable, arguments) in [
        (
            "helloworld",
            "onzoa/templates/helloworld",
            "helloworld.exe",
            &[][..],
        ),
        (
            "dev/bun/mode",
            "onzoa/core/dev",
            "onzoa-dev.exe",
            &["dev/bun/mode"][..],
        ),
        (
            "admin/tool/sync",
            "onzoa/core/admin",
            "onzoa-admin.exe",
            &["tool", "sync"][..],
        ),
        (
            "admin/user/create",
            "onzoa/core/admin",
            "onzoa-admin.exe",
            &["user", "create"][..],
        ),
    ] {
        let node = skill_tree.find(skill_path).unwrap();
        assert_eq!(node.path(), skill_path);
        assert_eq!(node.declaration().tool().as_str(), tool);
        assert_eq!(node.declaration().version().to_string(), env!("CARGO_PKG_VERSION"));
        assert_eq!(node.declaration().executable(), executable);
        assert_eq!(node.declaration().arguments(), arguments);
    }
    assert!(skill_tree.find("dev/setup").is_err());
}

#[test]
fn skill_declarations_reject_legacy_schema_and_module_field_independently() {
    let root = temporary_tree("legacy-declaration");
    let node = root.join("hello");
    write_skill(&node, "onzoa/templates/helloworld", "1.*", "helloworld.exe", &[]);
    let path = node.join(SKILL_DOCUMENT_NAME);
    let current = fs::read_to_string(&path).unwrap();
    let tree = SkillTree::open(&root).unwrap();
    tree.find("hello").unwrap();

    for legacy in [
        current.replace("onzoa.skill/v2", "swaw.harness.skill/v2"),
        current.replace("tool =", "module ="),
    ] {
        fs::write(&path, legacy).unwrap();
        assert!(tree.find("hello").is_err());
        assert!(tree.validate().is_err());
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn core_skill_tree_requires_canonical_fixed_directory_names() {
    for (relative_root, expected_error) in [
        ("Tree/core", "non-canonical Skill trees directory name 'Tree'"),
        ("tree/Core", "non-canonical Core Skill Tree name 'Core'"),
    ] {
        let user_home = temporary_tree("core-root-case");
        fs::create_dir_all(user_home.join(relative_root)).unwrap();

        let error = SkillTree::open_core(&user_home).unwrap_err();
        assert!(error.contains(expected_error), "{error}");

        fs::remove_dir_all(user_home).unwrap();
    }
}

#[test]
fn semantic_version_selectors_are_small_and_deterministic() {
    let versions = [
        Version::parse("1.0.0").unwrap(),
        Version::parse("1.2.4").unwrap(),
        Version::parse("1.3.0").unwrap(),
        Version::parse("2.0.0").unwrap(),
    ];
    for (selector, expected) in [
        ("1.2.4", "1.2.4"),
        ("1.2.*", "1.2.4"),
        ("1.*", "1.3.0"),
        ("2.*", "2.0.0"),
    ] {
        let selected = VersionSelector::parse(selector)
            .unwrap()
            .select_highest(versions)
            .unwrap();
        assert_eq!(selected.to_string(), expected);
    }
    for invalid in ["", "1", "1.2", "01.2.3", "1.02.*", "0.*", "0.2.*", "^1.2"] {
        assert!(VersionSelector::parse(invalid).is_err(), "{invalid}");
    }
}

#[test]
fn unsafe_paths_and_skill_documents_are_rejected() {
    let root = temporary_tree("invalid-skill");
    write_skill(
        &root.join("dev/setup"),
        "onzoa/core/dev",
        "1.*",
        "onzoa-dev.exe",
        &["dev/setup"],
    );
    let skill_tree = SkillTree::open(&root).unwrap();
    for skill_path in [
        "",
        "../dev",
        "/dev",
        "DEV",
        "dev/Setup",
        "dev\\setup",
        "dev//setup",
    ] {
        assert!(skill_tree.find(skill_path).is_err(), "{skill_path}");
    }

    for (tool, version, executable) in [
        ("onzoa/dev", "1.*", "dev.exe"),
        ("onzoa/core/dev/extra", "1.*", "dev.exe"),
        ("Onzoa/core/dev", "1.*", "dev.exe"),
        ("onzoa/core/dev", "0.*", "dev.exe"),
        ("onzoa/core/dev", "1.02.*", "dev.exe"),
        ("onzoa/core/dev", "1.*", "../dev.exe"),
    ] {
        write_skill(&root.join("dev/setup"), tool, version, executable, &[]);
        let skill_tree = SkillTree::open(&root).unwrap();
        assert!(skill_tree.find("dev/setup").is_err(), "{tool}");
    }

    fs::write(
        root.join("dev/setup").join(SKILL_DOCUMENT_NAME),
        "schema = \"onzoa.skill/v2\"\ntool = \"onzoa/core/dev\"\nversion = \"1.*\"\nexecutable = \"dev.exe\"\narguments = []\nextra = true\n",
    )
    .unwrap();
    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.find("dev/setup").is_err());

    fs::write(
        root.join("dev/setup").join(SKILL_DOCUMENT_NAME),
        "schema = \"onzoa.skill/v1\"\ntool = \"onzoa/core/dev\"\nversion = \"1.*\"\nexecutable = \"dev.exe\"\narguments = []\n",
    )
    .unwrap();
    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.find("dev/setup").is_err());

    fs::write(
        root.join("dev/setup").join(SKILL_DOCUMENT_NAME),
        "schema = [\n",
    )
    .unwrap();
    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.find("dev/setup").is_err());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn executable_skill_nodes_can_contain_child_skills() {
    let root = temporary_tree("node-shape");
    write_skill(
        &root.join("dev/setup"),
        "onzoa/core/dev",
        "1.*",
        "dev.exe",
        &["dev/setup"],
    );
    write_skill(
        &root.join("dev/setup/check"),
        "onzoa/core/dev",
        "1.*",
        "dev.exe",
        &["dev/setup/check"],
    );

    let skill_tree = SkillTree::open(&root).unwrap();
    skill_tree.validate().unwrap();
    skill_tree.find("dev/setup").unwrap();
    skill_tree.find("dev/setup/check").unwrap();

    for legacy_name in [
        "skill.json",
        "swaw-harness.facet.json",
        "swaw-harness.resource.json",
        "swaw-harness.executable.json",
    ] {
        let legacy_path = root.join("dev/setup").join(legacy_name);
        fs::write(&legacy_path, "{}\n").unwrap();
        assert!(skill_tree.validate().is_err(), "{legacy_name}");
        assert!(skill_tree.find("dev/setup").is_err(), "{legacy_name}");
        fs::remove_file(legacy_path).unwrap();
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn legacy_json_does_not_declare_a_skill() {
    let root = temporary_tree("legacy-json");
    let skill_directory = root.join("dev/setup");
    fs::create_dir_all(&skill_directory).unwrap();
    fs::write(
        skill_directory.join("skill.json"),
        "{\"schema\":\"onzoa.skill/v1\",\"tool\":\"onzoa/core/dev\",\"version\":\"1.*\",\"executable\":\"dev.exe\",\"arguments\":[]}\n",
    )
    .unwrap();

    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.validate().is_err());
    assert!(skill_tree.find("dev/setup").is_err());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn skill_tree_root_cannot_be_executable() {
    let root = temporary_tree("root-skill");
    write_skill(&root, "onzoa/core/dev", "1.*", "dev.exe", &[]);
    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.validate().is_err());
    fs::remove_dir_all(root).unwrap();
}

#[cfg(windows)]
#[test]
fn reparse_directories_cannot_enter_resolution() {
    let root = temporary_tree("tree-reparse");
    let skill_target = temporary_tree("skill-target");
    write_skill(
        &skill_target.join("setup"),
        "onzoa/core/dev",
        "1.*",
        "dev.exe",
        &[],
    );
    create_junction(&root.join("dev"), &skill_target);
    let skill_tree = SkillTree::open(&root).unwrap();
    assert!(skill_tree.validate().is_err());
    assert!(skill_tree.find("dev/setup").is_err());

    fs::remove_dir(root.join("dev")).unwrap();
    fs::remove_dir_all(root).unwrap();
    fs::remove_dir_all(skill_target).unwrap();

    let user_home = temporary_tree("trees-parent-reparse");
    let trees_target = temporary_tree("trees-parent-target");
    fs::create_dir(trees_target.join("core")).unwrap();
    create_junction(&user_home.join("tree"), &trees_target);
    assert!(SkillTree::open_core(&user_home).is_err());

    fs::remove_dir(user_home.join("tree")).unwrap();
    fs::remove_dir_all(user_home).unwrap();
    fs::remove_dir_all(trees_target).unwrap();
}

#[cfg(windows)]
#[test]
fn direct_resolution_rejects_noncanonical_disk_spelling() {
    let directory_root = temporary_tree("directory-case");
    write_skill(
        &directory_root.join("Dev/setup"),
        "onzoa/core/dev",
        "1.*",
        "dev.exe",
        &[],
    );
    let skill_tree = SkillTree::open(&directory_root).unwrap();
    let error = skill_tree.find("dev/setup").unwrap_err();
    assert!(error.contains("non-canonical Skill directory name 'Dev'"));
    fs::remove_dir_all(directory_root).unwrap();

    let document_root = temporary_tree("document-case");
    let skill_directory = document_root.join("dev/setup");
    fs::create_dir_all(&skill_directory).unwrap();
    fs::write(
        skill_directory.join("Skill.toml"),
        "schema = \"onzoa.skill/v2\"\ntool = \"onzoa/core/dev\"\nversion = \"1.*\"\nexecutable = \"dev.exe\"\narguments = []\n",
    )
    .unwrap();
    let skill_tree = SkillTree::open(&document_root).unwrap();
    let error = skill_tree.find("dev/setup").unwrap_err();
    assert!(error.contains("non-canonical Skill declaration name 'Skill.toml'"));
    fs::remove_dir_all(document_root).unwrap();
}

fn temporary_tree(label: &str) -> PathBuf {
    let unique = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = std::env::temp_dir().join(format!(
        "onzoa-skill-tree-{label}-{}-{unique}",
        std::process::id()
    ));
    fs::create_dir(&root).unwrap();
    root
}

fn write_skill(
    directory: &Path,
    tool: &str,
    version: &str,
    executable: &str,
    arguments: &[&str],
) {
    fs::create_dir_all(directory).unwrap();
    let arguments = arguments
        .iter()
        .map(|argument| format!("\"{argument}\""))
        .collect::<Vec<_>>()
        .join(", ");
    fs::write(
        directory.join(SKILL_DOCUMENT_NAME),
        format!(
            "schema = \"onzoa.skill/v2\"\ntool = \"{tool}\"\nversion = \"{version}\"\nexecutable = \"{executable}\"\narguments = [{arguments}]\n"
        ),
    )
    .unwrap();
}

#[cfg(windows)]
fn create_junction(junction: &Path, target: &Path) {
    let junction = junction.components().collect::<PathBuf>();
    let target = fs::canonicalize(target).unwrap();
    let output = std::process::Command::new("cmd.exe")
        .args(["/d", "/c", "mklink", "/j"])
        .arg(&junction)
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
