//! Normal-form coefficients, the Hopf curve and its start when the states or the unit of time
//! differ widely in size (SPEC sections 8f to 8j).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeHopfBranch, DdeHopfSetup, DdeModel, EngineError, Evaluator, Options, StopReason, build_dde,
    dde_continue_hopf, dde_continue_hopf_with_lyapunov, dde_hopf_hopf, dde_kernel_in_doubt,
    dde_lyapunov, dde_zero_hopf,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::{FRAC_PI_2, PI};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// Wright's equation with a cubic term, and `y` driven by `x` with the factor `k`.
fn wright(k: f64) -> String {
    format!("par a=1.5707963267948966, b=0\nx'=-a*delay(x,1)*(1+x)+b*x^3\ny'=-y+{k}*x\ndone\n")
}

const L1_WRIGHT: f64 = -0.214_130_922_441_773_92;

/// `l1` of the coupled model at `|q| = 1`: `q = (1, k/(1 + i pi/2)) / |...|`, and `c1` goes
/// with the square of the first component.
fn l1_coupled(k: f64) -> f64 {
    let c = 1.0 + PI * PI / 4.0;
    L1_WRIGHT * c / (c + k * k)
}

#[test]
fn l1_follows_the_units_of_a_state_that_is_only_driven() {
    let w = FRAC_PI_2;
    for k in [1.0, 1e3, 1e4, 2e4, 1e5, 1e7, 1e9] {
        let l = dde_lyapunov(&mut model(&wright(k)), &[0.0, 0.0], &[w, 0.0], w)
            .unwrap_or_else(|e| panic!("k {k:e}: {e}"));
        let want = l1_coupled(k);
        assert!(
            (l.l1 - want).abs() <= 1e-9 * want.abs(),
            "k {k:e}: l1 {} not {want}",
            l.l1
        );
    }
}

#[test]
fn a_wrong_frequency_stays_refused_with_a_large_coupling() {
    for k in [0.0, 1.0, 100.0, 1000.0, 1e5] {
        for w in [1.0, 3.0, 7.0] {
            let r = dde_lyapunov(&mut model(&wright(k)), &[0.0, 0.0], &[FRAC_PI_2, 0.0], w);
            assert!(
                matches!(&r, Err(EngineError::BadProblem(m)) if m.contains("not a Hopf frequency")),
                "k {k:e} omega {w}: {r:?}"
            );
            let z = dde_zero_hopf(&mut model(&wright(k)), &[0.0, 0.0], &[FRAC_PI_2, 0.0], w);
            assert!(z.is_err(), "k {k:e} omega {w}: {z:?}");
        }
        // The right frequency has no zero root.
        let z = dde_zero_hopf(
            &mut model(&wright(k)),
            &[0.0, 0.0],
            &[FRAC_PI_2, 0.0],
            FRAC_PI_2,
        );
        assert!(
            matches!(&z, Err(EngineError::BadProblem(m)) if m.contains("no zero root")),
            "k {k:e}: {z:?}"
        );
    }
}

/// The zero-Hopf model `x' = -(a + y) x - x(t - 1)`, `y' = a - y^2`, with quadratic and
/// cubic terms, and with `y` measured in a unit `1/s`.
fn zero_hopf_model(s: f64) -> String {
    format!(
        "par a=0\nx'=-(a+y/{s})*x-delay(x,{FRAC_PI_2})+0.3*delay(x,{FRAC_PI_2})^2+0.2*x^3+\
         0.5*delay(x,{FRAC_PI_2})*y/{s}\ny'={s}*(a-(y/{s})^2+0.7*x^2+0.4*(y/{s})*x+0.1*(y/{s})^3)+\
         0.6*{s}*delay(x,{FRAC_PI_2})\ndone\n"
    )
}

#[test]
fn zero_hopf_numbers_do_not_depend_on_the_unit_of_a_state() {
    let at = |s: f64| dde_zero_hopf(&mut model(&zero_hopf_model(s)), &[0.0, 0.0], &[0.0], 1.0);
    let base = at(1.0).expect("unit 1");
    for s in [1e3, 1e4, 1e6, 1e9, 1e-6] {
        let z = at(s).unwrap_or_else(|e| panic!("unit {s:e}: {e}"));
        assert_eq!(z.s, base.s, "unit {s:e}");
        // theta = Re g110 / Re g200 does not change with the scale of q0.
        let (a, b) = (z.theta.unwrap(), base.theta.unwrap());
        assert!((a - b).abs() <= 1e-7 * b.abs(), "unit {s:e}: theta {a} {b}");
    }
}

