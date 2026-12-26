//! A delay Hopf curve whose first Lyapunov coefficient is zero everywhere: the values along it
//! are rounding noise, which makes no `GH` point (SPEC section 8g-2, "Zero to rounding").
//!
//! In `x' = -(a + y) x - b x(t - tau)`, `y' = a - y^2` the equilibrium is `x = 0`,
//! `y = sqrt(a)`, and the critical eigenvector lies in `x`, where the equation is linear for
//! the fixed `y`: `l1 = 0` exactly.

use pc_engine::{
    DdeHopfBranch, DdeHopfSetup, DdeModel, Evaluator, Options, build_dde,
    dde_continue_hopf_with_lyapunov,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

const FLAT_WARNING: &str = "the first Lyapunov coefficient cannot be told from rounding at any \
     point of this curve, so no GH point can be placed on it; where it should not be zero, write the \
     model in coordinates in which its terms are smaller";

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The curve in `(a, tau)` at `b = 3` with the states times `s` and the time divided by
/// `unit`, so that the rates carry the factor `rate = 10 / unit`.
fn curve(s: f64, rate: f64) -> DdeHopfBranch {
    let src = format!(
        "par a=1, b=3, tau=1\nx'={rate:e}*(-(a+y/{s:e})*x-b*delay(x,tau))\n\
         y'={rate:e}*(a-(y/{s:e})^2)*{s:e}\ndone\n"
    );
    // At a = 1: lambda = -rate (2 + 3 exp(-lambda tau)).
    let omega = rate * 5f64.sqrt();
    let tau = (-2.0 / 3.0_f64).acos() / omega;
    let setup = DdeHopfSetup {
        free: [0, 2],
        params: vec![1.0, 3.0, tau],
        x0: vec![0.0, s],
        omega,
    };
    let opts = Options {
        hmax: 0.05,
        max_steps: 100,
        bounds: (0.01 * tau, 30.0 * tau),
        ..Options::default()
    };
    dde_continue_hopf_with_lyapunov(&mut dde(&src), &setup, &opts, &AtomicBool::new(false))
        .unwrap_or_else(|e| panic!("s = {s:e}, rate = {rate:e}: {e}"))
}

#[test]
fn a_first_lyapunov_coefficient_that_is_zero_everywhere_makes_no_gh() {
    for s in [1.0, 1e-3, 1e3] {
        for rate in [10.0, 1.0, 0.1] {
            let b = curve(s, rate);
            let at = format!("s = {s:e}, rate = {rate:e}");
            assert!(b.points.len() > 20, "{at}: {}", b.points.len());
            let top = b
                .points
                .iter()
                .filter_map(|p| p.l1)
                .fold(0.0_f64, |m, l| m.max(l.abs()));
            assert!(top < 1e-20 * rate * rate, "{at}: l1 up to {top:e}");
            let labels: Vec<&str> = b.specials.iter().map(|s| s.label).collect();
            assert!(!labels.contains(&"GH"), "{at}: {labels:?}");
            assert!(
                b.warnings.iter().any(|w| w == FLAT_WARNING),
                "{at}: {:?}",
                b.warnings
            );
        }
    }
}

/// The Bautin form in the coordinates `x`, `y + k x^2`, whose `GH` point is at `b2 = 0`, beside
/// a delayed equation of its own. `l1` has the sign of `b2`. A large `k` makes the terms of
/// `l1` cancel, and the values beside the `GH` point fall below their rounding.
fn bautin(k: f64) -> DdeHopfBranch {
    let src = format!(
        "par b1=0, b2=-0.5, k={k:e}\nx2=y-k*x^2\nr2=x^2+x2^2\n\
         f1=b1*x-x2+b2*x*r2+x*r2^2\nx'=f1\ny'=x+b1*x2+b2*x2*r2+x2*r2^2+2*k*x*f1\n\
         w'=-w+0.5*delay(w,1)\ndone\n"
    );
    let setup = DdeHopfSetup {
        free: [0, 1],
        params: vec![0.0, -0.52, k],
        x0: vec![0.0, 0.0, 0.0],
        omega: 1.0,
    };
    let opts = Options {
        hmax: 0.05,
        max_steps: 60,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    dde_continue_hopf_with_lyapunov(&mut dde(&src), &setup, &opts, &AtomicBool::new(false))
        .unwrap_or_else(|e| panic!("k = {k:e}: {e}"))
}

/// The values beside the `GH` point are zero to rounding, the ones far from it are not: the
/// stretch lies between a negative and a positive value and holds the one `GH` point.
#[test]
fn a_gh_point_among_values_that_are_zero_to_rounding_is_kept() {
    for (k, near) in [
        (10.0, 1e-8),
        (1.5e5, 1e-3),
        (2e5, 1e-3),
        (5e5, 1e-2),
        (1e6, 1e-1),
        (3e6, 5e-1),
    ] {
        let b = bautin(k);
        let found: Vec<_> = b.specials.iter().filter(|s| s.label == "GH").collect();
        let [gh] = found[..] else {
            panic!("k = {k:e}: {} GH, {:?}", found.len(), b.warnings);
        };
        // alpha[1] is b2, and the true point is at b2 = 0.
        assert!(gh.alpha[1].abs() < near, "k = {k:e}: b2 = {}", gh.alpha[1]);
        let (before, after) = (&b.points[gh.index - 1], &b.points[gh.index]);
        assert!(before.alpha[1] <= gh.alpha[1] && gh.alpha[1] <= after.alpha[1]);
        assert!(b.warnings.is_empty(), "k = {k:e}: {:?}", b.warnings);
    }
}
