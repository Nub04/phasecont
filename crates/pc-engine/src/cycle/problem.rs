//! The collocation problem of a periodic orbit (SPEC §7).
//!
//! Time is rescaled to tau in [0, 1], so the orbit solves u' = T f(u, alpha) with
//! u(0) = u(1). The unknowns are x = (u_0, ..., u_{Nm}, T, alpha): the values at the
//! N m + 1 base points of a mesh of N intervals, n each, then the period and the
//! continuation parameter. On interval j, of length h_j, the orbit is the polynomial of
//! degree m through the base points u_{jm}, ..., u_{jm+m}, and it satisfies the ODE at
//! the m Gauss points (orthogonal collocation, de Boor and Swartz 1973; Doedel, Keller
//! and Kernévez 1991). The equations are the n N m collocation conditions, multiplied by
//! h_j, the n periodicity conditions u_0 - u_{Nm} = 0 and the phase condition
//! int_0^1 (u - u_ref)(tau)ᵀ u_ref'(tau) dtau = 0, evaluated with the same Gauss weights.
//! For a periodic u_ref this is the integral condition int uᵀ u_ref' = 0 of AUTO, and the
//! difference form keeps u = u_ref a solution of it when u_ref is periodic only to the
//! Newton tolerance.
//!
//! The linear solves go through the condensation solver of `pc-linalg`, with the phase
//! condition as the first border row and the PALC row as the last.
//!
//! A curve of cycles in two parameters (SPEC §8) uses the same equations with more
//! unknowns after T, listed as [`Extra`]s, and adds its own rows between the phase row
//! and the PALC row.

use super::basis::{CollocationBasis, NCOL_RANGE};
use super::codim2::{cycle_branch_scaled, nearest_pair_is_complex, nontrivial, pair_product};
use super::fast::Orbit;
use super::mesh;
use super::normal::{CycleBifurcation, GOLDEN, KeptCondensers, normal_form, weyl};
use crate::branch::Options;
use crate::ep::pd_test;
use crate::error::EngineError;
use crate::model::ModelEval;
use crate::problem::Problem;
use pc_ir::{EntryKind, Slot};
use pc_linalg::{
    BlockSystem, CondenseShape, Condenser, LinalgError, Lu, balanced, eigenvalues, eigvec,
    product_eigenvalues,
};
use std::f64::consts::SQRT_2;

/// Where and along which parameter a periodic orbit is computed.
#[derive(Clone, Debug)]
pub struct CycleSetup {
    /// Index of the continuation parameter among the model parameters.
    pub free: usize,
    /// All `n_p` parameter values; the engine appends t = 0.
    pub params: Vec<f64>,
    /// Number of mesh intervals N (NTST), at least 1.
    pub ntst: usize,
    /// Number of collocation points per interval m (NCOL), in [`NCOL_RANGE`].
    pub ncol: usize,
    /// Guess for the orbit at the N m + 1 base points of the uniform mesh, point-major
    /// (u_0, ..., u_{Nm}), n values each. It is also the reference orbit of the phase
    /// condition.
    pub profile: Vec<f64>,
    /// Guess for the period, finite and positive.
    pub period: f64,
}

impl CycleSetup {
    pub fn new(
        free: usize,
        params: Vec<f64>,
        ntst: usize,
        ncol: usize,
        profile: Vec<f64>,
        period: f64,
    ) -> CycleSetup {
        CycleSetup {
            free,
            params,
            ntst,
            ncol,
            profile,
            period,
        }
    }
}

/// A periodic orbit at fixed parameters.
#[derive(Clone, Debug)]
pub struct PeriodicOrbit {
    /// The orbit at the N m + 1 base points, point-major, n values each.
    pub u: Vec<f64>,
    pub period: f64,
    /// The N + 1 mesh points, from 0 to 1.
    pub mesh: Vec<f64>,
    /// Floquet multipliers (re, im), sorted by distance from 1, so the trivial one comes
    /// first.
    pub multipliers: Vec<(f64, f64)>,
    pub newton_iters: usize,
}

/// An unknown of a cycle problem after the period T.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Extra {
    /// The value of the model parameter with this index.
    Param(usize),
    /// An unknown the collocation equations do not depend on, such as kappa on an NS
    /// curve.
    Other,
}

/// The collocation equations of a periodic orbit over a model, with x = (u, T, alpha) and
/// alpha being parameter `free`.
///
/// The Jacobian lives in the problem in condensation layout, so `jacobian_len` is 0.
/// `jacobian` assembles it at x and also writes the dense matrix when it is given a
/// buffer of (dim - 1) dim values. `bordered_solve` uses the matrix of the last
/// `jacobian` call. `state_jacobian` gives the monodromy matrix, whose eigenvalues are
/// the Floquet multipliers.
///
/// Inside the crate the unknowns after T can be any list of [`Extra`]s, x = (u, T,
/// extras), for k = 1 + extras unknowns and k border rows: the phase row, k - 2 rows
/// that a curve sets with [`CycleProblem::set_border_row`], then the PALC row. The
/// `Problem` methods then cover the collocation, periodicity and phase rows only.
pub struct CycleProblem<'a> {
    model: &'a mut dyn ModelEval,
    extras: Vec<Extra>,
    /// The parameters of the `Extra::Param`s, once each, and for each extra its place in
    /// that list (`usize::MAX` for `Extra::Other`).
    jp_cols: Vec<usize>,
    extra_slot: Vec<usize>,
    /// Parameters with t = 0 appended; the entries of the `Extra::Param`s are
    /// overwritten from x.
    p: Vec<f64>,
    basis: CollocationBasis,
    ntst: usize,
    mesh: Vec<f64>,
    /// Derivative of the phase condition with respect to the base-point values, and its
    /// value at the reference, so the condition is `phase · u - phase0 = 0`.
    phase: Vec<f64>,
    phase0: f64,
    /// Collocation blocks, boundary rows and the k border rows, in the layout of
    /// [`BlockSystem`].
    blocks: Vec<f64>,
    bc: Vec<f64>,
    border: Vec<f64>,
    condenser: Condenser,
    /// Whether the condenser runs the intervals on the current rayon pool
    /// ([`CondenseShape::parallel_pays`]).
    parallel: bool,
    /// The orbit at one collocation point.
    uz: Vec<f64>,
    /// F, F_u and F_p at every collocation point of one x.
    evals: PointEvals,
    /// The x and mesh that `blocks` were assembled at, when the last assembly finished.
    /// `assemble` returns at once for the same bits.
    assembled: Option<(Vec<f64>, Vec<f64>)>,
    /// The condenser holds the condensed intervals of the current `blocks`: set by a
    /// bordered solve or a monodromy that finished, cleared by every other use of the
    /// condenser and by every assembly that writes the blocks. The condensed interval
    /// columns do not depend on the right-hand side or the border rows.
    condensed: bool,
    /// Interval condensations that `monodromy` ran.
    #[cfg(test)]
    condense_runs: usize,
    /// The condensers of the normal form coefficients of a curve.
    normal: KeptCondensers,
    /// Accepted points between mesh adaptations, 0 for none (`Options::mesh_adapt`).
    pub(crate) adapt_every: usize,
    /// Accepted points since the last adaptation, and whether the mesh already moved at
    /// the current point.
    since: usize,
    adapted_here: bool,
    /// Whether the mesh monitor treats the orbit as periodic (false on a HOM curve).
    periodic: bool,
    /// The largest `mean_free_product` of an accepted orbit with itself.
    largest: f64,
    /// The bits `ENDS_AT_ZERO` and `GATE`, set by the run that wants them, and `CROSSED`
    /// and `SHRUNK`, which the problem sets itself.
    modes: u8,
    /// The orbit of the last accepted point on the present mesh. Empty before the first
    /// accept and without `ENDS_AT_ZERO`.
    last: Vec<f64>,
    /// The (alpha, T) bits of the points whose multipliers `GATE` replaced or left out, and
    /// whether it was the spread of the multipliers that failed there, not the mesh.
    pub(super) gated: std::collections::HashMap<(u64, u64), bool>,
    /// The points, by their (alpha, T) bits, where `GATE` found a multiplier in doubt
    /// (the module `fast`), with the first such one. Their multipliers are kept.
    pub(super) doubted: std::collections::HashMap<(u64, u64), (f64, f64)>,
    /// The factorizations that the last monodromy matrix kept for that check, empty when
    /// there is nothing to check.
    transfers: Vec<Lu>,
    /// The eigenvalues that the last `state_jacobian` found for its matrix, where they are not
    /// those of the matrix itself, for `refine_eigenvalues`.
    refined: Option<Vec<(f64, f64)>>,
    /// Set by `crossing_ok` for `noise_bracket`: the larger of the LPC tests at the two ends
    /// of the step.
    lpc_size: std::cell::Cell<f64>,
    /// Set by `noise_bracket` when it drops a step for a multiplier far from 1.
    pub(super) far_dropped: std::cell::Cell<bool>,
}

/// `CycleProblem::modes`: a corrector may not pass through zero amplitude.
pub(super) const ENDS_AT_ZERO: u8 = 1;
/// `CycleProblem::modes`: the multipliers of a point are checked before they are used.
pub(super) const GATE: u8 = 2;
/// `CycleProblem::modes`: a corrector was refused because its orbit had passed through
/// zero amplitude, and no accepted orbit has grown since.
pub(crate) const CROSSED: u8 = 4;
/// `CycleProblem::modes`: the amplitude of the last accepted orbit is less than half of the
/// largest one accepted. A branch that has not shrunk did not reach zero.
pub(crate) const SHRUNK: u8 = 8;
/// `CycleProblem::modes`: the right-hand side has a jump or a kink, where the determinant of
/// a planar cycle by Liouville's formula is not accurate.
pub(super) const ROUGH: u8 = 16;
/// Below this part of the largest `mean_free_product`, a squared amplitude, an accepted orbit
/// is in the tail of `CycleProblem::in_zero_tail`: 1/100 of the largest amplitude.
const ZERO_TAIL: f64 = 1e-4;
/// The multipliers of a point are used when one of them is within this of 1, the one
/// multiplier whose value is known. A planar cycle needs it within `PLANAR_TOL`, and the
/// other one this close, relative to max(1, D), to D, the determinant by Liouville's
/// formula.
pub(super) const MULTIPLIER_TOL: f64 = 0.1;

