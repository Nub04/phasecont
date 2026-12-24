//! Runs `pc-cli licenses` on fixture workspaces written under the target
//! directory. The fixtures use path dependencies only, so no network is needed.

mod common;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use common::{code, stderr, stdout};

/// A fresh empty directory for one test.
fn scratch(name: &str) -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("licenses-{name}"));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).expect("create scratch dir");
    dir
}

fn write(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().expect("parent")).expect("create dir");
    fs::write(path, text).expect("write file");
}

/// Writes a library crate `name` next to the workspace.
fn lib_crate(root: &Path, name: &str, license: Option<&str>, extra: &str) {
    write(
        &root.join(name).join("Cargo.toml"),
        &format!(
            "[package]\nname = \"{name}\"\nversion = \"1.2.3\"\nedition = \"2021\"\n\
             license = \"MIT\"\n{extra}"
        ),
    );
    write(&root.join(name).join("src/lib.rs"), "");
    if let Some(text) = license {
        write(&root.join(name).join("LICENSE-MIT"), text);
    }
}

/// Writes the workspace `root/ws` with one member `app` and returns its path.
/// `app` depends on `withlic`, builds with `buildlic` and tests with `devonly`
/// (which has no license file); `extra_dep` adds one more normal dependency.
fn fixture(root: &Path, extra_dep: Option<&str>) -> PathBuf {
    lib_crate(root, "withlic", Some("with license\r\ntext\n"), "");
    lib_crate(root, "buildlic", Some("build license\n"), "");
    lib_crate(root, "devonly", None, "");
    lib_crate(root, "nolic", None, "");
    let ws = root.join("ws");
    write(
        &ws.join("Cargo.toml"),
        "[workspace]\nmembers = [\"app\"]\nresolver = \"2\"\n",
    );
    let extra = extra_dep
        .map(|n| format!("{n} = {{ path = \"../../{n}\" }}\n"))
        .unwrap_or_default();
    write(
        &ws.join("app/Cargo.toml"),
        &format!(
            "[package]\nname = \"app\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\
             [dependencies]\nwithlic = {{ path = \"../../withlic\" }}\n{extra}\
             [build-dependencies]\nbuildlic = {{ path = \"../../buildlic\" }}\n\
             [dev-dependencies]\ndevonly = {{ path = \"../../devonly\" }}\n"
        ),
    );
    write(&ws.join("app/src/lib.rs"), "");
    write(&ws.join("app/build.rs"), "fn main() {}\n");
    let lock = Command::new(env!("CARGO"))
        .args(["generate-lockfile", "--offline"])
        .current_dir(&ws)
        .output()
        .expect("run cargo");
    assert!(lock.status.success(), "{}", stderr(&lock));
    ws
}

const TARGET: &str = "x86_64-pc-windows-gnu";

#[test]
fn writes_sorted_sections_and_skips_dev_only_and_workspace_crates() {
    let root = scratch("ok");
    let ws = fixture(&root, None);
    let out = root.join("out.txt");
    let o = common::run(
        &ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
        ],
    );
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    assert!(stdout(&o).is_empty());
    let text = fs::read_to_string(&out).expect("output file");
    let want = "== buildlic 1.2.3 (MIT) ==\n--- LICENSE-MIT ---\nbuild license\n\n\
                == withlic 1.2.3 (MIT) ==\n--- LICENSE-MIT ---\nwith license\ntext\n\n";
    assert_eq!(text, want);
}

/// A workspace crate adds its NOTICE file, for ported code, but not its LICENSE file.
#[test]
fn a_workspace_crate_adds_only_its_notice_file() {
    let root = scratch("member-notice");
    let ws = fixture(&root, None);
    write(&ws.join("app/NOTICE"), "ported from elsewhere\n");
    write(&ws.join("app/LICENSE"), "project license\n");
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    let want = "== app 0.1.0 ((none declared)) ==\n--- NOTICE ---\nported from elsewhere\n\n\
                == buildlic 1.2.3 (MIT) ==\n--- LICENSE-MIT ---\nbuild license\n\n\
                == withlic 1.2.3 (MIT) ==\n--- LICENSE-MIT ---\nwith license\ntext\n\n";
    assert_eq!(text, want);
}

