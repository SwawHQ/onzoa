use std::fs;
use std::path::{Path, PathBuf};

use serde::Deserialize;

use crate::{SkillDeclaration, ToolId, Version, VersionSelector, filesystem::find_exact_child};

mod files;
mod manifest;

pub use manifest::ToolManifest;
pub(crate) use files::validate_executable_path;
use files::{
    assert_regular_directory, assert_regular_file, assert_safe_segment, is_lowercase_sha256,
    metadata_is_reparse,
};

pub const TOOL_MANIFEST_NAME: &str = "onzoa.tool.json";

const TOOL_SCHEMA: &str = "onzoa.tool/v4";
const MAXIMUM_MANIFEST_BYTES: u64 = 1024 * 1024;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct InstalledTools {
    root: PathBuf,
}

impl InstalledTools {
    pub fn open(onzoa_root: impl AsRef<Path>) -> Result<Self, String> {
        Self::open_with(onzoa_root.as_ref(), Lookup::Check)
    }

    fn open_with(onzoa_root: &Path, lookup: Lookup) -> Result<Self, String> {
        assert_regular_directory(onzoa_root, "OnzoaRoot")?;
        let admin_root = lookup.child(onzoa_root, "admin", "Admin UserHome")?;
        assert_regular_directory(&admin_root, "Admin UserHome")?;
        let tools_root = lookup.child(&admin_root, "tool", "installed tools root")?;
        assert_regular_directory(&tools_root, "installed tools root")?;
        let root = fs::canonicalize(&tools_root).map_err(|error| {
            format!(
                "cannot resolve installed tools root '{}': {error}",
                tools_root.display()
            )
        })?;
        Ok(Self { root })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Execute a parsed skill without opening the installed tool manifest.
    pub fn locate(
        onzoa_root: &Path,
        skill: &SkillDeclaration,
        platform: &str,
    ) -> Result<ResolvedToolRelease, String> {
        Self::open_with(onzoa_root, Lookup::Run)?.resolve(
            skill.tool(), skill.version(), platform, skill.executable(), Lookup::Run,
        )
    }

    /// Check the release identity and entry without hashing the installed files.
    pub fn select(
        &self,
        tool: &ToolId,
        selector: VersionSelector,
        platform: &str,
        executable: &str,
    ) -> Result<ResolvedToolRelease, String> {
        validate_executable_path(executable)?;
        self.resolve(tool, selector, platform, executable, Lookup::Check)
    }

    fn resolve(
        &self,
        tool: &ToolId,
        selector: VersionSelector,
        platform: &str,
        executable: &str,
        lookup: Lookup,
    ) -> Result<ResolvedToolRelease, String> {
        assert_safe_segment(platform, "PlatformTargetId")?;
        if tool.as_str() == "onzoa/core/host" && executable != "onzoa-host.exe" {
            return Err("Host requires an inline onzoa-host.exe".into());
        }
        let mut parent = self.root.clone();
        for segment in tool.segments() {
            parent = lookup.child(&parent, segment, "tool identity directory")?;
            assert_regular_directory(&parent, "tool identity directory")?;
        }
        if !tool.is_short() {
            parent = lookup.child(&parent, platform, "tool platform directory")?;
            assert_regular_directory(&parent, "tool platform directory")?;
        }
        let (version, root) = select_version(&parent, selector)?;
        if matches!(lookup, Lookup::Check) {
            ToolManifest::read(&root, platform)?.check_identity(tool, version)?;
        }

        let mut executable_path = root.clone();
        let mut parts = executable.split('/').peekable();
        while let Some(part) = parts.next() {
            executable_path = lookup.child(&executable_path, part, "tool entry path")?;
            if parts.peek().is_some() {
                assert_regular_directory(&executable_path, "tool entry path")?;
            }
        }
        let executable_length = assert_regular_file(&executable_path, "tool executable")?.len();
        if executable_length == 0 {
            return Err(format!("empty Tool Release executable: {}", executable_path.display()));
        }
        Ok(ResolvedToolRelease {
            tool: tool.clone(),
            version,
            platform_target_id: platform.to_owned(),
            root,
            executable_path,
            executable_length,
        })
    }
}

enum Lookup {
    Run,
    Check,
}

impl Lookup {
    fn child(&self, parent: &Path, name: &str, description: &str) -> Result<PathBuf, String> {
        match self {
            Self::Run => Ok(parent.join(name)),
            Self::Check => find_exact_child(parent, name, description),
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct ResolvedToolRelease {
    tool: ToolId,
    version: Version,
    platform_target_id: String,
    root: PathBuf,
    executable_path: PathBuf,
    executable_length: u64,
}

impl ResolvedToolRelease {
    pub fn tool(&self) -> &ToolId {
        &self.tool
    }

    pub fn version(&self) -> Version {
        self.version
    }

    pub fn platform_target_id(&self) -> &str {
        &self.platform_target_id
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn executable_path(&self) -> &Path {
        &self.executable_path
    }

    pub fn executable_length(&self) -> u64 {
        self.executable_length
    }
}

fn select_version(
    platform_root: &Path,
    selector: VersionSelector,
) -> Result<(Version, PathBuf), String> {
    let missing = || format!(
        "no installed Tool Release matches version '{selector}' in '{}'",
        platform_root.display()
    );
    let version = if let VersionSelector::Exact(version) = selector {
        version
    } else {
        let mut best = None;
        for entry in fs::read_dir(platform_root)
            .map_err(|e| format!("cannot enumerate '{}': {e}", platform_root.display()))?
        {
            let entry = entry.map_err(|e| format!("cannot enumerate tool versions: {e}"))?;
            let Some(version) = entry.file_name().to_str().and_then(|s| Version::parse(s).ok()) else {
                continue;
            };
            if selector.matches(version) && best.is_none_or(|v| version > v)
                && !entry.file_type().map_err(|e| e.to_string())?.is_file()
            {
                best = Some(version);
            }
        }
        best.ok_or_else(missing)?
    };
    // Validate only the selected version. Never fall back when its contents are invalid.
    let path = platform_root.join(version.to_string());
    let metadata = fs::symlink_metadata(&path).map_err(|error| {
        if error.kind() == std::io::ErrorKind::NotFound {
            missing()
        } else {
            format!("cannot inspect Tool Release '{}': {error}", path.display())
        }
    })?;
    if metadata_is_reparse(&metadata) || !metadata.is_dir() {
        return Err(format!("non-regular release directory: {}", path.display()));
    }
    Ok((version, path))
}

fn read_manifest(path: &Path, limit: u64) -> Result<Vec<u8>, String> {
    let metadata = assert_regular_file(path, "Tool Release manifest")?;
    if metadata.len() == 0 || metadata.len() > limit {
        return Err(format!(
            "Tool Release manifest has an invalid size: {}",
            path.display()
        ));
    }
    let encoded = fs::read(path).map_err(|error| {
        format!(
            "cannot read Tool Release manifest '{}': {error}",
            path.display()
        )
    })?;
    Ok(encoded)
}

#[cfg(test)]
mod tests;
