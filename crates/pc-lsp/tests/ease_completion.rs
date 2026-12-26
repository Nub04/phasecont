//! Completion of the words that start a statement and of the words that only a formula has.

mod ask;

use ask::analysis;
use lsp_types::CompletionItemKind as Kind;
use pc_lsp::convert::LineIndex;
use pc_lsp::features::completion;

const STATEMENTS: [&str; 12] = [
    "par", "init", "number", "aux", "table", "global", "markov", "wiener", "set", "only", "done",
    "#include",
];
const FORMULA: [&str; 5] = ["pi", "t", "if", "then", "else"];

/// The keyword items offered at the `|` of `line`, the second line of a model.
fn keywords(line: &str) -> Vec<String> {
    let cursor = line.find('|').expect("a cursor");
    let line = line.replace('|', "");
    let head = "x'=-x\n";
    let text = format!("{head}{line}\ndone\n");
    let a = analysis(&text);
    let pos = LineIndex::new(&text).position(head.len() + cursor);
    completion(&a, a.top, pos)
        .into_iter()
        .filter(|i| i.kind == Some(Kind::KEYWORD))
        .map(|i| i.label)
        .collect()
}

#[test]
fn a_new_line_offers_the_statement_words() {
    for line in ["|", "pa|", "  in|"] {
        assert_eq!(keywords(line), STATEMENTS, "{line}");
    }
}

#[test]
fn after_a_hash_the_include_word_comes_without_it() {
    for line in ["#|", "#inc|"] {
        assert_eq!(keywords(line), ["include"], "{line}");
    }
}

#[test]
fn a_formula_offers_pi_t_and_if() {
    for line in [
        "y'=|",
        "y'=2*p|",
        "w = sin(|",
        "aux z=|",
        "f(u)=if(u>0)th|",
        "p = 3*|",
        "table g % 10 0 1 |",
        "global 1 x-1 {x=|",
        "markov z 2\n{0} {|",
    ] {
        assert_eq!(keywords(line), FORMULA, "{line}");
    }
}

#[test]
fn a_list_line_and_a_comment_offer_neither() {
    for line in [
        "par |",
        "par a=|",
        "par a=1, b=p|",
        "p a=|",
        "number n=|",
        "init x=|",
        "set one {x=|",
        "wiener |",
        "only x |",
        "aux |",
        "x(0)=|",
        "# the value of x=|",
        "y'=1 # pi=|",
    ] {
        assert!(keywords(line).is_empty(), "{line}: {:?}", keywords(line));
    }
}

#[test]
fn the_names_of_the_model_are_still_there() {
    let text = "par alpha=1\nx'=-alpha*x\n\ndone\n";
    let a = analysis(text);
    let pos = LineIndex::new(text).position(text.len() - "\ndone\n".len());
    let labels: Vec<String> = completion(&a, a.top, pos)
        .into_iter()
        .map(|i| i.label)
        .collect();
    for want in ["alpha", "x", "sin", "par"] {
        assert!(labels.iter().any(|l| l == want), "{want}: {labels:?}");
    }
}
