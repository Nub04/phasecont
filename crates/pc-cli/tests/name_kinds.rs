//! A name that is not a parameter, given where a parameter goes, is called what it is.

mod common;

use std::fs;
use std::path::Path;

use common::{code, run, stderr, stdout};

const MODEL: &str =
    "par a=1\nq=2*a\n!d=2*a\nnumber c=3\nf(u)=u\naux z=x\nx'=a-x+0*(q+d+c+f(x))\ninit x=1\ndone\n";

/// The name and the words that say what it is.
const NAMES: [(&str, &str); 6] = [
    ("d", "is a derived parameter"),
    ("C", "is a number"),
    ("q", "is a fixed quantity"),
    ("z", "is an aux quantity"),
    ("x", "is a state"),
    ("f", "is a function"),
];

fn refused(dir: &Path, problem: &str, args: &[&str], start: &str, what: &str) {
    fs::write(dir.join("p.json"), problem).unwrap();
    let o = run(dir, args);
    let text = stderr(&o);
    assert_eq!(code(&o), 2, "{problem}: {text}");
    assert_eq!(stdout(&o), "", "{problem}");
    assert!(
        text.contains(start) && text.contains(what),
        "{problem}: {text}"
    );
}

#[test]
fn cont_names_the_kind() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("name-kinds");
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("m.ode"), MODEL).unwrap();
    let args = ["cont", "m.ode", "p.json"];
    for (name, what) in NAMES {
        let free = format!(r#"{{"type":"EP","free":"{name}"}}"#);
        let start = format!("free: unknown parameter \"{name}\"");
        refused(&dir, &free, &args, &start, what);
        let params = format!(r#"{{"type":"EP","free":"a","params":{{"{name}":1}}}}"#);
        let start = format!("params.{name}: unknown parameter \"{name}\"");
        refused(&dir, &params, &args, &start, what);
    }
    // A name the model does not have keeps the message as it was.
    fs::write(dir.join("p.json"), r#"{"type":"EP","free":"nope"}"#).unwrap();
    let text = stderr(&run(&dir, &args));
    assert!(
        text.trim_end()
            .ends_with("free: unknown parameter \"nope\""),
        "{text}"
    );
}

#[test]
fn a_delay_command_names_the_kind() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("name-kinds-dde");
    fs::create_dir_all(&dir).unwrap();
    fs::write(
        dir.join("m.ode"),
        "par a=1\nq=2*a\nx'=-a*delay(x,1)+0*q\ndone\n",
    )
    .unwrap();
    let problem = |free: &str, params: &str| {
        format!(
            r#"{{"model":"m.ode","free":"{free}","x0":[0],"n":20,"re_min":-1,"params":{{{params}}}}}"#
        )
    };
    let start = "the model has no parameter \"q\"";
    let what = "is a fixed quantity";
    let args = ["dde-branch", "p.json"];
    refused(&dir, &problem("q", ""), &args, start, what);
    refused(&dir, &problem("a", "\"q\":1"), &args, start, what);
}

#[test]
fn a_message_that_only_ends_in_quotes_is_left_alone() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("name-kinds-other");
    fs::create_dir_all(&dir).unwrap();
    // `iter` and `bp1` are the last quoted words of two messages about other keys.
    fs::write(
        dir.join("m.ode"),
        "par a=1\niter'=-a*iter\nbp1'=-bp1\ndone\n",
    )
    .unwrap();
    for (problem, end) in [
        (r#"{"type":"x","free":"a"}"#, "\"IVP\" or \"ITER\""),
        (r#"{"type":"EP","free":"a","switch":"q"}"#, "like \"BP1\""),
    ] {
        fs::write(dir.join("p.json"), problem).unwrap();
        let text = stderr(&run(&dir, &["cont", "m.ode", "p.json"]));
        assert!(text.trim_end().ends_with(end), "{problem}: {text}");
    }
}
