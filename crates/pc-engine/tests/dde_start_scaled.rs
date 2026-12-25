//! The first point of a delay equilibrium whose rates differ by many orders of magnitude
//! (SPEC section 5, "Scaled retry").
//!
//! The pivot test of the plain factorization reads the Jacobian of this model as singular,
//! though every equation settles the one state: `v1' = -a v2(t - 1000) + v4`, `v2' = v1 - v2`
//! beside states of the rates 1e-6 and 1e6.

use pc_engine::{
    DdeModel, EngineError, EpSetup, Evaluator, Options, RootOptions, build_dde,
    dde_continue_equilibrium, dde_equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

const SRC: &str = "par a=0.000941537\n\
                   v6'=-1e-06*v6+1e-07*v5\n\
                   v4'=-1e-06*v4+1e-07*v3\n\
                   v5'=-100*v5\n\
                   v1'=-a*delay(v2,1000)+1*v4\n\
                   v2'=v1-v2\n\
                   v3'=-1e+06*v3\n\
                   done\n";

fn model(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// The frequency and the parameter of the first Hopf point of the slow pair:
/// `tan(omega d) = 1 / omega` and `a^2 = omega^2 + omega^4`, `d = 1000`.
fn hopf() -> (f64, f64) {
    let (mut lo, mut hi) = (1e-12, std::f64::consts::FRAC_PI_2 / 1000.0);
    for _ in 0..200 {
        let w: f64 = 0.5 * (lo + hi);
        if w * 1000.0 < 1.0_f64.atan2(w) {
            lo = w;
        } else {
            hi = w;
        }
    }
    (lo, (lo * lo + lo.powi(4)).sqrt())
}

#[test]
fn rates_of_very_different_size_do_not_read_as_singular() {
    let (w, a) = hopf();
    let mut m = model(SRC);
    // Away from the equilibrium, so that Newton has steps to take.
    let setup = EpSetup::new(0, vec![0.6 * a], vec![1.0; 6]);
    let u = dde_equilibrium(&mut m, &setup, &Options::default()).expect("equilibrium");
    assert!(u.iter().all(|v| v.abs() < 1e-8), "{u:?}");

    let ro = RootOptions {
        n: 20,
        re_min: -0.003,
    };
    let opts = Options {
        h0: 0.05 * a,
        hmax: 0.1 * a,
        bounds: (0.5 * a, 1.4 * a),
        max_steps: 200,
        direction: 1.0,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![0.6 * a], vec![0.0; 6]);
    let b = dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false))
        .expect("branch");
    let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
    assert_eq!(labels, ["H"], "{:?}", b.warnings);
    let h = &b.specials[0];
    assert!((h.alpha - a).abs() < 1e-7 * a, "{} for {a}", h.alpha);
    let omega = h.omega.expect("frequency");
    assert!((omega - w).abs() < 1e-7 * w, "{omega} for {w}");
}

// Two equations that say the same stay refused, at any rate.
#[test]
fn a_singular_jacobian_is_still_refused() {
    for k in ["1", "1e6"] {
        let src = format!("par a=1\nx'={k}*a*(y-delay(x,1))\ny'={k}*a*(delay(x,1)-y)\ndone\n");
        let mut m = model(&src);
        let setup = EpSetup::new(0, vec![1.0], vec![1.0, 2.0]);
        let e = dde_equilibrium(&mut m, &setup, &Options::default()).expect_err(k);
        assert!(matches!(e, EngineError::Singular(_)), "{k}: {e:?}");
        let ro = RootOptions {
            n: 20,
            re_min: -1.0,
        };
        let e = dde_continue_equilibrium(
            &mut m,
            &setup,
            &ro,
            &Options::default(),
            &AtomicBool::new(false),
        )
        .expect_err(k);
        assert!(
            e.to_string().contains("two equations that say the same"),
            "{k}: {e}"
        );
    }
}
