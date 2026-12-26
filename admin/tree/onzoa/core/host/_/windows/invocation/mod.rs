mod help;
mod node;
mod sync_check;
mod var;

use std::fs::File;

use onzoa_protocol::{SkillInvocationTarget, InvocationMethod};

use super::identity::HostIdentity;

pub(super) fn invoke(
    pipe: &mut File,
    identity: &HostIdentity,
    target: &SkillInvocationTarget,
    caller_cwd: &str,
    arguments: impl IntoIterator<Item = Vec<u16>>,
) -> Result<(), String> {
    match target.method() {
        InvocationMethod::Node => node::invoke(pipe, identity, target, caller_cwd, arguments),
        InvocationMethod::Help => help::invoke(pipe, identity, target, arguments),
        InvocationMethod::Var => var::invoke(pipe, identity, target, caller_cwd, arguments),
        InvocationMethod::SyncCheck => sync_check::invoke(pipe, identity, target, arguments),
        method => Err(format!(
            "Host invocation method '/.{}' is not implemented",
            method.name()
        )),
    }
}
