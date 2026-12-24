//! A branch of one point is a mark in the figure: a line through one point draws nothing.

use pc_latex::{Kind, render_value};
use serde_json::json;

#[test]
fn a_series_of_one_point_has_a_mark() {
    let doc = json!({
        "xlabel": "a",
        "ylabel": "x",
        "digits": 6,
        "series": [
            {"class": "stable", "x": [1], "y": [2]},
            {"class": "stable", "x": [1, 2], "y": [2, 3]}
        ]
    });
    let tex = render_value(Kind::Pgfplots, &doc).unwrap().tex;
    let plots: Vec<&str> = tex
        .lines()
        .filter(|l| l.starts_with("\\addplot+"))
        .collect();
    assert_eq!(plots.len(), 2, "{tex}");
    assert!(plots[0].contains("mark=*"), "{}", plots[0]);
    assert!(plots[1].contains("mark=none"), "{}", plots[1]);
}
