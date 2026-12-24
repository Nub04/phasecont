//! A delay problem that gives one parameter twice, as `r` and `R`, gets a warning.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("dde_names");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("r.ode"), "par r=1\nx'=-r*delay(x,1)\ndone\n").unwrap();
    dir
}

/// The lines that `pc-cli` wrote itself, without the notes on the model.
fn own(err: &str) -> Vec<&str> {
    err.lines().filter(|l| l.starts_with("pc-cli:")).collect()
}

fn eq(tag: &str, params: &str) -> (String, String) {
    let dir = scratch();
    let name = format!("{tag}.json");
    std::fs::write(
        dir.join(&name),
        format!(r#"{{"model":"r.ode","params":{params},"x0":[0],"n":20,"re_min":-2}}"#),
    )
    .unwrap();
    let o = run(&dir, &["dde-eq", &name]);
    assert_eq!(code(&o), 0, "{tag}: {}", stderr(&o));
    (stdout(&o), stderr(&o))
}

#[test]
fn a_parameter_in_two_cases_warns_and_keeps_its_value() {
    let (one, quiet) = eq("one", r#"{"r":1}"#);
    assert!(own(&quiet).is_empty(), "{quiet}");
    let (both, err) = eq("both", r#"{"r":1,"R":2}"#);
    assert_eq!(both, one, "r = 1 is used, as before");
    assert!(
        own(&err)
            .iter()
            .any(|l| l.starts_with("pc-cli: warning: params: ")),
        "{err}"
    );
    assert!(err.contains("\"R\"") && err.contains("\"r\""), "{err}");
    assert!(err.contains("the value of \"r\" is used"), "{err}");
}
