//! A period doubling of a cycle, or of a delay cycle, whose flip product is above the range
//! of f64 (SPEC section 8o).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    CycleSetup, CycleStart, DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, Evaluator, Options,
    build, build_dde, continue_cycle, dde_continue_cycle_floquet,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// `count` states that grow at `rate` and feed into nothing, so that each adds one
/// multiplier `exp(rate T)` and leaves the others as they are.
fn growing(count: usize, rate: f64) -> String {
    (0..count)
        .map(|i| format!("z{i}'={rate:?}*z{i}\n"))
        .collect()
}

/// The ring of `tests/models/cyc_pd.ode` at squared radius `beta` = 0.25, where it has a
/// flip, beside the states of [`growing`].
#[test]
fn a_cycle_pd_is_found_when_the_flip_product_overflows() {
    let model = include_str!("models/cyc_pd.ode");
    // Thirty multipliers exp(8 pi) = 8e10 give 1e327; two of 1e250 each are above the
    // range on their own, and need a finer mesh to be computed.
    for (count, rate, ntst) in [
        (0, 8.0, 20),
        (30, 8.0, 20),
        (2, 250.0 * std::f64::consts::LN_10 / PI, 200),
    ] {
        let src = model.replace("done", &(growing(count, rate) + "done"));
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let (n, ncol) = (m.n(), 4);
        let nm = ntst * ncol;
        let beta = 0.2_f64;
        let mut orbit = vec![0.0; n * (nm + 1)];
        for k in 0..=nm {
            let a = 2.0 * PI * k as f64 / nm as f64;
            orbit[n * k] = beta.sqrt() * a.cos();
            orbit[n * k + 1] = beta.sqrt() * a.sin();
        }
        let setup = CycleSetup::new(0, vec![beta], ntst, ncol, orbit, PI);
        let opts = Options {
            max_newton: 15,
            hmax: 0.03,
            bounds: (0.05, 0.4),
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let start = CycleStart::Orbit(setup);
        let b = continue_cycle(m.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap();
        let got: Vec<f64> = b
            .specials
            .iter()
            .filter(|s| s.label == "PD")
            .map(|s| s.point.alpha)
            .collect();
        let what = format!("{count} states: {got:?} {:?} {:?}", b.stop, b.warnings);
        assert!(got.len() == 1 && (got[0] - 0.25).abs() <= 1e-7, "{what}");
    }
}

#[test]
fn a_delay_cycle_pd_is_found_when_the_flip_product_overflows() {
    // x = sin t is a cycle for tau = pi/2, and the block (y, z) has a PD at s = sqrt(0.34),
    // as in test 2 of dde_cycle_labels.
    let tau = PI / 2.0;
    for count in [0, 30] {
        // The multipliers are exp(8 pi) = 8e10; 30 factors give 1e327.
        let src = format!(
            "par mu=0.3, tau={tau:?}, s=0.4, g=0.3\n\
             x'=-delay(x,tau)+mu*x*(1-x^2-delay(x,tau)^2)\n\
             y'=s*(-delay(x,tau)*y+x*z)-g*y\n\
             z'=s*(x*y+delay(x,tau)*z)-g*z\n\
             {}done\n",
            growing(count, 4.0)
        );
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let (ntst, ncol) = (20, 4);
        let n = 3 + count;
        let nq = ntst * ncol;
        let mut profile = vec![0.0; n * (nq + 1)];
        for q in 0..=nq {
            profile[n * q] = (2.0 * PI * q as f64 / nq as f64).sin();
        }
        let st = DdeCycleSetup {
            params: vec![0.3, tau, 0.4, 0.3],
            free: 2,
            ntst,
            ncol,
        };
        let start = DdeCycleStart {
            profile,
            period: 2.0 * PI,
        };
        let opts = Options {
            bounds: (0.3, 0.7),
            hmax: 0.1,
            max_steps: 100,
            max_newton: 10,
            ..Options::default()
        };
        let fl = DdeFloquetOptions {
            nhist: 4,
            count: count + 6,
        };
        let cancel = AtomicBool::new(false);
        let b = dde_continue_cycle_floquet(&mut m, &st, &start, &opts, Some(&fl), &cancel).unwrap();
        let got: Vec<f64> = b
            .specials
            .iter()
            .filter(|s| s.label == "PD")
            .map(|s| s.point.alpha)
            .collect();
        let what = format!("{count} states: {got:?} {:?} {:?}", b.stop, b.warnings);
        assert!(
            got.len() == 1 && (got[0] - 0.34_f64.sqrt()).abs() < 1e-4,
            "{what}"
        );
    }
}
