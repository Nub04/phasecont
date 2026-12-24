//! A count of points or members that no machine can hold is a usage error.

#[allow(dead_code)]
mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("huge_counts");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("decay.ode"), "par a=1\nx'=-a*x\ndone\n").unwrap();
    dir
}

#[test]
fn huge_points_and_members_are_refused() {
    let dir = scratch();
    for n in ["1000000000000", "18446744073709551615", "100000001"] {
        for args in [
            vec!["check-derivs", "--points", n, "decay.ode"],
            vec!["ensemble", "--bench", "--members", n, "--case", "vdp-rk4"],
        ] {
            let o = run(&dir, &args);
            assert_eq!(code(&o), 2, "{args:?}: {}", stderr(&o));
            assert!(stderr(&o).contains("at most"), "{args:?}: {}", stderr(&o));
        }
    }
}
