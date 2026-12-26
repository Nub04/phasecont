//! A client for the server loop over an in-memory connection.
#![allow(dead_code)]

use std::thread::{self, JoinHandle};
use std::time::Duration;

use lsp_server::{Connection, Message, Notification, Request, RequestId, Response};
use pc_lsp::server::{Outcome, run};
use pc_lsp::uri::uri_from_path;
use serde_json::{Value, json};

const WAIT: Duration = Duration::from_secs(10);

pub struct Client {
    conn: Connection,
    server: Option<JoinHandle<Result<Outcome, String>>>,
    next_id: i32,
    notes: Vec<Notification>,
    /// The result of `initialize`.
    pub initialized: Value,
}

impl Client {
    /// Starts a server on its own thread and completes the handshake.
    pub fn start(init_params: Value) -> Client {
        let (server_side, conn) = Connection::memory();
        let server = thread::spawn(move || run(&server_side));
        let mut c = Client {
            conn,
            server: Some(server),
            next_id: 0,
            notes: Vec::new(),
            initialized: Value::Null,
        };
        c.initialized = c.result("initialize", init_params);
        c.notify("initialized", json!({}));
        c
    }

    /// A client with `folder` as its workspace folder.
    pub fn in_folder(folder: &str) -> Client {
        Client::start(json!({
            "capabilities": {},
            "workspaceFolders": [{"uri": uri(folder), "name": "w"}]
        }))
    }

    pub fn notify(&self, method: &str, params: Value) {
        let n = Notification::new(method.to_string(), params);
        self.conn.sender.send(Message::Notification(n)).unwrap();
    }

    fn next_message(&self) -> Message {
        self.conn
            .receiver
            .recv_timeout(WAIT)
            .expect("the server did not answer in time")
    }

    pub fn request(&mut self, method: &str, params: Value) -> Response {
        self.next_id += 1;
        let id = RequestId::from(self.next_id);
        let r = Request::new(id.clone(), method.to_string(), params);
        self.conn.sender.send(Message::Request(r)).unwrap();
        loop {
            match self.next_message() {
                Message::Response(r) if r.id == id => return r,
                Message::Response(r) => panic!("response for another request: {r:?}"),
                Message::Notification(n) => self.notes.push(n),
                Message::Request(r) => panic!("the server sent a request: {r:?}"),
            }
        }
    }

    pub fn result(&mut self, method: &str, params: Value) -> Value {
        self.request(method, params)
            .response_result
            .unwrap_or_else(|e| panic!("{method} failed: {e:?}"))
    }

    /// The message of the error that `method` gets.
    pub fn refusal(&mut self, method: &str, params: Value) -> String {
        match self.request(method, params).response_result {
            Ok(v) => panic!("{method} was not refused: {v}"),
            Err(e) => e.message,
        }
    }

    /// The diagnostics last published for `uri`, after everything sent so far
    /// was handled. `None` when nothing was published for it since the last call.
    pub fn published(&mut self, uri: &str) -> Option<Value> {
        // A request makes the server analyse and publish what is queued.
        let _ = self.request(
            "textDocument/documentSymbol",
            json!({"textDocument": {"uri": uri}}),
        );
        let of_uri = |n: &Notification| {
            n.method == "textDocument/publishDiagnostics" && n.params["uri"] == uri
        };
        let last = self.notes.iter().rev().find(|n| of_uri(n));
        let found = last.map(|n| n.params["diagnostics"].clone());
        self.notes.retain(|n| !of_uri(n));
        found
    }

    pub fn open(&self, uri: &str, text: &str) {
        self.notify(
            "textDocument/didOpen",
            json!({"textDocument": {
                "uri": uri, "languageId": "ode", "version": 1, "text": text
            }}),
        );
    }

    pub fn change(&self, uri: &str, version: i32, text: &str) {
        self.notify(
            "textDocument/didChange",
            json!({
                "textDocument": {"uri": uri, "version": version},
                "contentChanges": [{"text": text}]
            }),
        );
    }

    pub fn close(&self, uri: &str) {
        self.notify(
            "textDocument/didClose",
            json!({"textDocument": {"uri": uri}}),
        );
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        let exit = Notification::new("exit".to_string(), Value::Null);
        let _ = self.conn.sender.send(Message::Notification(exit));
        if let Some(server) = self.server.take() {
            let _ = server.join();
        }
    }
}

/// The URI of the file at `path`, as text.
pub fn uri(path: &str) -> String {
    uri_from_path(path).unwrap().as_str().to_string()
}
