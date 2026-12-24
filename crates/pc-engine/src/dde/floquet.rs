//! Floquet multipliers of a periodic orbit of a delay equation (SPEC section 8m).
//!
//! The variational equation `v' = A(t) v + sum_k J_k(t) v(t - tau_k)` is written for the
//! history segment on `[-tau_max, 0]`, which is stored by its values at Chebyshev extreme
//! points. That turns it into an ODE `W' = G(t) W` of dimension `n (nhist + 1)`. Its rows for
//! the history are constant, and they are stiff where a mesh interval of the orbit is long
//! against a delay. So the matrix `Phi(T)` of the ODE is built on the mesh intervals of the
//! orbit with the Radau IIA method with `ncol + 2` stages, which is L-stable (Hairer and
//! Wanner, Solving Ordinary Differential Equations II, section IV.5). Its eigenvalues are the
//! multipliers, and it has none that the history does not have. A second matrix is built with
//! the Gauss method at the collocation points of the orbit, which keeps the multiplier 1 of a
//! resolved orbit to rounding; where an eigenvalue of it lies close to one of the first, the
//! multiplier takes its value ([`refine`]). The history unknowns are eliminated from the
//! stage equations: their matrix depends on the step size only, and what remains for one
//! interval has order `n` times the number of stages.
//!
//! The formulation is my own derivation; it is checked against a numerical oracle and closed
//! forms in the tests, not against a published formula.

use super::balance::radius;
use super::cycle::{DdeCycleSetup, DdeCycleStart, check_mesh, check_profile, check_setup, locate};
use super::eq::time_of;
use super::nodes::Nodes;
use crate::cycle::{CollocationBasis, try_zeros};
use crate::error::EngineError;
use crate::model::DdeModel;
use pc_ir::EntryKind;
use pc_linalg::Lu;
use pc_linalg::eigenvalues;
use std::sync::atomic::{AtomicBool, Ordering};

/// Largest `ncol n (nhist + 1)`. It bounds the time and the memory of one mesh interval: the
/// largest matrix, that of the history, has order `(ncol + 2) nhist` and needs 32 MB at most.
const MAX_STAGE: usize = 1000;

/// A multiplier of the Radau matrix with a modulus above this takes the value of the Gauss
/// matrix where one lies within [`REFINE_DISTANCE`] of its modulus. Below it the two methods
/// need not agree on anything, and the Radau value is kept.
const REFINE_FLOOR: f64 = 0.01;
/// See [`REFINE_FLOOR`].
const REFINE_DISTANCE: f64 = 0.05;

/// How many history nodes to use and how many multipliers to keep. There is no default for
/// either.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeFloquetOptions {
    /// The history is stored at `nhist + 1` Chebyshev points, `nhist >= 1`.
    pub nhist: usize,
    /// How many multipliers to return, `1 <= count <= n (nhist + 1)`.
    pub count: usize,
}

/// The multipliers of one orbit.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeFloquet {
    /// `(re, im)` pairs, largest modulus first, `count` of them. A cut can split a
    /// conjugate pair.
    pub multipliers: Vec<(f64, f64)>,
    /// `min |mu - 1|` over all `n (nhist + 1)` multipliers. The multiplier 1 always exists
    /// for a periodic orbit, so this measures the discretization error.
    pub trivial_error: f64,
    /// Set by [`floquet_multipliers`] when the history of `nhist + 1` points is too coarse
    /// for the delay terms, so that the multipliers may be wrong (SPEC section 8m).
    pub warning: Option<String>,
}

/// The warning of [`DdeFloquet::warning`] for the history reach `z`; `None` when the history
/// of `nhist + 1` points can follow the oscillations that the delay terms allow.
pub(super) fn history_warning(z: f64, nhist: usize) -> Option<String> {
    (z > nhist as f64).then(|| {
        format!(
            "the delay terms are strong for NHist = {nhist}: the stored history is too \
             coarse, so the multipliers may be wrong and false ones may appear, also above \
             1; compare with an NHist of at least {:.0}",
            z.ceil()
        )
    })
}

/// The largest magnitudes of `df/du` and of the columns `df/du(t - tau_k)` over the stage
/// points of an orbit.
struct Magnitudes {
    now: Vec<f64>,
    lag: Vec<f64>,
}

impl Magnitudes {
    /// `rho(B) tau_max / 2`, with `B` the magnitudes of the delay terms and of the other
    /// couplings between the states that take part in a delayed loop. A mode that grows or
    /// holds turns at most `rho(B)` radians per unit of time, and `rho(B)` does not depend on
    /// the units of the states.
    fn reach(&self, states: &[usize], tau_max: f64, n: usize) -> f64 {
        let mut b = vec![0.0; n * n];
        for r in 0..n {
            for c in 0..n {
                if r != c {
                    b[r * n + c] = self.now[r + n * c];
                }
            }
        }
        // The states whose equation has a delay term, by rows.
        let mut fed = vec![false; n];
        for (k, &s) in states.iter().enumerate() {
            for r in 0..n {
                let v = self.lag[r + n * k];
                b[r * n + s] += v;
                fed[r] |= v > 0.0 && n > 64;
            }
        }
        if n <= 64 {
            keep_delayed_loops(&mut b, states, &self.lag, n);
        }
        0.5 * tau_max * radius(&b, n)
    }
}

