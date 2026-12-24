//! Floquet multipliers of delay cycles whose history is stiff on the mesh, that is where a
//! mesh interval is long against a delay (SPEC section 8m). Every expected value is a root of
//! a characteristic equation, computed here.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeFloquet, DdeFloquetOptions, DdeModel, Evaluator, Options,
    build_dde, dde_correct_cycle, dde_floquet_multipliers,
};
use pc_ode::{MapLoader, Severity, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// The Stuart-Landau pair with the cycle `(cos t, sin t)`, `T = 2 pi`. Its multipliers are 1
/// and `e^(-4 pi)`, and the other states do not act on it.
const PAIR: &str = "y1'=y1-y2-y1*(y1^2+y2^2)\ny2'=y1+y2-y2*(y1^2+y2^2)\n";

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let errs: Vec<_> = l
        .diagnostics
        .iter()
        .filter(|d| d.severity == Severity::Error)
        .collect();
    assert!(errs.is_empty(), "check errors: {errs:?}\n{src}");
    build_dde(&l.expanded, &l.info, Evaluator::Jit).unwrap_or_else(|e| panic!("{e}\n{src}"))
}

/// A model and its orbit: `rest` states that stay 0, followed by the pair.
struct Case {
    src: String,
    params: Vec<f64>,
    /// The number of states that stay 0; they come before the pair.
    rest: usize,
    period: f64,
    ntst: usize,
    ncol: usize,
}

impl Case {
    fn run(&self, nhist: usize) -> DdeFloquet {
        let mut m = dde(&self.src);
        let n = self.rest + 2;
        let nq = self.ntst * self.ncol;
        let mut profile = Vec::with_capacity(n * (nq + 1));
        for q in 0..=nq {
            let s = q as f64 / nq as f64;
            profile.extend(std::iter::repeat_n(0.0, self.rest));
            profile.push((2.0 * PI * s).cos());
            profile.push((2.0 * PI * s).sin());
        }
        let setup = DdeCycleSetup {
            params: self.params.clone(),
            free: 0,
            ntst: self.ntst,
            ncol: self.ncol,
        };
        let cancel = AtomicBool::new(false);
        let opts = Options {
            max_newton: 30,
            ..Options::default()
        };
        let c = dde_correct_cycle(
            &mut m,
            &setup,
            &DdeCycleStart {
                profile,
                period: self.period,
            },
            &opts,
            &cancel,
        )
        .unwrap();
        let cycle = DdeCycleStart {
            profile: c.profile,
            period: c.period,
        };
        let count = n * (nhist + 1);
        dde_floquet_multipliers(
            &mut m,
            &setup,
            &cycle,
            &DdeFloquetOptions { nhist, count },
            &cancel,
        )
        .unwrap()
    }
}

/// The distance from `w` to the nearest multiplier.
fn miss(f: &DdeFloquet, w: (f64, f64)) -> f64 {
    f.multipliers
        .iter()
        .map(|z| (z.0 - w.0).hypot(z.1 - w.1))
        .fold(f64::INFINITY, f64::min)
}

/// The multipliers without the one nearest to each entry of `known`, as moduli, largest
/// first.
fn others(f: &DdeFloquet, known: &[(f64, f64)]) -> Vec<f64> {
    let mut all = f.multipliers.clone();
    for &w in known {
        let near = (0..all.len())
            .min_by(|&i, &j| {
                (all[i].0 - w.0)
                    .hypot(all[i].1 - w.1)
                    .total_cmp(&(all[j].0 - w.0).hypot(all[j].1 - w.1))
            })
            .unwrap();
        all.remove(near);
    }
    let mut v: Vec<f64> = all.iter().map(|z| z.0.hypot(z.1)).collect();
    v.sort_by(|a, b| b.total_cmp(a));
    v
}

/// The real root of `l = abar + sum_k c_k exp(-l tau_k)` with `c_k >= 0`, the rightmost root,
/// by bisection: the difference of the two sides grows with `l`.
fn real_root(abar: f64, terms: &[(f64, f64)]) -> f64 {
    let f = |l: f64| l - abar - terms.iter().map(|&(c, t)| c * (-l * t).exp()).sum::<f64>();
    let (mut lo, mut hi) = (
        abar - 1.0,
        abar + 1.0 + terms.iter().map(|t| t.0).sum::<f64>(),
    );
    while f(lo) > 0.0 {
        lo -= 1.0;
    }
    loop {
        let mid = 0.5 * (lo + hi);
        if mid <= lo || mid >= hi {
            return mid;
        }
        if f(mid) < 0.0 {
            lo = mid;
        } else {
            hi = mid;
        }
    }
}

