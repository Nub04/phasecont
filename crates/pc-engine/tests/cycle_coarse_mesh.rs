//! The warning on a mesh of two collocation points that is too coarse for the orbit.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

/// Cycles of radius sqrt(mu) with the period 2 pi / 3 at every mu.
fn circles(ntst: usize) -> Branch {
    let src = "par mu=-0.3, w=3, l=-0.5\nx'=mu*x-w*y-x*(x^2+y^2)\ny'=w*x+mu*y-y*(x^2+y^2)\n\
               z'=l*z\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = HopfStart {
        free: 0,
        params: vec![0.0, 3.0, -0.5],
        u0: vec![0.0, 0.0, 0.0],
        ntst,
        ncol: 2,
    };
    let opts = Options {
        bounds: (-0.5, 1.0),
        max_steps: 60,
        hmax: 0.1,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &CycleStart::Hopf(start),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("runs")
}

fn said(b: &Branch) -> usize {
    b.warnings
        .iter()
        .filter(|w| w.contains("jumps of the second derivative"))
        .count()
}

/// The largest relative error of the period.
fn off(b: &Branch) -> f64 {
    let t = 2.0 * std::f64::consts::PI / 3.0;
    b.points
        .iter()
        .fold(0.0, |m, p| m.max((p.u[p.u.len() - 1] / t - 1.0).abs()))
}

#[test]
fn a_period_that_is_percent_wrong_is_warned_of_once() {
    let b = circles(3);
    assert!(off(&b) > 0.01, "{}", off(&b));
    assert_eq!(said(&b), 1, "{:?}", b.warnings);
}

#[test]
fn a_period_that_is_right_gets_no_warning() {
    let b = circles(20);
    assert!(off(&b) < 1e-4, "{}", off(&b));
    assert_eq!(said(&b), 0, "{:?}", b.warnings);
}
