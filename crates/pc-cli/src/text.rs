//! Text rendering of a loaded model.
//!
//! Columns count characters, not display cells. The summary follows a blank
//! line only when there are diagnostics, so a clean model starts with
//! `kind:`.

use std::collections::HashSet;
use std::fmt::Write as _;
use std::io::Write as _;

use pc_ir::{IrError, IrErrorKind};
use pc_ode::{DUMMY_SPAN, Diagnostic, Expanded, SourceMap, Span};

use pckern::json::diag::severity_name;
use pckern::json::summary::Summary;

/// The most characters of a source line that the text report echoes.
const WINDOW: usize = 120;
/// How many characters before the span the window starts, when the line is
/// cut on the left.
const LEFT_CONTEXT: usize = 40;

/// Whether `c` is a bidirectional control: U+061C, U+202A to U+202E or U+2066
/// to U+2069, the set `phasecont.scanModel` reports as SCAN002. A terminal
/// would reorder the text around one, so the echoed line could read
/// differently from what it holds.
fn is_bidi_control(c: char) -> bool {
    matches!(c, '\u{61c}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}

/// `s` with every control character other than tab, and every bidirectional
/// control, replaced by U+FFFD, one for one, so the terminal sees no escape
/// codes, no line breaks and no reordering. JSON output keeps the true
/// strings, since it escapes them.
fn plain(s: &str) -> String {
    s.chars()
        .map(|c| {
            if (c != '\t' && c.is_control()) || is_bidi_control(c) {
                '\u{FFFD}'
            } else {
                c
            }
        })
        .collect()
}

/// `s` with each control character other than a tab (C0, DEL and C1, so a line
/// break and ESC too) and each bidirectional control written as an escape such
/// as `\u{1b}` or `\n`, the way the include loader shows a path. Other text is
/// unchanged. The terminal sees no escape code and no line break, so a name
/// that came from a file cannot redraw the screen or start a line of its own.
/// `keep_newline` leaves `\n` alone, for text that is lines by design.
fn escape(s: &str, keep_newline: bool) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        let kept = c == '\t' || (keep_newline && c == '\n');
        if !kept && (c.is_control() || is_bidi_control(c)) {
            out.extend(c.escape_default());
        } else {
            out.push(c);
        }
    }
    out
}

/// `s` as part of one line of text: see [`escape`]. Use it on an error text that
/// can hold a string from a file before it goes into a larger message.
pub fn escaped(s: &str) -> String {
    escape(s, false)
}

/// The text `to_stderr` writes for `text`.
fn message_text(text: &str) -> String {
    match text.strip_suffix('\n') {
        Some(body) => escaped(body) + "\n",
        None => escaped(text),
    }
}

/// Writes one message to stderr. `text` is a `pc-cli: ...` line, with or
/// without its final line break. It can hold strings from a problem, job,
/// session or LaTeX file, so each control character other than a tab, a line
/// break included, is written as an escape (see [`escape`]) and the message
/// stays one line that starts with `pc-cli:`.
pub fn to_stderr(text: &str) {
    let _ = std::io::stderr().write_all(message_text(text).as_bytes());
}

/// Writes lines that are lines by design to stderr, such as the diagnostics of
/// a model, which `plain` has already cleaned. A control character other than
/// a line break or a tab is written as an escape, as a second guard.
pub fn to_stderr_lines(text: &str) {
    let _ = std::io::stderr().write_all(escape(text, true).as_bytes());
}

/// The text of a JSON input file, without the byte order mark that some editors write first.
pub fn read_input(path: &std::path::Path) -> std::io::Result<String> {
    let mut text = std::fs::read_to_string(path)?;
    if text.starts_with('\u{feff}') {
        text.drain(..'\u{feff}'.len_utf8());
    }
    Ok(text)
}

/// Most repeated keys that get a warning line of their own; the rest are counted.
const MAX_KEY_LINES: usize = 10;

