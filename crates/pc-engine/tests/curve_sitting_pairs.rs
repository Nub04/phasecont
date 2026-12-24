//! A pair of real eigenvalues +l, -l that an independent part of a model keeps for every
//! parameter value hides neither the zero-Hopf points of an LP curve nor the double-Hopf
//! points of a Hopf curve. Every expected point is a closed form of the model.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    Branch, CurveSetup, Evaluator, ModelEval, Options, SpecialPoint, build, continue_hopf_curve,
    continue_lp_curve,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The curve of kind `hopf` through the origin from `(0, -0.2 s)`, for `b2` up to `0.3 s`.
fn curve(src: &str, hopf: bool, s: f64) -> Branch {
    let mut m = model(src);
    let n = m.n();
    let setup = CurveSetup::new([0, 1], vec![0.0, -0.2 * s], vec![0.0; n]);
    let opts = Options {
        bounds: (-0.3 * s, 0.3 * s),
        h0: 0.01 * s,
        hmin: 1e-8 * s,
        hmax: 0.02 * s,
        ..Options::default()
    };
    let run = if hopf {
        continue_hopf_curve
    } else {
        continue_lp_curve
    };
    run(&mut *m, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn with_label<'a>(b: &'a Branch, label: &str) -> Vec<&'a SpecialPoint> {
    b.specials.iter().filter(|s| s.label == label).collect()
}

/// A fold in x beside a focus whose real part is `b2 + x`: on the LP curve x = 0, b1 = 0,
/// and the zero-Hopf point is at b2 = 0. `extra` are further equations.
fn zero_hopf(extra: &str) -> String {
    format!(
        "par b1=0, b2=-0.2\n\
         x'=b1+x^2+y^2+z^2\n\
         y'=(b2+x)*y-2*z\n\
         z'=2*y+(b2+x)*z\n\
         {extra}\
         done\n"
    )
}

/// Two oscillators of frequencies 1 and 1.7: the Hopf curve of the first is b1 = 0, with the
/// double-Hopf point at b2 = 0.
fn double_hopf(extra: &str) -> String {
    format!(
        "par b1=0, b2=-0.2\n\
         x'=b1*x-y-x*(x^2+y^2)\n\
         y'=x+b1*y-y*(x^2+y^2)\n\
         u'=b2*u-1.7*v-u*(u^2+v^2)\n\
         v'=1.7*u+b2*v-v*(u^2+v^2)\n\
         {extra}\
         done\n"
    )
}

/// The names and values of the numbers of a ZH or HH point. The larger frequency is 2 at
/// the zero-Hopf model and 1.7 at the double-Hopf model, whose second frequency is 1.
fn numbers(p: &SpecialPoint) -> Vec<(String, f64)> {
    let e = &p.extras;
    let omega = e.omega.expect("a frequency");
    let larger = if p.label == "HH" { 1.7 } else { 2.0 };
    assert!((omega - larger).abs() <= 1e-8, "{} omega {omega}", p.label);
    if p.label == "HH" {
        let second = e.values.iter().find(|v| v.0 == "omega2").expect("omega2").1;
        assert!((second - 1.0).abs() <= 1e-8, "omega2 {second}");
    }
    let mut v = vec![("first".to_string(), e.coefficient.expect("a coefficient"))];
    v.extend(e.coefficient2.map(|c| ("second".to_string(), c)));
    v.extend(e.values.iter().cloned());
    v
}

/// The one point with `label` of the curve of `with` is at b1 = b2 = 0 and has the
/// numbers of the same curve of `without`.
fn same_point(without: &str, with: &str, hopf: bool, label: &str) {
    let (a, b) = (curve(without, hopf, 1.0), curve(with, hopf, 1.0));
    let (a, b) = (with_label(&a, label), with_label(&b, label));
    assert_eq!((a.len(), b.len()), (1, 1), "{label}: {with}");
    let (a, b) = (a[0], b[0]);
    // Point.u ends with b1 and kappa, Point.alpha is b2.
    let n = b.point.u.len();
    assert!(
        b.point.u[n - 2].abs() <= 1e-8 && b.point.alpha.abs() <= 1e-8,
        "{label} at {} {}",
        b.point.u[n - 2],
        b.point.alpha
    );
    let (va, vb) = (numbers(a), numbers(b));
    assert_eq!(va.len(), vb.len(), "{label}: {with}");
    for ((na, x), (nb, y)) in va.iter().zip(&vb) {
        assert_eq!(na, nb, "{label}: {with}");
        assert!(
            (x - y).abs() <= 1e-6 * x.abs().max(1.0),
            "{na}: {x} {y}: {with}"
        );
    }
}

