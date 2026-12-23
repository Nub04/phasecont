//! Tokens of the MATLAB subset the importer reads.
//!
//! Element-wise operators (`.*`, `./`, `.^`) are tokens of their own, because a vector value
//! multiplies, divides and powers only element by element. A string, a complex literal, a hex
//! or binary literal or a character outside ASCII is an error.

use crate::error::{ImportError, Kind, Result, line_col};

#[derive(Debug, Clone, PartialEq)]
pub enum T {
    Num(f64),
    Id(String),
    Plus,
    Minus,
    Star,
    Slash,
    Caret,
    DotStar,
    DotSlash,
    DotCaret,
    Backslash,
    Colon,
    LParen,
    RParen,
    LBrack,
    RBrack,
    Comma,
    Semi,
    Newline,
    Assign,
    EqEq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    AndAnd,
    OrOr,
    And,
    Or,
    Not,
    Quote,
    At,
    Eof,
}

#[derive(Debug, Clone)]
pub struct Tok {
    pub t: T,
    /// Byte offset in the source.
    pub at: usize,
    /// True when a blank or tab sits right before the token.
    pub ws: bool,
}

fn err(src: &str, at: usize, kind: Kind, msg: impl Into<String>) -> ImportError {
    let (l, c) = line_col(src, at);
    ImportError::at(kind, msg, l, c)
}

/// The error for a `.` that starts none of `...`, `.*`, `./`, `.^`, `.'` or a number. After a
/// name or a closing bracket and before a letter or `(` it is a struct field, a dotted call
/// such as `pkg.fn(...)` or a dynamic field: valid MATLAB that is not translated. Any other
/// dot is a syntax error.
fn dot_error(src: &str, at: usize, prev: Option<&T>, next: Option<u8>) -> ImportError {
    let b = src.as_bytes();
    let after_value = matches!(prev, Some(T::Id(_) | T::RParen | T::RBrack));
    match next {
        Some(n) if after_value && (n.is_ascii_alphabetic() || n == b'(') => {
            let left = match prev {
                Some(T::Id(name)) => name.as_str(),
                _ => "",
            };
            let msg = if n == b'(' {
                format!(
                    "a dynamic struct field (`{left}.(...)`) is not part of the translated subset"
                )
            } else {
                let mut j = at + 1;
                while j < b.len() && (b[j].is_ascii_alphanumeric() || b[j] == b'_') {
                    j += 1;
                }
                format!(
                    "a struct field or a dotted function name (`{left}.{}`) is not part of the \
                     translated subset; read a parameter by its position, as p(1), in the field \
                     order of Params",
                    &src[at + 1..j]
                )
            };
            err(src, at, Kind::Unsupported, msg)
        }
        _ => err(src, at, Kind::Syntax, "unexpected `.`"),
    }
}

