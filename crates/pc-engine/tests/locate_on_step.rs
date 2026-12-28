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

/// The number of unstable eigenvalues changes at a pole with no special point. The step has the
/// warning on the pole, and no second one that says a smaller Hmax finds a point.
#[test]
fn a_pole_is_not_also_told_as_a_missing_point() {
    for (text, u0) in [
        (
            "x'=a/(x-1)-x/2\npar a=0.2\ninit x=1.30623\ndone\n",
            vec![1.3062257748],
        ),
        // The sum of the two eigenvalues passes the pole too.
        (
            "x'=a/(x-1)-x/2\ny'=-y\npar a=0.2\ninit x=1.30623\ndone\n",
            vec![1.3062257748, 0.0],
        ),
    ] {
        let mut m = model(text);
        // The bound is above the neutral saddle of the second model at a = -0.09375.
        let b = one_run(m.as_mut(), u0, 0.2, (-0.05, 0.4), &Options::default(), -1.0);
        no_point_at_the_pole(&b, -0.05, &["BP"]);
        assert!(!says_missing(&b), "{:?}", b.warnings);
    }
}

fn one_run(
    m: &mut dyn ModelEval,
    u0: Vec<f64>,
    a: f64,
    bounds: (f64, f64),
    opts: &Options,
    direction: f64,
) -> Branch {
    let setup = EpSetup::new(0, vec![a], u0);
    let opts = Options {
        direction,
        bounds,
        ..opts.clone()
    };
    continue_ep(m, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn says_missing(b: &Branch) -> bool {
    b.warnings.iter().any(|w| w.contains("may be missing"))
}

/// A pair crosses at a = 0.5, inside a stretch where the right-hand side has no value, which
/// one long step passes. The search for the Hopf point fails there, and not at a pole.
#[test]
fn a_search_that_fails_without_a_pole_keeps_the_warning_on_a_missing_point() {
    let mut m = model(
        "x'=(a-0.5)*x-y+1e-300*sqrt((a-0.55)^2-0.01)\ny'=x+(a-0.5)*y\npar a=0.2\ninit x=0, y=0\n\
         done\n",
    );
    let opts = Options {
        h0: 0.8,
        hmax: 0.8,
        max_steps: 1,
        ..Options::default()
    };
    let b = one_run(m.as_mut(), vec![0.0, 0.0], 0.2, (0.0, 2.0), &opts, 1.0);
    assert!(
        b.warnings
            .iter()
            .any(|w| w == "could not locate H between points 0 and 1"),
        "{:?}",
        b.warnings
    );
    assert!(says_missing(&b), "{:?}", b.warnings);
}

/// One step passes the pole of x and the crossing of the pair of u and v at a = -0.005, whose
/// search finds no value of the right-hand side and fails. The pole tells nothing of the pair.
#[test]
fn a_failed_search_beside_a_pole_keeps_the_warning_on_a_missing_point() {
    let mut m = model(
        "x'=a/(x-1)-x/2\n\
         u'=(a+0.005)*u-v+1e-300*sqrt((a+0.026)^2-0.0015^2)+1e-300*sqrt((a+0.0084)^2-0.0015^2)\n\
         v'=u+(a+0.005)*v\npar a=1\ninit x=2\ndone\n",
    );
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        max_steps: 200,
        ..Options::default()
    };
    let b = one_run(
        m.as_mut(),
        vec![2.0, 0.0, 0.0],
        1.0,
        (-0.1, 2.0),
        &opts,
        -1.0,
    );
    for name in ["BP", "H"] {
        let w = format!("could not locate {name} between points 14 and 15");
        assert!(b.warnings.contains(&w), "{:?}", b.warnings);
    }
    assert!(says_missing(&b), "{:?}", b.warnings);
}

/// Two equal oscillators cross at a = -0.005 on the step that passes the pole of x. The pole
/// moves one eigenvalue and four cross, so the step is still told as missing a point.
#[test]
fn a_pole_does_not_hide_that_two_equal_pairs_cross_on_its_step() {
    let mut m = model(
        "x'=a/(x-1)-x/2\n\
         u'=(a+0.005)*u-v\nv'=u+(a+0.005)*v\ns'=(a+0.005)*s-w\nw'=s+(a+0.005)*w\n\
         par a=1\ninit x=2\ndone\n",
    );
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        max_steps: 200,
        ..Options::default()
    };
    let u0 = vec![2.0, 0.0, 0.0, 0.0, 0.0];
    let b = one_run(m.as_mut(), u0, 1.0, (-0.1, 2.0), &opts, -1.0);
    let w = "could not locate BP between points 14 and 15".to_string();
    assert!(b.warnings.contains(&w), "{:?}", b.warnings);
    assert!(says_missing(&b), "{:?}", b.warnings);
}

/// A pole of a multiplier keeps it outside the unit circle, so on a map the pole accounts for
/// nothing: of two equal multipliers that pass -1 on that step, one PD point is reported and
/// the step is told as missing one.
#[test]
fn a_pole_of_a_map_accounts_for_no_multiplier() {
    let mut inner = model(
        "x(t+1)=a/(x-1)+x/2\nu(t+1)=-(1+a+0.012)*u\nv(t+1)=-(1+a+0.012)*v\npar a=1\ninit x=2\n\
         done\n",
    );
    let mut g = MapAsRoot::new(inner.as_mut());
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        max_steps: 200,
        ..Options::default()
    };
    let b = one_run(&mut g, vec![2.0, 0.0, 0.0], 1.0, (-0.1, 2.0), &opts, -1.0);
    let w = "could not locate BP between points 14 and 15".to_string();
    assert!(b.warnings.contains(&w), "{:?}", b.warnings);
    assert!(says_missing(&b), "{:?}", b.warnings);
}
