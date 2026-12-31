//! Periodic orbits of a delay equation by collocation (SPEC section 8l, slice 1).
//!
//! The orbit is `u(s)`, `s = t / T` in `[0, 1]`, on a mesh of `N` intervals with `m` Gauss
//! points each, as in the ODE cycles of SPEC section 7. The collocation equations are
//!
//! ```text
//! du/ds(c_ji) = T f(u(c_ji), u(s_1'), ..., u(s_S'); alpha),   s_k' = frac(c_ji - tau_k / T)
//! ```
//!
//! with `u(1) = u(0)` and an integral phase condition. A delayed argument lands in another
//! interval, so the Jacobian is dense. The formulation follows the DDE-BIFTOOL manual,
//! section 3.1.1 (arXiv 1406.7144); the code is written from the equations and shares no
//! source with DDE-BIFTOOL.
//!
//! Unknowns: `x = [u at the N m + 1 base points, T, alpha]`, `dim = n (N m + 1) + 2`.
//! Equations: `N m n` collocation rows, `n` periodicity rows and one phase row, `dim - 1`
//! in all, so the solution set is a curve in `(u, T, alpha)`.

use super::eq::{Collapsed, check_params, time_of};
use super::floquet::{
    DdeFloquetOptions, check_floquet, history_warning, monodromy_noting, refine, summarize,
};
use super::lyap::pair;
use crate::branch::{Branch, Options, Point, StopReason};
use crate::cycle::{
    CROSSED, CYCLE_LABELS, CollocationBasis, NCOL_RANGE, SHRUNK, cycle_branch_scaled, interpolate,
    jump_reason, mean_free_product, nearest_pair_is_complex, new_mesh_floored, nontrivial,
    pair_product, passed_through_zero, phase_row, switched, try_zeros, vertical_warning,
    zero_amplitude_warning,
};
use crate::ep::{pd_test, rounding_warning};
use crate::error::EngineError;
use crate::lost::{self, Spectrum};
use crate::model::{DdeModel, ModelEval};
use crate::palc::{Corrected, check_step_options, correct, run_branch, tangent_or_kernel};
use crate::problem::{Problem, dense_bordered_lu};
use pc_ir::{DelayTime, EntryKind};
use pc_linalg::Lu;
use std::f64::consts::PI;
use std::sync::atomic::{AtomicBool, Ordering};

/// An `LPC` bracket is not taken where the amplitude of the last accepted orbit is below this
/// times the largest of the run. The parameter is flat to rounding there, as toward a Hopf point
/// where the branch ends, and the sign of the `LPC` test is noise.
const FLAT_AMPLITUDE: f64 = 1e-4;

/// Largest number of unknowns. The Jacobian is dense, so this bounds its memory at 72 MB.
const MAX_DIM: usize = 3000;

/// What stays fixed along a run: the declared parameters (the value at `free` is only the
/// starting value), which one is free, and the mesh.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycleSetup {
    /// The declared parameters, in declaration order.
    pub params: Vec<f64>,
    /// Index into `params` of the free parameter alpha.
    pub free: usize,
    /// Mesh intervals N, at least 1.
    pub ntst: usize,
    /// Collocation points per interval m, in `NCOL_RANGE`.
    pub ncol: usize,
}

/// A starting orbit for [`correct_cycle`].
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycleStart {
    /// `u` at the `N m + 1` base points, `n` values per point.
    pub profile: Vec<f64>,
    /// The period T, finite and positive.
    pub period: f64,
}

/// A Hopf point of the delay equation to start from.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeHopfCycle {
    /// The equilibrium at the Hopf point, `n` values.
    pub x: Vec<f64>,
    /// The Hopf frequency, finite and positive.
    pub omega: f64,
    /// The amplitude of the first guess, finite and positive. There is no default.
    pub eps: f64,
}

/// A periodic orbit that Newton's method converged to.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycle {
    /// `u` at the base points, `n` values per point.
    pub profile: Vec<f64>,
    pub period: f64,
    /// The value of the free parameter.
    pub alpha: f64,
    /// Newton iterations.
    pub iters: usize,
    /// The inf-norm of the `dim - 1` equations at the result.
    pub residual: f64,
}

/// Checks the setup against the model and returns `n` and `dim`.
pub(super) fn check_setup(m: &DdeModel, s: &DdeCycleSetup) -> Result<(usize, usize), EngineError> {
    check_params(m, &s.params)?;
    if s.params.iter().any(|p| !p.is_finite()) {
        return Err(EngineError::BadProblem(
            "every parameter must be finite".into(),
        ));
    }
    if s.free >= m.n_user_params {
        return Err(EngineError::BadProblem(format!(
            "free = {} but the model has {} parameters",
            s.free, m.n_user_params
        )));
    }
    if s.ntst < 1 {
        return Err(EngineError::BadProblem("ntst must be at least 1".into()));
    }
    if !NCOL_RANGE.contains(&s.ncol) {
        return Err(EngineError::BadProblem(format!(
            "ncol must be between {} and {}, got {}",
            NCOL_RANGE.start(),
            NCOL_RANGE.end(),
            s.ncol
        )));
    }
    let n = m.eval.n();
    let dim = s
        .ntst
        .checked_mul(s.ncol)
        .and_then(|q| q.checked_add(1))
        .and_then(|q| q.checked_mul(n))
        .and_then(|q| q.checked_add(2))
        .filter(|&d| d <= MAX_DIM)
        .ok_or_else(|| {
            EngineError::BadProblem(format!(
                "ntst = {} and ncol = {} give more than {MAX_DIM} unknowns",
                s.ntst, s.ncol
            ))
        })?;
    Ok((n, dim))
}

pub(super) fn check_profile(
    profile: &[f64],
    n: usize,
    s: &DdeCycleSetup,
) -> Result<(), EngineError> {
    let want = n * (s.ntst * s.ncol + 1);
    if profile.len() != want {
        return Err(EngineError::BadProblem(format!(
            "the profile has {} values, expected {want} (n = {n}, ntst = {}, ncol = {})",
            profile.len(),
            s.ntst,
            s.ncol
        )));
    }
    if profile.iter().any(|v| !v.is_finite()) {
        return Err(EngineError::BadProblem(
            "the profile has a NaN or infinite value".into(),
        ));
    }
    Ok(())
}

/// The phase row against `reference` (the profile at the base points), scaled to 2-norm 1,
/// and its offset.
fn reference_row(
    basis: &CollocationBasis,
    n: usize,
    ntst: usize,
    reference: &[f64],
) -> Result<(Vec<f64>, f64), EngineError> {
    let (mut phase, mut phase0) = phase_row(basis, n, ntst, reference);
    let norm = phase.iter().map(|v| v * v).sum::<f64>().sqrt();
    if !(norm.is_finite() && norm > 0.0) {
        return Err(EngineError::BadProblem(
            "the phase condition is zero for this reference profile; it must not be constant"
                .into(),
        ));
    }
    phase.iter_mut().for_each(|v| *v /= norm);
    phase0 /= norm;
    Ok((phase, phase0))
}

/// Refuses a mesh that is not `ntst + 1` finite values with `mesh[0] = 0`, `mesh[ntst] = 1`
/// and strictly increasing in between.
pub(super) fn check_mesh(mesh: &[f64], ntst: usize) -> Result<(), EngineError> {
    let ok = mesh.len() == ntst + 1
        && mesh[0] == 0.0
        && mesh[ntst] == 1.0
        && mesh.windows(2).all(|w| w[0] < w[1]);
    if ok {
        Ok(())
    } else {
        Err(EngineError::BadProblem(format!(
            "the mesh must be {} increasing values from 0 to 1",
            ntst + 1
        )))
    }
}

/// The collocation system of one setup, against a phase reference.
struct DdeCycleProblem<'a> {
    m: &'a mut DdeModel,
    basis: CollocationBasis,
    params: Vec<f64>,
    free: usize,
    n: usize,
    ntst: usize,
    dim: usize,
    /// The phase row, scaled to 2-norm 1, and its offset `phase . uref`.
    phase: Vec<f64>,
    phase0: f64,
    /// The Floquet options of a run that looks for LPC, PD and NS points; `None` leaves the
    /// multipliers out and only the LPC test is defined.
    floquet: Option<DdeFloquetOptions>,
    /// The cancel flag of the run. A monodromy matrix polls it once per mesh interval, since
    /// one matrix can take many seconds on a fine mesh.
    cancel: &'a AtomicBool,
    /// The largest history reach of a monodromy matrix of the run (`history_warning`).
    reach: f64,
    /// For each state, the power of two below its largest value on the orbit of the last
    /// Jacobian; `bordered_solve` measures the states in it where the matrix is singular.
    units: Vec<f64>,
    /// The `ntst + 1` mesh points, `0 = s_0 < ... < s_N = 1` (SPEC section 8p).
    mesh: Vec<f64>,
    /// True while the mesh is the uniform `j / N`. `fill` and the monodromy then take the
    /// formulas of the fixed mesh unchanged. Any other mesh, an explicit uniform one too,
    /// takes the general path.
    uniform: bool,
    /// Accepted points between mesh adaptations; `None` keeps the mesh fixed.
    adapt_every: Option<usize>,
    /// Whether the bordered solve returns the scaled branch-point test (SPEC section 8q).
    bpc: bool,
    /// Accepted points since the last adaptation, and whether the current point adapted.
    since: usize,
    adapted_here: bool,
    /// The orbit of the last accepted point of a run, on the present mesh; empty before the
    /// first one, so the corrector of a single orbit is not judged by it.
    last: Vec<f64>,
    /// `CROSSED` once a corrector was refused because its orbit had passed through zero
    /// amplitude and no accepted orbit has grown since, and `SHRUNK` as in `CycleProblem`
    /// (`zero_amplitude_warning`).
    modes: u8,
    /// The largest mean-free square of an accepted orbit of the run (`FLAT_AMPLITUDE`).
    peak: f64,
}

