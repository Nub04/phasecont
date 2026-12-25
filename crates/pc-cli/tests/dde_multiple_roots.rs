//! `dde-eq` and `dde-branch` count a simple characteristic root once (SPEC section 8c,
//! "Multiple roots"). The model has one root with a positive real part, `c`: `x` is fast,
//! `z` has a long delay and `y' = c y` has none.

mod common;

use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::Value;

const MODEL: &str = "par c=0.0004, k=1e8\nx'=-k*x\ny'=c*y\nz'=-0.0005*z-1e-9*delay(z,1000)\ndone\n";

fn answer(command: &str, params: &str, problem: &str) -> Value {
    // A folder per command: the tests run at the same time and write the same model file.
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"))
        .join("dde_multiple_roots")
        .join(command);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("units.ode"), MODEL).unwrap();
    let file = format!("{command}-{params}.json");
    std::fs::write(dir.join(&file), problem).unwrap();
    let o = run(&dir, &[command, &file]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    serde_json::from_str(&stdout(&o)).unwrap()
}

#[test]
fn dde_eq_lists_one_unstable_root() {
    let v = answer(
        "dde-eq",
        "a",
        r#"{"model":"units.ode","params":{},"x0":[0,0,0],"n":20,"re_min":-0.01}"#,
    );
    let roots = v["roots"].as_array().unwrap();
    let unstable = roots
        .iter()
        .filter(|r| r["re"].as_f64().unwrap() > 0.0)
        .count();
    assert_eq!((roots.len(), unstable), (2, 1), "{v}");
}

#[test]
fn dde_branch_counts_one_unstable_root() {
    let v = answer(
        "dde-branch",
        "a",
        r#"{"model":"units.ode","params":{"c":0.0004},"free":"c","x0":[0,0,0],"n":20,"re_min":-0.01,"options":{"bounds":[0.0003,0.0006],"hmax":0.00005,"h0":0.00005}}"#,
    );
    let points = v["points"].as_array().unwrap();
    assert!(points.len() >= 3, "{v}");
    for p in points {
        assert_eq!(p["unstable"].as_u64(), Some(1), "{v}");
    }
}
