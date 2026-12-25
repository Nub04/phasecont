//! Models whose variables, rates or frequencies differ by many orders of magnitude, against
//! closed forms: the branch point test, a Hopf point and a cycle start (SPEC section 5,
//! "Scaled retry").

use pc_engine::{
    Branch, CycleStart, EngineError, EpSetup, Evaluator, HopfStart, ModelEval, Options, StopReason,
    build, continue_cycle, continue_ep, equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn equilibria(src: &str, params: &[f64], u0: &[f64], bounds: (f64, f64)) -> Branch {
    let mut m = model(src);
    let opts = Options {
        bounds,
        hmax: 0.05,
        max_steps: 500,
        ..Options::default()
    };
    continue_ep(
        &mut *m,
        &EpSetup::new(0, params.to_vec(), u0.to_vec()),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn labels(b: &Branch) -> Vec<&str> {
    b.specials.iter().map(|s| s.label.as_str()).collect()
}

/// `x' = mu - x`, `y' = -exp(40 mu)(y - mu)`: the Jacobian is diagonal and never singular.
#[test]
fn a_growing_rate_gives_no_branch_point() {
    let src = "par mu=0\nx'=mu-x\ny'=-exp(40*mu)*(y-mu)\ndone\n";
    let b = equilibria(src, &[0.0], &[0.0, 0.0], (-0.4, 1.5));
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert!(b.specials.is_empty(), "{:?}", b.specials);
    for p in &b.points {
        assert!((p.u[0] - p.alpha).abs() < 1e-9 && (p.u[1] - p.alpha).abs() < 1e-9);
    }
}

/// `x' = (mu - at) x - x^2`, `y' = -rate y` has one branch point on `x = y = 0`, at `at`.
#[test]
fn a_large_rate_leaves_the_branch_point_in_its_place() {
    let cases = [
        ("par mu=0\nx'=(mu-0.3)*x-x^2\ny'=-1e15*y\ndone\n", -0.5, 0.3),
        (
            "par mu=0\nx'=(mu-1.0)*x-x^2\ny'=-10^(20*mu)*y\ndone\n",
            0.0,
            1.0,
        ),
    ];
    for (src, from, at) in cases {
        let b = equilibria(src, &[from], &[0.0, 0.0], (from - 0.1, 1.2));
        assert_eq!(b.stop, StopReason::Bounds, "{src}: {:?}", b.warnings);
        assert_eq!(labels(&b), ["BP"], "{src}: {:?}", b.warnings);
        let s = &b.specials[0];
        assert!(s.extras.refined, "{src}");
        assert!((s.point.alpha - at).abs() < 1e-9, "{}", s.point.alpha);
        assert!(b.warnings.is_empty(), "{src}: {:?}", b.warnings);
    }
}

/// The Hopf normal form with `y` in units of `1/a`: `H` at `mu = 0` with `omega = 1` and
/// `l1 = -1.5 a^2 / (a^2 + 1)` for `|q| = 1`.
#[test]
fn a_hopf_point_with_variables_in_very_different_units() {
    let src = "par mu=0, a=1e8\nx'=mu*x-a*y-x^3\ny'=x/a+mu*y\ndone\n";
    let b = equilibria(src, &[-0.5, 1e8], &[0.0, 0.0], (-1.0, 1.0));
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert_eq!(labels(&b), ["H"], "{:?}", b.warnings);
    let s = &b.specials[0];
    assert!(s.extras.refined, "{:?}", b.warnings);
    assert!(s.point.alpha.abs() < 1e-10, "{}", s.point.alpha);
    assert!((s.extras.omega.unwrap() - 1.0).abs() < 1e-10);
    assert!((s.extras.coefficient.unwrap() + 1.5).abs() < 1e-8);
}

/// The same with the cycle: `x = sqrt(al) cos t`, `y = sqrt(al) sin t / a`, period `2 pi`.
#[test]
fn a_cycle_with_variables_in_very_different_units() {
    let a = 1e8;
    let mut m = model(
        "par al=0, c=-1, a=1e8\nx'=al*x-a*y+c*x*(x^2+a^2*y^2)\n\
         y'=x/a+al*y+c*y*(x^2+a^2*y^2)\ndone\n",
    );
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, -1.0, a],
        u0: vec![0.0, 0.0],
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        hmax: 0.05,
        max_steps: 30,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let b = continue_cycle(&mut *m, &start, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
    assert!(
        matches!(b.stop, StopReason::Bounds | StopReason::MaxSteps),
        "{:?} {:?}",
        b.stop,
        b.warnings
    );
    assert!(b.points.len() > 10, "{}", b.points.len());
    for p in &b.points[1..] {
        let period = p.u[p.u.len() - 1];
        assert!((period - std::f64::consts::TAU).abs() < 1e-6, "{period}");
        for xy in p.u[..p.u.len() - 1].chunks(2) {
            let r = xy[0].hypot(a * xy[1]);
            assert!((r - p.alpha.sqrt()).abs() < 1e-6, "{r} at al = {}", p.alpha);
        }
    }
}

/// `s' = -slow (s - a)`, `f' = -fast (f - a)`: the Jacobian is diagonal and the branch is
/// `s = f = a`, however far apart the two rates are.
#[test]
fn very_slow_and_very_fast_rates_do_not_stop_the_first_solve() {
    for (slow, fast) in [(1e-9, 1e9), (1e-8, 1e8), (1.0, 1e16), (1e-11, 1e8)] {
        let src = format!("par a=1\ns'=-{slow:e}*(s-a)\nf'=-{fast:e}*(f-a)\ninit s=1, f=1\ndone\n");
        for start in [1.0, 0.0] {
            let b = equilibria(&src, &[1.0], &[start, start], (0.0, 2.0));
            assert_eq!(
                b.stop,
                StopReason::Bounds,
                "{slow} {fast}: {:?}",
                b.warnings
            );
            assert!(b.specials.is_empty(), "{slow} {fast}: {:?}", b.specials);
            for p in &b.points {
                assert!(
                    (p.u[0] - p.alpha).abs() < 1e-6 && (p.u[1] - p.alpha).abs() < 1e-9,
                    "{slow} {fast}: {:?} at {}",
                    p.u,
                    p.alpha
                );
            }
        }
    }
}

/// Two equations that say the same, in units far apart: the Jacobian has rank 1 and the
/// first solve still refuses the start.
#[test]
fn a_singular_jacobian_in_units_far_apart_is_still_refused() {
    let src = "par a=1\nx'=1e-9*(x+y-a)\ny'=1e9*(x+y-a)\ndone\n";
    let mut m = model(src);
    let setup = EpSetup::new(0, vec![1.0], vec![0.0, 0.0]);
    let r = equilibrium(&mut *m, &setup, &Options::default());
    assert!(matches!(r, Err(EngineError::Singular(_))), "{r:?}");
}
