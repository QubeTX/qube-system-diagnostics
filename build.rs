use clap::CommandFactory;

#[path = "src/cli.rs"]
mod cli;

fn main() -> std::io::Result<()> {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rerun-if-changed=src/collectors/macos_nvme.c");
        println!("cargo:rerun-if-changed=src/collectors/macos_sockets.c");
        println!("cargo:rerun-if-changed=src/cli.rs");
        cc::Build::new()
            .file("src/collectors/macos_sockets.c")
            .file("src/collectors/macos_nvme.c")
            .compile("sd_mac_probes");
    }
    let out_dir =
        std::path::PathBuf::from(std::env::var_os("OUT_DIR").ok_or(std::io::ErrorKind::NotFound)?);

    let cmd = cli::Cli::command();
    let man = clap_mangen::Man::new(cmd);
    let mut buffer: Vec<u8> = Default::default();
    man.render(&mut buffer)?;

    std::fs::write(out_dir.join("sd300.1"), buffer)?;

    Ok(())
}
