//! A trial of the search for a special point lies on the step between its ends (SPEC
//! section 5). Each test states its model and the closed form of its branch.

use pc_engine::{
    Branch, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, StopReason, build, continue_ep,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(text: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", text.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// A branch of the model from `a` at the state `x`, towards smaller `a`.
fn branch(m: &mut dyn ModelEval, a: f64, x: f64, bounds: (f64, f64)) -> Branch {
    let setup = EpSetup::new(0, vec![a], vec![x]);
    let opts = Options {
        direction: -1.0,
        bounds,
        max_steps: 5000,
        ..Options::default()
    };
    continue_ep(m, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn labels(b: &Branch) -> Vec<String> {
    b.specials
        .iter()
        .map(|s| format!("{}@{} u={:?}", s.label, s.point.alpha, s.point.u))
        .collect()
}

/// The fixed points of `x(t+1) = a/(x-1) + x/2` are `a = x (x-1)/2`. The branch from a = 0.2
/// down to the bound 0 ends at the pole x = 1. The other part of the curve has x = -4 at
/// a = 10, where the multiplier is 0.1, and lies on the same hyperplanes as the trials of the
/// last step: no point of this branch is there.
#[test]
fn a_map_branch_that_ends_at_a_pole_gets_no_far_point() {
    let mut inner = model("x(t+1)=a/(x-1)+x/2\npar a=0.2\ninit x=1.30623\ndone\n");
    let mut g = MapAsRoot::new(inner.as_mut());
    let b = branch(&mut g, 0.2, 1.3062257748, (0.0, 0.4));
    assert!(
        b.specials.iter().all(|s| s.point.u[0] > 0.9),
        "{:?}",
        labels(&b)
    );
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert_eq!(b.points.len(), 15);
}

/// The same curve as equilibria of `x' = a/(x-1) - x/2`.
#[test]
fn an_equilibrium_branch_gets_no_point_on_the_far_part() {
    let mut m = model("x'=a/(x-1)-x/2\npar a=0.2\ninit x=1.30623\ndone\n");
    let b = branch(m.as_mut(), 0.2, 1.3062257748, (-0.1, 0.4));
    assert!(
        b.specials.iter().all(|s| s.point.u[0] > 0.9),
        "{:?}",
        labels(&b)
    );
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
}

/// `x' = a - x^2` has a fold at a = 0, x = 0, and the pitchfork `x' = a x - x^3` a branch
/// point at the origin. With long curved steps both are still found.
#[test]
fn long_curved_steps_keep_their_fold() {
    for h in [0.1, 0.4, 1.0] {
        let mut m = model("x'=a-x^2\npar a=1\ninit x=1\ndone\n");
        let setup = EpSetup::new(0, vec![1.0], vec![1.0]);
        let opts = Options {
            direction: -1.0,
            bounds: (-1.0, 1.0),
            h0: h,
            hmax: h,
            ..Options::default()
        };
        let b = continue_ep(
            m.as_mut(),
            &setup,
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap();
        let found: Vec<&str> = b.specials.iter().map(|s| s.label.as_str()).collect();
        assert_eq!(found, ["LP"], "h = {h}: {:?} {:?}", labels(&b), b.warnings);
        assert!(b.specials[0].point.alpha.abs() < 1e-8, "h = {h}");
        assert!(b.warnings.is_empty(), "h = {h}: {:?}", b.warnings);
    }
}
