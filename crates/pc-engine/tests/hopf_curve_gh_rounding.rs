//! An ODE Hopf curve whose first Lyapunov coefficient is zero to rounding at some or at all
//! of its points (SPEC section 6, "`l1` along a Hopf curve").

use pc_engine::{Branch, CurveSetup, Evaluator, ModelEval, Options, build, continue_hopf_curve};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const FLAT_WARNING: &str = "the first Lyapunov coefficient cannot be told from rounding at any \
     point of this curve, so no GH point can be placed on it; where it should not be zero, write the \
     model in coordinates in which its terms are smaller";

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
/// so no sign stands on that side: the point where the computed sign changes is placed, and
/// the run says that it can be rounding noise.
#[test]
fn a_stretch_that_reaches_the_end_of_the_curve_is_placed_and_said() {
    let br = bautin(5e6);
    let found: Vec<_> = br.specials.iter().filter(|s| s.label == "GH").collect();
    let [gh] = found[..] else {
        panic!("{} GH, {:?}", found.len(), br.warnings);
    };
    assert!(gh.point.alpha.abs() < 1e-6, "b2 = {}", gh.point.alpha);
    let [warning] = &br.warnings[..] else {
        panic!("{:?}", br.warnings);
    };
    assert!(
        warning.starts_with(
            "the first Lyapunov coefficient cannot be told from rounding between points 0 and "
        ) && warning.ends_with("can be rounding noise"),
        "{warning}"
    );
}

/// `l1 = 2 (b2^2 - e^2)` or `2 b2 (b2^2 - e^2)` in the coordinates of `bautin`: two or three
/// `GH` points close together, all inside one stretch of values that are zero to rounding.
/// Returns `b2` at the `GH` points.
fn several(three: bool, e: f64, k: f64, hmax: f64) -> (Vec<f64>, Branch) {
    let l = if three {
        format!("(b2*(b2^2-({e})^2))")
    } else {
        format!("(b2^2-({e})^2)")
    };
    let src = format!(
        "par b1=0, b2=-0.53, k={k:e}\nq=y-k*x^2\nr2=x^2+q^2\n\
         f1=b1*x-q+{l}*x*r2+x*r2^2\nx'=f1\ny'=x+b1*q+{l}*q*r2+q*r2^2+2*k*x*f1\ndone\n"
    );
    let setup = CurveSetup::new([0, 1], vec![0.0, -0.53, k], vec![0.0, 0.0]);
    let opts = Options {
        hmax,
        max_steps: (1.06 / hmax) as usize + 8,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    let mut m = model(&src);
    let br = continue_hopf_curve(&mut *m, &setup, &opts, &AtomicBool::new(false), &mut |_| {})
        .expect("runs");
    let at = br
        .specials
        .iter()
        .filter(|s| s.label == "GH")
        .map(|s| s.point.alpha)
        .collect();
    (at, br)
}

/// Every sign change of the computed `l1` is a `GH` point, as long as the curve has values
/// that are not zero to rounding: two or three points that share a stretch are all placed,
/// and the run says that they can be rounding noise.
#[test]
fn gh_points_that_share_a_stretch_of_small_values_are_all_placed() {
    for (three, e, k, hmax) in [
        (false, 0.02, 3e5, 0.011),
        (false, 0.02, 1e6, 0.05),
        (false, 0.1, 1e6, 0.011),
        (false, 0.2, 2e6, 0.05),
        (true, 0.1, 3e5, 0.05),
        (true, 0.1, 1e6, 0.011),
        (true, 0.2, 2e6, 0.05),
    ] {
        let (found, br) = several(three, e, k, hmax);
        let want: &[f64] = if three { &[-e, 0.0, e] } else { &[-e, e] };
        let at = format!("three = {three}, e = {e}, k = {k:e}, hmax = {hmax}");
        assert_eq!(
            found.len(),
            want.len(),
            "{at}: {found:?}, {:?}",
            br.warnings
        );
        for (f, w) in found.iter().zip(want) {
            assert!((f - w).abs() < 1e-3, "{at}: {found:?}");
        }
        let [warning] = &br.warnings[..] else {
            panic!("{at}: {:?}", br.warnings);
        };
        assert!(
            warning.starts_with(
                "the first Lyapunov coefficient cannot be told from rounding between points "
            ) && warning.ends_with("can be rounding noise"),
            "{at}: {warning}"
        );
    }
}

/// A zero-Hopf point inside the stretch of small values explains a change of sign over its
/// own step only: the `GH` point elsewhere in the stretch is still placed.
#[test]
fn a_gh_point_in_a_stretch_with_a_zero_hopf_point_is_kept() {
    for (k, e) in [(3e6, 0.2), (4e6, 0.2), (4e6, -0.2)] {
        let src = format!(
            "par b1=0, b2=-0.5, k={k:e}\nx2=y-k*x^2\nr2=x^2+x2^2\n\
             f1=b1*x-x2+b2*x*r2+x*r2^2\nx'=f1\ny'=x+b1*x2+b2*x2*r2+x2*r2^2+2*k*x*f1\n\
             z'=(b2-({e}))*z\ndone\n"
        );
        let setup = CurveSetup::new([0, 1], vec![0.0, -0.52, k], vec![0.0, 0.0, 0.0]);
        let br = run(&src, &setup, (-1.0, 1.0));
        let labels: Vec<&str> = br.specials.iter().map(|s| s.label.as_str()).collect();
        let at = format!("k = {k:e}, e = {e}: {labels:?}, {:?}", br.warnings);
        assert!(labels.contains(&"ZH"), "{at}");
        let gh: Vec<f64> = br
            .specials
            .iter()
            .filter(|s| s.label == "GH")
            .map(|s| s.point.alpha)
            .collect();
        assert_eq!(gh.len(), 1, "{at}");
        assert!(gh[0].abs() < 1e-2, "{at}: b2 = {}", gh[0]);
    }
}

/// At `k = 1e7` the bound of what is rounding is about 6, and `l1 = 2 b2` runs from -1 to 2
/// below it: the warning says what the run cannot tell, not that `l1` is zero.
#[test]
fn a_large_l1_below_the_rounding_bound_is_not_called_zero() {
    let br = bautin(1e7);
    let l1 = br.points.iter().map(|p| p.codim2[0]);
    let (low, high) = l1.fold((0.0_f64, 0.0_f64), |(low, high), l| {
        (low.min(l), high.max(l))
    });
    assert!(low < -0.5 && high > 1.5, "l1 from {low} to {high}");
    assert!(br.specials.iter().all(|s| s.label != "GH"));
    let [warning] = &br.warnings[..] else {
        panic!("{:?}", br.warnings);
    };
    assert!(!warning.contains("is zero"), "{warning}");
    assert!(
        warning.contains("cannot be told from rounding"),
        "{warning}"
    );
    assert!(warning.contains("terms are smaller"), "{warning}");
}
