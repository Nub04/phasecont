//! Stdin and stdout for the server.
//!
//! The server talks to an in-memory connection. One thread reads messages
//! from stdin into it and one thread writes what the server sends to stdout,
//! so the server never blocks on a pipe. Nothing else in the process may
//! print to stdout, because the client reads it as the protocol.
//!
//! The header of each message is read here, so that a header that is cut or
//! glued to the rest of a bad message can be passed over, and so that a length
//! above the limit is refused before anything is allocated for it.
//! `lsp_server` reads the body.

use std::io::{self, BufRead, Cursor, Read, Write};
use std::thread;

use lsp_server::{Connection, Message};

use crate::server;

/// Longest piece of a bad message that goes into the log.
const LOG_LIMIT: usize = 200;

/// The longest body the server reads, far above the text of a model file.
const MAX_MESSAGE_BYTES: u64 = 256 * 1024 * 1024;

/// A header line is read in pieces of this many bytes.
const LINE_PIECE: usize = 4096;
/// How much of a longer line is kept, enough for a length header at its end.
const LINE_TAIL: usize = 64;

/// Reads messages from `input` and gives each to `deliver`, until the input
/// ends, `deliver` returns false, a read fails for a reason other than bad
/// data or a header announces more than 256 MiB. A message that
/// is not valid is logged and skipped, so one bad message does not end the
/// session.
pub fn read_messages(input: &mut impl BufRead, mut deliver: impl FnMut(Message) -> bool) {
    // True after something that could not be read. The next header may then
    // stand behind, or be cut by, what is left of it.
    let mut lost = false;
    let mut line = Vec::new();
    loop {
        let length = match read_header(input, &mut line, &mut lost) {
            Ok(Some(length)) => length,
            Ok(None) => return,
            Err(e) => {
                eprintln!("pc-lsp: stopped reading: {e}");
                return;
            }
        };
        if length > MAX_MESSAGE_BYTES {
            eprintln!(
                "pc-lsp: stopped reading: a header announces {length} bytes, \
                 and the server reads at most {MAX_MESSAGE_BYTES}"
            );
            return;
        }
        let header = format!("Content-Length: {length}\r\n\r\n");
        let mut framed = Cursor::new(header).chain((&mut *input).take(length));
        match Message::read(&mut framed) {
            Ok(Some(message)) => {
                lost = false;
                if !deliver(message) {
                    return;
                }
            }
            Ok(None) => return,
            Err(e) if e.kind() == io::ErrorKind::InvalidData => {
                lost = true;
                eprintln!("pc-lsp: skipped a message: {}", clip(&e.to_string()));
            }
            Err(e) => {
                eprintln!("pc-lsp: stopped reading: {e}");
                return;
            }
        }
    }
}

/// Reads header lines up to the empty one and gives the length they announce,
/// or `None` at the end of the input. A line that is no header is logged and
/// passed over, and sets `lost`.
fn read_header(
    input: &mut impl BufRead,
    line: &mut Vec<u8>,
    lost: &mut bool,
) -> io::Result<Option<u64>> {
    let mut length = None;
    loop {
        if !read_line(input, line)? {
            return Ok(None);
        }
        let header = line.strip_suffix(b"\r\n");
        if header.is_some_and(<[u8]>::is_empty) {
            match length {
                Some(length) => return Ok(Some(length)),
                None => {
                    *lost = true;
                    eprintln!("pc-lsp: skipped a message: no Content-Length");
                    continue;
                }
            }
        }
        // The last `: `, since what is left of a bad message can hold one.
        let field = header.and_then(|h| {
            let at = h.windows(2).rposition(|w| w == b": ")?;
            Some((&h[..at], &h[at + 2..]))
        });
        let announced = match field {
            Some((name, value)) if is_length(name, *lost) => std::str::from_utf8(value)
                .ok()
                .and_then(|v| v.parse::<u64>().ok())
                .map(Some),
            // Another header, such as `Content-Type`.
            Some(_) => Some(None),
            None => None,
        };
        match announced {
            Some(Some(n)) => length = Some(n),
            Some(None) => {}
            None => {
                *lost = true;
                let text = String::from_utf8_lossy(line);
                eprintln!(
                    "pc-lsp: skipped a message: malformed header: {}",
                    clip(&format!("{text:?}"))
                );
            }
        }
    }
}

/// Whether the header `name` announces the length. After something that could
/// not be read, the start of the name may be missing or have other text before
/// it.
fn is_length(name: &[u8], lost: bool) -> bool {
    let wanted: &[u8] = if lost { b"-length" } else { b"content-length" };
    let tail = name.len().checked_sub(wanted.len()).map(|at| &name[at..]);
    tail.is_some_and(|t| t.eq_ignore_ascii_case(wanted)) && (lost || name.len() == wanted.len())
}

/// Reads one line with its end into `line`; false at the end of the input. Of
/// a line longer than [`LINE_PIECE`] only the end is kept.
fn read_line(input: &mut impl BufRead, line: &mut Vec<u8>) -> io::Result<bool> {
    line.clear();
    loop {
        let read = (&mut *input)
            .take(LINE_PIECE as u64)
            .read_until(b'\n', line)?;
        if read == 0 || line.ends_with(b"\n") {
            return Ok(!line.is_empty());
        }
        if line.len() > LINE_TAIL {
            line.drain(..line.len() - LINE_TAIL);
        }
    }
}

/// Writes each message to `out` until the messages end or a write fails.
pub fn write_messages(messages: impl Iterator<Item = Message>, out: &mut impl Write) {
    for message in messages {
        if let Err(e) = message.write(out) {
            eprintln!("pc-lsp: stopped writing: {e}");
            return;
        }
    }
}

fn clip(text: &str) -> String {
    let mut end = text.len().min(LOG_LIMIT);
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    if end < text.len() {
        format!("{}...", &text[..end])
    } else {
        text.to_string()
    }
}

/// Runs the server on stdin and stdout and returns the exit code: 0 after
/// `shutdown` and `exit`, 1 otherwise.
pub fn serve_stdio() -> i32 {
    let (server_side, io_side) = Connection::memory();
    let to_server = io_side.sender;
    let from_server = io_side.receiver;
    let reader = thread::Builder::new()
        .name("pc-lsp-reader".to_string())
        .spawn(move || {
            let stdin = io::stdin();
            read_messages(&mut stdin.lock(), |m| to_server.send(m).is_ok());
        });
    let writer = thread::Builder::new()
        .name("pc-lsp-writer".to_string())
        .spawn(move || {
            let stdout = io::stdout();
            write_messages(from_server.iter(), &mut stdout.lock());
        });
    let (Ok(_reader), Ok(writer)) = (reader, writer) else {
        eprintln!("pc-lsp: could not start the reader and writer threads");
        return 1;
    };
    let result = server::run(&server_side);
    // Dropping the server's end closes the writer's input. The writer then
    // sends what is queued and returns. The reader may still wait on stdin;
    // the process exit ends it.
    drop(server_side);
    let _ = writer.join();
    match result {
        Ok(outcome) if outcome.shutdown => 0,
        Ok(_) => 1,
        Err(e) => {
            eprintln!("pc-lsp: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests;
