use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

mod document;
mod help;
mod variable;
mod visit;
pub use variable::{VariableScope, Variables};

use crate::filesystem::find_exact_child;
use document::parse_skill_declaration;
pub use document::{ToolId, SKILL_DOCUMENT_NAME, SkillDeclaration, Version, VersionSelector};
pub use help::{HelpLanguage, SkillHelpNode};

const IMPLEMENTATION_DIRECTORY: &str = "_";
const AGENT_DOCUMENT_NAME: &str = "AGENTS.md";
pub(crate) const MAXIMUM_TREE_DEPTH: usize = 64;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SkillNode {
    path: String,
    declaration: SkillDeclaration,
    script_path: Option<PathBuf>,
}

impl SkillNode {
    pub fn path(&self) -> &str {
        &self.path
    }

    pub fn script_path(&self) -> Option<&Path> {
        self.script_path.as_deref()
    }

    pub fn declaration(&self) -> &SkillDeclaration {
        &self.declaration
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SkillTree {
    root: PathBuf,
}

impl SkillTree {
    pub fn open_core(user_home: impl AsRef<Path>) -> Result<Self, String> {
        Self::open_named(user_home, "core")
    }

    pub fn open_named(user_home: impl AsRef<Path>, tree_id: &str) -> Result<Self, String> {
        assert_safe_segment(tree_id, "SkillTreeId")?;
        let trees_dir = trees_directory(user_home.as_ref())?;
        let label = if tree_id == "core" { "Core Skill Tree" } else { "Skill Tree" };
        let root = find_exact_child(&trees_dir, tree_id, label)?;
        assert_regular_directory(&root, label)?;
        Self::open(root)
    }

    pub fn open(root: impl AsRef<Path>) -> Result<Self, String> {
        let root = root.as_ref();
        assert_regular_directory(root, "Skill Tree root")?;
        let root = fs::canonicalize(root).map_err(|error| {
            format!(
                "cannot resolve Skill Tree root '{}': {error}",
                root.display()
            )
        })?;
        Ok(Self { root })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn validate(&self) -> Result<(), String> {
        validate_directory(&self.root, &self.root, 0)
    }

    pub fn find(&self, skill_path: &str) -> Result<SkillNode, String> {
        let skill_segments = parse_skill_path(skill_path)?;
        let skill_directory =
            join_exact_regular_directories(&self.root, &skill_segments, "Skill directory")?;
        let declaration_path =
            find_exact_regular_file(&skill_directory, SKILL_DOCUMENT_NAME, "Skill declaration")?;
        let declaration = parse_skill_declaration(&declaration_path)?;
        validate_directory_entries(&self.root, &skill_directory, true, |_| Ok(()))?;

        Ok(SkillNode {
            path: skill_path.to_owned(),
            script_path: resolve_script(&skill_directory, &declaration)?,
            declaration,
        })
    }
}

fn trees_directory(user_home: &Path) -> Result<PathBuf, String> {
    assert_regular_directory(user_home, "UserHome")?;
    let trees = find_exact_child(user_home, "tree", "Skill trees directory")?;
    assert_regular_directory(&trees, "Skill trees directory")?;
    Ok(trees)
}

fn resolve_script(
    directory: &Path,
    declaration: &SkillDeclaration,
) -> Result<Option<PathBuf>, String> {
    let Some(script) = declaration.script() else {
        return Ok(None);
    };
    let implementation = find_exact_child(directory, IMPLEMENTATION_DIRECTORY, "implementation")?;
    assert_regular_directory(&implementation, "implementation directory")?;
    let segments = parse_script_path(script)?;
    let (file, parents) = segments.split_last().ok_or("missing script name")?;
    let parent = join_exact_regular_directories(&implementation, parents, "script directory")?;
    find_exact_regular_file(&parent, file, "Skill script").map(Some)
}

fn validate_directory(root: &Path, directory: &Path, depth: usize) -> Result<(), String> {
    if depth > MAXIMUM_TREE_DEPTH {
        return Err(format!(
            "Skill Tree exceeds {MAXIMUM_TREE_DEPTH} directory levels: {}",
            directory.display()
        ));
    }
    assert_regular_directory(directory, "Skill Tree directory")?;

    let skill_document = directory.join(SKILL_DOCUMENT_NAME);
    let has_skill = regular_file_exists(&skill_document, "Skill declaration")?;
    if has_skill {
        if directory == root {
            return Err("Skill Tree root cannot declare a Skill".to_owned());
        }
        let declaration = parse_skill_declaration(&skill_document)?;
        resolve_script(directory, &declaration)?;
    }
    variable::validate_layer(directory)?;
    help::validate_help_documents(directory)?;

    for child_directory in validate_directory_entries(root, directory, true, |_| Ok(()))? {
        validate_directory(root, &child_directory, depth + 1)?;
    }
    Ok(())
}

fn validate_directory_entries(
    root: &Path,
    directory: &Path,
    include_child_directories: bool,
    mut inspect_child_directory: impl FnMut(&Path) -> Result<(), String>,
) -> Result<Vec<PathBuf>, String> {
    let mut child_directories = Vec::new();
    for entry in fs::read_dir(directory).map_err(|error| {
        format!(
            "cannot enumerate Skill Tree directory '{}': {error}",
            directory.display()
        )
    })? {
        let entry = entry.map_err(|error| format!("cannot enumerate Skill Tree: {error}"))?;
        let entry_path = entry.path();
        let metadata = fs::symlink_metadata(&entry_path)
            .map_err(|error| format!("cannot inspect '{}': {error}", entry_path.display()))?;
        // Implementation contents never participate in SkillPath or Help traversal.
        if entry.file_name() == IMPLEMENTATION_DIRECTORY {
            if !metadata.is_dir() || metadata_is_reparse(&metadata) {
                return Err(format!(
                    "expected a regular implementation directory: {}",
                    entry_path.display()
                ));
            }
            continue;
        }
        let is_directory = metadata_is_directory_entry(&metadata);
        if is_directory {
            inspect_child_directory(&entry_path)?;
        }
        if metadata_is_reparse(&metadata) {
            if !include_child_directories && is_directory {
                continue;
            }
            return Err(format!(
                "Skill Tree cannot contain a symbolic link or reparse point: {}",
                entry_path.display()
            ));
        }
        if is_directory {
            if include_child_directories {
                assert_skill_segment(
                    entry
                        .file_name()
                        .to_str()
                        .ok_or_else(|| "Skill Tree directory name is not Unicode".to_owned())?,
                    "Skill Tree directory name",
                )?;
                child_directories.push(entry_path);
            }
        } else if metadata.is_file() {
            let name = entry.file_name();
            let name = name
                .to_str()
                .ok_or_else(|| "Skill Tree file name is not Unicode".to_owned())?;
            let allowed = name == SKILL_DOCUMENT_NAME
                || name == variable::DOCUMENT
                || help::is_help_document_name(name)
                || (directory == root && name == AGENT_DOCUMENT_NAME);
            if !allowed {
                return Err(format!(
                    "unexpected Skill Tree file: {}",
                    entry_path.display()
                ));
            }
        } else {
            return Err(format!(
                "Skill Tree entry is not a regular file or directory: {}",
                entry_path.display()
            ));
        }
    }
    Ok(child_directories)
}

fn regular_file_exists(path: &Path, description: &str) -> Result<bool, String> {
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata_is_reparse(&metadata) || !metadata.is_file() => Err(format!(
            "expected a regular non-reparse file when {description} exists: {}",
            path.display()
        )),
        Ok(_) => {
            let canonical = fs::canonicalize(path).map_err(|error| {
                format!("cannot resolve {description} '{}': {error}", path.display())
            })?;
            if canonical.file_name() != path.file_name() {
                return Err(format!(
                    "non-canonical {description} name '{}'; expected '{}': {}",
                    canonical
                        .file_name()
                        .and_then(|name| name.to_str())
                        .unwrap_or("<non-Unicode>"),
                    path.file_name()
                        .and_then(|name| name.to_str())
                        .unwrap_or("<non-Unicode>"),
                    canonical.display()
                ));
            }
            Ok(true)
        }
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(false),
        Err(error) => Err(format!("cannot inspect '{}': {error}", path.display())),
    }
}

fn assert_regular_directory(path: &Path, description: &str) -> Result<(), String> {
    let metadata = fs::symlink_metadata(path)
        .map_err(|error| format!("cannot inspect {description} '{}': {error}", path.display()))?;
    if metadata_is_reparse(&metadata) || !metadata.is_dir() {
        Err(format!(
            "{description} is not a regular non-reparse directory: {}",
            path.display()
        ))
    } else {
        Ok(())
    }
}

fn metadata_is_reparse(metadata: &fs::Metadata) -> bool {
    if metadata.file_type().is_symlink() {
        return true;
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
    }
    #[cfg(not(windows))]
    {
        false
    }
}

fn metadata_is_directory_entry(metadata: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
        metadata.file_attributes() & FILE_ATTRIBUTE_DIRECTORY != 0
    }
    #[cfg(not(windows))]
    {
        metadata.is_dir()
    }
}

fn assert_skill_segment(value: &str, description: &str) -> Result<(), String> {
    if value == "_make" {
        return Ok(());
    }
    assert_safe_segment(value, description)
}

pub(crate) fn parse_skill_path(value: &str) -> Result<Vec<&str>, String> {
    parse_relative_path(value, "SkillPath", assert_skill_segment)
}

fn parse_script_path(value: &str) -> Result<Vec<&str>, String> {
    parse_relative_path(value, "Skill script", assert_safe_segment)
}

fn parse_relative_path<'a>(
    value: &'a str,
    description: &str,
    validate: fn(&str, &str) -> Result<(), String>,
) -> Result<Vec<&'a str>, String> {
    if value.is_empty() || value.contains('\\') {
        return Err(format!(
            "{description} must be a canonical relative path: {value}"
        ));
    }
    let segments: Vec<_> = value.split('/').collect();
    for segment in &segments {
        validate(segment, description)?;
    }
    Ok(segments)
}

