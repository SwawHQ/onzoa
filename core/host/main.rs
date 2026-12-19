fn main() {
    if let Err(error) = onzoa_host::run() {
        eprintln!("[ERROR] {error}");
        std::process::exit(1);
    }
}