/// The keys that one object of the JSON `text` holds more than once. `text` has already
/// been read as JSON, so only its strings and brackets need to be followed. One pass.
fn repeated_keys(text: &str) -> Vec<String> {
    let bytes = text.as_bytes();
    let mut found = Vec::new();
    let mut named = HashSet::new();
    // The keys of each open object; an array has none.
    let mut open: Vec<Option<HashSet<String>>> = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'{' => open.push(Some(HashSet::new())),
            b'[' => open.push(None),
            b'}' | b']' => {
                open.pop();
            }
            b'"' => {
                let start = i;
                i += 1;
                while i < bytes.len() && bytes[i] != b'"' {
                    i += if bytes[i] == b'\\' { 2 } else { 1 };
                }
                // A string that a colon follows is a key.
                let next = bytes.iter().skip(i + 1).find(|b| !b.is_ascii_whitespace());
                if next == Some(&b':')
                    && let Some(Some(keys)) = open.last_mut()
                    && let Ok(key) = serde_json::from_str::<String>(&text[start..=i])
                    && let Some(key) = keys.replace(key)
                    && named.insert(key.clone())
                {
                    found.push(key);
                }
            }
            _ => {}
        }
        i += 1;
    }
    found
}

/// One warning for each key that the input file `path` gives twice in one object, at most
/// [`MAX_KEY_LINES`] of them and one more line with the count of the others. JSON readers
/// keep the last value, and the command runs with it.
pub fn warn_repeated_keys(path: &std::path::Path, text: &str) {
    let keys = repeated_keys(text);
    for key in keys.iter().take(MAX_KEY_LINES) {
        to_stderr(&format!(
            "pc-cli: warning: {}: the key \"{key}\" is given more than once; the last value is used\n",
            path.display()
        ));
    }
    if let Some(more @ 1..) = keys.len().checked_sub(MAX_KEY_LINES) {
        to_stderr(&format!(
            "pc-cli: warning: {}: {more} more keys are given more than once; the last value of each is used\n",
            path.display()
        ));
    }
}

/// One warning for each name of `params` that a later one gives again in another case.
/// Parameter names ignore case, so the last value of a parameter is the one used.
pub fn warn_same_parameter(params: &[(String, f64)]) {
    for (i, last) in same_parameter(params) {
        let (name, last) = (&params[i].0, &params[last].0);
        to_stderr(&format!(
            "pc-cli: warning: params: \"{name}\" and \"{last}\" name the same parameter; the value of \"{last}\" is used\n"
        ));
    }
}

/// Each entry of `params` that a later one names again, as its index and the
/// index of the last such one, in the order of `params`.
fn same_parameter(params: &[(String, f64)]) -> Vec<(usize, usize)> {
    let keys: Vec<String> = params.iter().map(|(n, _)| n.to_lowercase()).collect();
    // The index of the last entry of each name, case ignored: one pass, so
    // that a long list of parameters stays quick.
    let mut last = std::collections::HashMap::with_capacity(keys.len());
    for (i, key) in keys.iter().enumerate() {
        last.insert(key.as_str(), i);
    }
    keys.iter()
        .enumerate()
        .filter_map(|(i, key)| {
            let j = last[key.as_str()];
            (j != i).then_some((i, j))
        })
        .collect()
}

/// `s` as a JSON string, with each bidirectional control written as a `\u`
/// escape too, since `serde_json` escapes only the control characters. The
/// text stays exact, and the terminal does not reorder it.
fn quoted(s: &str) -> String {
    let json = serde_json::to_string(s).expect("a string serializes");
    let mut out = String::with_capacity(json.len());
    for c in json.chars() {
        if is_bidi_control(c) {
            let _ = write!(out, "\\u{:04x}", u32::from(c));
        } else {
            out.push(c);
        }
    }
    out
}

/// `file:line:col` of the start of `span`.
fn at(map: &SourceMap, span: Span) -> String {
    let (line, col) = map.line_col(span);
    plain(&format!("{}:{line}:{col}", map.name(span.file)))
}

