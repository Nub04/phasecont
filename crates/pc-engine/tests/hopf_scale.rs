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

/// The Hopf normal form in (x - c)/s and (y - c)/s: the equilibrium is at (c, c) and the
/// cycles are circles of radius s sqrt(-mu/k). The size of the states, c, says nothing
/// about the size of the cycles when c is far above s. `extra` adds a slow third state.
fn shifted(c: f64, s: f64, k: f64, extra: bool) -> Result<Branch, EngineError> {
    let slow = if extra { "z'=-0.01*(z-c)\n" } else { "" };
    let src = format!(
        "par mu=0, c={c:e}, s={s:e}, k={k:e}\nU=(x-c)/s\nV=(y-c)/s\n\
         x'=s*(mu*U-V+k*U*(U^2+V^2))\ny'=s*(U+mu*V+k*V*(U^2+V^2))\n{slow}done\n"
    );
    let mut map = SourceMap::new();
    let top = map.add("nf.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let n = if extra { 3 } else { 2 };
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, c, s, k],
        u0: vec![c; n],
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        bounds: (-1.0, 1.0),
        max_steps: 5,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

/// An orbit far from the Hopf point is not taken as the first cycle of the branch: the
/// multipliers of a cycle next to it are near those of the equilibrium.
#[test]
fn a_far_orbit_is_not_taken_as_the_first_cycle() {
    for (c, s, k, extra) in [
        (1e6, 1e4, -1.0, false),
        (1e9, 1e3, 1.0, false),
        (1e9, 1e5, -1.0, false),
        (1e6, 1e4, -1.0, true),
    ] {
        let what = format!("c = {c:e}, s = {s:e}, k = {k}, extra = {extra}");
        match shifted(c, s, k, extra) {
            Err(EngineError::NewtonFailed { .. } | EngineError::Singular(_)) => {}
            Err(e) => panic!("{what}: {e}"),
            Ok(b) => panic!(
                "{what}: {} points from mu = {}",
                b.points.len(),
                b.points[0].alpha
            ),
        }
    }
}

/// Where the cycles are of the size of the states the second try still starts, also beside
/// a slow state.
#[test]
fn a_near_orbit_of_the_size_of_the_states_is_taken() {
    for extra in [false, true] {
        let s = if extra { 1e6 } else { 1e4 };
        let b = shifted(s, s, -1.0, extra).unwrap_or_else(|e| panic!("{extra}: {e}"));
        let mu = b.points[0].alpha;
        assert!(mu > 0.0 && mu < 1e-2, "{extra}: mu = {mu}");
        assert!(
            b.warnings.iter().any(|w| w.contains("first amplitude")),
            "{extra}: {:?}",
            b.warnings
        );
    }
}

/// The same beside a mixed pair of states with the rates 6 and -0.01: the multiplier
/// exp(6 T) = 2.4e16 is more than the monodromy matrix can hold beside exp(-0.01 T), so
/// the count needs the values from the intervals.
#[test]
fn a_near_orbit_is_taken_beside_a_multiplier_that_fills_the_matrix() {
    let src = "par mu=0, c=1e4, s=1e4\nU=(x-c)/s\nV=(y-c)/s\n\
               x'=s*(mu*U-V-U*(U^2+V^2))\ny'=s*(U+mu*V-V*(U^2+V^2))\n\
               z'=2.995*(z-c)+3.005*(w-c)\nw'=3.005*(z-c)+2.995*(w-c)\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("nf.ode", src.to_string());
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, 1e4, 1e4],
        u0: vec![1e4; 4],
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        bounds: (-1.0, 1.0),
        max_steps: 5,
        ..Options::default()
    };
    let b = continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap_or_else(|e| panic!("{e}"));
    let first = &b.points[0];
    assert!(
        first.alpha > 0.0 && first.alpha < 1e-2,
        "mu = {}",
        first.alpha
    );
    assert!(
        first
            .eigenvalues
            .iter()
            .any(|m| (m.0 - pc_ir::hostmath::exp(-0.01 * std::f64::consts::TAU)).hypot(m.1) < 1e-6),
        "{:?}",
        first.eigenvalues
    );
}
