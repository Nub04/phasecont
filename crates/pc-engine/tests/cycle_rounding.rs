//! `periodic_orbit` where the tolerance of Newton's method is below what rounding allows.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load_in;
use pc_engine::{
    CollocationBasis, CycleSetup, CycleStart, Evaluator, HopfStart, ModelEval, Options, Point,
    build, continue_cycle, periodic_orbit,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

fn model(name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load_in("tests/models-cycles", name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

fn options() -> Options {
    Options {
        max_newton: 15,
        ..Options::default()
    }
}

/// At the period 2 pi 10^8 the last place of T is 1.2e-7, above the tolerance 1e-10 on the
/// update.
#[test]
fn a_long_period_orbit_converges_at_the_rounding_floor() {
    let mut m = model("slow_hopf");
    let r = 0.5_f64.sqrt();
    let orbit: Vec<f64> = (0..=80)
        .flat_map(|j| {
            let a = 2.0 * PI * f64::from(j) / 80.0;
            [1.001 * r * a.cos(), 1.001 * r * a.sin()]
        })
        .collect();
    let k = 1e-8;
    let setup = CycleSetup::new(0, vec![0.5, k], 20, 4, orbit, 2.0 * PI / k);
    let found = periodic_orbit(m.as_mut(), &setup, &options()).unwrap();
    let exact = 2.0 * PI / k;
    assert!(
        (found.period / exact - 1.0).abs() < 1e-7,
        "{}",
        found.period
    );
}

/// The values at the base points of a uniform mesh of `ntst` intervals of the orbit of
/// `p`, which has NCOL 4.
fn regrid(p: &Point, n: usize, ntst: usize) -> Vec<f64> {
    let basis = CollocationBasis::new(4).unwrap();
    let mut l = [0.0; 5];
    let mut out = Vec::new();
    for q in 0..=ntst * 4 {
        let t = q as f64 / (ntst * 4) as f64;
        let j = (0..p.mesh.len() - 1)
            .find(|&j| t <= p.mesh[j + 1])
            .unwrap_or(p.mesh.len() - 2);
        basis.values((t - p.mesh[j]) / (p.mesh[j + 1] - p.mesh[j]), &mut l);
        out.extend((0..n).map(|c| (0..5).map(|i| l[i] * p.u[(j * 4 + i) * n + c]).sum::<f64>()));
    }
    out
}

/// A Lorenz cycle of amplitude 0.05 next to the Hopf point, where the system is badly
/// conditioned and Newton's updates stop shrinking near 1e-9, on a mesh of 200 intervals.
#[test]
fn a_cycle_next_to_a_hopf_point_of_lorenz_converges_on_a_fine_mesh() {
    let mut m = model("lorenz");
    let u0 = vec![7.956019457871824, 7.956019457871824, 23.736842105263154];
    let params = vec![24.736842105263154, 10.0, 2.6666666666666665];
    let start = HopfStart {
        free: 0,
        params: params.clone(),
        u0,
        ntst: 40,
        ncol: 4,
    };
    let opts = Options {
        bounds: (10.0, 30.0),
        hmax: 1.0,
        max_steps: 6,
        ..Options::default()
    };
    let branch = continue_cycle(
        m.as_mut(),
        &CycleStart::Hopf(start),
        &opts,
        &AtomicBool::new(false),
        &mut |_| (),
    )
    .unwrap();
    let p = &branch.points[5];
    let mut params = params;
    params[0] = p.alpha;
    let period = p.u[p.u.len() - 1];
    let setup = CycleSetup::new(0, params, 200, 4, regrid(p, 3, 200), period);
    let found = periodic_orbit(m.as_mut(), &setup, &options()).unwrap();
    assert!(
        (found.period / period - 1.0).abs() < 1e-7,
        "{} against {period}",
        found.period
    );
}
