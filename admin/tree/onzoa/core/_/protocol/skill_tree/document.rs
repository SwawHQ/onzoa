use std::fmt;
use std::fs;
use std::path::Path;

use serde::Deserialize;

use super::{assert_safe_segment, metadata_is_reparse};

pub const SKILL_DOCUMENT_NAME: &str = "skill.toml";

const TOOL_SCHEMA: &str = "onzoa.skill/v2";
const SCRIPT_SCHEMA: &str = "onzoa.skill/v3";
const MAXIMUM_ARGUMENTS: usize = 64;
pub(super) const MAXIMUM_ARGUMENT_BYTES: usize = 4096;
const MAXIMUM_DOCUMENT_BYTES: u64 = 16 * 1024;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SkillDeclaration {
    tool: ToolId,
    version: VersionSelector,
    executable: String,
    script: Option<String>,
    arguments: Vec<String>,
}

impl SkillDeclaration {
    pub fn tool(&self) -> &ToolId {
        &self.tool
    }

    pub fn version(&self) -> VersionSelector {
        self.version
    }

    pub fn executable(&self) -> &str {
        &self.executable
    }

    /// Relative to the implementation directory of this node.
    pub fn script(&self) -> Option<&str> {
        self.script.as_deref()
    }

    pub fn arguments(&self) -> &[String] {
        &self.arguments
    }
}

#[derive(Clone, Debug, Eq, Hash, PartialEq)]
pub struct ToolId(String);

impl ToolId {
    pub fn parse(value: impl Into<String>) -> Result<Self, String> {
        let value = value.into();
        // ToolId segments are ASCII and become individual filesystem names.
        if value.split('/').any(|part| part.len() > 255) {
            return Err("ToolId segment exceeds 255 bytes".into());
        }
        if let Some(name) = value.strip_prefix("_/") {
            assert_safe_segment(name, "short tool name")?;
            return Ok(Self(value));
        }
        let segments: Vec<_> = value.split('/').collect();
        if segments.len() != 3 {
            return Err(format!(
                "expected Publisher/Group/Tool or _/Name: {value}"
            ));
        }
        for segment in segments {
            assert_safe_segment(segment, "tool identity segment")?;
        }
        Ok(Self(value))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn is_short(&self) -> bool {
        self.0.starts_with("_/")
    }

    pub fn segments(&self) -> impl Iterator<Item = &str> {
        self.0.split('/')
    }
}

impl fmt::Display for ToolId {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct Version {
    major: u64,
    minor: u64,
    patch: u64,
}

impl Version {
    pub fn parse(value: &str) -> Result<Self, String> {
        let components: Vec<_> = value.split('.').collect();
        let [major, minor, patch] = components.as_slice() else {
            return Err(format!(
                "version must contain exact MAJOR.MINOR.PATCH: {value}"
            ));
        };
        Ok(Self {
            major: parse_version_component(major, value)?,
            minor: parse_version_component(minor, value)?,
            patch: parse_version_component(patch, value)?,
        })
    }

    pub fn major(self) -> u64 {
        self.major
    }

    pub fn minor(self) -> u64 {
        self.minor
    }

    pub fn patch(self) -> u64 {
        self.patch
    }
}

impl fmt::Display for Version {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}.{}.{}", self.major, self.minor, self.patch)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum VersionSelector {
    Exact(Version),
    Major(u64),
    Minor { major: u64, minor: u64 },
}

impl VersionSelector {
    pub fn parse(value: &str) -> Result<Self, String> {
        let Some(prefix) = value.strip_suffix(".*") else {
            return Version::parse(value).map(Self::Exact);
        };
        let components: Vec<_> = prefix.split('.').collect();
        let selector = match components.as_slice() {
            [major] => Self::Major(parse_version_component(major, value)?),
            [major, minor] => Self::Minor {
                major: parse_version_component(major, value)?,
                minor: parse_version_component(minor, value)?,
            },
            _ => {
                return Err(format!(
                    "version selector must be exact, MAJOR.*, or MAJOR.MINOR.*: {value}"
                ));
            }
        };
        if matches!(selector, Self::Major(0) | Self::Minor { major: 0, .. }) {
            return Err("major 0 requires an exact tool version".to_owned());
        }
        Ok(selector)
    }

