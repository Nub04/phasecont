//! Points, special points and the result of a continuation run.

use crate::error::EngineError;

/// One point of a branch.
#[derive(Clone, Debug, PartialEq)]
pub struct Point {
    /// State part of the solution.
    pub u: Vec<f64>,
    /// The continuation parameter.
    pub alpha: f64,
    /// Unit tangent, `u.len() + 1` values.
    /// Streamed copies read through `Run::points` have an empty tangent; a finished branch
    /// keeps it.
    pub tangent: Vec<f64>,
    /// Eigenvalues (or multipliers) of A = F_u as (re, im); empty for problems without a
    /// state block.
    pub eigenvalues: Vec<(f64, f64)>,
    /// Test function values in the order `[psi_LP, psi_BP, psi_H]`. A test that is off
    /// (`Options::detect_*`) or not defined at the point is NaN.
    pub tests: [f64; 3],
    /// Codim-2 test values in the order of `Problem::codim2_labels`; empty on equilibrium
    /// branches. On a curve the three `tests` are NaN.
    pub codim2: Vec<f64>,
    /// Step length that reached this point (0 for the first point).
    pub h: f64,
    /// Newton iterations of the corrector that reached this point.
    pub newton_iters: usize,
    /// The N + 1 mesh points of a cycle branch, from 0 to 1, on which `u` lives; empty on
    /// other branches.
    pub mesh: Vec<f64>,
}

impl Point {
    /// The copy a run streams to its readers: every field of `self` except `tangent`,
    /// which is empty.
    pub(crate) fn without_tangent(&self) -> Point {
        Point {
            u: self.u.clone(),
            alpha: self.alpha,
            tangent: Vec::new(),
            eigenvalues: self.eigenvalues.clone(),
            tests: self.tests,
            codim2: self.codim2.clone(),
            h: self.h,
            newton_iters: self.newton_iters,
            mesh: self.mesh.clone(),
        }
    }
}

/// Extra data stored with a special point.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Extras {
    /// Normal form coefficient: a for LP, l1 for H, c for CP, a for BT, l2 for GH, on a
    /// cycle branch b for LPC, c for PD and Re d for NS, and on a fixed point branch of a
    /// map b for PD and d for NS.
    pub coefficient: Option<f64>,
    /// Second normal form coefficient: b of a Bogdanov-Takens point (`coefficient` is a), c
    /// of a zero-Hopf point (`coefficient` is b), Im d of a torus bifurcation (`coefficient` is
    /// Re d), and `Im(e^{-i theta} c1)` of an NS point of a map (`coefficient` is d).
    pub coefficient2: Option<f64>,
    /// Frequency of a Hopf point.
    pub omega: Option<f64>,
    /// Which normalization the coefficient used.
    pub normalization: Option<String>,
    /// Further named coefficients: `re_d`, `im_d` and `e` of a zero-Hopf point, and the real
    /// parts `re_p12`, `re_p21` and `re_p22` and the second frequency `omega2` of a double-Hopf
    /// point (`coefficient` is `re_p11` and `omega` is the larger frequency), and the argument
    /// `theta` of the critical multiplier of an NS point of a map.
    pub values: Vec<(String, f64)>,
    /// Whether Newton on the defining system succeeded.
    pub refined: bool,
}

/// A detected bifurcation point.
#[derive(Clone, Debug, PartialEq)]
pub struct SpecialPoint {
    pub label: String,
    /// Index of the first branch point after the special point (the stored k + 1 of the
    /// step k to k + 1 that contained it).
    pub index: usize,
    pub point: Point,
    pub extras: Extras,
}

/// Why a run stopped.
#[derive(Clone, Debug, PartialEq)]
pub enum StopReason {
    /// An initial value run reached its end time.
    End,
    /// `max_steps` accepted steps.
    MaxSteps,
    /// The last step landed on a bound of alpha.
    Bounds,
    /// The step length fell below `hmin`.
    StepTooSmall,
    /// A bordered matrix was singular.
    Singular,
    /// The cancel flag was set.
    Cancelled,
    /// Any other error, for example a model entry that gave NaN.
    Error(EngineError),
}

/// The result of a run.
#[derive(Clone, Debug, PartialEq)]
pub struct Branch {
    pub points: Vec<Point>,
    pub specials: Vec<SpecialPoint>,
    pub stop: StopReason,
    /// Messages about the run, for example that an eigenvalue computation did not converge.
    pub warnings: Vec<String>,
}

/// Ends a run whose pass after the last step returned `e` (SPEC 8af-5, Errors). The stop
/// becomes `Error(e)`, so a recursion cap hit after a normal end (`MaxSteps`, `Bounds` and the
/// rest) is never hidden. A cancelled run stays cancelled and an earlier error stays the stop;
/// `e` is then kept as a warning.
pub(crate) fn end_with_error(stop: &mut StopReason, warnings: &mut Vec<String>, e: EngineError) {
    match stop {
        StopReason::Cancelled | StopReason::Error(_) => {
            warnings.push(format!("the pass after the run stopped: {e}"));
        }
        _ => *stop = StopReason::Error(e),
    }
}

impl Branch {
    /// [`end_with_error`] on this branch.
    pub(crate) fn end_with_error(&mut self, e: EngineError) {
        end_with_error(&mut self.stop, &mut self.warnings, e);
    }
}

