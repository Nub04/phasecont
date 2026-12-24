//! A figure with too much data for pdflatex says so in a comment of the file.
//!
//! Measured with TeX Live: pdflatex stops with "TeX capacity exceeded" at about 24000 points of
//! short numbers, 12000 points of numbers with 17 digits and 11000 points when those also have
//! three-digit exponents.

use pc_latex::{Kind, render_value};
use serde_json::{Value, json};

fn figure(points: [usize; 2], digits: usize, value: fn(usize) -> Value, external: bool) -> String {
    let series: Vec<_> = points
        .iter()
        .map(|&n| {
            let x: Vec<Value> = (0..n).map(value).collect();
            json!({"class": "stable", "x": x, "y": x})
        })
        .collect();
    let mut doc = json!({"xlabel": "x", "ylabel": "y", "digits": digits, "series": series});
    if external {
        doc["data"] = json!("external");
        doc["basename"] = json!("b");
    }
    render_value(Kind::Pgfplots, &doc).unwrap().tex
}

fn short(i: usize) -> Value {
    json!(i)
}

fn long(i: usize) -> Value {
    json!(0.11 + i as f64 * 0.001_234_567_890_123_456_7)
}

fn long_exponent(i: usize) -> Value {
    json!(-1.234_567_890_123_456_7e-123 * (1.0 + i as f64 * 1.234_567_89e-4))
}

#[test]
fn a_figure_that_pdflatex_cannot_compile_names_lualatex() {
    for external in [false, true] {
        for (points, digits, value) in [
            (24000, 6, short as fn(usize) -> Value),
            (12000, 17, long),
            (11000, 17, long_exponent),
        ] {
            // The count is of all series together.
            let tex = figure([points / 2, points - points / 2], digits, value, external);
            let note: Vec<&str> = tex.lines().filter(|l| l.contains("lualatex")).collect();
            assert_eq!(note.len(), 1, "{points} points, external {external}");
            assert!(note[0].starts_with('%'), "{}", note[0]);
            assert!(note[0].contains(&format!("{points} points")), "{}", note[0]);
            assert!(tex.find("lualatex").unwrap() < tex.find("\\begin{tikzpicture}").unwrap());
        }
    }
}

#[test]
fn a_figure_that_pdflatex_compiles_with_room_to_spare_has_no_note() {
    for external in [false, true] {
        for (points, digits, value) in [
            (16000, 6, short as fn(usize) -> Value),
            (16000, 17, short),
            (8000, 17, long),
            (7000, 17, long_exponent),
        ] {
            let tex = figure([points / 2, points - points / 2], digits, value, external);
            assert!(
                !tex.contains("lualatex"),
                "{points} points, {digits} digits, external {external}"
            );
        }
    }
}
