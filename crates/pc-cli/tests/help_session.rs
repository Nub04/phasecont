//! The help of `session replay` names the file versions the reader takes.

#[allow(dead_code)]
mod common;

use std::path::Path;

use common::{run, stdout};

#[test]
fn session_help_names_both_versions() {
    let o = run(
        Path::new(env!("CARGO_TARGET_TMPDIR")),
        &["session", "--help"],
    );
    let help = stdout(&o);
    assert!(help.contains("version 1 or 2 session"), "{help}");
}
