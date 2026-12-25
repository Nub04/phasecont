//! Special points that are drawn at one place get one label, joined, as in "BP, LP".

use pc_latex::{Kind, render_value};
use serde_json::{Value, json};

fn figure(marks: Value) -> String {
    let doc = json!({
        "xlabel": "a",
        "ylabel": "x",
        "digits": 6,
        "standalone": false,
        "series": [{"class": "stable", "x": [0, 1], "y": [0, 1]}],
        "marks": marks
    });
    render_value(Kind::Pgfplots, &doc).unwrap().tex
}

fn starting<'a>(tex: &'a str, with: &str) -> Vec<&'a str> {
    tex.lines().filter(|l| l.starts_with(with)).collect()
}

#[test]
fn marks_with_the_same_drawn_numbers_share_one_label() {
    // the third differs after the sixth digit, so the figure draws it at the same place
    let tex = figure(json!([
        {"label": "BP", "x": 0.5, "y": 0.5},
        {"label": "HB_1", "x": 1, "y": 1},
        {"label": "LP", "x": 0.5, "y": 0.5},
        {"label": "BP", "x": 0.5000000001, "y": 0.5},
        {"label": "CP", "x": 0.5, "y": 0.5}
    ]));
    assert_eq!(
        starting(&tex, "\\node"),
        [
            "\\node[above right] at (axis cs:0.5,0.5) {BP, LP, CP};",
            "\\node[above right] at (axis cs:1,1) {HB\\_1};",
        ],
        "{tex}"
    );
    // the marks themselves are as they were
    assert_eq!(starting(&tex, "\\addplot[only marks").len(), 5, "{tex}");
}

#[test]
fn marks_at_different_places_keep_their_own_labels() {
    let tex = figure(json!([
        {"label": "LP", "x": 0.5, "y": 0.5},
        {"label": "LP", "x": 0.5, "y": 0.50001}
    ]));
    assert_eq!(
        starting(&tex, "\\node"),
        [
            "\\node[above right] at (axis cs:0.5,0.5) {LP};",
            "\\node[above right] at (axis cs:0.5,0.50001) {LP};",
        ],
        "{tex}"
    );
}
