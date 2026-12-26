use std::ffi::OsString;
use std::path::Path;

use onzoa_protocol::InvocationContext;

use crate::user::{self, UserId};

const USAGE: &str = "usage: core/admin/user/create <UserId> | .sync <local-directory>";

pub(crate) fn run(arguments: Vec<OsString>) -> Result<(), String> {
    if let [domain, operation, rest @ ..] = arguments.as_slice()
        && domain == "tool" && operation == "sync"
    {
        let [source] = rest else {
            return Err("usage: .sync <local-directory>".into());
        };
        let context = InvocationContext::from_environment()?;
        let cwd = std::env::var_os("ONZOA_CWD").ok_or("ONZOA_CWD is required")?;
        return crate::tool::sync(context.user_home(), Path::new(&cwd), Path::new(source));
    }
    let [domain, operation, raw_user_id] = arguments.as_slice() else {
        return Err(USAGE.to_owned());
    };
    if domain != "user" || operation != "create" {
        return Err(USAGE.to_owned());
    }
    let raw_user_id = raw_user_id
        .to_str()
        .ok_or_else(|| "UserId must be Unicode".to_owned())?;
    let user_id = UserId::parse(raw_user_id).map_err(|error| error.to_string())?;
    let context = InvocationContext::from_environment()?;
    user::create(context.user_home(), &user_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_unknown_or_incomplete_commands() {
        for arguments in [
            vec![],
            vec!["user".into()],
            vec!["user".into(), "delete".into(), "alice".into()],
            vec!["user".into(), "create".into()],
        ] {
            assert_eq!(run(arguments).unwrap_err(), USAGE);
        }
    }

    #[test]
    fn rejects_an_invalid_user_id_before_reading_environment() {
        let error = run(vec!["user".into(), "create".into(), "Admin".into()]).unwrap_err();

        assert!(error.contains("lowercase ASCII"));
    }
}
