//! A backslash is a character of a file name on Linux and macOS, not a
//! separator. A file or folder name must not move the folders an include may
//! read.
#![cfg(unix)]

mod common;

use std::thread;
use std::time::Duration;

use common::TempDir;
use lsp_server::{Connection, Message, Notification, Request, RequestId};
use pc_lsp::server::run;
use serde_json::{Value, json};

const WAIT: Duration = Duration::from_secs(10);

/// The `file:` URI of an absolute path, written here so that the test does not
/// rest on the function it checks.
fn uri(path: &str) -> String {
    let mut out = String::from("file://");
    for b in path.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~' | b'/') {
            out.push(char::from(b));
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Opens `text` as the document `path` with the workspace folder `root` and
/// returns every `publishDiagnostics` parameter the server sent for it.
fn published(root: &str, path: &str, text: &str) -> Vec<Value> {
    let (server_side, conn) = Connection::memory();
    let server = thread::spawn(move || run(&server_side));
    let request = |id: i32, method: &str, params: Value| {
        let r = Request::new(RequestId::from(id), method.to_string(), params);
        conn.sender.send(Message::Request(r)).unwrap();
    };
    let notify = |method: &str, params: Value| {
        let n = Notification::new(method.to_string(), params);
        conn.sender.send(Message::Notification(n)).unwrap();
    };
    let mut notes = Vec::new();
    let mut answer = |id: i32| loop {
        match conn.receiver.recv_timeout(WAIT).expect("no answer in time") {
            Message::Response(r) if r.id == RequestId::from(id) => return,
            Message::Notification(n) => notes.push(n),
            other => panic!("unexpected {other:?}"),
        }
    };
    request(
        1,
        "initialize",
        json!({"capabilities": {}, "workspaceFolders": [{"uri": uri(root), "name": "w"}]}),
    );
    answer(1);
    notify("initialized", json!({}));
    notify(
        "textDocument/didOpen",
        json!({"textDocument": {
            "uri": uri(path), "languageId": "ode", "version": 1, "text": text
        }}),
    );
    // A request is answered after everything sent before it was analysed.
    request(
        2,
        "textDocument/documentSymbol",
        json!({"textDocument": {"uri": uri(path)}}),
    );
    answer(2);
    notify("exit", Value::Null);
    server.join().unwrap().unwrap();
    notes
        .into_iter()
        .filter(|n| n.method == "textDocument/publishDiagnostics")
        .map(|n| n.params)
        .collect()
}

fn codes_and_text(notes: &[Value]) -> String {
    serde_json::to_string(notes).unwrap()
}

#[test]
fn a_document_name_with_backslashes_does_not_widen_the_include_limit() {
    let dir = TempDir::new("bsname");
    let root = dir.path().join("home/projects/repo");
    std::fs::create_dir_all(&root).unwrap();
    // Words that would show up in the diagnostics of a file that was read.
    let secret = dir.write("home/.config/tool/credentials", "SECRETWORD0123456789\n");
    for include in [secret.as_str(), "../../.config/tool/credentials"] {
        let text = format!("#include {include}\nx'=-x\ndone\n");
        let name = root.join(r"..\..\m.ode");
        std::fs::write(&name, &text).unwrap();
        let notes = published(root.to_str().unwrap(), name.to_str().unwrap(), &text);
        let all = codes_and_text(&notes);
        assert!(!all.contains("SECRETWORD"), "the file was read: {all}");
        assert!(all.contains("ODE0060"), "no refusal: {all}");
        assert!(all.contains("outside the workspace folders"), "{all}");
    }
}

#[test]
fn a_workspace_folder_with_a_backslash_in_its_name_works() {
    let dir = TempDir::new("bsfolder");
    let root = dir.path().join(r"my\models");
    std::fs::create_dir_all(&root).unwrap();
    std::fs::write(root.join("a.inc"), "par kk=2\n").unwrap();
    let text = "#include a.inc\nx'=-kk*x\ndone\n";
    let main = root.join("m.ode");
    std::fs::write(&main, text).unwrap();
    let notes = published(root.to_str().unwrap(), main.to_str().unwrap(), text);
    let all = codes_and_text(&notes);
    assert!(!all.contains("ODE0"), "{all}");
}

#[test]
fn a_workspace_folder_name_does_not_widen_the_include_limit() {
    let dir = TempDir::new("bsroot");
    // With `\` turned into `/` this folder is the parent of the temporary folder.
    let root = dir.path().join(r"a\..\..");
    std::fs::create_dir_all(&root).unwrap();
    let secret = dir.write("private.inc", "SECRETWORD0123456789\n");
    let docs = dir.path().join("docs");
    std::fs::create_dir_all(&docs).unwrap();
    let text = format!("#include {secret}\nx'=-x\ndone\n");
    let main = docs.join("m.ode");
    std::fs::write(&main, &text).unwrap();
    let notes = published(root.to_str().unwrap(), main.to_str().unwrap(), &text);
    let all = codes_and_text(&notes);
    assert!(!all.contains("SECRETWORD"), "the file was read: {all}");
    assert!(all.contains("outside the workspace folders"), "{all}");
}
