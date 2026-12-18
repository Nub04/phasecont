//! Floquet multipliers of the Hopf normal-form cycle at several parameter values (math
//! audit test C1).
//!
//! `hopf_c.ode` is `x' = al x - y + c x (x^2 + y^2)`, `y' = x + al y + c y (x^2 + y^2)`.
//! In polar form `r' = r (al + c r^2)`, `theta' = 1`. The cycle is `r^2 = -al/c` with
//! period `T = 2 pi`. Its multipliers are 1 (along the flow) and `exp(int_0^T d r'/d r dt)`,
//! with `d r'/d r = al + 3 c r^2 = al - 3 al = -2 al` on the cycle, so the other multiplier
//! is `exp(-4 pi al)` for every `c`. For `c < 0` the cycle exists for `al > 0` and is stable
//! (`mu < 1`); for `c > 0` it exists for `al < 0` and is unstable (`mu > 1`). The cycle
//! radius `sqrt(-al/c)` depends on `c`, the multiplier does not.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load;
use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

fn run(c: f64, direction: f64, bounds: (f64, f64)) -> Branch {
    let (model, info) = load("hopf_c");
    let mut m: Box<dyn ModelEval> = build(&model, &info, Evaluator::Jit).unwrap();
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, c],
        u0: vec![0.0, 0.0],
        ntst: 40,
        ncol: 4,
    });
    let o = Options {
        max_newton: 15,
        hmax: 0.05,
        bounds,
        direction,
        ..Options::default()
    };
    continue_cycle(m.as_mut(), &start, &o, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn check(c: f64, direction: f64, bounds: (f64, f64)) {
    let b = run(c, direction, bounds);
    assert!(b.warnings.is_empty(), "c={c}: {:?}", b.warnings);
    assert!(b.points.len() > 5, "c={c}: {} points", b.points.len());
    let (mut e_triv, mut e_mu, mut e_r, mut e_t) = (0.0_f64, 0.0_f64, 0.0_f64, 0.0_f64);
    let mut seen = (f64::INFINITY, f64::NEG_INFINITY);
    for pt in &b.points {
        let al = pt.alpha;
        assert_eq!(
            al.signum(),
            -c.signum(),
            "c={c}: alpha {al} on the wrong side"
        );
        seen = (seen.0.min(al), seen.1.max(al));
        assert_eq!(pt.eigenvalues.len(), 2);
        let d = |m: (f64, f64)| (m.0 - 1.0).hypot(m.1);
        let (a, z) = (pt.eigenvalues[0], pt.eigenvalues[1]);
        // Points of a branch list the multipliers by real part, descending. (`periodic_orbit`
        // lists the one closest to 1 first, which cycle_collocation.rs pins.)
        assert!(a.0 >= z.0, "c={c} al={al}: {a:?} {z:?}");
        let (triv, mu) = if d(a) <= d(z) { (a, z) } else { (z, a) };
        let want = (-4.0 * PI * al).exp();
        e_triv = e_triv.max(d(triv));
        e_mu = e_mu.max(((mu.0 - want) / want.max(1.0)).abs().max(mu.1.abs()));
        // The stability sign follows c: stable for c < 0, unstable for c > 0.
        assert_eq!(mu.0 < 1.0, c < 0.0, "c={c} al={al}: mu = {mu:?}");
        let pts = (pt.u.len() - 1) / 2;
        for k in (0..pts).step_by(4) {
            let r = pt.u[2 * k].hypot(pt.u[2 * k + 1]);
            e_r = e_r.max((r - (-al / c).sqrt()).abs());
        }
        e_t = e_t.max((pt.u[pt.u.len() - 1] - 2.0 * PI).abs());
    }
    println!(
        "c={c}: alpha in [{:.3}, {:.3}], |mu1-1| {e_triv:.2e}, mu2 {e_mu:.2e}, \
         radius {e_r:.2e}, period {e_t:.2e}",
        seen.0, seen.1
    );
    assert!(e_triv <= 1e-6, "c={c}: trivial multiplier {e_triv:e}");
    assert!(e_mu <= 1e-8, "c={c}: nontrivial multiplier {e_mu:e}");
    assert!(e_r <= 1e-10, "c={c}: radius {e_r:e}");
    assert!(e_t <= 1e-10, "c={c}: period {e_t:e}");
    // The branch covers alpha up to the bound on its side (|al| >= 0.1 at least).
    assert!(seen.1 - seen.0 >= 0.1, "c={c}: alpha range {seen:?}");
}

#[test]
fn stable_cycle_multiplier_is_exp_of_minus_four_pi_alpha() {
    check(-1.0, 1.0, (-0.5, 0.3));
    check(-2.0, 1.0, (-0.5, 0.3));
    check(-0.5, 1.0, (-0.5, 0.3));
}

#[test]
fn unstable_cycle_has_a_multiplier_above_one() {
    check(1.0, 1.0, (-0.3, 0.2));
    check(2.0, 1.0, (-0.3, 0.2));
}
