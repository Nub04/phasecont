//! The help of `ensemble` lists every key of a job file and every field of the label.

#[allow(dead_code)]
mod common;

use std::path::Path;

use common::{run, stdout};

#[test]
fn ensemble_help_lists_every_key() {
    let o = run(
        Path::new(env!("CARGO_TARGET_TMPDIR")),
        &["ensemble", "--help"],
    );
    let help = stdout(&o);
    // The keys of a job file (`pc-ffi`, `json/ensemble.rs`), each at the start of its line.
    for key in [
        "backend",
        "device",
        "precision",
        "t0, t1",
        "method",
        "x0",
        "params",
        "output",
        "bounds",
        "max_steps",
        "math",
        "stack",
    ] {
        assert!(
            help.lines().any(|l| l.starts_with(&format!("  {key} "))),
            "{key}: {help}"
        );
    }
    let flat = help.replace('\n', " ");
    for field in ["stack,", "stack_ran", "sorted"] {
        assert!(flat.contains(field), "{field}: {help}");
    }
}