/// Zeroes the entries of `b` (n by n, row-major, `n <= 64`) outside the strongly connected
/// parts that hold a delay term: a loop without one does not use the history.
fn keep_delayed_loops(b: &mut [f64], states: &[usize], lag: &[f64], n: usize) {
    // Bit c of reach[r]: the equation of r depends on state c, over any chain.
    let mut reach: Vec<u64> = (0..n)
        .map(|r| (0..n).fold(0, |m, c| m | u64::from(b[r * n + c] > 0.0) << c))
        .collect();
    for k in 0..n {
        let via = reach[k];
        for row in &mut reach {
            if *row >> k & 1 == 1 {
                *row |= via;
            }
        }
    }
    // Bit c of part[r]: r and c depend on each other.
    let part: Vec<u64> = (0..n)
        .map(|r| (0..n).fold(0, |m, c| m | (reach[r] >> c & reach[c] >> r & 1) << c))
        .collect();
    let mut delayed = 0_u64;
    for (k, &s) in states.iter().enumerate() {
        for r in 0..n {
            if lag[r + n * k] > 0.0 && part[r] >> s & 1 == 1 {
                delayed |= part[r];
            }
        }
    }
    for r in 0..n {
        for c in 0..n {
            if (part[r] >> c & delayed >> r & 1) == 0 {
                b[r * n + c] = 0.0;
            }
        }
    }
}

/// The checks on `options` that do not need the orbit: the model has a delay, `nhist >= 1`,
/// the stage system fits in [`MAX_STAGE`] unknowns and `1 <= count <= d`. `n` is the number of
/// states. Returns `d = n (nhist + 1)`.
pub(super) fn check_floquet(
    model: &DdeModel,
    setup: &DdeCycleSetup,
    n: usize,
    options: &DdeFloquetOptions,
) -> Result<usize, EngineError> {
    if model.delays.is_empty() {
        return Err(EngineError::BadProblem(
            "the model has no delay; a periodic orbit of an ODE has no history to follow".into(),
        ));
    }
    let nhist = options.nhist;
    if nhist < 1 {
        return Err(EngineError::BadProblem("nhist must be at least 1".into()));
    }
    let mm = setup.ncol;
    let d = nhist
        .checked_add(1)
        .and_then(|p| p.checked_mul(n))
        .filter(|&d| d.checked_mul(mm).is_some_and(|s| s <= MAX_STAGE))
        .ok_or_else(|| {
            EngineError::BadProblem(format!(
                "ncol = {mm}, nhist = {nhist} and n = {n} give a stage system of more than \
                 {MAX_STAGE} unknowns"
            ))
        })?;
    if options.count < 1 || options.count > d {
        return Err(EngineError::BadProblem(format!(
            "count = {}; it must be between 1 and {d} = n (nhist + 1)",
            options.count
        )));
    }
    Ok(d)
}

/// The summary of all `d` multipliers: `trivial_error` over all of them, then the leading
/// `count` by modulus. Empty input (an eigenvalue computation that failed along a branch) gives
/// no multipliers and a NaN `trivial_error`.
pub(super) fn summarize(mut all: Vec<(f64, f64)>, count: usize) -> DdeFloquet {
    if all.is_empty() {
        return DdeFloquet {
            multipliers: all,
            trivial_error: f64::NAN,
            warning: None,
        };
    }
    let trivial_error = all
        .iter()
        .map(|&(re, im)| (re - 1.0).hypot(im))
        .fold(f64::INFINITY, f64::min);
    all.sort_by(|a, b| b.0.hypot(b.1).total_cmp(&a.0.hypot(a.1)));
    all.truncate(count);
    DdeFloquet {
        multipliers: all,
        trivial_error,
        warning: None,
    }
}

/// The Floquet multipliers of the orbit `cycle` of the model at `setup.params`. The profile
/// need not solve the collocation system exactly, but the result only means something for a
/// solution.
pub fn floquet_multipliers(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    cycle: &DdeCycleStart,
    options: &DdeFloquetOptions,
    cancel: &AtomicBool,
) -> Result<DdeFloquet, EngineError> {
    let mut reach = 0.0;
    let (phi, d) = monodromy_noting(model, setup, cycle, options, None, cancel, &mut reach)?;
    let mut all = eigenvalues(&phi, d)?;
    refine(model, setup, cycle, options, None, cancel, &mut all)?;
    let mut found = summarize(all, options.count);
    found.warning = history_warning(reach, options.nhist);
    Ok(found)
}

/// [`monodromy_on`] on the uniform mesh.
#[cfg(test)]
pub(super) fn monodromy(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    cycle: &DdeCycleStart,
    options: &DdeFloquetOptions,
    cancel: &AtomicBool,
) -> Result<(Vec<f64>, usize), EngineError> {
    monodromy_on(model, setup, cycle, options, None, cancel)
}

/// [`monodromy_noting`] for a caller that has no use for the history reach.
#[cfg(test)]
pub(super) fn monodromy_on(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    cycle: &DdeCycleStart,
    options: &DdeFloquetOptions,
    mesh: Option<&[f64]>,
    cancel: &AtomicBool,
) -> Result<(Vec<f64>, usize), EngineError> {
    monodromy_noting(model, setup, cycle, options, mesh, cancel, &mut 0.0)
}

/// The matrix `Phi(T)` of the history ODE, column-major `d` by `d` with `d = n (nhist + 1)`,
/// after all the checks of [`floquet_multipliers`]. `reach` is raised to the history reach of
/// this orbit ([`history_warning`]). The orbit is on the mesh `mesh` (`ntst + 1` points from 0
/// to 1), or on the uniform mesh for `None`. Interval `j` has the step
/// `h_j = T (s_{j+1} - s_j)`, its stage points sit at `s_j + c_i (s_{j+1} - s_j)`, and the
/// delayed points are found on the mesh (SPEC section 8p). `None` takes the formulas of the
/// uniform mesh unchanged.
pub(super) fn monodromy_noting(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    cycle: &DdeCycleStart,
    options: &DdeFloquetOptions,
    mesh: Option<&[f64]>,
    cancel: &AtomicBool,
    reach: &mut f64,
) -> Result<(Vec<f64>, usize), EngineError> {
    let (orbit, d) = Orbit::new(model, setup, cycle, options, mesh)?;
    // Two stages more than the orbit has collocation points. The method damps an oscillating
    // multiplier a little, and with one stage more it moves an NS point visibly.
    let rk = Tableau::radau(&orbit.basis, setup.ncol + 2);
    let n = orbit.n;
    let mut mags = Magnitudes {
        now: vec![0.0; n * n],
        lag: vec![0.0; n * model.delays.len()],
    };
    let phi = orbit.phi(model, &rk, cancel, Some(&mut mags))?;
    let states: Vec<usize> = model.delays.iter().map(|s| s.state).collect();
    let tau_max = orbit.taus.iter().fold(0.0_f64, |a, v| a.max(*v));
    *reach = reach.max(mags.reach(&states, tau_max, n));
    Ok((phi, d))
}

