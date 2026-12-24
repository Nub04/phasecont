//! `pc-cli session replay` does not call a run identical when its special point labels or
//! its stop reason differ from the file, as `phasecont.session.replay` does not.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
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
