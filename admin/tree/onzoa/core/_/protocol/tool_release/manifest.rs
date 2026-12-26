use super::*;

#[derive(Deserialize, Eq, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Release {
    schema: String,
    tool: String,
    version: String,
    platform_target_id: String,
    inventory: Inventory,
    #[serde(default, deserialize_with = "metadata")]
    metadata: Option<serde_json::Map<String, serde_json::Value>>,
}

fn metadata<'de, D: serde::Deserializer<'de>>(
    input: D,
) -> Result<Option<serde_json::Map<String, serde_json::Value>>, D::Error> {
    Deserialize::deserialize(input).map(Some)
}

#[derive(Deserialize, Eq, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Inventory {
    schema: String,
    file_count: u64,
    total_length: u64,
    sha256: String,
}

fn validate_inventory(inventory: &Inventory) -> Result<(), String> {
    if inventory.schema != "onzoa.file-inventory/v1"
        || !(1..=200_000).contains(&inventory.file_count)
        || inventory.total_length == 0
        || !is_lowercase_sha256(&inventory.sha256)
    {
        return Err("invalid Tool Release inventory".into());
    }
    Ok(())
}

fn read_release(root: &Path) -> Result<Release, String> {
    assert_regular_directory(root, "Tool Release root")?;
    let manifest_path = find_exact_child(root, TOOL_MANIFEST_NAME, "Tool Release manifest")?;
    let encoded = read_manifest(&manifest_path, MAXIMUM_MANIFEST_BYTES)?;
    let release: Release = serde_json::from_slice(&encoded)
        .map_err(|e| format!("invalid Tool Release '{}': {e}", manifest_path.display()))?;
    if release.schema != TOOL_SCHEMA {
        return Err(format!("unsupported Tool Release schema '{}'", release.schema));
    }
    validate_inventory(&release.inventory)?;
    // The CLI cold-starts this fixed binary before the skill protocol is available.
    if release.tool == "onzoa/core/host" {
        if release.inventory.file_count != 1
            || fs::read_dir(root).map_err(|e| e.to_string())?.count() != 2
        {
            return Err("Host requires an inline onzoa-host.exe".into());
        }
        let binary = find_exact_child(root, "onzoa-host.exe", "Host executable")?;
        if assert_regular_file(&binary, "Host executable")?.len() == 0 {
            return Err("empty Host executable".into());
        }
    }
    Ok(release)
}

/// Local release identity and inventory summary. Admin verifies the complete file tree.
#[derive(Eq, PartialEq)]
pub struct ToolManifest {
    tool: ToolId,
    version: Version,
    release: Release,
}

impl ToolManifest {
    pub fn read(root: &Path, platform: &str) -> Result<Self, String> {
        assert_safe_segment(platform, "PlatformTargetId")?;
        let release = read_release(root)?;
        if release.platform_target_id != platform {
            return Err(format!("expected platform {platform}, found {}", release.platform_target_id));
        }
        let tool = ToolId::parse(&release.tool)?;
        let version = Version::parse(&release.version)?;
        Ok(Self { tool, version, release })
    }

    pub fn tool(&self) -> &ToolId {
        &self.tool
    }

    pub fn version(&self) -> Version {
        self.version
    }

    pub fn inventory(&self) -> (u64, u64, &str) {
        let inv = &self.release.inventory;
        (inv.file_count, inv.total_length, &inv.sha256)
    }

    pub fn relative_path(&self) -> PathBuf {
        let mut path: PathBuf = self.tool.segments().collect();
        if !self.tool.is_short() {
            path.push(&self.release.platform_target_id);
        }
        path.join(self.version.to_string())
    }

    pub(super) fn check_identity(&self, tool: &ToolId, version: Version) -> Result<(), String> {
        if &self.tool != tool || self.version != version {
            return Err(format!("Tool Release does not match selected tool '{tool}' {version}"));
        }
        Ok(())
    }
}