#[test]
fn a_zero_hopf_point_is_found_beside_a_sitting_saddle() {
    let none = zero_hopf("");
    for extra in [
        "w'=w\nv'=-v\n",
        "w'=1e6*w\nv'=-1e6*v\n",
        "w'=1e-6*w\nv'=-1e-6*v\n",
    ] {
        same_point(&none, &zero_hopf(extra), false, "ZH");
    }
}

#[test]
fn a_double_hopf_point_is_found_beside_a_sitting_saddle() {
    let none = double_hopf("");
    for extra in [
        "p'=p\nq'=-q\n",
        "p'=1e6*p\nq'=-1e6*q\n",
        "p'=1e-6*p\nq'=-1e-6*q\n",
    ] {
        same_point(&none, &double_hopf(extra), true, "HH");
    }
}

// The pair 1 + b2, -1 sums to zero at b2 = 0 only: a neutral saddle on the LP curve, which
// is no zero-Hopf point, with and without a second pair that sums to zero everywhere.
#[test]
fn a_neutral_saddle_beside_a_sitting_saddle_is_no_zero_hopf_point() {
    let src = |extra: &str| {
        format!(
            "par b1=0, b2=-0.2\n\
             x'=b1+x^2\n\
             y'=(1+b2)*y\n\
             z'=-z\n\
             {extra}\
             done\n"
        )
    };
    for extra in ["", "w'=3*w\nv'=-3*v\n"] {
        let br = curve(&src(extra), false, 1.0);
        assert!(
            with_label(&br, "ZH").is_empty(),
            "{extra:?}: {:?}",
            br.specials
        );
        assert!(br.points.len() > 10, "{:?}", br.stop);
    }
}

// The same zero-Hopf model with the parameters and the states in other units.
#[test]
fn the_zero_hopf_point_does_not_depend_on_the_unit_of_the_second_parameter() {
    for s in [1e-6, 1e6] {
        let src = format!(
            "par b1=0, b2=-0.2\n\
             x'=b1+x^2+y^2+z^2\n\
             y'=(b2/{s:?}+x)*y-2*z\n\
             z'=2*y+(b2/{s:?}+x)*z\n\
             w'=w\nv'=-v\n\
             done\n"
        );
        let mut m = model(&src);
        let setup = CurveSetup::new([0, 1], vec![0.0, -0.2 * s], vec![0.0; 5]);
        let opts = Options {
            bounds: (-0.3 * s, 0.3 * s),
            h0: 0.01 * s,
            hmin: 1e-8 * s,
            hmax: 0.02 * s,
            tol_x: 1e-10 * s.min(1.0),
            ..Options::default()
        };
        let br = continue_lp_curve(&mut *m, &setup, &opts, &AtomicBool::new(false), &mut |_| {})
            .unwrap();
        let zh = with_label(&br, "ZH");
        assert_eq!(zh.len(), 1, "s = {s}: {:?} {:?}", br.specials, br.warnings);
        assert!(zh[0].point.alpha.abs() <= 1e-8 * s, "{}", zh[0].point.alpha);
    }
}

// The same on a Hopf curve: the neutral saddle at b2 = 0 is no double-Hopf point.
#[test]
fn a_neutral_saddle_beside_a_sitting_saddle_is_no_double_hopf_point() {
    for extra in ["", "w'=3*w\nv'=-3*v\n"] {
        let src = format!(
            "par b1=0, b2=-0.2\n\
             x'=b1*x-y-x*(x^2+y^2)\n\
             y'=x+b1*y-y*(x^2+y^2)\n\
             p'=(1+b2)*p\n\
             q'=-q\n\
             {extra}\
             done\n"
        );
        let br = curve(&src, true, 1.0);
        assert!(
            with_label(&br, "HH").is_empty(),
            "{extra:?}: {:?}",
            br.specials
        );
        assert!(br.points.len() > 10, "{:?}", br.stop);
    }
}
