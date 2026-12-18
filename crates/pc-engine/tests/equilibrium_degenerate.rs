//! Newton on `F(u) = 0` at an equilibrium whose Jacobian is singular (math audit item 2,
//! test D1), and the closed-form equilibria of `x' = x^3 - x` (test D2).
//!
//! `x' = x^3, y' = -y` from (0.01, 0.5): the second state is solved in one step (the
//! Jacobian entry is -1), the first goes `x -> 2x/3` because `f' = 3x^2`, `f = x^3` and
//! the Newton step is `-x/3`. The test sets `max_newton` to 50, the MATLAB default, because
//! the engine default of 6 cannot reach 1e-8 from 0.01 at the rate 2/3. Near
//! `x = 1.2e-8` the pivot ratio `3x^2` falls below `n eps = 4.4e-16` and the LU factorization reports a singular matrix, long before
//! `|dx| <= 1e-10`. The residual there is `x^3 ~ 1e-24`, so the point is an equilibrium
//! with a zero eigenvalue and must come back as converged, so that the front end can
//! label it non-hyperbolic. That is `equilibrium_degenerate`, which the C ABI uses;
//! `equilibrium`, the start of `continue_ep`, keeps the `Singular` error.

mod common;

use common::load_in;
use pc_engine::{
    EngineError, EpSetup, Evaluator, ModelEval, Options, build, equilibrium, equilibrium_degenerate,
};
use pc_ir::EntryKind;

const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

fn model(name: &str, which: Evaluator) -> Box<dyn ModelEval> {
    let (m, info) = load_in("tests/models-ref", name);
    build(&m, &info, which).unwrap()
}

#[test]
fn a_degenerate_equilibrium_is_returned_as_converged() {
    for which in BOTH {
        let mut m = model("cubic_degenerate", which.clone());
        let opts = Options {
            max_newton: 50,
            ..Options::default()
        };
        let u =
            equilibrium_degenerate(m.as_mut(), &EpSetup::new(0, vec![], vec![0.01, 0.5]), &opts)
                .unwrap_or_else(|e| panic!("{which:?}: {e:?}"));
        // The point is within the pivot threshold of the origin and F is below tol_f.
        assert!(u[0].abs() < 1e-7 && u[0] != 0.0, "{which:?}: {u:?}");
        assert!(u[1].abs() < 1e-12, "{which:?}: {u:?}");
        let mut f = [0.0; 2];
        m.eval(&EntryKind::F, &u, &[0.0], &[], &mut f).unwrap();
        assert!(f.iter().all(|v| v.abs() <= opts.tol_f), "{which:?}: {f:?}");
        // The Jacobian is the singular diag(3x^2, -1): one eigenvalue is zero to 1e-13.
        let mut j = [0.0; 4];
        m.eval(&EntryKind::JacU, &u, &[0.0], &[], &mut j).unwrap();
        assert!((j[0] - 3.0 * u[0] * u[0]).abs() < 1e-30, "{which:?}: {j:?}");
        assert_eq!((j[1], j[2], j[3]), (0.0, 0.0, -1.0), "{which:?}");
    }
}

/// A singular Jacobian with a large residual is still an error: `x' = x^2 + 1` has no
/// equilibrium, and at x = 0 the Newton step does not exist.
#[test]
fn a_singular_jacobian_far_from_an_equilibrium_is_still_refused() {
    for which in BOTH {
        let mut m = model("no_root", which.clone());
        let r = equilibrium_degenerate(
            m.as_mut(),
            &EpSetup::new(0, vec![], vec![0.0, 0.5]),
            &Options::default(),
        );
        assert!(
            matches!(r, Err(EngineError::Singular(_))),
            "{which:?}: {r:?}"
        );
    }
}

/// D2: `x' = x^3 - x, y' = -y` has the equilibria (-1,0), (0,0) and (1,0) (`x^3 = x`).
/// The Jacobian `diag(3x^2 - 1, -1)` is `diag(2,-1)` at +-1 and `-I` at 0. Newton from
/// (-2,0), (0.3,0) and (2,0) goes to -1, 0 and 1 (the first steps are -1.4545, -0.074 and
/// 1.4545 by `x - (x^3-x)/(3x^2-1)`). Newton stops at |F| <= 1e-10, so 1e-9 is the bound.
#[test]
fn three_equilibria_from_their_closed_form() {
    for which in BOTH {
        let mut m = model("cubic_three", which.clone());
        for (start, want) in [(-2.0, -1.0), (0.3, 0.0), (2.0, 1.0)] {
            let u = equilibrium(
                m.as_mut(),
                &EpSetup::new(0, vec![], vec![start, 0.0]),
                &Options {
                    max_newton: 50,
                    ..Options::default()
                },
            )
            .unwrap();
            assert!(
                (u[0] - want).abs() < 1e-9 && u[1].abs() < 1e-9,
                "{which:?} {start}: {u:?}"
            );
            let mut j = [0.0; 4];
            m.eval(&EntryKind::JacU, &u, &[0.0], &[], &mut j).unwrap();
            let fx = 3.0 * want * want - 1.0;
            assert!(
                (j[0] - fx).abs() < 1e-8 && (j[3] + 1.0).abs() < 1e-12,
                "{j:?}"
            );
            assert!(j[1] == 0.0 && j[2] == 0.0);
        }
    }
}

/// `equilibrium`, which `continue_ep` uses for its start, keeps the error at a singular
/// Jacobian: the same run that `equilibrium_degenerate` completes is `Singular` here. A
/// start exactly on the degenerate point (0,0) is a root with a singular Jacobian and
/// comes back from `equilibrium_degenerate` unchanged.
#[test]
fn the_strict_solver_and_the_exact_start() {
    for which in BOTH {
        let mut m = model("cubic_degenerate", which.clone());
        let opts = Options {
            max_newton: 50,
            ..Options::default()
        };
        let setup = EpSetup::new(0, vec![], vec![0.01, 0.5]);
        let r = equilibrium(m.as_mut(), &setup, &opts);
        assert!(
            matches!(r, Err(EngineError::Singular(_))),
            "{which:?}: {r:?}"
        );
        let origin = EpSetup::new(0, vec![], vec![0.0, 0.0]);
        let u = equilibrium_degenerate(m.as_mut(), &origin, &opts).unwrap();
        assert_eq!(u, vec![0.0, 0.0], "{which:?}");
        let r = equilibrium(m.as_mut(), &origin, &opts);
        assert!(
            matches!(r, Err(EngineError::Singular(_))),
            "{which:?}: {r:?}"
        );
    }
}

/// One state: the LU factorization of a 1-by-1 matrix compares its pivot with itself, so it
/// is singular only when the pivot is exactly 0 and the degenerate accept never fires.
/// `x' = x^3` from 0.01 converges by the step test alone: `0.01 (2/3)^k` falls to about
/// 3e-10 at k = 43, inside the 50 steps, and the strict solver gives the same result.
#[test]
fn one_state_converges_by_the_step_test_alone() {
    for which in BOTH {
        let mut m = model("cubic_1d", which.clone());
        let opts = Options {
            max_newton: 50,
            ..Options::default()
        };
        let setup = EpSetup::new(0, vec![], vec![0.01]);
        let a = equilibrium(m.as_mut(), &setup, &opts).unwrap();
        let b = equilibrium_degenerate(m.as_mut(), &setup, &opts).unwrap();
        assert_eq!(a, b, "{which:?}");
        assert!(a[0].abs() < 1e-9, "{which:?}: {a:?}");
    }
}
