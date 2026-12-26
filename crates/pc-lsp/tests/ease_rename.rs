//! Rename changes every place of a name, or says why it cannot.

mod client;
mod common;

use client::{Client, uri};
use common::TempDir;
use pc_lsp::convert::LineIndex;
use serde_json::{Value, json};

/// The position of byte `at` of `text`.
fn position(text: &str, at: usize) -> Value {
    let p = LineIndex::new(text).position(at);
    json!({"line": p.line, "character": p.character})
}

/// The place of the `|` in `marked`, and the text without it.
fn cursor(marked: &str) -> (String, usize) {
    let at = marked.find('|').expect("a cursor");
    (marked.replacen('|', "", 1), at)
}

fn apply(text: &str, edits: &Value) -> String {
    let index = LineIndex::new(text);
    let offset = |p: &Value| {
        let n = |k: &str| u32::try_from(p[k].as_u64().unwrap()).unwrap();
        index.offset(lsp_types::Position::new(n("line"), n("character")))
    };
    let mut list: Vec<(usize, usize, &str)> = edits
        .as_array()
        .expect("edits")
        .iter()
        .map(|e| {
            let r = &e["range"];
            (
                offset(&r["start"]),
                offset(&r["end"]),
                e["newText"].as_str().unwrap(),
            )
        })
        .collect();
    list.sort();
    let mut out = text.to_string();
    for (from, to, new) in list.into_iter().rev() {
        out.replace_range(from..to, new);
    }
    out
}

fn params(u: &str, text: &str, at: usize, new: &str) -> Value {
    json!({"textDocument": {"uri": u}, "position": position(text, at), "newName": new})
}

const MAIN: &str = "file:///work/m.ode";

/// The text of the model after the rename at the `|` of `marked` to `new`, or
/// why it was refused.
fn renamed(marked: &str, new: &str) -> Result<String, String> {
    let (text, at) = cursor(marked);
    let mut c = Client::start(json!({"capabilities": {}}));
    c.open(MAIN, &text);
    let got = c.request("textDocument/rename", params(MAIN, &text, at, new));
    match got.response_result {
        Ok(edit) => Ok(apply(&text, &edit["changes"][MAIN])),
        Err(e) => Err(e.message),
    }
}

/// Why the rename at the `|` of `marked` to `new` is refused; the message
/// holds `part`.
fn refused(marked: &str, new: &str, part: &str) {
    match renamed(marked, new) {
        Ok(text) => panic!("not refused: {marked} -> {new}:\n{text}"),
        Err(why) => assert!(why.contains(part), "{marked} -> {new}: {why}"),
    }
}

#[test]
fn the_server_says_that_it_renames_and_prepares_for_a_client_that_can() {
    let c = Client::start(json!({
        "capabilities": {"textDocument": {"rename": {"prepareSupport": true}}}
    }));
    assert_eq!(
        c.initialized["capabilities"]["renameProvider"]["prepareProvider"],
        true
    );
    let c = Client::start(json!({"capabilities": {}}));
    assert_eq!(c.initialized["capabilities"]["renameProvider"], true);
}

#[test]
fn a_parameter_is_renamed_in_every_place() {
    let got = renamed(
        "par a=1, b=2\nx'=|a*x+f(a)\nf(a)=a*b\nv=x*A\naux out=v\nset s {a=2, x=0}\ndone\n",
        "rate",
    );
    assert_eq!(
        got.unwrap(),
        "par rate=1, b=2\nx'=rate*x+f(rate)\nf(a)=a*b\nv=x*rate\naux out=v\n\
         set s {rate=2, x=0}\ndone\n"
    );
}

#[test]
fn a_state_is_renamed_in_init_set_options_and_only() {
    let got = renamed(
        "x(0)=1\nx'=-|x\naux out=x\nset s {x=0, xp=x}\n@ xp=x yp=out total=20\nonly x out\ndone\n",
        "V",
    );
    assert_eq!(
        got.unwrap(),
        "V(0)=1\nV'=-V\naux out=V\nset s {V=0, xp=V}\n@ xp=V yp=out total=20\nonly V out\ndone\n"
    );
}

