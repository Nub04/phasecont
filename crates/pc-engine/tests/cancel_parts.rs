//! A cancel is read between the parts of a step: once it is set, no eigenvalues are asked
//! for, which take the longest on a model with many states.

use pc_engine::{EngineError, Options, Problem, StopReason, continue_branch};
use std::sync::atomic::{AtomicBool, Ordering};

/// The circle x^2 + al^2 = 1. Sets the flag at its `at`-th Jacobian and counts the calls of
/// `state_jacobian`, the first part of the eigenvalues of a point, that come later.
struct SetsCancel<'a> {
    flag: &'a AtomicBool,
    at: usize,
    jacobians: usize,
    late: usize,
}

impl Problem for SetsCancel<'_> {
    fn dim(&self) -> usize {
        2
    }
    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        out[0] = x[0] * x[0] + x[1] * x[1] - 1.0;
        Ok(())
    }
    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.jacobians += 1;
        if self.jacobians == self.at {
            self.flag.store(true, Ordering::Relaxed);
        }
        out[0] = 2.0 * x[0];
        out[1] = 2.0 * x[1];
        Ok(())
    }
    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        if self.flag.load(Ordering::Relaxed) {
            self.late += 1;
        }
        Ok(Some(vec![2.0 * x[0]]))
    }
}

#[test]
fn no_eigenvalues_are_sought_after_a_cancel() {
    let opts = Options {
        max_steps: 5,
        ..Options::default()
    };
    for at in 1..=12 {
        let flag = AtomicBool::new(false);
        let mut p = SetsCancel {
            flag: &flag,
            at,
            jacobians: 0,
            late: 0,
        };
        let r = continue_branch(&mut p, &[-1.0, 0.0], &opts, &flag, &mut |_| {});
        assert!(p.jacobians >= at, "the run ended before Jacobian {at}");
        assert_eq!(p.late, 0, "set at Jacobian {at}");
        match r {
            Err(EngineError::Cancelled) => {}
            Ok(b) => assert_eq!(b.stop, StopReason::Cancelled, "set at Jacobian {at}"),
            Err(e) => panic!("set at Jacobian {at}: {e}"),
        }
    }
}

/// The same where the run ends on a bound: no point is kept without its eigenvalues, so
/// the points of a cancelled run are the first points of a full run.
#[test]
fn a_cancel_at_the_bound_point_keeps_whole_points_only() {
    let opts = Options {
        bounds: (-1.0, 0.03),
        ..Options::default()
    };
    let run = |at| {
        let flag = AtomicBool::new(false);
        let mut p = SetsCancel {
            flag: &flag,
            at,
            jacobians: 0,
            late: 0,
        };
        let r = continue_branch(&mut p, &[-1.0, 0.0], &opts, &flag, &mut |_| {});
        (r, p.jacobians)
    };
    let (full, jacobians) = run(usize::MAX);
    let full = full.expect("a branch");
    assert_eq!(full.stop, StopReason::Bounds);
    for at in 1..=jacobians {
        let (Ok(b), _) = run(at) else { continue };
        for (k, p) in b.points.iter().enumerate() {
            assert_eq!(p.eigenvalues.len(), 1, "set at Jacobian {at}, point {k}");
            assert_eq!(p.u, full.points[k].u, "set at Jacobian {at}, point {k}");
        }
    }
}
