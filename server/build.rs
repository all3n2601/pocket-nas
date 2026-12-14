fn main() {
    println!("cargo:rustc-check-cfg=cfg(web_dist_embed)");
    println!("cargo:rerun-if-changed=../web/dist/index.html");
    println!("cargo:rerun-if-changed=../web/dist");

    let manifest = std::env::var("CARGO_MANIFEST_DIR").unwrap_or_default();
    let index = std::path::Path::new(&manifest).join("../web/dist/index.html");
    if index.is_file() {
        println!("cargo:rustc-cfg=web_dist_embed");
    }
}