#[test]
fn a_left_side_dx_dt_is_renamed() {
    for marked in ["d|v/dt=-v\ninit v=1\ndone\n", "dv/dt=-|v\ninit v=1\ndone\n"] {
        assert_eq!(
            renamed(marked, "u").unwrap(),
            "du/dt=-u\ninit u=1\ndone\n",
            "{marked}"
        );
    }
}

#[test]
fn an_argument_is_renamed_in_its_function_only() {
    let got = renamed("par a=2\nf(u,v)=|u*v+a\nx'=-f(x,a)\nu=1\ndone\n", "q");
    assert_eq!(
        got.unwrap(),
        "par a=2\nf(q,v)=q*v+a\nx'=-f(x,a)\nu=1\ndone\n"
    );
    // The new name would take the place of what the body reads.
    refused("par a=2\nf(|u)=u*a\nx'=-f(x)\ndone\n", "a", "`a`");
}

#[test]
fn a_new_name_that_would_change_the_model_is_refused() {
    // `u*u` for `a*u`.
    refused(
        "par |a=2\nf(u)=a*u\nx'=-f(x)\ndone\n",
        "u",
        "used already on line 2",
    );
    refused("par |a=2, b=1\nx'=-a*x*b\ndone\n", "B", "already a name");
    refused("par |a=2\nx'=-a*x\ny'=x\ndone\n", "y", "already a name");
    // `2a` would read as the number `2e1`.
    refused("par |a=2\nx'=-2a\ndone\n", "e1", "mean something else");
    refused(
        "par |a=2\nx'=-a*x\n@ total=20\ndone\n",
        "total",
        "used already",
    );
}

#[test]
fn a_word_that_is_no_name_cannot_be_the_new_name() {
    for new in ["2a", "a b", "a+1", "", "k-", "x'"] {
        refused("par |a=2\nx'=-a*x\ndone\n", new, "not a name");
    }
    for new in ["t", "pi", "if", "arg1"] {
        refused("par |a=2\nx'=-a*x\ndone\n", new, "choose another name");
    }
    refused("par |a=2\nx'=-a*x\ndone\n", "sin", "builtin");
}

#[test]
fn what_is_no_name_of_the_model_cannot_be_renamed() {
    let model = "par a=1\nx'=-a*si|n(t)\ndone\n";
    refused(model, "k", "part of the language");
    refused("par a=1\nx'=-a*x+|t\ndone\n", "k", "part of the language");
    refused(
        "par a=1\nx'=-a*x\n@ to|tal=20\ndone\n",
        "k",
        "no name of the model",
    );
    refused(
        "# the |a\npar a=1\nx'=-a*x\ndone\n",
        "k",
        "no name of the model",
    );
    refused(
        "par a=1\nx'=-a*x\nset |a {a=2}\ndone\n",
        "k",
        "no name of the model",
    );
}

#[test]
fn an_array_name_and_a_model_with_an_error_are_refused() {
    refused("x[1..3]'=-x[j]\ny'=|x2\ndone\n", "k", "array line");
    refused(
        "par a=1\nx[1..3]'=-|a*x[j]\ny'=-x1\ndone\n",
        "x2",
        "already a name",
    );
    refused("par |a=1\nx'=-a*x+\ndone\n", "k", "fix the error on line 2");
    // A name that only array lines use is renamed where they write it.
    let got = renamed("par a=1\nx[1..3]'=-|a*x[j]\ndone\n", "k").unwrap();
    assert_eq!(got, "par k=1\nx[1..3]'=-k*x[j]\ndone\n");
}

#[test]
fn text_that_is_kept_as_written_stops_the_rename() {
    // XPPAUT runs what stands between the braces of an active comment.
    refused(
        "par |a=1\nx'=-a*x\n\" {a=2} set the rate\ndone\n",
        "k",
        "line 3 also holds `a`",
    );
    // Outside the braces it is prose.
    let got = renamed("par |a=1\nx'=-a*x\n\" {x=2} start a run\ndone\n", "k").unwrap();
    assert_eq!(got, "par k=1\nx'=-k*x\n\" {x=2} start a run\ndone\n");
    refused(
        "par |a=1\nx'=-a*x\nbndry x-a\ndone\n",
        "k",
        "line 3 also holds `a`",
    );
    // An option that PhaseCont does not know may name the variable.
    refused(
        "par |a=1\nx'=-a*x\n@ colorvia=a\ndone\n",
        "k",
        "line 3 also holds `a`",
    );
}

