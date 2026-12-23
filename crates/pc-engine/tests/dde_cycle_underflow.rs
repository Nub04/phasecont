//! A period doubling of a delay cycle whose flip product is below the range of f64
//! (SPEC section 8o).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, Evaluator, Options, build_dde,
    dde_continue_cycle_floquet,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

#[test]
fn a_delay_cycle_pd_is_found_when_the_flip_product_underflows() {
    // x = sin t is a cycle for tau = pi/2, and the block (y, z) has a PD at s = sqrt(0.34),
    // as in test 2 of dde_cycle_labels. The 22 pairs w, v turn at half speed and have the
    // double multiplier -exp(-2 pi 1e-9), so the 44 factors mu + 1 of them, each about 1.4e-8 on this
    // mesh, give about 1e-346, which is 0 in f64.
    let pairs = 22;
    let tau = PI / 2.0;
    let mut src = format!(
        "par mu=0.3, tau={tau:?}, s=0.4, g=0.3\n\
         x'=-delay(x,tau)+mu*x*(1-x^2-delay(x,tau)^2)\n\
         y'=s*(-delay(x,tau)*y+x*z)-g*y\n\
         z'=s*(x*y+delay(x,tau)*z)-g*z\n"
    );
    for i in 1..=pairs {
        src.push_str(&format!(
            "w{i}'=-1e-9*w{i}-0.5*v{i}\nv{i}'=0.5*w{i}-1e-9*v{i}\n"
        ));
    }
    src.push_str("done\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let (ntst, ncol) = (6, 4);
    let n = 3 + 2 * pairs;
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
    let fl = DdeFloquetOptions { nhist: 4, count: 6 };
    let cancel = AtomicBool::new(false);
    let b = dde_continue_cycle_floquet(&mut m, &st, &start, &opts, Some(&fl), &cancel).unwrap();
    let got: Vec<&str> = b.specials.iter().map(|s| s.label.as_str()).collect();
    assert_eq!(got, ["PD"], "{:?} {:?}", b.stop, b.warnings);
    let alpha = b.specials[0].point.alpha;
    assert!((alpha - 0.34_f64.sqrt()).abs() < 1e-4, "{alpha}");
}
