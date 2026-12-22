fn main() {
    match onzoa_dev::run(std::env::args_os().skip(1).collect()) {
        Ok(code) => std::process::exit(code),
        Err(error) => {
            eprintln!("onzoa-dev: {error}");
            std::process::exit(1)
        }
    }
}