#[test]
fn a_keyword_that_spells_the_name_does_not_stop_the_rename() {
    let got = renamed("par p=1\nx'=-|p*x\npar q=2\ndone\n", "k").unwrap();
    assert_eq!(got, "par k=1\nx'=-k*x\npar q=2\ndone\n");
}

#[test]
fn a_name_shared_with_an_aux_quantity_is_renamed_on_its_side() {
    let model = "par g=1\nw=g*2\naux w=w\nx'=-|w*x\n@ xp=w\ndone\n";
    assert_eq!(
        renamed(model, "k").unwrap(),
        "par g=1\nk=g*2\naux w=k\nx'=-k*x\n@ xp=w\ndone\n"
    );
    let aux = "par g=1\nw=g*2\naux |w=w\nx'=-w*x\n@ xp=w\ndone\n";
    assert_eq!(
        renamed(aux, "out").unwrap(),
        "par g=1\nw=g*2\naux out=w\nx'=-w*x\n@ xp=out\ndone\n"
    );
}

#[test]
fn prepare_gives_the_range_and_the_name_or_the_reason() {
    let text = "par Gna=1\nx'=-gna*x\ndone\n";
    let mut c = Client::start(json!({"capabilities": {}}));
    c.open(MAIN, text);
    let ask = |line: u32, character: u32| json!({"textDocument": {"uri": MAIN}, "position": {"line": line, "character": character}});
    let got = c.result("textDocument/prepareRename", ask(1, 5));
    assert_eq!(got["placeholder"], "gna");
    assert_eq!(
        got["range"],
        json!({"start": {"line": 1, "character": 4}, "end": {"line": 1, "character": 7}})
    );
    let why = c.refusal("textDocument/prepareRename", ask(2, 0));
    assert!(why.contains("no name of the model"), "{why}");
}

/// A folder with `files`, a client on it and their URIs.
fn model(label: &str, files: &[(&str, &str)]) -> (TempDir, Client, Vec<String>) {
    let tmp = TempDir::new(label);
    let uris = files
        .iter()
        .map(|(name, text)| uri(&tmp.write(name, text)))
        .collect();
    let c = Client::in_folder(&tmp.path().display().to_string());
    (tmp, c, uris)
}

const TOP: &str = "#include p.inc\nx'=-rate*x\ndone\n";
const PART: &str = "par rate=1\n";

#[test]
fn a_rename_writes_every_file_of_the_model() {
    let (_tmp, mut c, u) = model("ren-two", &[("top.ode", TOP), ("p.inc", PART)]);
    c.open(&u[0], TOP);
    let at = TOP.find("rate").unwrap();
    let got = c.result("textDocument/rename", params(&u[0], TOP, at, "k"));
    assert_eq!(
        apply(TOP, &got["changes"][&u[0]]),
        "#include p.inc\nx'=-k*x\ndone\n"
    );
    assert_eq!(apply(PART, &got["changes"][&u[1]]), "par k=1\n");
    // Asked from the included file, the model that reads it is renamed whole.
    c.open(&u[1], PART);
    let got = c.result("textDocument/rename", params(&u[1], PART, 5, "k"));
    assert_eq!(
        apply(TOP, &got["changes"][&u[0]]),
        "#include p.inc\nx'=-k*x\ndone\n"
    );
}

#[test]
fn an_included_file_on_its_own_is_not_renamed() {
    let (_tmp, mut c, u) = model("ren-part", &[("p.inc", PART)]);
    c.open(&u[0], PART);
    let why = c.refusal("textDocument/rename", params(&u[0], PART, 5, "k"));
    assert!(why.contains("open the model that includes it"), "{why}");
}

#[test]
fn a_file_that_another_model_reads_is_not_renamed() {
    let other = "# another model\n#include p.inc\ny'=-rate*y\ndone\n";
    let (_tmp, mut c, u) = model(
        "ren-shared",
        &[("top.ode", TOP), ("p.inc", PART), ("other.ode", other)],
    );
    c.open(&u[0], TOP);
    let at = TOP.find("rate").unwrap();
    // The other model lies in the folder and is not open.
    let why = c.refusal("textDocument/rename", params(&u[0], TOP, at, "k"));
    assert!(why.contains("`other.ode` also includes `p.inc`"), "{why}");
}

