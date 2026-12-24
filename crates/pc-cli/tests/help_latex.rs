//! The help of `latex` names every class that a series can have.

#[allow(dead_code)]
mod common;

use std::path::Path;

use common::{run, stdout};

#[test]
fn latex_help_names_the_three_classes() {
    let o = run(Path::new(env!("CARGO_TARGET_TMPDIR")), &["latex", "--help"]);
    let help = stdout(&o);
    for class in ["\"stable\"", "\"unstable\"", "\"unknown\""] {
        assert!(help.contains(class), "no {class}: {help}");
    }
}
