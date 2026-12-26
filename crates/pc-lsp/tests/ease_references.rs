//! Find references lists every place of a declared name.

mod client;
mod common;

use client::{Client, uri};
use serde_json::{Value, json};

/// The places of the name at `line`, `character` of `text`, as
/// (line, first column, last column), with the declaration when `declaration`.
fn places(text: &str, line: u32, character: u32, declaration: bool) -> Vec<(u64, u64, u64)> {
    let mut c = Client::start(json!({"capabilities": {}}));
    let main = "file:///work/m.ode";
    c.open(main, text);
    let got = c.result(
        "textDocument/references",
        json!({
            "textDocument": {"uri": main},
            "position": {"line": line, "character": character},
            "context": {"includeDeclaration": declaration}
        }),
    );
    ranges(&got)
}

fn ranges(got: &Value) -> Vec<(u64, u64, u64)> {
    got.as_array()
        .expect("a list")
        .iter()
        .map(|l| {
            let at = |v: &Value| v.as_u64().unwrap();
            (
                at(&l["range"]["start"]["line"]),
                at(&l["range"]["start"]["character"]),
                at(&l["range"]["end"]["character"]),
            )
        })
        .collect()
}

const MODEL: &str = "\
par a=1, b=2
x'=a*x+f(a)+sin(x)
f(a)=a*b
v=x*a
aux out=v
init x=1
set s {a=2, x=0}
@ xp=x yp=out total=20
only x out
done
";

#[test]
fn the_server_says_that_it_finds_references() {
    let c = Client::start(json!({"capabilities": {}}));
    assert_eq!(c.initialized["capabilities"]["referencesProvider"], true);
}

#[test]
fn a_parameter_is_found_in_formulas_and_sets_and_not_where_an_argument_shadows_it() {
    let all = [(0, 4, 5), (1, 3, 4), (1, 9, 10), (3, 4, 5), (6, 7, 8)];
    // From a use and from the declaration.
    assert_eq!(places(MODEL, 1, 3, true), all);
    assert_eq!(places(MODEL, 0, 4, true), all);
    assert_eq!(places(MODEL, 1, 3, false), all[1..]);
}

#[test]
fn an_argument_is_found_in_its_function_only() {
    assert_eq!(places(MODEL, 2, 5, true), [(2, 2, 3), (2, 5, 6)]);
    assert_eq!(places(MODEL, 2, 2, false), [(2, 5, 6)]);
}

#[test]
fn a_state_is_found_in_init_set_options_and_only() {
    assert_eq!(
        places(MODEL, 1, 0, true),
        [
            (1, 0, 1),
            (1, 5, 6),
            (1, 16, 17),
            (3, 2, 3),
            (5, 5, 6),
            (6, 12, 13),
            (7, 5, 6),
            (8, 5, 6),
        ]
    );
}

#[test]
fn an_aux_quantity_is_found_where_outputs_are_named() {
    assert_eq!(
        places(MODEL, 4, 4, true),
        [(4, 4, 7), (7, 10, 13), (8, 7, 10)]
    );
}

#[test]
fn a_builtin_an_option_a_set_name_and_a_comment_have_no_references() {
    let text = "par a=1\n# a\nx'=-a*x+sin(t)\nset a {a=2}\n@ total=20\ndone\n";
    for (line, character) in [(2, 8), (2, 12), (1, 2), (3, 4), (4, 3)] {
        assert_eq!(
            places(text, line, character, true),
            [],
            "{line}:{character}"
        );
    }
}

#[test]
fn a_name_shared_with_an_aux_quantity_keeps_the_two_apart() {
    let text = "par i=1\nw=i*2\naux w=w\nx'=-w*x\n@ xp=w\ndone\n";
    // The fixed quantity: its line and the formulas that read it.
    assert_eq!(places(text, 3, 4, true), [(1, 0, 1), (2, 6, 7), (3, 4, 5)]);
    // The aux quantity: its line and the outputs.
    assert_eq!(places(text, 2, 4, true), [(2, 4, 5), (4, 5, 6)]);
}

#[test]
fn a_name_of_an_array_line_is_listed_where_it_is_written_in_full() {
    let text = "x[1..3]'=-x[j]\ny'=x2+x1\ndone\n";
    assert_eq!(places(text, 1, 3, true), [(1, 3, 5)]);
    // The name of the array itself has no one place to list.
    assert_eq!(places(text, 0, 0, true), []);
}

#[test]
fn a_name_is_found_in_every_file_of_the_model() {
    let tmp = common::TempDir::new("references");
    let part = tmp.write("p.inc", "par rate=1\n");
    let text = "#include p.inc\nx'=-rate*x\ndone\n";
    let main = tmp.write("main.ode", text);
    let mut c = Client::in_folder(&tmp.path().display().to_string());
    c.open(&uri(&main), text);
    let params = |u: &str, line: u32, character: u32| {
        json!({
            "textDocument": {"uri": u},
            "position": {"line": line, "character": character},
            "context": {"includeDeclaration": true}
        })
    };
    let got = c.result("textDocument/references", params(&uri(&main), 1, 5));
    let files: Vec<&str> = got
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l["uri"].as_str().unwrap())
        .collect();
    assert_eq!(files, [uri(&main), uri(&part)]);
    // Asked from the included file, the model that reads it answers.
    c.open(&uri(&part), "par rate=1\n");
    let got = c.result("textDocument/references", params(&uri(&part), 0, 5));
    assert_eq!(got.as_array().unwrap().len(), 2, "{got}");
}

#[test]
fn a_ddt_line_is_found_from_its_left_side() {
    let text = "dv/dt=-v\ndone\n";
    assert_eq!(places(text, 0, 0, true), [(0, 1, 2), (0, 7, 8)]);
    assert_eq!(places(text, 0, 7, true), [(0, 1, 2), (0, 7, 8)]);
}