/// How far the trivial multiplier of a planar cycle may be off 1 before 1 and D, both
/// accurate there, are reported instead.
pub(super) const PLANAR_TOL: f64 = 0.01;

/// The largest entry of a monodromy matrix from which its eigenvalues are taken from the
/// intervals instead, 2^26: the rounding of the matrix is then 2^-27 beside the multiplier 1.
/// PhaseCont value.
const LARGE_ENTRY: f64 = 67_108_864.0;

/// The values of the product are kept where each agrees with one of the intervals to 2^-26
/// of its size, or of 1 over the largest modulus for one below that, so that no product
/// mu_i mu_j moves by more than 2^-26 of 1. PhaseCont value.
const AGREE: f64 = 1.0 / 67_108_864.0;

/// How far from -1 the multiplier and from antiperiodic the eigenfunction of a PD start may
/// be before a large matrix sends them to `antiperiodic`.
const PD_END: f64 = 1e-3;

pub(super) fn large_entry(mono: &[f64]) -> bool {
    mono.iter().any(|v| v.abs() >= LARGE_ENTRY)
}

/// `mono` in the units that belong to it (`balanced`), where the eigenvalues of the two differ
/// by more than [`AGREE`]: a state in other units must not cost the product its digits.
/// `None` anywhere else, so that such a run keeps its numbers.
fn own_units(mono: &[f64], n: usize) -> Option<Vec<f64>> {
    let own = balanced(mono, n);
    if own == mono {
        return None;
    }
    let (as_is, new) = (eigenvalues(mono, n).ok()?, eigenvalues(&own, n).ok()?);
    (!agrees(&as_is, &new)).then_some(own)
}

/// Whether `product` has every value of `intervals`, each to [`AGREE`].
pub(super) fn agrees(product: &[(f64, f64)], intervals: &[(f64, f64)]) -> bool {
    let size = |z: &(f64, f64)| z.0.hypot(z.1);
    let floor = 1.0 / intervals.iter().map(size).fold(1.0, f64::max);
    let mut left = product.to_vec();
    intervals.len() == left.len()
        && intervals.iter().all(|want| {
            let tol = AGREE * size(want).max(floor);
            let dist = |z: &(f64, f64)| (z.0 - want.0).hypot(z.1 - want.1);
            let found = left.iter().position(|z| dist(z) <= tol);
            found.map(|at| left.swap_remove(at)).is_some()
        })
}

/// A sign change of the LPC test whose two ends are both at most this may be rounding
/// noise. The test is the alpha component of the unit tangent; on the flat part of the
/// FitzHugh-Nagumo canard it takes both signs up to 2e-8. A parameter in small units makes
/// it this small at a true fold too, so such a step is dropped only when its multipliers
/// show no fold either.
pub(super) const LPC_FLOOR: f64 = 1e-6;

/// As `LPC_FLOOR` for a step with a multiplier at rounding level of 1 at both ends, where
/// the multipliers cannot tell a fold. Next to a Hopf point the test takes both signs up to
/// 5e-5 (the Selkov model on 10 intervals).
const LPC_FLOOR_AT_ONE: f64 = 1e-3;

/// 2^-26, the square root of the rounding. Two multipliers at 1, as at a fold of cycles
/// and next to a Hopf point, are not known better. Next to Hopf points they are computed
/// off 1 by up to 4e-9 (the Selkov model with its time scaled by 1000).
const UNIT_ROUNDING: f64 = 1.0 / (1_u32 << 26) as f64;

/// A sign change of the LPC test of a smooth planar cycle where the multiplier that is not 1
/// is below 1 / FAR at both ends of the step, or above FAR at both, comes from the mesh: at a
/// fold it passes 1. The farthest such values met at a fold that is one were 2e-9 and 3e-8
/// (FitzHugh-Nagumo in fast time on 40 intervals); on a van der Pol canard without a fold
/// three of four false points are beyond 1e13.
pub(super) const FAR: f64 = 1e13;

/// -1 where the multiplier besides the trivial one of a planar cycle is more than the factor
/// `far` below 1, 1 where it is more than `far` above 1, else 0.
pub(super) fn far_side(eigs: &[(f64, f64)], far: f64) -> i8 {
    match nontrivial(eigs).first() {
        Some(&(mu, _)) if mu * far < 1.0 => -1,
        Some(&(mu, _)) if mu > far => 1,
        _ => 0,
    }
}

/// 2^-29, about 1.9e-9: a multiplier this close to 1 has no side, whatever the trivial one.
const NEAR_ONE: f64 = 1.0 / (1_u32 << 29) as f64;

/// Farther out, up to `UNIT_ROUNDING`, a multiplier counts as known when it lies more than
/// this many times as far from 1 as the trivial multiplier. That one is exactly 1, so its
/// distance from 1 shows the error of the monodromy matrix, and noise puts both about
/// equally far. A weakly attracting cycle has the other one 1e-8 from 1 while the trivial
/// one is within 1e-14, and its folds keep their LPC points.
const ABOVE_TRIVIAL: f64 = 1024.0;

/// The distance from 1 of the trivial multiplier, the one of `eigs` closest to 1.
pub(super) fn trivial_error(eigs: &[(f64, f64)]) -> f64 {
    eigs.iter()
        .fold(f64::INFINITY, |d, m| d.min((m.0 - 1.0).hypot(m.1)))
}

/// Whether a multiplier at `dist` from 1 is 1 to rounding, beside a trivial multiplier
/// that is off by `trivial`.
fn at_one(dist: f64, trivial: f64) -> bool {
    dist <= UNIT_ROUNDING.min(NEAR_ONE.max(ABOVE_TRIVIAL * trivial))
}

/// Whether the real part `m` of a multiplier lies above 1, `None` when it is 1 to
/// rounding. `trivial` is `trivial_error` of its point.
pub(super) fn side_of_one(m: f64, trivial: f64) -> Option<bool> {
    (!at_one((m - 1.0).abs(), trivial)).then_some(m > 1.0)
}

/// c of the rounding floor of `periodic_orbit`: an update up to c eps |x_i| and a residual
/// up to c eps sum_j |J_ij x_j| count as zero. On Lorenz cycles next to the Hopf point on
/// meshes of 160 to 400 intervals, Newton's updates stop shrinking between 5e4 eps |x_i|
/// and 3e6 eps |x_i|; this is 2^24, about 1.7e7.
const NEWTON_FLOOR: f64 = (1_u32 << 24) as f64;

/// c of the rounding floor of the corrector of a cycle branch, as `NEWTON_FLOOR`. On the
/// Lorenz cycles next to the Hopf point the updates stop shrinking at up to 2e5 eps |x_i|
/// on meshes of 160 to 600 intervals. At 2^24 a Brusselator start with a first step of
/// 1e-7, below that noise, is accepted and gives a false LPC label. This is 2^18, about
/// 2.6e5; at a tenth of it the Lorenz start fails on some of these meshes.
pub(super) const CORRECTOR_FLOOR: f64 = (1_u32 << 18) as f64;

/// Whether `d` is at most `tol`, or at the rounding floor `c` eps of values of the size
/// `size`.
pub(super) fn at_floor(d: f64, tol: f64, c: f64, size: f64) -> bool {
    d.abs() <= tol.max(c * f64::EPSILON * size.abs())
}

/// `PointEvals::have` bit: F is stored for every collocation point.
const HAVE_F: u8 = 1;
/// `PointEvals::have` bit: F_u and F_p are stored for every collocation point.
const HAVE_J: u8 = 2;

/// F, F_u and F_p at the ntst m collocation points of one x, the mesh and the parameters.
///
/// The residual, the assembly and the gradient of the collocation form all need them at
/// the same x, and a Newton step asks for them in that order. Each one fills the parts the
/// others have not stored yet, so the model runs once per point and entry. The key is the
/// exact bits of x, the mesh and the parameters, and a failed evaluation drops the store.
struct PointEvals {
    x: Vec<f64>,
    mesh: Vec<f64>,
    p: Vec<f64>,
    /// Bit set of `HAVE_F` and `HAVE_J`.
    have: u8,
    /// n values per point.
    f: Vec<f64>,
    /// n n values per point, as the model writes F_u.
    jac_u: Vec<f64>,
    /// n values per point for each column of F_p that an `Extra::Param` reads, in the order
    /// of `CycleProblem::jp_cols`.
    jac_p: Vec<f64>,
    /// Room for a model that has to evaluate the whole F_p to give one column.
    scratch: Vec<f64>,
}

fn same_bits(a: &[f64], b: &[f64]) -> bool {
    a.len() == b.len() && a.iter().zip(b).all(|(u, v)| u.to_bits() == v.to_bits())
}

/// The phase row against the reference profile `uref` (n (N m + 1) values) and the offset
/// `phase . uref`: sum_j sum_i w_i L_l(z_i) h_j uref'(z_ji) for base point jm + l. The h_j
/// of the quadrature cancels the 1/h_j of the derivative.
pub(crate) fn phase_row(
    basis: &CollocationBasis,
    n: usize,
    ntst: usize,
    uref: &[f64],
) -> (Vec<f64>, f64) {
    let m = basis.m();
    let mut phase = vec![0.0; n * (ntst * m + 1)];
    let mut dref = vec![0.0; n];
    for j in 0..ntst {
        let at = j * m * n;
        for i in 0..m {
            for (c, d) in dref.iter_mut().enumerate() {
                *d = (0..=m)
                    .map(|l| basis.derivative_at_node(i, l) * uref[at + l * n + c])
                    .sum();
            }
            let w = basis.weights()[i];
            for l in 0..=m {
                let wl = w * basis.value_at_node(i, l);
                let row = &mut phase[at + l * n..at + (l + 1) * n];
                for (r, d) in row.iter_mut().zip(&dref) {
                    *r += wl * d;
                }
            }
        }
    }
    let phase0 = phase.iter().zip(uref).map(|(a, b)| a * b).sum();
    (phase, phase0)
}

/// A zeroed vector, or an error instead of an abort when the memory is not there.
pub(crate) fn try_zeros(len: Option<usize>) -> Result<Vec<f64>, EngineError> {
    let oom = || EngineError::from(LinalgError::OutOfMemory);
    let len = len.ok_or_else(oom)?;
    let mut v = Vec::new();
    v.try_reserve_exact(len).map_err(|_| oom())?;
    v.resize(len, 0.0);
    Ok(v)
}

