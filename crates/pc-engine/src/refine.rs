//! Refining LP, BP and Hopf points with their defining systems.
//!
//! A located special point is accurate to the tolerance of the root search. Each system
//! below has the point as an isolated regular solution, so Newton's method on it gives
//! the point to rounding error. All Jacobians are exact: `JacU`, `JacP` and `Dir`
//! entries of the model (no finite differences). The unknown `x = (u, alpha)` holds the
//! state and the free parameter, `A = F_u` and `F_x = [A F_alpha]`.
//!
//! Systems:
//! * [`LpSystem`], the minimally augmented fold system, `F = 0, g = 0`.
//! * [`HopfSystem`], the standard extended Hopf system with `3n + 2` unknowns.
//! * [`BpSystem`], the branch point system with `2n + 2` unknowns.
//!
//! The generic `Problem` trait has no `Dir` entries, so this module works on a
//! `&mut dyn ModelEval` plus the parameter values and the index of the free parameter.

use crate::branch::{Branch, Extras, Options, Point, SpecialPoint, StopReason};
use crate::error::EngineError;
use crate::model::ModelEval;
use crate::normal::special_coefficient;
use crate::palc::{FLOOR, residual_at_floor};
use crate::switch::branch_tangents;
use crate::tests_fn::{LP, Pair, conjugate_pair, leave_out, sitting_pairs};
use pc_ir::{EntryKind, Slot};
use pc_linalg::{Lu, eigenvalues, eigvec, null_left, null_right};
use std::sync::atomic::{AtomicBool, Ordering};

/// Newton iterations allowed for one refinement.
pub const MAX_REFINE_ITERS: usize = 20;

/// A nonlinear system `G(z) = 0` with square exact Jacobian, column-major.
pub trait DefiningSystem {
    /// Number of unknowns, equal to the number of equations.
    fn dim(&self) -> usize;
    /// Writes `G(z)` to `out` (`dim` values).
    fn residual(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError>;
    /// Writes `dG/dz` to `out` (`dim * dim` values, entry (i, j) at `i + dim * j`).
    fn jacobian(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError>;
}

/// Model access shared by the three systems: parameters with t appended, and helpers for
/// the entries they need.
pub(crate) struct Ctx<'a> {
    pub(crate) model: &'a mut dyn ModelEval,
    pub(crate) n: usize,
    n_p: usize,
    free: usize,
    /// Parameter values with t = 0 appended; entry `free` follows alpha.
    p: Vec<f64>,
}

impl<'a> Ctx<'a> {
    pub(crate) fn new(
        model: &'a mut dyn ModelEval,
        params: &[f64],
        free: usize,
    ) -> Result<Ctx<'a>, EngineError> {
        let (n, n_p) = (model.n(), model.n_p());
        if n == 0 || params.len() != n_p || free >= n_p {
            return Err(EngineError::BadProblem(
                "refinement: parameters or the free index do not fit the model".into(),
            ));
        }
        let mut p = params.to_vec();
        p.push(0.0);
        Ok(Ctx {
            model,
            n,
            n_p,
            free,
            p,
        })
    }

    pub(crate) fn set_alpha(&mut self, alpha: f64) {
        self.p[self.free] = alpha;
    }

    fn f(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let mut out = vec![0.0; self.n];
        self.model.eval(&EntryKind::F, u, &self.p, &[], &mut out)?;
        Ok(out)
    }

    fn jac_u(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let mut out = vec![0.0; self.n * self.n];
        self.model
            .eval(&EntryKind::JacU, u, &self.p, &[], &mut out)?;
        Ok(out)
    }

    /// The column of `JacP` for the free parameter.
    fn f_alpha(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let mut col = vec![0.0; self.n];
        let mut scratch = Vec::new();
        self.model
            .eval_jac_p_cols(&[self.free], u, &self.p, &mut scratch, &mut col)?;
        Ok(col)
    }

    /// `[A | F_alpha]`, n rows and n + 1 columns.
    pub(crate) fn f_x(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let mut m = self.jac_u(u)?;
        m.extend(self.f_alpha(u)?);
        Ok(m)
    }

    /// Unit vector of coordinate `k` of x = (u, alpha) inside the `Full` slot (u then all
    /// parameters): u_k for k < n, the free parameter for k = n.
    fn unit_full(&self, k: usize) -> Vec<f64> {
        let mut e = vec![0.0; self.n + self.n_p];
        e[if k < self.n { k } else { self.n + self.free }] = 1.0;
        e
    }

    /// `A_z q` for z = coordinate `k` of x: the entry `Dir([U, Full])` with directions
    /// (q, e_k).
    fn a_z_q(&mut self, u: &[f64], q: &[f64], k: usize) -> Result<Vec<f64>, EngineError> {
        let mut v = q.to_vec();
        v.extend(self.unit_full(k));
        let mut out = vec![0.0; self.n];
        self.model.eval(
            &EntryKind::Dir(vec![Slot::U, Slot::Full]),
            u,
            &self.p,
            &v,
            &mut out,
        )?;
        Ok(out)
    }

    /// `F_xx[a, b]` for directions a and b in x = (u, alpha) space (n + 1 values each).
    pub(crate) fn f_xx_dir(
        &mut self,
        u: &[f64],
        a: &[f64],
        b: &[f64],
    ) -> Result<Vec<f64>, EngineError> {
        let embed = |d: &[f64]| {
            let mut e = vec![0.0; self.n + self.n_p];
            e[..self.n].copy_from_slice(&d[..self.n]);
            e[self.n + self.free] = d[self.n];
            e
        };
        let mut v = embed(a);
        v.extend(embed(b));
        let mut out = vec![0.0; self.n];
        self.model.eval(
            &EntryKind::Dir(vec![Slot::Full, Slot::Full]),
            u,
            &self.p,
            &v,
            &mut out,
        )?;
        Ok(out)
    }

    /// `F_xx[e_j, e_k]` for coordinates j and k of x: `Dir([Full, Full])`.
    fn f_xx(&mut self, u: &[f64], j: usize, k: usize) -> Result<Vec<f64>, EngineError> {
        let mut v = self.unit_full(j);
        v.extend(self.unit_full(k));
        let mut out = vec![0.0; self.n];
        self.model.eval(
            &EntryKind::Dir(vec![Slot::Full, Slot::Full]),
            u,
            &self.p,
            &v,
            &mut out,
        )?;
        Ok(out)
    }
}

