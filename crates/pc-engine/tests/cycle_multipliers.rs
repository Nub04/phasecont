//! A run of cycles must not report LPC or PD points from rounding noise, and no
//! multipliers or stability where the monodromy matrix cannot give them.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load_in;
use pc_engine::{
    Branch, CollocationBasis, CycleSetup, CycleStart, Evaluator, HopfStart, ModelEval, Options,
    Point, build, continue_cycle,
};
use std::sync::atomic::AtomicBool;

fn model(name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load_in("tests/models-cycles", name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

fn cycle(m: &mut dyn ModelEval, start: CycleStart, opts: &Options) -> Branch {
    let cancel = AtomicBool::new(false);
    continue_cycle(m, &start, opts, &cancel, &mut |_| ()).unwrap()
}

#[allow(clippy::too_many_arguments)]
fn hopf(
    free: usize,
    params: &[f64],
    u0: &[f64],
    ntst: usize,
    bounds: (f64, f64),
    hmax: f64,
    max_steps: usize,
    m: &mut dyn ModelEval,
) -> Branch {
    let start = HopfStart {
        free,
        params: params.to_vec(),
        u0: u0.to_vec(),
        ntst,
        ncol: 4,
    };
    let opts = Options {
        bounds,
        hmax,
        max_steps,
        ..Options::default()
    };
    cycle(m, CycleStart::Hopf(start), &opts)
}

fn count(b: &Branch, label: &str) -> usize {
    b.specials.iter().filter(|s| s.label == label).count()
}

/// The multiplier that is not the trivial one, of a planar cycle.
fn other(mu: &[(f64, f64)]) -> f64 {
    let d = |m: &(f64, f64)| (m.0 - 1.0).hypot(m.1);
    if d(&mu[0]) < d(&mu[1]) {
        mu[1].0
    } else {
        mu[0].0
    }
}

/// T times the mean of the trace of the Jacobian along the orbit of `pt`, the logarithm of
/// the nontrivial multiplier of a planar cycle: Simpson's rule on 32 parts of every mesh
/// interval.
fn trace_integral(pt: &Point, ncol: usize, trace: impl Fn(&[f64]) -> f64) -> f64 {
    let n = 2;
    let basis = CollocationBasis::new(ncol).unwrap();
    let period = pt.u[pt.u.len() - 1];
    let mut l = vec![0.0; ncol + 1];
    let mut sum = 0.0;
    for j in 0..pt.mesh.len() - 1 {
        let h = pt.mesh[j + 1] - pt.mesh[j];
        for k in 0..=32 {
            let w = if k == 0 || k == 32 {
                1.0
            } else if k % 2 == 1 {
                4.0
            } else {
                2.0
            };
            basis.values(k as f64 / 32.0, &mut l);
            let u: Vec<f64> = (0..n)
                .map(|c| {
                    (0..=ncol)
                        .map(|i| l[i] * pt.u[(j * ncol + i) * n + c])
                        .sum()
                })
                .collect();
            sum += w * h / 96.0 * trace(&u);
        }
    }
    period * sum
}

/// The trace of FitzHugh-Nagumo at a = 0.7, b = 0.8, tau = 12.5.
fn fhn_trace(u: &[f64]) -> f64 {
    1.0 - u[0] * u[0] - 0.8 / 12.5
}

#[test]
fn a_planar_canard_reports_no_noise_points() {
    let mut m = model("fhn");
    let v = -(0.936_f64.sqrt());
    let u0 = [v, (v + 0.7) / 0.8];
    let i = v * v * v / 3.0 - v + u0[1];
    let b = hopf(
        3,
        &[0.7, 0.8, 12.5, i],
        &u0,
        40,
        (0.0, 2.0),
        0.1,
        1000,
        m.as_mut(),
    );
    assert_eq!(
        count(&b, "PD"),
        0,
        "a planar cycle has no period doubling: {:?}",
        b.specials.len()
    );
    let ln: Vec<f64> = b
        .points
        .iter()
        .map(|p| trace_integral(p, 4, fhn_trace))
        .collect();
    let folds: Vec<usize> = (1..ln.len())
        .filter(|&k| (ln[k - 1] > 0.0) != (ln[k] > 0.0))
        .collect();
    assert_eq!(folds.len(), 1, "one fold of cycles: {folds:?}");
    let lpc: Vec<usize> = b
        .specials
        .iter()
        .filter(|s| s.label == "LPC")
        .map(|s| s.index)
        .collect();
    assert!(
        lpc.iter().all(|&k| k.abs_diff(folds[0]) <= 2),
        "LPC at {lpc:?}, the multiplier passes 1 at {folds:?}"
    );
    for (k, (p, &l)) in b.points.iter().zip(&ln).enumerate() {
        assert_eq!(p.eigenvalues.len(), 2, "point {k}");
        let mu = other(&p.eigenvalues);
        assert!(mu > -0.01, "point {k}: multiplier {mu} of a planar cycle");
        if l.abs() > 0.5 {
            assert_eq!(
                mu < 1.0,
                l < 0.0,
                "point {k}: multiplier {mu}, integral {l}"
            );
        }
    }
    let top = b.points.iter().map(|p| p.alpha).fold(0.0, f64::max);
    assert!(
        (top - 1.4257).abs() < 1e-3,
        "the stable part ends near I = {top}"
    );
    assert!(
        !b.warnings.iter().any(|w| w.contains("could not locate")),
        "{:?}",
        b.warnings
    );
    // The fold on the flat part, where the parameter is flat to rounding, is placed
    // from the multiplier and gets no coefficient.
    assert_eq!(lpc.len(), 1, "{:?}", b.warnings);
    assert!(
        !b.warnings.iter().any(|w| w.contains("fold of cycles")),
        "{:?}",
        b.warnings
    );
}

/// Runs of planar models into a homoclinic orbit: no LPC and no PD, the multipliers are
/// positive, and a cycle of the stable family stays stable.
#[test]
fn planar_cycles_into_a_homoclinic_orbit_have_no_fold_and_no_doubling() {
    let mut m = model("saddle_loop");
    let b = hopf(
        1,
        &[1.0, 1.0],
        &[-1.0, 0.0],
        30,
        (0.0, 2.0),
        0.5,
        400,
        m.as_mut(),
    );
    assert_eq!((count(&b, "LPC"), count(&b, "PD")), (0, 0), "saddle loop");
    assert!(b.points.iter().all(|p| other(&p.eigenvalues) > -0.01));

    let mut m = model("mel");
    for (mu2, mu1, bounds) in [(-0.3, 0.3, (0.0, 0.5)), (0.3, -0.3, (-0.5, 0.0))] {
        let b = hopf(
            0,
            &[mu1, mu2],
            &[1.0, 0.0],
            40,
            bounds,
            0.3,
            300,
            m.as_mut(),
        );
        assert_eq!((count(&b, "LPC"), count(&b, "PD")), (0, 0), "mu2 = {mu2}");
        // mu1 < 0 on the loop (mu2 = 0.3): the saddle trace is negative and the cycle
        // stable; with mu2 = -0.3 it is unstable.
        for (k, p) in b.points.iter().enumerate().skip(5) {
            let mu = other(&p.eigenvalues);
            assert_eq!(mu < 1.0, mu2 > 0.0, "mu2 = {mu2}, point {k}: {mu}");
            assert!(mu > -0.01, "mu2 = {mu2}, point {k}: {mu}");
        }
    }
}

/// The Lorenz cycle into its homoclinic orbit: no period doubling, and no multipliers
/// where the trivial one is lost.
#[test]
fn lorenz_into_its_homoclinic_orbit_reports_no_doubling() {
    let mut m = model("lorenz");
    let u0 = [7.956019457871824, 7.956019457871824, 23.736842105263154];
    let params = [24.736842105263154, 10.0, 2.6666666666666665];
    let b = hopf(0, &params, &u0, 40, (10.0, 30.0), 1.0, 600, m.as_mut());
    assert_eq!((count(&b, "LPC"), count(&b, "PD")), (0, 0));
    let mut unknown = 0;
    for (k, p) in b.points.iter().enumerate() {
        if p.eigenvalues.is_empty() {
            unknown += 1;
            assert!(
                p.codim2[1..].iter().all(|v| v.is_nan()),
                "point {k}: {:?}",
                p.codim2
            );
        } else {
            let e = p
                .eigenvalues
                .iter()
                .map(|z| (z.0 - 1.0).hypot(z.1))
                .fold(f64::INFINITY, f64::min);
            assert!(e <= 0.1, "point {k}: {:?}", p.eigenvalues);
        }
    }
    assert!(
        unknown > 0,
        "the run reaches periods where the multipliers are lost"
    );
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("stability is not known")),
        "{:?}",
        b.warnings
    );
}