/// The interval of `mesh` that holds `sp` in `[0, 1]` and the position of `sp` in it, in
/// `[0, 1]`. A point on a node belongs to the interval that starts there, and 1 belongs to
/// the last interval (SPEC section 8p).
pub(super) fn locate(mesh: &[f64], sp: f64) -> (usize, f64) {
    let ntst = mesh.len() - 1;
    let jp = mesh
        .partition_point(|&s| s <= sp)
        .saturating_sub(1)
        .min(ntst - 1);
    (jp, (sp - mesh[jp]) / (mesh[jp + 1] - mesh[jp]))
}

/// The change of an equation, as a part of the size of its state, that counts as rounding in
/// [`DdeCycleProblem::changes_nothing`]: about 2e-12. The tolerance of the corrector is no
/// measure here: a short branch around a true fold can change its equations by less than 10
/// times that. A constant part of a state counts in its size, as it does in its rounding.
const NO_CHANGE: f64 = 1e4 * f64::EPSILON;

impl<'a> DdeCycleProblem<'a> {
    /// Whether the free parameter changes nothing in the equations between the two values of
    /// `range`, at the last point of `branch` and at its LPC points: no residual of a state
    /// changes by more than [`NO_CHANGE`] of the largest value of that state on the orbit.
    /// This does not depend on the unit of the parameter or on where its zero is.
    fn changes_nothing(&mut self, branch: &Branch, range: (f64, f64)) -> bool {
        let (n, dim) = (self.n, self.dim);
        let folds = branch.specials.iter().filter(|s| s.label == "LPC");
        let points = folds.map(|s| &s.point).chain(branch.points.last());
        let (mut low, mut high) = (vec![0.0; dim - 1], vec![0.0; dim - 1]);
        let nodes = self.ntst * self.basis.m() * n;
        for p in points {
            let mut x = p.u.clone();
            x.push(range.0);
            if self.fill(&x, Some(&mut low), None).is_err() {
                return false;
            }
            x[dim - 1] = range.1;
            if self.fill(&x, Some(&mut high), None).is_err() {
                return false;
            }
            for i in 0..n {
                let size = p.u[..dim - 2]
                    .iter()
                    .skip(i)
                    .step_by(n)
                    .fold(0.0_f64, |m, v| m.max(v.abs()));
                let mut rows = low[..nodes].iter().zip(&high[..nodes]).skip(i).step_by(n);
                // A change that is not a number is a change.
                if !rows.all(|(a, b)| (b - a).abs() <= NO_CHANGE * size) {
                    return false;
                }
            }
        }
        true
    }

    fn note_units(&mut self, x: &[f64]) {
        let n = self.n;
        let states = x.len().saturating_sub(2);
        for (c, unit) in self.units.iter_mut().enumerate() {
            let top = x[..states]
                .iter()
                .skip(c)
                .step_by(n)
                .fold(0.0_f64, |m, v| m.max(v.abs()));
            // The bits of the exponent alone: the power of two at or below `top`.
            let power = f64::from_bits(top.to_bits() & 0x7ff0_0000_0000_0000);
            *unit = if power.is_normal() { power } else { 1.0 };
        }
    }

    /// Solves the bordered system with each state, and each equation in the units of a
    /// state, measured in `units`; `sol` holds the right side and takes the solution. The
    /// factors are those of the scaled matrix, whose determinant has the same sign. `None`
    /// when every unit is 1 or the scaled matrix is singular too.
    fn solve_in_units(&self, jac: &[f64], border: &[f64], sol: &mut [f64]) -> Option<Lu> {
        let (n, dim) = (self.n, self.dim);
        if self.units.iter().all(|&u| u == 1.0) {
            return None;
        }
        let (rows, states) = (dim - 1, dim - 2);
        // The last equation before the border is the phase condition, a sum over all states.
        let phase = self.units.iter().fold(0.0_f64, |m, v| m.max(*v));
        let row = |i: usize| match i {
            i if i < states => self.units[i % n],
            i if i < rows => phase,
            _ => 1.0,
        };
        let col = |j: usize| if j < states { self.units[j % n] } else { 1.0 };
        let lu = Lu::from_fn(dim, |i, j| {
            let v = if i < rows {
                jac[rows * j + i]
            } else {
                border[j]
            };
            v / row(i) * col(j)
        })
        .ok()?;
        sol.iter_mut().enumerate().for_each(|(i, v)| *v /= row(i));
        lu.solve(sol).ok()?;
        sol.iter_mut().enumerate().for_each(|(j, v)| *v *= col(j));
        Some(lu)
    }

    /// The setup and the orbit that the unknowns `x` stand for.
    fn orbit_at(&self, x: &[f64]) -> Result<(DdeCycleSetup, DdeCycleStart), EngineError> {
        if x.len() != self.dim {
            return Err(EngineError::BadProblem("wrong length of x".into()));
        }
        let plen = self.dim - 2;
        let mut params = self.params.clone();
        params[self.free] = x[self.dim - 1];
        let setup = DdeCycleSetup {
            params,
            free: self.free,
            ntst: self.ntst,
            ncol: self.basis.m(),
        };
        let start = DdeCycleStart {
            profile: x[..plen].to_vec(),
            period: x[plen],
        };
        Ok((setup, start))
    }

    fn new(
        m: &'a mut DdeModel,
        s: &DdeCycleSetup,
        n: usize,
        dim: usize,
        reference: &[f64],
        cancel: &'a AtomicBool,
    ) -> Result<Self, EngineError> {
        let basis = CollocationBasis::new(s.ncol)?;
        let (phase, phase0) = reference_row(&basis, n, s.ntst, reference)?;
        Ok(DdeCycleProblem {
            m,
            basis,
            params: s.params.clone(),
            free: s.free,
            n,
            ntst: s.ntst,
            dim,
            phase,
            phase0,
            floquet: None,
            cancel,
            reach: 0.0,
            units: vec![1.0; n],
            mesh: (0..=s.ntst).map(|j| j as f64 / s.ntst as f64).collect(),
            uniform: true,
            adapt_every: None,
            bpc: false,
            since: 0,
            adapted_here: false,
            last: Vec::new(),
            modes: 0,
            peak: 0.0,
        })
    }

    fn keep_last(&mut self, x: &[f64]) {
        self.last.clear();
        self.last.extend_from_slice(&x[..self.dim - 2]);
    }

    /// The mean-free product of two orbits on the present mesh.
    fn product(&self, a: &[f64], b: &[f64]) -> f64 {
        mean_free_product(self.n, self.basis.m(), &self.mesh, a, b)
    }

    /// Re-references the phase row to the profile in `x`. A profile whose row is zero or not
    /// finite keeps the old reference.
    fn set_phase_reference(&mut self, x: &[f64]) {
        let plen = self.dim - 2;
        if x.len() < plen {
            return;
        }
        if let Ok((phase, phase0)) = reference_row(&self.basis, self.n, self.ntst, &x[..plen]) {
            self.phase = phase;
            self.phase0 = phase0;
        }
    }

    /// Takes `mesh` (`ntst + 1` increasing values from 0 to 1) and switches to the general
    /// formulas.
    fn set_mesh(&mut self, mesh: Vec<f64>) {
        self.mesh = mesh;
        self.uniform = false;
    }

