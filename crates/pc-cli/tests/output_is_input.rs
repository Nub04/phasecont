//! `emit-c` and `latex` do not write over the file they read.

mod common;

use std::fs;
use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};

fn scratch(name: &str) -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("overwrite-{name}"));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(dir.join("sub")).expect("create scratch dir");
    dir
}

/// Runs `args` in `dir`, where `file` holds `text`, and checks that the call is refused and the
/// file is as it was.
fn refused(dir: &Path, file: &str, text: &str, args: &[&str]) {
    fs::write(dir.join(file), text).expect("write input");
    let o = run(dir, args);
    assert_eq!(code(&o), 2, "{args:?}: {}", stderr(&o));
    assert!(stderr(&o).contains("is the input file"), "{}", stderr(&o));
    assert_eq!(
        fs::read_to_string(dir.join(file)).unwrap(),
        text,
        "{args:?}"
    );
}

#[test]
fn emit_c_keeps_its_model() {
    let dir = scratch("emitc");
    let model = "par a=1\nx'=-a*x\ndone\n";
    for out in ["m.ode", "./m.ode", "sub/../m.ode"] {
        refused(&dir, "m.ode", model, &["emit-c", "-o", out, "m.ode"]);
    }
    // Another file is written as before.
    fs::write(dir.join("m.ode"), model).unwrap();
    let o = run(&dir, &["emit-c", "-o", "m.c", "m.ode"]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    assert_eq!(stdout(&o), "");
}

const TABLE: &str =
    r#"{"columns":["x"],"digits":6,"rows":[{"label":"a","type":"H","values":[1]}]}"#;

#[test]
fn latex_keeps_its_document() {
    let dir = scratch("latex");
    for flag in ["-o", "--out"] {
        refused(
            &dir,
            "t.json",
            TABLE,
            &["latex", "table", flag, "./t.json", "t.json"],
        );
    }
    // A data file of an external figure can be the input too.
    let figure = r#"{"xlabel":"x","ylabel":"y","digits":6,"data":"external","basename":"b",
        "series":[{"class":"stable","x":[0,1],"y":[0,1]}]}"#;
    refused(
        &dir,
        "b-s1.dat",
        figure,
        &["latex", "pgfplots", "-o", "f.tex", "b-s1.dat"],
    );
    assert!(!dir.join("f.tex").exists());
}

#[cfg(unix)]
#[test]
fn a_link_to_the_input_is_the_input() {
    let dir = scratch("link");
    fs::write(dir.join("m.ode"), "x'=-x\ndone\n").unwrap();
    std::os::unix::fs::symlink("m.ode", dir.join("link.ode")).unwrap();
    refused(
        &dir,
        "m.ode",
        "x'=-x\ndone\n",
        &["emit-c", "-o", "link.ode", "m.ode"],
    );
}

#[cfg(unix)]
#[test]
fn another_name_of_the_input_is_the_input() {
    let dir = scratch("hardlink");
    let model = "x'=-x\ndone\n";
    fs::write(dir.join("m.ode"), model).unwrap();
    fs::hard_link(dir.join("m.ode"), dir.join("sub/other.ode")).unwrap();
    refused(
        &dir,
        "m.ode",
        model,
        &["emit-c", "-o", "sub/other.ode", "m.ode"],
    );
    fs::write(dir.join("t.json"), TABLE).unwrap();
    fs::hard_link(dir.join("t.json"), dir.join("t.tex")).unwrap();
    refused(
        &dir,
        "t.json",
        TABLE,
        &["latex", "table", "-o", "t.tex", "t.json"],
    );
}

#[test]
fn emit_c_keeps_the_files_that_the_model_includes() {
    let dir = scratch("include");
    let top = "#include sub/p.ode\nx'=-a*x\ndone\n";
    let part = "#include q.ode\npar a=1\n";
    let deep = "par b=2\n";
    fs::write(dir.join("m.ode"), top).unwrap();
    fs::write(dir.join("sub/p.ode"), part).unwrap();
    fs::write(dir.join("sub/q.ode"), deep).unwrap();
    for (out, text) in [("sub/p.ode", part), ("./sub/q.ode", deep)] {
        let o = run(&dir, &["emit-c", "-o", out, "m.ode"]);
        assert_eq!(code(&o), 2, "{out}: {}", stderr(&o));
        assert!(stderr(&o).contains("the model includes"), "{}", stderr(&o));
        assert_eq!(fs::read_to_string(dir.join(out)).unwrap(), text, "{out}");
    }
    let o = run(&dir, &["emit-c", "-o", "m.c", "m.ode"]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
}