/// Checks the parameters and the mesh sizes against the model and returns the length of
/// the profile, n (N m + 1).
pub(crate) fn check_dims(
    model: &dyn ModelEval,
    free: usize,
    params: &[f64],
    ntst: usize,
    ncol: usize,
) -> Result<usize, EngineError> {
    let n = model.n();
    let bad = |m: String| Err(EngineError::BadProblem(m));
    if n == 0 {
        return bad("the model has no variables".into());
    }
    if params.len() != model.n_p() {
        return bad(format!(
            "expected {} parameters, got {}",
            model.n_p(),
            params.len()
        ));
    }
    if free >= model.n_p() {
        return bad(format!("parameter index {free} is out of range"));
    }
    if ntst == 0 {
        return bad("NTST must be at least 1".into());
    }
    if !NCOL_RANGE.contains(&ncol) {
        return bad(format!(
            "NCOL must be between {} and {}, got {ncol}",
            NCOL_RANGE.start(),
            NCOL_RANGE.end()
        ));
    }
    match ntst
        .checked_mul(ncol)
        .and_then(|k| k.checked_add(1))
        .and_then(|k| k.checked_mul(n))
    {
        None => bad("NTST times NCOL is too large".into()),
        Some(len) => Ok(len),
    }
}

fn check_setup(model: &dyn ModelEval, s: &CycleSetup) -> Result<(), EngineError> {
    let n = model.n();
    let bad = |m: String| Err(EngineError::BadProblem(m));
    let len = check_dims(model, s.free, &s.params, s.ntst, s.ncol)?;
    if len != s.profile.len() {
        return bad(format!(
            "expected {len} profile values (NTST NCOL + 1 points of {n}), got {}",
            s.profile.len()
        ));
    }
    if s.profile.iter().any(|v| !v.is_finite()) {
        return bad("the profile has NaN or infinite values".into());
    }
    if !(s.period.is_finite() && s.period > 0.0) {
        return bad(format!(
            "the period must be finite and positive, got {}",
            s.period
        ));
    }
    Ok(())
}