    /// Writes the equations to `res` (`dim - 1` values) and the column-major Jacobian to
    /// `jac` (`(dim - 1) dim` values), each when given.
    fn fill(
        &mut self,
        x: &[f64],
        mut res: Option<&mut [f64]>,
        mut jac: Option<&mut [f64]>,
    ) -> Result<(), EngineError> {
        let DdeCycleProblem {
            m,
            basis,
            params,
            free,
            n,
            ntst,
            dim,
            phase,
            phase0,
            mesh,
            uniform,
            ..
        } = self;
        let (n, ntst, dim, free, uniform) = (*n, *ntst, *dim, *free, *uniform);
        let rows = dim - 1;
        let mm = basis.m();
        let bad_len = |what: &str| EngineError::BadProblem(format!("wrong length of {what}"));
        if x.len() != dim {
            return Err(bad_len("x"));
        }
        if res.as_ref().is_some_and(|r| r.len() != rows) {
            return Err(bad_len("the residual buffer"));
        }
        if jac.as_ref().is_some_and(|j| j.len() != rows * dim) {
            return Err(bad_len("the Jacobian buffer"));
        }
        let (t, alpha) = (x[dim - 2], x[dim - 1]);
        if !(t.is_finite() && t > 0.0) || !alpha.is_finite() {
            return Err(EngineError::NotFinite("the period or the parameter".into()));
        }
        let mut p = params.clone();
        p[free] = alpha;
        let taus: Vec<f64> = m.delays.iter().map(|d| time_of(d, &p)).collect();
        if taus.iter().any(|v| !(v.is_finite() && *v > 0.0)) {
            return Err(EngineError::NotFinite("a delay time".into()));
        }
        let n_user = m.n_user_params;
        let n_s = m.delays.len();
        let n_p = m.eval.n_p();
        let mut full = p;
        full.resize(n_user + n_s + 1, 0.0);
        let states: Vec<usize> = m.delays.iter().map(|d| d.state).collect();
        let on_free: Vec<bool> = m
            .delays
            .iter()
            .map(|d| matches!(d.time, DelayTime::Param(j) if j == free))
            .collect();
        let nn = ntst as f64;
        // The factor `1 / delta_j` of `d/ds` on interval `j`; `N` on the uniform mesh.
        let scale = |j: usize| {
            if uniform {
                nn
            } else {
                1.0 / (mesh[j + 1] - mesh[j])
            }
        };
        if let Some(j) = jac.as_deref_mut() {
            j.fill(0.0);
        }
        let mut u = vec![0.0; n];
        let mut f = vec![0.0; n];
        let mut ju = vec![0.0; n * n];
        let mut jp = vec![0.0; n * n_p];
        let mut lv = vec![0.0; mm + 1];
        let mut dv = vec![0.0; mm + 1];
        // Per slot: interval, shifted point in it, and the lag value and its slope in s.
        let mut lag_j = vec![0usize; n_s];
        let mut lag_l = vec![vec![0.0; mm + 1]; n_s];
        let mut lag_du = vec![0.0; n_s];
        for j in 0..ntst {
            let at = j * mm * n;
            let sc = scale(j);
            for i in 0..mm {
                for (c, uc) in u.iter_mut().enumerate() {
                    *uc = (0..=mm)
                        .map(|l| basis.value_at_node(i, l) * x[at + l * n + c])
                        .sum();
                }
                let s = if uniform {
                    (j as f64 + basis.nodes()[i]) / nn
                } else {
                    mesh[j] + basis.nodes()[i] * (mesh[j + 1] - mesh[j])
                };
                for k in 0..n_s {
                    let sp = (s - taus[k] / t).rem_euclid(1.0);
                    let (jp_k, zeta) = if uniform {
                        let jp_k = ((nn * sp).floor() as usize).min(ntst - 1);
                        (jp_k, nn * sp - jp_k as f64)
                    } else {
                        locate(mesh, sp)
                    };
                    basis.values(zeta, &mut lv);
                    let base = jp_k * mm * n;
                    let lagged = |weights: &[f64]| {
                        let mut sum = 0.0;
                        for (l, w) in weights.iter().enumerate() {
                            sum += w * x[base + l * n + states[k]];
                        }
                        sum
                    };
                    full[n_user + k] = lagged(&lv);
                    // Only the Jacobian reads the slope of the lag value and where it came from.
                    if jac.is_some() {
                        basis.derivatives(zeta, &mut dv);
                        lag_j[k] = jp_k;
                        lag_l[k].copy_from_slice(&lv);
                        lag_du[k] = scale(jp_k) * lagged(&dv);
                    }
                }
                m.eval.eval(&EntryKind::F, &u, &full, &[], &mut f)?;
                let r0 = (j * mm + i) * n;
                if let Some(r) = &mut res {
                    for c in 0..n {
                        let du: f64 = (0..=mm)
                            .map(|l| basis.derivative_at_node(i, l) * x[at + l * n + c])
                            .sum();
                        r[r0 + c] = sc * du - t * f[c];
                    }
                }
                let Some(jm) = jac.as_deref_mut() else {
                    continue;
                };
                m.eval.eval(&EntryKind::JacU, &u, &full, &[], &mut ju)?;
                m.eval.eval(&EntryKind::JacP, &u, &full, &[], &mut jp)?;
                for c in 0..n {
                    let row = r0 + c;
                    for l in 0..=mm {
                        let (d, v) = (basis.derivative_at_node(i, l), basis.value_at_node(i, l));
                        for c2 in 0..n {
                            let col = at + l * n + c2;
                            jm[row + rows * col] -= t * ju[c + n * c2] * v;
                        }
                        jm[row + rows * (at + l * n + c)] += sc * d;
                    }
                    let mut dt = -f[c];
                    let mut da = -t * jp[c + n * free];
                    for k in 0..n_s {
                        let jk = jp[c + n * (n_user + k)];
                        for (l, ll) in lag_l[k].iter().enumerate().take(mm + 1) {
                            let col = (lag_j[k] * mm + l) * n + states[k];
                            jm[row + rows * col] -= t * jk * ll;
                        }
                        dt -= taus[k] * jk * lag_du[k] / t;
                        if on_free[k] {
                            da += jk * lag_du[k];
                        }
                    }
                    jm[row + rows * (dim - 2)] = dt;
                    jm[row + rows * (dim - 1)] = da;
                }
            }
        }
        let pr = ntst * mm * n;
        for c in 0..n {
            if let Some(r) = &mut res {
                r[pr + c] = x[pr + c] - x[c];
            }
            if let Some(jm) = &mut jac {
                jm[pr + c + rows * (pr + c)] = 1.0;
                jm[pr + c + rows * c] -= 1.0;
            }
        }
        let prow = pr + n;
        if let Some(r) = &mut res {
            r[prow] = phase.iter().zip(x).map(|(a, b)| a * b).sum::<f64>() - *phase0;
        }
        if let Some(jm) = &mut jac {
            for (q, v) in phase.iter().enumerate() {
                jm[prow + rows * q] = *v;
            }
        }
        Ok(())
    }
}

impl Problem for DdeCycleProblem<'_> {
    fn step_blocks(&self) -> usize {
        2
    }

    fn dim(&self) -> usize {
        self.dim
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.fill(x, Some(out), None)?;
        // As for the cycles of an ODE: an orbit on the other side of zero amplitude is the
        // same family half a period later, so the branch ends before it.
        let m = self.basis.m();
        if let Some(e) = passed_through_zero(self.n, m, &self.mesh, x, &self.last) {
            self.modes |= CROSSED;
            return Err(e);
        }
        Ok(())
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.note_units(x);
        self.fill(x, None, Some(out))
    }

    /// The tests of an equilibrium branch do not apply to the discretized orbit. The
    /// codim-2 tests below take their place (SPEC section 8o). The branch-point test is the
    /// exception, and only when the run asks for it, through `bp_label` (SPEC section 8q).
    fn ep_tests(&self) -> bool {
        false
    }

    /// The monodromy matrix `Phi(T)` of the history ODE at `x`, whose eigenvalues are the
    /// multipliers (SPEC section 8m). Without Floquet options there is no matrix.
    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        let Some(options) = self.floquet.clone() else {
            return Ok(None);
        };
        let (setup, start) = self.orbit_at(x)?;
        let mesh = (!self.uniform).then_some(self.mesh.as_slice());
        let (m, cancel, reach) = (&mut *self.m, self.cancel, &mut self.reach);
        let (phi, _) = monodromy_noting(m, &setup, &start, &options, mesh, cancel, reach)?;
        Ok(Some(phi))
    }

    fn refine_eigenvalues(
        &mut self,
        x: &[f64],
        eigs: &mut [(f64, f64)],
    ) -> Result<(), EngineError> {
        let Some(options) = self.floquet.clone() else {
            return Ok(());
        };
        let (setup, start) = self.orbit_at(x)?;
        let mesh = (!self.uniform).then_some(self.mesh.as_slice());
        refine(self.m, &setup, &start, &options, mesh, self.cancel, eigs)
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        &CYCLE_LABELS
    }

    fn bp_label(&self) -> Option<&'static str> {
        self.bpc.then_some("BPC")
    }

    fn bordered_solve(
        &mut self,
        jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        let n = self.dim;
        if sol.len() != n || rhs.len() != n {
            return Err(EngineError::BadProblem(
                "bordered_solve: wrong lengths".into(),
            ));
        }
        sol.copy_from_slice(rhs);
        let lu = match dense_bordered_lu(n, jac, border) {
            Ok(lu) => {
                lu.solve(sol)?;
                lu
            }
            // The pivot test can fail only because the states are in small or large units.
            Err(e @ EngineError::Singular(_)) => self.solve_in_units(jac, border, sol).ok_or(e)?,
            Err(e) => return Err(e),
        };
        Ok(if self.bpc {
            lu.det().signum() * lu.min_pivot()
        } else {
            lu.det()
        })
    }

    /// The same tests as the ODE cycles (SPEC section 7): LPC is the alpha component of the
    /// tangent, PD the product of mu + 1 and NS the product of mu_i mu_j - 1 over i < j, both
    /// over the multipliers without the one closest to 1. Without multipliers PD and NS are
    /// NaN.
    fn codim2_tests(
        &mut self,
        x: &[f64],
        tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        let lpc = tangent[x.len() - 1];
        if eigs.is_empty() {
            return Ok(vec![lpc, f64::NAN, f64::NAN]);
        }
        let mu = nontrivial(eigs);
        Ok(vec![lpc, pd_test(&mu), pair_product(&mu)])
    }

    fn codim2_scaled(&self, i: usize, _x: &[f64], eigs: &[(f64, f64)]) -> Option<(f64, i32)> {
        cycle_branch_scaled(i, eigs)
    }

    fn crossing_ok(&self, i: usize, _a: f64, _b: f64) -> bool {
        i != 0
            || self.last.is_empty()
            || self.product(&self.last, &self.last) > FLAT_AMPLITUDE.powi(2) * self.peak
    }

    /// The NS product also vanishes when two real multipliers have product 1; the zero is an
    /// NS point only when the pair closest to product 1 is a complex pair.
    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        if i != 2 {
            return CYCLE_LABELS.get(i).copied();
        }
        nearest_pair_is_complex(&nontrivial(eigs)).then_some("NS")
    }

    /// Re-references the phase row to the accepted profile, so that it stays a condition
    /// on the shift of the orbit along the branch. A profile whose row is zero or not
    /// finite keeps the old reference.
    fn accept(&mut self, x: &[f64]) -> Result<(), EngineError> {
        self.set_phase_reference(x);
        let size = self.product(x, x);
        self.peak = self.peak.max(size);
        // A branch that moves away from zero again has not ended there.
        if !self.last.is_empty() && size > self.product(&self.last, &self.last) {
            self.modes &= !CROSSED;
        }
        // Squares of amplitudes: a quarter is half the amplitude.
        self.modes &= !SHRUNK;
        self.modes |= SHRUNK * u8::from(size < 0.25 * self.peak);
        self.keep_last(x);
        Ok(())
    }

    /// The mesh of the profile, stored with each point of an adapting run; empty when the
    /// run keeps the mesh fixed (SPEC section 8p).
    fn mesh(&self) -> Vec<f64> {
        if self.adapt_every.is_some() {
            self.mesh.clone()
        } else {
            Vec::new()
        }
    }

    /// Moves the mesh every `adapt_every` accepted points and after a failed corrector, at
    /// most once per point, and interpolates the profile part of x and v onto it. T and
    /// alpha stay. The interpolated x becomes the reference of the phase row.
    fn adapt(&mut self, x: &mut [f64], v: &mut [f64], failed: bool) -> bool {
        let Some(every) = self.adapt_every else {
            return false;
        };
        if !failed {
            self.adapted_here = false;
            self.since += 1;
        }
        let due = if failed {
            !self.adapted_here
        } else {
            self.since >= every
        };
        if !due {
            return false;
        }
        self.since = 0;
        self.adapted_here = true;
        let k = self.dim - 2;
        if x.len() < self.dim || v.len() < self.dim {
            return false;
        }
        // The delays in units of the period, for the monitor to see where the orbit is read.
        let (period, mut p) = (x[k], self.params.clone());
        p[self.free] = x[k + 1];
        let delays: Vec<f64> = self
            .m
            .delays
            .iter()
            .map(|d| time_of(d, &p) / period)
            .collect();
        let Some(new) = new_mesh_floored(&self.basis, self.n, &self.mesh, &x[..k], &delays) else {
            return false;
        };
        let m = self.basis.m();
        // Without the memory for the new profile, the mesh stays.
        let (Ok(xu), Ok(vu)) = (
            interpolate(&self.basis, self.n, &self.mesh, &new, m, &x[..k]),
            interpolate(&self.basis, self.n, &self.mesh, &new, m, &v[..k]),
        ) else {
            return false;
        };
        x[..k].copy_from_slice(&xu);
        v[..k].copy_from_slice(&vu);
        // The corrector takes v.(x - x0) = h as a step length, so v keeps unit length.
        let len = v.iter().map(|t| t * t).sum::<f64>().sqrt();
        v.iter_mut().for_each(|t| *t /= len);
        self.set_mesh(new);
        self.set_phase_reference(x);
        if !self.last.is_empty() {
            self.keep_last(x);
        }
        true
    }
}

