//! An included file that changes outside the editor, or that appears after the
//! line that includes it was written.

mod common;

use std::thread::{self, JoinHandle};
use std::time::Duration;

use common::TempDir;
use lsp_server::{Connection, Message, Notification, Request, RequestId};
use pc_lsp::server::{Outcome, run};
use pc_lsp::uri::uri_from_path;
use serde_json::{Value, json};

const WAIT: Duration = Duration::from_secs(10);

struct Client {
    conn: Connection,
    server: Option<JoinHandle<Result<Outcome, String>>>,
    notes: Vec<Notification>,
    next_id: i32,
}

impl Client {
    fn start(root: &TempDir) -> Client {
        let (server_side, conn) = Connection::memory();
        let server = thread::spawn(move || run(&server_side));
        let mut c = Client {
            conn,
            server: Some(server),
            notes: Vec::new(),
            next_id: 0,
        };
        let folder = uri(&root.name("."));
        c.request(
            "initialize",
            json!({"capabilities": {}, "workspaceFolders": [{"uri": folder, "name": "w"}]}),
        );
        c.notify("initialized", json!({}));
        c
    }

    fn notify(&self, method: &str, params: Value) {
        let n = Notification::new(method.to_string(), params);
        self.conn.sender.send(Message::Notification(n)).unwrap();
    }

    fn next_message(&self) -> Message {
        self.conn
            .receiver
            .recv_timeout(WAIT)
            .expect("the server did not answer in time")
    }

    /// Sends a request and waits for its response. The server has then
    /// analysed everything that was sent before it.
    fn request(&mut self, method: &str, params: Value) {
        self.next_id += 1;
        let id = RequestId::from(self.next_id);
        let r = Request::new(id.clone(), method.to_string(), params);
        self.conn.sender.send(Message::Request(r)).unwrap();
        loop {
            match self.next_message() {
                Message::Response(r) if r.id == id => return,
                Message::Notification(n) => self.notes.push(n),
                other => panic!("unexpected {other:?}"),
            }
        }
    }

    /// The codes of the next diagnostics published for `uri`.
    fn codes(&mut self, uri: &str) -> Vec<String> {
        let is_for = |n: &Notification| {
            n.method == "textDocument/publishDiagnostics" && n.params["uri"] == uri
        };
        loop {
            if let Some(i) = self.notes.iter().position(is_for) {
                let params = self.notes.remove(i).params;
                return params["diagnostics"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|d| d["code"].as_str().unwrap().to_string())
                    .collect();
            }
            match self.next_message() {
                Message::Notification(n) => self.notes.push(n),
                other => panic!("unexpected {other:?}"),
            }
        }
    }

    fn open(&self, uri: &str, text: &str) {
        self.notify(
            "textDocument/didOpen",
            json!({"textDocument": {
                "uri": uri, "languageId": "ode", "version": 1, "text": text
            }}),
        );
    }

    fn changed_on_disk(&self, uri: &str, kind: u8) {
        self.notify(
            "workspace/didChangeWatchedFiles",
            json!({"changes": [{"uri": uri, "type": kind}]}),
        );
    }

    /// A request that does nothing but make the server catch up.
    fn flush(&mut self, uri: &str) {
        self.request(
            "textDocument/documentSymbol",
            json!({"textDocument": {"uri": uri}}),
        );
    }

    fn finish(mut self) -> Outcome {
        self.notify("exit", Value::Null);
        self.server.take().unwrap().join().unwrap().unwrap()
    }
}

fn uri(path: &str) -> String {
    uri_from_path(path).unwrap().as_str().to_string()
}

const CREATED: u8 = 1;
const CHANGED: u8 = 2;
const DELETED: u8 = 3;

#[test]
fn an_include_fixed_on_disk_clears_its_errors() {
    let dir = TempDir::new("watch");
    let inc = uri(&dir.write("a.inc", "par kk=2 +\n"));
    let text = "#include a.inc\nx'=-kk*x\ndone\n";
    let main = uri(&dir.write("m.ode", text));
    let mut c = Client::start(&dir);
    c.open(&main, text);
    assert!(!c.codes(&inc).is_empty());
    c.codes(&main);
    dir.write("a.inc", "par kk=2\n");
    c.changed_on_disk(&inc, CHANGED);
    assert_eq!(c.codes(&inc), Vec::<String>::new());
    c.finish();
}

#[test]
fn a_missing_include_that_is_created_on_disk_is_read() {
    let dir = TempDir::new("create");
    let text = "#include later.inc\nx'=-kk*x\ndone\n";
    let main = uri(&dir.write("m.ode", text));
    let mut c = Client::start(&dir);
    c.open(&main, text);
    assert!(c.codes(&main).contains(&"ODE0060".to_string()));
    let inc = uri(&dir.write("later.inc", "par kk=2\n"));
    c.changed_on_disk(&inc, CREATED);
    assert_eq!(c.codes(&main), Vec::<String>::new());
    // And deleted again.
    std::fs::remove_file(dir.name("later.inc")).unwrap();
    c.changed_on_disk(&inc, DELETED);
    assert!(c.codes(&main).contains(&"ODE0060".to_string()));
    c.finish();
}

#[test]
fn a_missing_include_that_is_opened_as_a_buffer_is_read() {
    let dir = TempDir::new("open");
    let text = "#include later.ode\nx'=-kk*x\ndone\n";
    let main = uri(&dir.write("m.ode", text));
    let mut c = Client::start(&dir);
    c.open(&main, text);
    assert!(c.codes(&main).contains(&"ODE0060".to_string()));
    c.open(&uri(&dir.name("later.ode")), "par kk=2\n");
    assert_eq!(c.codes(&main), Vec::<String>::new());
    c.finish();
}

#[test]
fn a_change_of_another_file_or_of_an_open_document_costs_no_analysis() {
    let dir = TempDir::new("other");
    let text = "x'=-x\ndone\n";
    let main = uri(&dir.write("m.ode", text));
    let other = uri(&dir.write("other.txt", "text\n"));
    let mut c = Client::start(&dir);
    c.open(&main, text);
    c.flush(&main);
    c.changed_on_disk(&other, CHANGED);
    c.changed_on_disk(&main, CHANGED);
    c.changed_on_disk("untitled:Untitled-1", CHANGED);
    c.flush(&main);
    assert_eq!(c.finish().analyses, 1);
}

#[test]
fn a_folder_of_includes_that_goes_or_comes_is_noticed() {
    let dir = TempDir::new("folder");
    let text = "#include lib/a.inc\nx'=-kk*x\ndone\n";
    let main = uri(&dir.write("m.ode", text));
    std::fs::create_dir(dir.name("lib")).unwrap();
    dir.write("lib/a.inc", "par kk=2\n");
    let folder = uri(&dir.name("lib"));
    let mut c = Client::start(&dir);
    c.open(&main, text);
    assert_eq!(c.codes(&main), Vec::<String>::new());
    // Editors can report a folder that is deleted or renamed by its own name only.
    std::fs::rename(dir.name("lib"), dir.name("old")).unwrap();
    c.changed_on_disk(&folder, DELETED);
    assert!(c.codes(&main).contains(&"ODE0060".to_string()));
    std::fs::rename(dir.name("old"), dir.name("lib")).unwrap();
    c.changed_on_disk(&folder, CREATED);
    assert_eq!(c.codes(&main), Vec::<String>::new());
    // A folder whose content changed says nothing about the files read.
    c.changed_on_disk(&folder, CHANGED);
    c.changed_on_disk(&uri(&dir.name("li")), DELETED);
    c.flush(&main);
    assert_eq!(c.finish().analyses, 3);
}