/// Two delayed oscillators with the frequencies 2.3 and 1 at the origin, `u` measured in a
/// unit `1/s`.
fn hopf_hopf_model(s: f64) -> String {
    let (w1, w2) = (2.3, 1.0);
    format!(
        "par c=0\nx'=-{w1}*y+0.3*x^2+0.2*x*(u/{s})-x^3\ny'={w1}*x+0.4*(u/{s})^2+0.5*delay(x,1)^2-\
         0.5*x^2\nu'={s}*(-{w2}*v+0.3*x*v+0.7*(u/{s})^2-(u/{s})^3+c*delay(x,1))\n\
         v'={w2}*(u/{s})+0.2*x*(u/{s})+0.3*delay(u,1)/{s}*v\ndone\n"
    )
}

#[test]
fn hopf_hopf_numbers_do_not_depend_on_the_unit_of_a_state() {
    // c couples x into u, so the matrices are not block diagonal.
    let at = |s: f64| dde_hopf_hopf(&mut model(&hopf_hopf_model(s)), &[0.0; 4], &[0.8], 2.3, 1.0);
    let base = at(1.0).expect("unit 1");
    for s in [1e4, 1e6, 1e9] {
        let h = at(s).unwrap_or_else(|e| panic!("unit {s:e}: {e}"));
        assert_eq!((h.sign, h.case), (base.sign, base.case), "unit {s:e}");
    }
}

fn curve(
    src: &str,
    free: [usize; 2],
    params: &[f64],
    x0: &[f64],
    omega: f64,
    opts: &Options,
    l1: bool,
) -> DdeHopfBranch {
    let setup = DdeHopfSetup {
        free,
        params: params.to_vec(),
        x0: x0.to_vec(),
        omega,
    };
    let go = if l1 {
        dde_continue_hopf_with_lyapunov
    } else {
        dde_continue_hopf
    };
    go(&mut model(src), &setup, opts, &AtomicBool::new(false))
        .unwrap_or_else(|e| panic!("curve: {e}"))
}

fn opts(hmax: f64, bounds: (f64, f64)) -> Options {
    Options {
        hmax,
        bounds,
        max_steps: 1500,
        ..Options::default()
    }
}

#[test]
fn a_hopf_curve_finds_gh_with_a_large_coupling() {
    // GH is at b = 0.3887604649348081 for every k.
    for k in [1.0, 1e5] {
        let b = curve(
            &wright(k),
            [0, 1],
            &[1.57, 0.0],
            &[0.001, 0.001 * k],
            1.57,
            &opts(0.05, (-1.0, 1.0)),
            true,
        );
        let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
        assert_eq!(labels, ["GH"], "k {k:e}: {:?}", b.warnings);
        assert!((b.specials[0].alpha[1] - 0.388_760_464_934_808_1).abs() < 1e-6);
        assert!(b.points.iter().all(|p| p.l1.is_some()), "k {k:e}");
        assert!(b.warnings.is_empty(), "k {k:e}: {:?}", b.warnings);
    }
}

#[test]
fn a_refused_l1_on_a_curve_is_counted_in_one_warning() {
    // Two equal oscillators: the pair at i omega is double on the whole curve.
    let src = "par a=1.5707963267948966, b=0\nx'=-a*delay(x,1)*(1+x)+b*x^3\n\
               y'=-a*delay(y,1)*(1+y)+b*y^3\nz'=-2*z-delay(z,1)\ndone\n";
    let b = curve(
        src,
        [0, 1],
        &[1.57, 0.0],
        &[0.001, 0.0, 0.0],
        1.57,
        &opts(0.05, (-0.2, 0.2)),
        true,
    );
    assert!(b.points.len() > 2);
    let about: Vec<_> = b.warnings.iter().filter(|w| w.starts_with("l1 ")).collect();
    assert_eq!(about.len(), 1, "{:?}", b.warnings);
    assert!(about[0].contains("null space"), "{}", about[0]);
}