impl<'a> CycleProblem<'a> {
    /// Checks the setup against the model, on a uniform mesh, with `setup.profile` as the
    /// reference of the phase condition.
    pub fn new(
        model: &'a mut dyn ModelEval,
        setup: &CycleSetup,
    ) -> Result<CycleProblem<'a>, EngineError> {
        let free = setup.free;
        CycleProblem::with_extras(model, setup, vec![Extra::Param(free)])
    }

    /// As [`CycleProblem::new`], with `extras` as the unknowns after T in place of
    /// alpha. `setup.free` is still checked against the model.
    pub(crate) fn with_extras(
        model: &'a mut dyn ModelEval,
        setup: &CycleSetup,
        extras: Vec<Extra>,
    ) -> Result<CycleProblem<'a>, EngineError> {
        check_setup(model, setup)?;
        let (n, n_p) = (model.n(), model.n_p());
        if let Some(i) = extras.iter().find_map(|e| match e {
            Extra::Param(i) if *i >= n_p => Some(*i),
            _ => None,
        }) {
            return Err(EngineError::BadProblem(format!(
                "parameter index {i} is out of range"
            )));
        }
        let (ntst, m) = (setup.ntst, setup.ncol);
        let k = extras.len() + 1;
        let shape = CondenseShape::new(n, m, ntst, k)?;
        let blocks = try_zeros(
            ntst.checked_mul(shape.block_rows())
                .and_then(|k| k.checked_mul(shape.block_cols())),
        )?;
        let mut bc = try_zeros(boundary_len(n, k))?;
        for c in 0..n {
            bc[c + n * c] = 1.0;
            bc[c + n * (n + c)] = -1.0;
        }
        let mut jp_cols: Vec<usize> = Vec::new();
        let mut extra_slot = Vec::with_capacity(extras.len());
        for e in &extras {
            extra_slot.push(match e {
                Extra::Param(a) => jp_cols.iter().position(|c| c == a).unwrap_or_else(|| {
                    jp_cols.push(*a);
                    jp_cols.len() - 1
                }),
                Extra::Other => usize::MAX,
            });
        }
        let mut p = setup.params.clone();
        p.push(0.0);
        let mut problem = CycleProblem {
            model,
            extras,
            jp_cols,
            extra_slot,
            p,
            basis: CollocationBasis::new(m)?,
            ntst,
            mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
            phase: try_zeros(Some(setup.profile.len()))?,
            phase0: 0.0,
            blocks,
            bc,
            border: try_zeros(shape.dim().checked_mul(k))?,
            condenser: Condenser::new(shape)?,
            parallel: shape.parallel_pays(),
            uz: vec![0.0; n],
            evals: PointEvals {
                x: Vec::new(),
                mesh: Vec::new(),
                p: Vec::new(),
                have: 0,
                f: Vec::new(),
                jac_u: Vec::new(),
                jac_p: Vec::new(),
                scratch: Vec::new(),
            },
            assembled: None,
            condensed: false,
            #[cfg(test)]
            condense_runs: 0,
            normal: KeptCondensers::default(),
            adapt_every: 0,
            since: 0,
            adapted_here: false,
            periodic: true,
            modes: 0,
            last: Vec::new(),
            gated: std::collections::HashMap::new(),
            doubted: std::collections::HashMap::new(),
            transfers: Vec::new(),
            refined: None,
            lpc_size: std::cell::Cell::new(0.0),
            far_dropped: std::cell::Cell::new(false),
            largest: 0.0,
        };
        problem.set_reference(&setup.profile);
        Ok(problem)
    }

    /// Makes `uref`, the orbit at the base points, the reference of the phase condition:
    /// the phase row becomes sum_j sum_i w_i L_l(z_i) h_j u_ref'(z_ji) for base point
    /// jm + l. The h_j of the quadrature cancels the 1/h_j of the derivative.
    pub(crate) fn set_reference(&mut self, uref: &[f64]) {
        let (phase, phase0) = phase_row(&self.basis, self.model.n(), self.ntst, uref);
        self.phase = phase;
        self.phase0 = phase0;
        let k = self.k();
        for (q, v) in self.phase.iter().enumerate() {
            self.border[k * q] = *v;
        }
    }

    /// Number of base points N m + 1.
    pub(crate) fn points(&self) -> usize {
        self.ntst * self.basis.m() + 1
    }

    /// Number of profile values n (N m + 1), the index of T in x.
    pub(crate) fn profile_len(&self) -> usize {
        self.model.n() * self.points()
    }

    /// Number of unknowns after the profile (T and the extras), and of border rows.
    pub(crate) fn k(&self) -> usize {
        self.extras.len() + 1
    }

    /// Sets border row `r`, 1 <= r <= k - 2, to `row`, the derivative of an added
    /// equation with respect to all dim unknowns.
    pub(crate) fn set_border_row(&mut self, r: usize, row: &[f64]) {
        let k = self.k();
        debug_assert!((1..k - 1).contains(&r) && row.len() == self.dim());
        for (q, v) in row.iter().enumerate() {
            self.border[r + k * q] = *v;
        }
    }

    /// The normal form coefficient of `kind` at x: b, c or Re d (SPEC §8a). The orbit and T
    /// are those of x, and the parameters of the `Extra::Param`s are read from it. On an NS
    /// curve x holds kappa after a1, which gives the angle of the critical pair.
    pub(super) fn coefficient(
        &mut self,
        kind: CycleBifurcation,
        x: &[f64],
    ) -> Result<f64, EngineError> {
        let period = self.read_extras(x);
        let k = self.profile_len();
        let kappa = matches!(kind, CycleBifurcation::Ns).then(|| x[k + 2]);
        let nf = normal_form(
            self.model,
            kind,
            &self.p,
            &x[..k],
            period,
            kappa,
            &self.mesh,
            self.basis.m(),
            Some(&mut self.normal),
        )?;
        Ok(nf.coefficient)
    }

    /// Sets the parameters of the `Extra::Param`s from x and returns T.
    pub(super) fn read_extras(&mut self, x: &[f64]) -> f64 {
        let k = self.profile_len();
        for (i, e) in self.extras.iter().enumerate() {
            if let Extra::Param(a) = e {
                self.p[*a] = x[k + 1 + i];
            }
        }
        x[k]
    }

    /// Runs `f` with the model and the parameters of x, without t. The HOM adjoint solve
    /// needs both and the problem owns the model.
    pub(super) fn with_model<R>(
        &mut self,
        x: &[f64],
        f: impl FnOnce(&mut dyn ModelEval, &[f64]) -> R,
    ) -> R {
        self.read_extras(x);
        let n_p = self.model.n_p();
        f(&mut *self.model, &self.p[..n_p])
    }

    /// The orbit at node i of the interval whose base points are `base` into `uz`.
    fn interpolate(&mut self, base: &[f64], i: usize) {
        let n = self.uz.len();
        for c in 0..n {
            self.uz[c] = (0..=self.basis.m())
                .map(|l| self.basis.value_at_node(i, l) * base[l * n + c])
                .sum();
        }
    }

    /// Makes sure `evals` holds the parts in `want` (`HAVE_F`, `HAVE_J`) at x, the mesh and
    /// the parameters, and runs the model only for the parts it lacks. The parameters of
    /// the `Extra::Param`s must already be read from x.
    fn fill_evals(&mut self, x: &[f64], want: u8) -> Result<(), EngineError> {
        let (n, m) = (self.model.n(), self.basis.m());
        let nx = self.jp_cols.len();
        let ev = &mut self.evals;
        if !(same_bits(&ev.x, x) && same_bits(&ev.mesh, &self.mesh) && same_bits(&ev.p, &self.p)) {
            ev.have = 0;
            ev.x.clear();
            ev.x.extend_from_slice(x);
            ev.mesh.clear();
            ev.mesh.extend_from_slice(&self.mesh);
            ev.p.clear();
            ev.p.extend_from_slice(&self.p);
        }
        let need = want & !ev.have;
        if need == 0 {
            return Ok(());
        }
        let pts = self.ntst * m;
        if need & HAVE_F != 0 {
            ev.f.resize(pts * n, 0.0);
        }
        if need & HAVE_J != 0 {
            ev.jac_u.resize(pts * n * n, 0.0);
            ev.jac_p.resize(pts * n * nx, 0.0);
        }
        let nm = n * m;
        let tcol = n * (m + 1);
        for j in 0..self.ntst {
            for i in 0..m {
                self.interpolate(&x[j * nm..j * nm + tcol], i);
                let k = j * m + i;
                let (u, p, ev) = (&self.uz, &self.p, &mut self.evals);
                let run = if need & HAVE_F != 0 {
                    self.model
                        .eval(&EntryKind::F, u, p, &[], &mut ev.f[k * n..(k + 1) * n])
                } else {
                    Ok(())
                }
                .and_then(|()| {
                    if need & HAVE_J == 0 {
                        return Ok(());
                    }
                    self.model.eval(
                        &EntryKind::JacU,
                        u,
                        p,
                        &[],
                        &mut ev.jac_u[k * n * n..(k + 1) * n * n],
                    )?;
                    self.model.eval_jac_p_cols(
                        &self.jp_cols,
                        u,
                        p,
                        &mut ev.scratch,
                        &mut ev.jac_p[k * n * nx..(k + 1) * n * nx],
                    )
                });
                if let Err(e) = run {
                    self.evals.have = 0;
                    return Err(e);
                }
            }
        }
        self.evals.have |= need;
        Ok(())
    }

    /// Assembles the collocation blocks at x.
    ///
    /// The blocks depend on x and the mesh only, so a second call with the same bits of
    /// both keeps them. A step of the continuation assembles its accepted point twice,
    /// once for the tangent and once for the Floquet multipliers.
    pub(crate) fn assemble(&mut self, x: &[f64]) -> Result<(), EngineError> {
        let (n, m) = (self.model.n(), self.basis.m());
        let nm = n * m;
        let tcol = n * (m + 1);
        let size = nm * (tcol + self.k());
        let period = self.read_extras(x);
        if let Some((ax, am)) = &self.assembled
            && same_bits(ax, x)
            && same_bits(am, &self.mesh)
        {
            return Ok(());
        }
        // A failed assembly leaves the blocks half written.
        self.condensed = false;
        let mut keep = self.assembled.take().unwrap_or_default();
        self.fill_evals(x, HAVE_F | HAVE_J)?;
        for j in 0..self.ntst {
            let h = self.mesh[j + 1] - self.mesh[j];
            for i in 0..m {
                let k = j * m + i;
                let f = &self.evals.f[k * n..(k + 1) * n];
                let jac_u = &self.evals.jac_u[k * n * n..(k + 1) * n * n];
                let jac_p =
                    &self.evals.jac_p[k * n * self.jp_cols.len()..][..n * self.jp_cols.len()];
                let blk = &mut self.blocks[j * size..(j + 1) * size];
                for c in 0..n {
                    let row = i * n + c;
                    for l in 0..=m {
                        let d = self.basis.derivative_at_node(i, l);
                        let v = h * period * self.basis.value_at_node(i, l);
                        for c2 in 0..n {
                            let e = -v * jac_u[c + n * c2];
                            blk[row + nm * (l * n + c2)] = if c2 == c { e + d } else { e };
                        }
                    }
                    blk[row + nm * tcol] = -h * f[c];
                    for (e, extra) in self.extras.iter().enumerate() {
                        blk[row + nm * (tcol + 1 + e)] = match extra {
                            Extra::Param(_) => -h * period * jac_p[self.extra_slot[e] * n + c],
                            Extra::Other => 0.0,
                        };
                    }
                }
            }
        }
        keep.0.clear();
        keep.0.extend_from_slice(x);
        keep.1.clear();
        keep.1.extend_from_slice(&self.mesh);
        self.assembled = Some(keep);
        Ok(())
    }

    /// Writes the assembled Jacobian as a dense (dim - 1) by dim matrix: the collocation,
    /// periodicity and phase rows, then border rows 1 to k - 2.
    pub(crate) fn write_dense(&self, out: &mut [f64]) {
        let (n, m) = (self.model.n(), self.basis.m());
        let nm = n * m;
        let tcol = n * (m + 1);
        let k = self.k();
        let size = nm * (tcol + k);
        let dim = self.dim();
        let rows = dim - 1;
        let ext = self.profile_len();
        out.fill(0.0);
        for j in 0..self.ntst {
            let blk = &self.blocks[j * size..(j + 1) * size];
            for q in 0..tcol + k {
                let col = if q < tcol { j * nm + q } else { ext + q - tcol };
                for r in 0..nm {
                    out[j * nm + r + rows * col] = blk[r + nm * q];
                }
            }
        }
        let top = self.ntst * nm;
        let last = (self.points() - 1) * n;
        for q in 0..2 * n + k {
            let col = match q {
                q if q < n => q,
                q if q < 2 * n => last + q - n,
                q => ext + q - 2 * n,
            };
            for r in 0..n {
                out[top + r + rows * col] = self.bc[r + n * q];
            }
        }
        for (q, v) in self.phase.iter().enumerate() {
            out[top + n + rows * q] = *v;
        }
        for r in 1..k - 1 {
            for q in 0..dim {
                out[top + n + r + rows * q] = self.border[r + k * q];
            }
        }
    }

    /// The monodromy matrix at x, n by n, from the condensed collocation blocks.
    pub(super) fn monodromy(&mut self, x: &[f64]) -> Result<Vec<f64>, EngineError> {
        self.condense(x)?;
        Ok(self.condenser.monodromy()?)
    }

    /// The collocation blocks at x, condensed.
    fn condense(&mut self, x: &[f64]) -> Result<(), EngineError> {
        self.assemble(x)?;
        let sys = BlockSystem {
            blocks: &self.blocks,
            bc: &self.bc,
            border: &self.border,
        };
        if !self.condensed {
            #[cfg(test)]
            {
                self.condense_runs += 1;
            }
            self.condenser.condense_intervals(&sys, self.parallel)?;
            self.condensed = true;
        }
        Ok(())
    }

    /// Adds to `out`, of length dim, the gradient over x of w · (A_u q + A_T q_t), where
    /// A_u and A_T are the derivatives of the collocation rows with respect to the
    /// profile and to T, `w` has one entry per collocation row and `q` is a profile. The
    /// curves of cycles (SPEC §8) take the derivatives of their defining functions from
    /// it. F_uu and F_up come from the model as directional derivatives.
    pub(super) fn coll_form_gradient(
        &mut self,
        x: &[f64],
        w: &[f64],
        q: &[f64],
        q_t: f64,
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let (n, m, n_p) = (self.model.n(), self.basis.m(), self.model.n_p());
        let (nm, tcol, ext) = (n * m, n * (m + 1), self.profile_len());
        let period = self.read_extras(x);
        self.fill_evals(x, HAVE_J)?;
        let (uu, up) = (
            EntryKind::Dir(vec![Slot::U, Slot::U]),
            EntryKind::Dir(vec![Slot::U, Slot::P]),
        );
        let mut qi = vec![0.0; n];
        let mut v = vec![0.0; 2 * n];
        let mut vp = vec![0.0; n + n_p];
        let mut d2 = vec![0.0; n];
        let mut grad = vec![0.0; n];
        for j in 0..self.ntst {
            let h = self.mesh[j + 1] - self.mesh[j];
            for i in 0..m {
                self.interpolate(&x[j * nm..j * nm + tcol], i);
                for (c, s) in qi.iter_mut().enumerate() {
                    *s = (0..=m)
                        .map(|l| self.basis.value_at_node(i, l) * q[j * nm + l * n + c])
                        .sum();
                }
                let wi = &w[j * nm + i * n..j * nm + (i + 1) * n];
                let u = &self.uz;
                let p = &self.p;
                let k = j * m + i;
                let jac_u = &self.evals.jac_u[k * n * n..(k + 1) * n * n];
                let nx = self.jp_cols.len();
                let jac_p = &self.evals.jac_p[k * n * nx..(k + 1) * n * nx];
                // The derivative with respect to the orbit at this node, then spread over
                // the base points of the interval.
                v[..n].copy_from_slice(&qi);
                for c2 in 0..n {
                    v[n..].fill(0.0);
                    v[n + c2] = 1.0;
                    self.model.eval(&uu, u, p, &v, &mut d2)?;
                    grad[c2] = (0..n)
                        .map(|c| wi[c] * (period * d2[c] + q_t * jac_u[c + n * c2]))
                        .sum::<f64>()
                        * -h;
                }
                for l in 0..=m {
                    let lv = self.basis.value_at_node(i, l);
                    let row = &mut out[j * nm + l * n..j * nm + (l + 1) * n];
                    for (o, g) in row.iter_mut().zip(&grad) {
                        *o += lv * g;
                    }
                }
                let aq = |c: usize| (0..n).map(|c2| jac_u[c + n * c2] * qi[c2]).sum::<f64>();
                out[ext] -= h * (0..n).map(|c| wi[c] * aq(c)).sum::<f64>();
                for (e, extra) in self.extras.iter().enumerate() {
                    let Extra::Param(a) = *extra else { continue };
                    vp[..n].copy_from_slice(&qi);
                    vp[n..].fill(0.0);
                    vp[n + a] = 1.0;
                    self.model.eval(&up, u, p, &vp, &mut d2)?;
                    out[ext + 1 + e] -= h
                        * (0..n)
                            .map(|c| {
                                wi[c] * (period * d2[c] + q_t * jac_p[self.extra_slot[e] * n + c])
                            })
                            .sum::<f64>();
                }
            }
        }
        Ok(())
    }

    pub(super) fn n(&self) -> usize {
        self.model.n()
    }

    pub(super) fn basis(&self) -> &CollocationBasis {
        &self.basis
    }

    pub(super) fn ntst(&self) -> usize {
        self.ntst
    }

    /// The N + 1 mesh points, without a copy.
    pub(super) fn mesh_points(&self) -> &[f64] {
        &self.mesh
    }

    /// The phase row over the profile.
    pub(super) fn phase(&self) -> &[f64] {
        &self.phase
    }

    /// The collocation blocks of the last assembly.
    pub(super) fn blocks(&self) -> &[f64] {
        &self.blocks
    }

    pub(super) fn parallel(&self) -> bool {
        self.parallel
    }

    /// Sets whether mesh adaptation treats the orbit as periodic. It is true from `new`.
    pub(super) fn set_periodic(&mut self, periodic: bool) {
        self.periodic = periodic;
    }

    /// The n by 2n + k boundary block (`bc[r + n q]`), for a curve whose boundary rows
    /// are not the periodicity rows. `bordered_solve` and `write_dense` use it as it is.
    pub(super) fn bc_mut(&mut self) -> &mut [f64] {
        &mut self.bc
    }

    /// Evaluates the model entry `kind` at state `u`, with the parameters of x.
    pub(super) fn eval_at(
        &mut self,
        x: &[f64],
        kind: &EntryKind,
        u: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        self.read_extras(x);
        self.model.eval(kind, u, &self.p, &[], out)
    }

    /// Number of model parameters.
    pub(super) fn n_p(&self) -> usize {
        self.model.n_p()
    }

    /// Turns on the bits `modes` of `ENDS_AT_ZERO` and `GATE`.
    pub(super) fn set_modes(&mut self, modes: u8) {
        self.modes |= modes;
    }

    pub(super) fn modes(&self) -> u8 {
        self.modes
    }

    /// The number of states.
    pub(super) fn states(&self) -> usize {
        self.model.n()
    }

    /// How far off 1 the trivial multiplier may be before the multipliers of the monodromy
    /// matrix are not used.
    pub(super) fn trivial_bound(&self) -> f64 {
        if self.states() == 2 && self.modes & ROUGH == 0 {
            PLANAR_TOL
        } else {
            MULTIPLIER_TOL
        }
    }

    fn keep_last(&mut self, u: &[f64]) {
        if self.modes & ENDS_AT_ZERO != 0 {
            self.last.clear();
            self.last.extend_from_slice(u);
        }
    }

    /// [`Problem::in_zero_tail`] for the curves on this problem.
    pub(super) fn in_zero_tail(&self) -> bool {
        self.modes & (CROSSED | SHRUNK) == CROSSED | SHRUNK
            && self.mean_free_product(&self.last, &self.last) < ZERO_TAIL * self.largest
    }

    fn mean_free_product(&self, a: &[f64], b: &[f64]) -> f64 {
        mean_free_product(self.model.n(), self.basis.m(), &self.mesh, a, b)
    }

    /// The multipliers that a point of a cycle branch gets (SPEC §7): the monodromy matrix
    /// `mono`, or the same in its own units (`own_units`), when they can be trusted,
    /// diag(1, D) for a planar cycle where they cannot, with D of `trace_det`, and `None`
    /// otherwise. Only the eigenvalues of the matrix returned are read. Where the eigenvalues of `mono`
    /// cannot be trusted and those of the intervals one by one can, the latter are left in
    /// `refined`.
    pub(super) fn gate(
        &mut self,
        x: &[f64],
        mono: Vec<f64>,
    ) -> Result<Option<Vec<f64>>, EngineError> {
        self.refined = None;
        let n = self.model.n();
        let own = own_units(&mono, n);
        let Ok(product) = eigenvalues(own.as_deref().unwrap_or(&mono), n) else {
            return Ok(Some(mono));
        };
        if product.is_empty() {
            return Ok(Some(mono));
        }
        let off = self.trivial_bound();
        let det = if n == 2 { self.trace_det(x)? } else { f64::NAN };
        let passes = |eigs: &[(f64, f64)]| {
            let dist = |z: &(f64, f64)| (z.0 - 1.0).hypot(z.1);
            let near = (0..eigs.len()).min_by(|&a, &b| dist(&eigs[a]).total_cmp(&dist(&eigs[b])));
            near.is_some_and(|near| {
                // A determinant past the largest number stands for a multiplier that no
                // product of blocks holds.
                dist(&eigs[near]) <= off
                    && (n != 2
                        || det.is_finite() && {
                            let mu = eigs[1 - near];
                            (mu.0 - det).hypot(mu.1) <= MULTIPLIER_TOL * det.abs().max(1.0)
                        })
            })
        };
        let by_product = passes(&product);
        // The product is in doubt where its rounding is large beside 1, and, with three or
        // more states, where it has lost the multiplier 1. A planar cycle that fails has the
        // two values above, so there the intervals only tell what failed.
        let large = large_entry(&mono);
        let asked = large || (n > 2 && !by_product);
        let mut intervals = if asked {
            self.interval_multipliers()
        } else {
            None
        };
        let spread = (n == 2 && !by_product && intervals.as_deref().is_some_and(passes))
            || (large && intervals.is_none());
        if n == 2 && !by_product {
            intervals = None;
        }
        let eigs = intervals.as_deref().unwrap_or(&product);
        let k = self.profile_len();
        let key = (x[x.len() - 1].to_bits(), x[k].to_bits());
        if passes(eigs) {
            if !self.transfers.is_empty()
                && let Some(mu) = self.doubtful(x, &mono, eigs, large)
            {
                self.doubted.insert(key, mu);
            }
            self.refined = intervals.filter(|v| !agrees(&product, v));
            return Ok(Some(own.unwrap_or(mono)));
        }
        self.gated.insert(key, spread);
        if det.is_finite() {
            return Ok(Some(vec![1.0, 0.0, 0.0, det]));
        }
        Ok(None)
    }

    /// The eigenvalues of the monodromy matrix from the matrices of the intervals, which are
    /// not multiplied (`product_eigenvalues`), or `None` where that fails. The condenser
    /// holds the intervals of the x of the matrix.
    fn interval_multipliers(&self) -> Option<Vec<(f64, f64)>> {
        let transfers = self.condenser.interval_transfers().ok()?;
        product_eigenvalues(&transfers, self.model.n()).ok()
    }

    /// The multipliers from the intervals where `mono` is too large to hold them and its own
    /// eigenvalues differ. `mono` is the last matrix of `monodromy`.
    pub(super) fn replacement(&self, mono: &[f64]) -> Option<Vec<(f64, f64)>> {
        let n = self.model.n();
        let own = own_units(mono, n);
        let large = large_entry(mono);
        if !large && own.is_none() {
            return None;
        }
        let product = eigenvalues(own.as_deref().unwrap_or(mono), n).ok()?;
        if !large {
            return Some(product);
        }
        let intervals = self.interval_multipliers()?;
        if !agrees(&product, &intervals) {
            Some(intervals)
        } else {
            own.is_some().then_some(product)
        }
    }

    /// The orbit on its mesh, with the Jacobians of the last `fill_evals`.
    fn orbit(&self, period: f64) -> Orbit<'_> {
        Orbit {
            n: self.model.n(),
            basis: &self.basis,
            mesh: &self.mesh,
            ntst: self.ntst,
            period,
            jac_u: &self.evals.jac_u,
            large: false,
        }
    }

    /// The first multiplier of `eigs`, the eigenvalues of `mono`, that is in doubt (the
    /// module `fast`). `jac_u` and `transfers` belong to the x of `mono`.
    fn doubtful(
        &mut self,
        x: &[f64],
        mono: &[f64],
        eigs: &[(f64, f64)],
        large: bool,
    ) -> Option<(f64, f64)> {
        let (n, m) = (self.model.n(), self.basis.m());
        let period = self.read_extras(x);
        // u'(0) of the collocation polynomial of the first interval.
        let mut slopes = vec![0.0; m + 1];
        self.basis.derivatives(0.0, &mut slopes);
        let tangent: Vec<f64> = (0..n)
            .map(|r| {
                slopes
                    .iter()
                    .enumerate()
                    .map(|(l, d)| d * x[l * n + r])
                    .sum()
            })
            .collect();
        let bound = self.trivial_bound();
        let orbit = Orbit {
            large,
            ..self.orbit(period)
        };
        orbit.doubted(
            &self.condenser,
            &self.transfers,
            mono,
            eigs,
            &tangent,
            bound,
        )
    }

    /// The determinant of the monodromy matrix of a planar cycle by Liouville's formula,
    /// exp(T int tr F_u), with the Gauss rule of the collocation points. The trace does not
    /// lose digits however far the multipliers are apart. The determinants of the
    /// collocation blocks would not do: on the long intervals that an adapted mesh puts on
    /// the slow part of a canard their product is off by a factor of 30.
    fn trace_det(&mut self, x: &[f64]) -> Result<f64, EngineError> {
        Ok(pc_ir::hostmath::exp(self.trace_log(x)?))
    }

    /// ln D of [`CycleProblem::trace_det`], T int tr F_u.
    pub(super) fn trace_log(&mut self, x: &[f64]) -> Result<f64, EngineError> {
        let (n, m) = (self.model.n(), self.basis.m());
        let period = self.read_extras(x);
        self.fill_evals(x, HAVE_J)?;
        let mut log = 0.0;
        for (j, interval) in self
            .evals
            .jac_u
            .chunks_exact(m * n * n)
            .take(self.ntst)
            .enumerate()
        {
            let h = self.mesh[j + 1] - self.mesh[j];
            for (i, a) in interval.chunks_exact(n * n).enumerate() {
                let trace: f64 = a.iter().step_by(n + 1).sum();
                log += h * self.basis.weights()[i] * trace;
            }
        }
        Ok(period * log)
    }

    /// For each row of the residual at x, sum_j |J_ij x_j| without the alpha column: the
    /// size of the terms whose rounding the row cannot go below.
    pub(super) fn row_scale(&mut self, x: &[f64]) -> Result<Vec<f64>, EngineError> {
        let (n, m, ntst) = (self.model.n(), self.basis.m(), self.ntst);
        let period = self.read_extras(x);
        self.fill_evals(x, HAVE_F | HAVE_J)?;
        let mut out = Vec::with_capacity(self.dim() - 1);
        for j in 0..ntst {
            let h = self.mesh[j + 1] - self.mesh[j];
            let u = &x[j * m * n..(j * m + m + 1) * n];
            for i in 0..m {
                let at = (j * m + i) * n;
                let f = &self.evals.f[at..at + n];
                let a = &self.evals.jac_u[at * n..(at + n) * n];
                for (c, fc) in f.iter().enumerate() {
                    let mut s = (period * fc).abs();
                    for l in 0..=m {
                        let d = self.basis.derivative_at_node(i, l) / h;
                        let v = period * self.basis.value_at_node(i, l);
                        s += (d * u[l * n + c]).abs();
                        for k in 0..n {
                            s += (v * a[k * n + c] * u[l * n + k]).abs();
                        }
                    }
                    out.push(s);
                }
            }
        }
        out.extend((0..n).map(|c| x[c].abs() + x[ntst * m * n + c].abs()));
        let phase: f64 = self.phase.iter().zip(x).map(|(a, b)| (a * b).abs()).sum();
        out.push(phase + self.phase0.abs());
        Ok(out)
    }

    /// Whether the update `dx` that gave `x`, and the residual there, are at the rounding
    /// floor, where the absolute tolerances of `opts` may be out of reach: a long period,
    /// whose last place is above `tol_x`, or a system next to a Hopf point.
    fn at_rounding_floor(
        &mut self,
        x: &[f64],
        dx: &[f64],
        opts: &Options,
    ) -> Result<bool, EngineError> {
        Ok(dx
            .iter()
            .zip(x)
            .all(|(d, v)| at_floor(*d, opts.tol_x, NEWTON_FLOOR, *v))
            && self.residual_floor(x, opts.tol_f, NEWTON_FLOOR)?)
    }

    /// Whether every row of the residual at x is at most `tol_f` or at the rounding floor
    /// `c` eps of the size of its terms.
    fn residual_floor(&mut self, x: &[f64], tol_f: f64, c: f64) -> Result<bool, EngineError> {
        let mut f = vec![0.0; self.dim() - 1];
        self.residual(x, &mut f)?;
        let size = self.row_scale(x)?;
        Ok(f.iter().zip(&size).all(|(r, s)| at_floor(*r, tol_f, c, *s)))
    }

    /// Replaces the mesh, with `uref` on the new mesh as the reference of the phase
    /// condition.
    pub(crate) fn set_mesh(&mut self, mesh: Vec<f64>, uref: &[f64]) {
        self.mesh = mesh;
        self.set_reference(uref);
    }

    /// The eigenfunction of the multiplier closest to -1 at x, at the base points, and that
    /// multiplier. It solves the linearized collocation equations with T and the extras held,
    /// from the eigenvector w of the monodromy matrix with 2-norm 1 at tau = 0, so it ends
    /// at mu w. `BadProblem` when that multiplier is not real.
    ///
    /// A matrix with a large entry holds neither mu nor w, and a solve from tau = 0 lets their
    /// errors grow along the cycle. So mu comes from the intervals then, and where the
    /// eigenfunction of the above is not antiperiodic it comes from `antiperiodic`.
    pub(crate) fn pd_eigenfunction(&mut self, x: &[f64]) -> Result<(Vec<f64>, f64), EngineError> {
        let n = self.model.n();
        let mono = self.monodromy(x)?;
        if !large_entry(&mono) {
            return self.eigenfunction_from_start(&mono);
        }
        // Read before the solve below factors the blocks anew.
        let intervals = self.interval_multipliers();
        let found = self.eigenfunction_from_start(&mono);
        let holds = found.as_ref().is_ok_and(|(psi, mu)| {
            let end = &psi[psi.len() - n..];
            let off = |(a, b): (&f64, &f64)| (a - mu * b).abs() <= PD_END;
            (mu + 1.0).abs() <= PD_END && end.iter().zip(psi).all(off)
        });
        let dist = |z: &(f64, f64)| (z.0 + 1.0).hypot(z.1);
        let mu = intervals.and_then(|v| v.into_iter().min_by(|a, b| dist(a).total_cmp(&dist(b))));
        match mu {
            // The product is off by the rounding of its largest entry, in mu as well.
            Some((re, 0.0)) => match found {
                Ok((psi, _)) if holds => Ok((psi, re)),
                found => self.antiperiodic().map(|psi| (psi, re)).or(found),
            },
            _ => found,
        }
    }

    /// `pd_eigenfunction` for the matrix `mono` of the blocks, run from tau = 0.
    fn eigenfunction_from_start(&mut self, mono: &[f64]) -> Result<(Vec<f64>, f64), EngineError> {
        let n = self.model.n();
        let eigs = eigenvalues(mono, n)?;
        let dist = |z: &(f64, f64)| (z.0 + 1.0).hypot(z.1);
        let Some(&(re, im)) = eigs.iter().min_by(|a, b| dist(a).total_cmp(&dist(b))) else {
            return Err(EngineError::BadProblem("the model has no variables".into()));
        };
        if im.abs() > 1e-12 * re.abs().max(1.0) {
            return Err(EngineError::BadProblem(format!(
                "the multiplier closest to -1 is {re} + {im}i, which is not real; start \
                 from a PD point"
            )));
        }
        let (w, _) = eigvec(mono, n, (re, 0.0))?;
        let (dim, k, ext) = (self.dim(), self.k(), self.profile_len());
        let mut bc = try_zeros(boundary_len(n, k))?;
        for c in 0..n {
            bc[c + n * c] = 1.0;
        }
        let mut border = try_zeros(dim.checked_mul(k))?;
        for r in 0..k {
            border[r + k * (ext + r)] = 1.0;
        }
        let mut rhs = vec![0.0; dim];
        let top = self.ntst * n * self.basis.m();
        rhs[top..top + n].copy_from_slice(&w);
        let mut sol = vec![0.0; dim];
        let sys = BlockSystem {
            blocks: &self.blocks,
            bc: &bc,
            border: &border,
        };
        self.condensed = false;
        self.condenser.solve(&sys, &rhs, &mut sol, self.parallel)?;
        sol.truncate(ext);
        Ok((sol, re))
    }

    /// The solution of the linearized collocation equations with T and the extras held and
    /// v(1) = -v(0), for a multiplier -1 of the blocks: the bordered problem with a generic
    /// column in the periodicity rows and a generic row, as in `normal`. Unlike a solve from
    /// tau = 0 it does not amplify along a large multiplier.
    fn antiperiodic(&mut self) -> Result<Vec<f64>, EngineError> {
        let (n, m, k) = (self.model.n(), self.basis.m(), self.k());
        let shape = CondenseShape::new(n, m, self.ntst, 1)?;
        let ext = self.profile_len();
        // Each interval block without its columns of the extras but one column of zeros.
        let kept = n * m * (n * (m + 1));
        let wide = kept + n * m * k;
        let mut blocks = try_zeros(self.ntst.checked_mul(kept + n * m))?;
        for (to, from) in blocks
            .chunks_exact_mut(kept + n * m)
            .zip(self.blocks.chunks_exact(wide))
        {
            to[..kept].copy_from_slice(&from[..kept]);
        }
        let mut bc = try_zeros(boundary_len(n, 1))?;
        for c in 0..n {
            bc[c + n * c] = 1.0;
            bc[c + n * (n + c)] = 1.0;
        }
        bc[2 * n * n..].copy_from_slice(&weyl(n, SQRT_2));
        let mut border = weyl(ext, GOLDEN);
        border.push(0.0);
        let mut rhs = try_zeros(Some(ext + 1))?;
        rhs[ext] = 1.0;
        let mut sol = try_zeros(Some(ext + 1))?;
        let sys = BlockSystem {
            blocks: &blocks,
            bc: &bc,
            border: &border,
        };
        Condenser::new(shape)?.solve(&sys, &rhs, &mut sol, self.parallel)?;
        sol.truncate(ext);
        Ok(sol)
    }
}

