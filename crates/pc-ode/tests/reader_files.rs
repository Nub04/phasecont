//! What the file loader says about a link that leaves the model folder and
//! about a file that is not UTF-8.

use std::path::{Path, PathBuf};

use pc_ode::{FsLoader, SourceMap, load};

/// A folder under the system temporary folder, removed on drop.
struct Tmp(PathBuf);

impl Tmp {
    fn new(name: &str) -> Tmp {
        let dir = std::env::temp_dir().join(format!("pc-ode-reader-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("temporary folder");
        Tmp(dir)
    }

    fn write(&self, name: &str, bytes: &[u8]) -> PathBuf {
        let path = self.0.join(name);
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).expect("folder");
        }
        std::fs::write(&path, bytes).expect("file");
        path
    }
}

impl Drop for Tmp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// The messages of loading `top` with includes confined to its folder.
fn messages(top: &Path) -> Vec<String> {
    let mut map = SourceMap::new();
    let mut loader = FsLoader::new();
    loader
        .confine_to(top.parent().expect("folder"), " HINT")
        .expect("folder");
    let file = loader.load_top(&mut map, top).expect("top file");
    let loaded = load(file, &mut map, &mut loader);
    loaded.diagnostics.into_iter().map(|d| d.message).collect()
}

#[cfg(unix)]
#[test]
fn a_dangling_link_does_not_tell_whether_an_outside_file_exists() {
    use std::os::unix::fs::symlink;
    let tmp = Tmp::new("dangling");
    tmp.write("out/secret.inc", b"par a=1\n");
    let model = tmp.0.join("model");
    std::fs::create_dir_all(&model).expect("folder");
    let cases = [
        ("there.inc", "../out/secret.inc"),
        ("gone.inc", "../out/nothere.inc"),
        ("nodir.inc", "../out/no/such/folder/x.inc"),
        ("chain.inc", "gone.inc"),
    ];
    for (link, target) in cases {
        symlink(target, model.join(link)).expect("link");
    }
    symlink("../out/missing-folder", model.join("dir")).expect("link");
    let names = [
        "there.inc",
        "gone.inc",
        "nodir.inc",
        "chain.inc",
        "dir/x.inc",
    ];
    for name in names {
        let top = tmp.write(
            "model/a.ode",
            format!("#include {name}\nx'=-x\n").as_bytes(),
        );
        let got = messages(&top);
        assert!(
            got.iter().any(|m| m.contains("outside the folder tree")),
            "{name}: {got:#?}"
        );
    }
    // A link that stays inside says what is wrong with it.
    symlink("nothere.inc", model.join("inside.inc")).expect("link");
    let top = tmp.write("model/b.ode", b"#include inside.inc\nx'=-x\n");
    let got = messages(&top);
    assert!(
        got.iter()
            .any(|m| !m.contains("outside") && m.contains("inside.inc")),
        "{got:#?}"
    );
    // A loop of links is still an error.
    symlink("loop.inc", model.join("loop.inc")).expect("link");
    let top = tmp.write("model/c.ode", b"#include loop.inc\nx'=-x\n");
    assert!(!messages(&top).is_empty());
}
