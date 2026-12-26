mod inventory;
mod publish;
mod tree;

#[cfg(test)]
mod tests;

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use onzoa_protocol::{InstalledTools, ToolManifest};

const PLATFORM: &str = "x86_64-pc-windows-msvc";

struct Candidate {
    manifest: ToolManifest,
    staged: Option<PathBuf>,
}

fn verify(root: &Path, expected: &ToolManifest) -> Result<(), String> {
    if ToolManifest::read_for_install(root, PLATFORM)? != *expected {
        return Err("conflicting manifest for the same tool version".into());
    }
    inventory::verify(root, expected).map_err(|e| e.to_string())
}

fn prepare(
    source: &Path,
    library: &Path,
    stage: &Path,
    plan: &mut BTreeMap<PathBuf, Candidate>,
) -> Result<(), String> {
    let manifest = ToolManifest::read_for_install(source, PLATFORM)?;
    let relative = manifest.relative_path();
    if let Some(previous) = plan.get(&relative) {
        return verify(source, &previous.manifest);
    }
    let staged = if let Some(existing) = publish::existing(library, &relative, false)? {
        inventory::verify(source, &manifest).map_err(|e| e.to_string())?;
        verify(&existing, &manifest)
            .map_err(|e| format!("installed release '{}' cannot be reused: {e}", existing.display()))?;
        None
    } else {
        let dir = stage.join(plan.len().to_string());
        fs::create_dir(&dir).map_err(|e| format!("cannot create staged tool directory: {e}"))?;
        inventory::copy(source, &dir, &manifest).map_err(|e| format!("cannot stage tool: {e}"))?;
        verify(&dir, &manifest)?;
        Some(dir)
    };
    plan.insert(relative, Candidate { manifest, staged });
    Ok(())
}

pub(super) fn sync(home: &Path, cwd: &Path, input: &Path) -> Result<(), String> {
    tree::directory(home).map_err(|e| format!("invalid invoking UserHome: {e}"))?;
    let root = home.parent().ok_or("cannot derive OnzoaRoot from UserHome")?;
    let tools = InstalledTools::open(root)?;
    let library = tools.root();
    let sources = tree::source(cwd, input, library)
        .and_then(tree::discover)
        .map_err(|e| format!("cannot discover tools in '{}': {e}", input.display()))?;

    let _lock = publish::acquire(library)?;
    let stage = publish::Stage::new(library)?;
    let mut plan = BTreeMap::new();
    for source in sources {
        prepare(&source, library, &stage.0, &mut plan)
            .map_err(|e| format!("{}: {e}", source.display()))?;
    }

    // Validate the entire collection first. Publication is atomic per release.
    for (relative, candidate) in plan {
        let status = if let Some(staged) = candidate.staged {
            publish::commit(library, &relative, &staged)?;
            "INSTALLED"
        } else {
            "REUSED"
        };
        let manifest = candidate.manifest;
        println!("[{status}] {} {} {PLATFORM}", manifest.tool(), manifest.version());
    }
    Ok(())
}
