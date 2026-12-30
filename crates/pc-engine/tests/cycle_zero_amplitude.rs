//! A branch of cycles or an LPC curve must not run back on itself after its amplitude
//! reached zero, as at a Hopf point, where the family of periodic orbits ends.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load_in;
use pc_engine::{
    Branch, CycleCurveStart, CycleSetup, CycleStart, Evaluator, HopfStart, ModelEval, Options,
    Point, StopReason, build, continue_cycle, continue_lpc_curve, continue_ns_curve,
};
use std::f64::consts::PI;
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

/// The largest distance from the origin along the orbit of a planar point.
fn radius(p: &Point) -> f64 {
    p.u[..p.u.len() - 1]
        .chunks(2)
        .map(|u| u[0].hypot(u[1]))
        .fold(0.0, f64::max)
}

#[test]
fn a_branch_ends_where_its_amplitude_reaches_zero() {
    let mut m = model("bubble");
    let b = hopf(
        0,
        &[0.0],
        &[0.0, 0.0],
        20,
        (-1.0, 2.0),
        0.05,
        200,
        m.as_mut(),
    );
    assert_eq!(count(&b, "LPC"), 0, "a Hopf point is no fold");
    let last = b.points.last().unwrap();
    assert!(
        (last.alpha - 1.0).abs() < 0.01,
        "ends at mu = {}",
        last.alpha
    );
    assert!(
        b.stop != StopReason::MaxSteps && b.stop != StopReason::Bounds,
        "{:?}",
        b.stop
    );
    assert!(
        b.warnings.iter().any(|w| w.contains("zero amplitude")),
        "{:?}",
        b.warnings
    );
}

/// Negative control: an amplitude that falls far and grows again does not end the branch,
/// with its minimum above or far below the step length.
#[test]
fn a_branch_goes_on_where_its_amplitude_only_dips() {
    for d in [1e-2, 1e-8] {
        let mut m = model("dip");
        let r = (0.09_f64 + d).sqrt();
        let orbit: Vec<f64> = (0..=80)
            .flat_map(|j| {
                let a = 2.0 * PI * j as f64 / 80.0;
                [r * a.cos(), r * a.sin()]
            })
            .collect();
        let setup = CycleSetup::new(0, vec![-0.3, d], 20, 4, orbit, 2.0 * PI);
        let opts = Options {
            bounds: (-1.0, 0.3),
            max_steps: 400,
            ..Options::default()
        };
        let b = cycle(m.as_mut(), CycleStart::Orbit(setup), &opts);
        assert_eq!(b.stop, StopReason::Bounds, "d = {d}: {:?}", b.warnings);
        assert_eq!(count(&b, "LPC"), 0, "d = {d}");
        let last = b.points.last().unwrap();
        assert!((radius(last) - r).abs() < 1e-6, "d = {d}: {}", radius(last));
        let low = b.points.iter().map(radius).fold(f64::INFINITY, f64::min);
        assert!(low > 0.5 * d.sqrt(), "d = {d}: {low}");
    }
}

