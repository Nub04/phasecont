//! The degenerate accept of `equilibrium_degenerate` must not be weaker than normal
//! convergence (verify D1 of the 1.0.1 night run).
//!
//! (a) A two-timescale field whose start has `|F| <= tol_f` but badly scaled pivots is not
//! an equilibrium. (b) `equilibrium_degenerate.rs` keeps `x' = x^3` accepted and
//! `x' = x^2 + 1` refused. (c) `x' = x^2, y' = -y` from (0.01, 0.5) returns the bits
//! below. (d) An exact zero of `F` at a singular Jacobian is returned as it is.

mod common;

use common::load_in;
use pc_engine::{
    EngineError, EpSetup, Evaluator, ModelEval, Options, build, equilibrium, equilibrium_degenerate,
};

const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

fn model(name: &str, which: Evaluator) -> Box<dyn ModelEval> {
    let (m, info) = load_in("tests/models-ref", name);
    build(&m, &info, which).unwrap()
}

fn opts() -> Options {
    Options {
        max_newton: 50,
        ..Options::default()
    }
}

/// (a) The start (0, 1) is not accepted. The result is an error, as in v1.0.0.
#[test]
fn a_badly_scaled_start_with_a_small_residual_is_not_accepted() {
    for which in BOTH {
        let mut m = model("two_timescale", which.clone());
        let setup = EpSetup::new(0, vec![], vec![0.0, 1.0]);
        let r = equilibrium_degenerate(m.as_mut(), &setup, &opts());
        assert!(
            matches!(r, Err(EngineError::Singular(_))),
            "{which:?}: {r:?}"
        );
        let r = equilibrium(m.as_mut(), &setup, &opts());
        assert!(
            matches!(r, Err(EngineError::Singular(_))),
            "{which:?}: {r:?}"
        );
    }
}

/// (c) The bits that `equilibrium_degenerate` returned before the change.
const QUAD_BITS: [u64; 2] = [4455321039365084283, 0];

#[test]
fn x_squared_from_the_classification_start_keeps_its_bits() {
    for which in BOTH {
        let mut m = model("quad_degenerate", which.clone());
        let setup = EpSetup::new(0, vec![], vec![0.01, 0.5]);
        let u = equilibrium_degenerate(m.as_mut(), &setup, &opts()).unwrap();
        let bits: Vec<u64> = u.iter().map(|v| v.to_bits()).collect();
        eprintln!("QUADBITS {which:?} {bits:?} {u:?}");
        assert_eq!(bits, QUAD_BITS.to_vec(), "{which:?}: {u:?}");
    }
}

/// (d) F is exactly zero at a singular Jacobian: the point comes back unchanged.
#[test]
fn an_exact_zero_of_f_at_a_singular_jacobian_is_returned() {
    for name in ["cubic_zero", "quad_zero"] {
        for which in BOTH {
            let mut m = model(name, which.clone());
            let setup = EpSetup::new(0, vec![], vec![0.0]);
            let u = equilibrium_degenerate(m.as_mut(), &setup, &opts())
                .unwrap_or_else(|e| panic!("{name} {which:?}: {e:?}"));
            assert_eq!(u, vec![0.0], "{name} {which:?}");
        }
    }
}
