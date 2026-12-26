//! What the first orbit off a Hopf point leaves out (SPEC section 7): it has the absolute
//! amplitude H0, which is large for a model in small units.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, Options, StopReason, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The cycle branch of `src` from the Hopf point `u0` at `params`, in its first parameter.
fn run(src: &str, params: &[f64], u0: &[f64], h0: f64, bounds: (f64, f64)) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: params.to_vec(),
        u0: u0.to_vec(),
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        h0,
        bounds,
        max_steps: 120,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("the start is found")
}

/// Cycles of radius r with al = -(r/s)^2 + (r/s)^4: they turn at al = -1/4.
fn turning(s: f64, h0: f64, bounds: (f64, f64)) -> Branch {
    let q = format!("((x^2+y^2)/{s:e}^2)");
    let src = format!(
        "par al=0\nx'=al*x-1.3*y+x*{q}-x*{q}^2\ny'=1.3*x+al*y+y*{q}-y*{q}^2\ninit x=0, y=0\ndone\n"
    );
    run(&src, &[0.0], &[0.0, 0.0], h0, bounds)
}

/// Cycles of radius r with al = 0.7 (r/s)^2.
fn square(s: f64, h0: f64, bounds: (f64, f64)) -> Branch {
    let q = format!("((x^2+y^2)/{s:e}^2)");
    let src = format!(
        "par al=0\nx'=al*x-1.3*y-0.7*x*{q}\ny'=1.3*x+al*y-0.7*y*{q}\ninit x=0, y=0\ndone\n"
    );
    run(&src, &[0.0], &[0.0, 0.0], h0, bounds)
}

/// The warnings about the first orbit.
fn about_h0(b: &Branch) -> Vec<&String> {
    b.warnings
        .iter()
        .filter(|w| w.contains("give a smaller H0"))
        .collect()
}

/// The H0 that the only such warning names.
fn advised(b: &Branch) -> f64 {
    let w = about_h0(b);
    assert_eq!(w.len(), 1, "{:?}", b.warnings);
    let (_, value) = w[0].rsplit_once("such as ").expect("names a value");
    value.parse().expect("a number")
}

fn folds(b: &Branch) -> Vec<f64> {
    b.specials
        .iter()
        .filter(|s| s.label == "LPC")
        .map(|s| s.point.alpha)
        .collect()
}

#[test]
fn a_fold_before_the_first_cycle_is_named_and_the_advice_finds_it() {
    let bounds = (-0.6, 0.3);
    let b = turning(0.01, 0.01, bounds);
    assert!(folds(&b).is_empty(), "{:?}", folds(&b));
    let h0 = advised(&b);
    let w = about_h0(&b)[0];
    assert!(w.contains("the branch turns between the Hopf point and the first cycle"));
    assert!(w.contains("H0 = 1e-2"), "{w}");
    assert!((1e-4..7e-3).contains(&h0), "{h0}");

    let b = turning(0.01, h0, bounds);
    assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
    let f = folds(&b);
    assert_eq!(f.len(), 1, "{f:?}");
    assert!((f[0] + 0.25).abs() < 1e-6, "{f:?}");
}

#[test]
fn a_first_cycle_outside_the_bounds_says_so_and_the_advice_stays_inside() {
    let bounds = (-0.5, 0.5);
    let b = square(0.001, 0.01, bounds);
    assert_eq!((b.points.len(), &b.stop), (1, &StopReason::Bounds));
    let h0 = advised(&b);
    let w = about_h0(&b)[0];
    assert!(
        w.contains("outside Bounds, although the Hopf point lies inside"),
        "{w}"
    );

    let b = square(0.001, h0, bounds);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
    assert!(b.points.len() > 2, "{}", b.points.len());
}

/// Past the fold and outside the bounds at once: one warning, and its H0 cures both.
#[test]
fn both_reasons_give_one_warning() {
    let bounds = (-0.6, 0.3);
    let b = turning(0.005, 0.01, bounds);
    assert_eq!(b.points.len(), 1);
    let h0 = advised(&b);
    let b = turning(0.005, h0, bounds);
    assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
    assert_eq!(folds(&b).len(), 1);
}

#[test]
fn a_first_cycle_that_hides_nothing_gives_no_such_warning() {
    // States of size 1, the fold a little after the first cycle, and a branch of its own
    // units throughout.
    for b in [
        turning(1.0, 0.01, (-0.6, 0.3)),
        turning(0.02, 0.01, (-0.6, 0.3)),
        square(1.0, 0.01, (-0.5, 0.5)),
        square(0.02, 0.01, (-0.5, 0.5)),
    ] {
        assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
    }
    let b = turning(0.02, 0.01, (-0.6, 0.3));
    assert_eq!(folds(&b).len(), 1);
}

/// All cycles of the van der Pol oscillator near its Hopf point lie at mu = 0 to rounding,
/// so there is no law to hold them against.
#[test]
fn a_vertical_branch_is_no_turn() {
    let src = "par mu=0\nx'=y\ny'=mu*(1-x^2)*y-x\ninit x=0, y=0\ndone\n";
    let b = run(src, &[0.0], &[0.0, 0.0], 0.01, (-1.0, 1.0));
    assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
}

/// A Hopf point on a bound: the branch leaves at once whatever H0 is.
#[test]
fn a_hopf_point_on_a_bound_gets_no_advice() {
    let b = square(0.001, 0.01, (-0.5, 0.0));
    assert_eq!(b.points.len(), 1);
    assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
}

/// The Hopf value that an equilibrium run finds is the bound only to rounding: the branch
/// still leaves at once whatever H0 is.
#[test]
fn a_hopf_point_on_a_bound_to_rounding_gets_no_advice() {
    let q = "((x^2+y^2)/1e-3^2)";
    let src = format!(
        "par al=0\nx'=al*x-1.3*y-0.7*x*{q}\ny'=1.3*x+al*y-0.7*y*{q}\ninit x=0, y=0\ndone\n"
    );
    let b = run(&src, &[-1e-17], &[0.0, 0.0], 0.01, (-0.5, 0.0));
    assert_eq!(b.points.len(), 1);
    assert!(about_h0(&b).is_empty(), "{:?}", b.warnings);
}

/// Cycles of radius r with al = -(2 q - 1.5 q^2 + q^3 / 3), q = (r/a)^2: they turn at r = a
/// and at r = sqrt(2) a, a factor 4^(1/4) apart in amplitude.
fn turning_twice(a: f64, h0: f64) -> Branch {
    let q = format!("((x^2+y^2)/{a:e}^2)");
    let f = format!("(2*{q}-1.5*{q}^2+{q}^3/3)");
    let src = format!("par al=0\nx'=al*x-1.3*y+x*{f}\ny'=1.3*x+al*y+y*{f}\ninit x=0, y=0\ndone\n");
    run(&src, &[0.0], &[0.0, 0.0], h0, (-100.0, 100.0))
}

/// Both folds lie below the first cycle. Orbits of half the amplitude each time step over the
/// stretch between them, where alone the slope has the other sign.
#[test]
fn two_folds_before_the_first_cycle_are_named() {
    for a in [5e-3, 7e-3] {
        let b = turning_twice(a, 0.01);
        assert!(folds(&b).is_empty(), "{a}: {:?}", folds(&b));
        let h0 = advised(&b);
        let w = about_h0(&b)[0];
        assert!(
            w.contains("the branch turns between the Hopf point"),
            "{a}: {w}"
        );
        assert_eq!(folds(&turning_twice(a, h0)).len(), 2, "{a}: H0 = {h0}");
    }
}