#[test]
fn a_zero_hopf_point_on_a_curve_gives_no_warning_about_gh() {
    let src = "par a=1.5707963267948966, b=0, c2=0.3, c3=0.2\n\
               x'=-a*delay(x,1)-b*delay(x,3)+c2*delay(x,1)*x+c3*delay(x,3)*delay(x,3)-x*x*x\n\
               done\n";
    let mut o = opts(0.05, (-3.0, 3.0));
    o.direction = -1.0;
    let b = curve(
        src,
        [0, 1],
        &[FRAC_PI_2, 0.0, 0.3, 0.2],
        &[0.0],
        FRAC_PI_2,
        &o,
        true,
    );
    let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
    assert_eq!(labels, ["GH", "ZH"], "{:?}", b.warnings);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_curve_starts_at_a_large_frequency() {
    // x' = -a x(t - tau) - b x has the Hopf point omega cot(omega tau) = -b,
    // a sin(omega tau) = omega. A delay of 1 ms in seconds gives omega near 1600.
    let src = "par a=1500, b=100, tau=0.001\nx'=-a*delay(x,tau)-b*x\ndone\n";
    let (a, omega) = (1_635.055_392_596_559_2, 1_631.994_527_214_8);
    let mut o = opts(50.0, (50.0, 300.0));
    o.h0 = 1.0;
    let b = curve(src, [0, 1], &[a, 100.0, 0.001], &[0.0], omega, &o, false);
    assert!(b.points.len() > 5, "{} {:?}", b.points.len(), b.stop);
    assert!(matches!(b.stop, StopReason::Bounds), "{:?}", b.stop);
    for p in &b.points {
        let [a, bb] = p.alpha;
        let w = p.omega.expect("omega");
        assert!((w / (w * 0.001).tan() + bb).abs() < 1e-7 * w);
        assert!((a * (w * 0.001).sin() - w).abs() < 1e-7 * w);
        assert!((p.kappa - w * w).abs() <= 1e-9 * w * w);
    }
}

#[test]
fn a_curve_runs_in_another_unit_of_time() {
    // Hutchinson has the Hopf curve r tau = pi/2 with omega = r.
    let src = "par r=1.5, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n";
    for alpha in [1e3, 1e6] {
        let mut o = opts(0.05 * alpha, (0.5 / alpha, 3.0 / alpha));
        o.h0 = 0.01 * alpha;
        o.hmin = 1e-8;
        // At 1e6 the rounding of r is above the default tol_x, which the corrector of a
        // curve reads as it is.
        if alpha > 1e3 {
            (o.tol_x, o.tol_f) = (1e-8, 1e-7);
        }
        let b = curve(
            src,
            [0, 1],
            &[1.57 * alpha, 1.0 / alpha],
            &[1.001],
            1.57 * alpha,
            &o,
            false,
        );
        assert!(b.points.len() > 10, "alpha {alpha:e}: {:?}", b.stop);
        assert!(
            matches!(b.stop, StopReason::Bounds),
            "alpha {alpha:e}: {:?}",
            b.stop
        );
        for p in &b.points {
            let [r, tau] = p.alpha;
            assert!(
                (r * tau - FRAC_PI_2).abs() < 1e-7,
                "alpha {alpha:e}: {r} {tau}"
            );
            assert!((p.omega.unwrap() - r).abs() < 1e-7 * r, "alpha {alpha:e}");
        }
    }
}

#[test]
fn a_curve_that_stops_at_a_large_state_says_why() {
    // x = K is free: one rounding of K and of x is above the default tol_x.
    let src = "par r=1.5, tau=1, k=1e8\nx'=r*x*(1-delay(x,tau)/k)\ndone\n";
    let setup = DdeHopfSetup {
        free: [0, 2],
        params: vec![FRAC_PI_2, 1.0, 1e8],
        x0: vec![1e8],
        omega: FRAC_PI_2,
    };
    let mut o = opts(0.1, (0.0, 1e12));
    o.max_steps = 20;
    let run = |o: &Options| {
        dde_continue_hopf(&mut model(src), &setup, o, &AtomicBool::new(false)).unwrap()
    };
    let b = run(&o);
    let said = b.warnings.iter().any(|w| w.contains("raise tol_x"));
    assert!(
        b.points.len() > 10 || said,
        "{} points, {:?}",
        b.points.len(),
        b.warnings
    );
    (o.tol_x, o.tol_f) = (1e-7, 1e-7);
    let b = run(&o);
    assert!(
        b.points.len() > 10,
        "{} points, {:?}",
        b.points.len(),
        b.warnings
    );
}

// A large coupling between two states makes `Delta(i omega)` nearly singular in the units
// given, though the pair `i omega` is simple. A second equal unit makes it double, with and
// without the coupling.
#[test]
fn a_large_coupling_does_not_make_the_pair_double() {
    let w = FRAC_PI_2;
    let par = "par a=1.5707963267948966\nx'=-a*delay(x,1)*(1+x)\n";
    for k in [1.0, 1e8, 1e10] {
        let one = format!("{par}y'=-y+{k}*z\nz'=-z\ndone\n");
        let doubt = dde_kernel_in_doubt(&mut model(&one), &[0.0; 3], &[w], w);
        assert!(matches!(doubt, Ok(false)), "k {k:e}: {doubt:?}");
        let l = dde_lyapunov(&mut model(&one), &[0.0; 3], &[w], w).expect("l1");
        assert!((l.l1 - L1_WRIGHT).abs() <= 1e-9, "k {k:e}: {}", l.l1);
        let two = format!("{par}u'=-a*delay(u,1)*(1+u)\ny'=-y+{k}*x\ndone\n");
        let doubt = dde_kernel_in_doubt(&mut model(&two), &[0.0; 3], &[w], w);
        assert!(matches!(doubt, Ok(true)), "twins, k {k:e}: {doubt:?}");
    }
}