pub(crate) fn assert_safe_segment(value: &str, description: &str) -> Result<(), String> {
    let bytes = value.as_bytes();
    let valid = bytes
        .first()
        .is_some_and(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit())
        && bytes.iter().skip(1).all(|byte| {
            byte.is_ascii_lowercase()
                || byte.is_ascii_digit()
                || matches!(byte, b'.' | b'_' | b'+' | b'-')
        });
    let base = value
        .split('.')
        .next()
        .unwrap_or(value)
        .to_ascii_lowercase();
    let reserved = matches!(base.as_str(), "con" | "prn" | "aux" | "nul")
        || matches!(base.as_bytes(), [b'c', b'o', b'm', b'1'..=b'9'])
        || matches!(base.as_bytes(), [b'l', b'p', b't', b'1'..=b'9']);
    if valid && !value.ends_with('.') && !reserved {
        Ok(())
    } else {
        Err(format!("invalid {description} '{value}'"))
    }
}

fn join_exact_regular_directories(
    root: &Path,
    segments: &[&str],
    description: &str,
) -> Result<PathBuf, String> {
    join_exact_regular_directories_inspecting(root, segments, description, |_| Ok(()))
}

fn join_exact_regular_directories_inspecting(
    root: &Path,
    segments: &[&str],
    description: &str,
    mut inspect_directory: impl FnMut(&Path) -> Result<(), String>,
) -> Result<PathBuf, String> {
    let mut path = root.to_path_buf();
    for segment in segments {
        inspect_directory(&path.join(segment))?;
        path = find_exact_child(&path, segment, description)?;
        assert_regular_directory(&path, description)?;
    }
    Ok(path)
}

fn find_exact_regular_file(
    directory: &Path,
    name: &str,
    description: &str,
) -> Result<PathBuf, String> {
    let path = find_exact_child(directory, name, description)?;
    let metadata = fs::symlink_metadata(&path)
        .map_err(|error| format!("cannot inspect {description} '{}': {error}", path.display()))?;
    if metadata_is_reparse(&metadata) || !metadata.is_file() {
        return Err(format!(
            "{description} is not a regular non-reparse file: {}",
            path.display()
        ));
    }
    Ok(path)
}

#[cfg(test)]
mod tests;
