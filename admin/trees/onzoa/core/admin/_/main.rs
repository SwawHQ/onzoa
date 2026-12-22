use std::process::ExitCode;

fn main() -> ExitCode {
    match onzoa_admin::run(std::env::args_os().skip(1).collect()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("onzoa-admin: {error}");
            ExitCode::FAILURE
        }
    }
}
