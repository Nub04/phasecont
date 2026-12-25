//! A cycle with a direction that relaxes much faster than a mesh interval. Gauss
//! collocation gives a multiplier near 1 or -1 where it is 0, so the run must say so.

mod common;

use common::load_in;
use pc_engine::{Branch, CycleStart, Evaluator, HopfStart, Options, build, continue_cycle};
use std::sync::atomic::AtomicBool;

/// The branch of `fast_relax` from its Hopf point at al = 0, with the third rate `r`.
fn run(r: f64, ntst: usize, ncol: usize) -> Branch {
    let (model, info) = load_in("tests/models-cycles", "fast_relax");
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, r],
        u0: vec![0.0, 0.0, 1.0],
        ntst,
        ncol,
    });
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax: 0.1,
        max_steps: 12,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap()
}

const TEXT: &str = "exp of the integral of the trace of the Jacobian";

#[test]
fn a_direction_too_fast_for_the_mesh_is_named() {
    for (r, ntst, ncol) in [(1e3, 20, 4), (1e5, 20, 4), (1e7, 20, 4), (1e5, 21, 3)] {
        let b = run(r, ntst, ncol);
        assert!(b.points.len() > 5, "r={r}: {} points", b.points.len());
        let w: Vec<&String> = b.warnings.iter().filter(|w| w.contains(TEXT)).collect();
        assert_eq!(
            w.len(),
            1,
            "r={r} ntst={ntst} ncol={ncol}: {:?}",
            b.warnings
        );
        assert!(w[0].contains("increase NTST"), "{}", w[0]);
    }
}

#[test]
fn a_direction_that_the_mesh_follows_gives_no_warning() {
    for r in [1.0, 10.0, 20.0] {
        let b = run(r, 20, 4);
        assert!(b.points.len() > 5, "r={r}: {} points", b.points.len());
        assert!(b.warnings.is_empty(), "r={r}: {:?}", b.warnings);
    }
}
