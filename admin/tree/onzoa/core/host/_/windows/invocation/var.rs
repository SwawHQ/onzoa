use std::fmt::Write;
use std::fs::File;

use onzoa_protocol::{SkillInvocationTarget, VariableScope};

use super::super::identity::HostIdentity;
use crate::wire::{self, KIND_RESULT};

pub(super) fn invoke(
    pipe: &mut File,
    identity: &HostIdentity,
    target: &SkillInvocationTarget,
    caller_cwd: &str,
    arguments: impl IntoIterator<Item = Vec<u16>>,
) -> Result<(), String> {
    let mut args = arguments.into_iter();
    let selected = args
        .next()
        .map(|units| String::from_utf16(&units))
        .transpose()
        .map_err(|_| "variable name is not valid UTF-16")?;
    if args.next().is_some() {
        return Err("usage: .var [NAME]".into());
    }

    let variables = VariableScope::load(
        identity.user_home(),
        caller_cwd,
        target.skill_tree_id(),
        target.skill_path(),
        None,
    )?
    .resolve()?;
    let mut output = String::new();
    for (name, variable) in variables.0 {
        if selected.as_ref().is_some_and(|key| key != &name) {
            continue;
        }
        if !output.is_empty() {
            output.push('\n');
        }
        if variable.value.chars().any(char::is_control) {
            writeln!(output, "{name} = {:?}", variable.value).unwrap();
        } else {
            writeln!(output, "{name} = {}", variable.value).unwrap();
        }
        if !variable.description.is_empty() {
            writeln!(output, "  {}", variable.description).unwrap();
        }
        if let Some(expression) = variable.expression {
            writeln!(output, "  definition = {expression:?}").unwrap();
        }
        writeln!(output, "  source = {}", variable.source).unwrap();
        writeln!(output, "  export = {}", variable.export).unwrap();
        if output.len() > wire::MAXIMUM_PAYLOAD_BYTES {
            return Err("variable list too large, query one name".into());
        }
    }
    if output.is_empty() {
        return Err("unknown variable in this scope".into());
    }
    wire::write_utf8_stdout(pipe, &output)?;
    wire::write_frame(pipe, KIND_RESULT, &0_u32.to_le_bytes())
}
