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
        {"label": "LP", "x": 0.5, "y": 0.51}
    ]));
    assert_eq!(
        starting(&tex, "\\node"),
        [
            "\\node[above right] at (axis cs:0.5,0.5) {LP};",
            "\\node[above right] at (axis cs:0.5,0.51) {LP};",
        ],
        "{tex}"
    );
}

/// One point that was located twice differs by rounding: the drawn numbers differ at 0, or where
/// the last digit rounds up for one and down for the other, and the labels would cover each other.
#[test]
fn marks_that_only_rounding_tells_apart_share_one_label() {
    for (a, b) in [
        ((1.2e-17, 0.0), (-3.0e-19, 0.0)),
        ((0.5, 0.1234565000001), (0.5, 0.1234564999999)),
        ((0.3, 0.7), (0.3000001, 0.6999999)),
    ] {
        let tex = figure(json!([
            {"label": "BP", "x": a.0, "y": a.1},
            {"label": "LP", "x": b.0, "y": b.1}
        ]));
        let nodes = starting(&tex, "\\node");
        assert_eq!(nodes.len(), 1, "{tex}");
        assert!(nodes[0].ends_with("{BP, LP};"), "{tex}");
        // each mark is still drawn where it is
        assert_eq!(starting(&tex, "\\addplot[only marks").len(), 2, "{tex}");
    }
}

/// The distance that counts is the one on the page, so it goes with the range of the figure and
/// not with the size of the numbers.
#[test]
fn the_same_place_goes_with_the_range_of_the_figure() {
    for unit in [1e-9, 1.0, 1e9] {
        let doc = json!({
            "xlabel": "a",
            "ylabel": "x",
            "digits": 6,
            "standalone": false,
            "series": [{"class": "stable", "x": [0.0, unit], "y": [0.0, unit]}],
            "marks": [
                {"label": "BP", "x": 0.2 * unit, "y": 0.2 * unit},
                {"label": "LP", "x": 0.2001 * unit, "y": 0.2 * unit},
                {"label": "HB", "x": 0.21 * unit, "y": 0.2 * unit}
            ]
        });
        let tex = render_value(Kind::Pgfplots, &doc).unwrap().tex;
        let nodes = starting(&tex, "\\node");
        assert_eq!(nodes.len(), 2, "{tex}");
        assert!(nodes[0].ends_with("{BP, LP};"), "{tex}");
        assert!(nodes[1].ends_with("{HB};"), "{tex}");
    }
    // numbers that reach across the whole range of a double
    let tex = figure(json!([
        {"label": "BP", "x": -1.0e308, "y": 0.0},
        {"label": "LP", "x": 1.0e308, "y": 0.0}
    ]));
    assert_eq!(starting(&tex, "\\node").len(), 2, "{tex}");
}

#[test]
fn a_blanked_label_leaves_no_comma() {
    for labels in [["", "GH"], ["GH", ""]] {
        let tex = figure(json!([
            {"label": labels[0], "x": 0.5, "y": 0.5},
            {"label": labels[1], "x": 0.5, "y": 0.5}
        ]));
        assert_eq!(
            starting(&tex, "\\node"),
            ["\\node[above right] at (axis cs:0.5,0.5) {GH};"],
            "{tex}"
        );
    }
}

/// pgfplots cuts a node at the edge of the axis. A joined label is longer than one label and
/// would lose a whole name there ("BP, LPC" printed as "BP"), so such a figure clips its curves
/// one by one and leaves the labels whole.
#[test]
fn a_figure_with_a_joined_label_does_not_cut_it() {
    let line = "  clip mode=individual,";
    let joined = figure(json!([
        {"label": "BP", "x": 1, "y": 1},
        {"label": "LPC", "x": 1, "y": 1}
    ]));
    assert_eq!(starting(&joined, line), [line], "{joined}");
    // no other figure changes
    for marks in [
        json!([]),
        json!([{"label": "BP", "x": 1, "y": 1}]),
        json!([{"label": "BP", "x": 1, "y": 1}, {"label": "BP", "x": 1, "y": 1}]),
        json!([{"label": "BP", "x": 1, "y": 1}, {"label": "LP", "x": 0, "y": 1}]),
    ] {
        let tex = figure(marks);
        assert!(!tex.contains("clip"), "{tex}");
    }
}
