//! An include line that names a path longer than the system opens is refused
//! by its length, before the path is walked name by name.

use pc_ode::include::{FsLoader, SourceLoader};
use pc_ode::{FileId, SourceMap};

/// A loader that has read `top` and the name it knows that file by.
fn loader_for(top: &std::path::Path, confine: bool) -> (FsLoader, FileId, String) {
    let mut loader = FsLoader::new();
    if confine {
        loader.confine_to(top.parent().unwrap(), "").unwrap();
    }
    let mut map = SourceMap::default();
    let id = loader.load_top(&mut map, top).unwrap();
    let name = map.name(id).to_string();
    (loader, id, name)
}

fn folder(label: &str) -> std::path::PathBuf {
    let path = std::env::temp_dir().join(format!("pc-ode-{label}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&path);
    std::fs::create_dir_all(&path).unwrap();
    let path = std::fs::canonicalize(&path).unwrap();
    std::fs::write(path.join("top.ode"), "x'=-x\ndone\n").unwrap();
    std::fs::write(path.join("ok.inc"), "par kk=2\n").unwrap();
    path
}

#[test]
fn a_path_longer_than_the_system_opens_is_refused_by_its_length() {
    let dir = folder("long");
    // Above the limit of every system (32767 bytes is the largest).
    let long = format!("{}ok.inc", "a/".repeat(20_000));
    for confine in [false, true] {
        let (mut loader, id, name) = loader_for(&dir.join("top.ode"), confine);
        let err = loader.load(id, &name, &long).unwrap_err();
        assert!(err.contains("the path is too long"), "{err}");
        // The message does not print the whole path back.
        assert!(err.len() < 1000, "{} bytes", err.len());
    }
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn a_path_under_the_limit_is_read_as_before() {
    let dir = folder("under");
    // Under 1024 bytes with the temporary folder, the most macOS opens.
    let long = format!("{}ok.inc", "./".repeat(300));
    for confine in [false, true] {
        let (mut loader, id, name) = loader_for(&dir.join("top.ode"), confine);
        let (_, text) = loader.load(id, &name, &long).unwrap();
        assert_eq!(text, "par kk=2\n");
    }
    let _ = std::fs::remove_dir_all(&dir);
}

/// Each link puts another 1000 bytes of names behind the next link, so the
/// path grows with every link that is followed. A link of macOS holds at most
/// 1023 bytes.
#[cfg(unix)]
#[test]
fn a_chain_of_links_that_grows_the_path_is_refused_by_its_length() {
    let dir = folder("chain");
    let tail = "/a".repeat(500);
    for i in 0..40 {
        std::os::unix::fs::symlink(format!("l{}{tail}", i + 1), dir.join(format!("l{i}"))).unwrap();
    }
    let (mut loader, id, name) = loader_for(&dir.join("top.ode"), true);
    let err = loader.load(id, &name, "l0").unwrap_err();
    assert!(err.contains("the path is too long"), "{err}");
    let _ = std::fs::remove_dir_all(&dir);
}
