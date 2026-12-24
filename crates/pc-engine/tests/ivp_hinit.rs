//! A starting-step norm of DP5 whose squares overflow must not end a run.

use pc_engine::{Evaluator, IvpOptions, IvpSetup, StopReason, build, integrate};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The stop of the run of `x' = k (1 - x)` from 0 over `[0, t1]` and its last state.
fn run(k: f64, t1: f64, rtol: f64, atol: f64, eval: Evaluator) -> (StopReason, f64) {
    let src = format!("par k={k:e}\nx'=k*(1-x)\ninit x=0\ndone\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, eval.clone()).expect("model builds");
    let setup = IvpSetup {
        x0: vec![0.0],
        params: vec![k],
        t0: 0.0,
        t1,
        n_aux: 0,
    };
    let opts = IvpOptions {
        rtol,
        atol,
        ..IvpOptions::default()
    };
    let cancel = AtomicBool::new(false);
    let b = integrate(&mut *m, &setup, &opts, &cancel, &mut |_| {}).expect("the run starts");
    let last = b.points.last().map_or(f64::NAN, |p| p.u[0]);
    (b.stop, last)
}

#[test]
fn a_starting_step_norm_that_overflows_still_integrates() {
    // The first norm overflows below atol 1e-154; with k = 1e10 and atol 1e-140 only the
    // second one does.
    let cases = [
        (1.0, 1.0, 1e-5, 1e-200),
        (1.0, 1.0, 1e-200, 1e-200),
        (1e10, 1e-10, 1e-5, 1e-140),
    ];
    for eval in [Evaluator::Jit, Evaluator::Fallback] {
        for (k, t1, rtol, atol) in cases {
            let (stop, x) = run(k, t1, rtol, atol, eval.clone());
            let what = format!("k {k:e}, rtol {rtol:e}, atol {atol:e}, {eval:?}");
            if rtol < 1e-100 {
                // Such a tolerance cannot be met; the run must still start and step.
                assert!(x > 0.0, "{what}: {stop:?} at {x}");
            } else {
                assert_eq!(stop, StopReason::End, "{what}");
                let want = 1.0 - pc_ir::hostmath::exp(-k * t1);
                assert!((x - want).abs() < 1e-4, "{what}: {x}");
            }
        }
    }
}