/// The source line of `span` and a caret line under it. A line longer than
/// `WINDOW` characters is cut to a window around the span, and each cut end
/// is marked with `...`.
fn snippet(map: &SourceMap, span: Span) -> Option<String> {
    let (line, col) = map.line_col(span);
    let text = map.line_text(span.file, line)?;
    let (end_line, end_col) = map.line_col(Span::new(span.file, span.end(), span.end()));
    let width = map.line_width(span.file, line)?;
    let end_col = if end_line == line {
        end_col.min(width + 1)
    } else {
        width + 1
    };
    // One caret at the start, then `~` up to the exclusive end.
    let tildes = end_col.saturating_sub(col + 1);
    // The window: `WINDOW` characters, starting `LEFT_CONTEXT` before the
    // span, and moved left when the line ends sooner.
    let start = col - 1;
    let (lo, hi) = if width <= WINDOW {
        (0, width)
    } else {
        let hi = (start.saturating_sub(LEFT_CONTEXT) + WINDOW).min(width);
        (hi - WINDOW, hi)
    };
    let (cut_left, cut_right) = (lo > 0, hi < width);
    // Only the window is read, so a very long line costs the window.
    let (blo, bhi) = (
        map.line_char_byte(span.file, line, lo)?,
        map.line_char_byte(span.file, line, hi)?,
    );
    let chars: Vec<char> = text[blo..bhi].chars().collect();
    let mut shown = String::new();
    let mut caret = String::new();
    if cut_left {
        shown.push_str("...");
        caret.push_str("   ");
    }
    shown.push_str(&plain(&text[blo..bhi]));
    if cut_right {
        shown.push_str("...");
    }
    // Tabs before the span are copied so the caret lines up.
    for c in chars.iter().take(start.min(hi).saturating_sub(lo)) {
        caret.push(if *c == '\t' { '\t' } else { ' ' });
    }
    // A span past the end of the line (a missing token at the line end)
    // still gets its caret, in the column after the last character.
    for _ in width..start {
        caret.push(' ');
    }
    caret.push('^');
    // The tildes stop at the end of the window.
    caret.extend(std::iter::repeat_n(
        '~',
        tildes.min(hi.saturating_sub(start + 1)),
    ));
    Some(format!("{shown}\n{caret}\n"))
}

fn diagnostic(out: &mut String, map: &SourceMap, d: &Diagnostic) {
    let _ = writeln!(
        out,
        "{}: {}[{}]: {}",
        at(map, d.span),
        severity_name(d.severity),
        d.code,
        plain(&d.message)
    );
    if let Some(s) = snippet(map, d.span) {
        out.push_str(&s);
    }
    if let Some(fix) = &d.fix_it {
        let (l1, c1) = map.line_col(fix.span);
        let (l2, c2) = map.line_col(Span::new(fix.span.file, fix.span.end(), fix.span.end()));
        let _ = writeln!(
            out,
            "  fix-it: replace {l1}:{c1}-{l2}:{c2} with {}",
            quoted(&fix.replacement)
        );
    }
    for (span, message) in &d.notes {
        let _ = writeln!(out, "  note: {}: {}", at(map, *span), plain(message));
    }
}

/// The diagnostics of a load, as `render` prints them, without the summary.
pub fn diagnostics(map: &SourceMap, loaded: &Expanded) -> String {
    let mut out = String::new();
    for d in &loaded.diagnostics {
        diagnostic(&mut out, map, d);
    }
    out
}

fn ir_kind(kind: IrErrorKind) -> &'static str {
    match kind {
        IrErrorKind::NoEquations => "no-equations",
        IrErrorKind::SimulationOnly => "simulation-only",
        IrErrorKind::Delay => "delay",
        IrErrorKind::Unsupported => "unsupported",
        IrErrorKind::BadTable => "bad-table",
        IrErrorKind::TooLarge => "too-large",
    }
}

/// Lowering errors in the layout of `diagnostic`. An error with the dummy span
/// (it belongs to the whole model) is named by `shown`, the file as given.
pub fn ir_errors(map: &SourceMap, shown: &str, errors: &[IrError]) -> String {
    let mut out = String::new();
    for e in errors {
        let head = if e.span == DUMMY_SPAN {
            plain(shown)
        } else {
            at(map, e.span)
        };
        let _ = writeln!(
            out,
            "{head}: error[ir:{}]: {}",
            ir_kind(e.kind),
            plain(&e.message)
        );
        if e.span != DUMMY_SPAN
            && let Some(s) = snippet(map, e.span)
        {
            out.push_str(&s);
        }
    }
    out
}

