//! The PD curve: period doublings of limit cycles in two parameters (SPEC §8).
//!
//! The unknowns are x = (u_0, ..., u_{Nm}, T, a1, a2). The equations are the collocation,
//! periodicity and phase rows of the cycle problem in (u, T) at (a1, a2), plus G = 0. G is
//! the last component of the solution of the bordered system
//!
//! ```text
//! N [q; G] = [0; 1],   N = [ A_u            0   ]
//!                          [ q(0) + q(1)    w_b ]
//!                          [ v_bᵀ           0   ]
//! ```
//!
//! where A_u holds the collocation rows of the cycle Jacobian in u, the discrete
//! D - T f_x(u). [A_u; q(0) + q(1)] is singular exactly when the monodromy has the
//! multiplier -1, so G = 0 at a period doubling (Doedel, Govaerts and Kuznetsov, SIAM J.
//! Numer. Anal. 41 (2003)). The column border w_b sits on the boundary rows, and the row
//! border v_b covers the profile. With Nᵀ [y; h] = [0; 1], G_x = -yᵀ N_x [q; G], and only
//! the collocation rows of N depend on x.

use super::bordered::{Bordered, unit};
use super::codim2::{PD_CURVE_LABELS, pd_curve_label, pd_curve_scaled, pd_curve_tests};
use super::continuation::Scaled;
use super::curve::{CURVE_HINT, CycleCurveStart, run_curve};
use super::mesh;
use super::normal::CycleBifurcation;
use super::problem::{CycleProblem, Extra};
use crate::branch::{Branch, Options, Point};
use crate::ep::rounding_warning;
use crate::error::{EngineError, keep_call_limit};
use crate::model::ModelEval;
use crate::problem::Problem;
use pc_linalg::CondenseShape;
use std::sync::atomic::AtomicBool;

/// The PD curve problem over the collocation equations, x = (u, T, a1, a2).
///
/// As on a cycle branch, the Jacobian lives in the problem, `jacobian_len` is 0 and
/// `jacobian` writes the dense matrix only when it is given a (dim - 1) dim buffer.
pub struct PdProblem<'a> {
    outer: CycleProblem<'a>,
    /// N with k = 1: the unknowns (q, G) and the v_b row as border row.
    inner: Bordered,
    /// Borders of N over the profile and over the boundary rows.
    v_b: Vec<f64>,
    w_b: Vec<f64>,
    /// [q; G] and [y; h], K + 1 values each.
    w: Vec<f64>,
    y: Vec<f64>,
    gz: Vec<f64>,
    x0: Vec<f64>,
}

