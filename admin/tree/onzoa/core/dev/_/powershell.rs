use std::ffi::OsString;
use std::os::windows::{ffi::OsStringExt, process::CommandExt};
use std::path::{Path, PathBuf};
use std::process::Command;

use onzoa_protocol::SkillTree;
use windows_sys::Win32::System::{
    SystemInformation::GetSystemDirectoryW, Threading::CREATE_NO_WINDOW,
};

pub(super) fn run(home: &Path, arguments: &[OsString]) -> Result<i32, String> {
    let Some((script, dynamic)) = arguments.split_first() else {
        return Err("expected a Windows PowerShell script".into());
    };
    let script = declared_script(home, Path::new(script))?;
    let status = Command::new(windows_powershell()?)
        .creation_flags(CREATE_NO_WINDOW)
        .args(["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned", "-File"])
        .arg(script)
        .args(dynamic)
        .status()
        .map_err(|error| format!("cannot run Windows PowerShell: {error}"))?;
    status.code().ok_or_else(|| "Windows PowerShell returned no exit code".into())
}

// A skill without a script must not turn an arbitrary dynamic argument into a script path.
fn declared_script(home: &Path, script: &Path) -> Result<String, String> {
    let trees = home.join("tree").canonicalize().map_err(|error| error.to_string())?;
    let relative = script.strip_prefix(&trees)
        .ok().and_then(Path::to_str)
        .ok_or("expected a script in the current user's Skill Tree")?
        .replace('\\', "/");
    let (tree, skill) = relative.split_once("/_/")
        .and_then(|(node, _)| node.split_once('/'))
        .ok_or("expected a script in a skill implementation directory")?;
    let node = SkillTree::open_named(home, tree)?.find(skill)?;
    let declaration = node.declaration();
    if node.script_path() != Some(script)
        || declaration.tool().as_str() != "onzoa/core/dev"
        || declaration.arguments() != ["dev/windows-powershell"]
        || script.extension().and_then(|s| s.to_str()) != Some("ps1")
    {
        return Err("expected a declared Windows PowerShell skill script".into());
    }

    // Windows PowerShell 5.1 -File expects DOS or UNC syntax.
    let path = script.to_str().ok_or("expected a Unicode script path")?;
    Ok(match path.strip_prefix(r"\\?\UNC\") {
        Some(unc) => format!(r"\\{unc}"),
        None => path.strip_prefix(r"\\?\").unwrap_or(path).to_owned(),
    })
}

fn windows_powershell() -> Result<PathBuf, String> {
    let mut buffer = [0u16; 260];
    // SAFETY: buffer is writable for the supplied number of UTF-16 code units.
    let length = unsafe { GetSystemDirectoryW(buffer.as_mut_ptr(), buffer.len() as u32) } as usize;
    if length == 0 || length >= buffer.len() {
        return Err("cannot locate the Windows system directory".into());
    }
    let system = PathBuf::from(OsString::from_wide(&buffer[..length]));
    Ok(system.join(r"WindowsPowerShell\v1.0\powershell.exe"))
}
