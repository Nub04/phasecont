//! A branch along which the delay goes from short to long against the mesh interval (SPEC
//! section 8m). A multiplier takes the value of the Gauss matrix only where the Radau matrix
//! has one close to it, so the history modes of the Gauss method appear at no point and give
//! no PD, NS or LPC point. The expected multipliers are roots of a characteristic equation,
//! computed here.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, DdeModel, Evaluator, Options, build_dde,
    dde_continue_cycle_floquet, dde_correct_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// `x' = -x + 0.5 delay(x, tau)` beside a Stuart-Landau pair with the cycle
/// `(cos t, sin t)`, whose multipliers are 1 and `e^(-4 pi)`.
const SRC: &str = "par tau=0.001\n\
    x'=-x+0.5*delay(x,tau)\n\
    y1'=y1-y2-y1*(y1^2+y2^2)\n\
    y2'=y1+y2-y2*(y1^2+y2^2)\n\
    done\n";

const NTST: usize = 20;
const NCOL: usize = 4;

fn dde() -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", SRC);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// The multiplier of `x`: `e^(2 pi l)` for the real root of `l + 1 = 0.5 e^(-l tau)`.
fn of_x(tau: f64) -> f64 {
    let mut l = -0.5_f64;
    for _ in 0..50 {
        let e = (-l * tau).exp();
        l -= (l + 1.0 - 0.5 * e) / (1.0 + 0.5 * tau * e);
    }
    (2.0 * PI * l).exp()
}

#[test]
fn a_delay_through_the_stiff_range_gives_no_false_multiplier_and_no_point() {
    let mut m = dde();
    let nq = NTST * NCOL;
    let mut profile = Vec::with_capacity(3 * (nq + 1));
    for q in 0..=nq {
        let s = 2.0 * PI * q as f64 / nq as f64;
        profile.extend([0.0, s.cos(), s.sin()]);
    }
    let mut setup = DdeCycleSetup {
        params: vec![0.001],
        free: 0,
        ntst: NTST,
        ncol: NCOL,
    };
    let cancel = AtomicBool::new(false);
    let start = DdeCycleStart {
        profile,
        period: 2.0 * PI,
    };
    let c = dde_correct_cycle(&mut m, &setup, &start, &Options::default(), &cancel).unwrap();
    setup.params[0] = 0.001;
    let opts = Options {
        h0: 0.02,
        hmax: 0.15,
        max_steps: 60,
        bounds: (0.0005, 2.5),
        ..Options::default()
    };
    let floquet = DdeFloquetOptions {
        nhist: 16,
        count: 51,
    };
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let b =
        dde_continue_cycle_floquet(&mut m, &setup, &start, &opts, Some(&floquet), &cancel).unwrap();
    assert!(
        b.specials.is_empty(),
        "{:?}",
        b.specials.iter().map(|s| &s.label).collect::<Vec<_>>()
    );
    let last = b.points.last().unwrap().alpha;
    assert!(last > 2.0, "the delay reached {last}");
    for p in &b.points {
        let tau = p.alpha;
        let mut mu = p.multipliers.clone();
        for w in [(1.0, 0.0), (of_x(tau), 0.0), ((-4.0 * PI).exp(), 0.0)] {
            let gap = |z: &(f64, f64)| (z.0 - w.0).hypot(z.1 - w.1);
            let k = (0..mu.len())
                .min_by(|&i, &j| gap(&mu[i]).total_cmp(&gap(&mu[j])))
                .unwrap();
            assert!(
                gap(&mu[k]) <= 1e-8,
                "tau={tau}: {w:?} missed by {:e}",
                gap(&mu[k])
            );
            mu.remove(k);
        }
        // Past a few units of delay other roots of x grow above this bound.
        if tau < 1.0 {
            let worst = mu.iter().map(|z| z.0.hypot(z.1)).fold(0.0, f64::max);
            assert!(worst <= 3e-3, "tau={tau}: spurious multiplier {worst:e}");
        }
        assert!(p.trivial_error <= 1e-9, "tau={tau}: {:e}", p.trivial_error);
    }
}
