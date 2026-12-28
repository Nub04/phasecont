//! A trial of the search for a special point lies on the step between its ends, and a sign
//! change through a pole gives no point (SPEC section 5). Each test states its model and the
//! closed form of its branch.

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

/// The branch ends on the bound with no special point, and says of each of `missing` that it
/// could not be located on a step.
fn no_point_at_the_pole(b: &Branch, bound: f64, missing: &[&str]) {
    assert!(b.specials.is_empty(), "{:?}", labels(b));
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    for name in missing {
        let start = format!("could not locate {name} between points ");
        assert!(
            b.warnings.iter().any(|w| w.starts_with(&start)),
            "no warning for {name}: {:?}",
            b.warnings
        );
    }
    assert!(
        !b.warnings.iter().any(|w| w.contains("another branch")),
        "{:?}",
        b.warnings
    );
    let last = b.points.last().unwrap();
    assert!((last.alpha - bound).abs() < 1e-9, "{}", last.alpha);
}

/// The fixed points of `x(t+1) = a/(x-1) + x/2` are `a = x (x-1)/2`. The branch from a = 0.2
/// down to the bound 0 ends at the pole x = 1, where the multiplier -1/(2(x-1)) jumps from
/// minus to plus infinity. The other part of the curve has x = -4 at a = 10, where the
/// multiplier is 0.1, and lies on the same hyperplanes as the trials of the last step.
#[test]
fn a_map_branch_that_ends_at_a_pole_gets_no_far_point() {
    let mut inner = model("x(t+1)=a/(x-1)+x/2\npar a=0.2\ninit x=1.30623\ndone\n");
    let mut g = MapAsRoot::new(inner.as_mut());
    let b = branch(&mut g, 0.2, 1.3062257748, (0.0, 0.4));
    no_point_at_the_pole(&b, 0.0, &["BP", "PD"]);
    assert_eq!(b.points.len(), 15);
}

/// The same curve as equilibria of `x' = a/(x-1) - x/2`: psi_BP changes its sign through the
/// pole, on the near part, and has no zero.
#[test]
fn an_equilibrium_branch_gets_no_far_bp_beyond_a_pole() {
    let mut m = model("x'=a/(x-1)-x/2\npar a=0.2\ninit x=1.30623\ndone\n");
    let b = branch(m.as_mut(), 0.2, 1.3062257748, (-0.1, 0.4));
    no_point_at_the_pole(&b, -0.1, &["BP"]);
}

/// The equilibria of `x' = a/(x-1) - 1/2` are the line `a = (x-1)/2`, with no other part.
/// psi_BP changes its sign through the pole at a = 0 and is nowhere zero.
#[test]
fn a_pole_on_a_line_of_equilibria_is_no_branch_point() {
    let mut m = model("x'=a/(x-1)-1/2\npar a=0.2\ninit x=1.4\ndone\n");
    let b = branch(m.as_mut(), 0.2, 1.4, (-0.1, 0.4));
    no_point_at_the_pole(&b, -0.1, &["BP"]);
}

/// The fixed points of `x(t+1) = a/(x-1) + x - 1/2` are the same line. The multiplier
/// `1 - 1/(4a)` passes -1 at a = 1/8, which is a PD point, and the pole at a = 0, which is
/// none and no BP either.
#[test]
fn a_map_keeps_its_period_doubling_before_a_pole() {
    let mut inner = model("x(t+1)=a/(x-1)+x-1/2\npar a=0.2\ninit x=1.4\ndone\n");
    let mut g = MapAsRoot::new(inner.as_mut());
    let b = branch(&mut g, 0.2, 1.4, (-0.1, 0.4));
    let found: Vec<&str> = b.specials.iter().map(|s| s.label.as_str()).collect();
    assert_eq!(found, ["PD"], "{:?}", labels(&b));
    assert!((b.specials[0].point.alpha - 0.125).abs() < 1e-8);
    for name in ["BP", "PD"] {
        let start = format!("could not locate {name} between points ");
        assert!(
            b.warnings.iter().any(|w| w.starts_with(&start)),
            "{:?}",
            b.warnings
        );
    }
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

/// With a second equation `y' = -y` the sum of the two eigenvalues passes the pole too, so
/// psi_H changes its sign there without a pair that sums to zero.
#[test]
fn a_pole_gives_no_hopf_point_or_neutral_saddle() {
    let mut m = model("x'=a/(x-1)-1/2\ny'=-y\npar a=0.2\ninit x=1.4\ndone\n");
    let setup = EpSetup::new(0, vec![0.2], vec![1.4, 0.0]);
    let opts = Options {
        direction: -1.0,
        bounds: (-0.1, 0.4),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
    assert!(b.specials.is_empty(), "{:?}", labels(&b));
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
}

/// The curve of `an_equilibrium_branch_gets_no_far_bp_beyond_a_pole` with the parameter in units
/// of 1e-6: the arclength of a step is then that of the parameter alone, and the part with x
/// near 0 passes for one beside the step. No point is taken from it.
#[test]
fn a_far_point_is_refused_also_in_large_parameter_units() {
    let mut m = model("x'=(a/1000000)/(x-1)-x/2\npar a=200000\ninit x=1.30623\ndone\n");
    let setup = EpSetup::new(0, vec![2e5], vec![1.3062257748]);
    let opts = Options {
        direction: -1.0,
        bounds: (-1e5, 4e5),
        h0: 1e4,
        hmax: 2e4,
        max_steps: 3000,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert!(
        b.specials.iter().all(|s| (s.point.u[0] - 1.0).abs() < 0.05),
        "{:?}",
        labels(&b)
    );
}
