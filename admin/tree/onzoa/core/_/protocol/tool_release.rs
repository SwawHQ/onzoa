use std::fs;
use std::path::{Path, PathBuf};

use serde::Deserialize;
use sha2::{Digest, Sha256};

use crate::{ToolId, Version, VersionSelector, filesystem::find_exact_child};

mod files;
mod payload;

use files::*;

pub const TOOL_MANIFEST_NAME: &str = "onzoa.tool.json";

const TOOL_SCHEMA: &str = "onzoa.tool/v3";
const MAXIMUM_MANIFEST_BYTES: u64 = 1024 * 1024;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct InstalledTools {
    root: PathBuf,
}

impl InstalledTools {
    pub fn open(onzoa_root: impl AsRef<Path>) -> Result<Self, String> {
        let onzoa_root = onzoa_root.as_ref();
        assert_regular_directory(onzoa_root, "OnzoaRoot")?;
        let admin_root = find_exact_child(onzoa_root, "admin", "Admin UserHome")?;
        assert_regular_directory(&admin_root, "Admin UserHome")?;
        let tools_root = find_exact_child(&admin_root, "tool", "installed tools root")?;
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

    pub fn select(
        &self,
        tool: &ToolId,
        version_selector: VersionSelector,
        platform_target_id: &str,
        executable_name: &str,
    ) -> Result<ResolvedToolRelease, String> {
        assert_safe_segment(platform_target_id, "PlatformTargetId")?;
        assert_safe_segment(executable_name, "executable name")?;

        let mut platform_root = self.root.clone();
        for segment in tool.segments() {
            platform_root = find_exact_child(&platform_root, segment, "tool identity directory")?;
            assert_regular_directory(&platform_root, "tool identity directory")?;
        }
        platform_root = find_exact_child(
            &platform_root,
            platform_target_id,
            "tool platform directory",
        )?;
        assert_regular_directory(&platform_root, "tool platform directory")?;

        let (version, release_root) = select_version(&platform_root, version_selector)?;
        payload::resolve(
            &self.root,
            tool,
            version,
            platform_target_id,
            executable_name,
            release_root,
        )
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct ResolvedToolRelease {
    tool: ToolId,
    version: Version,
    platform_target_id: String,
    root: PathBuf,
    payload_root: PathBuf,
    metadata: Option<serde_json::Map<String, serde_json::Value>>,
    manifest_path: PathBuf,
    executable_path: PathBuf,
    executable_length: u64,
    declared_inventory_sha256: String,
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

    /// Physical file tree. For inline releases this equals the logical version directory.
    pub fn payload_root(&self) -> &Path {
        &self.payload_root
    }

    pub fn metadata(&self) -> Option<&serde_json::Map<String, serde_json::Value>> {
        self.metadata.as_ref()
    }

    pub fn manifest_path(&self) -> &Path {
        &self.manifest_path
    }

    pub fn executable_path(&self) -> &Path {
        &self.executable_path
    }

    pub fn executable_length(&self) -> u64 {
        self.executable_length
    }

    pub fn declared_inventory_sha256(&self) -> &str {
        &self.declared_inventory_sha256
    }
}

fn select_version(
    platform_root: &Path,
    selector: VersionSelector,
) -> Result<(Version, PathBuf), String> {
    let mut candidates = Vec::new();
    for entry in fs::read_dir(platform_root).map_err(|error| {
        format!(
            "cannot enumerate tool platform directory '{}': {error}",
            platform_root.display()
        )
    })? {
        let entry = entry.map_err(|error| format!("cannot enumerate tool versions: {error}"))?;
        let path = entry.path();
        let metadata = fs::symlink_metadata(&path).map_err(|error| {
            format!(
                "cannot inspect Tool Release '{}': {error}",
                path.display()
            )
        })?;
        if metadata_is_reparse(&metadata) || !metadata.is_dir() {
            return Err(format!(
                "tool platform directory contains a non-regular release directory: {}",
                path.display()
            ));
        }
        let name = entry
            .file_name()
            .to_str()
            .ok_or_else(|| "Tool Release version directory name is not Unicode".to_owned())?
            .to_owned();
        let version = Version::parse(&name).map_err(|error| {
            format!(
                "invalid Tool Release version directory '{}': {error}",
                path.display()
            )
        })?;
        if selector.matches(version) {
            candidates.push((version, path));
        }
    }

    candidates
        .into_iter()
        .max_by_key(|(version, _)| *version)
        .ok_or_else(|| {
            format!(
                "no installed Tool Release matches version '{selector}' in '{}'",
                platform_root.display()
            )
        })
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