/// Gives the multipliers `all` of the Radau matrix of [`monodromy_noting`] the values of the
/// Gauss matrix at the same orbit where the two agree. Where the Gauss matrix or its
/// eigenvalues cannot be computed, `all` stays as it is.
///
/// A multiplier of a modulus above [`REFINE_FLOOR`] takes the nearest eigenvalue of the Gauss
/// matrix that no larger one has taken, when it lies within [`REFINE_DISTANCE`] of its
/// modulus: a real one a real value, and a conjugate pair a pair. So the list keeps its
/// length and its numbers of real values and pairs, and no multiplier that only the Gauss
/// method has can appear in it.
pub(super) fn refine(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    cycle: &DdeCycleStart,
    options: &DdeFloquetOptions,
    mesh: Option<&[f64]>,
    cancel: &AtomicBool,
    all: &mut [(f64, f64)],
) -> Result<(), EngineError> {
    let (orbit, d) = Orbit::new(model, setup, cycle, options, mesh)?;
    let rk = Tableau::gauss(&orbit.basis);
    let phi = match orbit.phi(model, &rk, cancel, None) {
        Ok(phi) => phi,
        Err(EngineError::NotFinite(_) | EngineError::Singular(_)) => return Ok(()),
        Err(e) => return Err(e),
    };
    if let Ok(gauss) = eigenvalues(&phi, d) {
        take_partners(all, &gauss);
    }
    Ok(())
}

/// The matching of [`refine`]. Both lists hold their complex values in exact conjugate pairs.
///
/// The multiplier closest to 1 is the trivial one, whose value is known. Where it has no
/// partner, it takes the Gauss value that is left and closer to 1, so that a sharp orbit, on
/// which the two methods differ by more than [`REFINE_DISTANCE`], does not report the worse one.
fn take_partners(all: &mut [(f64, f64)], gauss: &[(f64, f64)]) {
    let size = |z: (f64, f64)| z.0.hypot(z.1);
    // The reals and the upper halves of the pairs, the largest modulus first.
    let mut order: Vec<usize> = (0..all.len())
        .filter(|&i| all[i].1 >= 0.0 && size(all[i]) > REFINE_FLOOR)
        .collect();
    order.sort_by(|&i, &j| size(all[j]).total_cmp(&size(all[i])));
    let off = |z: (f64, f64)| (z.0 - 1.0).hypot(z.1);
    let trivial = (0..all.len()).min_by(|&i, &j| off(all[i]).total_cmp(&off(all[j])));
    let mut paired = false;
    let mut used = vec![0_u64; gauss.len().div_ceil(64)];
    for i in order {
        let z = all[i];
        let gap = |w: (f64, f64)| (w.0 - z.0).hypot(w.1 - z.1);
        let nearest = (0..gauss.len())
            .filter(|&k| used[k >> 6] & (1 << (k & 63)) == 0)
            .filter(|&k| gauss[k].1 >= 0.0 && (gauss[k].1 > 0.0) == (z.1 > 0.0))
            .min_by(|&k, &l| gap(gauss[k]).total_cmp(&gap(gauss[l])));
        let Some(k) = nearest.filter(|&k| gap(gauss[k]) <= REFINE_DISTANCE * size(z)) else {
            continue;
        };
        used[k >> 6] |= 1 << (k & 63);
        paired |= trivial == Some(i);
        if z.1 > 0.0
            && let Some(j) = all.iter().position(|&w| w == (z.0, -z.1))
        {
            all[j] = (gauss[k].0, -gauss[k].1);
        }
        all[i] = gauss[k];
    }
    let real = |z: (f64, f64)| z.1 == 0.0;
    if let Some(i) = trivial.filter(|&i| !paired && real(all[i]) && size(all[i]) > REFINE_FLOOR)
        && let Some(k) = (0..gauss.len())
            .filter(|&k| used[k >> 6] & (1 << (k & 63)) == 0 && real(gauss[k]))
            .min_by(|&k, &l| off(gauss[k]).total_cmp(&off(gauss[l])))
        && off(gauss[k]) < off(all[i])
    {
        all[i] = gauss[k];
    }
}

/// What `Phi(T)` of one orbit is built from, the same for both methods.
struct Orbit<'a> {
    basis: CollocationBasis,
    profile: &'a [f64],
    period: f64,
    mesh: Option<&'a [f64]>,
    ntst: usize,
    params: Vec<f64>,
    taus: Vec<f64>,
    nodes: Nodes,
    lag: Vec<Vec<f64>>,
    n: usize,
    nhist: usize,
}

