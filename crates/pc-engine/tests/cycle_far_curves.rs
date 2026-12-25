//! Curves of cycles with one multiplier near 4.4e13. The product of the interval matrices
//! holds that one and loses the trivial ones and the critical ones in its rounding, so the
//! codim-2 points of the curve stand at a wrong parameter. The models have the curve at
//! mu = 0 and the point at nu = 0.

mod common;

use common::load_in;
use pc_engine::{
    Branch, CycleCurveStart, Evaluator, Options, build, continue_lpc_curve, continue_ns_curve,
    continue_pd_curve,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// The curve of the model `name` from mu = 0, nu = -0.3, on the cycle z(t) = c0 cos 2t +
/// c1 sin 2t of period pi. `more` holds the parameters after mu and nu.
fn curve(name: &str, c0: &[f64], c1: &[f64], more: &[f64]) -> Branch {
    let (model, info) = load_in("tests/models-cycles", name);
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let (ntst, ncol) = (20, 4);
    let points = ntst * ncol;
    let orbit = (0..=points)
        .flat_map(|i| {
            let t = 2.0 * PI * i as f64 / points as f64;
            c0.iter()
                .zip(c1)
                .map(move |(a, b)| a * t.cos() + b * t.sin())
        })
        .collect();
    let start = CycleCurveStart {
        free: [0, 1],
        params: [&[0.0, -0.3], more].concat(),
        orbit,
        period: PI,
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    };
    let opts = Options {
        hmax: 0.05,
        max_steps: 400,
        bounds: (-0.35, 0.3),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let run = match name {
        "spread_fold" => continue_lpc_curve,
        "spread_flip" => continue_pd_curve,
        _ => continue_ns_curve,
    };
    run(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap()
}

/// The point `label` is at nu = 0, and at every point the mean of the `trivial` multipliers
/// nearest 1 is 1.
fn check(branch: &Branch, label: &str, trivial: usize) {
    assert!(branch.points.len() > 8, "{} points", branch.points.len());
    for p in &branch.points {
        let mut near: Vec<(f64, f64)> = p.eigenvalues.clone();
        near.sort_by(|a, b| (a.0 - 1.0).hypot(a.1).total_cmp(&(b.0 - 1.0).hypot(b.1)));
        let sum: f64 = near[..trivial].iter().map(|e| e.0 - 1.0).sum();
        assert!(
            (sum / trivial as f64).abs() < 1e-6,
            "nu={}: {:?}",
            p.alpha,
            p.eigenvalues
        );
    }
    let at: Vec<f64> = branch
        .specials
        .iter()
        .filter(|s| s.label == label)
        .map(|s| s.point.alpha)
        .collect();
    assert!(
        at.len() == 1 && at[0].abs() < 1e-6,
        "{label} at {at:?}: {:?}",
        branch.warnings
    );
    assert!(branch.warnings.is_empty(), "{:?}", branch.warnings);
}

#[test]
fn a_fold_flip_point_on_an_lpc_curve_is_where_it_belongs() {
    let c0 = [
        0.9437101749487763,
        -0.08330894107581115,
        -0.12271181861166776,
        -0.17449845765879357,
        -0.23866885821718867,
    ];
    let c1 = [
        -0.08330894107581109,
        0.8767027672077995,
        -0.18161349154526832,
        -0.2582577173350145,
        -0.3532299101614393,
    ];
    check(&curve("spread_fold", &c0, &c1, &[]), "LPPD", 2);
}

/// The first two columns of the reflection in spread_flip.ode and spread_torus.ode.
const C0: [f64; 7] = [
    0.9831142120922505,
    -0.024990966103469358,
    -0.03681101763889405,
    -0.052345942514023636,
    -0.07159574072885815,
    -0.09456041228339755,
    -0.12123995717764185,
];
const C1: [f64; 7] = [
    -0.0249909661034693,
    0.9630133701668654,
    -0.0544803061055632,
    -0.07747199492075499,
    -0.10596169627871006,
    -0.13994941017942839,
    -0.17943513662290997,
];

#[test]
fn a_flip_torus_point_on_a_pd_curve_is_where_it_belongs() {
    check(&curve("spread_flip", &C0, &C1, &[]), "PDNS", 1);
}

#[test]
fn a_flip_torus_point_on_an_ns_curve_is_where_it_belongs() {
    check(&curve("spread_torus", &C0, &C1, &[10.0]), "PDNS", 1);
}

/// With the multiplier exp(100 pi) = 2.7e136 the eigenvalues of the product have no torus
/// pair near the unit circle, and the curve did not start.
#[test]
fn an_ns_curve_starts_beside_a_multiplier_of_1e136() {
    check(&curve("spread_torus", &C0, &C1, &[100.0]), "PDNS", 1);
}