#[test]
fn a_crate_without_a_license_file_fails_and_is_named() {
    let root = scratch("missing");
    let ws = fixture(&root, Some("nolic"));
    let out = root.join("out.txt");
    let o = common::run(
        &ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
        ],
    );
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.starts_with("pc-cli: "), "{err}");
    assert!(err.contains("nolic 1.2.3"), "{err}");
    assert!(!out.exists(), "no output file on failure");
}

/// `cargo deny` reads only the `license` field, so a part under another license is found here.
#[test]
fn a_license_file_outside_the_list_fails_and_is_named() {
    let root = scratch("unlisted");
    lib_crate(&root, "mixed", Some("mit\n"), "");
    let ws = fixture(&root, Some("mixed"));
    write(
        &root.join("mixed/COPYING.PART"),
        "ported algorithms:\n- one\n\nMozilla Public License Version 2.0\n",
    );
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(
        err.contains("mixed 1.2.3: COPYING.PART names the mozilla public license"),
        "{err}"
    );
    assert!(!root.join("out.txt").exists(), "no output file on failure");
}

/// The one file of this kind that was accepted: the singular value decomposition in faer.
#[test]
fn the_accepted_file_of_faer_is_written() {
    let root = scratch("accepted");
    lib_crate(&root, "faer", Some("mit\n"), "");
    let ws = fixture(&root, Some("faer"));
    let mpl = "Mozilla Public License Version 2.0\n";
    write(&root.join("faer/COPYING.EIGEN.MPL2"), mpl);
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    assert!(
        text.contains(&format!("--- COPYING.EIGEN.MPL2 ---\n{mpl}")),
        "{text}"
    );
}

#[test]
fn unknown_package_is_an_error() {
    let root = scratch("nopkg");
    let ws = fixture(&root, None);
    let out = root.join("out.txt");
    let o = common::run(
        &ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "nothere",
            "--out",
            out.to_str().expect("utf-8 path"),
        ],
    );
    assert_eq!(code(&o), 1);
    assert!(stderr(&o).contains("nothere"), "{}", stderr(&o));
}

#[test]
fn missing_target_or_out_is_a_usage_error() {
    let root = scratch("usage");
    for args in [
        &["licenses", "--out", "x.txt"][..],
        &["licenses", "--target", TARGET],
        &["licenses", "--target", TARGET, "--out", "x", "extra"],
        &["licenses", "--target", TARGET, "--out", "x", "--frob"],
    ] {
        let o = common::run(&root, args);
        assert_eq!(code(&o), 2, "{args:?}");
        assert!(stderr(&o).contains("usage: pc-cli"), "{args:?}");
    }
}

/// Writes `root/ov/<name>/` with a license file, a SOURCE file and a VERSION file that
/// pins the override to the fixture crates' version 1.2.3.
fn override_for(root: &Path, name: &str, text: &str) {
    let dir = root.join("ov").join(name);
    write(&dir.join("LICENSE"), text);
    write(&dir.join("SOURCE"), "https://example.invalid/repo tag v9\n");
    write(&dir.join("VERSION"), "1.2.3\n");
}

fn run_with_overrides(root: &Path, ws: &Path) -> std::process::Output {
    let out = root.join("out.txt");
    let ov = root.join("ov");
    common::run(
        ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
            "--overrides",
            ov.to_str().expect("utf-8 path"),
        ],
    )
}