/// The whole text report: diagnostics, a blank line, the summary.
pub fn render(map: &SourceMap, loaded: &Expanded) -> String {
    let mut out = diagnostics(map, loaded);
    if !loaded.diagnostics.is_empty() {
        out.push('\n');
    }
    let s = Summary::of(loaded);
    let _ = writeln!(out, "kind: {}", s.kind);
    let _ = writeln!(out, "states: {}", s.states);
    let _ = writeln!(out, "parameters: {}", s.parameters);
    let _ = writeln!(out, "fixed: {}", s.fixed);
    let _ = writeln!(out, "functions: {}", s.functions);
    let _ = writeln!(out, "aux: {}", s.aux);
    let _ = writeln!(out, "smooth: {}", s.smooth);
    let _ = writeln!(out, "simulation_only: {}", s.simulation_only);
    let _ = writeln!(out, "{} errors, {} warnings", s.errors, s.warnings);
    out
}

#[cfg(test)]
mod same_parameter_tests;

#[cfg(test)]
mod tests {
    use super::*;
    use pc_ode::{Code, FixIt, MapLoader, load_expanded};

    fn run(name: &str, text: &str) -> String {
        let mut map = SourceMap::new();
        let top = map.add(name, text);
        let loaded = load_expanded(top, &mut map, &mut MapLoader::new());
        render(&map, &loaded)
    }

    /// The text of one diagnostic with span `start..end` in file `text`.
    fn one(text: &str, start: usize, end: usize) -> String {
        let mut map = SourceMap::new();
        let f = map.add("a.ode", text);
        let d = Diagnostic::new(Code(12), Span::new(f, start, end), "msg".to_string());
        let mut out = String::new();
        diagnostic(&mut out, &map, &d);
        out
    }

    #[test]
    fn clean_model_has_only_a_summary() {
        let out = run("a.ode", "x'=-x\ndone\n");
        assert!(out.starts_with("kind: ode\nstates: 1\n"), "{out}");
        assert!(out.ends_with("0 errors, 0 warnings\n"), "{out}");
    }

    #[test]
    fn error_has_location_source_and_caret() {
        let out = run("a.ode", "x'=-x\nfoo(\ndone\n");
        let first = out.lines().next().unwrap();
        assert!(first.starts_with("a.ode:2:"), "{out}");
        assert!(first.contains(": error[ODE"), "{out}");
        assert!(out.contains("\nfoo(\n"), "{out}");
        assert!(out.contains("\n\nkind: "), "{out}");
    }

    #[test]
    fn exact_block_with_tab_prefix_and_wide_char() {
        // Span `=\u{e9}@` after a tab, `x` and `'`: caret under `=`,
        // tab copied, tildes up to the exclusive end.
        let got = one("\tx'=\u{e9}@\ny=1\n", 3, 7);
        assert_eq!(
            got,
            "a.ode:1:4: error[ODE0012]: msg\n\tx'=\u{e9}@\n\t  ^~~\n"
        );
        // A non-ASCII char before the span counts as one column.
        let got = one("\tx'=\u{e9}@\ny=1\n", 6, 7);
        assert_eq!(
            got,
            "a.ode:1:6: error[ODE0012]: msg\n\tx'=\u{e9}@\n\t    ^\n"
        );
    }

    #[test]
    fn multi_line_span_is_clamped_to_the_first_line() {
        let got = one("abcd\nef\n", 1, 6);
        assert_eq!(got, "a.ode:1:2: error[ODE0012]: msg\nabcd\n ^~~\n");
    }

    #[test]
    fn crlf_and_span_at_end_of_line() {
        let got = one("a\r\nbc@\r\n", 5, 5);
        assert_eq!(got, "a.ode:2:3: error[ODE0012]: msg\nbc@\n  ^\n");
        let got = one("ab", 2, 2);
        assert_eq!(got, "a.ode:1:3: error[ODE0012]: msg\nab\n  ^\n");
    }

