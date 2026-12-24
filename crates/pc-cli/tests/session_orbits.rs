//! Replay of cycles that another platform computed. The fixture is a Brusselator cycle branch
//! written by the Windows engine. On another platform the orbits come out with slightly other
//! values, and the run is then compared without phase: parameters, periods, multipliers and
//! the orbits as curves. A damaged file must still fail.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use pc_cli::session::{Block, Session};
use serde_json::Value;

fn fixture() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/brus_lc_win64.pcsession.json")
}

fn replay(file: &Path) -> (i32, Value) {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"));
    let out = run(dir, &["session", "replay", file.to_str().unwrap()]);
    let report = serde_json::from_str(&stdout(&out))
        .unwrap_or_else(|e| panic!("no JSON report: {e}: {}", stderr(&out)));
    (code(&out), report)
}

/// The fixture with value `col` of row `row` of its cycle run moved by `by`.
fn damaged(name: &str, row: usize, col: usize, by: f64) -> PathBuf {
    let mut session = Session::read(&fixture()).unwrap();
    let block = &session.runs[0].rows[0];
    let mut data = block.data().to_vec();
    data[row * block.cols() + col] += by;
    session.runs[0].rows[0] = Block::new(block.rows(), block.cols(), data);
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("session_orbits");
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join(name);
    std::fs::write(&file, session.to_text()).unwrap();
    file
}

#[test]
fn cycles_of_another_platform_replay() {
    let (code, report) = replay(&fixture());
    let run = &report["runs"][0];
    assert_eq!(code, 0, "{report}");
    assert_eq!(run["pass"], true, "{run}");
    // Where the values differ, the report says which comparison passed the run.
    let want = if run["max_rel_diff"].as_f64().unwrap() > 1e-8 {
        "orbits"
    } else {
        "values"
    };
    assert_eq!(run["comparison"], want, "{run}");
}

#[test]
fn a_damaged_cycle_file_still_fails() {
    // Columns of a row of cycles: the parameter, the orbit (2 states, 81 mesh points), the
    // period.
    for (name, col) in [("parameter", 0), ("orbit", 1 + 2 * 40), ("period", 163)] {
        let (code, report) = replay(&damaged(name, 30, col, 1e-2));
        let run = &report["runs"][0];
        assert_eq!(code, 1, "{name}: {report}");
        assert_eq!(run["pass"], false, "{name}: {run}");
        assert_eq!(run["comparison"], "orbits", "{name}: {run}");
        let message = run["message"].as_str().unwrap();
        assert!(message.contains("without phase"), "{name}: {message}");
    }
}

#[test]
fn a_run_passed_without_phase_says_so() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"));
    let file = fixture();
    let out = run(
        dir,
        &[
            "session",
            "replay",
            "--tol",
            "1e-15",
            file.to_str().unwrap(),
        ],
    );
    let report: Value = serde_json::from_str(&stdout(&out))
        .unwrap_or_else(|e| panic!("no JSON report: {e}: {}", stderr(&out)));
    let run = &report["runs"][0];
    assert_eq!(run["pass"], true, "{run}");
    // Where the file comes from the platform that replays it, every value agrees.
    if run["comparison"] == "orbits" {
        let message = run["message"].as_str().unwrap();
        assert!(!message.contains("exceeds tol"), "{message}");
        assert!(
            message.contains("passed on the comparison without phase"),
            "{message}"
        );
    }
}
