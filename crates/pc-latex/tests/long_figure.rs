//! A figure with too many points for pdflatex says so in a comment of the file.

use pc_latex::{Kind, render_value};
use serde_json::json;

fn figure(points: [usize; 2], external: bool) -> String {
    let series: Vec<_> = points
        .iter()
        .map(|&n| {
            let x: Vec<usize> = (0..n).collect();
            json!({"class": "stable", "x": x, "y": x})
        })
        .collect();
    let mut doc = json!({"xlabel": "x", "ylabel": "y", "digits": 6, "series": series});
    if external {
        doc["data"] = json!("external");
        doc["basename"] = json!("b");
    }
    render_value(Kind::Pgfplots, &doc).unwrap().tex
}

#[test]
fn more_than_16000_points_name_lualatex() {
    for external in [false, true] {
        // The count is of all series together.
        let tex = figure([8000, 8001], external);
        let note: Vec<&str> = tex.lines().filter(|l| l.contains("lualatex")).collect();
        assert_eq!(note.len(), 1, "external {external}");
        assert!(note[0].starts_with('%'), "{}", note[0]);
        assert!(note[0].contains("16001 points"), "{}", note[0]);
        assert!(tex.find("lualatex").unwrap() < tex.find("\\begin{tikzpicture}").unwrap());

        assert!(!figure([8000, 8000], external).contains("lualatex"));
    }
}
