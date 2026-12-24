//! Completion on an `@` line: option names where a name goes, none where a value goes.

mod ask;

use ask::analysis;
use pc_lsp::convert::LineIndex;
use pc_lsp::features::completion;

/// The labels offered at the `|` of `line`, the second line of a model.
fn offered(line: &str) -> Vec<String> {
    let cursor = line.find('|').expect("a cursor");
    let line = line.replace('|', "");
    let head = "x'=-x\n";
    let text = format!("{head}{line}\ndone\n");
    let a = analysis(&text);
    let pos = LineIndex::new(&text).position(head.len() + cursor);
    completion(&a, a.top, pos)
        .into_iter()
        .map(|i| i.label)
        .collect()
}

#[test]
fn no_names_where_a_value_goes() {
    for line in [
        "@ meth=|",
        "@ meth=eu|",
        "@ meth= |",
        "@ meth = |",
        "@ total=1|",
        "@ xlo=-5|",
        "@ total=20, meth=|",
        "@ total=20 meth=rk|",
    ] {
        let got = offered(line);
        assert!(got.is_empty(), "{line}: {} items", got.len());
    }
}

#[test]
fn names_where_a_name_goes() {
    for line in [
        "@ |",
        "@ to|",
        "@ total=20 |",
        "@ total=20, |",
        "@ total=20,me|",
        "@ meth=rk4 to|",
        "@ meth| =",
    ] {
        let got = offered(line);
        assert!(got.iter().any(|l| l == "total"), "{line}: {got:?}");
    }
}