/// A fold of cycles is labelled also when the parameter is in small units, where its part
/// of the unit tangent is small all along the branch.
#[test]
fn a_fold_is_found_when_the_parameter_is_in_small_units() {
    let mut m = model("small_units");
    let b = hopf(
        0,
        &[0.0, 1e7],
        &[0.0, 0.0],
        30,
        (-5e-8, 5e-8),
        0.1,
        200,
        m.as_mut(),
    );
    let lpc: Vec<f64> = b
        .specials
        .iter()
        .filter(|s| s.label == "LPC")
        .map(|s| s.point.alpha)
        .collect();
    assert_eq!(lpc.len(), 1, "one fold of cycles: {lpc:?}");
    assert!((lpc[0] + 2.5e-8).abs() < 1e-15, "fold at {}", lpc[0]);
    assert!(
        !b.warnings.iter().any(|w| w.contains("fold of cycles")),
        "{:?}",
        b.warnings
    );
}

/// On a planar cycle the trivial multiplier is the value that is known: where the computed
/// one is off by more than 0.01, the two are not reported but replaced by 1 and the
/// determinant. Three points of this run were off by 0.011 to 0.012.
#[test]
fn a_planar_cycle_reports_no_multiplier_above_the_bound() {
    let mut m = model("homoclinic_quad");
    let start = HopfStart {
        free: 0,
        params: vec![-1.0, 1.0],
        u0: vec![1.0, 0.0],
        ntst: 80,
        ncol: 4,
    };
    let opts = Options {
        hmax: 0.05,
        max_newton: 15,
        max_steps: 1700,
        ..Options::default()
    };
    let b = cycle(m.as_mut(), CycleStart::Hopf(start), &opts);
    assert!(b.points.len() > 1000, "{}", b.points.len());
    for (k, p) in b.points.iter().enumerate() {
        let largest = p
            .eigenvalues
            .iter()
            .fold(0.0_f64, |a, m| a.max(m.0.hypot(m.1)));
        assert!(largest <= 1.01, "point {k}: {largest}");
    }
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("no trivial Floquet multiplier within 0.01 of 1")),
        "{:?}",
        b.warnings
    );
}

