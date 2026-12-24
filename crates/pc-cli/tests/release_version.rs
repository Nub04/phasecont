//! The version of the engine crates is the release number of the toolbox.

/// The value that `function v = toolboxVersion` of `buildfile.m` returns.
fn toolbox_version(buildfile: &str) -> Option<&str> {
    buildfile
        .lines()
        .skip_while(|l| !l.starts_with("function v = toolboxVersion"))
        .take_while(|l| *l != "end")
        .find_map(|l| l.strip_prefix("v = \"")?.strip_suffix("\";"))
}

#[test]
fn the_crates_have_the_version_of_the_toolbox() {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../buildfile.m");
    let text = std::fs::read_to_string(path).unwrap().replace("\r\n", "\n");
    assert_eq!(
        toolbox_version(&text),
        Some(env!("CARGO_PKG_VERSION")),
        "toolboxVersion in buildfile.m and version in Cargo.toml must be the same"
    );
}
