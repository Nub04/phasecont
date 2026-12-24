//! A table row whose label starts with `*` keeps it: after `\\` a bare `*` is read as part
//! of the line break.

use pc_latex::{Kind, render_value};
use serde_json::json;

#[test]
fn a_star_at_the_start_of_a_row_is_protected() {
    let doc = json!({
        "columns": ["x"],
        "digits": 6,
        "rows": [
            {"label": "*a", "type": "H", "values": [1]},
            {"label": "*b", "type": "H", "values": [2]},
            {"label": " \t*s", "type": "H", "values": [4]},
            {"label": "c*", "type": "*", "values": [3]}
        ]
    });
    let tex = render_value(Kind::Table, &doc).unwrap().tex;
    assert!(tex.contains("\n{}*a & H & "), "{tex}");
    assert!(tex.contains("\n{}*b & H & "), "{tex}");
    // The line break skips spaces before it looks for the star.
    assert!(tex.contains("\n{}  *s & H & "), "{tex}");
    // A `*` elsewhere stays as it is.
    assert!(tex.contains("\nc* & * & "), "{tex}");
}