/// Length of the n by 2n + k boundary block, `None` when it does not fit in `usize`.
pub(super) fn boundary_len(n: usize, k: usize) -> Option<usize> {
    n.checked_mul(2)
        .and_then(|c| c.checked_add(k))
        .and_then(|c| c.checked_mul(n))
}

impl Problem for CycleProblem<'_> {
    fn dim(&self) -> usize {
        self.profile_len() + self.k()
    }

    /// The collocation, periodicity and phase rows. With k > 2 the rows after them are
    /// left to the curve.
    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let (n, m) = (self.model.n(), self.basis.m());
        let nm = n * m;
        let period = self.read_extras(x);
        self.fill_evals(x, HAVE_F)?;
        for j in 0..self.ntst {
            let h = self.mesh[j + 1] - self.mesh[j];
            let base = &x[j * nm..j * nm + n * (m + 1)];
            for i in 0..m {
                let k = j * m + i;
                let f = &self.evals.f[k * n..(k + 1) * n];
                for c in 0..n {
                    let du: f64 = (0..=m)
                        .map(|l| self.basis.derivative_at_node(i, l) * base[l * n + c])
                        .sum();
                    out[j * nm + i * n + c] = du - h * period * f[c];
                }
            }
        }
        let top = self.ntst * nm;
        let last = (self.points() - 1) * n;
        for c in 0..n {
            out[top + c] = x[c] - x[last + c];
        }
        let dot: f64 = self.phase.iter().zip(x).map(|(a, b)| a * b).sum();
        out[top + n] = dot - self.phase0;
        let (n, m) = (self.model.n(), self.basis.m());
        if let Some(e) = passed_through_zero(n, m, &self.mesh, x, &self.last) {
            self.modes |= CROSSED;
            return Err(e);
        }
        Ok(())
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.assemble(x)?;
        let dim = self.dim();
        if out.len() == (dim - 1) * dim {
            self.write_dense(out);
        } else if !out.is_empty() {
            return Err(EngineError::BadProblem("jacobian: wrong length".into()));
        }
        Ok(())
    }

    fn jacobian_len(&self) -> usize {
        0
    }

    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        self.refined = None;
        if self.modes & GATE == 0 {
            // A curve of cycles, which checks no multiplier.
            let mono = self.monodromy(x)?;
            self.refined = self.replacement(&mono);
            return Ok(Some(mono));
        }
        self.condense(x)?;
        // A planar cycle has its determinant checked in `gate`, and the Gauss rule says
        // nothing across a jump or a kink.
        let check = self.model.n() > 2 && self.modes & ROUGH == 0 && {
            let period = self.read_extras(x);
            self.fill_evals(x, HAVE_J)?;
            self.orbit(period).can_be_fast()
        };
        let mono = if check {
            self.condenser.monodromy_keeping(&mut self.transfers)?
        } else {
            self.transfers.clear();
            self.condenser.monodromy()?
        };
        self.gate(x, mono)
    }

    fn refine_eigenvalues(
        &mut self,
        _x: &[f64],
        eigs: &mut [(f64, f64)],
    ) -> Result<(), EngineError> {
        if let Some(values) = self.refined.take()
            && values.len() == eigs.len()
        {
            eigs.copy_from_slice(&values);
        }
        Ok(())
    }

    fn ep_tests(&self) -> bool {
        false
    }

    /// Componentwise, so it is the same for the scaled unknowns of `Scaled`.
    fn floor_step(&self, x: &[f64], dx: &[f64], tol_x: f64) -> bool {
        dx.iter()
            .zip(x)
            .all(|(d, v)| at_floor(*d, tol_x, CORRECTOR_FLOOR, *v))
    }

    fn floor_residual(&mut self, x: &[f64], tol_f: f64) -> Result<bool, EngineError> {
        self.residual_floor(x, tol_f, CORRECTOR_FLOOR)
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        &CYCLE_LABELS
    }

    /// LPC is the alpha component of the tangent. PD is the product of mu + 1 and NS the
    /// product of mu_i mu_j - 1 over i < j, both over the nontrivial multipliers (SPEC §7).
    /// Both products are real, because the nontrivial multipliers come in conjugate pairs.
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

    /// The NS product also vanishes when two real multipliers have product 1, a neutral
    /// saddle cycle. The zero is an NS point only when the pair closest to product 1 is a
    /// complex pair.
    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        if i != 2 {
            return CYCLE_LABELS.get(i).copied();
        }
        nearest_pair_is_complex(&nontrivial(eigs)).then_some("NS")
    }

    fn crossing_ok(&self, i: usize, a: f64, b: f64) -> bool {
        // `noise_bracket`, asked next about the same step, decides.
        if i == 0 {
            self.lpc_size.set(a.abs().max(b.abs()));
        }
        true
    }

    /// At a fold of cycles one real multiplier passes 1, so their number above 1 changes
    /// by one. A step without such a change is rounding noise when its LPC test is flat, or
    /// when it is small and a multiplier at both ends is 1 to rounding. So is a flat step
    /// without multipliers.
    fn noise_bracket(&self, i: usize, a: &[(f64, f64)], b: &[(f64, f64)]) -> bool {
        // Whether a multiplier is 1 to rounding (a double one can split into a complex
        // pair), and whether an odd number of real ones is above 1.
        const AT_ONE: u8 = 1;
        const ODD: u8 = 2;
        let sides = |eigs: &[(f64, f64)]| {
            let trivial = trivial_error(eigs);
            nontrivial(eigs).iter().fold(0_u8, |bits, m| {
                if at_one((m.0 - 1.0).hypot(m.1), trivial) {
                    bits | AT_ONE
                } else {
                    bits ^ (ODD * u8::from(m.1 == 0.0 && m.0 > 1.0))
                }
            })
        };
        if i != 0 {
            return false;
        }
        if self.modes & (GATE | ROUGH) == GATE && self.states() == 2 {
            let side = far_side(a, FAR);
            if side != 0 && side == far_side(b, FAR) {
                self.far_dropped.set(true);
                return true;
            }
        }
        let size = self.lpc_size.get();
        if a.is_empty() || b.is_empty() {
            return size <= LPC_FLOOR;
        }
        let (a, b) = (sides(a), sides(b));
        (a ^ b) & ODD == 0
            && (size <= LPC_FLOOR || (a & b & AT_ONE != 0 && size <= LPC_FLOOR_AT_ONE))
    }

    fn accept(&mut self, x: &[f64]) -> Result<(), EngineError> {
        let k = self.profile_len();
        self.set_reference(&x[..k]);
        if self.modes & ENDS_AT_ZERO != 0 {
            let size = self.mean_free_product(x, x);
            // A branch that moves away from zero again has not ended there.
            if !self.last.is_empty() && size > self.mean_free_product(&self.last, &self.last) {
                self.modes &= !CROSSED;
            }
            self.largest = self.largest.max(size);
            // Squares of amplitudes: a quarter is half the amplitude.
            self.modes &= !SHRUNK;
            self.modes |= SHRUNK * u8::from(size < 0.25 * self.largest);
        }
        self.keep_last(&x[..k]);
        Ok(())
    }

    /// The N + 1 mesh points.
    fn mesh(&self) -> Vec<f64> {
        self.mesh.clone()
    }

    /// Moves the mesh every `adapt_every` accepted points and after a failed corrector,
    /// at most once per point, and interpolates the orbit part of x and v onto it. The
    /// interpolated x becomes the reference of the phase condition.
    fn adapt(&mut self, x: &mut [f64], v: &mut [f64], failed: bool) -> bool {
        if !failed {
            self.adapted_here = false;
            self.since += 1;
        }
        let due = if failed {
            !self.adapted_here
        } else {
            self.since >= self.adapt_every
        };
        if self.adapt_every == 0 || !due {
            return false;
        }
        self.since = 0;
        self.adapted_here = true;
        let n = self.model.n();
        let k = self.profile_len();
        let Some(new) = mesh::new_mesh(&self.basis, n, &self.mesh, &x[..k], self.periodic) else {
            return false;
        };
        let m = self.basis.m();
        // Without the memory for the new orbit, the mesh stays.
        let (Ok(xu), Ok(vu)) = (
            mesh::interpolate(&self.basis, n, &self.mesh, &new, m, &x[..k]),
            mesh::interpolate(&self.basis, n, &self.mesh, &new, m, &v[..k]),
        ) else {
            return false;
        };
        x[..k].copy_from_slice(&xu);
        v[..k].copy_from_slice(&vu);
        self.mesh = new;
        self.set_reference(&x[..k]);
        if !self.last.is_empty() {
            self.keep_last(&x[..k]);
        }
        true
    }

    /// Solves with the condensation solver, with `border` as the last border row. The
    /// determinant is not computed, so the result is NaN.
    fn bordered_solve(
        &mut self,
        _jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        let (dim, k) = (self.dim(), self.k());
        if border.len() != dim || rhs.len() != dim || sol.len() != dim {
            return Err(EngineError::BadProblem(
                "bordered_solve: wrong lengths".into(),
            ));
        }
        for (q, v) in border.iter().enumerate() {
            self.border[k - 1 + k * q] = *v;
        }
        let sys = BlockSystem {
            blocks: &self.blocks,
            bc: &self.bc,
            border: &self.border,
        };
        self.condensed = false;
        self.condenser.solve(&sys, rhs, sol, self.parallel)?;
        self.condensed = true;
        Ok(f64::NAN)
    }
}