pub fn lex(src: &str) -> Result<Vec<Tok>> {
    let b = src.as_bytes();
    let mut out: Vec<Tok> = Vec::new();
    let mut i = 0;
    // Open brackets, innermost last: b'(' or b'['.
    let mut open: Vec<u8> = Vec::new();
    while i < b.len() {
        let c = b[i];
        let at = i;
        let next = b.get(i + 1).copied();
        match c {
            b' ' | b'\t' | b'\r' => i += 1,
            b'\n' if open.last() == Some(&b'(') => {
                return Err(err(
                    src,
                    at,
                    Kind::Syntax,
                    "a line break inside parentheses needs `...` before it",
                ));
            }
            b'\n' => {
                out.push(Tok {
                    t: T::Newline,
                    at,
                    ws: false,
                });
                i += 1;
            }
            b'%' if next == Some(b'{') && alone_on_line(b, i, 2) => {
                i = block_comment(src, i)?;
            }
            b'%' => {
                while i < b.len() && b[i] != b'\n' {
                    i += 1;
                }
            }
            b'.' if b[i..].starts_with(b"...") => {
                // Continuation: the rest of the line and its newline are skipped.
                while i < b.len() && b[i] != b'\n' {
                    i += 1;
                }
                i += 1;
            }
            b'0'..=b'9' | b'.' if c != b'.' || next.is_some_and(|n| n.is_ascii_digit()) => {
                i = number(src, i, &mut out)?;
            }
            b'.' => match next {
                Some(b'*') => {
                    out.push(Tok {
                        t: T::DotStar,
                        at,
                        ws: false,
                    });
                    i += 2;
                }
                Some(b'/') => {
                    out.push(Tok {
                        t: T::DotSlash,
                        at,
                        ws: false,
                    });
                    i += 2;
                }
                Some(b'^') => {
                    out.push(Tok {
                        t: T::DotCaret,
                        at,
                        ws: false,
                    });
                    i += 2;
                }
                Some(b'\'') => {
                    out.push(Tok {
                        t: T::Quote,
                        at,
                        ws: false,
                    });
                    i += 2;
                }
                _ => return Err(dot_error(src, at, out.last().map(|t| &t.t), next)),
            },
            b'a'..=b'z' | b'A'..=b'Z' => {
                while i < b.len() && (b[i].is_ascii_alphanumeric() || b[i] == b'_') {
                    i += 1;
                }
                out.push(Tok {
                    t: T::Id(src[at..i].to_string()),
                    at,
                    ws: false,
                });
            }
            b'\'' => {
                // Transpose after a value, a string otherwise.
                let after_value = matches!(
                    out.last().map(|t| &t.t),
                    Some(T::Num(_) | T::Id(_) | T::RParen | T::RBrack | T::Quote)
                );
                // Inside `[...]` a quote after a blank starts a string: `[a 'x']`.
                let blank_in_brackets =
                    open.last() == Some(&b'[') && i > 0 && matches!(b[i - 1], b' ' | b'\t');
                if !after_value || blank_in_brackets {
                    return Err(err(
                        src,
                        at,
                        Kind::Unsupported,
                        "a character string is not part of the translated subset",
                    ));
                }
                out.push(Tok {
                    t: T::Quote,
                    at,
                    ws: false,
                });
                i += 1;
            }
            b'"' => {
                return Err(err(
                    src,
                    at,
                    Kind::Unsupported,
                    "a string is not part of the translated subset",
                ));
            }
            _ => {
                let (t, len) = match (c, next) {
                    (b'+', _) => (T::Plus, 1),
                    (b'-', _) => (T::Minus, 1),
                    (b'*', _) => (T::Star, 1),
                    (b'/', _) => (T::Slash, 1),
                    (b'^', _) => (T::Caret, 1),
                    (b'(', _) => {
                        open.push(b'(');
                        (T::LParen, 1)
                    }
                    (b')', _) => {
                        open.pop();
                        (T::RParen, 1)
                    }
                    (b'[', _) => {
                        open.push(b'[');
                        (T::LBrack, 1)
                    }
                    (b']', _) => {
                        open.pop();
                        (T::RBrack, 1)
                    }
                    (b'\\', _) => (T::Backslash, 1),
                    (b',', _) => (T::Comma, 1),
                    (b';', _) => (T::Semi, 1),
                    (b'@', _) => (T::At, 1),
                    (b':', _) => (T::Colon, 1),
                    (b'=', Some(b'=')) => (T::EqEq, 2),
                    (b'=', _) => (T::Assign, 1),
                    (b'~' | b'!', Some(b'=')) => (T::Ne, 2),
                    (b'~' | b'!', _) => (T::Not, 1),
                    (b'<', Some(b'=')) => (T::Le, 2),
                    (b'<', _) => (T::Lt, 1),
                    (b'>', Some(b'=')) => (T::Ge, 2),
                    (b'>', _) => (T::Gt, 1),
                    (b'&', Some(b'&')) => (T::AndAnd, 2),
                    (b'&', _) => (T::And, 1),
                    (b'|', Some(b'|')) => (T::OrOr, 2),
                    (b'|', _) => (T::Or, 1),
                    (b'{', _) => {
                        return Err(err(
                            src,
                            at,
                            Kind::Unsupported,
                            "a cell array (`{...}`) is not part of the translated subset",
                        ));
                    }
                    _ => {
                        let ch = src[at..].chars().next().unwrap_or('?');
                        return Err(err(
                            src,
                            at,
                            Kind::Syntax,
                            format!("unexpected character `{ch}`"),
                        ));
                    }
                };
                out.push(Tok { t, at, ws: false });
                i += len;
            }
        }
    }
    out.push(Tok {
        t: T::Eof,
        at: src.len(),
        ws: false,
    });
    for t in &mut out {
        t.ws = t.at > 0 && matches!(b[t.at - 1], b' ' | b'\t');
    }
    Ok(out)
}