fn norm_inf(v: &[f64]) -> f64 {
    v.iter().fold(0.0, |a: f64, x| {
        if a.is_nan() || x.is_nan() {
            f64::NAN
        } else {
            a.max(x.abs())
        }
    })
}

/// The `dim - 1` equations at `x` for the phase reference `reference` (the profile at the
/// base points). `x` is `[u, T, alpha]`; the parameter at `setup.free` is replaced by
/// `alpha`.
pub fn cycle_residual(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    reference: &[f64],
    x: &[f64],
) -> Result<Vec<f64>, EngineError> {
    let (n, dim) = check_setup(model, setup)?;
    check_profile(reference, n, setup)?;
    let never = AtomicBool::new(false);
    let mut p = DdeCycleProblem::new(model, setup, n, dim, reference, &never)?;
    let mut out = try_zeros(Some(dim - 1))?;
    p.fill(x, Some(&mut out), None)?;
    Ok(out)
}

/// The column-major `(dim - 1)` by `dim` Jacobian at `x`, for the same arguments as
/// [`cycle_residual`].
pub fn cycle_jacobian(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    reference: &[f64],
    x: &[f64],
) -> Result<Vec<f64>, EngineError> {
    let (n, dim) = check_setup(model, setup)?;
    check_profile(reference, n, setup)?;
    let never = AtomicBool::new(false);
    let mut p = DdeCycleProblem::new(model, setup, n, dim, reference, &never)?;
    let mut out = try_zeros((dim - 1).checked_mul(dim))?;
    p.fill(x, None, Some(&mut out))?;
    Ok(out)
}

/// Runs the corrector and turns its outcome into a [`DdeCycle`].
fn run(
    p: &mut DdeCycleProblem,
    xk: &[f64],
    v: &[f64],
    hh: f64,
    start: Vec<f64>,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<DdeCycle, EngineError> {
    let dim = p.dim;
    match correct(p, xk, v, hh, start, opts, cancel) {
        Corrected::Done { x, iters } => {
            let mut res = try_zeros(Some(dim - 1))?;
            p.residual(&x, &mut res)?;
            Ok(DdeCycle {
                profile: x[..dim - 2].to_vec(),
                period: x[dim - 2],
                alpha: x[dim - 1],
                iters,
                residual: norm_inf(&res),
            })
        }
        Corrected::Failed => Err(EngineError::NewtonFailed {
            iters: opts.max_newton,
            residual: f64::NAN,
        }),
        Corrected::Stop(StopReason::Cancelled) => Err(EngineError::Cancelled),
        Corrected::Stop(StopReason::Singular) => Err(EngineError::Singular(
            "the bordered Jacobian of the orbit is singular".into(),
        )),
        Corrected::Stop(StopReason::Error(e)) => Err(e),
        Corrected::Stop(other) => Err(EngineError::BadProblem(format!(
            "the corrector stopped with {other:?}"
        ))),
    }
}

/// Newton's method on the orbit at the fixed parameter `setup.params[setup.free]`, from
/// `start`. The phase condition refers to `start.profile`.
pub fn correct_cycle(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<DdeCycle, EngineError> {
    let (n, dim) = check_setup(model, setup)?;
    check_profile(&start.profile, n, setup)?;
    check_period(start.period)?;
    let mut p = DdeCycleProblem::new(model, setup, n, dim, &start.profile, cancel)?;
    let mut x0 = start.profile.clone();
    x0.push(start.period);
    x0.push(setup.params[setup.free]);
    let mut v = vec![0.0; dim];
    v[dim - 1] = 1.0;
    run(&mut p, &x0.clone(), &v, 0.0, x0, opts, cancel)
}

/// The orbit that bifurcates from a Hopf point of an equilibrium, with the parameter
/// free. The first guess is `x + eps Re(q exp(2 pi i s))` with the critical vector `q`,
/// the period is `2 pi / omega` and the parameter is `setup.params[setup.free]`, which
/// must be its value at the Hopf point. Newton runs on the system with the border
/// `phi . (u - x) = eps |phi|`, which fixes the amplitude.
pub fn hopf_cycle(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    hopf: &DdeHopfCycle,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<DdeCycle, EngineError> {
    let (n, dim) = check_setup(model, setup)?;
    if hopf.x.len() != n || hopf.x.iter().any(|v| !v.is_finite()) {
        return Err(EngineError::BadProblem(format!(
            "x must be {n} finite values, the equilibrium at the Hopf point"
        )));
    }
    if !(hopf.omega.is_finite() && hopf.omega > 0.0) {
        return Err(EngineError::BadProblem(format!(
            "omega = {}; it must be finite and positive",
            hopf.omega
        )));
    }
    if !(hopf.eps.is_finite() && hopf.eps > 0.0) {
        return Err(EngineError::BadProblem(format!(
            "eps = {}; it must be finite and positive, there is no default",
            hopf.eps
        )));
    }
    let lin = super::eq::linearize(model, &hopf.x, &setup.params)?;
    let q = pair(&lin, hopf.omega)?.q;
    let nq = setup.ntst * setup.ncol;
    let plen = dim - 2;
    let mut phi = try_zeros(Some(plen))?;
    let mut guess = try_zeros(Some(plen))?;
    for k in 0..=nq {
        let a = 2.0 * PI * k as f64 / nq as f64;
        let (sin, cos) = a.sin_cos();
        for c in 0..n {
            let w = q[c].re * cos - q[c].im * sin;
            phi[k * n + c] = w;
            guess[k * n + c] = hopf.x[c] + hopf.eps * w;
        }
    }
    let norm = phi.iter().map(|v| v * v).sum::<f64>().sqrt();
    if !(norm.is_finite() && norm > 0.0) {
        return Err(EngineError::BadProblem(
            "the critical vector gives a zero profile".into(),
        ));
    }
    let mut p = DdeCycleProblem::new(model, setup, n, dim, &guess, cancel)?;
    let alpha0 = setup.params[setup.free];
    let t0 = 2.0 * PI / hopf.omega;
    let mut xk = try_zeros(Some(dim))?;
    for k in 0..=nq {
        xk[k * n..(k + 1) * n].copy_from_slice(&hopf.x);
    }
    xk[plen] = t0;
    xk[plen + 1] = alpha0;
    let mut v = phi;
    v.iter_mut().for_each(|e| *e /= norm);
    v.extend([0.0, 0.0]);
    let mut x0 = guess;
    x0.extend([t0, alpha0]);
    run(&mut p, &xk, &v, hopf.eps * norm, x0, opts, cancel)
}

/// One point of a branch of periodic orbits of a delay equation.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCyclePoint {
    /// `u` at the base points, `n` values per point, as in [`DdeCycle`].
    pub profile: Vec<f64>,
    pub period: f64,
    /// The value of the free parameter.
    pub alpha: f64,
    /// The step that reached the point; 0 for the first.
    pub h: f64,
    /// Corrector iterations at the point; 0 for the first.
    pub newton_iters: usize,
    /// The largest Floquet multipliers as `(re, im)`, largest modulus first. Empty without
    /// Floquet options, and when the eigenvalue computation did not converge.
    pub multipliers: Vec<(f64, f64)>,
    /// `min |mu - 1|` over all multipliers of the discretized `Phi(T)`; NaN when `multipliers`
    /// is empty.
    pub trivial_error: f64,
    /// The `N + 1` mesh points, from 0 to 1, that `profile` lives on. Empty on a run without
    /// [`DdeMeshAdapt`] (SPEC section 8p).
    pub mesh: Vec<f64>,
}

/// Mesh adaptation for [`continue_cycle_adapt`] (SPEC section 8p).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DdeMeshAdapt {
    /// Accepted points between adaptations, at least 1. A failed corrector also adapts the
    /// mesh, at most once per accepted point.
    pub every: usize,
}

/// A special point on a branch of periodic orbits of a delay equation.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycleSpecial {
    /// `"LPC"`, `"PD"` or `"NS"`, and `"BPC"` from [`continue_cycle_bpc`].
    pub label: String,
    /// The index in `points` of the first point at or after the special point.
    pub index: usize,
    /// The orbit at the special point.
    pub point: DdeCyclePoint,
}