#[test]
fn an_open_model_in_another_folder_that_reads_the_file_stops_the_rename() {
    let top = "#include sub/p.inc\nx'=-rate*x\ndone\n";
    let other = "#include ../sub/p.inc\ny'=-rate*y\ndone\n";
    let (_tmp, mut c, u) = model(
        "ren-open",
        &[
            ("top.ode", top),
            ("sub/p.inc", PART),
            ("more/other.ode", other),
        ],
    );
    c.open(&u[0], top);
    let at = top.find("rate").unwrap();
    assert!(
        c.request("textDocument/rename", params(&u[0], top, at, "k"))
            .response_result
            .is_ok()
    );
    c.open(&u[2], other);
    let why = c.refusal("textDocument/rename", params(&u[0], top, at, "k"));
    assert!(why.contains("also includes `p.inc`"), "{why}");
}

#[test]
fn a_name_of_the_model_file_alone_does_not_depend_on_other_readers() {
    let other = "#include p.inc\ny'=-rate*y\ndone\n";
    let top = "#include p.inc\nq=2\nx'=-rate*q*x\ndone\n";
    let (_tmp, mut c, u) = model(
        "ren-own",
        &[("top.ode", top), ("p.inc", PART), ("other.ode", other)],
    );
    c.open(&u[0], top);
    let at = top.find("q=").unwrap();
    let got = c.result("textDocument/rename", params(&u[0], top, at, "k"));
    assert_eq!(
        apply(top, &got["changes"][&u[0]]),
        "#include p.inc\nk=2\nx'=-rate*k*x\ndone\n"
    );
}

#[test]
fn a_file_that_changed_on_disk_without_word_is_not_written() {
    let (tmp, mut c, u) = model("ren-stale", &[("top.ode", TOP), ("p.inc", PART)]);
    c.open(&u[0], TOP);
    c.published(&u[0]);
    tmp.write("p.inc", "# moved down\npar rate=1\n");
    let at = TOP.find("rate").unwrap();
    let why = c.refusal("textDocument/rename", params(&u[0], TOP, at, "k"));
    assert!(why.contains("changed on disk"), "{why}");
}

#[test]
fn an_includer_written_another_way_stops_the_rename() {
    let others: [&[u8]; 4] = [
        // A byte order mark before the line.
        b"\xef\xbb\xbf#include p.inc\ny'=-rate*y\ndone\n",
        // Lines that end in CR alone.
        b"# other\r#include p.inc\ry'=-rate*y\rdone\r",
        // A comment after the name, behind a tab.
        b"#include p.inc\t# shared\ny'=-rate*y\ndone\n",
        // A comment that is not UTF-8.
        b"# \xfc\n#include p.inc\ny'=-rate*y\ndone\n",
    ];
    for (i, other) in others.iter().enumerate() {
        let (tmp, mut c, u) = model("ren-written", &[("top.ode", TOP), ("p.inc", PART)]);
        std::fs::write(tmp.path().join("other.ode"), other).unwrap();
        c.open(&u[0], TOP);
        let at = TOP.find("rate").unwrap();
        let why = c.refusal("textDocument/rename", params(&u[0], TOP, at, "k"));
        assert!(why.contains("also includes `p.inc`"), "{i}: {why}");
    }
}

#[test]
fn a_folder_with_more_models_than_are_searched_stops_the_rename() {
    let (tmp, mut c, u) = model("ren-many", &[("top.ode", TOP), ("p.inc", PART)]);
    for i in 0..1001 {
        tmp.write(&format!("m{i}.ode"), "x'=-x\ndone\n");
    }
    c.open(&u[0], TOP);
    let at = TOP.find("rate").unwrap();
    let why = c.refusal("textDocument/rename", params(&u[0], TOP, at, "k"));
    assert!(why.contains("more than 1000"), "{why}");
}

