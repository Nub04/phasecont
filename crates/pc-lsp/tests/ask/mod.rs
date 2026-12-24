//! Hover and go to definition on a model given as text.
#![allow(dead_code)]

use lsp_types::{HoverContents, Position, Uri};
use pc_lsp::analysis::{Analysis, analyze};
use pc_lsp::convert::LineIndex;
use pc_lsp::features::{definition, hover};
use pc_lsp::overlay::Overlay;
use pc_lsp::uri::uri_from_path;

pub fn analysis(text: &str) -> Analysis {
    let overlay = Overlay::new();
    let mut loader = overlay.loader(None);
    analyze("/work/m.ode", text.to_string(), &mut loader)
}

/// The position `inside` bytes into the first `needle` of line `line`.
pub fn at(text: &str, line: u32, needle: &str, inside: usize) -> Position {
    let index = LineIndex::new(text);
    let start = index.offset(Position::new(line, 0));
    let found = text[start..].find(needle).expect("needle not found");
    index.position(start + found + inside)
}

pub fn hover_at(a: &Analysis, pos: Position) -> Option<String> {
    match hover(a, a.top, pos)?.contents {
        HoverContents::Markup(m) => Some(m.value),
        other => panic!("unexpected hover contents {other:?}"),
    }
}

/// Where go to definition leads, as (line, column).
pub fn definition_at(a: &Analysis, pos: Position) -> Option<(u32, u32)> {
    let mut uri_of = |n: &str| -> Option<Uri> { uri_from_path(n) };
    let start = definition(a, a.top, pos, &mut uri_of)?.range.start;
    Some((start.line, start.character))
}