/// The result of [`continue_cycle`].
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycleBranch {
    pub points: Vec<DdeCyclePoint>,
    /// The LPC, PD and NS points, in the order of the run. Only an LPC is found without
    /// Floquet options. [`continue_cycle_bpc`] adds the BPC points.
    pub specials: Vec<DdeCycleSpecial>,
    pub stop: StopReason,
    pub warnings: Vec<String>,
}

fn check_period(period: f64) -> Result<(), EngineError> {
    if !(period.is_finite() && period > 0.0) {
        return Err(EngineError::BadProblem(format!(
            "the period is {period}; it must be finite and positive"
        )));
    }
    Ok(())
}

/// [`continue_cycle_floquet`] without Floquet options: only fold points (LPC) are found.
pub fn continue_cycle(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    continue_cycle_floquet(model, setup, start, opts, None, cancel)
}

/// Takes the point over and copies nothing, so that a run which stopped for memory still
/// has what its branch takes.
fn cycle_point(mut q: Point, dim: usize, count: usize) -> DdeCyclePoint {
    let multipliers = summarize(q.eigenvalues, count);
    let period = q.u[dim - 2];
    q.u.truncate(dim - 2);
    DdeCyclePoint {
        profile: q.u,
        period,
        alpha: q.alpha,
        h: q.h,
        newton_iters: q.newton_iters,
        multipliers: multipliers.multipliers,
        trivial_error: multipliers.trivial_error,
        mesh: q.mesh,
    }
}

/// The checks of `floquet` against the model and the mesh of `setup`, as
/// [`continue_cycle_floquet`] makes them (SPEC section 8o). A caller that corrects the start
/// itself calls this first, so that a bad `floquet` is refused before any work. The message
/// starts with `floquet: `.
pub fn check_cycle_floquet(
    model: &DdeModel,
    setup: &DdeCycleSetup,
    floquet: &DdeFloquetOptions,
) -> Result<(), EngineError> {
    let (n, _) = check_setup(model, setup)?;
    check_floquet_keyed(model, setup, n, floquet)
}

/// `check_floquet` with the key in the message, so a caller can tell the error from the other
/// `BadProblem`s.
fn check_floquet_keyed(
    model: &DdeModel,
    setup: &DdeCycleSetup,
    n: usize,
    floquet: &DdeFloquetOptions,
) -> Result<(), EngineError> {
    check_floquet(model, setup, n, floquet)
        .map(|_| ())
        .map_err(|e| match e {
            EngineError::BadProblem(m) => EngineError::BadProblem(format!("floquet: {m}")),
            other => other,
        })
}

/// Continues the orbit from `start` in the parameter `setup.free` by pseudo-arclength
/// continuation of the rows of [`correct_cycle`] on a fixed mesh (SPEC section 8n). `start`
/// is first corrected at the fixed parameter `setup.params[setup.free]`, and the phase
/// reference moves to each accepted profile.
///
/// The run reports LPC points, folds of the branch, and with `floquet` also PD and NS
/// points from the Floquet multipliers at every point and every locator trial (SPEC
/// section 8o). `detect_*` and `mesh_adapt` have no effect. Without `floquet`, the points
/// carry no multipliers. The mesh stays uniform and the points carry no mesh. No point gets
/// the `BPC` label here; [`continue_cycle_bpc`] adds it.
pub fn continue_cycle_floquet(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    floquet: Option<&DdeFloquetOptions>,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let keys = RunKeys {
        floquet,
        adapt: None,
        bpc: false,
        from_hopf: false,
    };
    continue_cycle_on(model, setup, start, opts, &keys, cancel)
}

/// [`continue_cycle_floquet`] with the mesh moving along the branch (SPEC section 8p). The
/// start mesh is uniform. Every `adapt.every` accepted points, and after a failed corrector,
/// the mesh is redistributed from the profile and the profile is interpolated onto it. Each
/// point and special carries the mesh of its profile. `opts.mesh_adapt` has no effect.
///
/// The checks of [`continue_cycle_floquet`] come first, then `adapt.every >= 1` and
/// `setup.ntst >= 2`; both give `BadProblem` with a message that starts with `adapt: `.
pub fn continue_cycle_adapt(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    floquet: Option<&DdeFloquetOptions>,
    adapt: &DdeMeshAdapt,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let keys = RunKeys {
        floquet,
        adapt: Some(adapt),
        bpc: false,
        from_hopf: false,
    };
    continue_cycle_on(model, setup, start, opts, &keys, cancel)
}

/// [`continue_cycle_floquet`] and [`continue_cycle_adapt`] with the branch-point test of SPEC
/// section 8q on. A sign change of the test is labeled `BPC` in the specials. `adapt` is
/// `None` for a fixed mesh. The test is the sign of the determinant of the bordered
/// matrix times its smallest LU pivot. It does not change the points of a run. A branch point
/// with an even number of crossing branches is not detected.
///
/// The checks and their order are those of [`continue_cycle_adapt`] when `adapt` is given and
/// those of [`continue_cycle_floquet`] otherwise.
pub fn continue_cycle_bpc(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    floquet: Option<&DdeFloquetOptions>,
    adapt: Option<&DdeMeshAdapt>,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let keys = RunKeys {
        floquet,
        adapt,
        bpc: true,
        from_hopf: false,
    };
    continue_cycle_on(model, setup, start, opts, &keys, cancel)
}

/// The run from a Hopf point: `start` is the orbit that [`hopf_cycle`] found, with
/// `setup.params[setup.free]` at its parameter value. It is [`continue_cycle_floquet`], with
/// `adapt` [`continue_cycle_adapt`] and with `bpc` [`continue_cycle_bpc`], except that the
/// branch leaves the Hopf point with growing amplitude: `opts.direction` is ignored, with a
/// warning when it is negative and the parameter increases there (SPEC section 8n).
#[allow(clippy::too_many_arguments)]
pub fn continue_cycle_from_hopf(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    floquet: Option<&DdeFloquetOptions>,
    adapt: Option<&DdeMeshAdapt>,
    bpc: bool,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let keys = RunKeys {
        floquet,
        adapt,
        bpc,
        from_hopf: true,
    };
    continue_cycle_on(model, setup, start, opts, &keys, cancel)
}

/// What distinguishes the public continuation entry points from each other.
struct RunKeys<'a> {
    floquet: Option<&'a DdeFloquetOptions>,
    adapt: Option<&'a DdeMeshAdapt>,
    /// Whether the run labels branch points of cycles (SPEC section 8q).
    bpc: bool,
    /// Whether the start is the orbit next to a Hopf point.
    from_hopf: bool,
}

/// The checks that precede every run, in their order: the cancel flag, the setup, the
/// profile, the period, the bounds of a free delay time and the step controls. Returns `n`
/// and `dim`. `start` is the start of a corrected run or the point of a switch.
fn check_run_head(
    model: &DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<(usize, usize), EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    let (n, dim) = check_setup(model, setup)?;
    check_profile(&start.profile, n, setup)?;
    check_period(start.period)?;
    let free_is_delay = model
        .delays
        .iter()
        .any(|s| matches!(s.time, DelayTime::Param(j) if j == setup.free));
    if free_is_delay && (opts.bounds.0 <= 0.0 || opts.bounds.0.is_nan()) {
        return Err(EngineError::BadProblem(
            "the free parameter is a delay time, so bounds must have a lower bound above 0".into(),
        ));
    }
    check_step_options(opts)?;
    Ok((n, dim))
}

/// The checks of the Floquet and mesh adaptation keys, which follow [`check_run_head`].
fn check_run_tail(
    model: &DdeModel,
    setup: &DdeCycleSetup,
    n: usize,
    floquet: Option<&DdeFloquetOptions>,
    adapt: Option<&DdeMeshAdapt>,
) -> Result<(), EngineError> {
    if let Some(f) = floquet {
        check_floquet_keyed(model, setup, n, f)?;
    }
    if let Some(a) = adapt {
        if a.every == 0 {
            return Err(EngineError::BadProblem(
                "adapt: every must be at least 1".into(),
            ));
        }
        if setup.ntst < 2 {
            return Err(EngineError::BadProblem(
                "adapt: the mesh needs ntst of at least 2".into(),
            ));
        }
    }
    Ok(())
}

/// The options of a run: no point tests of equilibria, and the branch-point test as asked.
fn run_options(opts: &Options, bpc: bool) -> Options {
    let mut opts = opts.clone();
    opts.detect_lp = false;
    opts.detect_bp = bpc;
    opts.detect_h = false;
    opts
}

/// Adds the warning of a run whose history of the delay equation was too coarse.
fn coarse_history_warning(
    branch: &mut crate::branch::Branch,
    reach: f64,
    floquet: Option<&DdeFloquetOptions>,
) {
    if let Some(warning) = floquet.and_then(|f| history_warning(reach, f.nhist)) {
        branch.warnings.push(warning);
    }
}

/// Above this distance from 1 a point has no trivial multiplier to trust the others by.
const DDE_TRIVIAL_TOL: f64 = 1e-6;

