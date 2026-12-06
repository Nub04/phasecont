//! The lexer and the statement parser hold a bounded number of diagnostics,
//! and `load` still gives the same list and the same count as an unbounded
//! path. The reference here is the public `parse`, which keeps every
//! diagnostic, sorted by start offset, cut at the cap by hand.

use pc_ode::{
    Diagnostic, MAX_DIAGNOSTICS, MapLoader, SourceMap, TOO_MANY_DIAGNOSTICS, load, parse,
};

fn loaded(text: &str) -> Vec<Diagnostic> {
    let mut map = SourceMap::new();
    let id = map.add("main.ode", text);
    load(id, &mut map, &mut MapLoader::new()).diagnostics
}

/// What `load` must give when only the parser and the lexer report: the
/// first `MAX_DIAGNOSTICS` of the unbounded list and a summary of the rest.
fn expected(text: &str) -> Vec<Diagnostic> {
    let mut map = SourceMap::new();
    let id = map.add("main.ode", text);
    let (_, mut all) = parse(text, id);
    let dropped = all.len().saturating_sub(MAX_DIAGNOSTICS);
    all.truncate(MAX_DIAGNOSTICS);
    if dropped > 0 {
        let at = all.last().map_or(0, |d| d.span.end());
        all.push(Diagnostic::new(
            TOO_MANY_DIAGNOSTICS,
            pc_ode::Span::new(id, at, at),
            format!(
                "{dropped} more diagnostics not shown; the limit is {MAX_DIAGNOSTICS} per pass"
            ),
        ));
    }
    all
}

fn same(text: &str) {
    let got = loaded(text);
    let want = expected(text);
    assert_eq!(got.len(), want.len());
    for (i, (g, w)) in got.iter().zip(&want).enumerate() {
        assert_eq!(g, w, "diagnostic {i}");
    }
}

#[test]
fn stray_characters_past_the_cap() {
    let text = format!("x'=-x\n{}\n", "\u{e9}".repeat(3 * MAX_DIAGNOSTICS + 7));
    same(&text);
    let got = loaded(&text);
    assert_eq!(got.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(got.last().map(|d| d.code), Some(TOO_MANY_DIAGNOSTICS));
}

#[test]
fn stray_characters_on_many_lines() {
    let line = format!("{}\n", "\u{e9}$".repeat(40));
    same(&line.repeat(1000));
}

#[test]
fn parser_errors_past_the_cap() {
    same(&"foo(\n".repeat(3 * MAX_DIAGNOSTICS + 11));
}

#[test]
fn mixed_lexer_and_parser_errors_past_the_cap() {
    let mut text = String::new();
    for i in 0..(3 * MAX_DIAGNOSTICS) {
        if i % 3 == 0 {
            text.push_str("foo(\n");
        } else {
            text.push_str("\u{e9} bar(\n");
        }
    }
    same(&text);
}

#[test]
fn under_the_cap_is_unchanged() {
    same(&"foo(\n\u{e9}\n".repeat(100));
    same(&"\u{e9}".repeat(MAX_DIAGNOSTICS));
}

#[test]
fn lexer_diagnostics_in_raw_text_do_not_count() {
    // An old-style file (first line starts with a digit) is never read, so
    // none of the stray characters after it are reported; the cap must not
    // discard anything that survives that filter.
    let text = format!("1 old style\n{}\n", "\u{e9}".repeat(3 * MAX_DIAGNOSTICS));
    same(&text);
    // Text after `done` is dead the same way.
    let text = format!("x'=-x\ndone\n{}\n", "\u{e9}".repeat(3 * MAX_DIAGNOSTICS));
    same(&text);
    // Stray characters before the dead range are kept and counted.
    let text = format!(
        "{}\nx'=-x\ndone\n{}\n",
        "\u{e9}".repeat(2 * MAX_DIAGNOSTICS),
        "\u{e9}".repeat(3 * MAX_DIAGNOSTICS)
    );
    same(&text);
}

#[test]
fn raw_text_early_then_stray_characters() {
    // The stray characters in the one word of an `only` line are raw text
    // and give no lexer diagnostic; the check reports the undeclared word.
    // The raw text comes first, so a lexer cap applied before the raw ranges
    // are known would keep those characters and drop the later ones that
    // stay.
    let n = 3 * MAX_DIAGNOSTICS;
    let text = format!(
        "x'=-x\nonly x {}\n{}\n",
        "\u{e9}".repeat(2 * MAX_DIAGNOSTICS),
        "\u{e9}".repeat(n)
    );
    let got = loaded(&text);
    assert_eq!(got.len(), MAX_DIAGNOSTICS + 1);
    let strays = got
        .iter()
        .filter(|d| d.code == pc_ode::lexer::STRAY_CHARACTER)
        .count();
    assert_eq!(strays, MAX_DIAGNOSTICS - 1, "{:?}", &got[..3]);
    let last = got.last().expect("summary");
    assert_eq!(last.code, TOO_MANY_DIAGNOSTICS);
    // n strays and one warning, less the cap that are shown.
    assert!(
        last.message
            .starts_with(&format!("{} more", n + 1 - MAX_DIAGNOSTICS)),
        "{}",
        last.message
    );
}
