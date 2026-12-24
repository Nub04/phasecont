//! A key given twice in one object of a JSON input gets a warning. The input still runs,
//! with the last value, as before.

mod common;

use std::path::{Path, PathBuf};
use std::sync::Once;

use common::{code, run, stderr, stdout};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("repeated_keys");
    // Once: the tests run at the same time, and a second write would empty the model
    // while another test reads it.
    static MODEL: Once = Once::new();
    MODEL.call_once(|| {
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("decay.ode"), "par a=1\nx'=-a*x\ninit x=1\ndone\n").unwrap();
    });
    dir
}

/// Exit code and stderr of `args` with `text` in the file `name`.
fn with(name: &str, text: &str, args: &[&str]) -> (i32, String, String) {
    let dir = scratch();
    std::fs::write(dir.join(name), text).unwrap();
    let o = run(&dir, args);
    (code(&o), stdout(&o), stderr(&o))
}

fn warnings(err: &str) -> Vec<&str> {
    err.lines()
        .filter(|l| l.contains("more than once"))
        .collect()
}

#[test]
fn a_problem_file_with_a_repeated_key_warns_and_runs() {
    let (rc, out, err) = with(
        "twice.json",
        r#"{"type":"IVP","tspan":[0,5],"tspan":[0,1],"options":{"max_steps":9,"max_steps":100}}"#,
        &["cont", "decay.ode", "twice.json"],
    );
    assert_eq!(rc, 0, "{err}");
    assert!(
        out.contains("\"alpha\":1.0"),
        "the last tspan is used: {out}"
    );
    let lines = warnings(&err);
    assert_eq!(lines.len(), 2, "{err}");
    assert!(lines[0].contains("\"tspan\""), "{err}");
    assert!(lines[1].contains("\"max_steps\""), "{err}");
    for l in lines {
        assert!(l.starts_with("pc-cli: warning: "), "{l}");
        assert!(l.contains("the last value is used"), "{l}");
    }
}

#[test]
fn the_other_readers_warn_too() {
    let cases: [(&str, &str, &[&str]); 3] = [
        (
            "roots.json",
            r#"{"dim":1,"a0":[0.0],"delays":[{"tau":1.0,"a":[-1.5]}],"n":10,"n":12,"re_min":-2.0}"#,
            &["dde-roots", "roots.json"],
        ),
        (
            "job.json",
            r#"{"backend":"cpu","precision":"double","t0":0,"t1":1,"t1":2,
                "method":{"type":"rk4","dt":0.1},"x0":[[1]],"params":{"shared":[1]},
                "output":"final","bounds":null,"max_steps":100}"#,
            &["ensemble", "decay.ode", "job.json"],
        ),
        (
            "table.json",
            r#"{"columns":["x"],"digits":6,"rows":[{"label":"H","label":"LP","type":"H","values":[1]}]}"#,
            &["latex", "table", "table.json"],
        ),
    ];
    for (name, text, args) in cases {
        let (rc, _, err) = with(name, text, args);
        assert_eq!(rc, 0, "{name}: {err}");
        assert_eq!(warnings(&err).len(), 1, "{name}: {err}");
    }
}

#[test]
fn a_key_is_not_repeated_by_a_string_or_another_object() {
    let (rc, _, err) = with(
        "once.json",
        r#"{"columns":["a\":","a\":"],"digits":6,"rows":[{"label":"{","type":"H","values":[1,2]},
            {"label":"{","type":"H","values":[1,2]}]}"#,
        &["latex", "table", "once.json"],
    );
    assert_eq!(rc, 0, "{err}");
    assert!(warnings(&err).is_empty(), "{err}");
}

/// A file with very many repeated keys gets a few lines and a count, not one line per key.
#[test]
fn many_repeated_keys_are_counted_and_not_all_listed() {
    let twice: String = (0..300)
        .map(|i| format!("\"k{i}\":1,\"k{i}\":2,"))
        .collect();
    let (rc, _, err) = with(
        "many.json",
        &format!("{{{twice}\"type\":\"IVP\"}}"),
        &["cont", "decay.ode", "many.json"],
    );
    assert_eq!(rc, 2, "{err}");
    let lines: Vec<&str> = err
        .lines()
        .filter(|l| l.starts_with("pc-cli: warning: "))
        .collect();
    assert_eq!(lines.len(), 11, "{err}");
    assert!(lines[0].contains("\"k0\""), "{err}");
    assert!(lines[9].contains("\"k9\""), "{err}");
    assert!(
        lines[10]
            .ends_with("290 more keys are given more than once; the last value of each is used"),
        "{err}"
    );
}