    #[test]
    fn control_characters_in_the_source_line_are_replaced() {
        // ESC before the span and BEL after it.
        let got = one("x'=\u{1b}@\u{7}a\n", 4, 5);
        assert_eq!(
            got,
            "a.ode:1:5: error[ODE0012]: msg\nx'=\u{fffd}@\u{fffd}a\n    ^\n"
        );
    }

    #[test]
    fn bidi_controls_in_the_source_line_are_replaced() {
        // Each bidirectional control of SCAN002 (U+061C, U+202A to U+202E,
        // U+2066 to U+2069) becomes U+FFFD, so the terminal shows the line in
        // its stored order. U+202F and U+2065, just outside the ranges, stay.
        let bidi =
            "\u{61c}\u{202a}\u{202b}\u{202c}\u{202d}\u{202e}\u{2066}\u{2067}\u{2068}\u{2069}";
        let text = format!("x'=@ # {bidi}\u{202f}\u{2065}\n");
        let got = one(&text, 3, 4);
        let shown = format!("x'=@ # {}\u{202f}\u{2065}", "\u{fffd}".repeat(10));
        assert_eq!(
            got,
            format!("a.ode:1:4: error[ODE0012]: msg\n{shown}\n   ^\n")
        );
    }

    #[test]
    fn long_line_is_cut_on_both_sides_around_a_span_in_the_middle() {
        // 149 `a`, the span `@`, 150 `b`: the window holds 40 `a`, `@` and 79
        // `b`, and both ends are cut.
        let text = format!("{}@{}\n", "a".repeat(149), "b".repeat(150));
        let got = one(&text, 149, 150);
        let echoed = format!("...{}@{}...", "a".repeat(40), "b".repeat(79));
        let caret = format!("{}^", " ".repeat(3 + 40));
        assert_eq!(
            got,
            format!("a.ode:1:150: error[ODE0012]: msg\n{echoed}\n{caret}\n")
        );
    }

    #[test]
    fn long_line_is_cut_on_the_left_only_when_the_span_is_at_the_end() {
        let text = format!("{}@\n", "a".repeat(299));
        let got = one(&text, 299, 300);
        let echoed = format!("...{}@", "a".repeat(119));
        let caret = format!("{}^", " ".repeat(3 + 119));
        assert_eq!(
            got,
            format!("a.ode:1:300: error[ODE0012]: msg\n{echoed}\n{caret}\n")
        );
        // A span at the start is cut on the right only.
        let text = format!("@{}\n", "b".repeat(299));
        let got = one(&text, 0, 3);
        let echoed = format!("@{}...", "b".repeat(119));
        assert_eq!(
            got,
            format!("a.ode:1:1: error[ODE0012]: msg\n{echoed}\n^~~\n")
        );
    }

    #[test]
    fn a_line_of_exactly_the_window_is_not_cut() {
        let text = format!("{}\n", "a".repeat(WINDOW));
        let got = one(&text, 5, 6);
        assert_eq!(
            got,
            format!(
                "a.ode:1:6: error[ODE0012]: msg\n{}\n{}^\n",
                "a".repeat(WINDOW),
                " ".repeat(5)
            )
        );
    }

    #[test]
    fn control_characters_in_names_and_messages_are_replaced() {
        let mut map = SourceMap::new();
        let f = map.add("a\u{1b}[2J.ode", "x\n");
        let d = Diagnostic::new(Code(12), Span::new(f, 0, 1), "m\nn\u{7}".to_string());
        let mut out = String::new();
        diagnostic(&mut out, &map, &d);
        assert_eq!(
            out,
            "a\u{fffd}[2J.ode:1:1: error[ODE0012]: m\u{fffd}n\u{fffd}\nx\n^\n"
        );
    }