/// The integral of <a - mean a, b - mean b> over [0, 1] for the orbits in `a` and `b`, `n`
/// states at the `m` points of each interval of `mesh`, with the base points weighted by their
/// share of the mesh. Between an orbit and the last accepted one it is negative when the
/// amplitude went through zero and the orbit came out half a period later.
pub(crate) fn mean_free_product(n: usize, m: usize, mesh: &[f64], a: &[f64], b: &[f64]) -> f64 {
    let mut total = 0.0;
    for c in 0..n {
        let (mut uv, mut u, mut v) = (0.0, 0.0, 0.0);
        for j in 0..mesh.len() - 1 {
            let w = (mesh[j + 1] - mesh[j]) / m as f64;
            for l in 0..m {
                let q = (j * m + l) * n + c;
                uv += w * a[q] * b[q];
                u += w * a[q];
                v += w * b[q];
            }
        }
        total += uv - u * v;
    }
    total
}

/// The error of a trial orbit `x` whose amplitude went through zero since the accepted orbit
/// `last`, as at a Hopf point where the branch ends; `None` when it did not, and when there is
/// no accepted orbit yet. The unknowns after the orbit in `x` are not read.
pub(crate) fn passed_through_zero(
    n: usize,
    m: usize,
    mesh: &[f64],
    x: &[f64],
    last: &[f64],
) -> Option<EngineError> {
    (!last.is_empty() && mean_free_product(n, m, mesh, x, last) < 0.0)
        .then(|| EngineError::NotFinite("the orbit passed through zero amplitude".into()))
}