    pub fn matches(self, version: Version) -> bool {
        match self {
            Self::Exact(expected) => expected == version,
            Self::Major(major) => version.major == major,
            Self::Minor { major, minor } => version.major == major && version.minor == minor,
        }
    }

    pub fn select_highest(self, versions: impl IntoIterator<Item = Version>) -> Option<Version> {
        versions
            .into_iter()
            .filter(|version| self.matches(*version))
            .max()
    }
}

impl fmt::Display for VersionSelector {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Exact(version) => version.fmt(formatter),
            Self::Major(major) => write!(formatter, "{major}.*"),
            Self::Minor { major, minor } => write!(formatter, "{major}.{minor}.*"),
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct SkillDocument {
    schema: String,
    tool: String,
    version: String,
    executable: String,
    script: Option<String>,
    arguments: Vec<String>,
}

pub(super) fn parse_skill_declaration(path: &Path) -> Result<SkillDeclaration, String> {
    let document: SkillDocument = parse_document(path, "Skill declaration")?;
    match (document.schema.as_str(), document.script.as_deref()) {
        (TOOL_SCHEMA, None) => {}
        (SCRIPT_SCHEMA, Some(script)) => {
            super::parse_script_path(script)?;
        }
        (TOOL_SCHEMA, Some(_)) => return Err("v2 skills cannot declare a script".into()),
        (SCRIPT_SCHEMA, None) => return Err("v3 skills require a script".into()),
        _ => return Err(format!(
            "unsupported Skill schema '{}' in '{}'",
            document.schema,
            path.display()
        )),
    }
    let tool = ToolId::parse(document.tool)?;
    let version = VersionSelector::parse(&document.version)?;
    assert_safe_segment(&document.executable, "executable name")?;
    if document.arguments.len() > MAXIMUM_ARGUMENTS {
        return Err(format!(
            "Skill arguments exceed {MAXIMUM_ARGUMENTS} items: {}",
            path.display()
        ));
    }
    for argument in &document.arguments {
        if argument.as_bytes().len() > MAXIMUM_ARGUMENT_BYTES || argument.contains('\0') {
            return Err(format!(
                "Skill argument is too large or contains NUL: {}",
                path.display()
            ));
        }
    }
    Ok(SkillDeclaration {
        tool,
        version,
        executable: document.executable,
        script: document.script,
        arguments: document.arguments,
    })
}

fn parse_version_component(component: &str, source: &str) -> Result<u64, String> {
    if component.is_empty()
        || !component.bytes().all(|byte| byte.is_ascii_digit())
        || (component.len() > 1 && component.starts_with('0'))
    {
        return Err(format!("invalid numeric version component in '{source}'"));
    }
    component
        .parse()
        .map_err(|_| format!("numeric version component is too large in '{source}'"))
}

pub(super) fn parse_document<T: for<'de> Deserialize<'de>>(
    path: &Path,
    description: &str,
) -> Result<T, String> {
    let metadata = fs::symlink_metadata(path)
        .map_err(|error| format!("cannot inspect {description} '{}': {error}", path.display()))?;
    if metadata_is_reparse(&metadata) || !metadata.is_file() {
        return Err(format!(
            "{description} is not a regular non-reparse file: {}",
            path.display()
        ));
    }
    if metadata.len() == 0 || metadata.len() > MAXIMUM_DOCUMENT_BYTES {
        return Err(format!(
            "{description} has an invalid size: {}",
            path.display()
        ));
    }
    let encoded = fs::read(path)
        .map_err(|error| format!("cannot read {description} '{}': {error}", path.display()))?;
    let document = std::str::from_utf8(&encoded).map_err(|error| {
        format!(
            "cannot parse {description} '{}' as UTF-8: {error}",
            path.display()
        )
    })?;
    toml::from_str(document)
        .map_err(|error| format!("cannot parse {description} '{}': {error}", path.display()))
}
