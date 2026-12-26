//! The names after `#include` are links to the files.

mod client;
mod common;

use client::{Client, uri};
use serde_json::{Value, json};

/// The links of `main.ode` with `text`, as (line, first column, last column, target).
fn links(c: &mut Client, main: &str, text: &str) -> Vec<(u64, u64, u64, String)> {
    c.open(main, text);
    let got = c.result(
        "textDocument/documentLink",
        json!({"textDocument": {"uri": main}}),
    );
    got.as_array()
        .expect("a list")
        .iter()
        .map(|l| {
            let at = |v: &Value| v.as_u64().unwrap();
            (
                at(&l["range"]["start"]["line"]),
                at(&l["range"]["start"]["character"]),
                at(&l["range"]["end"]["character"]),
                l["target"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

#[test]
fn the_server_says_that_it_gives_links() {
    let c = Client::start(json!({"capabilities": {}}));
    assert!(!c.initialized["capabilities"]["documentLinkProvider"].is_null());
}

#[test]
fn each_include_line_is_a_link_to_its_file() {
    let tmp = common::TempDir::new("links");
    let params = tmp.write("params.inc", "par a=1\n");
    let more = tmp.write("sub/more.inc", "par b=2\n");
    let text = "#include params.inc\n  #include \"sub/more.inc\"\nx'=-a*b*x\ndone\n";
    let main = tmp.write("main.ode", text);
    let mut c = Client::in_folder(&tmp.path().display().to_string());
    assert_eq!(
        links(&mut c, &uri(&main), text),
        [
            (0, 9, 19, uri(&params)),
            // The quotes are part of the link; the file name is read without them.
            (1, 11, 25, uri(&more)),
        ]
    );
}

#[test]
fn a_missing_file_and_a_file_outside_the_folders_give_no_link() {
    let tmp = common::TempDir::new("links-none");
    let outside = common::TempDir::new("links-secret");
    let secret = outside.write("secret.inc", "par q=1\n");
    let folder = tmp.path().display().to_string();
    let text = format!("#include nothere.inc\n#include {secret}\n#include .\nx'=-x\ndone\n");
    let main = tmp.write("main.ode", &text);
    let mut c = Client::in_folder(&folder);
    assert_eq!(links(&mut c, &uri(&main), &text), []);
}

#[test]
fn an_include_after_done_or_in_a_comment_is_no_link() {
    let tmp = common::TempDir::new("links-done");
    tmp.write("p.inc", "par a=1\n");
    let text = "# see #include p.inc\nx'=-x\ndone\n#include p.inc\n";
    let main = tmp.write("main.ode", text);
    let mut c = Client::in_folder(&tmp.path().display().to_string());
    assert_eq!(links(&mut c, &uri(&main), text), []);
}

#[test]
fn an_open_buffer_that_is_not_saved_yet_is_a_link() {
    let tmp = common::TempDir::new("links-buffer");
    let part = tmp.name("new.inc");
    let text = "#include new.inc\nx'=-a*x\ndone\n";
    let main = tmp.write("main.ode", text);
    let mut c = Client::in_folder(&tmp.path().display().to_string());
    c.open(&uri(&part), "par a=1\n");
    assert_eq!(links(&mut c, &uri(&main), text), [(0, 9, 16, uri(&part))]);
}

#[test]
fn a_document_that_is_not_a_file_has_no_links() {
    let mut c = Client::start(json!({"capabilities": {}}));
    let got = links(
        &mut c,
        "untitled:Untitled-1",
        "#include p.inc\nx'=-x\ndone\n",
    );
    assert_eq!(got, []);
}

#[test]
fn the_last_include_line_is_a_link_wherever_the_text_stops() {
    let tmp = common::TempDir::new("links-last");
    let params = tmp.write("params.inc", "par a=1\n");
    let folder = tmp.path().display().to_string();
    for (i, (text, line)) in [
        // Nothing after it, not even a line end.
        ("x'=-a*x\n#include params.inc", 1),
        // Windows line ends and more text after it.
        ("x'=-a*x\r\n#include params.inc\r\ny'=-y\r\ndone\r\n", 1),
    ]
    .into_iter()
    .enumerate()
    {
        let main = tmp.write(&format!("main{i}.ode"), text);
        let mut c = Client::in_folder(&folder);
        assert_eq!(
            links(&mut c, &uri(&main), text),
            [(line, 9, 19, uri(&params))],
            "{text:?}"
        );
    }
}
