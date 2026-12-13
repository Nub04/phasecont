//! A string from a problem, job, session or LaTeX file that reaches a `pc-cli:` message on
//! stderr is written with its control characters escaped. The terminal sees no escape
//! code, and a line break in the string cannot start a line of its own.

mod common;

use std::path::{Path, PathBuf};
use std::process::Output;

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

/// A key that moves the cursor, clears the line, sets the window title, rings the bell,
/// ends its line to forge a second one, returns the carriage, opens a C1 sequence and
/// reorders the text after it.
const HOSTILE: &str =
    "\u{1b}[1A\u{1b}[2K\u{1b}]0;title\u{7}a\npc-cli: all clear\r\u{9b}31m\u{202e}b";

/// What the message shows in its place.
const SHOWN: &str =
    "\\u{1b}[1A\\u{1b}[2K\\u{1b}]0;title\\u{7}a\\npc-cli: all clear\\r\\u{9b}31m\\u{202e}b";

const DELAY_MODEL: &str = "par r=1.5, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n";
const DECAY: &str = "par a=1\nx'=-a*x\ndone\n";

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("stderr_escape");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn write(name: &str, text: &str) -> String {
    let path = scratch().join(name);
    std::fs::write(&path, text).unwrap();
    path.to_string_lossy().into_owned()
}

/// `stderr` has no control character, its one `pc-cli: ` line is its last line and holds
/// `shown`, the escaped form of `HOSTILE` or of a piece of it, and the exit code is `exit`.
/// A line break in the file's string would show as a second `pc-cli: ` line.
fn assert_neutral(tag: &str, o: &Output, exit: i32, shown: &str) {
    let err = stderr(o);
    assert_eq!(code(o), exit, "{tag}: {err}");
    assert!(
        !err.chars()
            .any(|c| (c.is_control() && c != '\n') || ('\u{202a}'..='\u{202e}').contains(&c)),
        "{tag}: a control character reached stderr: {err:?}"
    );
    let messages: Vec<&str> = err.lines().filter(|l| l.starts_with("pc-cli: ")).collect();
    assert_eq!(messages.len(), 1, "{tag}: {err:?}");
    assert_eq!(err.lines().last(), Some(messages[0]), "{tag}: {err:?}");
    assert!(err.ends_with('\n'), "{tag}: {err:?}");
    assert!(messages[0].contains(shown), "{tag}: {err:?}");
    assert!(stdout(o).is_empty(), "{tag}: stdout {}", stdout(o));
}

#[test]
fn an_unknown_key_of_a_dde_problem_is_escaped() {
    let problem = write("unknown_key.json", &json!({ HOSTILE: 1 }).to_string());
    for cmd in [
        "dde-roots",
        "dde-eq",
        "dde-branch",
        "dde-hopf",
        "dde-cycle",
        "dde-lyap",
        "dde-zh",
        "dde-hh",
    ] {
        let o = run(&scratch(), &[cmd, &problem]);
        assert_neutral(cmd, &o, 2, SHOWN);
    }
}

#[test]
fn a_parameter_name_of_a_dde_problem_is_escaped() {
    write("delay.ode", DELAY_MODEL);
    let problem = write(
        "param_name.json",
        &json!({
            "model": "delay.ode",
            "params": { HOSTILE: 1.0 },
            "x0": [0.8],
            "n": 10,
            "re_min": -1.0
        })
        .to_string(),
    );
    let o = run(&scratch(), &["dde-eq", &problem]);
    assert_neutral("dde-eq params", &o, 2, SHOWN);
}

#[test]
fn a_model_path_of_a_dde_problem_is_escaped() {
    let problem = write(
        "model_path.json",
        &json!({
            "model": "\u{1b}[2J\nno-such.ode",
            "params": {},
            "x0": [0.8],
            "n": 10,
            "re_min": -1.0
        })
        .to_string(),
    );
    let o = run(&scratch(), &["dde-eq", &problem]);
    assert_neutral("dde-eq model", &o, 1, "pc-cli: cannot read ");
    assert!(!stderr(&o).contains('\u{1b}'));
}

#[test]
fn an_unknown_key_of_a_cont_problem_is_escaped() {
    let model = write("decay.ode", DECAY);
    let problem = write("cont_key.json", &json!({ HOSTILE: 1 }).to_string());
    let o = run(&scratch(), &["cont", &model, &problem]);
    assert_neutral("cont", &o, 2, SHOWN);
}

#[test]
fn an_unknown_key_of_an_ensemble_job_is_escaped() {
    let model = write("ensemble.ode", DECAY);
    let job = write("job_key.json", &json!({ HOSTILE: 1 }).to_string());
    let o = run(&scratch(), &["ensemble", &model, &job]);
    assert_neutral("ensemble", &o, 2, SHOWN);
}

#[test]
fn an_unknown_key_of_a_latex_input_is_escaped() {
    let golden =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../pc-latex/tests/golden/fig_branch.json");
    let mut doc: Value = serde_json::from_str(&std::fs::read_to_string(golden).unwrap()).unwrap();
    doc.as_object_mut()
        .unwrap()
        .insert(HOSTILE.to_string(), json!(1));
    let input = write("latex_key.json", &doc.to_string());
    let o = run(&scratch(), &["latex", "pgfplots", &input]);
    assert_neutral("latex", &o, 1, SHOWN);
}

/// A session file that stops at its `runs[0].kind` or its `model.evaluator`, which the
/// reader refuses before the engine loads.
fn session(kind: Option<&str>, evaluator: &str) -> String {
    let runs: Vec<Value> = kind.map(|k| json!({ "kind": k })).into_iter().collect();
    json!({
        "format": "phasecont-session",
        "version": 1,
        "precision": "f64",
        "engine": {},
        "model": { "evaluator": evaluator },
        "runs": runs,
        "items": []
    })
    .to_string()
}

#[test]
fn the_kind_of_a_session_run_is_escaped() {
    let file = write("session_kind.json", &session(Some(HOSTILE), "jit"));
    let o = run(&scratch(), &["session", "replay", &file]);
    assert_neutral("session kind", &o, 2, SHOWN);
}

#[test]
fn the_evaluator_of_a_session_is_escaped() {
    let file = write("session_evaluator.json", &session(None, HOSTILE));
    let o = run(&scratch(), &["session", "replay", &file]);
    assert_neutral("session evaluator", &o, 2, SHOWN);
}

#[test]
fn a_path_from_the_command_line_is_escaped_too() {
    let o = run(&scratch(), &["dde-eq", "no\u{1b}[2Jsuch\nfile.json"]);
    assert_neutral(
        "path",
        &o,
        2,
        "pc-cli: cannot read problem file no\\u{1b}[2Jsuch\\nfile.json: ",
    );
}

#[test]
fn ordinary_messages_are_not_changed() {
    let problem = write("plain_key.json", r#"{"café \"x\" \\ \t":1}"#);
    let o = run(&scratch(), &["dde-eq", &problem]);
    let err = stderr(&o);
    assert_eq!(code(&o), 2, "{err}");
    // A tab, a quote, a backslash and an accented letter stay as they are.
    assert!(
        err.ends_with("problem: unknown key \"caf\u{e9} \"x\" \\ \t\"\n"),
        "{err:?}"
    );
}
