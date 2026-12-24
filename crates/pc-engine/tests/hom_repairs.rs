//! Homoclinic runs: a start mesh that does not resolve the orbit, and an eigenvalue of the
//! saddle that passes zero.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::{load_in, plane_orbit};
use pc_engine::{
    Branch, Evaluator, HomStart, HomStartKind, ModelEval, Options, StopReason, build,
    continue_hom_curve,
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
/// mu1 = -(6/7) mu2 (1 + O(mu2)).
#[test]
fn a_hom_start_adapts_its_mesh_to_the_orbit() {
    for period in [200.0, 500.0] {
        let mut m = model("mel");
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [0, 1],
            params: vec![0.0, 0.0],
            orbit: mel_loop(period, 40, 4),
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
                    "T = {period}, point {k}: mu1 {mu1}, off by {e:e}"
                );
                checked += 1;
            }
        }
        assert!(
            checked >= 2,
            "T = {period}: {checked} points near the start"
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
