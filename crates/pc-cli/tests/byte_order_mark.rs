//! A JSON input that starts with a UTF-8 byte order mark reads as one without it.

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("byte_order_mark");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Runs `args` with `text` in `input.json`, once as it is and once after a mark.
fn same_with_a_mark(tag: &str, text: &str, args: &[&str]) {
    let dir = scratch().join(tag);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("decay.ode"), "par a=1\nx'=-a*x\ninit x=1\ndone\n").unwrap();
    let mut outputs = Vec::new();
    for mark in ["", "\u{feff}"] {
        std::fs::write(dir.join("input.json"), format!("{mark}{text}")).unwrap();
        let o = run(&dir, args);
        assert_eq!(code(&o), 0, "{tag} {mark:?}: {}", stderr(&o));
        outputs.push(stdout(&o));
    }
    if tag != "session" && tag != "ensemble" {
        assert_eq!(outputs[0], outputs[1], "{tag}");
    }
}

#[test]
fn a_problem_file() {
    same_with_a_mark(
        "cont",
        r#"{"type":"IVP","tspan":[0,1]}"#,
        &["cont", "decay.ode", "input.json"],
    );
}

#[test]
fn a_delay_problem_file() {
    same_with_a_mark(
        "dde",
        r#"{"dim":1,"a0":[0.0],"delays":[{"tau":1.0,"a":[-1.5]}],"n":10,"re_min":-2.0}"#,
        &["dde-roots", "input.json"],
    );
}

#[test]
fn an_ensemble_job() {
    same_with_a_mark(
        "ensemble",
        r#"{"backend":"cpu","precision":"double","t0":0,"t1":1,"method":{"type":"rk4","dt":0.1},
            "x0":[[1]],"params":{"shared":[1]},"output":"final","bounds":null,"max_steps":100}"#,
        &["ensemble", "decay.ode", "input.json"],
    );
}

#[test]
fn a_latex_document() {
    same_with_a_mark(
        "latex",
        r#"{"columns":["x"],"digits":6,"rows":[{"label":"H","type":"H","values":[1]}]}"#,
        &["latex", "table", "input.json"],
    );
}

#[test]
fn a_session_file() {
    let fixture =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/+fixtures/ml_small.pcsession.json");
    same_with_a_mark(
        "session",
        &std::fs::read_to_string(fixture).unwrap(),
        &["session", "replay", "input.json"],
    );
}