    #[test]
    fn fix_it_and_note_lines_are_exact() {
        let mut map = SourceMap::new();
        let f = map.add("a.ode", "\tx'=\u{e9}@\ny=1\n");
        let g = map.add("inc/b.ode", "zz\n");
        let mut d = Diagnostic::new(Code(12), Span::new(f, 6, 7), "msg".to_string());
        d.fix_it = Some(FixIt {
            span: Span::new(f, 6, 7),
            replacement: "a\"b\u{e9}".to_string(),
        });
        d.notes.push((Span::new(f, 8, 9), "here".to_string()));
        d.notes.push((Span::new(g, 0, 2), "there".to_string()));
        let mut out = String::new();
        diagnostic(&mut out, &map, &d);
        assert_eq!(
            out,
            "a.ode:1:6: error[ODE0012]: msg\n\tx'=\u{e9}@\n\t    ^\n\
             \x20 fix-it: replace 1:6-1:7 with \"a\\\"b\u{e9}\"\n\
             \x20 note: a.ode:2:1: here\n\
             \x20 note: inc/b.ode:1:1: there\n"
        );
    }

    #[test]
    fn bidi_controls_in_a_fix_it_are_escaped() {
        // A fix-it can copy source text, such as the text after a backslash.
        // Its bidirectional controls are written as JSON `\u` escapes, so the
        // replacement stays exact and the terminal does not reorder it.
        let mut map = SourceMap::new();
        let f = map.add("a.ode", "x\n");
        let mut d = Diagnostic::new(Code(12), Span::new(f, 0, 1), "msg".to_string());
        d.fix_it = Some(FixIt {
            span: Span::new(f, 0, 1),
            replacement: "a\u{202e}b\u{61c}\u{2069}\u{202f}".to_string(),
        });
        let mut out = String::new();
        diagnostic(&mut out, &map, &d);
        assert_eq!(
            out,
            "a.ode:1:1: error[ODE0012]: msg\nx\n^\n\
             \x20 fix-it: replace 1:1-1:2 with \"a\\u202eb\\u061c\\u2069\u{202f}\"\n"
        );
    }

    #[test]
    fn controls_and_bidi_controls_are_escaped_in_a_message() {
        // ESC, BEL, DEL, a C1 control, NEL, line breaks and the bidirectional
        // controls each become a visible escape; a tab stays.
        assert_eq!(
            escaped("a\u{1b}[2J\u{7}\u{7f}\u{9b}\u{85}\n\r\tb\u{202e}\u{61c}\u{2066}"),
            "a\\u{1b}[2J\\u{7}\\u{7f}\\u{9b}\\u{85}\\n\\r\tb\\u{202e}\\u{61c}\\u{2066}"
        );
    }

    #[test]
    fn ordinary_text_is_not_changed_by_escaped() {
        for s in [
            "",
            "unknown key \"r\" in problem.params",
            "caf\u{e9} \\ `k` \u{4e2d}\u{6587} \u{1f600} \u{202f}\u{2065}",
            "a\tb",
        ] {
            assert_eq!(escaped(s), s);
        }
    }

    #[test]
    fn escaping_twice_is_the_same_as_once() {
        let once = escaped("x\u{1b}[31m\ny\u{202e}");
        assert_eq!(escaped(&once), once);
    }

    #[test]
    fn a_message_stays_one_line_that_ends_with_its_break() {
        assert_eq!(
            message_text("pc-cli: k \"a\nb\": bad\n"),
            "pc-cli: k \"a\\nb\": bad\n"
        );
        // A final break is kept; a text without one gets none.
        assert_eq!(message_text("pc-cli: ok\n"), "pc-cli: ok\n");
        assert_eq!(message_text("pc-cli: ok"), "pc-cli: ok");
        // Only the last break is the end of the line.
        assert_eq!(message_text("a\n\n"), "a\\n\n");
    }

    #[test]
    fn lines_keep_their_breaks_and_lose_other_controls() {
        let text = "a.ode:1:1: error[ODE0012]: m\tn\nx\n^\n";
        assert_eq!(escape(text, true), text);
        assert_eq!(escape("a\u{1b}b\nc\u{202e}", true), "a\\u{1b}b\nc\\u{202e}");
    }
}
