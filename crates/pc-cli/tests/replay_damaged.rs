//! `pc-cli session replay` does not pass a file that holds no runs, or a run whose `type`,
//! `free`, `grid` or `n` does not fit its problem and its model.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("replay_damaged");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn replay_with(tag: &str, edit: impl Fn(&mut Value)) -> (i32, Value, String) {
    let path =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/+fixtures/ml_small.pcsession.json");
    let mut session: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
    edit(&mut session);
    let file = scratch().join(format!("{tag}.pcsession.json"));
    std::fs::write(&file, session.to_string()).unwrap();
    let o = run(&scratch(), &["session", "replay", file.to_str().unwrap()]);
    let report = serde_json::from_str(&stdout(&o)).unwrap_or(Value::Null);
    (code(&o), report, stderr(&o))
}

#[test]
fn the_unchanged_fixture_passes() {
    let (rc, report, err) = replay_with("same", |_| {});
    assert_eq!(rc, 0, "{report} {err}");
    assert_eq!(report["pass"], true);
}

#[test]
fn a_file_without_runs_does_not_pass() {
    let (rc, report, err) = replay_with("empty", |s| {
        s["runs"] = json!([]);
        s["items"] = json!([]);
    });
    assert_eq!(rc, 1, "{report} {err}");
    assert_eq!(report["pass"], false);
    assert_eq!(report["runs"], json!([]));
    assert!(err.contains("no runs"), "{err}");
}

#[test]
fn a_wrong_type_free_grid_or_n_fails_its_run() {
    // Run 0 is an equilibrium, run 1 a branch of equilibria, run 2 a trajectory.
    let cases: [(&str, usize, &str, Value); 9] = [
        ("type_other", 1, "type", json!("zzz")),
        ("type_eq", 0, "type", json!("EP")),
        ("type_ivp", 2, "type", json!("ITER")),
        ("free_other", 1, "free", json!(["nope"])),
        ("free_none", 1, "free", json!([])),
        ("free_ivp", 2, "free", json!(["I"])),
        ("grid", 1, "grid", json!([99, 7])),
        ("n_huge", 1, "n", json!(1_000_000_000_000_000_u64)),
        ("n_eq", 0, "n", json!(3)),
    ];
    for (tag, index, key, value) in cases {
        let (rc, report, err) = replay_with(tag, |s| s["runs"][index][key] = value.clone());
        assert_eq!(rc, 1, "{tag}: {report} {err}");
        assert_eq!(report["pass"], false, "{tag}");
        let rec = &report["runs"][index];
        assert_eq!(rec["pass"], false, "{tag}: {rec}");
        let message = rec["message"].as_str().unwrap();
        assert!(
            message.starts_with(&format!("{key} is ")),
            "{tag}: {message}"
        );
        for (other, r) in report["runs"].as_array().unwrap().iter().enumerate() {
            assert_eq!(r["pass"], other != index, "{tag}: run {other}");
        }
    }
}