impl<'a> Orbit<'a> {
    /// The orbit `cycle` of the model at `setup.params` on `mesh`, after all the checks of
    /// [`floquet_multipliers`], and `d = n (nhist + 1)`.
    fn new(
        model: &DdeModel,
        setup: &DdeCycleSetup,
        cycle: &'a DdeCycleStart,
        options: &DdeFloquetOptions,
        mesh: Option<&'a [f64]>,
    ) -> Result<(Orbit<'a>, usize), EngineError> {
        let (n, _) = check_setup(model, setup)?;
        check_profile(&cycle.profile, n, setup)?;
        if let Some(mesh) = mesh {
            check_mesh(mesh, setup.ntst)?;
        }
        if !(cycle.period.is_finite() && cycle.period > 0.0) {
            return Err(EngineError::BadProblem(format!(
                "the period is {}; it must be finite and positive",
                cycle.period
            )));
        }
        let d = check_floquet(model, setup, n, options)?;
        let nhist = options.nhist;
        let params = setup.params.clone();
        let taus: Vec<f64> = model.delays.iter().map(|s| time_of(s, &params)).collect();
        let tau_max = taus.iter().fold(0.0_f64, |a, v| a.max(*v));
        let nodes = Nodes::chebyshev(nhist, tau_max);
        // The delayed value of the history at -tau_k as a combination of the nodal values.
        let lag: Vec<Vec<f64>> = taus.iter().map(|&tau| nodes.lagrange_at(-tau)).collect();
        let orbit = Orbit {
            basis: CollocationBasis::new(setup.ncol)?,
            profile: &cycle.profile,
            period: cycle.period,
            mesh,
            ntst: setup.ntst,
            params,
            taus,
            nodes,
            lag,
            n,
            nhist,
        };
        Ok((orbit, d))
    }

    /// `Phi(T)`, column-major, by the method `rk`.
    fn phi(
        &self,
        model: &mut DdeModel,
        rk: &Tableau,
        cancel: &AtomicBool,
        mut mags: Option<&mut Magnitudes>,
    ) -> Result<Vec<f64>, EngineError> {
        let Orbit {
            ref basis,
            profile,
            period: t,
            mesh,
            ntst,
            ref params,
            ref taus,
            ref nodes,
            ref lag,
            n,
            nhist,
        } = *self;
        let mm = basis.m();
        let d = n * (nhist + 1);
        let n_s = model.delays.len();
        let stages = rk.c.len();
        // The step of interval `j`: `T / N` on the uniform mesh.
        let h_of = |j: usize| match mesh {
            None => t / ntst as f64,
            Some(mesh) => t * (mesh[j + 1] - mesh[j]),
        };

        let n_user = model.n_user_params;
        let n_p = model.eval.n_p();
        let mut full = params.clone();
        full.resize(n_user + n_s + 1, 0.0);
        let states: Vec<usize> = model.delays.iter().map(|s| s.state).collect();
        let nn = ntst as f64;
        // The unknowns of one interval: the states at every stage.
        let sn = stages * n;

        let mut u = vec![0.0; n];
        let mut ju = vec![0.0; n * n];
        let mut jp = vec![0.0; n * n_p];
        let mut lv = vec![0.0; mm + 1];
        // Per stage, the Jacobian in the state (n by n, column-major) and the column of each
        // delayed value.
        let mut jac_now = try_zeros(sn.checked_mul(n))?;
        let mut jac_lag = try_zeros(sn.checked_mul(n_s))?;
        let mut system = try_zeros(sn.checked_mul(sn))?;
        let mut rhs = vec![0.0; sn];
        let mut from_old = vec![0.0; n_s * stages];
        let mut old = vec![0.0; nhist];
        let mut new = vec![0.0; nhist];
        // The right-hand side at a stage, for a method whose end is not its last stage.
        let mut slope = vec![0.0; n];
        let mut state = vec![0.0; n];
        let mut history: Option<History> = None;
        let mut phi = try_zeros(d.checked_mul(d))?;
        for i in 0..d {
            phi[i + d * i] = 1.0;
        }
        for j in 0..ntst {
            if cancel.load(Ordering::Relaxed) {
                return Err(EngineError::Cancelled);
            }
            let at = j * mm * n;
            let h = h_of(j);
            for i in 0..stages {
                for (cc, uc) in u.iter_mut().enumerate() {
                    *uc = (0..=mm)
                        .map(|l| rk.at_stage[i * (mm + 1) + l] * profile[at + l * n + cc])
                        .sum();
                }
                let s = match mesh {
                    None => (j as f64 + rk.c[i]) / nn,
                    Some(mesh) => mesh[j] + rk.c[i] * (mesh[j + 1] - mesh[j]),
                };
                for k in 0..n_s {
                    let sp = (s - taus[k] / t).rem_euclid(1.0);
                    let (jk, zeta) = match mesh {
                        None => {
                            let jk = ((nn * sp).floor() as usize).min(ntst - 1);
                            (jk, nn * sp - jk as f64)
                        }
                        Some(mesh) => locate(mesh, sp),
                    };
                    basis.values(zeta, &mut lv);
                    let base = jk * mm * n;
                    full[n_user + k] = (0..=mm)
                        .map(|l| lv[l] * profile[base + l * n + states[k]])
                        .sum();
                }
                model.eval.eval(&EntryKind::JacU, &u, &full, &[], &mut ju)?;
                model.eval.eval(&EntryKind::JacP, &u, &full, &[], &mut jp)?;
                let delayed = &jp[n * n_user..n * (n_user + n_s)];
                if ju.iter().chain(delayed).any(|v| !v.is_finite()) {
                    return Err(EngineError::NotFinite("a model derivative".into()));
                }
                jac_now[i * n * n..(i + 1) * n * n].copy_from_slice(&ju);
                jac_lag[i * n * n_s..(i + 1) * n * n_s].copy_from_slice(delayed);
                if let Some(mags) = mags.as_deref_mut() {
                    for (m, v) in mags.now.iter_mut().zip(&ju) {
                        *m = m.max(v.abs());
                    }
                    for (m, v) in mags.lag.iter_mut().zip(delayed) {
                        *m = m.max(v.abs());
                    }
                }
            }
            let hist = match history.take() {
                Some(hist) if hist.step == h.to_bits() => history.insert(hist),
                _ => history.insert(History::new(h, rk, nodes, nhist, lag)?),
            };
            // The equation rows of the stages, with the history at the stages put in:
            // X_i - h sum_l a_il (A_l X_l + sum_k J_kl v_kl) = x, where v_kl is the delayed
            // value at stage l. The part of v_kl that comes from the old history is on the
            // right.
            system.fill(0.0);
            for i in 0..sn {
                system[i + sn * i] = 1.0;
            }
            for i in 0..stages {
                for l in 0..stages {
                    let f = h * rk.a[i * stages + l];
                    for cc in 0..n {
                        let row = i * n + cc;
                        for c2 in 0..n {
                            system[row + sn * (l * n + c2)] -= f * jac_now[l * n * n + cc + n * c2];
                        }
                        for k in 0..n_s {
                            let v = f * jac_lag[l * n * n_s + k * n + cc];
                            // Node 0 of the history is the state at the stage itself.
                            system[row + sn * (l * n + states[k])] -= v * lag[k][0];
                            let feed = &hist.lag_feed[(k * stages + l) * stages..][..stages];
                            for (r, w) in feed.iter().enumerate() {
                                system[row + sn * (r * n + states[k])] -= v * w;
                            }
                        }
                    }
                }
            }
            let lu = Lu::new(&system, sn)?;
            for column in phi.chunks_mut(d) {
                for k in 0..n_s {
                    for l in 0..stages {
                        let w = &hist.lag_keep[(k * stages + l) * nhist..][..nhist];
                        from_old[k * stages + l] = w
                            .iter()
                            .enumerate()
                            .map(|(node, w)| w * column[(node + 1) * n + states[k]])
                            .sum();
                    }
                }
                for i in 0..stages {
                    for cc in 0..n {
                        let mut v = column[cc];
                        for l in 0..stages {
                            let f = h * rk.a[i * stages + l];
                            for k in 0..n_s {
                                v += f
                                    * jac_lag[l * n * n_s + k * n + cc]
                                    * from_old[k * stages + l];
                            }
                        }
                        rhs[i * n + cc] = v;
                    }
                }
                lu.solve(&mut rhs)?;
                // The history at the end of the step, state by state.
                for cc in 0..n {
                    for (node, v) in old.iter_mut().enumerate() {
                        *v = column[(node + 1) * n + cc];
                    }
                    new.fill(0.0);
                    let from_history = hist.keep.chunks(nhist).zip(old.iter().copied());
                    let stage_values = rhs.iter().skip(cc).step_by(n).copied();
                    let from_state = hist.feed.chunks(nhist).zip(stage_values);
                    for (coefficients, v) in from_history.chain(from_state) {
                        for (out, a) in new.iter_mut().zip(coefficients) {
                            *out += a * v;
                        }
                    }
                    for (node, v) in new.iter().enumerate() {
                        column[(node + 1) * n + cc] = *v;
                    }
                }
                // The state at the end of the step.
                let Some(b) = &rk.b else {
                    column[..n].copy_from_slice(&rhs[sn - n..]);
                    continue;
                };
                // x + h sum_i b_i (A_i X_i + sum_k J_ki v_ki). `from_old` holds the part of
                // v_ki from the history of the start of the step.
                state.copy_from_slice(&column[..n]);
                for i in 0..stages {
                    slope.fill(0.0);
                    for c2 in 0..n {
                        let x = rhs[i * n + c2];
                        let col = &jac_now[i * n * n + n * c2..][..n];
                        for (out, a) in slope.iter_mut().zip(col) {
                            *out += a * x;
                        }
                    }
                    for k in 0..n_s {
                        let feed = &hist.lag_feed[(k * stages + i) * stages..][..stages];
                        let mut v = from_old[k * stages + i] + lag[k][0] * rhs[i * n + states[k]];
                        for (r, w) in feed.iter().enumerate() {
                            v += w * rhs[r * n + states[k]];
                        }
                        let col = &jac_lag[i * n * n_s + k * n..][..n];
                        for (out, a) in slope.iter_mut().zip(col) {
                            *out += a * v;
                        }
                    }
                    for (out, f) in state.iter_mut().zip(&slope) {
                        *out += h * b[i] * f;
                    }
                }
                column[..n].copy_from_slice(&state);
            }
            if phi.iter().any(|v| !v.is_finite()) {
                return Err(EngineError::NotFinite("the monodromy matrix".into()));
            }
        }
        Ok(phi)
    }
}

