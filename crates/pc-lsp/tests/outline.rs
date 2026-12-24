//! The outline of a large file reads the file once, not once per name.

mod ask;

use std::time::Instant;

use ask::analysis;
use pc_lsp::convert::LineIndex;
use pc_lsp::features::document_symbols;

const NAMES: usize = 4000;

#[test]
fn the_outline_of_many_names_reads_the_file_once() {
    // Long lines, so that one reading of the file costs something.
    let note = "#".repeat(200);
    let mut text = String::new();
    for i in 0..NAMES {
        text.push_str(&format!("par p{i}={i}\n{note}\n"));
    }
    text.push_str("x'=-x\ndone\n");
    let a = analysis(&text);

    let start = Instant::now();
    let index = LineIndex::new(&text);
    let once = start.elapsed();

    let start = Instant::now();
    let symbols = document_symbols(&a, a.top);
    let outline = start.elapsed();

    // Every name, with the range that the whole text gives for it.
    assert_eq!(symbols.len(), NAMES + 1);
    let mut from = 0;
    for symbol in &symbols {
        let at = from
            + text[from..]
                .find(symbol.name.as_str())
                .expect("name not found");
        assert_eq!(
            symbol.selection_range,
            index.range(at, at + symbol.name.len()),
            "{}",
            symbol.name
        );
        from = at + symbol.name.len();
    }
    // With one reading per name this is near NAMES readings.
    assert!(
        outline < once * (NAMES as u32 / 8),
        "outline {outline:?}, one reading of the file {once:?}"
    );
}
