use super::*;
use serde::de::{MapAccess, Visitor};
use std::collections::{BTreeMap, HashSet};

pub(super) const MAXIMUM_RELEASE_BYTES: u64 = 1024 * 1024;
const PAYLOAD_MANIFEST: &str = "onzoa.payload.json";

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Release {
    schema: String,
    tool: String,
    version: String,
    platform_target_id: String,
    payload: Reference,
    #[serde(deserialize_with = "entries")]
    executables: BTreeMap<String, String>,
    critical_files: Vec<CriticalFile>,
    #[serde(default, deserialize_with = "metadata")]
    metadata: Option<serde_json::Map<String, serde_json::Value>>,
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
#[serde(deny_unknown_fields)]
struct CriticalFile {
    path: String,
    length: u64,
    sha256: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Payload {
    schema: String,
    payload_id: String,
    platform_target_id: String,
    inventory: Inventory,
    #[serde(default)]
    hint: String,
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

fn locate(tools: &Path, reference: &Reference, platform: &str) -> Result<PathBuf, String> {
    if !is_lowercase_sha256(&reference.payload_id)
        || !(7..=12).contains(&reference.locator.len())
        || !reference.payload_id.starts_with(&reference.locator)
    {
        return Err("invalid payload reference".into());
    }
    let pool = find_exact_child(tools, "_", "payload pool")?;
    assert_regular_directory(&pool, "payload pool")?;
    let root = find_exact_child(&pool, &reference.locator, "payload directory")?;
    assert_regular_directory(&root, "payload directory")?;
    let path = find_exact_child(&root, PAYLOAD_MANIFEST, "payload manifest")?;
    let manifest: Payload = serde_json::from_slice(&read_manifest(&path, MAXIMUM_MANIFEST_BYTES)?)
        .map_err(|e| format!("invalid payload manifest: {e}"))?;
    let inventory = &manifest.inventory;
    if manifest.schema != "onzoa.tool-payload/v1"
        || manifest.platform_target_id != platform
        || manifest.payload_id != reference.payload_id
        || manifest.payload_id != payload_id(platform, &inventory.sha256)
        || inventory.schema != "onzoa.file-inventory/v1"
        || !(1..=200_000).contains(&inventory.file_count)
        || inventory.total_length == 0
        || !is_lowercase_sha256(&inventory.sha256)
        || manifest.hint.encode_utf16().count() > 256
    {
        return Err(format!("invalid Tool Release payload: {}", root.display()));
    }
    Ok(root)
}

fn valid_path(path: &str) -> bool {
    !path.eq_ignore_ascii_case(PAYLOAD_MANIFEST)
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

fn executable(root: &Path, release: &Release, name: &str) -> Result<(PathBuf, String, u64), String> {
    let mut files = BTreeMap::new();
    let mut seen = HashSet::new();
    for file in &release.critical_files {
        if !valid_path(&file.path)
            || !is_lowercase_sha256(&file.sha256)
            || !seen.insert(file.path.to_lowercase())
        {
            return Err(format!("invalid or duplicate critical file '{}'", file.path));
        }
        files.insert(file.path.as_str(), file);
    }
    for (key, relative) in &release.executables {
        assert_safe_segment(key, "executable name")?;
        if !files.contains_key(relative.as_str()) {
            return Err(format!("undeclared critical file for '{key}'"));
        }
    }
    let relative = release.executables.get(name)
        .ok_or_else(|| format!("missing executable '{name}'"))?;
    let file = files[relative.as_str()];
    let mut current = root.to_owned();
    let mut parts = relative.split('/').peekable();
    while let Some(part) = parts.next() {
        current = find_exact_child(&current, part, "payload path")?;
        if parts.peek().is_some() {
            assert_regular_directory(&current, "payload path")?;
        }
    }
    let metadata = assert_regular_file(&current, "payload executable")?;
    if metadata.len() != file.length || sha256_file(&current)? != file.sha256 {
        return Err(format!("payload executable integrity failure: {}", current.display()));
    }
    Ok((current, file.sha256.clone(), file.length))
}

pub(super) fn resolve(
    tools: &Path,
    tool: &ToolId,
    version: Version,
    platform: &str,
    name: &str,
    root: PathBuf,
    encoded: &[u8],
) -> Result<ResolvedToolRelease, String> {
    if tool.as_str() == "onzoa/core/host" {
        return Err("Host requires an inline v1 Tool Release".into());
    }
    let manifest_path = find_exact_child(&root, TOOL_MANIFEST_NAME, "Tool Release manifest")?;
    if fs::read_dir(&root).map_err(|e| e.to_string())?.count() != 1 {
        return Err("invalid v2 Tool Release membership".into());
    }
    let release: Release = serde_json::from_slice(encoded)
        .map_err(|e| format!("invalid v2 Tool Release: {e}"))?;
    if release.schema != "onzoa.tool/v2"
        || release.tool != tool.as_str()
        || release.version != version.to_string()
        || release.platform_target_id != platform
    {
        return Err("v2 Tool Release identity mismatch".into());
    }
    let payload_root = locate(tools, &release.payload, platform)?;
    let (executable_path, executable_sha256, executable_length) =
        executable(&payload_root, &release, name)?;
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
        executable_sha256,
    })
}
