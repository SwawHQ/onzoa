use super::*;

const SKILL: &str = r#"schema = "onzoa.skill/v3"
tool = "onzoa/core/dev"
version = "1.*"
executable = "onzoa-dev.exe"
arguments = ["dev/windows-powershell"]
script = "lib/main.ps1"
"#;

#[test]
fn repository_onzoa_tree_exposes_the_windows_bootstrap() {
    let home = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../..");
    let tree = SkillTree::open_named(home, "onzoa").unwrap();
    tree.validate().unwrap();
    let help = tree.describe_help(None, 64, HelpLanguage::English).unwrap();
    for path in [
        "bootstrap/windows", "core/host/_make", "core/admin/_make", "core/dev/_make",
        "core/user/_make", "toolchain/windows/_make", "toolchain/windows/run",
        "toolchain/windows/rust/_make", "toolchain/windows/msvc/_make",
        "toolchain/windows/rust/verify", "toolchain/windows/msvc/verify",
    ] {
        let node = tree.find(path).unwrap();
        assert_eq!(node.declaration().version().to_string(), env!("CARGO_PKG_VERSION"), "{path}");
        assert_eq!(node.declaration().script(), Some("main.ps1"));
        let info = tree.describe_help(Some(path), 1, HelpLanguage::English).unwrap();
        assert!(info.callable());
    }
    for old in ["setup", "rust/install", "msvc/install"] {
        assert!(tree.find(&format!("toolchain/windows/{old}")).is_err());
    }
    let bootstrap = &help.children()[0];
    assert_eq!(bootstrap.skill_path(), Some("bootstrap"));
    assert!(bootstrap.children()[0].callable());
    let node = tree.find("bootstrap/windows").unwrap();
    assert_eq!(node.script_path().unwrap(), tree.root().join("bootstrap/windows/_/main.ps1"));
}

#[test]
fn implementation_contents_are_private_to_the_node() {
    let home = temporary_tree("script");
    let root = home.join("tree/demo");
    let node = root.join("hello");
    fs::create_dir_all(node.join("_/lib")).unwrap();
    fs::write(node.join("skill.toml"), SKILL).unwrap();
    for directory in [root.join("_/core"), node.join("_/Private Sources")] {
        fs::create_dir_all(&directory).unwrap();
        fs::write(directory.join("skill.toml"), "invalid").unwrap();
    }
    for name in ["_", "Demo", "../demo", "demo/hello"] {
        assert!(SkillTree::open_named(&home, name).is_err());
    }
    let tree = SkillTree::open_named(&home, "demo").unwrap();
    let help = tree.describe_help(None, 64, HelpLanguage::English).unwrap();
    assert_eq!(help.children().len(), 1);
    assert!(help.children()[0].children().is_empty());
    assert!(tree.describe_help(Some("_/core"), 1, HelpLanguage::English).is_err());
    assert!(tree.find("hello/_/lib").is_err());
    assert!(tree.find("hello").is_err());
    assert!(tree.validate().is_err());

    let script = node.join("_/lib/main.ps1");
    fs::write(&script, "exit 0").unwrap();
    tree.validate().unwrap();
    let skill = tree.find("hello").unwrap();
    assert_eq!(skill.script_path().unwrap(), script.canonicalize().unwrap());
    fs::remove_dir_all(home).unwrap();
}

#[test]
fn script_schema_and_paths_are_strict_even_for_help() {
    let root = temporary_tree("script-schema");
    let node = root.join("hello");
    fs::create_dir(&node).unwrap();
    let tree = SkillTree::open(&root).unwrap();
    let mut invalid = vec![
        SKILL.replace("/v3", "/v2"),
        SKILL.split_once("script =").unwrap().0.to_owned(),
        format!("{SKILL}unknown = true\n"),
    ];
    for path in ["", "..", "../main.ps1", "/file", "d:/file", "a//b", "a/./b", "file:ads",
                 "_make/main.ps1", "nul.ps1", "Main.ps1", r"a\\b"] {
        invalid.push(SKILL.replace("lib/main.ps1", path));
    }
    for document in invalid {
        fs::write(node.join("skill.toml"), &document).unwrap();
        assert!(tree.describe_help(None, 1, HelpLanguage::English).is_err(), "{document}");
    }
    fs::remove_dir_all(root).unwrap();
}

#[cfg(windows)]
#[test]
fn script_resolution_rejects_junctions() {
    let root = temporary_tree("script-junction");
    let node = root.join("hello");
    fs::create_dir_all(node.join("_")).unwrap();
    fs::write(node.join("skill.toml"), SKILL).unwrap();
    let tree = SkillTree::open(&root).unwrap();
    let target = temporary_tree("outside");
    fs::write(target.join("main.ps1"), "exit 0").unwrap();
    let link = node.join("_/lib");
    create_junction(&link, &target);
    assert!(tree.find("hello").is_err());
    assert!(tree.validate().is_err());
    fs::remove_dir(link).unwrap();
    fs::remove_dir_all(root).unwrap();
    fs::remove_dir_all(target).unwrap();
}
