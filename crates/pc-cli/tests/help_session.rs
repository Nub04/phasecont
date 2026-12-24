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

#[test]
fn replay_help_names_the_comparison_without_phase() {
    let o = run(
        Path::new(env!("CARGO_TARGET_TMPDIR")),
        &["session", "replay", "--help"],
    );
    let help = stdout(&o);
    for part in [
        "without its phase",
        "1e-3",
        "1e-2",
        "\"orbits\"",
        "left out",
    ] {
        assert!(help.contains(part), "no {part}: {help}");
    }
}
