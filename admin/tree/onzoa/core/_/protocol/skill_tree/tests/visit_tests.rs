use super::*;

#[test]
fn visits_only_the_requested_scope_and_checks_the_declared_script() {
    let home = temporary_tree("visit");
    let tree = home.join("tree/demo");
    let node = tree.join("parent");
    fs::create_dir_all(node.join("_/private")).unwrap();
    fs::write(node.join("_/private/skill.toml"), "invalid").unwrap();
    fs::write(node.join("var.toml"), "never parsed").unwrap();
    fs::write(node.join("help.md"), "").unwrap();
    fs::write(
        node.join("skill.toml"),
        concat!(
            "schema = \"onzoa.skill/v4\"\n",
            "tool = \"demo/core/dev\"\nversion = \"1.*\"\n",
            "executable = \"dev.exe\"\narguments = []\nscript = \"main.ps1\"\n",
        ),
    ).unwrap();
    write_skill(&node.join("_make"), "demo/core/dev", "1.*", "dev.exe", &[]);
    write_skill(&tree.join("other"), "demo/core/dev", "1.*", "dev.exe", &[]);
    fs::create_dir_all(home.join("tree/BadName")).unwrap();

    for present in [false, true] {
        if present {
            fs::write(node.join("_/main.ps1"), "throw 'never run'").unwrap();
        }
        let mut found = Vec::new();
        SkillTree::visit_skills(&home, Some("demo"), Some("parent"), |path, skill| {
            found.push((path.to_owned(), skill.is_ok()));
            Ok(())
        }).unwrap();
        assert_eq!(found, [
            ("demo/parent".to_owned(), present),
            ("demo/parent/_make".to_owned(), true),
        ]);
    }
    assert!(SkillTree::visit_skills(&home, None, None, |_, _| Ok(())).is_err());
    assert!(SkillTree::visit_skills(&home, Some("demo"), Some("parent/_"), |_, _| Ok(())).is_err());
    fs::remove_dir_all(home).unwrap();
}

#[test]
fn depth_is_bounded_even_when_starting_inside_a_tree() {
    let home = temporary_tree("visit-depth");
    let root = home.join("tree/demo");
    let deepest = root.join("a/".repeat(MAXIMUM_TREE_DEPTH));
    fs::create_dir_all(&deepest).unwrap();
    SkillTree::visit_skills(&home, None, None, |_, _| Ok(())).unwrap();
    fs::create_dir(deepest.join("b")).unwrap();
    let error = SkillTree::visit_skills(&home, Some("demo"), Some("a"), |_, _| Ok(()))
        .unwrap_err();
    assert!(error.contains("exceeds"), "{error}");
    fs::remove_dir_all(home).unwrap();
}

#[cfg(windows)]
#[test]
fn user_and_tree_checks_refuse_junctions() {
    let home = temporary_tree("visit-link");
    let tree = home.join("tree/demo");
    let outside = temporary_tree("visit-target");
    fs::create_dir_all(&tree).unwrap();
    create_junction(&tree.join("link"), &outside);
    assert!(SkillTree::visit_skills(&home, Some("demo"), None, |_, _| Ok(())).is_err());
    fs::remove_dir(tree.join("link")).unwrap();
    create_junction(&home.join("tree/link"), &outside);
    assert!(SkillTree::visit_skills(&home, None, None, |_, _| Ok(())).is_err());
    fs::remove_dir_all(home).unwrap();
    fs::remove_dir_all(outside).unwrap();
}