impl<'a> PdProblem<'a> {
    /// Checks the start and sets the borders by two steps of inverse iteration from a
    /// constant border, at the start.
    pub fn new(
        model: &'a mut dyn ModelEval,
        start: &CycleCurveStart,
    ) -> Result<PdProblem<'a>, EngineError> {
        let (setup, mesh) = start.setup(model)?;
        let [a1, a2] = start.free;
        let mut x0 = setup.profile.clone();
        x0.extend([setup.period, setup.params[a1], setup.params[a2]]);
        let mut outer =
            CycleProblem::with_extras(model, &setup, vec![Extra::Param(a1), Extra::Param(a2)])?;
        outer.set_mesh(mesh, &setup.profile);
        let (n, m, ntst) = (outer.n(), outer.basis().m(), outer.ntst());
        let inner = Bordered::new(CondenseShape::new(n, m, ntst, 1)?)?;
        let ext = outer.profile_len();
        let len = inner.dim();
        let mut p = PdProblem {
            inner,
            v_b: vec![1.0 / (ext as f64).sqrt(); ext],
            w_b: vec![1.0 / (n as f64).sqrt(); n],
            w: vec![0.0; len],
            y: vec![0.0; len],
            gz: vec![0.0; ext + 3],
            outer,
            x0,
        };
        let x = p.x0.clone();
        for _ in 0..2 {
            // N holds the borders, so each step builds and factors it again.
            p.inner.forget();
            p.factor(&x)?;
            p.transpose_solve()?;
            p.take_borders();
        }
        p.inner.forget();
        Ok(p)
    }

    /// The start x = (u, T, a1, a2) on the mesh of the problem.
    pub fn start(&self) -> &[f64] {
        &self.x0
    }

    /// Factorizations of N so far, for tests.
    #[cfg(test)]
    pub(super) fn factors(&self) -> usize {
        self.inner.factors
    }

    /// Assembles the cycle Jacobian at x, factors N and solves N w = e, unless that is
    /// already done at this x.
    fn factor(&mut self, x: &[f64]) -> Result<(), EngineError> {
        if self.inner.is_at(x) {
            return Ok(());
        }
        self.inner.forget();
        self.outer.assemble(x)?;
        self.build();
        let last = self.inner.dim() - 1;
        let parallel = self.outer.parallel();
        self.inner.factor_solve(x, last, &mut self.w, parallel)
    }

    /// Solves Nᵀ y = e with the factored N.
    fn transpose_solve(&mut self) -> Result<(), EngineError> {
        let last = self.inner.dim() - 1;
        let parallel = self.outer.parallel();
        self.inner.solve_transpose(last, &mut self.y, parallel)
    }

    /// Copies the u columns of the assembled cycle blocks into N and sets its boundary
    /// and border rows.
    fn build(&mut self) {
        let (n, m) = (self.outer.n(), self.outer.basis().m());
        let (nm, tcol) = (n * m, n * (m + 1));
        let (outer_size, size) = (nm * (tcol + 3), nm * (tcol + 1));
        let src = self.outer.blocks();
        for j in 0..self.outer.ntst() {
            let to = &mut self.inner.blocks[j * size..(j + 1) * size];
            to[..nm * tcol].copy_from_slice(&src[j * outer_size..j * outer_size + nm * tcol]);
            to[nm * tcol..].fill(0.0);
        }
        let bc = &mut self.inner.bc;
        bc.fill(0.0);
        for c in 0..n {
            bc[c + n * c] = 1.0;
            bc[c + n * (n + c)] = 1.0;
            bc[c + n * (2 * n)] = self.w_b[c];
        }
        let ext = self.outer.profile_len();
        self.inner.border.fill(0.0);
        self.inner.border[..ext].copy_from_slice(&self.v_b);
    }

    /// The new borders from the last solves: v_b from q, w_b from the boundary part of
    /// y. A border that is zero or not finite stays.
    fn take_borders(&mut self) {
        let ext = self.outer.profile_len();
        let top = ext - self.outer.n();
        if let Some(v) = unit(&self.w[..ext]) {
            self.v_b = v;
        }
        if let Some(v) = unit(&self.y[top..ext]) {
            self.w_b = v;
        }
    }
}

