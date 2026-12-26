use std::collections::BTreeMap;
use std::path::Path;

use serde::Deserialize;

use super::{
    MAXIMUM_TREE_DEPTH, SkillTree, assert_regular_directory, document::parse_document,
    parse_skill_path, regular_file_exists,
};
use crate::filesystem::find_exact_child;

mod expand;

pub(super) const DOCUMENT: &str = "var.toml";
const BUILTINS: &str = include_str!("../var.toml");
const MAX_VARIABLES: usize = 256;

#[derive(Deserialize)]
struct Document {
    schema: String,
    #[serde(flatten)]
    definitions: BTreeMap<String, Declaration>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum Declaration {
    Short(String),
    Full(Definition),
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct Definition {
    value: Option<String>,
    #[serde(default)]
    description: String,
    export: Option<bool>,
    builtin: Option<bool>,
    #[serde(skip)]
    source: String,
}

type Definitions = BTreeMap<String, Definition>;

pub struct VariableScope {
    definitions: Definitions,
}

pub struct Variable {
    pub value: String,
    pub expression: Option<String>,
    pub description: String,
    pub source: String,
    pub export: bool,
    depth: usize,
}

pub struct Variables(pub BTreeMap<String, Variable>);

fn valid_name(name: &str) -> bool {
    !name.is_empty() && name.len() <= 128 && !name.as_bytes()[0].is_ascii_digit()
        && name.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')
}

impl Document {
    fn into_definitions(self, embedded: bool) -> Result<Definitions, String> {
        if self.schema != "onzoa.var/v1" {
            return Err("expected onzoa.var/v1".into());
        }
        let mut definitions = Definitions::new();
        for (name, declaration) in self.definitions {
            let def = match declaration {
                Declaration::Short(value) => Definition {
                    value: Some(value),
                    ..Definition::default()
                },
                Declaration::Full(def) => def,
            };
            if !valid_name(&name) || name.starts_with("ONZOA_") != embedded {
                return Err(format!("invalid or reserved variable name '{name}'"));
            }
            let runtime = embedded && def.builtin == Some(true) && def.value.is_none();
            let template = def.builtin.is_none() && def.value.is_some();
            if !runtime && !template {
                return Err(format!("invalid variable definition for '{name}'"));
            }
            if def.description.chars().any(char::is_control)
                || def.value.as_deref().is_some_and(|s| s.contains('\0'))
            {
                return Err(format!("invalid text for variable '{name}'"));
            }
            definitions.insert(name, def);
        }
        Ok(definitions)
    }
}

fn read_layer(directory: &Path) -> Result<Option<Definitions>, String> {
    let path = directory.join(DOCUMENT);
    if !regular_file_exists(&path, "variable declaration")? {
        return Ok(None);
    }
    let doc: Document = parse_document(&path, "variable declaration")?;
    doc.into_definitions(false).map(Some).map_err(|e| format!("{}: {e}", path.display()))
}

pub(super) fn validate_layer(directory: &Path) -> Result<(), String> {
    read_layer(directory).map(|_| ())
}

impl VariableScope {
    pub fn load(
        home: &Path,
        caller_cwd: &str,
        tree_id: Option<&str>,
        skill_path: Option<&str>,
        run_id: Option<&str>,
    ) -> Result<Self, String> {
        assert_regular_directory(home, "UserHome")?;
        let doc: Document = toml::from_str(BUILTINS)
            .map_err(|e| format!("embedded var.toml: {e}"))?;
        let mut definitions = doc.into_definitions(true)?;
        for (name, def) in &mut definitions {
            def.source = "Core (embedded var.toml)".into();
            if def.builtin != Some(true) {
                continue;
            }
            let value = match name.as_str() {
                "ONZOA_ROOT" => home.parent().and_then(Path::to_str),
                "ONZOA_USER_ID" => home.file_name().and_then(|v| v.to_str()),
                "ONZOA_USER_HOME" => home.to_str(),
                "ONZOA_CWD" => Some(caller_cwd),
                "ONZOA_TREE_ID" => Some(tree_id.unwrap_or("<SkillTreeId>")),
                "ONZOA_SKILL_PATH" => Some(skill_path.unwrap_or("<SkillPath>")),
                "ONZOA_RUN_ID" => Some(run_id.unwrap_or("<RunId>")),
                _ => return Err(format!("unknown builtin '{name}'")),
            }
            .ok_or_else(|| format!("invalid UserHome for {name}"))?;
            def.value = Some(value.into());
        }
        let mut scope = Self { definitions };
        scope.overlay(home)?;
        if let Some(id) = tree_id {
            let tree = SkillTree::open_named(home, id)?;
            let mut directory = tree.root().to_owned();
            scope.overlay(&directory)?;
            if let Some(path) = skill_path {
                let segments = parse_skill_path(path)?;
                if segments.len() > MAXIMUM_TREE_DEPTH {
                    return Err("variable scope exceeds maximum tree depth".into());
                }
                for segment in segments {
                    directory = find_exact_child(&directory, segment, "Skill directory")?;
                    assert_regular_directory(&directory, "Skill directory")?;
                    scope.overlay(&directory)?;
                }
            }
        } else if skill_path.is_some() {
            return Err("a skill variable scope requires a SkillTreeId".into());
        }
        Ok(scope)
    }

    fn overlay(&mut self, directory: &Path) -> Result<(), String> {
        if let Some(layer) = read_layer(directory)? {
            let source = directory.join(DOCUMENT).display().to_string();
            for (name, mut def) in layer {
                def.source.clone_from(&source);
                self.definitions.insert(name, def);
                if self.definitions.len() > MAX_VARIABLES {
                    return Err(format!("variable count exceeds {MAX_VARIABLES}"));
                }
            }
        }
        Ok(())
    }
}
