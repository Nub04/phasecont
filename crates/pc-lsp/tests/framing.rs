//! Headers that do not frame a message: the reader finds the next one, and a
//! length that no editor sends ends the session without a crash.

use std::io::{Cursor, Write};
use std::process::{Command, Stdio};

use lsp_server::Message;
use pc_lsp::transport::read_messages;

fn body(method: &str) -> String {
    format!(r#"{{"jsonrpc":"2.0","method":"{method}"}}"#)
}

fn frame(method: &str) -> String {
    let body = body(method);
    format!("Content-Length: {}\r\n\r\n{body}", body.len())
}

fn methods(bytes: impl Into<Vec<u8>>) -> Vec<String> {
    let mut input = Cursor::new(bytes.into());
    let mut got = Vec::new();
    read_messages(&mut input, |m| {
        if let Message::Notification(n) = m {
            got.push(n.method);
        }
        true
    });
    got
}

#[test]
fn the_message_after_a_wrong_length_or_header_is_read() {
    let a = body("a");
    let n = a.len();
    for (what, bad) in [
        ("one short", format!("Content-Length: {}\r\n\r\n{a}", n - 1)),
        ("one long", format!("Content-Length: {}\r\n\r\n{a}", n + 1)),
        ("no colon", format!("Content-Length {n}\r\n\r\n{a}")),
        ("line feeds only", format!("Content-Length: {n}\n\n{a}")),
    ] {
        // The message after the bad one, or for a length that reaches into
        // it, that one as well.
        let got = methods(format!("{bad}{}{}", frame("b"), frame("c")));
        assert_eq!(got, ["b", "c"], "{what}");
    }
}

#[test]
fn a_long_broken_body_does_not_hide_the_next_header() {
    let long = "x".repeat(100_000);
    let text = format!("Content-Length 1\r\n\r\n{long}{}", frame("b"));
    assert_eq!(methods(text), ["b"]);
}

#[test]
fn a_length_above_the_limit_ends_the_reading() {
    for length in ["268435457", "4000000000", "18446744073709551615"] {
        let text = format!(
            "{}Content-Length: {length}\r\n\r\n{{}}{}",
            frame("a"),
            frame("b")
        );
        assert_eq!(methods(text), ["a"], "{length}");
    }
}

#[test]
fn a_header_that_is_not_text_is_skipped() {
    let mut bytes = b"\xff\xfe\r\n\r\n".to_vec();
    bytes.extend(frame("a").into_bytes());
    assert_eq!(methods(bytes), ["a"]);
}

/// The process ends with code 1 and no panic, whatever the announced length.
#[test]
fn the_server_does_not_crash_on_a_huge_length() {
    for length in ["4000000000", "99999999999999", "18446744073709551615"] {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pc-lsp"))
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .expect("cannot start pc-lsp");
        let mut stdin = child.stdin.take().unwrap();
        let _ = stdin.write_all(format!("Content-Length: {length}\r\n\r\n{{}}").as_bytes());
        drop(stdin);
        let out = child.wait_with_output().unwrap();
        let log = String::from_utf8_lossy(&out.stderr);
        assert_eq!(out.status.code(), Some(1), "{length}: {log}");
        assert!(!log.contains("panicked"), "{length}: {log}");
        assert!(
            log.starts_with("pc-lsp: stopped reading"),
            "{length}: {log}"
        );
    }
}