/// Names of the cycle test functions, in the order of `Point::codim2` on a cycle branch.
pub const CYCLE_LABELS: [&str; 3] = ["LPC", "PD", "NS"];

/// Inf-norm that propagates NaN.
fn norm_inf(v: &[f64]) -> f64 {
    v.iter().fold(0.0, |m, x| {
        if m.is_nan() || x.is_nan() {
            f64::NAN
        } else {
            m.max(x.abs())
        }
    })
}

/// Newton's method on the collocation equations at the parameters of `setup`, for the
/// orbit and the period, from `setup.profile` and `setup.period`. Uses the tolerances and
/// the iteration cap of the corrector. When every iteration has failed them, the last
/// iterate is accepted if it is at the rounding floor (`NEWTON_FLOOR`); gives
/// `NewtonFailed` otherwise. The multipliers are the eigenvalues of the monodromy matrix
/// at the solution.
pub fn periodic_orbit(
    model: &mut dyn ModelEval,
    setup: &CycleSetup,
    opts: &Options,
) -> Result<PeriodicOrbit, EngineError> {
    let mut p = CycleProblem::new(model, setup)?;
    let dim = p.dim();
    let mut x = setup.profile.clone();
    x.push(setup.period);
    x.push(setup.params[setup.free]);
    // The last row fixes alpha: d alpha = 0.
    let mut fix = vec![0.0; dim];
    fix[dim - 1] = 1.0;
    let mut f = vec![0.0; dim - 1];
    let mut rhs = vec![0.0; dim];
    let mut dx = vec![0.0; dim];
    let mut res = f64::INFINITY;
    for it in 1..=opts.max_newton {
        p.residual(&x, &mut f)?;
        p.jacobian(&x, &mut [])?;
        for (r, v) in rhs.iter_mut().zip(&f) {
            *r = -v;
        }
        p.bordered_solve(&[], &fix, &rhs, &mut dx)?;
        for (xi, d) in x.iter_mut().zip(&dx) {
            *xi += d;
        }
        p.residual(&x, &mut f)?;
        res = norm_inf(&f);
        if norm_inf(&dx) <= opts.tol_x && res <= opts.tol_f {
            return solution(p, x, it);
        }
    }
    if res.is_finite() && p.at_rounding_floor(&x, &dx, opts)? {
        return solution(p, x, opts.max_newton);
    }
    Err(EngineError::NewtonFailed {
        iters: opts.max_newton,
        residual: res,
    })
}

