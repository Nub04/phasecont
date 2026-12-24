//! `pc-cli cont` writes the warnings of each branch, in the JSON and on stderr.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

/// The Hopf normal form: a Hopf point at al = 0.
const HOPF_FORM: &str = "par al=-0.3, c=-1\nx'=al*x-y+c*x*(x^2+y^2)\n\
y'=x+al*y+c*y*(x^2+y^2)\ninit x=0, y=0\ndone\n";

const FOLD: &str = "par a=-1\nx'=a+x^2\ninit x=-1\ndone\n";

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("cont_warnings");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Writes the model and the problem, runs `cont` and returns the JSON and stderr.
fn cont(tag: &str, model: &str, problem: &str) -> (Value, String) {
    let dir = scratch();
    std::fs::write(dir.join(format!("{tag}.ode")), model).unwrap();
    std::fs::write(dir.join(format!("{tag}.json")), problem).unwrap();
    let o = run(
        &dir,
        &["cont", &format!("{tag}.ode"), &format!("{tag}.json")],
    );
    assert_eq!(code(&o), 0, "{tag}: {}", stderr(&o));
    (serde_json::from_str(&stdout(&o)).unwrap(), stderr(&o))
}

#[test]
fn a_warning_of_a_branch_is_in_the_json_and_on_stderr() {
    // A start from a Hopf point ignores the direction and says so.
    let problem = r#"{"type":"LC","free":"al","params":{"al":0,"c":-1},"u0":[0,0],"ntst":20,
        "ncol":4,"start":"hopf","options":{"hmax":0.05,"direction":-1,"max_steps":5,"bounds":[-1,0.5]}}"#;
    let (v, err) = cont("lc", HOPF_FORM, problem);
    let warnings = v["branches"][0]["warnings"]
        .as_array()
        .unwrap_or_else(|| panic!("no warnings key: {}", v["branches"][0]));
    let text = warnings
        .iter()
        .filter_map(Value::as_str)
        .find(|w| w.contains("direction is ignored"))
        .unwrap_or_else(|| panic!("{warnings:?}"));
    assert!(
        err.lines()
            .any(|l| l == format!("branch 0 warning: {text}")),
        "{err}"
    );
    // One stderr line for each warning.
    let lines = err.lines().filter(|l| l.contains(" warning: ")).count();
    assert_eq!(lines, warnings.len(), "{err}");
}

#[test]
fn a_run_without_warnings_has_an_empty_list_and_no_line() {
    let problem = r#"{"type":"EP","free":"a","options":{"direction":1,"max_steps":5}}"#;
    let (v, err) = cont("fold", FOLD, problem);
    assert_eq!(v["branches"][0]["warnings"], json!([]));
    assert!(!err.contains("warning"), "{err}");
    let keys: Vec<&str> = v["branches"][0]
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(keys, ["points", "specials", "stop", "warnings"]);
}
