use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;

mod environment;
mod identity;
mod invocation;
mod process;
mod security;
mod server;

use identity::HostIdentity;

pub(super) fn run() -> Result<(), String> {
    let identity = HostIdentity::discover()?;
    server::serve(identity)
}

fn os_string(value: &[u16], description: &str) -> Result<OsString, String> {
    if value.contains(&0) {
        return Err(format!("{description} contains NUL"));
    }
    Ok(OsString::from_wide(value))
}
