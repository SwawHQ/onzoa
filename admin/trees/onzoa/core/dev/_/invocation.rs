use std::ffi::OsString;

use onzoa_protocol::InvocationContext;

pub(crate) fn run(arguments: Vec<OsString>) -> Result<i32, String> {
    let [resource, dynamic @ ..] = arguments.as_slice() else {
        return Err(usage());
    };
    let resource = resource
        .to_str()
        .ok_or_else(|| "Resource path must be valid Unicode".to_owned())?;
    #[cfg(windows)]
    if resource == "dev/windows-powershell" {
        let context = InvocationContext::from_environment()?;
        return crate::powershell::run(context.user_home(), dynamic);
    }
    if resource == crate::bun::mode::RESOURCE_PATH {
        let context = InvocationContext::from_environment()?;
        crate::bun::mode::execute::run(context.user_home(), dynamic).map(|()| 0)
    } else {
        Err(format!("unsupported Dev Resource path '{resource}'"))
    }
}

fn usage() -> String {
    format!(
        "expected: onzoa-dev {} [managed|disabled]",
        crate::bun::mode::RESOURCE_PATH
    )
}