// ---------------------------------------------------------------------------------------
// LP: minimally augmented fold system

/// The fold (LP) system: unknowns `z = (u, alpha)` (n + 1 values), equations `F = 0` and
/// `g = 0`.
///
/// `g` comes from the bordered system `[[A, w_b], [v_bᵀ, 0]] (q; g) = (0; 1)`. By
/// Cramer's rule `g = det A / det [[A, w_b], [v_bᵀ, 0]]`, so `g = 0` exactly when A is
/// singular. The borders `v_b` (right null vector of A) and `w_b` (left null vector) are
/// taken at the starting point and stay fixed. The gradient is `g_z = -wᵀ (A_z q)` with
/// `[[Aᵀ, v_b], [w_bᵀ, 0]] (w; h) = (0; 1)`.
///
/// Source: Kuznetsov, "NBA Lecture 3: Equilibrium bifurcations of ODEs and their numerical
/// analysis" (Utrecht, 2011), sections "Continuation of LP bifurcation" and "Derivatives
/// of G" (the equilibrium case). The printed sign of eq. (4.5) in Govaerts, Kuznetsov and
/// Dhooge, SIAM J. Sci. Comput. 27 (2005) disagrees with this formula for the cycle case;
/// the tests check `g_z` against central differences.
pub struct LpSystem<'a> {
    ctx: Ctx<'a>,
    v_b: Vec<f64>,
    w_b: Vec<f64>,
    z0: Vec<f64>,
}

impl<'a> LpSystem<'a> {
    /// Builds the system with borders from A at `(u, alpha)`.
    pub fn new(
        model: &'a mut dyn ModelEval,
        params: &[f64],
        free: usize,
        u: &[f64],
        alpha: f64,
    ) -> Result<LpSystem<'a>, EngineError> {
        let mut ctx = Ctx::new(model, params, free)?;
        check_len(u, ctx.n)?;
        ctx.set_alpha(alpha);
        let a = ctx.jac_u(u)?;
        let n = ctx.n;
        let v_b = first(null_right(&a, n, n, 1)?)?;
        let w_b = first(null_left(&a, n, n, 1)?)?;
        let mut z0 = u.to_vec();
        z0.push(alpha);
        Ok(LpSystem { ctx, v_b, w_b, z0 })
    }

    /// The starting point `(u, alpha)`.
    pub fn start(&self) -> &[f64] {
        &self.z0
    }

    /// The bordered matrix `[[A, w_b], [v_bᵀ, 0]]`, (n + 1) square.
    fn bordered(&self, a: &[f64]) -> Vec<f64> {
        let n = self.ctx.n;
        let m = n + 1;
        let mut b = vec![0.0; m * m];
        for j in 0..n {
            for i in 0..n {
                b[i + m * j] = a[i + n * j];
            }
            b[n + m * j] = self.v_b[j];
        }
        for i in 0..n {
            b[i + m * n] = self.w_b[i];
        }
        b
    }
}

impl DefiningSystem for LpSystem<'_> {
    fn dim(&self) -> usize {
        self.ctx.n + 1
    }

    fn residual(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        self.ctx.set_alpha(z[n]);
        let f = self.ctx.f(&z[..n])?;
        let a = self.ctx.jac_u(&z[..n])?;
        let lu = Lu::new(&self.bordered(&a), n + 1)?;
        let mut rhs = vec![0.0; n + 1];
        rhs[n] = 1.0;
        lu.solve(&mut rhs)?;
        out[..n].copy_from_slice(&f);
        out[n] = rhs[n];
        Ok(())
    }

    fn jacobian(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        let m = n + 1;
        self.ctx.set_alpha(z[n]);
        let u = &z[..n];
        let a = self.ctx.jac_u(u)?;
        let fa = self.ctx.f_alpha(u)?;
        let lu = Lu::new(&self.bordered(&a), m)?;
        let mut qg = vec![0.0; m];
        qg[n] = 1.0;
        lu.solve(&mut qg)?;
        let mut wh = vec![0.0; m];
        wh[n] = 1.0;
        lu.solve_transpose(&mut wh)?;
        let q = &qg[..n];
        let w = &wh[..n];
        for j in 0..n {
            for i in 0..n {
                out[i + m * j] = a[i + n * j];
            }
        }
        for i in 0..n {
            out[i + m * n] = fa[i];
        }
        for k in 0..=n {
            let azq = self.ctx.a_z_q(u, q, k)?;
            out[n + m * k] = -w.iter().zip(&azq).map(|(a, b)| a * b).sum::<f64>();
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------------------
// H: standard extended system

/// The Hopf system: unknowns `z = (u, alpha, q_r, q_i, omega)` (3n + 2 values), equations
///
/// ```text
/// F = 0,  A q_r + omega q_i = 0,  A q_i - omega q_r = 0,  cᵀ q_r = 1,  cᵀ q_i = 0.
/// ```
///
/// Together the middle two say `A (q_r + i q_i) = i omega (q_r + i q_i)`.
///
/// Source: Griewank and Reddien, "The calculation of Hopf points by a direct method",
/// IMA J. Numer. Anal. 3 (1983) 295-303, eq. (3.1), as quoted in Boulle, Farrell and
/// Rognes, "Optimization of Hopf bifurcation points", arXiv:2201.11684, Sec. 2.2,
/// eq. (2.6). Their normalization is `<c,v> = 0, <c,w> = 1`; the one here is the same up
/// to a phase rotation of the eigenvector. The conditions for a nonsingular Jacobian are
/// not taken from a primary source; the tests report its smallest singular value.
pub struct HopfSystem<'a> {
    ctx: Ctx<'a>,
    c: Vec<f64>,
    z0: Vec<f64>,
}

impl<'a> HopfSystem<'a> {
    /// Builds the system near `(u, alpha)` from the eigenvalue `lambda` of A closest to
    /// `+i omega` (`lambda.1 > 0`). `c` is the real part of the unit eigenvector of
    /// `lambda`; the eigenvector is then scaled by a complex factor so that `cᵀq_r = 1`
    /// and `cᵀq_i = 0`.
    pub fn new(
        model: &'a mut dyn ModelEval,
        params: &[f64],
        free: usize,
        u: &[f64],
        alpha: f64,
        lambda: (f64, f64),
    ) -> Result<HopfSystem<'a>, EngineError> {
        let mut ctx = Ctx::new(model, params, free)?;
        let n = ctx.n;
        check_len(u, n)?;
        if lambda.1.is_nan() || lambda.1 <= 0.0 {
            return Err(EngineError::Singular(
                "no eigenvalue with positive imaginary part".into(),
            ));
        }
        ctx.set_alpha(alpha);
        let a = ctx.jac_u(u)?;
        let (re, im) = eigvec(&a, n, lambda)?;
        // The eigenvector has an arbitrary phase. Rotate it so that its component of
        // largest modulus is real; then Re has an entry of at least 1/sqrt(n) and c is
        // never close to zero.
        let big = (0..n)
            .max_by(|&i, &j| re[i].hypot(im[i]).total_cmp(&re[j].hypot(im[j])))
            .unwrap_or(0);
        let theta = im[big].atan2(re[big]);
        let (sn, cs) = theta.sin_cos();
        let rot_re: Vec<f64> = (0..n).map(|i| re[i] * cs + im[i] * sn).collect();
        let rot_im: Vec<f64> = (0..n).map(|i| im[i] * cs - re[i] * sn).collect();
        let (re, im) = (rot_re, rot_im);
        let c = re.clone();
        let s: f64 = c.iter().zip(&re).map(|(a, b)| a * b).sum();
        let t: f64 = c.iter().zip(&im).map(|(a, b)| a * b).sum();
        // (s + i t) is cᵀ(re + i im); divide the eigenvector by it.
        let d = s * s + t * t;
        let (fr, fi) = (s / d, -t / d);
        let mut z0 = u.to_vec();
        z0.push(alpha);
        z0.extend((0..n).map(|i| re[i] * fr - im[i] * fi));
        z0.extend((0..n).map(|i| re[i] * fi + im[i] * fr));
        z0.push(lambda.1);
        Ok(HopfSystem { ctx, c, z0 })
    }

    /// The starting point `(u, alpha, q_r, q_i, omega)`.
    pub fn start(&self) -> &[f64] {
        &self.z0
    }
}

