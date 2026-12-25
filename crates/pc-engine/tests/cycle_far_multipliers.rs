//! Cycles with multipliers that differ by many orders of magnitude. The monodromy matrix
//! holds the large one and loses the others in its rounding; the intervals do not.

mod common;

use common::load_in;
use pc_engine::{
    Branch, CycleSetup, CycleStart, Evaluator, HopfStart, Options, PdStart, build, continue_cycle,
};
use pc_ir::hostmath::exp;
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// The branch in the first parameter of the model `name` from the circle of radius `r` and
/// period `period` in its first two states, `place` giving the state at one point of it.
fn branch(
    name: &str,
    params: &[f64],
    period: f64,
    ntst: usize,
    place: impl Fn(f64, f64) -> Vec<f64>,
    opts: Options,
) -> Branch {
    let (model, info) = load_in("tests/models-cycles", name);
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let points = ntst * 4;
    let profile = (0..=points)
        .flat_map(|i| {
            let t = 2.0 * PI * i as f64 / points as f64;
            place(t.cos(), t.sin())
        })
        .collect();
    let start = CycleStart::Orbit(CycleSetup {
        free: 0,
        params: params.to_vec(),
        ntst,
        ncol: 4,
        profile,
        period,
    });
    let cancel = AtomicBool::new(false);
    continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap()
}

fn coupled() -> Branch {
    let opts = Options {
        bounds: (0.1, 0.35),
        hmax: 0.02,
        max_steps: 200,
        ..Options::default()
    };
    let r = 0.2_f64.sqrt();
    let place = |c: f64, s: f64| vec![r * c, r * s, 0.0, 0.0, 0.0];
    branch("spread_coupled", &[0.2, -100.0], PI, 40, place, opts)
}

#[test]
fn a_large_multiplier_does_not_hide_the_others() {
    let b = coupled();
    assert!(b.points.len() > 8, "{} points", b.points.len());
    for p in &b.points {
        assert_eq!(p.eigenvalues.len(), 5, "al={}: {:?}", p.alpha, b.warnings);
        let root = p.alpha.sqrt();
        let truth = [
            1.0,
            exp(-2.0 * p.alpha * PI),
            -exp(PI * (-0.5 + root)),
            -exp(PI * (-0.5 - root)),
        ];
        for want in truth {
            let near = p
                .eigenvalues
                .iter()
                .map(|e| (e.0 - want).hypot(e.1))
                .fold(f64::INFINITY, f64::min);
            assert!(near < 1e-6, "al={}: {want} in {:?}", p.alpha, p.eigenvalues);
        }
        assert!(p.eigenvalues[0].0 > 1e50, "{:?}", p.eigenvalues);
    }
    let pd: Vec<f64> = b
        .specials
        .iter()
        .filter(|s| s.label == "PD")
        .map(|s| s.point.alpha)
        .collect();
    assert_eq!(pd.len(), 1, "{pd:?}");
    assert!((pd[0] - 0.25).abs() < 1e-6, "{pd:?}");
}

/// exp(100 pi) is 2.7e136, and 40 intervals give 3e81: that one is off for the mesh, and
/// the run says so of it alone.
#[test]
fn the_large_multiplier_that_the_mesh_cannot_follow_is_named() {
    let b = coupled();
    let large: Vec<&String> = b
        .warnings
        .iter()
        .filter(|w| w.contains("a large Floquet multiplier is wrong"))
        .collect();
    assert_eq!(large.len(), 1, "{:?}", b.warnings);
    assert!(large[0].contains("Increase NTST"), "{}", large[0]);
    for w in &b.warnings {
        assert!(!w.contains("cannot give the Floquet"), "{w}");
        assert!(!w.contains("no trivial Floquet multiplier"), "{w}");
    }
}

/// A planar cycle keeps 1 and exp of the integral of the trace where its matrix fails. The
/// mesh is not what fails there, so the warning does not send the reader to NTST.
#[test]
fn a_planar_cycle_too_wide_for_its_matrix_is_not_sent_to_a_finer_mesh() {
    let opts = Options {
        bounds: (0.9, 1.1),
        hmax: 0.05,
        max_steps: 10,
        ..Options::default()
    };
    let place = |c: f64, s: f64| vec![c + s, s];
    let b = branch("spread_planar", &[1.0, 3.0], 2.0 * PI, 60, place, opts);
    assert!(b.points.len() > 3, "{} points", b.points.len());
    for p in &b.points {
        let d = exp(12.0 * PI * p.alpha);
        let near = |want: f64| {
            p.eigenvalues
                .iter()
                .any(|e| (e.0 - want).hypot(e.1) <= 1e-3 * want)
        };
        assert!(near(1.0) && near(d), "al={}: {:?}", p.alpha, p.eigenvalues);
    }
    for w in &b.warnings {
        assert!(!w.contains("too coarse"), "{w}");
    }
}