/// True when only blanks sit before `i` on its line and only blanks follow `len` bytes later.
fn alone_on_line(b: &[u8], i: usize, len: usize) -> bool {
    let before = b[..i]
        .iter()
        .rev()
        .take_while(|c| **c != b'\n')
        .all(|c| matches!(c, b' ' | b'\t' | b'\r'));
    let after = b[(i + len).min(b.len())..]
        .iter()
        .take_while(|c| **c != b'\n')
        .all(|c| matches!(c, b' ' | b'\t' | b'\r'));
    before && after
}

/// Skips a `%{ ... %}` block comment, which may nest, and returns the offset after its end.
fn block_comment(src: &str, start: usize) -> Result<usize> {
    let b = src.as_bytes();
    let mut depth = 0usize;
    let mut i = start;
    while i < b.len() {
        let line_end = b[i..]
            .iter()
            .position(|c| *c == b'\n')
            .map_or(b.len(), |p| i + p);
        let line = src[i..line_end].trim();
        if line == "%{" {
            depth += 1;
        } else if line == "%}" {
            depth -= 1;
            if depth == 0 {
                return Ok(line_end);
            }
        }
        i = line_end + 1;
    }
    Err(err(
        src,
        start,
        Kind::Syntax,
        "the block comment `%{` never ends with `%}`",
    ))
}

/// Reads a number that starts at `start` and returns the offset after it.
fn number(src: &str, start: usize, out: &mut Vec<Tok>) -> Result<usize> {
    let b = src.as_bytes();
    let mut i = start;
    if b[start] == b'0'
        && matches!(b.get(start + 1), Some(b'x' | b'X' | b'b' | b'B'))
        && b.get(start + 2).is_some_and(u8::is_ascii_hexdigit)
    {
        return Err(err(
            src,
            start,
            Kind::Unsupported,
            "a hexadecimal or binary literal is not part of the translated subset",
        ));
    }
    while i < b.len() && b[i].is_ascii_digit() {
        i += 1;
    }
    if i < b.len() && b[i] == b'.' {
        // `1.*x` is `1 .* x`, not `1. * x`.
        let op = matches!(b.get(i + 1), Some(b'*' | b'/' | b'^' | b'\''));
        let dots = b[i..].starts_with(b"...");
        if !op && !dots {
            i += 1;
            while i < b.len() && b[i].is_ascii_digit() {
                i += 1;
            }
        }
    }
    if i < b.len() && (b[i] == b'e' || b[i] == b'E' || b[i] == b'd' || b[i] == b'D') {
        let mut j = i + 1;
        if j < b.len() && (b[j] == b'+' || b[j] == b'-') {
            j += 1;
        }
        if j < b.len() && b[j].is_ascii_digit() {
            while j < b.len() && b[j].is_ascii_digit() {
                j += 1;
            }
            i = j;
        }
    }
    if i < b.len()
        && (b[i] == b'i' || b[i] == b'j')
        && !b.get(i + 1).is_some_and(u8::is_ascii_alphanumeric)
    {
        return Err(err(
            src,
            start,
            Kind::Unsupported,
            "a complex number is not part of the translated subset",
        ));
    }
    let text = src[start..i].replace(['d', 'D'], "e");
    let v: f64 = text.parse().map_err(|_| {
        err(
            src,
            start,
            Kind::Syntax,
            format!("`{}` is not a number", &src[start..i]),
        )
    })?;
    out.push(Tok {
        t: T::Num(v),
        at: start,
        ws: false,
    });
    Ok(i)
}