/// `x' = -x + c delay(x, tau)` beside the pair. The multipliers of `x` are `e^(2 pi l)` for
/// the roots of `l + 1 = c e^(-l tau)`.
fn scalar(c: f64, tau: f64, ntst: usize, ncol: usize) -> Case {
    Case {
        src: format!("par c={c:?}, tau={tau:?}\nx'=-x+c*delay(x,tau)\n{PAIR}done\n"),
        params: vec![c, tau],
        rest: 1,
        period: 2.0 * PI,
        ntst,
        ncol,
    }
}

/// The delay is short against the mesh interval `2 pi / 20 = 0.314`. A method that is not
/// L-stable leaves history multipliers of modulus up to 0.97 here.
#[test]
fn short_delay_has_no_spurious_multipliers() {
    let trivial = [(1.0, 0.0), ((-4.0 * PI).exp(), 0.0)];
    for c in [0.0, 0.5] {
        for (tau, nhist) in [
            (1.0, 16),
            (0.3, 16),
            (0.3, 32),
            (0.1, 16),
            (0.1, 32),
            (0.01, 4),
            (0.01, 16),
            (0.01, 32),
            (0.001, 32),
            (1e-6, 16),
            (1e-9, 32),
        ] {
            let w = ((2.0 * PI * real_root(-1.0, &[(c, tau)])).exp(), 0.0);
            let f = scalar(c, tau, 20, 4).run(nhist);
            let tag = format!("c={c} tau={tau} nhist={nhist}");
            assert!(
                miss(&f, w) <= 1e-9,
                "{tag}: {w:?} missed by {:e}",
                miss(&f, w)
            );
            let rest = others(&f, &[trivial[0], trivial[1], w]);
            assert!(rest[0] <= 3e-3, "{tag}: spurious multiplier {:e}", rest[0]);
            assert!(f.trivial_error <= 1e-9, "{tag}: {:e}", f.trivial_error);
        }
    }
}

/// The delay is 1 and the period `2 pi / w` is long, so the mesh interval is long against it.
#[test]
fn long_period_has_no_spurious_multipliers() {
    for w in [1.0, 0.1, 0.02] {
        let case = Case {
            src: format!(
                "par w={w:?}, c=0.5\nx'=w*(-x+c*delay(x,1))\ny1'=w*(y1-y2-y1*(y1^2+y2^2))\n\
                 y2'=w*(y1+y2-y2*(y1^2+y2^2))\ndone\n"
            ),
            params: vec![w, 0.5],
            rest: 1,
            period: 2.0 * PI / w,
            ntst: 20,
            ncol: 4,
        };
        let want = ((real_root(-w, &[(0.5 * w, 1.0)]) * 2.0 * PI / w).exp(), 0.0);
        let f = case.run(16);
        assert!(
            miss(&f, want) <= 1e-9,
            "w={w}: missed by {:e}",
            miss(&f, want)
        );
        let rest = others(&f, &[(1.0, 0.0), ((-4.0 * PI).exp(), 0.0), want]);
        assert!(rest[0] <= 3e-3, "w={w}: spurious multiplier {:e}", rest[0]);
    }
}

/// A delay term that has no effect: the pair alone has multipliers, and every other one is 0.
#[test]
fn a_delay_without_effect_leaves_only_the_cycle() {
    for tau in [0.001, 0.3, 2.0 * PI, 9.0] {
        let case = Case {
            src: format!(
                "par mu=1, tau={tau:?}\ny1'=mu*y1-y2-y1*(y1^2+y2^2)+0*delay(y1,tau)\n\
                 y2'=y1+y2-y2*(y1^2+y2^2)\ndone\n"
            ),
            params: vec![1.0, tau],
            rest: 0,
            period: 2.0 * PI,
            ntst: 20,
            ncol: 4,
        };
        let f = case.run(16);
        let want = [(1.0, 0.0), ((-4.0 * PI).exp(), 0.0)];
        assert!(
            miss(&f, want[0]) <= 1e-8,
            "tau={tau}: {:e}",
            miss(&f, want[0])
        );
        assert!(
            miss(&f, want[1]) <= 1e-8,
            "tau={tau}: {:e}",
            miss(&f, want[1])
        );
        // For tau > T the delay-free history has not left the segment after one period.
        if tau < 2.0 * PI {
            let rest = others(&f, &want);
            assert!(rest[0] <= 3e-3, "tau={tau}: {:e}", rest[0]);
        }
    }
}

