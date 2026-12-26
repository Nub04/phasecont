//! Homoclinic runs: a start mesh that does not resolve the orbit, and an eigenvalue of the
//! saddle that passes zero, and test functions that are zero along the whole curve.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::{gauss, load_in, plane_orbit};
use pc_engine::{
    Branch, Evaluator, HOM_CURVE_LABELS, HomStart, HomStartKind, ModelEval, Options, StopReason,
    build, continue_hom_curve,
};
use std::sync::atomic::AtomicBool;

fn model_of(dir: &str, name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load_in(dir, name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

fn model(name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load_in("tests/models-cycles", name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

/// The loop x = 1.5 sech^2(t / 2) of mel.ode on a uniform mesh of `period`.
fn mel_loop(period: f64, ntst: usize, ncol: usize) -> Vec<f64> {
    (0..=ntst * ncol)
        .flat_map(|k| {
            let t = period * (k as f64 / (ntst * ncol) as f64 - 0.5);
            let s = 1.0 / (t / 2.0).cosh().powi(2);
            [1.5 * s, -1.5 * s * (t / 2.0).tanh()]
        })
        .collect()
}

fn hom_run(m: &mut dyn ModelEval, start: HomStart, opts: &Options) -> Branch {
    let cancel = AtomicBool::new(false);
    continue_hom_curve(m, &start, opts, &cancel, &mut |_| ()).unwrap()
}

/// On a mesh of 40 uniform intervals over T = 500 the pulse of the loop lies in one
/// interval. The first points have to be on the curve all the same: for small mu2 it is
/// mu1 = -(6/7) mu2 (1 + O(mu2)). The units of the state change neither.
#[test]
fn a_hom_start_adapts_its_mesh_to_the_orbit() {
    for (period, name, unit) in [
        (200.0, "mel", 1.0),
        (500.0, "mel", 1.0),
        (200.0, "mel_small", 1e-3),
    ] {
        let mut m = model(name);
        let mut params = vec![0.0, 0.0];
        params.resize(if name == "mel" { 2 } else { 3 }, unit);
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [0, 1],
            params,
            orbit: mel_loop(period, 40, 4).iter().map(|v| unit * v).collect(),
            period,
            mesh: None,
            ntst: 40,
            ncol: 4,
            inclination_flips: false,
        };
        let opts = Options {
            direction: -1.0,
            max_steps: 12,
            hmax: 0.05,
            bounds: (-0.3, 0.3),
            ..Options::default()
        };
        let b = hom_run(m.as_mut(), start, &opts);
        let mut checked = 0;
        for (k, p) in b.points.iter().enumerate() {
            let (mu1, mu2) = (p.u[p.u.len() - 1], p.alpha);
            if mu2.abs() > 1e-3 && mu2.abs() < 0.02 {
                let e = (mu1 + 6.0 / 7.0 * mu2) / mu1;
                assert!(
                    e.abs() < 5e-3,
                    "{name}, T = {period}, point {k}: mu1 {mu1}, off by {e:e}"
                );
                checked += 1;
            }
        }
        assert!(
            checked >= 2,
            "{name}, T = {period}: {checked} points near the start"
        );
    }
}

/// The rounding of the terms of an equation is above TolF once the states are near 1e3. The
/// curve is the one of unit 1, and no tolerance has to be raised to follow it. The steps are
/// lengths in the units of the states.
#[test]
fn a_hom_curve_does_not_depend_on_the_units_of_large_states() {
    let end = |unit: f64| {
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [0, 1],
            params: vec![0.0, 0.0, unit],
            orbit: mel_loop(30.0, 60, 4).iter().map(|v| unit * v).collect(),
            period: 30.0,
            mesh: None,
            ntst: 60,
            ncol: 4,
            inclination_flips: false,
        };
        let opts = Options {
            h0: 0.01 * unit,
            hmax: 0.1 * unit,
            bounds: (-0.1, 0.1),
            ..Options::default()
        };
        let b = hom_run(model("mel_small").as_mut(), start, &opts);
        assert_eq!(b.stop, StopReason::Bounds, "unit {unit:e}");
        let last = b.points.last().unwrap();
        assert!((last.alpha - 0.1).abs() < 1e-9, "unit {unit:e}");
        last.u[last.u.len() - 1]
    };
    let want = end(1.0);
    for unit in [1e3, 3e3, 1e4, 1e6] {
        let got = end(unit);
        assert!(
            (got - want).abs() < 1e-7 * want.abs(),
            "unit {unit:e}: {got} against {want}"
        );
    }
}

fn labels(b: &Branch, label: &str) -> Vec<f64> {
    b.specials
        .iter()
        .filter(|s| s.label == label)
        .map(|s| s.point.alpha)
        .collect()
}

/// Sandstede's loop in the plane z = 0 while the eigenvalue c of the z direction passes 0:
/// ZES from below and ZEU from above are reported, then the run ends with the counts.
#[test]
fn a_hom_run_labels_a_zero_eigenvalue_of_the_saddle() {
    for (c0, direction, label) in [(-0.5, 1.0, "ZES"), (0.5, -1.0, "ZEU")] {
        let mut m = model_of("tests/models", "sandstede");
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [4, 2],
            params: vec![-0.25, 1.0, c0, 0.0, 0.0, 0.0, 0.0, 0.0],
            orbit: plane_orbit(-0.25, 1.0, 20.0, 60, 4, 1),
            period: 20.0,
            mesh: None,
            ntst: 60,
            ncol: 4,
            inclination_flips: false,
        };
        let opts = Options {
            direction,
            max_newton: 15,
            hmax: 0.05,
            bounds: (-0.6, 0.6),
            ..Options::default()
        };
        let b = hom_run(m.as_mut(), start, &opts);
        let at = labels(&b, label);
        assert!(
            at.len() == 1 && at[0].abs() < 1e-6,
            "{label}: {at:?}, stop {:?}",
            b.stop
        );
        assert!(
            matches!(&b.stop, StopReason::Error(e) if e.to_string().contains("the saddle changed")),
            "{:?}",
            b.stop
        );
    }
}

/// HOM tests that vanish along the whole curve place no labels and say so once.
#[test]
fn a_hom_test_that_is_zero_everywhere_places_no_labels() {
    // Sandstede's model at a = 0: the eigenvalues are +-b, so NSA is 0 for every b.
    let mut m = model_of("tests/models", "sandstede");
    let start = HomStart {
        kind: HomStartKind::Orbit,
        free: [4, 1],
        params: vec![0.0, 1.0, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        orbit: plane_orbit(0.0, 1.0, 20.0, 60, 4, 1),
        period: 20.0,
        mesh: None,
        ntst: 60,
        ncol: 4,
        inclination_flips: false,
    };
    let opts = Options {
        max_newton: 15,
        hmax: 0.02,
        max_steps: 40,
        bounds: (0.5, 1.5),
        ..Options::default()
    };
    let b = hom_run(m.as_mut(), start, &opts);
    assert!(b.points.len() > 10, "{:?}", b.stop);
    assert_eq!(labels(&b, "NSA"), Vec::<f64>::new());
    assert!(
        b.warnings
            .iter()
            .any(|w| w.starts_with("NSA cannot be told from rounding")),
        "{:?}",
        b.warnings
    );

    // The loop in mixed coordinates, with OFS or BLS zero everywhere.
    let mixes = [
        (
            "mixed_ofs",
            "OFS",
            -0.9,
            (-0.95, -0.25),
            [
                [
                    1.5046379267051435,
                    0.4193940487010186,
                    -0.46841247762140586,
                    -0.3001359816384291,
                ],
                [
                    0.14514526897221955,
                    1.189459303564189,
                    -0.3622507932050714,
                    0.08457480712266856,
                ],
                [
                    0.418069745621353,
                    0.22323860542450502,
                    0.6973680616697188,
                    -0.3446418299727395,
                ],
                [
                    0.16055420394036593,
                    0.35232741775530996,
                    -0.04974135569170836,
                    1.1000368201747692,
                ],
            ],
        ),
        (
            "mixed_bls",
            "BLS",
            -0.6,
            (-0.9, -0.3),
            [
                [
                    1.5130184242837588,
                    0.3872352439915129,
                    -0.2818025114438908,
                    -0.1931521898243557,
                ],
                [
                    -0.1443681574568739,
                    1.069996566979253,
                    0.3443906892146791,
                    0.31229722948932936,
                ],
                [
                    0.10248815971163568,
                    0.3070495576601344,
                    0.8335831450667962,
                    0.23557972519032344,
                ],
                [
                    0.08164188788570799,
                    0.013492880106952538,
                    0.042349104911274235,
                    0.7978825480163355,
                ],
            ],
        ),
    ];
    for (name, label, c, bounds, rows) in mixes {
        let plane = plane_orbit(-0.25, 1.0, 20.0, 60, 4, 2);
        let matrix: Vec<f64> = rows.iter().flatten().copied().collect();
        let orbit: Vec<f64> = plane
            .chunks(4)
            .flat_map(|x| gauss(matrix.clone(), x.to_vec()).0)
            .collect();
        let mut m = model(name);
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [2, 3],
            params: vec![-0.25, 1.0, 0.0, c],
            orbit,
            period: 20.0,
            mesh: None,
            ntst: 60,
            ncol: 4,
            inclination_flips: false,
        };
        let opts = Options {
            max_newton: 15,
            hmax: 0.05,
            bounds,
            ..Options::default()
        };
        let b = hom_run(m.as_mut(), start, &opts);
        assert!(b.points.len() > 5, "{name}: {:?}", b.stop);
        assert_eq!(labels(&b, label), Vec::<f64>::new(), "{name}");
        assert!(
            b.warnings
                .iter()
                .any(|w| w.starts_with(label) && w.contains("cannot be told from rounding")),
            "{name}: {:?}",
            b.warnings
        );
    }
    assert_eq!(HOM_CURVE_LABELS[0], "NSA");
}
