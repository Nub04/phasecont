//! An ODE Hopf curve whose first Lyapunov coefficient is zero to rounding at some or at all
//! of its points (SPEC section 6, "`l1` along a Hopf curve").

use pc_engine::{Branch, CurveSetup, Evaluator, ModelEval, Options, build, continue_hopf_curve};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const FLAT_WARNING: &str =
    "GH is zero to rounding at every point of this curve, so no GH point can be placed on it";

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn run(src: &str, setup: &CurveSetup, bounds: (f64, f64)) -> Branch {
    let opts = Options {
        hmax: 0.05,
        max_steps: 60,
        bounds,
        ..Options::default()
    };
    let mut m = model(src);
    continue_hopf_curve(&mut *m, setup, &opts, &AtomicBool::new(false), &mut |_| {}).expect("runs")
}

/// The Bautin form in the coordinates `x`, `y + k x^2`, whose `GH` point is at `b2 = 0`.
/// `l1 = 2 b2`. A large `k` makes its terms cancel.
fn bautin(k: f64) -> Branch {
    let src = format!(
        "par b1=0, b2=-0.5, k={k:e}\nx2=y-k*x^2\nr2=x^2+x2^2\n\
         f1=b1*x-x2+b2*x*r2+x*r2^2\nx'=f1\ny'=x+b1*x2+b2*x2*r2+x2*r2^2+2*k*x*f1\ndone\n"
    );
    let setup = CurveSetup::new([0, 1], vec![0.0, -0.52, k], vec![0.0, 0.0]);
    run(&src, &setup, (-1.0, 1.0))
}

/// `alpha` of the curve is `b2`, its second free parameter.
#[test]
fn a_gh_point_among_values_that_are_zero_to_rounding_is_kept() {
    for (k, near) in [
        (10.0, 1e-8),
        (2e5, 1e-3),
        (3e5, 1e-3),
        (5e5, 1e-2),
        (1e6, 1e-1),
        (3e6, 5e-1),
    ] {
        let br = bautin(k);
        let found: Vec<_> = br.specials.iter().filter(|s| s.label == "GH").collect();
        let [gh] = found[..] else {
            panic!("k = {k:e}: {} GH, {:?}", found.len(), br.warnings);
        };
        let b2 = gh.point.alpha;
        assert!(b2.abs() < near, "k = {k:e}: b2 = {b2}");
        assert!(br.points[gh.index - 1].alpha <= b2 && b2 <= br.points[gh.index].alpha);
        assert!(br.warnings.is_empty(), "k = {k:e}: {:?}", br.warnings);
    }
}

/// A linear center in the coordinates `x`, `y - k x^2`: `l1 = 0` on the whole curve.
#[test]
fn a_curve_on_which_l1_is_zero_everywhere_has_no_gh_and_one_warning() {
    for k in [0.3, 1e3, 1e5] {
        let src = format!(
            "par b1=0, w0=1, k={k:e}\nx2=y-k*x^2\nf1=b1*x-w0*x2\nx'=f1\n\
             y'=w0*x+b1*x2+2*k*x*f1\ndone\n"
        );
        let setup = CurveSetup::new([0, 1], vec![0.0, 1.0, k], vec![0.0, 0.0]);
        let br = run(&src, &setup, (0.5, 3.0));
        assert!(br.points.len() > 10, "k = {k:e}: {}", br.points.len());
        assert!(
            br.specials.iter().all(|s| s.label != "GH"),
            "k = {k:e}: {:?}",
            br.specials.iter().map(|s| &s.label).collect::<Vec<_>>()
        );
        assert_eq!(br.warnings, [FLAT_WARNING], "k = {k:e}");
    }
}

/// At `k = 5e6` the values left of the point are zero to rounding up to the start of the curve,
/// so no sign stands on that side and no point is placed: the run says where.
#[test]
fn a_stretch_that_reaches_the_end_of_the_curve_is_said() {
    let br = bautin(5e6);
    assert!(br.specials.iter().all(|s| s.label != "GH"));
    let [warning] = &br.warnings[..] else {
        panic!("{:?}", br.warnings);
    };
    assert!(
        warning.starts_with("GH is zero to rounding between points 0 and ")
            && warning.ends_with(", so no GH point can be placed there"),
        "{warning}"
    );
}
