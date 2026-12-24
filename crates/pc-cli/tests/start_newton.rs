//! The iteration cap of the start solve of `pc-cli cont`: 50 unless the problem file gives
//! `max_newton`, which then caps the start as it caps a corrector step.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("start_newton");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Runs `cont` on the fold model from a start that Newton reaches in more than 6 iterations.
fn cont(name: &str, options: &str) -> std::process::Output {
    let dir = scratch();
    let problem = format!(
        r#"{{"type": "EP", "free": "a", "params": {{"a": -100}}, "u0": [-1], "options": {options}}}"#
    );
    std::fs::write(dir.join(name), problem).unwrap();
    let model = Path::new(env!("CARGO_MANIFEST_DIR")).join("../pc-engine/tests/models/fold.ode");
    run(&dir, &["cont", &model.to_string_lossy(), name])
}

#[test]
fn a_rough_start_converges_without_max_newton() {
    let o = cont("default.json", r#"{"max_steps": 2}"#);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    assert!(stdout(&o).contains("\"points\""), "{}", stdout(&o));
}

#[test]
fn a_given_max_newton_caps_the_start_solve() {
    for given in [1, 6] {
        let o = cont(
            &format!("given{given}.json"),
            &format!(r#"{{"max_steps": 2, "max_newton": {given}}}"#),
        );
        assert_ne!(code(&o), 0);
        let want = format!("after {given} iterations");
        assert!(stderr(&o).contains(&want), "{}", stderr(&o));
    }
}
