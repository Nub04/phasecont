//! `SourceMap::line_col` against a plain count of chars from the line start.

use pc_ode::{SourceMap, Span};
use proptest::prelude::*;

/// The original definition: the line is split at LF, CR LF or a lone CR, and
/// the column counts chars from the line start to the offset, capped at the
/// end of the line text.
fn reference(text: &str, offset: usize) -> (usize, usize) {
    let bytes = text.as_bytes();
    let mut line = 1;
    let mut start = 0;
    let mut i = 0;
    while i < offset {
        let b = bytes[i];
        if b == b'\n' || (b == b'\r' && bytes.get(i + 1) != Some(&b'\n')) {
            line += 1;
            start = i + 1;
        }
        i += 1;
    }
    let rest = &text[start..];
    let end = start + rest.find(['\n', '\r']).unwrap_or(rest.len());
    (line, text[start..offset.min(end)].chars().count() + 1)
}

fn check(text: &str, offsets: impl Iterator<Item = usize>) {
    let mut map = SourceMap::new();
    let f = map.add("t.ode", text);
    for o in offsets {
        if text.is_char_boundary(o) {
            assert_eq!(
                map.line_col(Span::new(f, o, o)),
                reference(text, o),
                "offset {o}"
            );
        }
    }
}

fn piece() -> impl Strategy<Value = String> {
    (
        prop::sample::select(vec![
            "a",
            "\u{e9}",
            "\u{20ac}",
            "\u{1f600}",
            "\n",
            "\r",
            "\r\n",
            " ",
            "\n\r",
        ]),
        prop_oneof![3 => 1usize..6, 1 => 1000usize..2500],
    )
        .prop_map(|(s, n)| s.repeat(n))
}

proptest! {
    #![proptest_config(ProptestConfig { cases: 64, ..ProptestConfig::default() })]

    #[test]
    fn matches_the_char_count(pieces in prop::collection::vec(piece(), 0..8), stride in 1usize..200) {
        let text: String = pieces.concat();
        let n = text.len();
        // Every offset near a terminator, the start and the end, then a stride.
        let mut offsets: Vec<usize> = vec![0, n];
        for (i, b) in text.bytes().enumerate() {
            if b == b'\n' || b == b'\r' {
                offsets.extend([i.saturating_sub(1), i, i + 1, i + 2]);
            }
        }
        offsets.extend((0..=n).step_by(stride));
        offsets.retain(|&o| o <= n);
        check(&text, offsets.into_iter());
    }
}

#[test]
fn every_offset_of_a_long_non_ascii_line() {
    let mut text = "\u{e9}".repeat(9000);
    text.push_str("\r\nab\u{20ac}");
    text.push_str(&"x".repeat(9000));
    text.push('\r');
    text.push_str(&"\u{1f600}".repeat(3000));
    check(&text, 0..=text.len());
}

#[test]
fn empty_text_and_final_terminator() {
    check("", 0..=0);
    check("\n", 0..=1);
    check("a\r\n", 0..=3);
    check("a\r", 0..=2);
}

#[test]
fn line_width_and_char_byte_match_the_char_list() {
    let mut text = "\u{e9}a\u{20ac}".repeat(4000);
    text.push_str("\r\n");
    text.push_str(&"b\u{1f600}".repeat(3000));
    text.push_str("\n\nq");
    let mut map = SourceMap::new();
    let f = map.add("t.ode", text.clone());
    let mut line = 1;
    while let Some(t) = map.line_text(f, line) {
        let chars: Vec<(usize, char)> = t.char_indices().collect();
        assert_eq!(map.line_width(f, line), Some(chars.len()), "line {line}");
        for i in (0..=chars.len()).step_by(37).chain([chars.len()]) {
            let want = chars.get(i).map_or(t.len(), |c| c.0);
            assert_eq!(map.line_char_byte(f, line, i), Some(want), "{line}:{i}");
        }
        assert_eq!(map.line_char_byte(f, line, chars.len() + 1), None);
        line += 1;
    }
    assert_eq!(map.line_width(f, line), None);
    assert_eq!(map.line_char_byte(f, line, 0), None);
    assert_eq!(map.line_width(f, 0), None);
}