/// A coefficient with the period of the orbit. With `x = exp(e y2) z` the equation
/// `x' = (abar + e y1) x + sum_k c_k exp(e (y2(t) - y2(t - tau_k))) x(t - tau_k)` becomes
/// `z' = abar z + sum_k c_k z(t - tau_k)`, since `y2' = y1` on the orbit. So the multipliers
/// are those of the constant equation, for every delay.
fn periodic(terms: &[(f64, f64)], ntst: usize) -> Case {
    let mut src = String::from("par e=0.8");
    let mut params = vec![0.8];
    let mut rhs = String::from("(-1+e*y1)*x");
    for (k, &(c, tau)) in terms.iter().enumerate() {
        src.push_str(&format!(", c{k}={c:?}, tau{k}={tau:?}"));
        params.extend([c, tau]);
        rhs.push_str(&format!(
            "+c{k}*exp(e*(y2-delay(y2,tau{k})))*delay(x,tau{k})"
        ));
    }
    src.push_str(&format!("\nx'={rhs}\n{PAIR}done\n"));
    Case {
        src,
        params,
        rest: 1,
        period: 2.0 * PI,
        ntst,
        ncol: 4,
    }
}

#[test]
fn periodic_coefficient_with_one_and_two_delays() {
    // Delays short, equal to the mesh interval, about the period, equal to it and longer.
    let h = 2.0 * PI / 40.0;
    let cases: [&[(f64, f64)]; 8] = [
        &[(0.5, 0.01)],
        &[(0.5, h)],
        &[(0.5, 2.0)],
        &[(0.5, 2.0 * PI)],
        &[(0.5, 7.0)],
        &[(0.3, 0.01), (0.2, 0.02)],
        &[(0.3, 0.05), (0.2, 3.0)],
        &[(0.3, 7.0), (0.2, 0.001)],
    ];
    for terms in cases {
        let w = ((2.0 * PI * real_root(-1.0, terms)).exp(), 0.0);
        let f = periodic(terms, 40).run(24);
        assert!(
            miss(&f, w) <= 1e-7,
            "{terms:?}: {w:?} missed by {:e}",
            miss(&f, w)
        );
        assert!(f.trivial_error <= 1e-7, "{terms:?}: {:e}", f.trivial_error);
        // No multiplier lies above the real one and the trivial one.
        let rest = others(&f, &[(1.0, 0.0), w]);
        assert!(
            rest[0] <= w.0 * 1.000_001,
            "{terms:?}: {:e} above {:e}",
            rest[0],
            w.0
        );
    }
}

/// Ten states with two delays: the pair and eight equations `x_i' = -x_i + c_i delay(x_i, .)`
/// that do not act on each other. Each of them has its own real multiplier.
#[test]
fn ten_states_with_two_delays() {
    for (t0, t1) in [(0.01, 1.0), (0.3, 7.0)] {
        let mut src = format!("par t0={t0:?}, t1={t1:?}\n");
        let mut want = vec![(1.0, 0.0), ((-4.0 * PI).exp(), 0.0)];
        for i in 0..8 {
            let c = 0.1 * (i + 1) as f64;
            let (name, tau) = if i % 2 == 0 { ("t0", t0) } else { ("t1", t1) };
            src.push_str(&format!("x{i}'=-x{i}+{c:?}*delay(x{i},{name})\n"));
            want.push(((2.0 * PI * real_root(-1.0, &[(c, tau)])).exp(), 0.0));
        }
        src.push_str(PAIR);
        src.push_str("done\n");
        let case = Case {
            src,
            params: vec![t0, t1],
            rest: 8,
            period: 2.0 * PI,
            ntst: 20,
            ncol: 4,
        };
        // n (nhist + 1) = 170 and ncol n (nhist + 1) = 680.
        let f = case.run(16);
        for &w in &want[2..] {
            assert!(
                miss(&f, w) <= 1e-6,
                "t0={t0} t1={t1}: {w:?} missed by {:e}",
                miss(&f, w)
            );
        }
        let top = want[2..].iter().fold(0.0_f64, |a, w| a.max(w.0));
        let rest = others(&f, &want);
        assert!(rest[0] <= top, "t0={t0} t1={t1}: spurious {:e}", rest[0]);
    }
}
