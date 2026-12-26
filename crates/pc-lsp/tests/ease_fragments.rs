//! A file that an open model includes is checked as part of that model.

mod client;
mod common;

use client::{Client, uri};
use common::TempDir;
use serde_json::Value;

const TOP: &str = "par a=1\n#include rhs.inc\ninit x=1\ndone\n";
/// Alone, `a` is not declared here.
const RHS: &str = "x'=-a*x\n";

/// The codes of the diagnostics in `list`.
fn codes(list: &Value) -> Vec<String> {
    list.as_array()
        .expect("a list")
        .iter()
        .map(|d| d["code"].as_str().unwrap().to_string())
        .collect()
}

/// A folder with the files of `files`, and their URIs in the same order.
fn folder(label: &str, files: &[(&str, &str)]) -> (TempDir, Vec<String>) {
    let tmp = TempDir::new(label);
    let uris = files
        .iter()
        .map(|(name, text)| uri(&tmp.write(name, text)))
        .collect();
    (tmp, uris)
}

fn client(tmp: &TempDir) -> Client {
    Client::in_folder(&tmp.path().display().to_string())
}

#[test]
fn the_model_that_includes_a_file_decides_what_it_reports() {
    let (tmp, u) = folder("frag", &[("top.ode", TOP), ("rhs.inc", RHS)]);
    let mut c = client(&tmp);
    c.open(&u[1], RHS);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), ["ODE0039"]);
    c.open(&u[0], TOP);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), [""; 0]);
    // Editing the file keeps it quiet.
    c.change(&u[1], 2, "x'=-2*a*x\n");
    assert_eq!(codes(&c.published(&u[1]).unwrap()), [""; 0]);
    // Without the model the file is on its own again.
    c.close(&u[0]);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), ["ODE0039"]);
}

#[test]
fn a_file_opened_after_its_model_is_quiet_too() {
    let (tmp, u) = folder("frag-after", &[("top.ode", TOP), ("rhs.inc", RHS)]);
    let mut c = client(&tmp);
    c.open(&u[0], TOP);
    c.open(&u[1], RHS);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), [""; 0]);
}

#[test]
fn a_model_that_drops_the_include_line_gives_the_file_its_own_report_back() {
    let (tmp, u) = folder("frag-drop", &[("top.ode", TOP), ("rhs.inc", RHS)]);
    let mut c = client(&tmp);
    c.open(&u[1], RHS);
    c.open(&u[0], TOP);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), [""; 0]);
    c.change(&u[0], 2, "par a=1\ny'=-a*y\ndone\n");
    assert_eq!(codes(&c.published(&u[1]).unwrap()), ["ODE0039"]);
}

#[test]
fn what_is_wrong_in_the_model_too_stays() {
    // A syntax error, and a name that the model does not declare either.
    let rhs = "x'=-a*x+\nz=2*typo\n";
    let (tmp, u) = folder("frag-wrong", &[("top.ode", TOP), ("rhs.inc", rhs)]);
    let mut c = client(&tmp);
    c.open(&u[1], rhs);
    let alone = codes(&c.published(&u[1]).unwrap());
    c.open(&u[0], TOP);
    let got = codes(&c.published(&u[1]).unwrap());
    // Each once: the file's own report and the model's do not add up.
    assert_eq!(got.iter().filter(|c| *c == "ODE0039").count(), 1, "{got:?}");
    assert_eq!(got.len(), alone.len() - 1, "{alone:?} {got:?}");
}

#[test]
fn an_error_that_only_reading_the_file_alone_finds_stays() {
    // The model does not read the file: the include stands after `done`.
    let top = "x'=-x\ndone\n#include rhs.inc\n";
    let rhs = "par a=1.2.3\n";
    let (tmp, u) = folder("frag-unread", &[("top.ode", top), ("rhs.inc", rhs)]);
    let mut c = client(&tmp);
    c.open(&u[0], top);
    c.open(&u[1], rhs);
    assert!(!codes(&c.published(&u[1]).unwrap()).is_empty());
}

#[test]
fn a_file_that_the_model_may_not_read_is_on_its_own() {
    let (tmp, u) = folder("frag-model", &[("top.ode", "x'=-x\ndone\n")]);
    let (_other, o) = folder("frag-outside", &[("rhs.inc", RHS)]);
    let mut c = client(&tmp);
    c.open(&o[0], RHS);
    assert_eq!(codes(&c.published(&o[0]).unwrap()), ["ODE0039"]);
    let path = pc_lsp::uri::path_from_uri(&o[0]).unwrap();
    c.open(&u[0], &format!("#include {path}\npar a=1\nx'=-a*x\ndone\n"));
    // Nothing new was published for it: its report stands.
    assert_eq!(c.published(&o[0]).map(|d| codes(&d)), None);
}

#[test]
fn files_between_the_model_and_the_file_are_quiet_too() {
    let top = "par a=1\n#include mid.inc\ndone\n";
    let mid = "#include rhs.inc\ny'=-a*y\n";
    let (tmp, u) = folder(
        "frag-deep",
        &[("top.ode", top), ("mid.inc", mid), ("rhs.inc", RHS)],
    );
    let mut c = client(&tmp);
    c.open(&u[2], RHS);
    c.open(&u[1], mid);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), ["ODE0039"]);
    assert_eq!(codes(&c.published(&u[2]).unwrap()), ["ODE0039"]);
    c.open(&u[0], top);
    assert_eq!(codes(&c.published(&u[1]).unwrap()), [""; 0]);
    assert_eq!(codes(&c.published(&u[2]).unwrap()), [""; 0]);
}

#[test]
fn two_files_that_include_each_other_keep_their_errors() {
    let one = "#include two.inc\nx'=-b*x\n";
    let two = "#include one.inc\ny'=-y\n";
    let (tmp, u) = folder("frag-ring", &[("one.inc", one), ("two.inc", two)]);
    let mut c = client(&tmp);
    c.open(&u[0], one);
    c.open(&u[1], two);
    let got = codes(&c.published(&u[0]).unwrap());
    assert!(got.iter().any(|c| c == "ODE0039"), "{got:?}");
}