impl Problem for PdProblem<'_> {
    fn dim(&self) -> usize {
        self.outer.dim()
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.outer.residual(x, out)?;
        self.factor(x)?;
        let ext = self.outer.profile_len();
        out[ext + 1] = self.w[ext];
        Ok(())
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let dim = self.dim();
        if !out.is_empty() && out.len() != (dim - 1) * dim {
            return Err(EngineError::BadProblem("jacobian: wrong length".into()));
        }
        self.factor(x)?;
        self.transpose_solve()?;
        let ext = self.outer.profile_len();
        let top = ext - self.outer.n();
        self.gz.fill(0.0);
        let (y, w) = (&self.y[..top], &self.w[..ext]);
        self.outer.coll_form_gradient(x, y, w, 0.0, &mut self.gz)?;
        for g in self.gz.iter_mut() {
            *g = -*g;
        }
        self.outer.set_border_row(1, &self.gz);
        if !out.is_empty() {
            self.outer.write_dense(out);
        }
        Ok(())
    }

    fn jacobian_len(&self) -> usize {
        0
    }

    /// The monodromy matrix, from a new assembly of the cycle blocks.
    ///
    /// N copies the outer blocks at its own x. Assembling them at another x makes N stale,
    /// so it is dropped then; at the same x the assembly changes nothing and N stays. This
    /// relies on N being factored at x only while the outer blocks are assembled at x.
    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        if !self.inner.is_at(x) {
            self.inner.forget();
        }
        self.outer.state_jacobian(x)
    }

    fn refine_eigenvalues(
        &mut self,
        x: &[f64],
        eigs: &mut [(f64, f64)],
    ) -> Result<(), EngineError> {
        self.outer.refine_eigenvalues(x, eigs)
    }

    fn ep_tests(&self) -> bool {
        false
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        &PD_CURVE_LABELS
    }

    /// LPPD, PDNS, GPD (the coefficient c) and R2 over the multipliers without the ones at 1
    /// and -1. The coefficient is NaN at a point where the normal form is not defined.
    fn codim2_tests(
        &mut self,
        x: &[f64],
        _tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        let c = keep_call_limit(self.outer.coefficient(CycleBifurcation::Pd, x), |_| {
            f64::NAN
        })?;
        Ok(pd_curve_tests(eigs, c))
    }

    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        pd_curve_label(i, eigs)
    }

    fn codim2_scaled(&self, i: usize, _x: &[f64], eigs: &[(f64, f64)]) -> Option<(f64, i32)> {
        pd_curve_scaled(i, eigs)
    }

    /// Moves the phase reference to x and refreshes the borders there, with the
    /// factorization at x when there is one. N does not read the phase reference. When N
    /// cannot be solved at x the old borders stay.
    fn accept(&mut self, x: &[f64]) -> Result<(), EngineError> {
        self.outer.accept(x)?;
        let r = keep_call_limit(
            self.factor(x)
                .and_then(|_| self.transpose_solve())
                .map(Some),
            |_| None,
        );
        self.inner.forget();
        if r?.is_some() {
            self.take_borders();
        }
        Ok(())
    }

    fn mesh(&self) -> Vec<f64> {
        self.outer.mesh()
    }

    /// Moves the mesh as on a cycle branch and interpolates v_b onto it. w_b lives on the
    /// boundary rows, so it stays.
    fn adapt(&mut self, x: &mut [f64], v: &mut [f64], failed: bool) -> bool {
        let old = self.outer.mesh_points().to_vec();
        if !self.outer.adapt(x, v, failed) {
            return false;
        }
        self.inner.forget();
        let (n, m) = (self.outer.n(), self.outer.basis().m());
        let new = self.outer.mesh_points().to_vec();
        if let Ok(vb) = mesh::interpolate(self.outer.basis(), n, &old, &new, m, &self.v_b) {
            self.v_b = vb;
        }
        true
    }

    fn bordered_solve(
        &mut self,
        jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        self.outer.bordered_solve(jac, border, rhs, sol)
    }
}