/// Where the determinant of a planar cycle is past the largest number and the trivial
/// multiplier is lost as well, a point has no multipliers, and the warning says so instead
/// of naming 1 and the determinant for all the points it counts.
#[test]
fn a_determinant_that_is_not_finite_is_said_to_give_no_multipliers() {
    let mut m = model("reversed_relaxation");
    let b = hopf(
        0,
        &[0.0, 40.0],
        &[0.0, 0.0],
        30,
        (-0.1, 2.0),
        1.0,
        100,
        m.as_mut(),
    );
    let none = b.points.iter().filter(|p| p.eigenvalues.is_empty()).count();
    assert!(none > 0, "no point without multipliers");
    let w = b
        .warnings
        .iter()
        .find(|w| w.contains("cannot give the Floquet multipliers"))
        .expect("the warning");
    assert!(
        w.contains(&format!(
            "at the other {none} that number is not finite, so they are left out"
        )),
        "{none}: {w}"
    );
}

/// The determinant of a fast repeller is exp(4 pi k a). Where that is not a finite number,
/// the trivial multiplier alone does not show that the other one is right: it was reported
/// as 66 where it is exp(15000).
#[test]
fn a_determinant_past_the_largest_number_gives_no_multiplier() {
    let mut m = model("fast_repeller");
    let b = hopf(
        0,
        &[0.0, 3000.0],
        &[0.0, 0.0],
        40,
        (-0.1, 0.5),
        0.05,
        100,
        m.as_mut(),
    );
    let exact = |a: f64| 4.0 * std::f64::consts::PI * 3000.0 * a;
    let mut past = 0;
    for p in &b.points {
        past += usize::from(exact(p.alpha) > 710.0);
        let big = p.eigenvalues.iter().fold(0.0_f64, |v, e| v.max(e.0));
        assert!(
            p.eigenvalues.is_empty()
                || (big.ln() - exact(p.alpha)).abs() < 0.1 * exact(p.alpha) + 0.1,
            "a = {}: {:?}",
            p.alpha,
            p.eigenvalues
        );
    }
    assert!(past > 5, "{past}");
    // A planar point also loses the matrix for its second multiplier alone, so the warning
    // does not say that the multiplier 1 is missing at every point it counts.
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("of 1, or the other one does not match")),
        "{:?}",
        b.warnings
    );
}