impl DefiningSystem for HopfSystem<'_> {
    fn dim(&self) -> usize {
        3 * self.ctx.n + 2
    }

    fn residual(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        self.ctx.set_alpha(z[n]);
        let u = &z[..n];
        let qr = &z[n + 1..2 * n + 1];
        let qi = &z[2 * n + 1..3 * n + 1];
        let om = z[3 * n + 1];
        let f = self.ctx.f(u)?;
        let a = self.ctx.jac_u(u)?;
        out[..n].copy_from_slice(&f);
        for i in 0..n {
            let (mut r1, mut r2) = (om * qi[i], -om * qr[i]);
            for j in 0..n {
                r1 += a[i + n * j] * qr[j];
                r2 += a[i + n * j] * qi[j];
            }
            out[n + i] = r1;
            out[2 * n + i] = r2;
        }
        out[3 * n] = dot(&self.c, qr) - 1.0;
        out[3 * n + 1] = dot(&self.c, qi);
        Ok(())
    }

    fn jacobian(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        let dim = 3 * n + 2;
        self.ctx.set_alpha(z[n]);
        let u = &z[..n];
        let qr = &z[n + 1..2 * n + 1];
        let qi = &z[2 * n + 1..3 * n + 1];
        let om = z[3 * n + 1];
        let a = self.ctx.jac_u(u)?;
        let fa = self.ctx.f_alpha(u)?;
        out.fill(0.0);
        let at = |i: usize, j: usize| i + dim * j;
        for i in 0..n {
            for j in 0..n {
                let aij = a[i + n * j];
                out[at(i, j)] = aij;
                out[at(n + i, n + 1 + j)] = aij;
                out[at(2 * n + i, 2 * n + 1 + j)] = aij;
            }
            out[at(i, n)] = fa[i];
            out[at(n + i, 2 * n + 1 + i)] = om;
            out[at(2 * n + i, n + 1 + i)] = -om;
            out[at(n + i, 3 * n + 1)] = qi[i];
            out[at(2 * n + i, 3 * n + 1)] = -qr[i];
            out[at(3 * n, n + 1 + i)] = self.c[i];
            out[at(3 * n + 1, 2 * n + 1 + i)] = self.c[i];
        }
        for k in 0..=n {
            let dr = self.ctx.a_z_q(u, qr, k)?;
            let di = self.ctx.a_z_q(u, qi, k)?;
            for i in 0..n {
                out[at(n + i, k)] = dr[i];
                out[at(2 * n + i, k)] = di[i];
            }
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------------------
// BP: branch point system

/// The branch point system: unknowns `z = (u, alpha, b, phi)` (2n + 2 values), equations
///
/// ```text
/// F(x) + b phi = 0,   F_xᵀ phi = 0,   phiᵀ phi - 1 = 0.
/// ```
///
/// `b` is the amount by which a perturbation `F = -b phi` would unfold the point, and is
/// 0 at a branch point. The start is `b = 0` with `phi` the left null vector of `F_x`.
/// The Jacobian block of `F_xᵀ phi` with respect to x has entries `phiᵀ F_xx[e_j, e_k]`.
///
/// Source: derived, not from a primary source. At a simple branch point (`dim ker F_x = 2`
/// and the 2 x 2 matrix `alpha_ij = psiᵀ F_xx[tau_i, tau_j]` nonsingular, with the
/// definition from Allgower and Georg, "Introduction to Numerical Continuation Methods",
/// Def. 8.1.11) the Jacobian is nonsingular exactly when `alpha` is nonsingular. Proof: a
/// null vector `(dx, db, dphi)` satisfies `F_x dx + phi db = 0`, `H dx + F_xᵀ dphi = 0`
/// with `H = sum_i phi_i F_i`, and `phiᵀ dphi = 0`. Multiplying the first row by `phiᵀ`
/// gives `db = 0`, so `dx = sum xi_i tau_i` lies in `ker F_x`. Multiplying the second row
/// by `tau_jᵀ`, which is orthogonal to the range of `F_xᵀ`, gives `alpha xi = 0`, so
/// `xi = 0`. Then `F_xᵀ dphi = 0` makes `dphi` parallel to `phi`, and `phiᵀ dphi = 0`
/// gives `dphi = 0`. Conversely, a singular `alpha` gives a null vector. Along a regular
/// branch (`rank F_x = n`), `F_xᵀ phi = 0` has only `phi = 0`, so the system has no
/// spurious solutions there. The tests check the rank numerically and report the smallest
/// singular value.
pub struct BpSystem<'a> {
    ctx: Ctx<'a>,
    z0: Vec<f64>,
}

impl<'a> BpSystem<'a> {
    /// Builds the system with `phi` from the left null vector of `F_x` at `(u, alpha)`.
    pub fn new(
        model: &'a mut dyn ModelEval,
        params: &[f64],
        free: usize,
        u: &[f64],
        alpha: f64,
    ) -> Result<BpSystem<'a>, EngineError> {
        BpSystem::new_from(model, params, free, u, alpha, 0)
    }

    /// [`BpSystem::new`] with `phi` from the left singular vector `skip` places above the
    /// smallest one.
    fn new_from(
        model: &'a mut dyn ModelEval,
        params: &[f64],
        free: usize,
        u: &[f64],
        alpha: f64,
        skip: usize,
    ) -> Result<BpSystem<'a>, EngineError> {
        let mut ctx = Ctx::new(model, params, free)?;
        let n = ctx.n;
        check_len(u, n)?;
        ctx.set_alpha(alpha);
        let fx = ctx.f_x(u)?;
        let mut vectors = null_left(&fx, n, n + 1, skip + 1)?;
        let phi = vectors
            .pop()
            .ok_or_else(|| EngineError::Singular("no null vector".into()))?;
        let mut z0 = u.to_vec();
        z0.push(alpha);
        z0.push(0.0);
        z0.extend(phi);
        Ok(BpSystem { ctx, z0 })
    }

    /// The starting point `(u, alpha, b, phi)`.
    pub fn start(&self) -> &[f64] {
        &self.z0
    }
}

