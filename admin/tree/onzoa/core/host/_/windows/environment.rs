use std::collections::BTreeMap;
use std::ffi::OsString;
use std::os::windows::ffi::OsStrExt;

// CreateProcessW consumes a sorted, double-NUL-terminated block. Never edit
// the resident Host environment while other invocations are running.
pub(super) fn block(overrides: &[(String, Option<String>)]) -> Vec<u16> {
    let mut entries = BTreeMap::new();
    for (name, value) in std::env::vars_os() {
        let key = name.to_ascii_uppercase();
        if !key.as_encoded_bytes().starts_with(b"ONZOA_") {
            entries.insert(key, (name, value));
        }
    }
    for (name, value) in overrides {
        let key = OsString::from(name);
        if let Some(value) = value {
            entries.insert(key.clone(), (key, OsString::from(value)));
        } else {
            entries.remove(&key);
        }
    }
    let mut block = Vec::new();
    for (name, value) in entries.into_values() {
        block.extend(name.encode_wide());
        block.push(b'=' as u16);
        block.extend(value.encode_wide());
        block.push(0);
    }
    if block.is_empty() {
        block.push(0);
    }
    block.push(0);
    block
}