/// Six multipliers from 1e-300 to 4e13, three of them of nearly the same modulus. The
/// steps over the intervals have to end, or the run shows the noise of the product.
#[test]
fn a_multiplier_of_zero_beside_three_on_the_unit_circle_is_found() {
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![0.0; 6],
        ntst: 100,
        ncol: 4,
    });
    let (model, info) = load_in("tests/models-cycles", "spread_mixed");
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax: 0.1,
        max_steps: 6,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
    assert!(b.points.len() > 5, "{} points", b.points.len());
    for p in &b.points {
        assert_eq!(p.eigenvalues.len(), 6, "al={}: {:?}", p.alpha, b.warnings);
        let truth = [
            (1.0, 1e-9),
            (exp(-4.0 * PI * p.alpha), 1e-6),
            (-exp(-0.004 * PI), 1e-6),
            (-exp(6.0 * PI), 1e2),
            (exp(10.0 * PI), 1e7),
            (0.0, 1e-100),
        ];
        for (want, tol) in truth {
            let near = p
                .eigenvalues
                .iter()
                .map(|e| (e.0 - want).hypot(e.1))
                .fold(f64::INFINITY, f64::min);
            assert!(near <= tol, "al={}: {want} in {:?}", p.alpha, p.eigenvalues);
        }
    }
}

/// At a PD point beside a multiplier of 8e81 the eigenfunction of -1 cannot be run forward
/// from its value at 0. The period-doubled branch still starts there.
#[test]
fn a_period_doubled_branch_starts_beside_a_large_multiplier() {
    let b = coupled();
    let pd = b
        .specials
        .iter()
        .find(|s| s.label == "PD")
        .expect("a PD point");
    let (model, info) = load_in("tests/models-cycles", "spread_coupled");
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let params = [pd.point.alpha, -100.0];
    let start = CycleStart::Pd(PdStart::from_point(0, &params, &pd.point, 80, 4));
    let opts = Options {
        bounds: (0.1, 0.45),
        hmax: 0.05,
        max_steps: 6,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
    assert!(
        b.points.len() > 3,
        "{} points: {:?}",
        b.points.len(),
        b.warnings
    );
    for p in &b.points {
        let period = p.u.last().unwrap();
        assert!(
            (period - 2.0 * PI).abs() < 1e-3,
            "al={}: T = {period}",
            p.alpha
        );
    }
    let size = |i: usize| {
        let u = &b.points[i].u;
        u[..u.len() - 1]
            .as_chunks::<5>()
            .0
            .iter()
            .map(|c| c[2].abs())
            .fold(0.0, f64::max)
    };
    assert!(size(2) > 2.0 * size(0), "{} {}", size(0), size(2));
}

/// Where the large multiplier reaches the eigenvector of -1, the matrix holds neither that
/// multiplier nor the eigenvector. A PD point is not reported as none, and the doubled
/// branch is the same one at every size of the large multiplier.
#[test]
fn a_pd_start_does_not_take_the_rounding_of_a_large_multiplier() {
    let cancel = AtomicBool::new(false);
    let (model, info) = load_in("tests/models-cycles", "spread_turned");
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    for k in [-8.0, -10.0, -20.0] {
        let r = 0.2_f64.sqrt();
        let profile = (0..=160)
            .flat_map(|i| {
                let t = 2.0 * PI * f64::from(i) / 160.0;
                [r * t.cos(), r * t.sin(), 0.0, 0.0, 0.0]
            })
            .collect();
        let start = CycleStart::Orbit(CycleSetup {
            free: 0,
            params: vec![0.2, k],
            ntst: 40,
            ncol: 4,
            profile,
            period: PI,
        });
        let opts = Options {
            bounds: (0.1, 0.35),
            hmax: 0.02,
            max_steps: 200,
            ..Options::default()
        };
        let b = continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        let pd = b
            .specials
            .iter()
            .find(|s| s.label == "PD")
            .expect("a PD point");
        let start = CycleStart::Pd(PdStart::from_point(
            0,
            &[pd.point.alpha, k],
            &pd.point,
            80,
            4,
        ));
        let opts = Options {
            bounds: (0.1, 0.45),
            hmax: 0.05,
            max_steps: 4,
            ..Options::default()
        };
        let b = continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        assert!(
            !b.warnings.iter().any(|w| w.contains("not a PD point")),
            "k={k}: {:?}",
            b.warnings
        );
        let first = &b.points[0];
        let period = first.u.last().unwrap();
        assert!((period - 2.0 * PI).abs() < 1e-3, "k={k}: T = {period}");
        assert!(
            (first.alpha - 0.250_039_852_274).abs() < 1e-9,
            "k={k}: al = {}",
            first.alpha
        );
    }
}

/// The coefficient of an NS point needs the argument of the critical pair, which the
/// matrix does not hold beside a large multiplier.
#[test]
fn the_torus_coefficient_beside_a_large_multiplier_is_that_of_a_small_one() {
    let (model, info) = load_in("tests/models-cycles", "spread_ns");
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let cancel = AtomicBool::new(false);
    let coefficients = [-1.0, -10.0, -20.0].map(|k| {
        let r = 0.2_f64.sqrt();
        let profile = (0..=160)
            .flat_map(|i| {
                let t = 2.0 * PI * f64::from(i) / 160.0;
                [r * t.cos(), r * t.sin(), 0.0, 0.0, 0.0]
            })
            .collect();
        let start = CycleStart::Orbit(CycleSetup {
            free: 0,
            params: vec![0.2, k],
            ntst: 40,
            ncol: 4,
            profile,
            period: PI,
        });
        let opts = Options {
            bounds: (0.1, 0.35),
            hmax: 0.02,
            max_steps: 200,
            ..Options::default()
        };
        let b = continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        let ns = b
            .specials
            .iter()
            .find(|s| s.label == "NS")
            .expect("an NS point");
        ns.extras
            .coefficient
            .unwrap_or_else(|| panic!("k={k}: {:?}", b.warnings))
    });
    for c in &coefficients[1..] {
        assert!((c - coefficients[0]).abs() < 1e-7, "{coefficients:?}");
    }
}
