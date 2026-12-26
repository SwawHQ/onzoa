use super::*;

const CALLER_CWD: &str = r"D:\资料 空格\${LABEL}";

fn resolve(home: &Path) -> Result<Variables, String> {
    VariableScope::load(home, CALLER_CWD, Some("demo"), Some("one/two"), Some("abc"))?.resolve()
}

#[test]
fn variables_are_scoped_and_late_bound() {
    let home = temporary_tree("var");
    let tree = home.join("tree/demo");
    let node = tree.join("one/two");
    fs::create_dir_all(&node).unwrap();
    for (dir, body) in [
        (&home, "LABEL = 'home'\nPAIR = '${LABEL} / ${LOCAL}'"),
        (&tree, "[LABEL]\nvalue = 'tree'\nexport = false\ndescription = 'tree label'"),
        (&tree.join("one"), "[LOCAL]\nvalue = 'shared'\nexport = false"),
        (&node, "LABEL = 'node'"),
    ] {
        fs::write(dir.join("var.toml"), format!("schema = 'onzoa.var/v1'\n{body}\n")).unwrap();
    }
    SkillTree::open(&tree).unwrap().validate().unwrap();
    let values = resolve(&home).unwrap();
    assert_eq!(values.0["PAIR"].value, "node / shared");
    assert!(values.0["PAIR"].export);
    assert!(values.0["LABEL"].export);
    assert!(values.0["LABEL"].description.is_empty());
    assert!(!values.0["LOCAL"].export);
    assert_eq!(values.0["ONZOA_SKILL_PATH"].value, "one/two");
    let cwd = &values.0["ONZOA_CWD"];
    assert!(cwd.export && cwd.expression.is_none());
    assert_eq!(cwd.value, CALLER_CWD);
    assert_eq!(values.expand_argument("${ONZOA_CWD}").unwrap(), CALLER_CWD);
    assert_eq!(Path::new(&values.0["ONZOA_SKILL"].value), node);
    assert_eq!(Path::new(&values.0["ONZOA_WORK"].value), home.join("run/abc/demo/one/two"));
    assert_eq!(values.expand_argument("a=${PAIR} ${LOCAL}").unwrap(), "a=node / shared shared");
    assert_eq!(values.expand_argument("$${LABEL}").unwrap(), "${LABEL}");
    assert!(values.expand_argument("${PATH}").is_err());
    assert!(values.expand_argument("${LABEL").is_err());
    assert!(!home.join("run").exists());
    fs::remove_dir_all(home).unwrap();
}

#[test]
fn reference_depth_is_independent_of_name_order_and_cached_branches() {
    let home = temporary_tree("var-depth");
    fs::create_dir_all(home.join("tree/demo/one/two")).unwrap();
    let file = home.join("var.toml");
    for reverse in [false, true] {
        let mut names: Vec<_> = (0..32).map(|i| format!("X{i:02}")).collect();
        if reverse {
            names.reverse();
        }
        let mut body = String::from("schema = 'onzoa.var/v1'\n");
        for pair in names.windows(2) {
            body.push_str(&format!("{} = '${{{}}}'\n", pair[0], pair[1]));
        }
        body.push_str(&format!("{} = 'ok'\n", names[31]));
        fs::write(&file, &body).unwrap();
        assert_eq!(resolve(&home).unwrap().0[&names[0]].value, "ok");

        // A is evaluated before X, Z after it. The shorter branch comes last.
        for root in ["A", "Z"] {
            let extra = format!("{root} = '${{{}}} ${{{}}}'", names[0], names[31]);
            fs::write(&file, format!("{body}{extra}")).unwrap();
            let error = resolve(&home).err().expect("33 variables must exceed the limit");
            assert!(error.contains("variable reference depth exceeds 32"), "{error}");
        }
    }
    fs::remove_dir_all(home).unwrap();
}

#[test]
fn invalid_definitions_are_rejected_and_never_read_the_environment() {
    let home = temporary_tree("bad-var");
    let node = home.join("tree/demo/one/two");
    fs::create_dir_all(&node).unwrap();
    let file = node.join("var.toml");
    for body in [
        "ONZOA_ROOT = 'fake'",
        "ONZOA_CWD = 'fake'",
        "x = 'lowercase'",
        "X = 12",
        "X = true",
        "X = ['value']",
        "X = 'short'\n[X]\nvalue = 'full'",
        "[ONZOA_ROOT]\nvalue = 'fake'",
        "[x]\nvalue = 'lowercase'",
        "[X]\nvalue = 12",
        "[X]\nvalue = 'unknown'\ntypo = false",
        "[X]\nbuiltin = true",
        "[X]\nvalue = '${PATH}'",
        "[X]\nvalue = '${Y}'\n[Y]\nvalue = '${X}'",
        "[X]\nvalue = '${X}'",
        "[X]\nvalue = '${}'",
    ] {
        fs::write(&file, format!("schema = 'onzoa.var/v1'\n{body}\n")).unwrap();
        assert!(resolve(&home).is_err(), "{body}");
    }
    fs::write(&file, "schema = 'onzoa.var/v2'").unwrap();
    assert!(resolve(&home).is_err());
    fs::remove_file(&file).unwrap();
    fs::create_dir(&file).unwrap();
    assert!(resolve(&home).is_err());
    fs::remove_dir_all(home).unwrap();
}
