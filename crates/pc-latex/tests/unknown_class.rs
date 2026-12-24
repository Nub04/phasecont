//! A series of the class `unknown`, a line whose stability was not computed, is dotted.

use pc_latex::{Kind, render_value};
use serde_json::json;

#[test]
fn a_line_of_unknown_stability_is_dotted() {
    let doc = json!({
        "xlabel": "a",
        "ylabel": "x",
        "digits": 6,
        "series": [
            {"class": "stable", "x": [0, 1], "y": [0, 1]},
            {"class": "unstable", "x": [1, 2], "y": [1, 2]},
            {"class": "unknown", "x": [2, 3], "y": [2, 3]}
        ]
    });
    let tex = render_value(Kind::Pgfplots, &doc).unwrap().tex;
    let plots: Vec<&str> = tex
        .lines()
        .filter(|l| l.starts_with("\\addplot+"))
        .collect();
    assert_eq!(plots.len(), 3, "{tex}");
    assert!(
        !plots[0].contains("dashed") && !plots[0].contains("dotted"),
        "{tex}"
    );
    assert!(
        plots[1].contains("dashed") && !plots[1].contains("dotted"),
        "{tex}"
    );
    assert!(
        plots[2].contains("dotted") && !plots[2].contains("dashed"),
        "{tex}"
    );
}