/// One of the two methods that step the history ODE.
struct Tableau {
    /// The nodes in (0, 1], ascending.
    c: Vec<f64>,
    /// The matrix of [`collocation_matrix`] on `c`.
    a: Vec<f64>,
    /// The weights of the end of the step, or `None` when the end is the last stage, whose row
    /// of `a` holds them.
    b: Option<Vec<f64>>,
    /// The orbit polynomial of an interval at the stage points, `m + 1` values per stage.
    at_stage: Vec<f64>,
}

impl Tableau {
    /// The Gauss method at the collocation points of the orbit: order twice their number.
    fn gauss(basis: &CollocationBasis) -> Tableau {
        let m = basis.m();
        let c = basis.nodes().to_vec();
        let at_stage = (0..m)
            .flat_map(|i| (0..=m).map(move |l| (i, l)))
            .map(|(i, l)| basis.value_at_node(i, l))
            .collect();
        Tableau {
            a: collocation_matrix(&c, basis),
            b: Some(basis.weights().to_vec()),
            c,
            at_stage,
        }
    }

    /// The Radau IIA method with `stages` stages: order `2s - 1`, L-stable, and its last stage
    /// is the value at the end of the step (Hairer and Wanner II, section IV.5). `stages` is
    /// at least 2 and at most twice the number of collocation points of `basis`, and at most 9.
    fn radau(basis: &CollocationBasis, stages: usize) -> Tableau {
        // The nodes are the zeros of P_s - P_{s-1}, `s` the number of stages, moved from
        // [-1, 1] to [0, 1]. The last is 1. The others lie below 127/128 and more than 1/128
        // apart for s <= 9, so each sits in its own cell of the grid; bisection finds it.
        let negative = |c: f64| {
            let (p, before) = legendre_pair(stages, 2.0 * c - 1.0);
            p - before < 0.0
        };
        let mut c = Vec::with_capacity(stages);
        for cell in 0..127 {
            let (mut lo, mut hi) = (f64::from(cell) / 128.0, f64::from(cell + 1) / 128.0);
            let at_lo = negative(lo);
            if negative(hi) == at_lo {
                continue;
            }
            c.push(loop {
                let mid = 0.5 * (lo + hi);
                if mid <= lo || mid >= hi {
                    break mid;
                }
                if negative(mid) == at_lo {
                    lo = mid;
                } else {
                    hi = mid;
                }
            });
        }
        c.push(1.0);
        let m = basis.m();
        let mut at_stage = vec![0.0; c.len() * (m + 1)];
        for (row, &c) in at_stage.chunks_mut(m + 1).zip(&c) {
            basis.values(c, row);
        }
        Tableau {
            a: collocation_matrix(&c, basis),
            b: None,
            c,
            at_stage,
        }
    }
}