impl DefiningSystem for BpSystem<'_> {
    fn dim(&self) -> usize {
        2 * self.ctx.n + 2
    }

    fn residual(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        self.ctx.set_alpha(z[n]);
        let u = &z[..n];
        let b = z[n + 1];
        let phi = &z[n + 2..];
        let f = self.ctx.f(u)?;
        let fx = self.ctx.f_x(u)?;
        for i in 0..n {
            out[i] = f[i] + b * phi[i];
        }
        for k in 0..=n {
            out[n + k] = dot(&fx[k * n..(k + 1) * n], phi);
        }
        out[2 * n + 1] = dot(phi, phi) - 1.0;
        Ok(())
    }

    fn jacobian(&mut self, z: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.ctx.n;
        let dim = 2 * n + 2;
        self.ctx.set_alpha(z[n]);
        let u = &z[..n];
        let b = z[n + 1];
        let phi = &z[n + 2..];
        let fx = self.ctx.f_x(u)?;
        out.fill(0.0);
        let at = |i: usize, j: usize| i + dim * j;
        for k in 0..=n {
            for i in 0..n {
                let v = fx[i + n * k];
                out[at(i, k)] = v;
                out[at(n + k, n + 2 + i)] = v;
            }
        }
        for i in 0..n {
            out[at(i, n + 1)] = phi[i];
            out[at(i, n + 2 + i)] = b;
            out[at(2 * n + 1, n + 2 + i)] = 2.0 * phi[i];
        }
        for j in 0..=n {
            for k in j..=n {
                let v = dot(phi, &self.ctx.f_xx(u, j, k)?);
                out[at(n + j, k)] = v;
                out[at(n + k, j)] = v;
            }
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------------------
// Newton

/// One Newton iteration as logged: inf-norm of the residual before the step and inf-norm
/// of the step.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NewtonStep {
    pub residual: f64,
    pub step: f64,
}

/// Result of [`newton`].
#[derive(Clone, Debug)]
pub struct NewtonResult {
    pub z: Vec<f64>,
    pub log: Vec<NewtonStep>,
}

fn norm_inf(v: &[f64]) -> f64 {
    v.iter().fold(0.0, |m, x| {
        if m.is_nan() || x.is_nan() {
            f64::NAN
        } else {
            m.max(x.abs())
        }
    })
}

/// Whether every |g_i| is at most `tol` times the size of row i of the column-major matrix
/// `jac` (the sum of the moduli of its entries, at least 1), or at the rounding floor of
/// equation i, `FLOOR` times sum_j |J_ij z_j|. `jac` has `g.len()` rows and `z.len()` columns.
fn within_rows(g: &[f64], jac: &[f64], z: &[f64], tol: f64) -> bool {
    let n = g.len();
    g.iter().enumerate().all(|(i, v)| {
        let entries = || jac.iter().skip(i).step_by(n);
        let row: f64 = entries().map(|a| a.abs()).sum();
        let terms: f64 = entries().zip(z).map(|(a, z)| (a * z).abs()).sum();
        v.abs() <= (tol * row.max(1.0)).max(FLOOR * terms)
    })
}

/// Newton's method on `sys` from `z0`. Converged when the step satisfies
/// `‖Δz‖∞ <= tol_refine * max(1, ‖z‖∞)` and the residual at the new point satisfies
/// `‖G‖∞ <= tol_f`. At most [`MAX_REFINE_ITERS`] iterations. When none of them met the
/// residual test and the last step was short enough, each equation is measured against the
/// size of its row of the Jacobian (`within_rows`). The cancel flag is read before each
/// iteration and gives `Cancelled`.
pub fn newton(
    sys: &mut dyn DefiningSystem,
    z0: &[f64],
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<NewtonResult, EngineError> {
    let dim = sys.dim();
    if z0.len() != dim {
        return Err(EngineError::BadProblem(
            "refinement: start has the wrong length".into(),
        ));
    }
    let mut z = z0.to_vec();
    let mut g = vec![0.0; dim];
    pc_linalg::room(dim, dim)?;
    let mut jac = vec![0.0; dim * dim];
    let mut log = Vec::new();
    let mut res = f64::INFINITY;
    // Whether the last step was short enough.
    let mut short = false;
    for _ in 0..MAX_REFINE_ITERS {
        if cancel.load(Ordering::Relaxed) {
            return Err(EngineError::Cancelled);
        }
        sys.residual(&z, &mut g)?;
        let before = norm_inf(&g);
        sys.jacobian(&z, &mut jac)?;
        let lu = Lu::new(&jac, dim)?;
        for gi in g.iter_mut() {
            *gi = -*gi;
        }
        lu.solve(&mut g)?;
        for (zi, d) in z.iter_mut().zip(&g) {
            *zi += d;
        }
        let step = norm_inf(&g);
        log.push(NewtonStep {
            residual: before,
            step,
        });
        if !z.iter().all(|v| v.is_finite()) {
            return Err(EngineError::NotFinite("refinement iterate".into()));
        }
        short = step <= opts.tol_refine * norm_inf(&z).max(1.0);
        if short {
            sys.residual(&z, &mut g)?;
            res = norm_inf(&g);
            if res <= opts.tol_f {
                return Ok(NewtonResult { z, log });
            }
        }
    }
    // In a stiff system the rounding error of one equation can exceed tol_f however many
    // steps follow. Each equation is then measured against the size of its own row of the
    // Jacobian, the one of the last step.
    if short {
        sys.residual(&z, &mut g)?;
        if within_rows(&g, &jac, &z, opts.tol_f) {
            return Ok(NewtonResult { z, log });
        }
    }
    Err(EngineError::NewtonFailed {
        iters: MAX_REFINE_ITERS,
        residual: res,
    })
}

// ---------------------------------------------------------------------------------------
// Refining a special point

/// A refined special point.
#[derive(Clone, Debug)]
pub struct Refined {
    pub u: Vec<f64>,
    pub alpha: f64,
    /// Hopf frequency, for H only.
    pub omega: Option<f64>,
    /// Eigenvalues of A at the refined point.
    pub eigenvalues: Vec<(f64, f64)>,
    pub log: Vec<NewtonStep>,
}

/// Refines the special point `sp` with the system of its label. Returns `Ok(None)` for a
/// label without a system (NSA). Errors from the model or the linear algebra are
/// returned as they are; the caller treats all of them except `Cancelled` as a failed
/// refinement.
pub fn refine_special(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    sp: &SpecialPoint,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Option<Refined>, EngineError> {
    match solve_special(model, params, free, sp, &[], opts, cancel)? {
        Some((_, Some(off))) => Err(EngineError::BadProblem(format!(
            "no branch point here: the equations of an equilibrium are off by {off:.1e} \
             at the solution of the branch point system"
        ))),
        r => Ok(r.map(|(refined, _)| refined)),
    }
}

/// How far the solution `r` of a defining system is from the located point `at`, in the
/// inf-norm of (u, alpha).
fn moved(r: &Refined, at: &Point) -> f64 {
    r.u.iter()
        .zip(&at.u)
        .chain(std::iter::once((&r.alpha, &at.alpha)))
        .fold(0.0_f64, |m, (a, b)| m.max((a - b).abs()))
}

/// The eigenvalue with positive imaginary part closest to the imaginary axis, which starts
/// the Hopf system. The members of the conjugate pairs among `sitting`, which sum to zero on
/// the whole step, are not asked.
fn crossing_eigenvalue(eigs: &[(f64, f64)], sitting: &[Pair]) -> Option<(f64, f64)> {
    let skip = leave_out(eigs, sitting);
    let stays = |k: usize| {
        skip.iter()
            .any(|&(i, j)| (i == k || j == k) && conjugate_pair(eigs[i], eigs[j]))
    };
    eigs.iter()
        .enumerate()
        .filter(|&(k, e)| e.1 > 0.0 && !stays(k))
        .min_by(|a, b| a.1.0.abs().total_cmp(&b.1.0.abs()))
        .map(|(_, &e)| e)
}

/// Whether the branch point located at `at` is none, by the test that takes a BP off the
/// list after the run: the branch point system converges within `reach` to a point that is
/// no equilibrium. The question is only whether the solution is an equilibrium, so where
/// Newton does not converge it is tried once more with steps of `tol_x` as short enough:
/// beside a stiff coupling rounding keeps the step above `tol_refine` more often than not.
/// A system that does not converge then says nothing. Only a cancel or a recursion cap error
/// is an `Err`.
pub(crate) fn broken_branch_point(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    at: &Point,
    reach: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, EngineError> {
    let sp = SpecialPoint {
        label: "BP".to_string(),
        index: 0,
        point: at.clone(),
        extras: Extras::default(),
    };
    let mut solved = solve_special(model, params, free, &sp, &[], opts, cancel);
    if matches!(solved, Err(EngineError::NewtonFailed { .. })) && opts.tol_x > opts.tol_refine {
        let loose = Options {
            tol_refine: opts.tol_x,
            ..opts.clone()
        };
        solved = solve_special(model, params, free, &sp, &[], &loose, cancel);
    }
    match solved {
        Ok(Some((r, off))) => Ok(off.is_some() && moved(&r, at) <= reach),
        Err(e @ EngineError::Cancelled) => Err(e),
        Err(e) if e.is_call_limit() => Err(e),
        _ => Ok(false),
    }
}

/// Whether the branch point system, started at one of `ends` of a step, converges to an
/// equilibrium that is no farther from either end than two step lengths. Only a cancel or a
/// recursion cap error is an `Err`.
pub(crate) fn branch_point_on(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    ends: [&Point; 2],
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, EngineError> {
    let reach = 2.0 * ends[1].h;
    for from in ends {
        let sp = SpecialPoint {
            label: "BP".to_string(),
            index: 0,
            point: from.clone(),
            extras: Extras::default(),
        };
        match solve_special(model, params, free, &sp, &[], opts, cancel) {
            Ok(Some((r, None))) if ends.iter().all(|e| moved(&r, e) <= reach) => return Ok(true),
            Err(e @ EngineError::Cancelled) => return Err(e),
            Err(e) if e.is_call_limit() => return Err(e),
            _ => {}
        }
    }
    Ok(false)
}

/// Whether a simple branch point lies by the step between `ends`: the branch point system
/// from the middle of the step converges within `reach` to an equilibrium where two
/// branches cross. Only a cancel or a recursion cap error is an `Err`.
pub(crate) fn branch_point_between(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    [from, to]: [&Point; 2],
    reach: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, EngineError> {
    let mut mid = from.clone();
    for (a, b) in mid.u.iter_mut().zip(&to.u) {
        *a = 0.5 * (*a + b);
    }
    mid.alpha = 0.5 * (from.alpha + to.alpha);
    let sp = SpecialPoint {
        label: "BP".to_string(),
        index: 0,
        point: mid,
        extras: Extras::default(),
    };
    let bp = match solve_special(model, params, free, &sp, &[], opts, cancel) {
        Ok(Some((r, None))) if moved(&r, &sp.point) <= reach => r,
        Err(e @ EngineError::Cancelled) => return Err(e),
        Err(e) if e.is_call_limit() => return Err(e),
        _ => return Ok(false),
    };
    match branch_tangents(model, params, free, &bp.u, bp.alpha, &from.tangent) {
        Ok(_) => Ok(true),
        Err(e) if e.is_call_limit() => Err(e),
        Err(_) => Ok(false),
    }
}

/// The unknowns `(u, alpha)` of the solution of the Hopf system from `from`; `None` when it
/// does not converge to one. Only a cancel or a recursion cap error is an `Err`.
pub(crate) fn refined_hopf(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    from: &Point,
    sitting: &[Pair],
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Option<Vec<f64>>, EngineError> {
    let sp = SpecialPoint {
        label: "H".to_string(),
        index: 0,
        point: from.clone(),
        extras: Extras::default(),
    };
    match solve_special(model, params, free, &sp, sitting, opts, cancel) {
        Ok(Some((r, _))) => Ok(Some(r.u.into_iter().chain([r.alpha]).collect())),
        Err(e @ EngineError::Cancelled) => Err(e),
        Err(e) if e.is_call_limit() => Err(e),
        _ => Ok(None),
    }
}

/// A solution of the defining system of a special point. The second value is set when a
/// branch point system converged to a point that is no equilibrium, and holds the largest
/// |F| there.
type Solution = Option<(Refined, Option<f64>)>;

/// The Newton solve behind [`refine_special`].
fn solve_special(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    sp: &SpecialPoint,
    sitting: &[Pair],
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Solution, EngineError> {
    solve_special_from(model, params, free, sp, sitting, 0, opts, cancel)
}

/// [`solve_special`] with the branch point system started from the left singular vector
/// `skip` places above the smallest one.
#[allow(clippy::too_many_arguments)]
fn solve_special_from(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    sp: &SpecialPoint,
    sitting: &[Pair],
    skip: usize,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Solution, EngineError> {
    let n = model.n();
    // On the residual of a map the stored eigenvalues are the multipliers, those of G_u + I.
    let shift = model.map_residual();
    let (u, alpha) = (&sp.point.u, sp.point.alpha);
    let (z, log, omega) = match sp.label.as_str() {
        "LP" => {
            let mut s = LpSystem::new(model, params, free, u, alpha)?;
            let z0 = s.start().to_vec();
            let r = newton(&mut s, &z0, opts, cancel)?;
            (r.z, r.log, None)
        }
        "BP" => {
            let mut s = BpSystem::new_from(model, params, free, u, alpha, skip)?;
            let z0 = s.start().to_vec();
            let r = newton(&mut s, &z0, opts, cancel)?;
            (r.z, r.log, None)
        }
        "H" => {
            let lambda = crossing_eigenvalue(&sp.point.eigenvalues, sitting)
                .ok_or_else(|| EngineError::Singular("no complex pair at the point".into()))?;
            let mut s = HopfSystem::new(model, params, free, u, alpha, lambda)?;
            let z0 = s.start().to_vec();
            let r = newton(&mut s, &z0, opts, cancel)?;
            let om = r.z[3 * n + 1];
            if om.is_nan() || om <= 0.0 {
                return Err(EngineError::Singular(
                    "refined frequency is not positive".into(),
                ));
            }
            (r.z, r.log, Some(om))
        }
        _ => return Ok(None),
    };
    let u_new = z[..n].to_vec();
    let alpha_new = z[n];
    let mut ctx = Ctx::new(model, params, free)?;
    ctx.set_alpha(alpha_new);
    let mut a = ctx.jac_u(&u_new)?;
    if shift {
        for i in 0..n {
            a[i + n * i] += 1.0;
        }
    }
    let eigenvalues = eigenvalues(&a, n)?;
    // A branch point is an equilibrium. The branch point system also has solutions with
    // b != 0, where F = -b phi, near a branch point that a small term has broken apart.
    let mut off = None;
    if sp.label == "BP" {
        let f = ctx.f(&u_new)?;
        // The floor of the terms alone: the size of a row of F_x times TolF, or times eps,
        // beside a stiff coupling is more than what broke a branch point apart.
        if !residual_at_floor(&f, &ctx.f_x(&u_new)?, &z[..n + 1], opts.tol_f) {
            off = Some(norm_inf(&f));
        }
    }
    let refined = Refined {
        u: u_new,
        alpha: alpha_new,
        omega,
        eigenvalues,
        log,
    };
    Ok(Some((refined, off)))
}

/// An equation at a refined branch point that is above this many units of rounding of
/// `1 + sum_j |dF_i/dx_j| (1 + |x_j|)`, over the states and the parameter, does not prove the
/// point, although it is within `tol_f`.
const LOOSE_ULPS: f64 = 1024.0;

/// The largest such equation at `(u, alpha)`; `None` where every one is at rounding.
fn loose_residual(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    (u, alpha): (&[f64], f64),
) -> Result<Option<f64>, EngineError> {
    let n = model.n();
    let mut ctx = Ctx::new(model, params, free)?;
    ctx.set_alpha(alpha);
    let f = ctx.f(u)?;
    let jac = ctx.f_x(u)?;
    let mut worst = 0.0_f64;
    for (i, v) in f.iter().enumerate() {
        let row = jac.iter().skip(i).step_by(n);
        let x = u.iter().chain(std::iter::once(&alpha));
        let terms: f64 = row.zip(x).map(|(a, x)| a.abs() * (1.0 + x.abs())).sum();
        if v.abs() > LOOSE_ULPS * f64::EPSILON * (1.0 + terms) {
            worst = worst.max(v.abs());
        }
    }
    Ok((worst > 0.0).then_some(worst))
}

/// A TolF below an equation that is off by `by`, to name in a warning. Written as text: a
/// power of ten need not print as one, and `powi` with a variable exponent links the x87
/// `pow` on windows-gnu.
fn finer_tol_f(by: f64) -> String {
    format!("1e{}", by.log10().round() as i32 - 1)
}

/// How small the parameter part of the unit tangent of the followed branch at a branch
/// point must be, against the larger LP test at the two ends of the step, for the branch to
/// turn there.
const TURN_TOL: f64 = 1e-8;

/// The fold system is singular where the followed branch itself turns at a branch point, as
/// the curved branch of a pitchfork does, so Newton cannot refine that LP. It then takes the
/// point of the refined BP of the same step, counts as refined and loses its warnings. An LP
/// beside a BP at which the branch does not turn is left as it is.
fn take_branch_point(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    tol_f: f64,
    cancel: &AtomicBool,
    branch: &mut Branch,
) {
    for k in 0..branch.specials.len() {
        let lp = &branch.specials[k];
        if lp.label != "LP" || lp.extras.refined || lp.index == 0 {
            continue;
        }
        let Some(bp) = branch
            .specials
            .iter()
            .find(|s| s.label == "BP" && s.index == lp.index && s.extras.refined)
        else {
            continue;
        };
        let (Some(a), Some(b)) = (branch.points.get(lp.index - 1), branch.points.get(lp.index))
        else {
            continue;
        };
        let near = 2.0 * b.h.max(lp.point.h);
        let off = lp
            .point
            .u
            .iter()
            .zip(&bp.point.u)
            .chain(std::iter::once((&lp.point.alpha, &bp.point.alpha)))
            .fold(0.0_f64, |m, (x, y)| m.max((x - y).abs()));
        if off > near || cancel.load(Ordering::Relaxed) {
            continue;
        }
        // The secant of the step names the followed branch. The tangent of the located BP
        // cannot: the bordered matrix is nearly singular there.
        let secant: Vec<f64> =
            b.u.iter()
                .zip(&a.u)
                .chain(std::iter::once((&b.alpha, &a.alpha)))
                .map(|(x, y)| x - y)
                .collect();
        let tangents = branch_tangents(model, params, free, &bp.point.u, bp.point.alpha, &secant);
        let followed = match tangents {
            Ok((followed, _)) => followed,
            Err(e) if e.is_call_limit() => {
                branch.end_with_error(e);
                return;
            }
            Err(_) => continue,
        };
        // The parameter part of the tangent is the LP test of an equilibrium branch.
        let ends = a.tests[LP].abs().max(b.tests[LP].abs());
        let turn = followed.last().map_or(f64::NAN, |t| t.abs());
        // A NaN keeps the LP as it is.
        if turn
            .partial_cmp(&(TURN_TOL * ends))
            .is_none_or(|o| o.is_gt())
        {
            continue;
        }
        let (u, alpha, eigenvalues) = (
            bp.point.u.clone(),
            bp.point.alpha,
            bp.point.eigenvalues.clone(),
        );
        // Where only TolF makes the BP an equilibrium, a small term may have broken it apart
        // and the fold may lie away from it, so the point is shown there but not as refined.
        let by = match loose_residual(model, params, free, (&u, alpha)) {
            Ok(by) => by,
            Err(e) if e.is_call_limit() => {
                branch.end_with_error(e);
                return;
            }
            Err(_) => continue,
        };
        let index = lp.index;
        let sp = &mut branch.specials[k];
        sp.point.u = u;
        sp.point.alpha = alpha;
        sp.point.eigenvalues = eigenvalues;
        sp.extras.refined = by.is_none();
        for stale in [
            format!("could not refine LP near point {index}"),
            format!(
                "the search for LP between points {} and {index} did not converge",
                index - 1
            ),
        ] {
            if let Some(at) = branch.warnings.iter().position(|w| *w == stale) {
                branch.warnings.remove(at);
            }
        }
        if let Some(by) = by {
            branch.warnings.push(format!(
                "the LP near point {index} cannot be told from the branch point at tol_f = \
                 {tol_f:e}: it is shown there, not refined, and the fold may lie away from it; \
                 run again with tol_f = {}",
                finer_tol_f(by)
            ));
        }
    }
}

/// Refines every LP, BP and H in `branch.specials`. A refined point takes the Newton
/// `(u, alpha)` and the eigenvalues of A there, and gets `refined = true` (and `omega`
/// for H); its tangent and tests stay those of the located point. A failure keeps the
/// located point and pushes "could not refine <label> near point <index>" to
/// `branch.warnings`. A recursion cap error (SPEC 8af-5) is no failure of one point: it sets
/// `branch.stop` to `Error` and ends the loop, keeping the points and the specials. A result
/// that moved the point by more than twice the step length (the larger of the located
/// point's and the step that reached it) counts as a failure, since Newton then found a
/// different solution. `Cancelled` sets `branch.stop` to
/// `Cancelled` and ends the loop. A BP whose system converged to a point that is no
/// equilibrium is no branch point: it is removed from the list, with a warning.
pub fn refine_specials(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    opts: &Options,
    cancel: &AtomicBool,
    branch: &mut Branch,
) {
    refine_each(model, params, free, opts, cancel, branch);
    if !cancel.load(Ordering::Relaxed) {
        take_branch_point(model, params, free, opts.tol_f, cancel, branch);
    }
    // `refine_each` clears the label of a special that is none.
    branch.specials.retain(|sp| !sp.label.is_empty());
    one_of_each_branch_point(branch);
}

/// The directions above the smallest singular value that a failed branch point system is
/// also started from.
const OTHER_STARTS: usize = 3;

/// Whether the error of a solve ends the refinement.
fn stops(solved: &Result<Solution, EngineError>) -> bool {
    matches!(solved, Err(e) if *e == EngineError::Cancelled || e.is_call_limit())
}

/// Whether the solve gave a solution within `reach` of the located point `sp`. A zero reach
/// means a hand-made point without a step, with nothing to compare.
fn kept(solved: &Result<Solution, EngineError>, sp: &SpecialPoint, reach: f64) -> bool {
    matches!(solved, Ok(Some((r, _))) if reach <= 0.0 || moved(r, &sp.point) <= reach)
}

/// Beside a direction far slower than the states that cross at a branch point, the smallest
/// singular vector at the located point is that direction, and the branch point system
/// started from it fails. It is then started from the next ones. `Some` is a solution that
/// is an equilibrium within `reach`, or the error that ends the refinement.
fn other_start(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    sp: &SpecialPoint,
    reach: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Option<Result<Solution, EngineError>> {
    (1..model.n().min(OTHER_STARTS + 1)).find_map(|skip| {
        let solved = solve_special_from(model, params, free, sp, &[], skip, opts, cancel);
        let good = matches!(solved, Ok(Some((_, None)))) && kept(&solved, sp, reach);
        (good || stops(&solved)).then_some(solved)
    })
}

fn refine_each(
    model: &mut dyn ModelEval,
    params: &[f64],
    free: usize,
    opts: &Options,
    cancel: &AtomicBool,
    branch: &mut Branch,
) {
    for k in 0..branch.specials.len() {
        if cancel.load(Ordering::Relaxed) {
            branch.stop = StopReason::Cancelled;
            return;
        }
        let sp = &branch.specials[k];
        // The pairs that sum to zero at both ends of the step of a Hopf point.
        let at = sp.index.max(1);
        let sitting = match (branch.points.get(at - 1), branch.points.get(at)) {
            (Some(a), Some(b)) if sp.label == "H" => sitting_pairs(&a.eigenvalues, &b.eigenvalues),
            _ => Vec::new(),
        };
        let reach = 2.0
            * branch
                .points
                .get(sp.index)
                .map_or(0.0, |q| q.h)
                .max(sp.point.h);
        let mut solved = solve_special(model, params, free, sp, &sitting, opts, cancel);
        if sp.label == "BP" && !stops(&solved) && !kept(&solved, sp, reach) {
            solved = other_start(model, params, free, sp, reach, opts, cancel).unwrap_or(solved);
        }
        match solved {
            Ok(Some((r, off))) => {
                let moved = moved(&r, &sp.point);
                // A zero reach means a hand-made point without a step; nothing to compare.
                if reach > 0.0 && (moved.is_nan() || moved > reach) {
                    let msg = format!("could not refine {} near point {}", sp.label, sp.index);
                    branch.warnings.push(msg);
                    continue;
                }
                // The search that gave up on this point no longer describes it.
                let stale = format!(
                    "the search for {} between points {} and {} did not converge",
                    sp.label,
                    sp.index.saturating_sub(1),
                    sp.index
                );
                if let Some(off) = off {
                    let msg = format!(
                        "no branch point near point {}: the equations of an equilibrium are \
                         off by {off:.1e} where one was found, so it has no label; the run \
                         may have changed branch there, so check it with a smaller Hmax",
                        sp.index
                    );
                    branch.warnings.retain(|w| *w != stale);
                    branch.warnings.push(msg);
                    branch.specials[k].label.clear();
                    continue;
                }
                let sp = &mut branch.specials[k];
                sp.point.u = r.u;
                sp.point.alpha = r.alpha;
                sp.point.eigenvalues = r.eigenvalues;
                sp.extras.omega = r.omega;
                sp.extras.refined = true;
                branch.warnings.retain(|w| *w != stale);
                if sp.label == "BP"
                    && let Ok(Some(by)) =
                        loose_residual(model, params, free, (&sp.point.u, sp.point.alpha))
                {
                    let finer = finer_tol_f(by);
                    branch.warnings.push(format!(
                        "the equations at the BP near point {} are off by {by:.1e}, within tol_f = \
                         {:e} but far above rounding, so a small term may have broken the branch \
                         point apart and the run may have changed branch there; run again with \
                         tol_f = {finer}",
                        sp.index, opts.tol_f
                    ));
                }
                // LP and H also get their normal form coefficient at the refined point.
                let sp = &branch.specials[k];
                match special_coefficient(model, params, free, sp) {
                    Ok(Some((c, norm))) => {
                        let ex = &mut branch.specials[k].extras;
                        ex.coefficient = Some(c);
                        ex.normalization = Some(norm.to_string());
                    }
                    Ok(None) => {}
                    Err(EngineError::Cancelled) => {
                        branch.stop = StopReason::Cancelled;
                        return;
                    }
                    // A recursion cap error ends the run, never a warning (SPEC 8af-5).
                    Err(e) if e.is_call_limit() => {
                        branch.end_with_error(e);
                        return;
                    }
                    Err(e) => {
                        let (name, label) = if sp.label == "H" {
                            ("first Lyapunov coefficient l1", "H")
                        } else {
                            ("fold coefficient a", "LP")
                        };
                        branch.warnings.push(format!(
                            "could not compute the {name} of the {label} point near point {}: {}",
                            sp.index,
                            crate::normal::why_no_coefficient(&e)
                        ));
                    }
                }
            }
            Ok(None) => {}
            Err(EngineError::Cancelled) => {
                branch.stop = StopReason::Cancelled;
                return;
            }
            Err(e) if e.is_call_limit() => {
                branch.end_with_error(e);
                return;
            }
            Err(_) => {
                let msg = format!("could not refine {} near point {}", sp.label, sp.index);
                branch.warnings.push(msg);
            }
        }
    }
    if cancel.load(Ordering::Relaxed) {
        branch.stop = StopReason::Cancelled;
    }
}

fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

fn check_len(u: &[f64], n: usize) -> Result<(), EngineError> {
    if u.len() == n {
        Ok(())
    } else {
        Err(EngineError::BadProblem(format!(
            "expected {n} state values, got {}",
            u.len()
        )))
    }
}

fn first(mut v: Vec<Vec<f64>>) -> Result<Vec<f64>, EngineError> {
    if v.is_empty() {
        Err(EngineError::Singular("no null vector".into()))
    } else {
        Ok(v.swap_remove(0))
    }
}

/// Two BP points and the computed point between their steps are one point where they are
/// this close, relative to `1 + |x|`.
const SAME_BP: f64 = 1e-9;

/// Where a computed point lands on a branch point, the sign of `psi_BP` there is that of
/// rounding, and both steps beside it find the point. One of the two is kept, a refined one
/// if only one is, and the warnings that name the other one go with it.
fn one_of_each_branch_point(branch: &mut Branch) {
    let mut i = 1;
    while i < branch.specials.len() {
        let (a, b) = (&branch.specials[i - 1], &branch.specials[i]);
        let size = a
            .point
            .u
            .iter()
            .fold(a.point.alpha.abs(), |m, x| m.max(x.abs()));
        let near = |pt: &Point| {
            (a.point.u.iter().zip(&pt.u)).fold((a.point.alpha - pt.alpha).abs(), |m, (x, y)| {
                m.max((x - y).abs())
            }) <= SAME_BP * (1.0 + size)
        };
        if !(a.label == "BP"
            && b.label == "BP"
            && b.index == a.index + 1
            && near(&b.point)
            && branch.points.get(a.index).is_some_and(near))
        {
            i += 1;
            continue;
        }
        let second = !a.extras.refined && b.extras.refined;
        let gone = branch.specials.remove(if second { i - 1 } else { i });
        let name = format!("BP near point {}", gone.index);
        branch.warnings.retain(|w| {
            !(w.strip_prefix("could not refine ") == Some(name.as_str())
                || w.starts_with(&format!("the equations at the {name} ")))
        });
    }
}