/// The determinant by Liouville's formula is not accurate where the model has a kink: a
/// quadrature over an interval with a jump of the trace is off by percents. Such a model
/// keeps the multipliers of the monodromy matrix. The exact multiplier 0.221674 is from a
/// fine integration.
#[test]
fn a_model_with_a_kink_keeps_the_multipliers_of_its_monodromy_matrix() {
    let mut m = model("lienard_kink");
    let f = |u: [f64; 2]| {
        let x = u[0];
        [u[1] - 0.5 * (x - (x + 1.0).abs() + (x - 1.0).abs()), -x]
    };
    let step = |u: [f64; 2], h: f64| {
        let at = |k: [f64; 2], c: f64| [u[0] + c * k[0], u[1] + c * k[1]];
        let k1 = f(u);
        let k2 = f(at(k1, h / 2.0));
        let k3 = f(at(k2, h / 2.0));
        let k4 = f(at(k3, h));
        [
            u[0] + h / 6.0 * (k1[0] + 2.0 * k2[0] + 2.0 * k3[0] + k4[0]),
            u[1] + h / 6.0 * (k1[1] + 2.0 * k2[1] + 2.0 * k3[1] + k4[1]),
        ]
    };
    // One period, 6.351996..., from a point of the cycle on the positive x axis.
    let (ntst, ncol, period) = (20, 4, 6.351_996_3);
    let mut u = [2.0, 0.0];
    for _ in 0..200_000 {
        u = step(u, 1e-3);
    }
    while !(u[1] > 0.0 && step(u, 1e-4)[1] <= 0.0) {
        u = step(u, 1e-4);
    }
    let points = ntst * ncol;
    let mut profile = Vec::new();
    for _ in 0..=points {
        profile.extend_from_slice(&u);
        for _ in 0..1000 {
            u = step(u, period / (points * 1000) as f64);
        }
    }
    let start = CycleStart::Orbit(CycleSetup::new(0, vec![0.5], ntst, ncol, profile, period));
    let opts = Options {
        bounds: (0.3, 1.0),
        hmax: 0.1,
        max_steps: 3,
        ..Options::default()
    };
    let b = cycle(m.as_mut(), start, &opts);
    let p = &b.points[0];
    let nontrivial = p.eigenvalues.iter().fold(1.0_f64, |v, e| v.min(e.0));
    assert!((nontrivial - 0.221674).abs() < 3e-3, "{:?}", p.eigenvalues);
}