/// `(P_n(x), P_{n-1}(x))` of the Legendre polynomials, `n >= 1`, by the recurrence.
fn legendre_pair(n: usize, x: f64) -> (f64, f64) {
    let (mut before, mut p) = (1.0, x);
    for k in 1..n {
        let k = k as f64;
        let next = ((2.0 * k + 1.0) * x * p - k * before) / (k + 1.0);
        before = p;
        p = next;
    }
    (p, before)
}

/// The matrix `a_il = integral_0^{c_i} ell_l(z) dz` of the collocation method with the nodes
/// `c`, row-major, with `ell_l` their Lagrange basis. The Gauss rule of `basis`, with `m`
/// nodes, is exact up to degree `2m - 1`, so `c` may hold up to `2m` nodes.
fn collocation_matrix(c: &[f64], basis: &CollocationBasis) -> Vec<f64> {
    let (gauss, b) = (basis.nodes(), basis.weights());
    let s = c.len();
    let ell = |l: usize, z: f64| -> f64 {
        (0..s)
            .filter(|&k| k != l)
            .map(|k| (z - c[k]) / (c[l] - c[k]))
            .product()
    };
    let mut a = vec![0.0; s * s];
    for i in 0..s {
        for l in 0..s {
            a[i * s + l] = c[i]
                * (0..gauss.len())
                    .map(|q| b[q] * ell(l, c[i] * gauss[q]))
                    .sum::<f64>();
        }
    }
    a
}

/// The matrix of the Gauss method with the nodes of `basis`.
#[cfg(test)]
fn irk_matrix(basis: &CollocationBasis) -> Vec<f64> {
    collocation_matrix(basis.nodes(), basis)
}

/// What one step of size `h` does with the history, the same for every state and every time of
/// the orbit. Write `D` for the block of the differentiation matrix without node 0 (`M` by `M`,
/// `M = nhist`), `d0` for column 0 of those rows, `y` for the history values of one state at the
/// start of the step and `X` for the values of that state at the `s` stages. The history values
/// `Y` at the stages solve `(I - h a (x) D) Y = 1 (x) y + h (a (x) d0) X`, so
/// `Y_l = P_l y + sum_r Q_lr X_r`, and the history at the end of the step is `Y_s`.
struct History {
    /// The bits of `h`.
    step: u64,
    /// What the history at the end of the step takes from the history at its start, M by M,
    /// column-major: `P_s`, or `I + h sum_i b_i D P_i` for weights `b`.
    keep: Vec<f64>,
    /// What it takes from the state at each stage r, M by s, column-major: `Q_sr`, or
    /// `h sum_i b_i D Q_ir + h b_r d0`.
    feed: Vec<f64>,
    /// `w_k' P_l`, M values for each delay k and stage l, where `w_k` are the weights of the
    /// delayed value at `-tau_k` on the nodes 1 to M.
    lag_keep: Vec<f64>,
    /// `w_k' Q_lr`, s values r for each delay k and stage l.
    lag_feed: Vec<f64>,
}