/// Iterations the Newton solve for the first point of an equilibrium run may take when the
/// caller did not set `max_newton`. The cap of a corrector step, 6, suits a predicted point
/// and not a start that a user guessed.
pub(crate) const START_NEWTON: usize = 50;

/// Settings of a continuation run.
#[derive(Clone, Debug)]
pub struct Options {
    /// First step length.
    pub h0: f64,
    /// Set by a front end that was given H0, so that a Hopf start takes no other first
    /// amplitude. An H0 that differs from the default counts as given too.
    pub h0_given: bool,
    pub hmin: f64,
    pub hmax: f64,
    /// Accepted steps before the run stops with `MaxSteps`.
    pub max_steps: usize,
    /// Tolerance on the Newton update, inf-norm.
    pub tol_x: f64,
    /// Tolerance on the residual, inf-norm.
    pub tol_f: f64,
    /// Newton iterations per corrector call.
    pub max_newton: usize,
    /// Cap of the Newton solve for the first point of an equilibrium run. `None` means
    /// `max_newton` when that differs from its default, and [`START_NEWTON`] otherwise. A
    /// front end that reads options sets it to the `max_newton` it was given.
    pub start_newton: Option<usize>,
    /// Sets the sign of the alpha component of the first tangent from the bordered solve.
    /// With a supplied `tangent0` it multiplies that whole vector by the sign instead.
    pub direction: f64,
    /// Bounds on alpha; a run stops when it reaches one.
    pub bounds: (f64, f64),
    pub detect_lp: bool,
    pub detect_bp: bool,
    pub detect_h: bool,
    /// The PD and NS tests of a fixed point branch of a map (SPEC section 8v). Other
    /// problems ignore them.
    pub detect_pd: bool,
    pub detect_ns: bool,
    /// Iterations of the root search that locates a special point or a bound.
    pub max_locate: usize,
    /// Tolerance of that search and of the refinement Newton.
    pub tol_refine: f64,
    /// Accepted steps between mesh adaptations on a cycle branch; 0 turns adaptation off.
    /// A failed corrector also adapts the mesh, at most once per point (SPEC §7).
    pub mesh_adapt: usize,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            h0: 0.01,
            h0_given: false,
            hmin: 1e-8,
            hmax: 0.1,
            max_steps: 1000,
            tol_x: 1e-10,
            tol_f: 1e-10,
            max_newton: 6,
            start_newton: None,
            direction: 1.0,
            bounds: (f64::NEG_INFINITY, f64::INFINITY),
            detect_lp: true,
            detect_bp: true,
            detect_h: true,
            detect_pd: true,
            detect_ns: true,
            max_locate: 30,
            tol_refine: 1e-12,
            mesh_adapt: 3,
        }
    }
}

#[cfg(test)]
mod end_with_error_tests {
    use super::*;

    fn cap() -> EngineError {
        EngineError::CallLimit("test: sum, cap 1000000".into())
    }

    #[test]
    fn a_normal_end_becomes_the_error() {
        for before in [
            StopReason::MaxSteps,
            StopReason::Bounds,
            StopReason::StepTooSmall,
        ] {
            let (mut stop, mut warnings) = (before, Vec::new());
            end_with_error(&mut stop, &mut warnings, cap());
            assert_eq!(stop, StopReason::Error(cap()));
            assert!(warnings.is_empty());
        }
    }

    #[test]
    fn a_cancelled_run_stays_cancelled_and_keeps_the_error_as_a_warning() {
        let (mut stop, mut warnings) = (StopReason::Cancelled, Vec::new());
        end_with_error(&mut stop, &mut warnings, cap());
        assert_eq!(stop, StopReason::Cancelled);
        assert_eq!(warnings.len(), 1);
        assert!(warnings[0].contains("cap 1000000"), "{}", warnings[0]);
    }

    #[test]
    fn an_earlier_error_stays_the_stop() {
        let first = EngineError::Singular("first".into());
        let (mut stop, mut warnings) = (StopReason::Error(first.clone()), Vec::new());
        end_with_error(&mut stop, &mut warnings, cap());
        assert_eq!(stop, StopReason::Error(first));
        assert_eq!(warnings.len(), 1);
    }
}

#[cfg(test)]
mod without_tangent_tests {
    use super::*;

    #[test]
    fn without_tangent_keeps_every_other_field() {
        let p = Point {
            u: vec![1.0, -2.0],
            alpha: 0.5,
            tangent: vec![0.1, 0.2, 0.3],
            eigenvalues: vec![(1.0, -1.0)],
            tests: [1.0, f64::NAN, 3.0],
            codim2: vec![4.0],
            h: 0.25,
            newton_iters: 3,
            mesh: vec![0.0, 1.0],
        };
        let q = p.without_tangent();
        assert!(q.tangent.is_empty());
        let mut full = p.clone();
        full.tangent = Vec::new();
        // NaN is not equal to itself, so compare the test values by bits.
        assert_eq!(q.u, full.u);
        assert_eq!(q.alpha.to_bits(), full.alpha.to_bits());
        assert_eq!(q.eigenvalues, full.eigenvalues);
        for (a, b) in q.tests.iter().zip(&full.tests) {
            assert_eq!(a.to_bits(), b.to_bits());
        }
        assert_eq!(q.codim2, full.codim2);
        assert_eq!(q.h.to_bits(), full.h.to_bits());
        assert_eq!(q.newton_iters, full.newton_iters);
        assert_eq!(q.mesh, full.mesh);
    }
}
