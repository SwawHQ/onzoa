use std::fmt::Write;
use std::fs::File;

use onzoa_protocol::{InstalledTools, SkillInvocationTarget, SkillTree};

use super::super::identity::HostIdentity;
use crate::dispatch::PLATFORM_TARGET_ID;
use crate::wire::{self, KIND_RESULT};

pub(super) fn invoke(
    pipe: &mut File,
    identity: &HostIdentity,
    target: &SkillInvocationTarget,
    arguments: impl IntoIterator<Item = Vec<u16>>,
) -> Result<(), String> {
    if arguments.into_iter().next().is_some() {
        return Err("usage: [<SkillTreeId>[/<SkillPath>]/].sync/check".into());
    }

    let tools = InstalledTools::open(identity.onzoa_root())?;
    let mut output = String::new();
    let mut checked = 0;
    let mut failed = 0;
    SkillTree::visit_skills(
        identity.user_home(),
        target.skill_tree_id(),
        target.skill_path(),
        |path, declaration| {
            checked += 1;
            let result = declaration.and_then(|skill| {
                let tool = skill.tool();
                let version = skill.version();
                let entry = skill.executable();
                let release = tools.select(tool, version, PLATFORM_TARGET_ID, entry)
                    .map_err(|e| format!("{tool} {version} {entry} - {e}"))?;
                Ok(format!("{tool} {} {entry}", release.version()))
            });
            match result {
                Ok(binding) => writeln!(output, "[OK] {path} -> {binding}").unwrap(),
                Err(error) => {
                    failed += 1;
                    let reason = error.lines().next().unwrap_or("invalid skill or tool");
                    writeln!(output, "[FAIL] {path} -> {reason}").unwrap();
                }
            }
            // Keep each frame bounded and never split a report line.
            if output.len() >= wire::MAXIMUM_PAYLOAD_BYTES / 2 {
                wire::write_utf8_stdout(pipe, &output)?;
                output.clear();
            }
            Ok(())
        },
    )?;
    writeln!(output, "{checked} checked, {failed} failed").unwrap();
    wire::write_utf8_stdout(pipe, &output)?;
    let code = u32::from(failed != 0);
    wire::write_frame(pipe, KIND_RESULT, &code.to_le_bytes())
}