impl History {
    fn new(
        h: f64,
        rk: &Tableau,
        nodes: &Nodes,
        nhist: usize,
        lag: &[Vec<f64>],
    ) -> Result<History, EngineError> {
        let stages = rk.c.len();
        let order = stages * nhist;
        let mut matrix = try_zeros(order.checked_mul(order))?;
        for i in 0..order {
            matrix[i + order * i] = 1.0;
        }
        for i in 0..stages {
            for l in 0..stages {
                let f = h * rk.a[i * stages + l];
                for col in 0..nhist {
                    for row in 0..nhist {
                        matrix[(i * nhist + row) + order * (l * nhist + col)] -=
                            f * nodes.diff(row + 1, col + 1);
                    }
                }
            }
        }
        let lu = Lu::new(&matrix, order)?;
        let mut keep = try_zeros(nhist.checked_mul(nhist))?;
        let mut feed = vec![0.0; nhist * stages];
        let mut lag_keep = try_zeros((lag.len() * stages).checked_mul(nhist))?;
        let mut lag_feed = vec![0.0; lag.len() * stages * stages];
        let mut y = vec![0.0; order];
        // One solve for each column of P, then one for each column of Q.
        for col in 0..nhist + stages {
            y.fill(0.0);
            match col.checked_sub(nhist) {
                None => {
                    for i in 0..stages {
                        y[i * nhist + col] = 1.0;
                    }
                }
                Some(r) => {
                    for i in 0..stages {
                        let f = h * rk.a[i * stages + r];
                        for row in 0..nhist {
                            y[i * nhist + row] = f * nodes.diff(row + 1, 0);
                        }
                    }
                }
            }
            lu.solve(&mut y)?;
            let weighted;
            let end = match &rk.b {
                None => &y[order - nhist..],
                Some(b) => {
                    // y_end = y + h sum_i b_i (D Y_i + d0 X_i).
                    weighted = (0..nhist)
                        .map(|row| {
                            let start = match col.checked_sub(nhist) {
                                None => f64::from(u8::from(row == col)),
                                Some(r) => h * b[r] * nodes.diff(row + 1, 0),
                            };
                            y.chunks(nhist).zip(b).fold(start, |v, (stage, w)| {
                                let dy: f64 = (0..nhist)
                                    .map(|k| nodes.diff(row + 1, k + 1) * stage[k])
                                    .sum();
                                v + h * w * dy
                            })
                        })
                        .collect::<Vec<f64>>();
                    &weighted[..]
                }
            };
            match col.checked_sub(nhist) {
                None => keep[nhist * col..nhist * (col + 1)].copy_from_slice(end),
                Some(r) => feed[nhist * r..nhist * (r + 1)].copy_from_slice(end),
            }
            for (k, weights) in lag.iter().enumerate() {
                for (l, stage) in y.chunks(nhist).enumerate() {
                    let v: f64 = weights[1..].iter().zip(stage).map(|(w, y)| w * y).sum();
                    match col.checked_sub(nhist) {
                        None => lag_keep[(k * stages + l) * nhist + col] = v,
                        Some(r) => lag_feed[(k * stages + l) * stages + r] = v,
                    }
                }
            }
        }
        Ok(History {
            step: h.to_bits(),
            keep,
            feed,
            lag_keep,
            lag_feed,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Evaluator, build_dde};
    use pc_ode::{MapLoader, SourceMap, load};
    use std::f64::consts::{FRAC_PI_2, PI};

    const NTST: usize = 20;
    const NCOL: usize = 4;

    fn osc() -> DdeModel {
        let src = format!(
            "par mu=0.3, tau={FRAC_PI_2:?}\nx'=-delay(x,tau)+mu*x*(1-x^2-delay(x,tau)^2)\ndone\n"
        );
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        build_dde(&l.expanded, &l.info, Evaluator::Fallback).expect("model builds")
    }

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

    /// The exact orbit `sin(2 pi s)` of OSC at its base points on `mesh`.
    fn sine_start(mesh: &[f64]) -> DdeCycleStart {
        let mut profile = Vec::new();
        for j in 0..NTST {
            for l in 0..NCOL {
                let s = mesh[j] + (l as f64 / NCOL as f64) * (mesh[j + 1] - mesh[j]);
                profile.push((2.0 * PI * s).sin());
            }
        }
        profile.push(0.0);
        DdeCycleStart {
            profile,
            period: 2.0 * PI,
        }
    }

    fn setup() -> DdeCycleSetup {
        DdeCycleSetup {
            params: vec![0.3, FRAC_PI_2],
            free: 0,
            ntst: NTST,
            ncol: NCOL,
        }
    }

    fn options() -> DdeFloquetOptions {
        DdeFloquetOptions {
            nhist: 16,
            count: 2,
        }
    }

    fn leading(phi: &[f64], d: usize) -> Vec<(f64, f64)> {
        summarize(eigenvalues(phi, d).expect("eigenvalues"), 2).multipliers
    }

    fn max_gap(a: &[(f64, f64)], b: &[(f64, f64)]) -> f64 {
        assert_eq!(a.len(), b.len());
        a.iter()
            .zip(b)
            .fold(0.0, |w, (x, y)| w.max((x.0 - y.0).hypot(x.1 - y.1)))
    }

    #[test]
    fn an_explicit_uniform_mesh_gives_the_same_eigenvalues() {
        let mut m = osc();
        let cancel = AtomicBool::new(false);
        let start = sine_start(&uniform_mesh());
        let (a, d) = monodromy(&mut m, &setup(), &start, &options(), &cancel).unwrap();
        let mesh = uniform_mesh();
        let (b, _) =
            monodromy_on(&mut m, &setup(), &start, &options(), Some(&mesh), &cancel).unwrap();
        let gap = max_gap(&leading(&a, d), &leading(&b, d));
        assert!(gap < 1e-10, "gap {gap:e}");
    }

    /// The same orbit sampled on a mesh with intervals of 0.5 / N and 1.5 / N gives the same
    /// leading multipliers as the uniform mesh, up to the discretization error.
    #[test]
    fn a_hand_made_mesh_gives_the_leading_multipliers_of_the_uniform_mesh() {
        let mut m = osc();
        let cancel = AtomicBool::new(false);
        let uniform = floquet_multipliers(
            &mut m,
            &setup(),
            &sine_start(&uniform_mesh()),
            &options(),
            &cancel,
        )
        .unwrap();
        let mesh = hand_mesh();
        let (phi, d) = monodromy_on(
            &mut m,
            &setup(),
            &sine_start(&mesh),
            &options(),
            Some(&mesh),
            &cancel,
        )
        .unwrap();
        let hand = leading(&phi, d);
        let gap = max_gap(&uniform.multipliers, &hand);
        assert!(
            gap < 1.2e-7,
            "gap {gap:e}: {:?} vs {hand:?}",
            uniform.multipliers
        );
    }

    #[test]
    fn a_bad_mesh_is_refused() {
        let mut m = osc();
        let cancel = AtomicBool::new(false);
        let start = sine_start(&uniform_mesh());
        let mut bad = uniform_mesh();
        bad.pop();
        let r = monodromy_on(&mut m, &setup(), &start, &options(), Some(&bad), &cancel);
        assert!(matches!(r, Err(EngineError::BadProblem(_))), "{r:?}");
    }

    /// The 3 stage Radau IIA tableau (Hairer and Wanner II, section IV.5).
    #[test]
    fn radau_with_three_stages_is_the_tableau_of_the_book() {
        let r = Tableau::radau(&CollocationBasis::new(2).unwrap(), 3);
        let q = 6.0_f64.sqrt();
        let c = [(4.0 - q) / 10.0, (4.0 + q) / 10.0, 1.0];
        let a = [
            (88.0 - 7.0 * q) / 360.0,
            (296.0 - 169.0 * q) / 1800.0,
            (-2.0 + 3.0 * q) / 225.0,
            (296.0 + 169.0 * q) / 1800.0,
            (88.0 + 7.0 * q) / 360.0,
            (-2.0 - 3.0 * q) / 225.0,
            (16.0 - q) / 36.0,
            (16.0 + q) / 36.0,
            1.0 / 9.0,
        ];
        assert_eq!((r.c.len(), r.a.len()), (3, 9));
        for (got, want) in r.c.iter().zip(&c).chain(r.a.iter().zip(&a)) {
            assert!((got - want).abs() <= 1e-15, "{got} vs {want}");
        }
    }

    /// `c_s = 1`, the conditions C(s) of a collocation method, and B(2s - 1) of the weights in
    /// the last row. Together they give Radau IIA.
    #[test]
    fn radau_has_the_row_sums_and_order_conditions() {
        for m in 2..=7usize {
            let s = m + 2;
            let r = Tableau::radau(&CollocationBasis::new(m).unwrap(), s);
            assert_eq!(r.c.len(), s);
            assert_eq!(r.c[s - 1], 1.0);
            assert!(
                r.c[0] > 0.0 && r.c.windows(2).all(|p| p[0] < p[1]),
                "{:?}",
                r.c
            );
            for i in 0..s {
                for k in 1..=s {
                    let got: f64 = (0..s)
                        .map(|l| r.a[i * s + l] * r.c[l].powi(k as i32 - 1))
                        .sum();
                    let want = r.c[i].powi(k as i32) / k as f64;
                    assert!((got - want).abs() <= 1e-13, "m={m} i={i} k={k}");
                }
            }
            for k in 1..2 * s {
                let got: f64 = (0..s)
                    .map(|i| r.a[(s - 1) * s + i] * r.c[i].powi(k as i32 - 1))
                    .sum();
                assert!((got - 1.0 / k as f64).abs() <= 1e-13, "m={m} k={k}");
            }
        }
    }

    /// Only a Radau value above the floor takes a Gauss value, each Gauss value once, a real
    /// one a real value and a pair a pair.
    #[test]
    fn a_multiplier_takes_the_gauss_value_only_when_it_is_close() {
        let mut all = vec![(1.0, 0.0), (0.99, 0.0), (0.5, 0.3), (0.5, -0.3), (0.2, 0.0)];
        all.extend([(0.009, 0.0), (-0.4, 0.0)]);
        let gauss = [
            (1.0 + 1e-12, 0.0),
            (0.97, 0.0),
            (0.5, 0.31),
            (0.5, -0.31),
            (0.215, 0.0),
            (0.00901, 0.0),
            (-0.4, 1e-3),
            (-0.4, -1e-3),
        ];
        take_partners(&mut all, &gauss);
        let mut want = vec![(1.0 + 1e-12, 0.0), (0.97, 0.0), (0.5, 0.31), (0.5, -0.31)];
        // 0.2 has no partner within 5 %, 0.009 is below the floor, and -0.4 is real.
        want.extend([(0.2, 0.0), (0.009, 0.0), (-0.4, 0.0)]);
        assert_eq!(all, want);
    }

    /// The multiplier closest to 1 is the trivial one. Where it has no partner close to it, it
    /// takes the Gauss value that is closer to 1. No other value does.
    #[test]
    fn a_trivial_multiplier_without_a_partner_takes_the_value_closer_to_one() {
        let rest = [(-4e-9, 1e-10), (-4e-9, -1e-10)];
        let after = |radau: (f64, f64), gauss: &[(f64, f64)]| {
            let mut all = vec![radau, rest[0], rest[1]];
            take_partners(&mut all, gauss);
            assert_eq!(all[1..], rest, "{gauss:?}");
            all[0]
        };
        assert_eq!(after((1.917, 0.0), &[(0.949, 0.0)]), (0.949, 0.0));
        assert_eq!(after((1.02, 0.0), &[(0.9, 0.0), (0.3, 0.0)]), (1.02, 0.0));
        // One with a partner keeps the partner, though another value is closer to 1.
        assert_eq!(
            after((1.03, 0.0), &[(1.031, 0.0), (0.999_999, 0.0)]),
            (1.031, 0.0)
        );
        assert_eq!(after((1.0, 0.5), &[(1.0, 0.0)]), (1.0, 0.5));
        // Without a trivial multiplier above the floor nothing takes a value near 1.
        let mut all = vec![(1e-9, 0.0), (1e-10, 0.0)];
        take_partners(&mut all, &[(0.95, 0.0)]);
        assert_eq!(all, [(1e-9, 0.0), (1e-10, 0.0)]);
    }

    #[test]
    fn irk_matrix_has_the_gauss_row_sums_and_order_conditions() {
        for m in 2..=7usize {
            let basis = CollocationBasis::new(m).unwrap();
            let a = irk_matrix(&basis);
            let (c, b) = (basis.nodes(), basis.weights());
            // sum_l a_il = c_i, and sum_l a_il c_l^(k-1) = c_i^k / k for k <= m.
            for i in 0..m {
                for k in 1..=m {
                    let got: f64 = (0..m).map(|l| a[i * m + l] * c[l].powi(k as i32 - 1)).sum();
                    let want = c[i].powi(k as i32) / k as f64;
                    assert!(
                        (got - want).abs() <= 1e-13,
                        "m={m} i={i} k={k}: {got} vs {want}"
                    );
                }
            }
            // sum_i b_i c_i^(k-1) = 1/k for k <= 2m.
            for k in 1..=2 * m {
                let got: f64 = (0..m).map(|i| b[i] * c[i].powi(k as i32 - 1)).sum();
                assert!((got - 1.0 / k as f64).abs() <= 1e-13, "m={m} k={k}");
            }
        }
    }
}