#[cfg(unix)]
#[test]
fn a_model_that_cannot_be_read_stops_the_rename() {
    use std::os::unix::fs::PermissionsExt as _;

    let (tmp, mut c, u) = model("ren-closed", &[("top.ode", TOP), ("p.inc", PART)]);
    let path = tmp.write("other.ode", "#include p.inc\ny'=-rate*y\ndone\n");
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).unwrap();
    // An administrator reads it all the same, and then it is searched.
    let closed = std::fs::read(&path).is_err();
    c.open(&u[0], TOP);
    let at = TOP.find("rate").unwrap();
    let why = c.refusal("textDocument/rename", params(&u[0], TOP, at, "k"));
    let part = if closed {
        "cannot read `other.ode`"
    } else {
        "also includes `p.inc`"
    };
    assert!(why.contains(part), "{why}");
}

/// An editor shows a file without its byte order mark, and the edit and the
/// location of a definition count from there.
#[test]
fn a_byte_order_mark_of_an_included_file_does_not_move_its_places() {
    let (tmp, mut c, u) = model("ren-bom", &[("top.ode", TOP), ("p.inc", PART)]);
    tmp.write("p.inc", &format!("\u{feff}{PART}"));
    c.open(&u[0], TOP);
    let at = TOP.find("rate").unwrap();
    let got = c.result("textDocument/rename", params(&u[0], TOP, at, "k"));
    assert_eq!(apply(PART, &got["changes"][&u[1]]), "par k=1\n");
    let found = c.result(
        "textDocument/definition",
        json!({"textDocument": {"uri": u[0]}, "position": position(TOP, at)}),
    );
    assert_eq!(found["range"]["start"], json!({"line": 0, "character": 4}));
}

/// A closed file that gets no edit can hold a new use of the name by now.
#[test]
fn a_file_without_an_edit_that_changed_on_disk_stops_the_rename() {
    let top = "#include p.inc\n#include q.inc\nx'=-rate*x\ndone\n";
    let (tmp, mut c, u) = model(
        "ren-other",
        &[("top.ode", top), ("p.inc", PART), ("q.inc", "q=2\n")],
    );
    c.open(&u[0], top);
    c.published(&u[0]);
    let at = top.find("rate").unwrap();
    for change in [Some("q=2*rate\n"), None] {
        match change {
            Some(text) => drop(tmp.write("q.inc", text)),
            None => std::fs::remove_file(tmp.path().join("q.inc")).unwrap(),
        }
        let why = c.refusal("textDocument/rename", params(&u[0], top, at, "k"));
        assert!(why.contains("`q.inc` changed on disk"), "{why}");
    }
}

/// What `session.rs` checks with `textDocument/rename` as its unknown method,
/// with a method that the server does not have.
#[test]
fn an_unknown_method_and_bad_parameters_still_get_errors() {
    let mut c = Client::start(json!({"capabilities": {}}));
    let error = |c: &mut Client, method: &str, params: Value| {
        c.request(method, params).response_result.unwrap_err().code
    };
    assert_eq!(
        error(&mut c, "textDocument/formatting", json!({})),
        lsp_server::ErrorCode::MethodNotFound as i32
    );
    for method in ["textDocument/rename", "textDocument/hover"] {
        assert_eq!(
            error(&mut c, method, json!({"textDocument": 5})),
            lsp_server::ErrorCode::InvalidParams as i32
        );
    }
}

#[test]
fn a_name_is_renamed_on_set_lines_with_blanks_and_semicolons() {
    for set in [
        "set s {a=1 ; b=2}",
        "set s {;a=1;b=2}",
        "set s {, a=1, ;b=2}",
        "set s {a=1;;b=2 ;}",
        "set s {a =1 ;b=2}",
    ] {
        let got = renamed(&format!("par a=1, |b=2\nx'=a*x+b\n{set}\ndone\n"), "rate");
        let want = format!(
            "par a=1, rate=2\nx'=a*x+rate\n{}\ndone\n",
            set.replace('b', "rate")
        );
        assert_eq!(got.as_deref(), Ok(want.as_str()), "{set}");
    }
}

/// A name that the reader reports as one XPPAUT refuses is not given by a rename.
#[test]
fn a_rename_to_a_name_that_xppaut_keeps_is_refused() {
    for new in ["set", "Sum", "of", "end", "ishift", "arg10", "hom_bcs"] {
        refused("par |a=1\nx'=-a*x\ndone\n", new, "XPPAUT 8.5.2");
        refused("f(|u)=u\nx'=-f(x)\ndone\n", new, "XPPAUT 8.5.2");
    }
}
