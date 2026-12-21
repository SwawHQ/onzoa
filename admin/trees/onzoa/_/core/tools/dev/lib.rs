use std::ffi::OsString;

mod bun;
mod invocation;
#[cfg(windows)]
mod powershell;
mod setup;

pub fn run(arguments: Vec<OsString>) -> Result<i32, String> {
    invocation::run(arguments)
}