/// Adds one warning for the points without a multiplier within [`DDE_TRIVIAL_TOL`] of 1.
/// `jumps` holds the jumping operations of the model that the run can cross (see the module
/// `jumps`); with one of them the warning says that no mesh helps at a jump.
fn trivial_warning(warnings: &mut Vec<String>, points: &[DdeCyclePoint], jumps: u8) {
    let (mut bad, mut worst) = (0, 0.0_f64);
    for d in points.iter().map(|p| p.trivial_error) {
        if d.is_nan() || d > DDE_TRIVIAL_TOL {
            bad += 1;
            worst = if d.is_nan() || worst.is_nan() {
                f64::NAN
            } else {
                worst.max(d)
            };
        }
    }
    if bad > 0 {
        let why = if jumps != 0 {
            jump_reason(jumps)
        } else {
            "increase NTST or NCOL".to_string()
        };
        warnings.push(format!(
            "{bad} of {} points have no trivial Floquet multiplier within {DDE_TRIVIAL_TOL:e} of 1 \
             (largest distance {worst:.3e}), so the multipliers and the labels there may be \
             wrong; {why}, or NHist for the multipliers",
            points.len()
        ));
    }
}

/// Above this distance of the trivial multiplier from 1, the orbit of a point of an adapted
/// run, and so its period, may be wrong.
const ADAPTED_TOL: f64 = 1e-2;

/// Adds one warning for the points of an adapted run that have no multiplier within
/// [`ADAPTED_TOL`] of 1: there the mesh may have followed the orbit badly.
fn adapted_warning(warnings: &mut Vec<String>, points: &[DdeCyclePoint], jumps: u8) {
    let bad = points
        .iter()
        .filter(|p| p.trivial_error.is_nan() || p.trivial_error > ADAPTED_TOL)
        .count();
    if bad > 0 {
        let why = if jumps != 0 {
            jump_reason(jumps)
        } else {
            "increase NTST".to_string()
        };
        warnings.push(format!(
            "{bad} of {} points of this run with an adapted mesh have no trivial Floquet \
             multiplier within {ADAPTED_TOL:e} of 1, so the orbit and its period may be wrong \
             there too; {why}, or set MeshAdapt to 0 for a uniform mesh",
            points.len()
        ));
    }
}

/// Turns the points and specials of a finished run into a [`DdeCycleBranch`]; `jumps` as for
/// [`trivial_warning`].
fn cycle_branch(
    mut branch: crate::branch::Branch,
    dim: usize,
    count: usize,
    jumps: u8,
) -> DdeCycleBranch {
    // Without Floquet options a point has no multipliers, and no step is checked.
    let sides: Vec<_> = branch
        .points
        .iter()
        .map(|q| (q.alpha, lost::count(Spectrum::Cycle, &q.eigenvalues)))
        .collect();
    let labels = branch.specials.iter().map(|s| (s.index, s.label.as_str()));
    let found = lost::lost_points(Spectrum::Cycle, &sides, labels, false, &[]);
    branch.warnings.extend(found);
    let points: Vec<_> = branch
        .points
        .into_iter()
        .map(|q| cycle_point(q, dim, count))
        .collect();
    // A run that asked for no multipliers has none to check.
    if count > 0 {
        trivial_warning(&mut branch.warnings, &points, jumps);
    }
    let specials = branch
        .specials
        .into_iter()
        .map(|sp| DdeCycleSpecial {
            label: sp.label,
            index: sp.index,
            point: cycle_point(sp.point, dim, count),
        })
        .collect();
    DdeCycleBranch {
        points,
        specials,
        stop: branch.stop,
        warnings: branch.warnings,
    }
}

fn continue_cycle_on(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    start: &DdeCycleStart,
    opts: &Options,
    keys: &RunKeys,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let RunKeys {
        floquet,
        adapt,
        bpc,
        from_hopf,
    } = *keys;
    let (n, dim) = check_run_head(model, setup, start, opts, cancel)?;
    check_run_tail(model, setup, n, floquet, adapt)?;
    let opts = run_options(opts, bpc);

    let first = correct_cycle(model, setup, start, &opts, cancel)?;
    let jumps = Collapsed { m: model }.jumps(&[setup.free]);
    let mut p = DdeCycleProblem::new(model, setup, n, dim, &first.profile, cancel)?;
    p.floquet = floquet.cloned();
    p.adapt_every = adapt.map(|a| a.every);
    p.bpc = bpc;
    let count = floquet.map_or(0, |f| f.count);
    let mut x0 = first.profile;
    x0.push(first.period);
    x0.push(first.alpha);
    let (mut opts, mut early, mut tangent) = (opts, Vec::new(), None);
    if from_hopf {
        let asked = opts.clone();
        (opts.direction, tangent) = growing(&mut p, &x0)?;
        // A direction of -1 is ignored only where the branch leaves the other way.
        if opts.direction > 0.0 {
            let what = "a Hopf point; the branch leaves it with growing amplitude";
            switched(&asked, what, &mut early);
        }
    }
    let mut branch = run_branch(
        &mut p,
        &x0,
        tangent.as_deref(),
        &opts,
        false,
        cancel,
        &mut |_| {},
    )?;
    early.append(&mut branch.warnings);
    branch.warnings = early;
    zero_amplitude_warning(&mut branch, p.modes);
    vertical_warning(&mut branch, opts.tol_x, |b, range| {
        p.changes_nothing(b, range)
    });
    coarse_history_warning(&mut branch, p.reach, floquet);
    // The last entry of a point of a cycle branch is the period.
    rounding_warning(&mut branch, &setup.params, &[setup.free], &[0], &opts);
    let mut out = cycle_branch(branch, dim, count, jumps);
    // A run that asked for no multipliers has none to go by.
    if adapt.is_some() && count > 0 {
        adapted_warning(&mut out.warnings, &out.points, jumps);
    }
    Ok(out)
}

/// The direction for `run_branch` with which its first tangent at `x0`, an orbit next to a
/// Hopf point, has a growing amplitude. The alpha component of that tangent is nearly zero
/// there, so its sign, which `direction` sets, says nothing about the amplitude. Where the
/// component is exactly zero no direction can turn the tangent round, and the tangent itself
/// is returned.
fn growing(p: &mut DdeCycleProblem, x0: &[f64]) -> Result<(f64, Option<Vec<f64>>), EngineError> {
    let dim = p.dim;
    let mut border = vec![0.0; dim];
    border[dim - 1] = 1.0;
    let (v, _) = tangent_or_kernel(p, x0, &border)?;
    // The change of the amplitude along v, and the sign that run_branch would give v.
    let grows = p.product(&v, x0) >= 0.0;
    let slope = v[dim - 1];
    Ok(if slope != 0.0 {
        (if grows == (slope > 0.0) { 1.0 } else { -1.0 }, None)
    } else if grows {
        (1.0, None)
    } else {
        (1.0, Some(v.iter().map(|c| -c).collect()))
    })
}

/// The other branch at a `BPC`, ready for [`continue_cycle_switch`] (SPEC section 8r).
#[derive(Clone, Debug, PartialEq)]
pub struct DdeCycleSwitch {
    /// The profile and period of the `BPC`.
    pub start: DdeCycleStart,
    /// The value of the free parameter at the `BPC`.
    pub alpha: f64,
    /// The unit tangent of the other branch in the unknowns `(profile, T, alpha)`, so
    /// `n * (ntst * ncol + 1) + 2` values.
    pub tangent: Vec<f64>,
}

/// Step of the central difference of the Jacobian in `switch_cycle_bpc`.
const SWITCH_FD_STEP: f64 = 1e-5;
/// A tangent component below this counts as zero when the sign of the tangent is fixed.
const SWITCH_SIGN_TOL: f64 = 1e-6;
/// The quadratic form counts as zero when its largest coefficient is at most this multiple of
/// the largest singular value of the Jacobian. The central difference of the Jacobian
/// carries noise of about 2e-11 times that value, so the floor is 500 times the noise.
const SWITCH_FORM_FLOOR: f64 = 1e-8;

/// `a x` for the column-major `rows` by `cols` matrix `a`.
fn mat_vec(a: &[f64], rows: usize, x: &[f64]) -> Vec<f64> {
    let mut out = vec![0.0; rows];
    for (col, xc) in a.chunks_exact(rows).zip(x) {
        for (o, v) in out.iter_mut().zip(col) {
            *o += v * xc;
        }
    }
    out
}