#[test]
fn an_override_stands_in_for_a_missing_license_file() {
    let root = scratch("ov-used");
    let ws = fixture(&root, Some("nolic"));
    override_for(&root, "nolic", "override text\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    assert!(text.contains("== nolic 1.2.3 (MIT) =="), "{text}");
    assert!(text.contains("supplied by PhaseCont"), "{text}");
    assert!(
        text.contains("https://example.invalid/repo tag v9"),
        "{text}"
    );
    assert!(text.contains("--- LICENSE ---\noverride text\n"), "{text}");
}

#[test]
fn own_license_files_win_over_an_override() {
    let root = scratch("ov-own");
    let ws = fixture(&root, None);
    override_for(&root, "withlic", "override text\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    assert!(text.contains("with license\ntext\n"), "{text}");
    assert!(!text.contains("override text"), "{text}");
    assert!(!text.contains("supplied by PhaseCont"), "{text}");
}

/// faer ships `COPYING*` files for the parts it ports and not its own license text.
#[test]
fn an_override_adds_the_license_of_a_crate_that_ships_only_copying_files() {
    let root = scratch("ov-copying");
    let ws = fixture(&root, Some("nolic"));
    write(&root.join("nolic/COPYING.PART"), "text of a part\n");
    override_for(&root, "nolic", "override text\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    let want = "== nolic 1.2.3 (MIT) ==\n\
                (LICENSE supplied by PhaseCont, taken from: https://example.invalid/repo tag v9)\n\
                --- LICENSE ---\noverride text\n\n--- COPYING.PART ---\ntext of a part\n\n";
    assert!(text.contains(want), "{text}");
}

#[test]
fn an_override_folder_without_the_crate_still_fails() {
    let root = scratch("ov-other");
    let ws = fixture(&root, Some("nolic"));
    override_for(&root, "someother", "other text\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 1);
    assert!(stderr(&o).contains("nolic 1.2.3"), "{}", stderr(&o));
    assert!(!root.join("out.txt").exists());
}

/// Writes the library crate `dir/<folder>` with package name `name`, version
/// `version` and an `MIT` license file holding `license`.
fn crate_in(root: &Path, folder: &str, name: &str, version: &str, license: &str) {
    write(
        &root.join(folder).join("Cargo.toml"),
        &format!(
            "[package]\nname = \"{name}\"\nversion = \"{version}\"\nedition = \"2021\"\n\
             license = \"MIT\"\n"
        ),
    );
    write(&root.join(folder).join("src/lib.rs"), "");
    write(&root.join(folder).join("LICENSE-MIT"), license);
}

/// Writes the workspace `root/ws` with one member `app` whose dependency
/// lines are `deps`, and returns its path.
fn app_with(root: &Path, deps: &str) -> PathBuf {
    let ws = root.join("ws");
    write(
        &ws.join("Cargo.toml"),
        "[workspace]\nmembers = [\"app\"]\nresolver = \"2\"\n",
    );
    write(
        &ws.join("app/Cargo.toml"),
        &format!(
            "[package]\nname = \"app\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\
             [dependencies]\n{deps}"
        ),
    );
    write(&ws.join("app/src/lib.rs"), "");
    let lock = Command::new(env!("CARGO"))
        .args(["generate-lockfile", "--offline"])
        .current_dir(&ws)
        .output()
        .expect("run cargo");
    assert!(lock.status.success(), "{}", stderr(&lock));
    ws
}

fn run_plain(root: &Path, ws: &Path) -> std::process::Output {
    let out = root.join("out.txt");
    common::run(
        ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
        ],
    )
}

#[test]
fn sections_follow_crate_name_not_folder_or_id_order() {
    let root = scratch("order-name");
    crate_in(&root, "a_dir/zzz", "zzz", "1.0.0", "zzz license\n");
    crate_in(&root, "z_dir/aaa", "aaa", "1.0.0", "aaa license\n");
    let ws = app_with(
        &root,
        "zzz = { path = \"../../a_dir/zzz\" }\naaa = { path = \"../../z_dir/aaa\" }\n",
    );
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    let want = "== aaa 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\naaa license\n\n\
                == zzz 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\nzzz license\n\n";
    assert_eq!(text, want);
}

#[test]
fn two_versions_of_one_crate_appear_oldest_first() {
    let root = scratch("order-version");
    crate_in(&root, "d1/dup", "dup", "2.0.0", "two license\n");
    crate_in(&root, "d2/dup", "dup", "1.0.0", "one license\n");
    let ws = app_with(
        &root,
        "dup2 = { path = \"../../d1/dup\", package = \"dup\" }\n\
         dup1 = { path = \"../../d2/dup\", package = \"dup\" }\n",
    );
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    let want = "== dup 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\none license\n\n\
                == dup 2.0.0 (MIT) ==\n--- LICENSE-MIT ---\ntwo license\n\n";
    assert_eq!(text, want);
}

#[test]
fn an_override_without_a_source_fails_and_is_named() {
    for (name, source) in [("nosrc", None), ("emptysrc", Some(" \n"))] {
        let root = scratch(name);
        let ws = fixture(&root, Some("nolic"));
        override_for(&root, "nolic", "override text\n");
        let src = root.join("ov/nolic/SOURCE");
        match source {
            None => fs::remove_file(&src).expect("remove SOURCE"),
            Some(s) => write(&src, s),
        }
        let o = run_with_overrides(&root, &ws);
        assert_eq!(code(&o), 1, "{name}");
        let err = stderr(&o);
        assert!(err.contains("nolic: "), "{name}: {err}");
        assert!(err.contains("SOURCE"), "{name}: {err}");
        assert!(!root.join("out.txt").exists(), "{name}: no output file");
    }
}

#[test]
fn an_override_pinned_to_another_version_fails_and_names_both() {
    let root = scratch("ov-pin");
    let ws = fixture(&root, Some("nolic"));
    override_for(&root, "nolic", "override text\n");
    write(&root.join("ov/nolic/VERSION"), "0.9.9\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("nolic 1.2.3: "), "{err}");
    assert!(err.contains("pinned to 0.9.9"), "{err}");
    assert!(err.contains("VERSION"), "{err}");
    assert!(!root.join("out.txt").exists());
}

#[test]
fn an_override_pinned_to_several_versions_accepts_any_of_them() {
    let root = scratch("ov-pin-list");
    let ws = fixture(&root, Some("nolic"));
    override_for(&root, "nolic", "override text\n");
    write(&root.join("ov/nolic/VERSION"), "\n0.9.9\r\n1.2.3\n\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    assert!(text.contains("--- LICENSE ---\noverride text\n"), "{text}");
}

#[test]
fn an_override_without_a_version_fails_and_is_named() {
    for (name, version) in [("nover", None), ("emptyver", Some(" \n\n"))] {
        let root = scratch(name);
        let ws = fixture(&root, Some("nolic"));
        override_for(&root, "nolic", "override text\n");
        let ver = root.join("ov/nolic/VERSION");
        match version {
            None => fs::remove_file(&ver).expect("remove VERSION"),
            Some(s) => write(&ver, s),
        }
        let o = run_with_overrides(&root, &ws);
        assert_eq!(code(&o), 1, "{name}");
        let err = stderr(&o);
        assert!(err.contains("nolic: "), "{name}: {err}");
        assert!(err.contains("VERSION"), "{name}: {err}");
        assert!(!root.join("out.txt").exists(), "{name}: no output file");
    }
}

#[test]
fn the_pin_is_not_checked_for_a_crate_that_ships_its_own_license() {
    let root = scratch("ov-pin-own");
    let ws = fixture(&root, None);
    override_for(&root, "withlic", "override text\n");
    write(&root.join("ov/withlic/VERSION"), "0.0.1\n");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(root.join("out.txt")).expect("output file");
    assert!(!text.contains("override text"), "{text}");
}

#[test]
fn a_license_file_that_is_not_utf8_fails_and_is_named() {
    let root = scratch("latin1");
    let ws = fixture(&root, Some("nolic"));
    fs::write(root.join("nolic/LICENSE-MIT"), b"Copyright \xa9 2020\n").expect("write");
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("nolic 1.2.3: "), "{err}");
    assert!(err.contains("LICENSE-MIT"), "{err}");
    assert!(err.contains("UTF-8"), "{err}");
    assert!(!root.join("out.txt").exists());
}

#[test]
fn an_override_license_that_is_not_utf8_fails_and_is_named() {
    let root = scratch("latin1-ov");
    let ws = fixture(&root, Some("nolic"));
    override_for(&root, "nolic", "unused\n");
    fs::write(root.join("ov/nolic/LICENSE"), b"Copyright \xa9 2020\n").expect("write");
    let o = run_with_overrides(&root, &ws);
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("nolic override: "), "{err}");
    assert!(err.contains("LICENSE"), "{err}");
    assert!(err.contains("UTF-8"), "{err}");
    assert!(!root.join("out.txt").exists());
}

#[test]
fn an_overrides_path_that_is_not_a_folder_fails_early() {
    let root = scratch("ov-typo");
    let ws = fixture(&root, None);
    let out = root.join("out.txt");
    let ov = root.join("no-such-folder");
    let o = common::run(
        &ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
            "--overrides",
            ov.to_str().expect("utf-8 path"),
        ],
    );
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("overrides folder not found"), "{err}");
    assert!(err.contains("no-such-folder"), "{err}");
    assert!(!out.exists());
}

#[test]
fn an_overrides_path_that_is_a_file_says_it_is_not_a_folder() {
    let root = scratch("ov-file");
    let ws = fixture(&root, None);
    let out = root.join("out.txt");
    let ov = root.join("ov-is-a-file");
    write(&ov, "not a folder\n");
    let o = common::run(
        &ws,
        &[
            "licenses",
            "--target",
            TARGET,
            "--package",
            "app",
            "--out",
            out.to_str().expect("utf-8 path"),
            "--overrides",
            ov.to_str().expect("utf-8 path"),
        ],
    );
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("overrides path is not a folder"), "{err}");
    assert!(!err.contains("not found"), "{err}");
    assert!(err.contains("ov-is-a-file"), "{err}");
    assert!(!out.exists());
}

#[cfg(unix)]
#[test]
fn a_license_file_that_cannot_be_read_is_named() {
    use std::os::unix::fs::PermissionsExt;
    let root = scratch("unreadable");
    let ws = fixture(&root, Some("nolic"));
    let lic = root.join("nolic/LICENSE-MIT");
    write(&lic, "text\n");
    fs::set_permissions(&lic, fs::Permissions::from_mode(0o000)).expect("chmod");
    if fs::read(&lic).is_ok() {
        // Running as root: the mode does not block the read, so there is nothing to test.
        return;
    }
    let o = run_plain(&root, &ws);
    assert_eq!(code(&o), 1);
    let err = stderr(&o);
    assert!(err.contains("nolic 1.2.3: cannot read "), "{err}");
    assert!(err.contains("LICENSE-MIT"), "the file is named: {err}");
    assert!(!root.join("out.txt").exists());
}

/// Writes `app` with a Windows-only and a macOS-only dependency and runs
/// `licenses` with one `--target` per entry of `targets`.
fn run_targets(root: &Path, targets: &[&str]) -> (std::process::Output, PathBuf) {
    crate_in(root, "winonly", "winonly", "1.0.0", "win license\n");
    crate_in(root, "maconly", "maconly", "1.0.0", "mac license\n");
    let ws = app_with(
        root,
        "[target.'cfg(windows)'.dependencies]\nwinonly = { path = \"../../winonly\" }\n\
         [target.'cfg(target_os = \"macos\")'.dependencies]\n\
         maconly = { path = \"../../maconly\" }\n",
    );
    let out = root.join("out.txt");
    let mut args = vec!["licenses", "--package", "app"];
    for t in targets {
        args.extend(["--target", t]);
    }
    args.extend(["--out", out.to_str().expect("utf-8 path")]);
    (common::run(&ws, &args), out)
}

#[test]
fn one_target_lists_only_its_platform_dependencies() {
    let root = scratch("one-target");
    let (o, out) = run_targets(&root, &[TARGET]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(out).expect("output file");
    assert_eq!(
        text,
        "== winonly 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\nwin license\n\n"
    );
}

#[test]
fn several_targets_list_the_union_once() {
    let root = scratch("many-targets");
    let (o, out) = run_targets(
        &root,
        &[
            TARGET,
            "aarch64-apple-darwin",
            "x86_64-unknown-linux-gnu",
            TARGET,
        ],
    );
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let text = fs::read_to_string(out).expect("output file");
    let want = "== maconly 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\nmac license\n\n\
                == winonly 1.0.0 (MIT) ==\n--- LICENSE-MIT ---\nwin license\n\n";
    assert_eq!(text, want);
}
