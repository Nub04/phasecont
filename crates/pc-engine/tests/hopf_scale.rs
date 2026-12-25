//! A cycle branch from a Hopf point of a model whose states are far from 1 in size: the
//! Brusselator with x = s X and y = s Y. Its cycles have the same periods for every s.

use pc_engine::{
    Branch, CycleStart, EngineError, Evaluator, HopfStart, Options, StopReason, build,
    continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The period at a = 1, b = 3, as a run with s = 1 gives it.
const PERIOD_AT_3: f64 = 7.156_919_9;

fn run(s: f64, opts: Options) -> Result<Branch, EngineError> {
    let src = "par a=1, b=3, s=1\nx'=s*a-(b+1)*x+x^2*y/s^2\ny'=b*x-x^2*y/s^2\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("sbr.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 1,
        params: vec![1.0, 2.0, s],
        u0: vec![s, 2.0 * s],
        ntst: 30,
        ncol: 4,
    });
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

fn plain(max_steps: usize) -> Options {
    Options {
        bounds: (1.0, 3.0),
        max_steps,
        ..Options::default()
    }
}

#[test]
fn small_states_reach_the_bound_with_the_period_of_the_unscaled_model() {
    for s in [1e-6, 1e-4] {
        let b = run(s, plain(1000)).unwrap_or_else(|e| panic!("s = {s:e}: {e}"));
        assert_eq!(b.stop, StopReason::Bounds, "s = {s:e}");
        let last = b.points.last().unwrap();
        assert!(
            (last.alpha - 3.0).abs() < 1e-9,
            "s = {s:e}: b = {}",
            last.alpha
        );
        let period = last.u[last.u.len() - 1];
        assert!(
            (period - PERIOD_AT_3).abs() < 1e-6,
            "s = {s:e}: T = {period}"
        );
        assert!(
            b.warnings.iter().any(|w| w.contains("first amplitude")),
            "s = {s:e}: {:?}",
            b.warnings
        );
    }
}

#[test]
fn large_states_start() {
    for s in [1e4, 1e6] {
        let b = run(s, plain(5)).unwrap_or_else(|e| panic!("s = {s:e}: {e}"));
        // The first orbit is a small cycle at the Hopf point, where T = 2 pi.
        let first = &b.points[0];
        assert!(
            (first.alpha - 2.0).abs() < 1e-3,
            "s = {s:e}: b = {}",
            first.alpha
        );
        let period = first.u[first.u.len() - 1];
        assert!(
            (period - std::f64::consts::TAU).abs() < 1e-3,
            "s = {s:e}: T = {period}"
        );
        assert!(
            b.warnings.iter().any(|w| w.contains("first amplitude")),
            "s = {s:e}: {:?}",
            b.warnings
        );
    }
}

#[test]
fn a_given_first_step_is_not_replaced() {
    let mut opts = plain(5);
    opts.h0 = 0.009;
    let e = run(1e4, opts).expect_err("H0 = 0.009 is far too small for these states");
    assert!(matches!(e, EngineError::NewtonFailed { .. }), "{e}");
}
