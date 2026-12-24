//! Cycle normal form coefficients on cycles with a strongly contracting or expanding
//! direction (SPEC §8a). Each model is a model of `cycle_normal_forms.rs` with one more
//! direction of rate k that leaves the closed form of the coefficient known, so the
//! multipliers span up to exp(30 pi). Solving the eigenfunctions forward from the
//! monodromy matrix loses the coefficient there.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load_in;
use pc_engine::{
    Branch, CycleBifurcation, CycleCurveStart, CycleSetup, CycleStart, EngineError, Evaluator,
    ModelEval, Options, Point, StopReason, build, continue_cycle, continue_lpc_curve,
    continue_ns_curve, continue_pd_curve, lc_point_normal_form,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

const NTST: usize = 40;
const NCOL: usize = 4;
const CURVE_NTST: usize = 20;

fn model_of(name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load_in("tests/models-stiff", name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

/// The base points of the cycle (x, y) = r (cos, sin) of period `period`, each followed by
/// what `rest` gives at that phase.
fn circle(r: f64, nm: usize, rest: impl Fn(f64) -> Vec<f64>) -> Vec<f64> {
    (0..=nm)
        .flat_map(|j| {
            let a = 2.0 * PI * j as f64 / nm as f64;
            let mut v = vec![r * a.cos(), r * a.sin()];
            v.extend(rest(a));
            v
        })
        .collect()
}

/// The response of z' = k (x - z) to x = r cos(om t), at the phase a = om t.
fn filtered(r: f64, k: f64, om: f64, a: f64) -> f64 {
    r * (k * k * a.cos() + k * om * a.sin()) / (k * k + om * om)
}

/// The one point labeled `label` of the cycle branch from `setup`.
fn special(m: &mut dyn ModelEval, setup: CycleSetup, opts: &Options, label: &str) -> Point {
    let cancel = AtomicBool::new(false);
    let b: Branch =
        continue_cycle(m, &CycleStart::Orbit(setup), opts, &cancel, &mut |_| ()).unwrap();
    let found: Vec<_> = b.specials.iter().filter(|s| s.label == label).collect();
    assert_eq!(found.len(), 1, "{label}: {:?} {:?}", b.specials, b.warnings);
    found[0].point.clone()
}

fn lpc_point(m: &mut dyn ModelEval, k: f64) -> Point {
    let s0 = 1.0 - 0.5_f64.sqrt();
    let (om, r) = (1.0 + s0, s0.sqrt());
    let orbit = circle(r, NTST * NCOL, |a| vec![filtered(r, k, om, a)]);
    let setup = CycleSetup::new(0, vec![-0.5, k], NTST, NCOL, orbit, 2.0 * PI / om);
    let opts = Options {
        direction: -1.0,
        max_newton: 15,
        hmax: 0.2,
        bounds: (-3.0, 0.5),
        ..Options::default()
    };
    special(m, setup, &opts, "LPC")
}

/// The PD or NS point at beta = 1/4 of a ring model with `rest` more states, all zero on
/// the cycle.
fn ring_point(m: &mut dyn ModelEval, k: f64, rest: usize, label: &str) -> Point {
    let orbit = circle(0.2_f64.sqrt(), NTST * NCOL, |_| vec![0.0; rest]);
    let setup = CycleSetup::new(0, vec![0.2, k], NTST, NCOL, orbit, PI);
    let opts = Options {
        direction: 1.0,
        max_newton: 15,
        hmax: 0.03,
        bounds: (0.05, 0.4),
        ..Options::default()
    };
    special(m, setup, &opts, label)
}

fn flip_c(k: f64) -> f64 {
    -1.0 / (PI * (1.0 + k * k / (2.0 * k * k + 2.0)))
}

/// The factor of d from the filter part of v.
fn torus_factor(k: f64) -> f64 {
    2.0 / (2.0 + k * k / (k * k + 0.64))
}

fn close(got: f64, want: f64, what: &str) {
    assert!(
        (got - want).abs() <= 1e-5 * want.abs().max(1.0),
        "{what}: {got} against {want}"
    );
}

#[test]
fn the_fold_coefficient_does_not_depend_on_a_fast_direction() {
    for k in [5.0, 14.0, 16.0, 30.0, -16.0] {
        let mut m = model_of("stiff_lpc");
        let pt = lpc_point(m.as_mut(), k);
        let nf = lc_point_normal_form(m.as_mut(), CycleBifurcation::Lpc, 0, &[0.0, k], &pt, NCOL);
        let b = nf.unwrap_or_else(|e| panic!("k = {k}: {e}")).coefficient;
        println!("LPC k = {k}: b = {b}");
        close(b, -4.0, &format!("b at k = {k}"));
    }
}

#[test]
fn the_flip_coefficient_survives_a_fast_direction() {
    for k in [5.0, 14.0, 16.0, 30.0] {
        for (name, rest, want) in [("stiff_pd", 3, flip_c(k)), ("stiff_pd_mix", 3, -1.0 / PI)] {
            let mut m = model_of(name);
            let pt = ring_point(m.as_mut(), k, rest, "PD");
            let nf =
                lc_point_normal_form(m.as_mut(), CycleBifurcation::Pd, 0, &[0.0, k], &pt, NCOL);
            let c = nf
                .unwrap_or_else(|e| panic!("{name} k = {k}: {e}"))
                .coefficient;
            println!("{name} k = {k}: c = {c} against {want}");
            close(c, want, &format!("{name} c at k = {k}"));
        }
    }
}

#[test]
fn the_torus_coefficient_survives_a_fast_direction() {
    for k in [5.0, 14.0, 16.0, 30.0] {
        let mut m = model_of("stiff_ns");
        let pt = ring_point(m.as_mut(), k, 3, "NS");
        let nf = lc_point_normal_form(m.as_mut(), CycleBifurcation::Ns, 0, &[0.0, k], &pt, NCOL)
            .unwrap_or_else(|e| panic!("k = {k}: {e}"));
        let (re, im) = (nf.coefficient, nf.coefficient2.expect("Im d"));
        println!("NS k = {k}: d = {re} + {im} i");
        close(re, -2.0 / PI * torus_factor(k), &format!("Re d at k = {k}"));
        close(im, -1.0 / PI * torus_factor(k), &format!("Im d at k = {k}"));
    }
}

type CurveRun = fn(
    &mut dyn ModelEval,
    &CycleCurveStart,
    &Options,
    &AtomicBool,
    &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError>;

fn lpc_curve(
    m: &mut dyn ModelEval,
    s: &CycleCurveStart,
    o: &Options,
    c: &AtomicBool,
    f: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    continue_lpc_curve(m, s, o, c, f)
}

fn pd_curve(
    m: &mut dyn ModelEval,
    s: &CycleCurveStart,
    o: &Options,
    c: &AtomicBool,
    f: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    continue_pd_curve(m, s, o, c, f)
}

fn ns_curve(
    m: &mut dyn ModelEval,
    s: &CycleCurveStart,
    o: &Options,
    c: &AtomicBool,
    f: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    continue_ns_curve(m, s, o, c, f)
}

/// The curve in (a1, a2) = `params[0..2]` with k = `params[2]`, run towards smaller a2.
fn curve(
    name: &str,
    run: CurveRun,
    params: Vec<f64>,
    orbit: Vec<f64>,
    period: f64,
    bounds: (f64, f64),
) -> Branch {
    let mut m = model_of(name);
    let start = CycleCurveStart {
        free: [0, 1],
        params,
        orbit,
        period,
        mesh: (0..=CURVE_NTST)
            .map(|j| j as f64 / CURVE_NTST as f64)
            .collect(),
        ntst: CURVE_NTST,
        ncol: NCOL,
    };
    let opts = Options {
        direction: -1.0,
        max_newton: 15,
        hmax: 0.1,
        bounds,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = run(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
    assert_eq!(b.stop, StopReason::Bounds, "{name}: {:?}", b.warnings);
    b
}

/// The codim-2 test value in slot `slot` at every point against `exact`, and, unless the
/// multipliers are too large to give the other tests, one special point `label` and no
/// warning. Returns that point.
fn check_curve(
    b: &Branch,
    k: f64,
    slot: usize,
    exact: impl Fn(&Point) -> f64,
    label: &str,
) -> Point {
    let mut worst = 0.0_f64;
    for pt in &b.points {
        let (got, want) = (pt.codim2[slot], exact(pt));
        let err = (got - want).abs() / want.abs().max(1.0);
        assert!(
            err <= 1e-5,
            "{label} k = {k}: {got} against {want} at a2 = {}",
            pt.alpha
        );
        worst = worst.max(err);
    }
    println!(
        "{label} k = {k}: {} points, worst {worst:.2e}",
        b.points.len()
    );
    let found: Vec<_> = b.specials.iter().filter(|s| s.label == label).collect();
    assert_eq!(found.len(), 1, "{label} k = {k}: {:?}", b.specials);
    if k > 0.0 {
        assert!(b.warnings.is_empty(), "{:?}", b.warnings);
    }
    found[0].point.clone()
}

#[test]
fn the_cusp_of_cycles_is_found_beside_a_fast_direction() {
    let q0 = 0.3_f64;
    for k in [5.0, 16.0, 30.0, -16.0] {
        let (r, om) = ((1.0 + q0).sqrt(), 2.0 + q0);
        let orbit = circle(r, CURVE_NTST * NCOL, |a| vec![filtered(r, k, om, a)]);
        let b = curve(
            "stiff_cpc",
            lpc_curve,
            vec![-2.0 * q0.powi(3), 3.0 * q0 * q0, k],
            orbit,
            2.0 * PI / om,
            (-0.5, 0.3),
        );
        let pt = check_curve(
            &b,
            k,
            2,
            |pt| {
                let q = 2.0 * PI / pt.u[pt.u.len() - 2] - 2.0;
                -6.0 * (1.0 + q) * q * (2.0 + q)
            },
            "CPC",
        );
        let mu = pt.u[pt.u.len() - 1];
        assert!(
            mu.abs() < 1e-6 && pt.alpha.abs() < 1e-6,
            "{mu:e} {:e}",
            pt.alpha
        );
    }
}

#[test]
fn the_gpd_is_found_beside_a_fast_direction() {
    for k in [5.0, 16.0, 30.0, -16.0] {
        let orbit = circle(0.5, CURVE_NTST * NCOL, |_| vec![0.0; 3]);
        let b = curve(
            "stiff_gpd",
            pd_curve,
            vec![0.25, 0.5, k],
            orbit,
            PI,
            (-0.5, 0.6),
        );
        let pt = check_curve(&b, k, 2, |pt| pt.alpha * flip_c(k), "GPD");
        assert!(pt.alpha.abs() < 1e-5, "{:e}", pt.alpha);
    }
}

#[test]
fn the_chenciner_point_is_found_beside_a_fast_direction() {
    // An NS curve cannot start where a direction expands as fast as at k = -16: the start
    // takes its pair from the multipliers. At k = -8 it starts, and Re d needs the angle of
    // the pair from kappa.
    for k in [5.0, 16.0, 30.0, -8.0] {
        let orbit = circle(0.5, CURVE_NTST * NCOL, |_| vec![0.0; 3]);
        let b = curve(
            "stiff_ch",
            ns_curve,
            vec![0.25, 0.5, k],
            orbit,
            PI,
            (-0.5, 0.6),
        );
        let exact = |pt: &Point| -2.0 * pt.alpha / PI * torus_factor(k);
        let pt = check_curve(&b, k, 6, exact, "CH");
        assert!(pt.alpha.abs() < 1e-5, "{:e}", pt.alpha);
    }
}