/// Follows the PD curve through the PD point of `start` in the parameters `start.free`.
/// `Options::bounds` bound a2. The start is first corrected at fixed a2, since a cycle
/// branch locates its PD points on another test function. The first tangent points to
/// growing a2, times `Options::direction`.
pub fn continue_pd_curve(
    model: &mut dyn ModelEval,
    start: &CycleCurveStart,
    opts: &Options,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    let jumps = model.jumps(&start.free);
    let mut p = PdProblem::new(model, start)?;
    p.outer.adapt_every = opts.mesh_adapt;
    let x0 = p.x0.clone();
    let (k, points) = (p.outer.profile_len(), p.outer.points());
    let mut branch = run_curve(
        &mut Scaled::new(p, k, points),
        x0,
        Some(1),
        jumps,
        CURVE_HINT,
        opts,
        cancel,
        on_point,
    )?;
    // A point ends with the period and a1.
    rounding_warning(&mut branch, &start.params, &start.free, &[1], opts);
    Ok(branch)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cycle::bordered::FACTOR_COUNT;
    use crate::cycle::test_support::{bits, model, pd_start};

    fn dense(p: &mut PdProblem, x: &[f64]) -> Vec<u64> {
        let dim = p.dim();
        let mut out = vec![0.0; (dim - 1) * dim];
        p.jacobian(x, &mut out).unwrap();
        bits(&out)
    }

    /// A residual and Jacobian at the start, leaving N factored there.
    fn settled(p: &mut PdProblem, x: &[f64]) -> Vec<u64> {
        let mut r = vec![0.0; p.dim()];
        p.residual(x, &mut r).unwrap();
        dense(p, x)
    }

    /// A state Jacobian at another x reassembles the outer blocks there, so N must not
    /// count as factored at x afterwards: the Jacobian at x is the one of a fresh problem.
    #[test]
    fn state_jacobian_at_another_x_leaves_no_stale_n() {
        let start = pd_start(0.04, 0.2, 8, 3);
        let (mut m1, mut m2) = (model("pd_twist"), model("pd_twist"));
        let mut p = PdProblem::new(m1.as_mut(), &start).unwrap();
        let mut q = PdProblem::new(m2.as_mut(), &start).unwrap();
        let x = p.start().to_vec();
        let mut xe = x.clone();
        xe[p.outer.profile_len()] *= 1.01;
        settled(&mut p, &x);
        settled(&mut q, &x);
        p.state_jacobian(&xe).unwrap();
        assert_eq!(dense(&mut p, &x), dense(&mut q, &x));
    }

    /// A state Jacobian at the x where N is factored keeps the factorization.
    #[test]
    fn state_jacobian_at_the_same_x_keeps_the_factorization() {
        let start = pd_start(0.04, 0.2, 8, 3);
        let mut m = model("pd_twist");
        let mut p = PdProblem::new(m.as_mut(), &start).unwrap();
        let x = p.start().to_vec();
        settled(&mut p, &x);
        let n = p.factors();
        p.state_jacobian(&x).unwrap();
        assert!(p.inner.is_at(&x));
        assert_eq!(p.factors(), n);
    }

    /// Accepting at the x of the last factorization takes the same borders as accepting
    /// after a forced refactorization, with one factorization less.
    #[test]
    fn accept_reuses_the_factorization_at_x() {
        let start = pd_start(0.04, 0.2, 8, 3);
        let (mut m1, mut m2) = (model("pd_twist"), model("pd_twist"));
        let mut p = PdProblem::new(m1.as_mut(), &start).unwrap();
        let mut q = PdProblem::new(m2.as_mut(), &start).unwrap();
        let x = p.start().to_vec();
        settled(&mut p, &x);
        settled(&mut q, &x);
        let (fp, fq) = (p.factors(), q.factors());
        p.accept(&x).unwrap();
        q.inner.forget();
        q.accept(&x).unwrap();
        assert_eq!(bits(&p.v_b), bits(&q.v_b));
        assert_eq!(bits(&p.w_b), bits(&q.w_b));
        assert_eq!(p.factors() - fp + 1, q.factors() - fq);
        assert_eq!(settled(&mut p, &x), settled(&mut q, &x));
    }

    /// Factorizations of N per accepted point on a whole curve, with the pre-change count
    /// printed for comparison (`--nocapture`).
    #[test]
    fn a_curve_run_counts_its_factorizations() {
        let mut m = model("pd_twist");
        let o = Options {
            max_newton: 15,
            hmax: 0.05,
            bounds: (0.1, 0.5),
            ..Options::default()
        };
        let before = FACTOR_COUNT.with(|c| c.get());
        let b = continue_pd_curve(
            m.as_mut(),
            &pd_start(0.04, 0.2, 40, 4),
            &o,
            &AtomicBool::new(false),
            &mut |_| (),
        )
        .unwrap();
        let n = FACTOR_COUNT.with(|c| c.get()) - before;
        println!("FACT pd: {n} factorizations over {} points", b.points.len());
    }

    /// The bound that the test above only prints: a step costs a few factorizations of N,
    /// about 5 to 6 on this run, and a change that factors far more often fails here.
    #[test]
    fn a_curve_run_bounds_its_factorizations() {
        const BOUND_PER_POINT: usize = 8;
        let mut m = model("pd_twist");
        let o = Options {
            max_newton: 15,
            hmax: 0.05,
            bounds: (0.1, 0.5),
            ..Options::default()
        };
        let before = FACTOR_COUNT.with(|c| c.get());
        let b = continue_pd_curve(
            m.as_mut(),
            &pd_start(0.04, 0.2, 40, 4),
            &o,
            &AtomicBool::new(false),
            &mut |_| (),
        )
        .unwrap();
        let n = FACTOR_COUNT.with(|c| c.get()) - before;
        let points = b.points.len();
        println!("FACT bound: {n} over {points}");
        assert!(points > 3, "{points} points");
        assert!(
            n <= BOUND_PER_POINT * points,
            "{n} factorizations over {points} points"
        );
    }
}