/// The result of `periodic_orbit` at the solution `x`.
fn solution(
    mut p: CycleProblem<'_>,
    mut x: Vec<f64>,
    newton_iters: usize,
) -> Result<PeriodicOrbit, EngineError> {
    let mut multipliers = eigenvalues(&p.monodromy(&x)?, p.model.n())?;
    let dist = |z: &(f64, f64)| (z.0 - 1.0).hypot(z.1);
    multipliers.sort_by(|a, b| dist(a).total_cmp(&dist(b)));
    x.truncate(x.len() - 1);
    let period = x.pop().unwrap_or(f64::NAN);
    Ok(PeriodicOrbit {
        u: x,
        period,
        mesh: p.mesh.clone(),
        multipliers,
        newton_iters,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Evaluator, build};
    use pc_ode::{FsLoader, SourceMap, load};
    use std::cell::Cell;
    use std::f64::consts::PI;
    use std::path::Path;
    use std::rc::Rc;

    /// Forwards to a model and counts the entry calls.
    struct Counting {
        inner: Box<dyn ModelEval>,
        calls: Rc<Cell<usize>>,
    }

    impl ModelEval for Counting {
        fn n(&self) -> usize {
            self.inner.n()
        }
        fn n_p(&self) -> usize {
            self.inner.n_p()
        }
        fn eval(
            &mut self,
            kind: &EntryKind,
            x: &[f64],
            p: &[f64],
            v: &[f64],
            out: &mut [f64],
        ) -> Result<(), EngineError> {
            self.calls.set(self.calls.get() + 1);
            self.inner.eval(kind, x, p, v, out)
        }
    }

    const NTST: usize = 4;
    const NCOL: usize = 3;
    /// F, F_u and F_p at each of the N m collocation points.
    const PER_ASSEMBLY: usize = 3 * NTST * NCOL;

    fn counting_model() -> (Counting, Rc<Cell<usize>>) {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/models/hopf_c.ode");
        let mut map = SourceMap::new();
        let mut loader = FsLoader::new();
        let top = loader.load_top(&mut map, &path).unwrap();
        let loaded = load(top, &mut map, &mut loader);
        let inner = build(&loaded.expanded, &loaded.info, Evaluator::Jit).unwrap();
        let calls = Rc::new(Cell::new(0));
        (
            Counting {
                inner,
                calls: calls.clone(),
            },
            calls,
        )
    }

    /// A generic point near the circle of radius 0.7, with the setup of a problem on it.
    fn setup_and_x() -> (CycleSetup, Vec<f64>) {
        let nm = NTST * NCOL;
        let profile: Vec<f64> = (0..=nm)
            .flat_map(|k| {
                let th = 2.0 * PI * k as f64 / nm as f64;
                let r = 0.7 + 0.1 * (3.0 * th).sin();
                [r * th.cos(), r * th.sin()]
            })
            .collect();
        let setup = CycleSetup::new(0, vec![0.4, -1.0], NTST, NCOL, profile, 6.1);
        let mut x = setup.profile.clone();
        x.push(setup.period);
        x.push(setup.params[setup.free]);
        (setup, x)
    }

    fn bits(v: &[f64]) -> Vec<u64> {
        v.iter().map(|a| a.to_bits()).collect()
    }

    #[test]
    fn the_monodromy_after_the_jacobian_at_the_same_x_runs_no_model_entry() {
        let (mut model, calls) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        p.jacobian(&x, &mut []).unwrap();
        assert_eq!(calls.get(), PER_ASSEMBLY);
        let cached = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(
            calls.get(),
            PER_ASSEMBLY,
            "the blocks at x were assembled twice"
        );

        // The same matrix, bit for bit, as from a problem that never assembled before.
        let (mut fresh_model, _) = counting_model();
        let mut fresh = CycleProblem::new(&mut fresh_model, &setup).unwrap();
        let direct = fresh.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(bits(&cached), bits(&direct));
    }

    #[test]
    fn another_x_assembles_again() {
        let (mut model, calls) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        p.jacobian(&x, &mut []).unwrap();
        // One bit in the profile, in the period and in the parameter each.
        for i in [0, x.len() - 2, x.len() - 1] {
            let before = calls.get();
            let mut y = x.clone();
            y[i] = f64::from_bits(y[i].to_bits() + 1);
            p.jacobian(&y, &mut []).unwrap();
            assert_eq!(calls.get(), before + PER_ASSEMBLY, "unknown {i}");
            // And back: the blocks of x are gone, so x assembles again.
            let before = calls.get();
            p.jacobian(&x, &mut []).unwrap();
            assert_eq!(calls.get(), before + PER_ASSEMBLY, "unknown {i}, back");
        }
    }

    #[test]
    fn a_new_mesh_assembles_again_and_gives_the_blocks_of_that_mesh() {
        let (mut model, calls) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        p.jacobian(&x, &mut []).unwrap();
        let mut mesh: Vec<f64> = (0..=NTST).map(|j| j as f64 / NTST as f64).collect();
        mesh[1] = 0.2;
        mesh[3] = 0.8;
        let k = p.profile_len();
        p.set_mesh(mesh.clone(), &x[..k]);
        let before = calls.get();
        p.jacobian(&x, &mut []).unwrap();
        assert_eq!(calls.get(), before + PER_ASSEMBLY);

        let (mut fresh_model, _) = counting_model();
        let mut fresh = CycleProblem::new(&mut fresh_model, &setup).unwrap();
        fresh.set_mesh(mesh, &x[..k]);
        fresh.jacobian(&x, &mut []).unwrap();
        assert_eq!(bits(p.blocks()), bits(fresh.blocks()));
    }

    /// A border row and a right-hand side that are not special to the problem.
    fn border_and_rhs(dim: usize) -> (Vec<f64>, Vec<f64>) {
        let at = |i: usize, a: usize| ((i * a + 3) % 11) as f64 - 5.0;
        (
            (0..dim).map(|i| at(i, 7)).collect(),
            (0..dim).map(|i| at(i, 5)).collect(),
        )
    }

    /// The monodromy matrix of a problem that never solved or condensed anything.
    fn fresh_monodromy(setup: &CycleSetup, x: &[f64]) -> Vec<f64> {
        let (mut model, _) = counting_model();
        let mut fresh = CycleProblem::new(&mut model, setup).unwrap();
        fresh.state_jacobian(x).unwrap().unwrap()
    }

    #[test]
    fn the_monodromy_after_a_bordered_solve_at_the_same_x_condenses_nothing_more() {
        let (mut model, _) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        let dim = p.dim();
        let (border, rhs) = border_and_rhs(dim);
        let mut sol = vec![0.0; dim];
        p.jacobian(&x, &mut []).unwrap();
        p.bordered_solve(&[], &border, &rhs, &mut sol).unwrap();
        let runs = p.condense_runs;
        let kept = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs, "the intervals were condensed twice");
        assert_eq!(bits(&kept), bits(&fresh_monodromy(&setup, &x)));
        // The monodromy leaves its own condensation for the next one.
        let again = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs);
        assert_eq!(bits(&again), bits(&kept));
    }

    #[test]
    fn a_solve_at_another_x_leaves_no_intervals_for_the_monodromy() {
        let (mut model, _) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        let dim = p.dim();
        let (border, rhs) = border_and_rhs(dim);
        let mut sol = vec![0.0; dim];
        p.jacobian(&x, &mut []).unwrap();
        p.bordered_solve(&[], &border, &rhs, &mut sol).unwrap();
        let mut y = x.clone();
        y[1] += 1e-3;
        p.jacobian(&y, &mut []).unwrap();
        let runs = p.condense_runs;
        let at_y = p.state_jacobian(&y).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs + 1, "stale intervals were reused");
        assert_eq!(bits(&at_y), bits(&fresh_monodromy(&setup, &y)));
        // Back at x: its blocks are gone, so its intervals are too.
        let at_x = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs + 2);
        assert_eq!(bits(&at_x), bits(&fresh_monodromy(&setup, &x)));
    }

    #[test]
    fn a_new_mesh_leaves_no_intervals_for_the_monodromy() {
        let (mut model, _) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        let dim = p.dim();
        let (border, rhs) = border_and_rhs(dim);
        let mut sol = vec![0.0; dim];
        p.jacobian(&x, &mut []).unwrap();
        p.bordered_solve(&[], &border, &rhs, &mut sol).unwrap();
        let mut mesh: Vec<f64> = (0..=NTST).map(|j| j as f64 / NTST as f64).collect();
        mesh[2] = 0.45;
        let k = p.profile_len();
        p.set_mesh(mesh.clone(), &x[..k]);
        let runs = p.condense_runs;
        let on_mesh = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs + 1);

        let (mut model, _) = counting_model();
        let mut fresh = CycleProblem::new(&mut model, &setup).unwrap();
        fresh.set_mesh(mesh, &x[..k]);
        let direct = fresh.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(bits(&on_mesh), bits(&direct));
    }

    #[test]
    fn a_failed_solve_leaves_no_intervals_for_the_monodromy() {
        let (mut model, _) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        let dim = p.dim();
        let (border, rhs) = border_and_rhs(dim);
        let mut sol = vec![0.0; dim];
        p.jacobian(&x, &mut []).unwrap();
        p.bordered_solve(&[], &border, &rhs, &mut sol).unwrap();
        let mut bad = rhs.clone();
        bad[0] = f64::NAN;
        assert!(p.bordered_solve(&[], &border, &bad, &mut sol).is_err());
        let runs = p.condense_runs;
        let after = p.state_jacobian(&x).unwrap().unwrap();
        assert_eq!(p.condense_runs, runs + 1);
        assert_eq!(bits(&after), bits(&fresh_monodromy(&setup, &x)));
    }

    #[test]
    fn a_failed_assembly_leaves_nothing_to_reuse() {
        let (mut model, calls) = counting_model();
        let (setup, x) = setup_and_x();
        let mut p = CycleProblem::new(&mut model, &setup).unwrap();
        p.jacobian(&x, &mut []).unwrap();
        // A NaN in the profile makes the model refuse its output part way through.
        let mut bad = x.clone();
        bad[0] = f64::NAN;
        assert!(p.jacobian(&bad, &mut []).is_err());
        let before = calls.get();
        p.jacobian(&x, &mut []).unwrap();
        assert_eq!(calls.get(), before + PER_ASSEMBLY);
    }
}