#[test]
fn an_lpc_curve_ends_at_its_generalized_hopf_point() {
    let mut m = model("gh");
    let r = 0.5_f64.sqrt();
    let (ntst, ncol) = (20, 4);
    let orbit: Vec<f64> = (0..=ntst * ncol)
        .flat_map(|j| {
            let a = 2.0 * PI * j as f64 / (ntst * ncol) as f64;
            [r * a.cos(), r * a.sin()]
        })
        .collect();
    let start = CycleCurveStart {
        free: [0, 1],
        params: vec![-0.25, 1.0, 0.25],
        orbit,
        period: 2.0 * PI / (1.0 + 0.25 * 0.5),
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    };
    let opts = Options {
        direction: -1.0,
        max_steps: 100,
        bounds: (-1.0, 2.0),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_lpc_curve(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
    for w in b.points.windows(2) {
        assert!(
            w[1].alpha < w[0].alpha,
            "a rises again: {} {}",
            w[0].alpha,
            w[1].alpha
        );
    }
    let last = b.points.last().unwrap();
    assert!(last.alpha.abs() < 0.02, "ends at a = {}", last.alpha);
    assert!(
        b.warnings.iter().any(|w| w.contains("zero amplitude")),
        "{:?} {:?}",
        b.warnings,
        b.stop
    );
}

#[test]
fn an_ns_curve_ends_where_its_amplitude_reaches_zero() {
    let mut m = model("ns_zero");
    let r = 0.5_f64.sqrt();
    let (ntst, ncol) = (20, 4);
    let orbit: Vec<f64> = (0..=ntst * ncol)
        .flat_map(|j| {
            let a = 2.0 * PI * j as f64 / (ntst * ncol) as f64;
            [r * a.cos(), r * a.sin(), 0.0, 0.0]
        })
        .collect();
    let start = CycleCurveStart {
        free: [0, 1],
        params: vec![0.5, 0.5, 0.7],
        orbit,
        period: 2.0 * PI,
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    };
    let opts = Options {
        direction: -1.0,
        max_steps: 100,
        bounds: (-1.0, 2.0),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_ns_curve(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
    for w in b.points.windows(2) {
        assert!(
            w[1].alpha < w[0].alpha,
            "nu rises again: {} {}",
            w[0].alpha,
            w[1].alpha
        );
    }
    let last = b.points.last().unwrap();
    assert!(last.alpha.abs() < 0.02, "ends at nu = {}", last.alpha);
    assert!(
        b.warnings.iter().any(|w| w.contains("zero amplitude")),
        "{:?} {:?}",
        b.warnings,
        b.stop
    );
}

/// Van der Pol's cycle in reversed time grows until the step becomes too small. Trials of
/// the corrector with a negative product do not make this an end at zero amplitude.
#[test]
fn a_branch_that_stops_at_a_large_amplitude_has_not_reached_zero() {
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
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    let r = radius(b.points.last().unwrap());
    assert!(r > 1.0, "{r}");
    assert!(
        !b.warnings.iter().any(|w| w.contains("zero amplitude")),
        "{:?}",
        b.warnings
    );
}

/// Next to the generalized Hopf point the curve is known only to the tolerance of the corrector,
/// and which steps converge there depends on the last bits: from a start radius a few units in
/// the last place higher, and with the math library of other platforms, the run went on in
/// rounding and `a` rose again. Every such start must end as the one above does.
#[test]
fn an_lpc_curve_ends_the_same_way_from_starts_that_differ_in_rounding() {
    let mut m = model("gh");
    let (ntst, ncol) = (20, 4);
    for k in 0..24_i32 {
        let r = 0.5_f64.sqrt() * (1.0 + f64::from(k) * f64::EPSILON);
        let orbit: Vec<f64> = (0..=ntst * ncol)
            .flat_map(|j| {
                let a = 2.0 * PI * j as f64 / (ntst * ncol) as f64;
                [r * a.cos(), r * a.sin()]
            })
            .collect();
        let start = CycleCurveStart {
            free: [0, 1],
            params: vec![-0.25, 1.0, 0.25],
            orbit,
            period: 2.0 * PI / (1.0 + 0.25 * 0.5),
            mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
            ntst,
            ncol,
        };
        let opts = Options {
            direction: -1.0,
            max_steps: 100,
            bounds: (-1.0, 2.0),
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = continue_lpc_curve(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        for w in b.points.windows(2) {
            assert!(
                w[1].alpha < w[0].alpha,
                "start {k}: a rises again: {} {}",
                w[0].alpha,
                w[1].alpha
            );
        }
        // Every point lies on the curve a = 2 r^2 (the orbit, then T and mu, in `u`).
        for p in &b.points {
            let r = p.u[..2 * (ntst * ncol + 1)]
                .chunks(2)
                .map(|u| u[0].hypot(u[1]))
                .fold(0.0, f64::max);
            assert!(
                (p.alpha - 2.0 * r * r).abs() < 1e-8,
                "start {k}: a = {} at r = {r}",
                p.alpha
            );
        }
        let last = b.points.last().unwrap().alpha;
        assert!(last.abs() < 0.02, "start {k}: ends at a = {last}");
        assert!(
            b.warnings.iter().any(|w| w.contains("zero amplitude")),
            "start {k}: {:?} {:?}",
            b.warnings,
            b.stop
        );
    }
}

/// The same for an NS curve, which ends at a point where two pairs are on the axis.
#[test]
fn an_ns_curve_ends_the_same_way_from_starts_that_differ_in_rounding() {
    let mut m = model("ns_zero");
    let ncol = 4;
    for (k, ntst) in (0..24_i32).flat_map(|k| [(k, 10), (k, 20)]) {
        let r = 0.5_f64.sqrt() * (1.0 + f64::from(k) * f64::EPSILON);
        let orbit: Vec<f64> = (0..=ntst * ncol)
            .flat_map(|j| {
                let a = 2.0 * PI * j as f64 / (ntst * ncol) as f64;
                [r * a.cos(), r * a.sin(), 0.0, 0.0]
            })
            .collect();
        let start = CycleCurveStart {
            free: [0, 1],
            params: vec![0.5, 0.5, 0.7],
            orbit,
            period: 2.0 * PI,
            mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
            ntst,
            ncol,
        };
        let opts = Options {
            direction: -1.0,
            max_steps: 100,
            bounds: (-1.0, 2.0),
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = continue_ns_curve(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        for w in b.points.windows(2) {
            assert!(
                w[1].alpha < w[0].alpha,
                "start {k}, NTST {ntst}: nu rises again: {} {}",
                w[0].alpha,
                w[1].alpha
            );
        }
        let last = b.points.last().unwrap().alpha;
        assert!(
            last.abs() < 0.02,
            "start {k}, NTST {ntst}: ends at nu = {last}"
        );
        assert!(
            b.warnings.iter().any(|w| w.contains("zero amplitude")),
            "start {k}, NTST {ntst}: {:?} {:?}",
            b.warnings,
            b.stop
        );
    }
}
