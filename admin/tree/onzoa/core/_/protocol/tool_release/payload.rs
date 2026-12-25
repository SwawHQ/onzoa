use super::*;
use serde::de::{MapAccess, Visitor};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Release {
    schema: String,
    tool: String,
    version: String,
    platform_target_id: String,
    inventory: Inventory,
    #[serde(default, deserialize_with = "reference")]
    payload: Option<Reference>,
    #[serde(deserialize_with = "entries")]
    executables: BTreeMap<String, String>,
    #[serde(default, deserialize_with = "metadata")]
    metadata: Option<serde_json::Map<String, serde_json::Value>>,
}

// An omitted reference selects inline storage. Explicit null is malformed.
fn reference<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Option<Reference>, D::Error> {
    Reference::deserialize(input).map(Some)
}

fn metadata<'de, D: serde::Deserializer<'de>>(
    input: D,
) -> Result<Option<serde_json::Map<String, serde_json::Value>>, D::Error> {
    Deserialize::deserialize(input).map(Some)
}

fn entries<'de, D: serde::Deserializer<'de>>(
    input: D,
) -> Result<BTreeMap<String, String>, D::Error> {
    struct Entries;
    impl<'de> Visitor<'de> for Entries {
        type Value = BTreeMap<String, String>;

        fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
            f.write_str("unique executable names")
        }

        fn visit_map<M: MapAccess<'de>>(self, mut map: M) -> Result<Self::Value, M::Error> {
            let mut result = BTreeMap::new();
            while let Some((name, path)) = map.next_entry()? {
                if result.insert(name, path).is_some() {
                    return Err(serde::de::Error::custom("duplicate executable name"));
                }
            }
            Ok(result)
        }
    }
    input.deserialize_map(Entries)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Reference {
    locator: String,
    payload_id: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Inventory {
    schema: String,
    file_count: u64,
    total_length: u64,
    sha256: String,
}

pub(super) fn payload_id(platform: &str, inventory: &str) -> String {
    let input = format!(
        "onzoa.tool-payload/v1\nplatformTargetId={platform}\ninventory.sha256={inventory}"
    );
    format!("{:x}", Sha256::digest(input.as_bytes()))
}

fn locate(tools: &Path, reference: &Reference, release: &Release) -> Result<PathBuf, String> {
    if !(7..=12).contains(&reference.locator.len())
        || !reference.payload_id.starts_with(&reference.locator)
        || reference.payload_id != payload_id(&release.platform_target_id, &release.inventory.sha256)
    {
        return Err("invalid payload reference".into());
    }
    let pool = find_exact_child(tools, "_", "payload pool")?;
    assert_regular_directory(&pool, "payload pool")?;
    let root = find_exact_child(&pool, &reference.locator, "payload directory")?;
    assert_regular_directory(&root, "payload directory")?;
    Ok(root)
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

fn valid_path(path: &str) -> bool {
    !path.eq_ignore_ascii_case(TOOL_MANIFEST_NAME)
        && path.split('/').all(|segment| {
            let stem = segment.split('.').next().unwrap().trim_end().to_ascii_lowercase();
            !segment.is_empty()
                && !segment.ends_with(['.', ' '])
                && !segment.contains(['\\', ':', '*', '?', '"', '<', '>', '|', '~'])
                && !segment.chars().any(char::is_control)
                && !matches!(stem.as_str(), "nul" | "prn" | "con" | "aux" | "conin$" | "conout$")
                && !["com", "lpt"].iter().any(|prefix| {
                    stem.strip_prefix(prefix).is_some_and(|n| {
                        n.chars().count() == 1 && "0123456789¹²³".contains(n)
                    })
                })
        })
}

fn executable(root: &Path, release: &Release, name: &str) -> Result<(PathBuf, u64), String> {
    for (key, relative) in &release.executables {
        assert_safe_segment(key, "executable name")?;
        if !valid_path(relative) {
            return Err(format!("invalid executable path for '{key}'"));
        }
    }
    let relative = release.executables.get(name)
        .ok_or_else(|| format!("Tool Release does not match selected executable '{name}'"))?;
    let mut current = root.to_owned();
    let mut parts = relative.split('/').peekable();
    while let Some(part) = parts.next() {
        current = find_exact_child(&current, part, "payload path")?;
        if parts.peek().is_some() {
            assert_regular_directory(&current, "payload path")?;
        }
    }
    let metadata = assert_regular_file(&current, "payload executable")?;
    if metadata.len() == 0 {
        return Err(format!("empty Tool Release executable: {}", current.display()));
    }
    Ok((current, metadata.len()))
}

pub(super) fn resolve(
    tools: &Path,
    tool: &ToolId,
    version: Version,
    platform: &str,
    name: &str,
    root: PathBuf,
) -> Result<ResolvedToolRelease, String> {
    assert_regular_directory(&root, "Tool Release root")?;
    let manifest_path = find_exact_child(&root, TOOL_MANIFEST_NAME, "Tool Release manifest")?;
    let encoded = read_manifest(&manifest_path, MAXIMUM_MANIFEST_BYTES)?;
    let release: Release = serde_json::from_slice(&encoded)
        .map_err(|e| format!("invalid Tool Release '{}': {e}", manifest_path.display()))?;
    if release.schema != TOOL_SCHEMA {
        return Err(format!("unsupported Tool Release schema '{}'", release.schema));
    }
    if release.tool != tool.as_str() || release.version != version.to_string()
        || release.platform_target_id != platform
    {
        return Err(format!("Tool Release does not match selected tool '{tool}' {version} for {platform}"));
    }
    validate_inventory(&release.inventory)?;
    if tool.as_str() == "onzoa/core/host"
        && (release.payload.is_some() || release.inventory.file_count != 1
            || release.executables.len() != 1 || name != "onzoa-host.exe"
            || release.executables.get(name).map(String::as_str) != Some(name))
    {
        return Err("Host requires an inline onzoa-host.exe".into());
    }
    let payload_root = if let Some(reference) = &release.payload {
        if fs::read_dir(&root).map_err(|e| e.to_string())?.count() != 1 {
            return Err(format!("detached Tool Release membership is invalid: {}", root.display()));
        }
        locate(tools, reference, &release)?
    } else {
        if release.inventory.file_count == 1
            && fs::read_dir(&root).map_err(|e| e.to_string())?.count() != 2
        {
            return Err(format!("inline Tool Release membership is invalid: {}", root.display()));
        }
        root.clone()
    };
    let (executable_path, executable_length) = executable(&payload_root, &release, name)?;
    Ok(ResolvedToolRelease {
        tool: tool.clone(),
        version,
        platform_target_id: release.platform_target_id,
        root,
        payload_root,
        metadata: release.metadata,
        manifest_path,
        executable_path,
        executable_length,
        declared_inventory_sha256: release.inventory.sha256,
    })
}
