//! `pc-cli dde-lyap` at the Hopf point of two identical units: `Delta(i omega)` vanishes in
//! two directions, so `l1` depends on the order of the equations, and a warning says so.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use serde_json::Value;

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("dde_twin");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// The lines that `pc-cli` wrote itself, without the notes on the model.
fn own(err: &str) -> Vec<&str> {
    err.lines().filter(|l| l.starts_with("pc-cli:")).collect()
}

fn lyap(tag: &str, model: &str, x0: &str) -> (Value, String) {
    let dir = scratch();
    std::fs::write(dir.join(format!("{tag}.ode")), model).unwrap();
    let name = format!("{tag}.json");
    std::fs::write(
        dir.join(&name),
        format!(r#"{{"model":"{tag}.ode","params":{{}},"x0":{x0},"omega":1.5707963267948966}}"#),
    )
    .unwrap();
    let o = run(&dir, &["dde-lyap", &name]);
    assert_eq!(code(&o), 0, "{tag}: {}", stderr(&o));
    (serde_json::from_str(&stdout(&o)).unwrap(), stderr(&o))
}

#[test]
fn two_identical_units_warn() {
    // Wright's equation twice, with another nonlinearity in the second unit.
    let (v, err) = lyap(
        "twin",
        "par b=1.5707963267948966\nx'=-b*delay(x,1)*(1+x)\ny'=-b*delay(y,1)*(1+3*y)\ndone\n",
        "[0,0]",
    );
    assert!(v["l1"].is_f64(), "the number is still printed: {v}");
    assert!(
        own(&err).iter().any(|l| l.starts_with("pc-cli: warning: ")),
        "{err}"
    );
    assert!(err.contains("2 or more"), "{err}");
}

#[test]
fn a_simple_pair_does_not_warn() {
    let (_, err) = lyap(
        "one",
        "par b=1.5707963267948966\nx'=-b*delay(x,1)*(1+x)\ndone\n",
        "[0]",
    );
    assert!(own(&err).is_empty(), "{err}");
    let (_, err) = lyap(
        "two",
        "par b=1.5707963267948966\nx'=-b*delay(x,1)*(1+x)\ny'=-y+x\ndone\n",
        "[0,0]",
    );
    assert!(own(&err).is_empty(), "{err}");
}
