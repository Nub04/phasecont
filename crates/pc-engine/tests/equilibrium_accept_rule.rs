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
        // `equilibrium` factors a matrix that fails the pivot test once more, scaled, so the
        // badly scaled Jacobian is solved and the answer is the equilibrium (1, 1).
        let u = equilibrium(m.as_mut(), &setup, &opts()).unwrap();
        assert!(
            (u[0] - 1.0).abs() < 1e-9 && (u[1] - 1.0).abs() < 1e-9,
            "{which:?}: {u:?}"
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

/// (e) `x' = 1e-11 (1 - x) y`, `y' = -1e8 (y - 1)` has the one equilibrium (1, 1). From
/// (0, y0) with a large y0 the first step sets y to 1 and the pivot ratio falls to 1e-19
/// while |F| = 1e-11 <= tol_f, with x still 1 away. The degenerate accept must refuse it
/// (verify defect 1 of the 1.0.1 night run).
#[test]
fn a_badly_scaled_jacobian_after_one_step_is_not_accepted() {
    for y0 in [1e4, 5e3, 1e5, 1e3] {
        for which in BOTH {
            let mut m = model("slow_x", which.clone());
            let setup = EpSetup::new(0, vec![], vec![0.0, y0]);
            let r = equilibrium_degenerate(m.as_mut(), &setup, &opts());
            assert!(
                matches!(r, Err(EngineError::Singular(_))),
                "y0 = {y0} {which:?}: {r:?}"
            );
        }
    }
}

/// (f) `x' = x^3` from (0.01, 0.5): the bits that `equilibrium_degenerate` returned before
/// the rule of defect 1 changed (x = 1.030142232e-08).
const CUBE_BITS: [u64; 2] = [4487308456945952533, 0];

#[test]
fn x_cubed_from_the_classification_start_keeps_its_bits() {
    for which in BOTH {
        let mut m = model("cubic_degenerate", which.clone());
        let setup = EpSetup::new(0, vec![], vec![0.01, 0.5]);
        let u = equilibrium_degenerate(m.as_mut(), &setup, &opts()).unwrap();
        let bits: Vec<u64> = u.iter().map(|v| v.to_bits()).collect();
        eprintln!("CUBEBITS {which:?} {bits:?} {u:?}");
        assert_eq!(bits, CUBE_BITS.to_vec(), "{which:?}: {u:?}");
    }
}