/// The tangent of the branch that crosses the followed branch at the `BPC`
/// `branch.specials[special]` (SPEC section 8r). The method is that of `switch_bp`: the
/// tangents through a simple branch point of `F(x) = 0`, with `F` the equations of
/// [`cycle_residual`], lie in the two-dimensional kernel of the Jacobian and solve a
/// quadratic form with the coefficients `psi^T F''[phi_i, phi_j]`. Of its two roots the one
/// least parallel to the chord from the point before the `BPC` is taken.
///
/// Every error is `BadProblem`. The checks run in this order: the special exists, it is a
/// `BPC`, it has a point before it, the mesh is uniform, the setup, the profiles fit the
/// model, the chord is not zero, the `BPC` is simple.
pub fn switch_cycle_bpc(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    branch: &DdeCycleBranch,
    special: usize,
) -> Result<DdeCycleSwitch, EngineError> {
    let bad = |m: String| EngineError::BadProblem(m);
    let sp = branch
        .specials
        .get(special)
        .ok_or_else(|| bad(format!("no special point {special}")))?;
    if sp.label != "BPC" {
        return Err(bad(format!(
            "special point {special} is a {}, not a BPC",
            sp.label
        )));
    }
    if sp.index == 0 || sp.index > branch.points.len() {
        return Err(bad(
            "the BPC is the first point of the branch; switching needs the point before it".into(),
        ));
    }
    let prev = &branch.points[sp.index - 1];
    if !sp.point.mesh.is_empty() || !prev.mesh.is_empty() {
        return Err(bad("the branch has an adapted mesh".into()));
    }
    let (n, dim) = check_setup(model, setup)?;
    let fits = |q: &DdeCyclePoint| {
        q.profile.len() == n * (setup.ntst * setup.ncol + 1)
            && q.profile.iter().all(|v| v.is_finite())
            && q.period.is_finite()
            && q.alpha.is_finite()
    };
    if !fits(&sp.point) || !fits(prev) {
        return Err(bad("the BPC does not fit the model".into()));
    }
    let unknowns = |q: &DdeCyclePoint| {
        let mut x = q.profile.clone();
        x.push(q.period);
        x.push(q.alpha);
        x
    };
    let xb = unknowns(&sp.point);
    let mut chord: Vec<f64> = xb.iter().zip(unknowns(prev)).map(|(a, b)| a - b).collect();
    let len = chord.iter().map(|v| v * v).sum::<f64>().sqrt();
    let xb_norm = xb.iter().map(|v| v * v).sum::<f64>().sqrt();
    if len <= 1e-12 * (1.0 + xb_norm) {
        return Err(bad("the BPC coincides with the point before it".into()));
    }
    chord.iter_mut().for_each(|v| *v /= len);

    let rows = dim - 1;
    let never = AtomicBool::new(false);
    let mut p = DdeCycleProblem::new(model, setup, n, dim, &sp.point.profile, &never)?;
    let mut jac = try_zeros(rows.checked_mul(dim))?;
    p.fill(&xb, None, Some(&mut jac))?;
    let svd = pc_linalg::svd_null(&jac, rows, dim, 2, 1)?;
    drop(jac);
    let sv = &svd.values;
    let not_simple = sv[rows - 1] > 1e-6 * sv[0] || (rows >= 2 && sv[rows - 2] <= 1e-8 * sv[0]);
    if not_simple {
        return Err(bad("BPC is not simple".into()));
    }
    let (phi, psi) = (&svd.right, &svd.left[0]);
    // d[i][j] = (J(xb + h phi_j) - J(xb - h phi_j)) phi_i / 2h, one matrix alive at a time.
    let h = SWITCH_FD_STEP;
    let mut c = [[0.0; 2]; 2];
    for j in 0..2 {
        let mut dir = [vec![0.0; rows], vec![0.0; rows]];
        for (sign, factor) in [(1.0, 1.0), (-1.0, -1.0)] {
            let x: Vec<f64> = xb
                .iter()
                .zip(&phi[j])
                .map(|(a, d)| a + sign * h * d)
                .collect();
            let mut jac = try_zeros(rows.checked_mul(dim))?;
            p.fill(&x, None, Some(&mut jac))?;
            for i in 0..2 {
                let w = mat_vec(&jac, rows, &phi[i]);
                for (d, v) in dir[i].iter_mut().zip(w) {
                    *d += factor * v / (2.0 * h);
                }
            }
        }
        for i in 0..2 {
            c[i][j] = psi.iter().zip(&dir[i]).map(|(a, b)| a * b).sum();
        }
    }
    let off = 0.5 * (c[0][1] + c[1][0]);
    c[0][1] = off;
    c[1][0] = off;
    // A form that is zero up to the noise of the difference quotients has no pair of root
    // directions, and branching_root only refuses an exactly zero form.
    let form_max = c.iter().flatten().fold(0.0f64, |m, v| m.max(v.abs()));
    if form_max.is_nan() || !sv[0].is_finite() || form_max <= SWITCH_FORM_FLOOR * sv[0] {
        return Err(EngineError::BadProblem("BPC is not simple".into()));
    }
    let tangent =
        crate::switch::branching_root(&c, phi, &chord, SWITCH_SIGN_TOL).map_err(|e| match e {
            EngineError::BadProblem(m) if m == "BP is not simple" => {
                EngineError::BadProblem("BPC is not simple".into())
            }
            other => other,
        })?;
    Ok(DdeCycleSwitch {
        start: DdeCycleStart {
            profile: sp.point.profile.clone(),
            period: sp.point.period,
        },
        alpha: sp.point.alpha,
        tangent,
    })
}

