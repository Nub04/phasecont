//! `pc-cli session replay` does not call a run identical when its special point labels or
//! its stop reason differ from the file, as `phasecont.session.replay` does not.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use pc_cli::session::{Block, Session};
use serde_json::Value;

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("replay_identical");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn fixture() -> Value {
    let path =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/+fixtures/ml_small.pcsession.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

/// Replays the fixture with `edit` applied to the status of its second run.
fn replay_with(tag: &str, edit: impl Fn(&mut Value)) -> (i32, Value) {
    let mut session = fixture();
    let rec = &mut session["runs"][1];
    let mut status: Value = serde_json::from_str(rec["status"].as_str().unwrap()).unwrap();
    edit(&mut status);
    rec["status"] = Value::String(status.to_string());
    let file = scratch().join(format!("{tag}.pcsession.json"));
    std::fs::write(&file, session.to_string()).unwrap();
    let o = run(&scratch(), &["session", "replay", file.to_str().unwrap()]);
    let report =
        serde_json::from_str(&stdout(&o)).unwrap_or_else(|e| panic!("{tag}: {e}: {}", stderr(&o)));
    (code(&o), report)
}

#[test]
fn a_changed_label_is_not_identical() {
    let (rc, report) = replay_with("label", |s| {
        let special = &mut s["branches"][0]["specials"][0];
        assert!(special["label"].is_string(), "the run has a special point");
        special["label"] = Value::from("ZZ");
    });
    let second = &report["runs"][1];
    assert_eq!(second["labels_match"], false, "{second}");
    assert_eq!(second["identical"], false, "{second}");
    assert_eq!(second["pass"], false, "{second}");
    assert_eq!(rc, 1);
}

#[test]
fn a_changed_stop_reason_is_not_identical() {
    let (rc, report) = replay_with("stop", |s| {
        s["branches"][0]["stop"] = Value::from("elsewhere");
    });
    let second = &report["runs"][1];
    assert_eq!(second["stop_match"], false, "{second}");
    assert_eq!(second["identical"], false, "{second}");
    assert_eq!(rc, 1);
}

/// The second run passes but is not identical, and the message names `what`.
fn passes_but_differs(tag: &str, what: &str, edit: impl Fn(&mut Value)) {
    let (rc, report) = replay_with(tag, edit);
    let second = &report["runs"][1];
    assert_eq!(second["identical"], false, "{second}");
    assert_eq!(second["pass"], true, "{second}");
    let message = second["message"].as_str().unwrap();
    assert!(message.contains(what), "{message}");
    assert_eq!(rc, 0);
}

#[test]
fn a_changed_coefficient_is_not_identical() {
    for key in ["coefficient", "omega"] {
        passes_but_differs(key, &format!("special point 1 (H): {key}"), |s| {
            s["branches"][0]["specials"][0][key] = Value::from(-123.0);
        });
    }
    // The stored file has a number where this run has none.
    passes_but_differs("coefficient2", "(H): coefficient2", |s| {
        s["branches"][0]["specials"][0]["coefficient2"] = Value::from(1.5);
    });
    passes_but_differs("named", "(H): x1", |s| {
        s["branches"][0]["specials"][0]["coefficients"]["x1"] = Value::from(1.5);
    });
    passes_but_differs("normalization", "(H): normalization", |s| {
        s["branches"][0]["specials"][0]["normalization"] = Value::from("other");
    });
    passes_but_differs("refined", "(H): refined", |s| {
        s["branches"][0]["specials"][0]["refined"] = Value::from(false);
    });
}

#[test]
fn one_changed_value_differs_and_two_differ() {
    passes_but_differs("one", "(H): omega differs", |s| {
        s["branches"][0]["specials"][0]["omega"] = Value::from(123.0);
    });
    passes_but_differs("two", "(H): coefficient, omega differ", |s| {
        s["branches"][0]["specials"][0]["omega"] = Value::from(123.0);
        s["branches"][0]["specials"][0]["coefficient"] = Value::from(123.0);
    });
}

#[test]
fn a_changed_warning_is_not_identical() {
    passes_but_differs("warnings", "branch 1: warnings differ", |s| {
        s["branches"][0]["warnings"] = serde_json::json!(["something else"]);
    });
}

#[test]
fn a_value_the_file_does_not_store_is_no_difference() {
    let (rc, report) = replay_with("unstored", |s| {
        let branch = s["branches"][0].as_object_mut().unwrap();
        branch.remove("warnings");
        let special = branch["specials"][0].as_object_mut().unwrap();
        for key in ["coefficients", "omega", "normalization", "refined"] {
            special.remove(key);
        }
        special.insert("coefficient".into(), Value::Null);
    });
    let second = &report["runs"][1];
    // Nothing is named. The fixture's eigenvalues are of an older program, and the rows may
    // differ from this one's in their last digit, with or without the keys removed.
    assert_eq!(second["message"], "", "{second}");
    assert!(last_digits_at_most(second), "{second}");
    assert_eq!(rc, 0);
}

/// The rows differ by no more than rounding, and the run is identical exactly when they do not
/// differ at all.
fn last_digits_at_most(run: &Value) -> bool {
    let d = run["max_rel_diff"].as_f64().unwrap();
    d <= 1e-15 && run["identical"] == (d == 0.0)
}

/// The second run of the fixture (25 points, an H point at index 21) as a run that was
/// cancelled after `n` points, with `edit` applied to its rows and status.
fn replay_cancelled(tag: &str, n: usize, edit: impl Fn(&mut Vec<f64>, &mut Value)) -> (i32, Value) {
    let path =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/+fixtures/ml_small.pcsession.json");
    let mut s = Session::read(&path).unwrap();
    let rec = &mut s.runs[1];
    let cols = rec.rows[0].cols();
    let mut rows = rec.rows[0].data()[..n * cols].to_vec();
    let mut status: Value = serde_json::from_str(&rec.status).unwrap();
    status["state"] = Value::from("cancelled");
    let branch = &mut status["branches"][0];
    branch["stop"] = Value::from("Cancelled");
    branch["points"] = Value::from(n);
    // The H point is in the cancelled run when the run got that far.
    if n <= 21 {
        branch["specials"] = serde_json::json!([]);
        rec.specials[0] = Block::new(0, rec.specials[0].cols(), Vec::new());
    }
    edit(&mut rows, &mut status);
    rec.rows[0] = Block::new(rows.len() / cols, cols, rows);
    rec.status = status.to_string();
    let file = scratch().join(format!("{tag}.pcsession.json"));
    std::fs::write(&file, s.to_text()).unwrap();
    let o = run(&scratch(), &["session", "replay", file.to_str().unwrap()]);
    let report: Value =
        serde_json::from_str(&stdout(&o)).unwrap_or_else(|e| panic!("{tag}: {e}: {}", stderr(&o)));
    (code(&o), report["runs"][1].clone())
}

fn says(run: &Value) -> &str {
    run["message"].as_str().unwrap()
}

#[test]
fn a_cancelled_run_passes_on_the_points_it_stored() {
    for n in [1, 10, 22, 23, 25] {
        let (rc, run) = replay_cancelled(&format!("cancel{n}"), n, |_, _| {});
        assert_eq!(run["pass"], true, "{n}: {run}");
        assert!(last_digits_at_most(&run), "{n}: {run}");
        assert_eq!(
            says(&run),
            format!("cancelled run: {n} stored points compared")
        );
        assert_eq!(rc, 0);
    }
}

#[test]
fn a_cancel_may_cut_the_last_step_short() {
    // Only the last stored row may differ.
    let (rc, run) = replay_cancelled("short", 10, |rows, _| {
        let at = rows.len() - 12;
        rows[at] += 0.5;
    });
    assert_eq!(run["pass"], true, "{run}");
    assert!(says(&run).contains("9 stored points compared"), "{run}");
    assert!(says(&run).contains("last stored point"), "{run}");
    assert_eq!(rc, 0);
}

#[test]
fn a_cancelled_run_with_another_point_or_label_fails() {
    let (rc, run) = replay_cancelled("row", 10, |rows, _| rows[12] += 0.5);
    assert_eq!(run["pass"], false, "{run}");
    assert_eq!(rc, 1);
    // The H point of a run that got past it has to come back.
    let (_, run) = replay_cancelled("nospecial", 24, |_, status| {
        status["branches"][0]["specials"][0]["label"] = Value::from("LP");
    });
    assert_eq!(run["labels_match"], false, "{run}");
    assert_eq!(run["pass"], false, "{run}");
    // More stored points than a rerun gives.
    let (_, run) = replay_cancelled("longer", 25, |rows, status| {
        rows.extend_from_within(0..12);
        status["branches"][0]["points"] = Value::from(26);
    });
    assert_eq!(run["pass"], false, "{run}");
    // Nothing stored compares nothing.
    let (rc, run) = replay_cancelled("none", 0, |_, _| {});
    assert_eq!(run["pass"], false, "{run}");
    assert!(says(&run).contains("no stored points"), "{run}");
    assert_eq!(run["identical"], false, "{run}");
    assert_eq!(rc, 1);
}