/// Continues the branch that [`switch_cycle_bpc`] found, from the point of `sw` (SPEC
/// section 8r). The start is not corrected. `opts.direction` is `+1` to follow
/// `sw.tangent` and `-1` to follow its negative. The checks are those of
/// [`continue_cycle_bpc`] without `adapt`, in the same order; a tangent of the wrong length
/// or with a value that is not finite, and an `alpha` that is not finite, give `BadProblem`
/// with `the switch does not fit the setup` after the step controls.
pub fn continue_cycle_switch(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    sw: &DdeCycleSwitch,
    opts: &Options,
    floquet: Option<&DdeFloquetOptions>,
    bpc: bool,
    cancel: &AtomicBool,
) -> Result<DdeCycleBranch, EngineError> {
    let (n, dim) = check_run_head(model, setup, &sw.start, opts, cancel)?;
    if sw.tangent.len() != dim || sw.tangent.iter().any(|v| !v.is_finite()) || !sw.alpha.is_finite()
    {
        return Err(EngineError::BadProblem(
            "the switch does not fit the setup".into(),
        ));
    }
    check_run_tail(model, setup, n, floquet, None)?;
    let opts = run_options(opts, bpc);
    let jumps = Collapsed { m: model }.jumps(&[setup.free]);
    let mut p = DdeCycleProblem::new(model, setup, n, dim, &sw.start.profile, cancel)?;
    p.floquet = floquet.cloned();
    p.bpc = bpc;
    let count = floquet.map_or(0, |f| f.count);
    let mut x0 = sw.start.profile.clone();
    x0.push(sw.start.period);
    x0.push(sw.alpha);
    let mut branch = run_branch(
        &mut p,
        &x0,
        Some(&sw.tangent),
        &opts,
        true,
        cancel,
        &mut |_| {},
    )?;
    zero_amplitude_warning(&mut branch, p.modes);
    vertical_warning(&mut branch, opts.tol_x, |b, range| {
        p.changes_nothing(b, range)
    });
    coarse_history_warning(&mut branch, p.reach, floquet);
    rounding_warning(&mut branch, &setup.params, &[setup.free], &[0], &opts);
    Ok(cycle_branch(branch, dim, count, jumps))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Evaluator, build_dde};
    use pc_ode::{MapLoader, SourceMap, load};
    use std::f64::consts::{FRAC_PI_2, PI};

    const NTST: usize = 20;
    const NCOL: usize = 4;

    /// The manufactured steep model of SPEC section 8p with `G = 20`: the exact orbit is
    /// `y1 = cos t`, `y2 = sin t`, `x = tanh(20 cos t)`, `T = 2 pi`, for every `c` and `tau`.
    const STEEP: &str = "par c=0.5, tau=1\n\
        x'=-x+c*(delay(x,tau)-tanh(20*delay(y1,tau)))+tanh(20*y1)+20*(1-tanh(20*y1)^2)*(-y2)\n\
        y1'=y1-y2-y1*(y1^2+y2^2)\n\
        y2'=y1+y2-y2*(y1^2+y2^2)\n\
        done\n";

    fn build(src: &str) -> DdeModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        build_dde(&l.expanded, &l.info, Evaluator::Fallback).expect("model builds")
    }

    fn osc() -> DdeModel {
        build(&format!(
            "par mu=0.3, tau={FRAC_PI_2:?}\nx'=-delay(x,tau)+mu*x*(1-x^2-delay(x,tau)^2)\ndone\n"
        ))
    }

    /// Intervals that alternate between `0.5 / N` and `1.5 / N`.
    fn hand_mesh() -> Vec<f64> {
        let mut mesh = vec![0.0];
        for j in 0..NTST {
            let w = if j % 2 == 0 { 0.5 } else { 1.5 };
            mesh.push(mesh[j] + w / NTST as f64);
        }
        mesh[NTST] = 1.0;
        mesh
    }

    fn uniform_mesh() -> Vec<f64> {
        (0..=NTST).map(|j| j as f64 / NTST as f64).collect()
    }

    /// The base points of `mesh`: `s_j + (l / m) (s_{j+1} - s_j)`, then 1.
    fn base_points(mesh: &[f64]) -> Vec<f64> {
        let mut s = Vec::new();
        for j in 0..NTST {
            for l in 0..NCOL {
                s.push(mesh[j] + (l as f64 / NCOL as f64) * (mesh[j + 1] - mesh[j]));
            }
        }
        s.push(1.0);
        s
    }

    fn steep_profile(mesh: &[f64]) -> Vec<f64> {
        base_points(mesh)
            .iter()
            .flat_map(|s| {
                let (sn, cs) = (2.0 * PI * s).sin_cos();
                [(20.0 * cs).tanh(), cs, sn]
            })
            .collect()
    }

    fn sine_profile(mesh: &[f64]) -> Vec<f64> {
        base_points(mesh)
            .iter()
            .map(|s| (2.0 * PI * s).sin())
            .collect()
    }

    fn setup(params: &[f64], free: usize) -> DdeCycleSetup {
        DdeCycleSetup {
            params: params.to_vec(),
            free,
            ntst: NTST,
            ncol: NCOL,
        }
    }

    fn problem<'a>(
        m: &'a mut DdeModel,
        params: &[f64],
        free: usize,
        reference: &[f64],
    ) -> DdeCycleProblem<'a> {
        let st = setup(params, free);
        let (n, dim) = check_setup(m, &st).expect("setup");
        static NEVER: AtomicBool = AtomicBool::new(false);
        DdeCycleProblem::new(m, &st, n, dim, reference, &NEVER).expect("problem")
    }

    /// A point that is not on the orbit: the exact profile with a smooth bump, `T` and
    /// `alpha` moved off their values.
    fn perturbed(profile: &[f64], alpha: f64) -> Vec<f64> {
        let mut x: Vec<f64> = profile
            .iter()
            .enumerate()
            .map(|(q, v)| v + 0.03 * (0.37 * q as f64 + 0.5).sin())
            .collect();
        x.push(6.1);
        x.push(alpha);
        x
    }

    fn residual_of(p: &mut DdeCycleProblem, x: &[f64]) -> Vec<f64> {
        let mut r = vec![0.0; p.dim - 1];
        p.fill(x, Some(&mut r), None).expect("residual");
        r
    }

    fn jacobian_of(p: &mut DdeCycleProblem, x: &[f64]) -> Vec<f64> {
        let mut j = vec![0.0; (p.dim - 1) * p.dim];
        p.fill(x, None, Some(&mut j)).expect("jacobian");
        j
    }

    /// The largest `|jac - fd| / (1 + |jac|)` over all entries, against central differences.
    fn jacobian_error(p: &mut DdeCycleProblem, x: &[f64]) -> f64 {
        let jac = jacobian_of(p, x);
        let (rows, dim) = (p.dim - 1, p.dim);
        let mut worst: f64 = 0.0;
        for col in 0..dim {
            let h = 1e-6 * (1.0 + x[col].abs());
            let (mut xp, mut xm) = (x.to_vec(), x.to_vec());
            xp[col] += h;
            xm[col] -= h;
            let (rp, rm) = (residual_of(p, &xp), residual_of(p, &xm));
            for row in 0..rows {
                let fd = (rp[row] - rm[row]) / (2.0 * h);
                let a = jac[row + rows * col];
                worst = worst.max((a - fd).abs() / (1.0 + a.abs()));
            }
        }
        worst
    }

    /// A cancel does not wait for the monodromy matrix that is being built.
    #[test]
    fn a_cancel_ends_a_monodromy_matrix() {
        let mut m = osc();
        let mut x = sine_profile(&uniform_mesh());
        x.extend([2.0 * PI, 0.3]);
        let cancel = AtomicBool::new(true);
        let mut p = problem(&mut m, &[0.3, FRAC_PI_2], 0, &x[..x.len() - 2]);
        p.floquet = Some(DdeFloquetOptions { nhist: 3, count: 1 });
        p.cancel = &cancel;
        assert_eq!(p.state_jacobian(&x), Err(EngineError::Cancelled));
        let mut eigs = vec![(1.0, 0.0)];
        let refined = p.refine_eigenvalues(&x, &mut eigs);
        assert_eq!(refined, Err(EngineError::Cancelled));
        cancel.store(false, Ordering::Relaxed);
        assert!(matches!(p.state_jacobian(&x), Ok(Some(_))));
        assert_eq!(p.refine_eigenvalues(&x, &mut eigs), Ok(()));
    }

    #[test]
    fn jacobian_on_a_hand_made_mesh_matches_central_differences() {
        for (free, alpha) in [(1usize, 1.05), (0usize, 0.55)] {
            let mut m = build(STEEP);
            let reference = steep_profile(&uniform_mesh());
            let mut p = problem(&mut m, &[0.5, 1.0], free, &reference);
            p.set_mesh(hand_mesh());
            let x = perturbed(&steep_profile(&hand_mesh()), alpha);
            let err = jacobian_error(&mut p, &x);
            assert!(err < 1e-6, "free = {free}: relative error {err:e}");
        }
    }

    #[test]
    fn an_explicit_uniform_mesh_agrees_with_the_uniform_path() {
        for (free, alpha) in [(1usize, 1.05), (0usize, 0.55)] {
            let mut m = build(STEEP);
            let reference = steep_profile(&uniform_mesh());
            let x = perturbed(&reference, alpha);
            let mut p = problem(&mut m, &[0.5, 1.0], free, &reference);
            let (r0, j0) = (residual_of(&mut p, &x), jacobian_of(&mut p, &x));
            p.set_mesh(uniform_mesh());
            let (r1, j1) = (residual_of(&mut p, &x), jacobian_of(&mut p, &x));
            for (a, b) in r0.iter().zip(&r1).chain(j0.iter().zip(&j1)) {
                assert!(
                    (a - b).abs() <= 1e-12 * (1.0 + a.abs()),
                    "free = {free}: {a} vs {b}"
                );
            }
        }
    }

    /// The residual of the exact orbit of OSC on the hand-made mesh is small: it is the
    /// interpolation error of the degree-4 pieces on intervals up to 1.5 / N wide.
    #[test]
    fn the_exact_orbit_has_a_small_residual_on_a_hand_made_mesh() {
        let mut m = osc();
        let mesh = hand_mesh();
        let mut x = sine_profile(&mesh);
        x.push(2.0 * PI);
        x.push(0.3);
        let reference = sine_profile(&uniform_mesh());
        let mut p = problem(&mut m, &[0.3, FRAC_PI_2], 0, &reference);
        p.set_mesh(mesh);
        let r = residual_of(&mut p, &x);
        // The collocation rows only. The phase row is not zero here, since its reference
        // holds the values on the uniform mesh.
        let pr = NTST * NCOL;
        let worst = r[..pr].iter().fold(0.0_f64, |a, v| a.max(v.abs()));
        assert!(worst < 1.5e-4, "largest residual {worst:e}");
        // The periodicity row is zero for the exact profile: its ends agree.
        assert!(r[pr].abs() < 1e-15, "periodicity row {}", r[pr]);
    }

    #[test]
    fn branch_point_labels_are_off_until_the_run_asks_for_them() {
        let mut m = osc();
        let reference = sine_profile(&uniform_mesh());
        let mut p = problem(&mut m, &[0.3, FRAC_PI_2], 0, &reference);
        assert!(!p.ep_tests());
        assert_eq!(p.bp_label(), None);
        p.bpc = true;
        assert_eq!(p.bp_label(), Some("BPC"));
    }

    #[test]
    fn the_bordered_solve_returns_the_determinant_unless_bpc_asks_for_the_scaled_test() {
        let mut m = osc();
        let reference = sine_profile(&uniform_mesh());
        let mut p = problem(&mut m, &[0.3, FRAC_PI_2], 0, &reference);
        let x = perturbed(&reference, 0.3);
        let jac = jacobian_of(&mut p, &x);
        let n = p.dim;
        let border: Vec<f64> = (0..n).map(|j| (0.7 * j as f64 + 0.2).cos()).collect();
        let rhs: Vec<f64> = (0..n).map(|j| (0.3 * j as f64).sin()).collect();
        // What the default trait method computes.
        let lu = dense_bordered_lu(n, &jac, &border).expect("lu");
        let mut want = rhs.clone();
        lu.solve(&mut want).expect("solve");
        let det = lu.det();
        assert!(det != 0.0 && det.is_finite());
        let mut sol = vec![0.0; n];
        let got = p.bordered_solve(&jac, &border, &rhs, &mut sol).unwrap();
        assert_eq!(got.to_bits(), det.to_bits());
        assert_eq!(sol, want);
        // With `bpc` the solution is the same and the value has the sign of the determinant
        // and the size of the smallest pivot.
        p.bpc = true;
        let mut sol2 = vec![0.0; n];
        let scaled = p.bordered_solve(&jac, &border, &rhs, &mut sol2).unwrap();
        assert_eq!(sol2, want);
        assert_eq!(scaled.signum(), det.signum());
        assert_eq!(scaled.abs().to_bits(), lu.min_pivot().to_bits());
        assert!(scaled.abs() <= det.abs().max(1.0));
        // A wrong length is refused whatever the flag.
        let mut short = vec![0.0; n - 1];
        assert!(matches!(
            p.bordered_solve(&jac, &border, &rhs, &mut short),
            Err(EngineError::BadProblem(_))
        ));
    }

    #[test]
    fn a_shifted_point_on_a_node_goes_to_the_interval_that_starts_there() {
        let mesh = hand_mesh();
        for j in 0..NTST {
            assert_eq!(locate(&mesh, mesh[j]), (j, 0.0), "node {j}");
        }
        let below = f64::from_bits(mesh[5].to_bits() - 1);
        let (jp, zeta) = locate(&mesh, below);
        assert_eq!(jp, 4);
        assert!(zeta > 1.0 - 1e-12 && zeta <= 1.0, "zeta {zeta}");
        // A value that rounds to 1 after the wrap belongs to the last interval.
        assert_eq!(locate(&mesh, 1.0), (NTST - 1, 1.0));
        let mid = 0.5 * (mesh[7] + mesh[8]);
        let (jp, zeta) = locate(&mesh, mid);
        assert_eq!(jp, 7);
        assert!((zeta - 0.5).abs() < 1e-14, "zeta {zeta}");
    }

    #[test]
    fn mesh_adaptation_leaves_the_tangent_at_unit_length() {
        let mut m = build(STEEP);
        let mesh = uniform_mesh();
        let profile = steep_profile(&mesh);
        let mut p = problem(&mut m, &[0.5, 1.0], 0, &profile);
        p.adapt_every = Some(1);
        let mut x = perturbed(&profile, 0.5);
        let mut v: Vec<f64> = (0..x.len()).map(|j| (0.3 * j as f64 + 0.1).sin()).collect();
        let len = v.iter().map(|t| t * t).sum::<f64>().sqrt();
        v.iter_mut().for_each(|t| *t /= len);
        assert!(p.adapt(&mut x, &mut v, false), "the mesh moves");
        assert_ne!(p.mesh, mesh);
        let after = v.iter().map(|t| t * t).sum::<f64>().sqrt();
        assert!((after - 1.0).abs() < 1e-12, "|v| = {after}");
    }

    #[test]
    fn the_warning_of_an_adapted_mesh_names_a_jump() {
        let point = DdeCyclePoint {
            profile: Vec::new(),
            period: 1.0,
            alpha: 0.0,
            h: 0.0,
            newton_iters: 0,
            multipliers: vec![(0.5, 0.0)],
            trivial_error: 0.5,
            mesh: Vec::new(),
        };
        let said = |jumps| {
            let mut w = Vec::new();
            adapted_warning(&mut w, std::slice::from_ref(&point), jumps);
            w.concat()
        };
        assert!(
            said(0).ends_with("there too; increase NTST, or set MeshAdapt to 0 for a uniform mesh")
        );
        let jump = said(1);
        assert!(jump.contains("there too; the model uses "), "{jump}");
        assert!(jump.contains("a finer mesh will not help"), "{jump}");
    }
}
