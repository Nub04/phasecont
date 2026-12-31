//! Continuation of periodic orbits in one parameter (SPEC §7): the start from a Hopf point,
//! from a PD point or from a guessed orbit, the run on the collocation problem, and the
//! check of the trivial Floquet multiplier.
//!
//! The PALC loop measures arclength in scaled unknowns: the profile values are multiplied
//! by s = 1/sqrt(N m), T and alpha are not. The sum of squares of the scaled profile then
//! approximates the L2 norm of the orbit over [0, 1] (Doedel, Keller and Kernévez 1991),
//! so the step length does not grow with the mesh. The points the caller sees are in the
//! original unknowns.

use super::basis::CollocationBasis;
use super::codim2::nontrivial;
use super::fast::SMALL;
use super::flat_fold::{
    add_flat_folds, check_fold_coefficients, false_turn, locate_flat_folds, vertical_fold_warnings,
    vertical_warning,
};
use super::mesh;
use super::normal;
use super::problem::{
    CROSSED, CycleProblem, CycleSetup, ENDS_AT_ZERO, GATE, LPC_FLOOR, ROUGH, SHRUNK, check_dims,
    side_of_one, trivial_error, try_zeros,
};
use crate::branch::{Branch, Options, Point, SpecialPoint, StopReason};
use crate::ep::rounding_warning;
use crate::error::{EngineError, NO_FIRST_ORBIT, TRY_H0};
use crate::jumps;
use crate::lost::{self, Spectrum};
use crate::model::ModelEval;
use crate::palc::{Corrected, correct, num, run_branch_with, tangent_or_kernel};
use crate::problem::Problem;
use pc_ir::EntryKind;
use pc_linalg::{eigenvalues, eigvec};
use std::collections::HashMap;
use std::f64::consts::PI;
use std::sync::atomic::{AtomicBool, Ordering};

/// A start from a Hopf point of an equilibrium branch.
#[derive(Clone, Debug)]
pub struct HopfStart {
    /// Index of the continuation parameter among the model parameters.
    pub free: usize,
    /// All `n_p` parameter values at the Hopf point.
    pub params: Vec<f64>,
    /// The equilibrium at the Hopf point.
    pub u0: Vec<f64>,
    /// Number of mesh intervals N (NTST), at least 1.
    pub ntst: usize,
    /// Number of collocation points per interval m (NCOL), in
    /// [`NCOL_RANGE`](super::basis::NCOL_RANGE).
    pub ncol: usize,
}

/// A start from a PD point of a cycle branch, onto the branch of period about 2T.
#[derive(Clone, Debug)]
pub struct PdStart {
    /// Index of the continuation parameter among the model parameters.
    pub free: usize,
    /// All `n_p` parameter values at the PD point.
    pub params: Vec<f64>,
    /// The orbit at the PD point at the base points of `mesh`, point-major, as in
    /// `Point::u` without the period.
    pub orbit: Vec<f64>,
    /// The period T at the PD point.
    pub period: f64,
    /// The mesh of `orbit`, strictly increasing from 0 to 1.
    pub mesh: Vec<f64>,
    /// Number of mesh intervals N (NTST) of the new branch, at least 1.
    pub ntst: usize,
    /// Number of collocation points per interval m (NCOL) of the new branch, in
    /// [`NCOL_RANGE`](super::basis::NCOL_RANGE).
    pub ncol: usize,
}

impl PdStart {
    /// The start from `point`, a PD special point of a cycle branch in parameter `free`,
    /// with the other parameters from `params`.
    pub fn from_point(
        free: usize,
        params: &[f64],
        point: &Point,
        ntst: usize,
        ncol: usize,
    ) -> PdStart {
        let (orbit, period) = match point.u.split_last() {
            Some((t, orbit)) => (orbit.to_vec(), *t),
            None => (Vec::new(), f64::NAN),
        };
        let mut params = params.to_vec();
        if let Some(a) = params.get_mut(free) {
            *a = point.alpha;
        }
        PdStart {
            free,
            params,
            orbit,
            period,
            mesh: point.mesh.clone(),
            ntst,
            ncol,
        }
    }
}

/// Where a cycle run starts.
#[derive(Clone, Debug)]
pub enum CycleStart {
    /// A guessed orbit, corrected at the fixed parameter value `params[free]` first.
    Orbit(CycleSetup),
    /// A Hopf point, with the first orbit taken from the eigenvector of the Hopf pair.
    Hopf(HopfStart),
    /// A PD point, with the first orbit taken from the orbit there run twice and the
    /// eigenfunction of the multiplier -1.
    Pd(PdStart),
}

/// Largest distance of the trivial Floquet multiplier from 1 before a point gets a
/// warning (SPEC §7).
const TRIVIAL_TOL: f64 = 1e-6;

/// Largest distance of the multiplier closest to -1 from -1 at a PD start before the run
/// gets a warning.
const PD_TOL: f64 = 1e-6;

/// Number of times a start from a Hopf or PD point halves the amplitude after a failed
/// correction.
const RETRIES: usize = 4;

/// The first amplitude, as a part of the size of the states, that a Hopf start tries when
/// the default H0 gives no orbit.
const FIRST_PART: f64 = 0.01;

/// Follows a branch of periodic orbits from `start`. `Point::u` holds the orbit at the
/// N m + 1 base points, point-major, then the period T; `Point::alpha` is the parameter
/// and `Point::eigenvalues` the Floquet multipliers. `Point::codim2` holds the LPC, PD
/// and NS tests of [`CYCLE_LABELS`](super::problem::CYCLE_LABELS); their zeros are listed
/// in `Branch::specials`.
///
/// An orbit start honors `Options::direction` like an equilibrium run. A Hopf start puts
/// the first orbit at amplitude `Options::h0` along the Hopf eigenvector, halving it up to
/// four times when the correction fails. When that gives no orbit and H0 was
/// not given, it takes a hundredth of the size of the states instead, with a warning, and leaves the Hopf point with growing
/// amplitude: `Options::direction` is ignored there, with a warning when it is negative.
/// A PD start runs the orbit at the PD point twice, on NTST intervals of the new mesh, and
/// puts the first orbit at amplitude `Options::h0` along the eigenfunction of the
/// multiplier -1 with the same halving. Both directions there give the same orbits, half
/// a period apart, so `Options::direction` is ignored as at a Hopf point, and the run gets
/// a warning when the multiplier closest to -1 is more than 1e-6 from it. A run in which
/// some point has no multiplier within 1e-6 of 1 gets a warning, because the mesh is then
/// too coarse for the multipliers to be trusted.
pub fn continue_cycle(
    model: &mut dyn ModelEval,
    start: &CycleStart,
    opts: &Options,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    let free = match start {
        CycleStart::Orbit(s) => s.free,
        CycleStart::Hopf(h) => h.free,
        CycleStart::Pd(s) => s.free,
    };
    let jumps = model.jumps(&[free]);
    let rough = jumps != 0 || model.kinks(&[free]);
    let explain = |e| start_error(e, start, opts, jumps);
    // Only a failure to find the first orbit is one that the first step can cure.
    let advise = |e| match explain(e) {
        EngineError::Singular(m) if jumps == 0 && matches!(start, CycleStart::Hopf(_)) => {
            EngineError::Singular(format!("{m}; {TRY_H0}"))
        }
        EngineError::NewtonFailed { iters, residual }
            if matches!(start, CycleStart::Hopf(_)) && residual.is_nan() =>
        {
            EngineError::NewtonFailed {
                iters,
                residual: NO_FIRST_ORBIT,
            }
        }
        e => e,
    };
    let mut early = Vec::new();
    let mut onset = None;
    let (mut p, x0, tangent, run_opts) =
        first_orbit(model, start, opts, cancel, &mut early, &mut onset).map_err(advise)?;
    p.inner.adapt_every = opts.mesh_adapt;
    p.inner
        .set_modes(ENDS_AT_ZERO | GATE | (ROUGH * u8::from(rough)));
    let (k, s) = (p.k, p.s);
    let mut seen = |pt: &Point| {
        let mut q = pt.without_tangent();
        unscale_point(&mut q, k, s);
        on_point(&q);
    };
    let mut branch = run_branch_with(
        &mut p,
        &x0,
        tangent.as_deref(),
        &run_opts,
        false,
        Some(Spectrum::Cycle),
        cancel,
        &mut seen,
        &mut Vec::new(),
    )
    .map_err(explain)?;
    for pt in branch.points.iter_mut() {
        unscale_point(pt, k, s);
    }
    for sp in branch.specials.iter_mut() {
        unscale_point(&mut sp.point, k, s);
    }
    early.append(&mut branch.warnings);
    branch.warnings = early;
    zero_amplitude_warning(&mut branch, p.inner.modes());
    let planar = p.inner.states() == 2;
    let off = p.inner.trivial_bound();
    let far_dropped = p.inner.far_dropped.get();
    let states = p.inner.states();
    // Across a jump or a kink D is not accurate enough to place a point.
    let mut flat = Vec::new();
    if planar && !rough {
        let folds = flat_folds(&branch);
        p.inner.set_modes(GATE);
        flat = locate_flat_folds(&mut p, &branch, &folds, opts, cancel);
    }
    gate_warnings(&mut branch, &p.inner.gated, planar, jumps, off, &flat);
    doubt_warning(&mut branch, &p.inner.doubted);
    let (free, params, ncol) = match start {
        CycleStart::Orbit(s) => (s.free, &s.params, s.ncol),
        CycleStart::Hopf(h) => (h.free, &h.params, h.ncol),
        CycleStart::Pd(s) => (s.free, &s.params, s.ncol),
    };
    // A recursion cap error in the coefficients ends the run with that error (SPEC 8af-5).
    if let Err(e) = normal::attach_coefficients(model, &mut branch, free, params, ncol) {
        branch.end_with_error(e);
    }
    if planar && !rough {
        check_fold_coefficients(&mut branch);
    }
    add_flat_folds(&mut branch, flat);
    if far_dropped && false_turn(&branch) {
        branch.warnings.push(
            "no LPC point is placed where the multiplier that passes 1 at a fold of cycles stays \
             below 1e-13, or above 1e13, on both sides: such a sign change of the fold test \
             comes from the error of the mesh; increase NTST or NCOL"
                .into(),
        );
    }
    floquet_warning_for(&mut branch, 1, jumps, true);
    lost_warnings(&mut branch);
    if ncol == 2 && !rough {
        coarse_mesh_warning(&mut branch, states);
    }
    vertical_warning(&mut branch, opts.tol_x, |_, _| false);
    vertical_fold_warnings(&mut branch, opts.tol_x);
    if let (CycleStart::Hopf(h), Some(first)) = (start, onset) {
        branch
            .warnings
            .extend(onset_warning(model, h, opts, cancel, first));
    }
    // The last entry of a point of a cycle branch is the period.
    rounding_warning(&mut branch, params, &[free], &[0], opts);
    Ok(branch)
}

/// The problem of a cycle run, its first orbit, the tangent there when the start gives one,
/// and the options of the run. A start from a Hopf point fills `onset`.
#[allow(clippy::type_complexity)]
fn first_orbit<'a>(
    model: &'a mut dyn ModelEval,
    start: &CycleStart,
    opts: &Options,
    cancel: &AtomicBool,
    early: &mut Vec<String>,
    onset: &mut Option<Onset>,
) -> Result<
    (
        Scaled<CycleProblem<'a>>,
        Vec<f64>,
        Option<Vec<f64>>,
        Options,
    ),
    EngineError,
> {
    Ok(match start {
        CycleStart::Orbit(setup) => {
            let mut p = Scaled::cycle(CycleProblem::new(model, setup)?);
            let mut x = setup.profile.clone();
            x.push(setup.period);
            x.push(setup.params[setup.free]);
            p.scale(&mut x);
            let x0 = fixed_alpha(&mut p, x, opts, cancel)?;
            (p, x0, None, opts.clone())
        }
        CycleStart::Hopf(h) => {
            let ((p, x0, t0), first) = hopf_start(model, h, opts, cancel, early)?;
            *onset = Some(first);
            let what = "a Hopf point; the branch leaves it with growing amplitude";
            (p, x0, Some(t0), switched(opts, what, early))
        }
        CycleStart::Pd(s) => {
            let (p, x0, t0) = pd_start(model, s, opts, cancel, early)?;
            let what = "a PD point; the two directions give the same orbits, half a period apart";
            (p, x0, Some(t0), switched(opts, what, early))
        }
    })
}

/// Below this size, relative to 1 plus the largest state, the first step off a Hopf point
/// is lost in the rounding of the equilibrium.
const FLAT: f64 = 1e-8;

/// Whether all points of `profile`, `n` states each, are the same to rounding, relative to
/// the largest entry, so that the answer does not depend on the units of the states. No
/// solve can start from such an orbit: the phase condition has no derivative to hold on to.
pub(crate) fn constant_orbit(profile: &[f64], n: usize) -> bool {
    let tol = 1e-12 * profile.iter().fold(0.0_f64, |m, x| m.max(x.abs()));
    n > 0
        && profile
            .chunks_exact(n)
            .all(|row| row.iter().zip(profile).all(|(a, b)| (a - b).abs() <= tol))
}

/// Puts an error of the first orbit into the words of the start, where they are known.
fn start_error(e: EngineError, start: &CycleStart, opts: &Options, jumps: u8) -> EngineError {
    // Only a failed solve is explained by the start; anything else keeps its own words.
    if !matches!(
        e,
        EngineError::Singular(_) | EngineError::NewtonFailed { .. }
    ) {
        return e;
    }
    let largest = |v: &[f64]| v.iter().fold(0.0_f64, |m, x| m.max(x.abs()));
    match start {
        CycleStart::Orbit(s) => {
            let n = s.profile.len() / (s.ntst * s.ncol + 1).max(1);
            if constant_orbit(&s.profile, n) {
                return EngineError::BadProblem(
                    "the start orbit does not oscillate: all its points are the same, so it \
                     is no cycle; give an orbit of one period"
                        .into(),
                );
            }
        }
        CycleStart::Hopf(h) => {
            // The default H0 is never blamed, whatever the size of the states.
            if opts.h0 < Options::default().h0 && opts.h0 < FLAT * (1.0 + largest(&h.u0)) {
                return EngineError::BadProblem(format!(
                    "the first step H0 = {:e} is too small: the first orbit cannot be told \
                     apart from the equilibrium; raise H0",
                    opts.h0
                ));
            }
        }
        CycleStart::Pd(_) => {}
    }
    match e {
        EngineError::Singular(m) if jumps != 0 => EngineError::Singular(format!(
            "{m}; the model uses {}, so the right-hand side may jump along the orbit, and \
             cycle continuation does not follow jumps of the right-hand side",
            jumps::names(jumps)
        )),
        e => e,
    }
}

/// Adds the warnings of `lost::lost_points` to a cycle branch.
fn lost_warnings(branch: &mut Branch) {
    let points: Vec<_> = branch
        .points
        .iter()
        .map(|p| (p.alpha, lost::count(Spectrum::Cycle, &p.eigenvalues)))
        .collect();
    let specials = branch.specials.iter().map(|s| (s.index, s.label.as_str()));
    let found = lost::lost_points(Spectrum::Cycle, &points, specials, false, &[]);
    branch.warnings.extend(found);
}

/// Corrects a guessed orbit (scaled unknowns) at fixed alpha.
pub(crate) fn fixed_alpha<P: Problem>(
    p: &mut Scaled<P>,
    x: Vec<f64>,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Vec<f64>, EngineError> {
    let dim = x.len();
    let mut fix = vec![0.0; dim];
    fix[dim - 1] = 1.0;
    match correct(p, &x, &fix, 0.0, x.clone(), opts, cancel) {
        Corrected::Done { x, .. } => Ok(x),
        Corrected::Failed => Err(EngineError::NewtonFailed {
            iters: opts.max_newton,
            residual: f64::NAN,
        }),
        Corrected::Stop(r) => Err(stop_error(r)),
    }
}

/// The first orbit next to a Hopf point and the tangent there, in scaled unknowns.
///
/// At the Hopf point A q = i omega q, and the linearized flow has the solutions
/// Re(c q e^{i omega t}). With T = 2 pi / omega and t = T tau, the first orbit is
/// u(tau) = u0 + eps phi(tau), phi = Re(q e^{2 pi i tau}) = q_re cos 2 pi tau - q_im sin
/// 2 pi tau, at the period 2 pi / omega and the Hopf parameter value. The correction keeps
/// the component along phi fixed at eps (the hyperplane through the guess orthogonal to
/// phi), and the tangent is bordered by phi, so the run leaves with growing amplitude.
fn hopf_start<'a>(
    model: &'a mut dyn ModelEval,
    h: &HopfStart,
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
) -> Result<(Start<CycleProblem<'a>>, Onset), EngineError> {
    let n = model.n();
    let len = check_dims(model, h.free, &h.params, h.ntst, h.ncol)?;
    if h.u0.len() != n {
        return Err(EngineError::BadProblem(format!(
            "expected {n} values of the equilibrium, got {}",
            h.u0.len()
        )));
    }
    if h.u0.iter().chain(&h.params).any(|v| !v.is_finite()) {
        return Err(EngineError::BadProblem(
            "the Hopf point has NaN or infinite values".into(),
        ));
    }
    let mut pv = h.params.clone();
    pv.push(0.0);
    let mut a = vec![0.0; n * n];
    model.eval(&EntryKind::JacU, &h.u0, &pv, &[], &mut a)?;
    let eigs = eigenvalues(&a, n)?;
    let Some(&(re, omega)) = eigs
        .iter()
        .filter(|e| e.1 > 0.0)
        .min_by(|x, y| x.0.abs().total_cmp(&y.0.abs()))
    else {
        return Err(EngineError::BadProblem(
            "the Jacobian at the start has no complex pair of eigenvalues; start from a \
             Hopf point"
                .into(),
        ));
    };
    if re.abs() > 1e-6 * omega.max(1.0) {
        warnings.push(format!(
            "the start is not a Hopf point to 1e-6: the closest pair is {re:e} +- {omega} i"
        ));
    }
    let (qr, qi) = eigvec(&a, n, (re, omega))?;
    // The sizes come from NTST and NCOL, so these allocations fail with an error instead
    // of aborting, until CycleProblem::new has checked the largest one.
    let nm = len / n - 1;
    let mut phi = try_zeros(Some(len))?;
    for (kk, row) in phi.chunks_exact_mut(n).enumerate() {
        let th = 2.0 * PI * kk as f64 / nm as f64;
        let (sn, cs) = th.sin_cos();
        for (c, v) in row.iter_mut().enumerate() {
            *v = qr[c] * cs - qi[c] * sn;
        }
    }
    let mut base = try_zeros(Some(len))?;
    for row in base.chunks_exact_mut(n) {
        row.copy_from_slice(&h.u0);
    }
    let period = 2.0 * PI / omega;
    let guess = |eps: f64| -> Result<Vec<f64>, EngineError> {
        let mut g = try_zeros(Some(len))?;
        for ((g, u), f) in g.iter_mut().zip(&base).zip(&phi) {
            *g = u + eps * f;
        }
        Ok(g)
    };
    let setup = CycleSetup::new(
        h.free,
        h.params.clone(),
        h.ntst,
        h.ncol,
        guess(opts.h0)?,
        period,
    );
    let p = Scaled::cycle(CycleProblem::new(model, &setup)?);
    let mut dir = phi.clone();
    dir.extend([0.0, 0.0]);
    let dir = unit_direction(&p, dir, "Hopf eigenvector")?;
    let mut x0 = base.clone();
    x0.push(period);
    x0.push(h.params[h.free]);
    p.scale(&mut x0);
    let mut p = p;
    let mut again = |q: &mut CycleProblem<'a>, eps: f64| {
        q.set_reference(&guess(eps)?);
        Ok(())
    };
    let mut found = branch_off(&mut p, &x0, &dir, opts.h0, opts, cancel, &mut again);
    // A first amplitude in the units of the states, for a model whose states are far from
    // 1 in size. An H0 that was given stays.
    let given = opts.h0_given || opts.h0 != Options::default().h0;
    if !given
        && matches!(
            found,
            Err(EngineError::NewtonFailed { .. } | EngineError::Singular(_))
        )
        && let Some(eps) = state_amplitude(&h.u0, &qr, &qi, opts.h0)
    {
        again(&mut p.inner, eps)?;
        match branch_off(&mut p, &x0, &dir, eps, opts, cancel, &mut again) {
            // The size of the states is only a guess at the size of the cycles: an orbit
            // far from the Hopf point is not the first one of the branch.
            Ok(v) if near_hopf(&mut p, &v.0, &eigs, period) => {
                warnings.push(format!(
                    "no first cycle was found with the first amplitude H0 = {}, so it was \
                     taken as {}, a hundredth of the size of the states; for states far \
                     above 1 raise Hmax too, or rescale the model",
                    num(opts.h0),
                    num(eps)
                ));
                found = Ok(v);
            }
            // The first error says what to try.
            Err(EngineError::NewtonFailed { .. } | EngineError::Singular(_)) => {}
            Ok(_) => {}
            Err(e) => return Err(e),
        }
    }
    let (x, t) = found?;
    let last = x.len() - 1;
    let eps = (dir.iter().zip(&x).zip(&x0))
        .map(|((d, a), b)| d * (a - b))
        .sum();
    let along: f64 = dir.iter().zip(&t).map(|(d, v)| d * v).sum();
    let onset = Onset {
        eps,
        shift: x[last] - x0[last],
        slope: t[last] / along,
    };
    Ok(((p, x, t), onset))
}

/// Where the first orbit off a Hopf point lies on its branch.
#[derive(Clone, Copy)]
struct Onset {
    /// Its amplitude: the component along the unit Hopf eigenvector, in scaled unknowns.
    eps: f64,
    /// Its alpha minus the alpha of the Hopf point.
    shift: f64,
    /// d alpha / d eps there.
    slope: f64,
}

impl Onset {
    /// How far the orbit is from the law alpha = alpha_H + c eps^2 of the small cycles, which
    /// makes eps slope / 2 the shift: the difference of the two as a part of the larger one.
    /// With the next term, d eps^4, it is 1/2 or more once the branch has turned. Shifts up to
    /// `noise` say nothing and count as 0.
    fn off_law(&self, noise: f64) -> f64 {
        let law = 0.5 * self.eps * self.slope;
        let size = self.shift.abs().max(law.abs());
        if size > noise {
            (self.shift - law).abs() / size
        } else {
            0.0
        }
    }
}

/// [`Onset::off_law`] above which the branch may have turned before the first orbit. The
/// smaller orbits that are then solved decide.
const MAY_TURN: f64 = 0.4;

/// [`Onset::off_law`] up to which no turn lies between the Hopf point and the orbit.
const ON_LAW: f64 = 0.1;

/// Most halvings of the amplitude that are solved to see what lies before the first orbit.
const PROBES: usize = 10;

/// 2^(-1/3) and 2^(-2/3): two more orbits within each halving, so that two folds less than a
/// factor 2 apart in amplitude do not hide each other.
const BETWEEN: [f64; 2] = [0.7937005259840998, 0.6299605249474366];

/// Says what the branch leaves out before its first orbit. That orbit has the amplitude
/// `Options::h0` in the units of the states, so for a model in small units it can lie beyond
/// a fold of the branch, or outside the bounds while the Hopf point lies inside.
///
/// Smaller orbits are solved only when the first one gives a reason. The run is over then, so
/// no number of it depends on them.
fn onset_warning(
    model: &mut dyn ModelEval,
    h: &HopfStart,
    opts: &Options,
    cancel: &AtomicBool,
    first: Onset,
) -> Option<String> {
    let at = h.params[h.free];
    let (lo, hi) = opts.bounds;
    let room = |o: Onset| if o.shift < 0.0 { at - lo } else { hi - at };
    let outside = |o: Onset| o.shift.abs() > room(o);
    // Shifts and distances up to this say nothing: the Hopf value that another run found is
    // a bound only to rounding.
    let noise = 1e3 * opts.tol_x * (1.0 + at.abs());
    // A Hopf point on or outside a bound leaves no room that another H0 could use.
    if !(lo..=hi).contains(&at) || room(first) <= noise {
        return None;
    }
    let lost = outside(first);
    if !lost && first.off_law(noise) <= MAY_TURN {
        return None;
    }
    let mut turned = false;
    let mut advice = "give a smaller H0".to_string();
    let mut o = first;
    let turns = |m: Onset| m.slope * first.slope < 0.0 && (m.eps * m.slope).abs() > noise;
    let mut solve = |eps: f64| {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        let probe = Options {
            h0: eps,
            ..opts.clone()
        };
        let found = hopf_start(model, h, &probe, cancel, &mut Vec::new());
        found.ok().map(|(_, onset)| onset)
    };
    for _ in 0..PROBES {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        // The law puts an orbit outside the bounds at a quarter of the room.
        let part = if outside(o) {
            0.25 * room(o) / o.shift.abs()
        } else {
            0.0
        };
        let cut = if part > 0.0 {
            part.sqrt().min(0.5)
        } else {
            0.5
        };
        if cut == 0.5 && !turned {
            turned = BETWEEN.iter().any(|f| solve(f * o.eps).is_some_and(turns));
        }
        match solve(cut * o.eps) {
            Some(smaller) => o = smaller,
            None => break,
        }
        turned |= turns(o);
        if !outside(o) && o.off_law(noise) <= ON_LAW {
            advice += &format!(", such as {}", one_digit(o.eps));
            break;
        }
    }
    // Four digits: the projection that gives the amplitude rounds in the last ones.
    let h0: f64 = format!("{:.3e}", first.eps).parse().unwrap_or(first.eps);
    if lost {
        Some(format!(
            "the first cycle has the amplitude H0 = {h0:e} and lies outside Bounds, although \
             the Hopf point lies inside: {advice}"
        ))
    } else if turned {
        Some(format!(
            "the branch turns between the Hopf point and the first cycle, whose amplitude is \
             H0 = {h0:e}, so the LPC there is missing: {advice}"
        ))
    } else {
        None
    }
}

/// The positive number `v` cut to one digit, such as 3e-4.
fn one_digit(v: f64) -> String {
    let text = format!("{v:e}");
    let (digits, exponent) = text.split_once('e').unwrap_or((&text, "0"));
    format!("{}e{exponent}", &digits[..1])
}

/// The first orbit on the period-doubled branch and the tangent there, in scaled unknowns.
///
/// At the PD point the monodromy matrix has the multiplier -1, and the linearized flow has
/// a solution psi with psi(1) = -psi(0). Run twice, the orbit is a cycle of period 2T on
/// which the doubled branch crosses in a pitchfork, along psi on the first half and -psi
/// on the second. That direction is periodic and orthogonal to the phase condition of the
/// orbit run twice. Both are doubled onto [0, 1] and interpolated onto NTST intervals of
/// NCOL points, whose mesh points are evenly spaced in the index of the doubled mesh. The
/// correction then keeps the component along the direction at eps, as at a Hopf point.
fn pd_start<'a>(
    model: &'a mut dyn ModelEval,
    s: &PdStart,
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
) -> Result<Start<CycleProblem<'a>>, EngineError> {
    let n = model.n();
    let bad = |m: String| Err(EngineError::BadProblem(m));
    check_dims(model, s.free, &s.params, s.ntst, s.ncol)?;
    let nint = s.mesh.len().saturating_sub(1);
    if nint == 0
        || s.mesh[0] != 0.0
        || s.mesh[nint] != 1.0
        || !s.mesh.windows(2).all(|w| w[1] > w[0])
    {
        return bad("the mesh of a PD start must rise strictly from 0 to 1".into());
    }
    let pts = s.orbit.len() / n;
    if !s.orbit.len().is_multiple_of(n) || pts < 2 || !(pts - 1).is_multiple_of(nint) {
        return bad(format!(
            "expected the orbit at N m + 1 points of {n} values on {nint} mesh intervals, got \
             {} values",
            s.orbit.len()
        ));
    }
    if s.params.iter().any(|v| !v.is_finite()) {
        return bad("the PD point has NaN or infinite parameters".into());
    }
    let old_m = (pts - 1) / nint;
    let (psi, mu) = {
        let setup = CycleSetup::new(
            s.free,
            s.params.clone(),
            nint,
            old_m,
            s.orbit.clone(),
            s.period,
        );
        let mut src = CycleProblem::new(&mut *model, &setup)?;
        src.set_mesh(s.mesh.clone(), &s.orbit);
        let mut x = s.orbit.clone();
        x.extend([s.period, s.params[s.free]]);
        src.pd_eigenfunction(&x)?
    };
    if (mu + 1.0).abs() > PD_TOL {
        warnings.push(format!(
            "the start is not a PD point to {PD_TOL:e}: the multiplier closest to -1 is {mu}"
        ));
    }
    let mut doubled: Vec<f64> = s.mesh.iter().map(|t| t / 2.0).collect();
    doubled.extend(s.mesh[1..].iter().map(|t| 0.5 + t / 2.0));
    let mut orbit = s.orbit.clone();
    orbit.extend_from_slice(&s.orbit[n..]);
    let mut psi2 = psi.clone();
    psi2.extend(psi[n..].iter().map(|v| -v));
    // As at a Hopf point, the sizes from NTST and NCOL fail with an error, not an abort.
    let d = 2 * nint;
    let mut new = try_zeros(s.ntst.checked_add(1))?;
    for (i, t) in new.iter_mut().enumerate() {
        let r = i as f64 * d as f64 / s.ntst as f64;
        let j = (r.floor() as usize).min(d - 1);
        *t = doubled[j] + (r - j as f64) * (doubled[j + 1] - doubled[j]);
    }
    new[0] = 0.0;
    new[s.ntst] = 1.0;
    let basis = CollocationBasis::new(old_m)?;
    let u = mesh::interpolate(&basis, n, &doubled, &new, s.ncol, &orbit)?;
    let mut dir = mesh::interpolate(&basis, n, &doubled, &new, s.ncol, &psi2)?;
    let setup = CycleSetup::new(s.free, s.params.clone(), s.ntst, s.ncol, u, 2.0 * s.period);
    let mut inner = CycleProblem::new(model, &setup)?;
    // Moved back out, not cloned, so no copy is made before the check in new.
    let u = setup.profile;
    inner.set_mesh(new, &u);
    let p = Scaled::cycle(inner);
    dir.extend([0.0, 0.0]);
    let dir = unit_direction(&p, dir, "PD eigenfunction")?;
    let mut x0 = u;
    x0.extend([2.0 * s.period, s.params[s.free]]);
    p.scale(&mut x0);
    let mut p = p;
    let (x, t) = branch_off(&mut p, &x0, &dir, opts.h0, opts, cancel, |_, _| Ok(()))?;
    Ok((p, x, t))
}

/// How far from 1 a multiplier may be and still count as near 1 in [`near_hopf`].
const NEAR_ONE: f64 = 0.5;

/// Whether the orbit `x` is near the Hopf point by its multipliers. There they are
/// exp(lambda T) for the eigenvalues lambda of the equilibrium, T = `period`, with 1 for
/// each of the critical pair, so at least as many of the orbit must be near 1 as of those.
/// The count does not depend on the units of the states or of the parameters.
fn near_hopf(p: &mut Scaled<CycleProblem>, x: &[f64], eigs: &[(f64, f64)], period: f64) -> bool {
    let near = |re: f64, im: f64| (re - 1.0).hypot(im) < NEAR_ONE;
    let there = eigs
        .iter()
        .filter(|(re, im)| {
            let (sn, cs) = (im * period).sin_cos();
            let size = pc_ir::hostmath::exp(re * period);
            near(size * cs, size * sn)
        })
        .count();
    let Ok(Some(mono)) = p.state_jacobian(x) else {
        return false;
    };
    // As at a point of the branch: multipliers that the matrix cannot give are not used,
    // and where it is too large to hold them `gate` leaves those of the intervals.
    let Ok(Some(mono)) = p.inner.gate(&p.xp, mono) else {
        return false;
    };
    let Ok(mut there_now) = eigenvalues(&mono, eigs.len()) else {
        return false;
    };
    p.refine_eigenvalues(x, &mut there_now).is_ok()
        && there_now.iter().filter(|m| near(m.0, m.1)).count() >= there
}

/// The first amplitude that goes with the size of the states that oscillate: [`FIRST_PART`]
/// of the root mean square of the equilibrium, each state weighted by its part of the Hopf
/// vector `qr + i qi`. `None` when that is no number above zero, or when `tried` and its
/// halvings have been near it already.
fn state_amplitude(u0: &[f64], qr: &[f64], qi: &[f64], tried: f64) -> Option<f64> {
    let largest = u0.iter().fold(0.0_f64, |m, u| m.max(u.abs()));
    let (mut sum, mut weight) = (0.0, 0.0);
    for ((u, r), i) in u0.iter().zip(qr).zip(qi) {
        let w = r * r + i * i;
        // Divided by the largest first, so that no square overflows.
        sum += w * (u / largest) * (u / largest);
        weight += w;
    }
    let eps = FIRST_PART * largest * (sum / weight).sqrt();
    let near = eps <= tried && eps >= tried / f64::from(1u32 << RETRIES);
    (eps.is_finite() && eps > 0.0 && !near).then_some(eps)
}

/// `d`, in the original unknowns, as a unit vector in the scaled unknowns of `p`.
pub(crate) fn unit_direction<P>(
    p: &Scaled<P>,
    mut d: Vec<f64>,
    what: &str,
) -> Result<Vec<f64>, EngineError> {
    p.scale(&mut d);
    let nrm = d.iter().map(|v| v * v).sum::<f64>().sqrt();
    if !(nrm.is_finite() && nrm > 0.0) {
        return Err(EngineError::Singular(format!("the {what} is zero")));
    }
    for v in d.iter_mut() {
        *v /= nrm;
    }
    Ok(d)
}

/// Corrects the first orbit at x0 + eps dir, keeping its component along the unit vector
/// `dir` at eps, with eps = `first` halved up to [`RETRIES`] times when the correction
/// fails. `retry` gets the problem and the new eps before each new attempt. Returns the
/// orbit and the tangent there, bordered by `dir`.
fn branch_off<'a>(
    p: &mut Scaled<CycleProblem<'a>>,
    x0: &[f64],
    dir: &[f64],
    first: f64,
    opts: &Options,
    cancel: &AtomicBool,
    mut retry: impl FnMut(&mut CycleProblem<'a>, f64) -> Result<(), EngineError>,
) -> Result<(Vec<f64>, Vec<f64>), EngineError> {
    let mut eps = first;
    for attempt in 0..=RETRIES {
        if attempt > 0 {
            eps /= 2.0;
            retry(&mut p.inner, eps)?;
        }
        let xg: Vec<f64> = x0.iter().zip(dir).map(|(x, d)| x + eps * d).collect();
        match correct(p, &xg, dir, 0.0, xg.clone(), opts, cancel) {
            Corrected::Done { x, .. } => {
                let (t, _) = tangent_or_kernel(p, &x, dir)?;
                return Ok((x, t));
            }
            Corrected::Failed => {}
            Corrected::Stop(r) => return Err(stop_error(r)),
        }
    }
    Err(EngineError::NewtonFailed {
        iters: opts.max_newton,
        residual: f64::NAN,
    })
}

/// The options of a run from a point the branch leaves one way only, with a warning when
/// `Options::direction` asks for the other.
pub(crate) fn switched(opts: &Options, what: &str, warnings: &mut Vec<String>) -> Options {
    if opts.direction < 0.0 {
        warnings.push(format!("the direction is ignored for a start from {what}"));
    }
    Options {
        direction: 1.0,
        ..opts.clone()
    }
}

/// The error behind a stop of the corrector.
pub(crate) fn stop_error(r: StopReason) -> EngineError {
    match r {
        StopReason::Cancelled => EngineError::Cancelled,
        StopReason::Error(e) => e,
        StopReason::Singular => EngineError::Singular("the bordered matrix at the start".into()),
        other => EngineError::BadProblem(format!("the start stopped with {other:?}")),
    }
}

/// Undoes the scaling of the profile in a point: the orbit values and the tangent, which
/// is normalized again to unit length.
pub(crate) fn unscale_point(pt: &mut Point, k: usize, s: f64) {
    for v in pt.u[..k].iter_mut() {
        *v /= s;
    }
    if pt.tangent.len() > k {
        for v in pt.tangent[..k].iter_mut() {
            *v /= s;
        }
        let nrm = pt.tangent.iter().map(|v| v * v).sum::<f64>().sqrt();
        if nrm.is_finite() && nrm > 0.0 {
            for v in pt.tangent.iter_mut() {
                *v /= nrm;
            }
        }
    }
}

/// Adds one warning for the points whose multipliers have none within [`TRIVIAL_TOL`]
/// of 1. On an LPC curve `trivial` is 2: the multiplier 1 is double there, with a Jordan
/// block, so an error e in the monodromy matrix moves the two by about sqrt(e), and their
/// mean, which moves by about e, is checked instead.
/// `jumps` holds the jumping operations of the model (see the module `jumps`); `period` says
/// that the last value of a point is the period of its orbit.
pub(crate) fn floquet_warning_for(branch: &mut Branch, trivial: usize, jumps: u8, period: bool) {
    let dist = |m: &(f64, f64)| (m.0 - 1.0).hypot(m.1);
    let (mut count, mut total, mut worst) = (0, 0, 0.0_f64);
    for pt in &branch.points {
        if pt.eigenvalues.is_empty() {
            continue;
        }
        total += 1;
        let d = if trivial < 2 {
            pt.eigenvalues
                .iter()
                .map(dist)
                .fold(f64::INFINITY, f64::min)
        } else {
            let mut near: Vec<&(f64, f64)> = pt.eigenvalues.iter().collect();
            near.sort_by(|a, b| dist(a).total_cmp(&dist(b)));
            match near[..] {
                [a, b, ..] => ((a.0 + b.0) / 2.0 - 1.0).hypot((a.1 + b.1) / 2.0),
                _ => f64::NAN,
            }
        };
        if d.is_nan() || d > TRIVIAL_TOL {
            count += 1;
            worst = if worst.is_nan() || d.is_nan() {
                f64::NAN
            } else {
                worst.max(d)
            };
        }
    }
    if count > 0 {
        let what = if trivial < 2 {
            "trivial Floquet multiplier"
        } else {
            "double trivial Floquet multiplier (by the mean of the two nearest 1)"
        };
        let why = if jumps != 0 {
            jump_reason(jumps)
        } else {
            mesh_reason(branch, period)
        };
        branch.warnings.push(format!(
            "{count} of {total} points have no {what} within {TRIVIAL_TOL:e} of 1 (largest \
             distance {worst:.3e}); {why}"
        ));
    }
}

/// Why the multipliers of a model that uses `jumps` may be wrong, and what helps.
pub(crate) fn jump_reason(jumps: u8) -> String {
    format!(
        "the model uses {}: if the orbit crosses a jump of the right-hand side, the multipliers \
         do not include its effect and a finer mesh will not help; otherwise increase NTST or \
         NCOL",
        jumps::names(jumps)
    )
}

/// Why the multipliers of a smooth model may be wrong on `branch`, and what helps. `period`
/// says that the last value of a point is the period of its orbit.
fn mesh_reason(branch: &Branch, period: bool) -> String {
    let (lo, hi) = branch
        .points
        .iter()
        .filter_map(|p| p.u.last())
        .fold((f64::INFINITY, 0.0_f64), |(lo, hi), &t| {
            (lo.min(t), hi.max(t))
        });
    let grew = if period && hi >= 4.0 * lo {
        "; the period grew fourfold or more along the branch, as near a homoclinic orbit, where a \
         finer mesh may not help"
    } else {
        ""
    };
    format!("the mesh is too coarse, increase NTST or NCOL{grew}")
}

/// Why the multipliers are lost where their spread is the cause: no mesh helps with that.
const SPREAD_REASON: &str = "the multipliers are too far apart for one matrix to hold them, and \
                             a finer mesh does not help";

/// [`floquet_warning_for`] without jumps and without periods.
#[cfg(test)]
fn floquet_warning(branch: &mut Branch, trivial: usize) {
    floquet_warning_for(branch, trivial, 0, false);
}

/// The warning of a branch that ended because the next orbit would have had a negative
/// amplitude, from the `modes` of its problem.
pub(crate) fn zero_amplitude_warning(branch: &mut Branch, modes: u8) {
    if modes & (CROSSED | SHRUNK) == CROSSED | SHRUNK
        && matches!(branch.stop, StopReason::StepTooSmall | StopReason::Singular)
    {
        branch.warnings.push(
            "the orbit has shrunk to zero amplitude, as at a Hopf point, where the family of \
             periodic orbits ends; the branch stops at the last point before it"
                .into(),
        );
    }
}

/// The warnings on the points where a multiplier is in doubt (the module `fast`). `doubted`
/// holds their (alpha, T) bits, with the multiplier. A large one has its own text, and it
/// must not stand for a point where the stability itself is in doubt.
fn doubt_warning(branch: &mut Branch, doubted: &HashMap<(u64, u64), (f64, f64)>) {
    let total = branch.points.len();
    for large in [false, true] {
        let mut found = branch
            .points
            .iter()
            .filter_map(|pt| {
                let period = pt.u.last().copied().unwrap_or(f64::NAN);
                doubted.get(&(pt.alpha.to_bits(), period.to_bits()))
            })
            .filter(|z| (z.0.hypot(z.1) > 1.0 / SMALL) == large);
        let Some(&(re, im)) = found.next() else {
            continue;
        };
        let count = 1 + found.count();
        let first = if im == 0.0 {
            format!("{re:.3e}")
        } else {
            format!("a pair of modulus {:.3e}", re.hypot(im))
        };
        branch.warnings.push(if large {
            format!(
                "at {count} of {total} points a large Floquet multiplier is wrong (the first is \
                 the one shown as {first}): along its direction the Jacobian grows much faster \
                 than that number says, so a mesh interval is too long for it. Increase NTST; \
                 it lies far outside the unit circle either way, and its size does not spoil the \
                 others"
            )
        } else {
            format!(
                "at {count} of {total} points a Floquet multiplier is wrong (the first is the \
                 one shown as {first}): along its direction the Jacobian grows or decays much \
                 faster than that number says, so a mesh interval is too long for it. Increase \
                 NTST, which may need to be many times larger, and do not read the stability \
                 from that multiplier"
            )
        });
    }
}

/// Above this [`jump_estimate`] a mesh of two collocation points is too coarse. On ten models
/// with a known period the estimate was at most 0.73 where the period was right to 1e-4 and
/// at least 3.7 where it was off by 1 per cent or more. With three or more collocation
/// points no such limit separates the two, since the period converges faster than the orbit.
const COARSE: f64 = 1.5;

/// Warns once where the mesh of a smooth cycle branch of two collocation points is too
/// coarse for some orbit of it.
fn coarse_mesh_warning(branch: &mut Branch, states: usize) {
    let Ok(basis) = CollocationBasis::new(2) else {
        return;
    };
    let coarse = branch.points.iter().any(|p| {
        let profile = p.u.len().saturating_sub(1);
        p.mesh.len() > 2
            && profile == (2 * (p.mesh.len() - 1) + 1) * states
            && mesh::jump_estimate(&basis, states, &p.mesh, &p.u[..profile]) > COARSE
    });
    if coarse {
        branch.warnings.push(
            "the mesh is too coarse for NCOL 2: the jumps of the second derivative of the \
             orbit between its intervals are so large that the orbit and its period may be \
             wrong by a percent or more; increase NTST or NCOL"
                .into(),
        );
    }
}

/// The warnings on what `GATE` changed: the points whose multipliers are not those of the
/// monodromy matrix, and on a planar cycle the folds that the flat LPC test cannot place.
/// `jumps` holds the jumping operations of the model (see the module `jumps`).
fn gate_warnings(
    branch: &mut Branch,
    gated: &HashMap<(u64, u64), bool>,
    planar: bool,
    jumps: u8,
    off: f64,
    placed: &[SpecialPoint],
) {
    let key = |pt: &Point| {
        let period = pt.u.last().copied().unwrap_or(f64::NAN);
        (pt.alpha.to_bits(), period.to_bits())
    };
    let spread = |pt: &Point| gated.get(&key(pt)) == Some(&true);
    let gated = || {
        branch
            .points
            .iter()
            .filter(|pt| gated.contains_key(&key(pt)))
    };
    let count = gated().count();
    if count > 0 {
        let total = branch.points.len();
        // A planar point has none when the determinant is not a finite number.
        let none = gated().filter(|pt| pt.eigenvalues.is_empty()).count();
        let given = "1 and exp of the integral of the trace of the Jacobian";
        let what = if !planar {
            "they are left out, the stability is not known and no PD or NS point is \
             placed there"
                .into()
        } else if none == 0 {
            format!("they are {given} there")
        } else if none == count {
            "exp of the integral of the trace of the Jacobian, one of them, is not a finite \
             number there, so they are left out and the stability is not known"
                .into()
        } else {
            format!(
                "they are {given} at {} of them; at the other {none} that number is not \
                 finite, so they are left out and the stability is not known",
                count - none
            )
        };
        // A planar point is also checked for its second multiplier, against the determinant.
        let second = if planar {
            ", or the other one does not match exp of the integral of the trace"
        } else {
            ""
        };
        let head = format!(
            "at {count} of {total} points the monodromy matrix cannot give the Floquet \
             multipliers (no trivial Floquet multiplier within {off} of 1{second})"
        );
        let why = if jumps != 0 {
            jump_reason(jumps)
        } else if gated().all(spread) {
            SPREAD_REASON.into()
        } else {
            mesh_reason(branch, true)
        };
        branch.warnings.push(format!("{head}; {what}; {why}"));
    }
    if !planar {
        return;
    }
    let mut folds = flat_folds(branch);
    folds.retain(|&(_, b)| !placed.iter().any(|s| s.index == b));
    branch.warnings.extend(fold_warning(&folds));
}

/// The places of a planar branch where the other multiplier passes 1 while the parameter is
/// flat to rounding and no LPC point is near, each given by the two points around it. They
/// are neighbours, or have between them one flat point whose multiplier counts as 1 to
/// rounding and so has no side.
fn flat_folds(branch: &Branch) -> Vec<(usize, usize)> {
    // `None` where the parameter is not flat, `Some(None)` where it is and there is no side.
    let side = |pt: &Point| {
        let flat = pt.codim2.first().is_some_and(|v| v.abs() <= LPC_FLOOR);
        let mu = nontrivial(&pt.eigenvalues);
        let m = mu.first().filter(|_| flat)?;
        Some(side_of_one(m.0, trivial_error(&pt.eigenvalues)))
    };
    let sides: Vec<_> = branch.points.iter().map(side).collect();
    (1..sides.len())
        .filter_map(|b| {
            let to = sides[b]??;
            let a = match sides[b - 1]? {
                Some(_) => b - 1,
                None => b.checked_sub(2)?,
            };
            (sides[a]?? != to).then_some((a, b))
        })
        .filter(|&(a, b)| {
            !branch
                .specials
                .iter()
                .any(|s| s.label == "LPC" && s.index >= a && s.index <= b + 1)
        })
        .collect()
}

/// The warning on the folds that no LPC point marks, each given by the two points around it:
/// up to three are named, more are counted as well.
fn fold_warning(folds: &[(usize, usize)]) -> Option<String> {
    let pair = |&(a, b): &(usize, usize)| format!("between points {a} and {b}");
    let flat = "but the parameter is flat to rounding there";
    let named: Vec<String> = folds.iter().take(3).map(pair).collect();
    let list = match named.as_slice() {
        [] => return None,
        [one] => {
            return Some(format!(
                "a fold of cycles lies {one} (the multiplier passes 1), {flat}, so no LPC \
                 point is placed"
            ));
        }
        [first @ .., last] => format!("{} and {last}", first.join(", ")),
    };
    let head = if folds.len() > 3 {
        format!("{} folds of cycles, the first three {list}", folds.len())
    } else {
        format!("folds of cycles lie {list}")
    };
    Some(format!(
        "{head} (the multiplier passes 1 there), {flat}, so no LPC points are placed"
    ))
}

/// The problem of a run, its first point and the tangent there, in scaled unknowns.
pub(crate) type Start<P> = (Scaled<P>, Vec<f64>, Vec<f64>);

/// A cycle problem in scaled unknowns: the first `k` values (the profile) times `s`, the
/// rest as they are.
pub(crate) struct Scaled<P> {
    pub(crate) inner: P,
    /// Number of profile values.
    pub(crate) k: usize,
    pub(crate) s: f64,
    /// x in the original unknowns.
    xp: Vec<f64>,
    border: Vec<f64>,
}

impl<'a> Scaled<CycleProblem<'a>> {
    /// The scaled P5 cycle problem.
    pub(crate) fn cycle(inner: CycleProblem<'a>) -> Scaled<CycleProblem<'a>> {
        let (k, points) = (inner.profile_len(), inner.points());
        Scaled::new(inner, k, points)
    }
}

impl<P> Scaled<P> {
    /// `inner` with its first `k` unknowns, the profile at `points` points, scaled by
    /// 1 / sqrt(points - 1).
    pub(crate) fn new(inner: P, k: usize, points: usize) -> Scaled<P>
    where
        P: Problem,
    {
        let dim = inner.dim();
        Scaled {
            inner,
            k,
            s: 1.0 / ((points - 1) as f64).sqrt(),
            xp: vec![0.0; dim],
            border: vec![0.0; dim],
        }
    }

    /// Original unknowns to scaled ones, in place.
    pub(crate) fn scale(&self, x: &mut [f64]) {
        for v in x[..self.k].iter_mut() {
            *v *= self.s;
        }
    }

    /// Scaled `x` to the original unknowns in `self.xp`.
    fn load(&mut self, x: &[f64]) {
        let (k, s) = (self.k, self.s);
        for (i, (o, v)) in self.xp.iter_mut().zip(x).enumerate() {
            *o = if i < k { v / s } else { *v };
        }
    }
}

impl<P: Problem> Problem for Scaled<P> {
    fn step_blocks(&self) -> usize {
        self.inner.step_blocks()
    }

    fn dim(&self) -> usize {
        self.inner.dim()
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.load(x);
        self.inner.residual(&self.xp, out)
    }

    /// The dense Jacobian in scaled unknowns is J S^-1: profile columns divided by s.
    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.load(x);
        self.inner.jacobian(&self.xp, out)?;
        if !out.is_empty() {
            let rows = self.dim() - 1;
            for v in out[..rows * self.k].iter_mut() {
                *v /= self.s;
            }
        }
        Ok(())
    }

    fn jacobian_len(&self) -> usize {
        0
    }

    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        self.load(x);
        self.inner.state_jacobian(&self.xp)
    }

    fn refine_eigenvalues(
        &mut self,
        _x: &[f64],
        eigs: &mut [(f64, f64)],
    ) -> Result<(), EngineError> {
        // The same x as in `state_jacobian`, so `xp` holds it: no second scaling.
        self.inner.refine_eigenvalues(&self.xp, eigs)
    }

    fn ep_tests(&self) -> bool {
        false
    }

    fn floor_step(&self, x: &[f64], dx: &[f64], tol_x: f64) -> bool {
        self.inner.floor_step(x, dx, tol_x)
    }

    fn floor_residual(&mut self, x: &[f64], tol_f: f64) -> Result<bool, EngineError> {
        self.load(x);
        self.inner.floor_residual(&self.xp, tol_f)
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        self.inner.codim2_labels()
    }

    fn codim2_tests(
        &mut self,
        x: &[f64],
        tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        self.load(x);
        self.inner.codim2_tests(&self.xp, tangent, eigs)
    }

    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        self.inner.codim2_label(i, eigs)
    }

    /// Of the wrapped problems with a long product only the NS curve reads `x`, and only kappa,
    /// which lies past the profile and so is not scaled.
    fn codim2_scaled(&self, i: usize, x: &[f64], eigs: &[(f64, f64)]) -> Option<(f64, i32)> {
        self.inner.codim2_scaled(i, x, eigs)
    }

    fn crossing_ok(&self, i: usize, a: f64, b: f64) -> bool {
        self.inner.crossing_ok(i, a, b)
    }

    fn noise_bracket(&self, i: usize, a: &[(f64, f64)], b: &[(f64, f64)]) -> bool {
        self.inner.noise_bracket(i, a, b)
    }

    fn accept(&mut self, x: &[f64]) -> Result<(), EngineError> {
        self.load(x);
        self.inner.accept(&self.xp)
    }

    fn in_zero_tail(&self) -> bool {
        self.inner.in_zero_tail()
    }

    fn mesh(&self) -> Vec<f64> {
        self.inner.mesh()
    }

    /// The monitor sees the original unknowns. Interpolation is linear, so the scaled
    /// tangent is interpolated as it is and then normalized again.
    fn adapt(&mut self, x: &mut [f64], v: &mut [f64], failed: bool) -> bool {
        self.load(x);
        if !self.inner.adapt(&mut self.xp, v, failed) {
            return false;
        }
        x.copy_from_slice(&self.xp);
        self.scale(x);
        let nrm = v.iter().map(|t| t * t).sum::<f64>().sqrt();
        for t in v.iter_mut() {
            *t /= nrm;
        }
        true
    }

    /// With y = S z, [J S^-1; bᵀ] y = r is [J; (S b)ᵀ] z = r.
    fn bordered_solve(
        &mut self,
        jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        if border.len() != self.border.len() || sol.len() != self.border.len() {
            return Err(EngineError::BadProblem(
                "bordered_solve: wrong lengths".into(),
            ));
        }
        let (k, s) = (self.k, self.s);
        for (i, (o, b)) in self.border.iter_mut().zip(border).enumerate() {
            *o = if i < k { s * b } else { *b };
        }
        let det = self.inner.bordered_solve(jac, &self.border, rhs, sol)?;
        self.scale(sol);
        Ok(det)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_fold_warning_names_up_to_three_folds_and_counts_the_rest() {
        let of = |f: &[(usize, usize)]| fold_warning(f).unwrap_or_default();
        assert_eq!(fold_warning(&[]), None);
        assert_eq!(
            of(&[(41, 42)]),
            "a fold of cycles lies between points 41 and 42 (the multiplier passes 1), but \
             the parameter is flat to rounding there, so no LPC point is placed"
        );
        assert_eq!(
            of(&[(1, 2), (6, 7)]),
            "folds of cycles lie between points 1 and 2 and between points 6 and 7 (the \
             multiplier passes 1 there), but the parameter is flat to rounding there, so no \
             LPC points are placed"
        );
        assert!(of(&[(1, 2), (6, 7), (8, 9)]).starts_with(
            "folds of cycles lie between points 1 and 2, between points 6 and 7 and between \
             points 8 and 9 ("
        ));
        assert!(
            of(&[(1, 2), (6, 7), (8, 9), (11, 12), (19, 20)]).starts_with(
                "5 folds of cycles, the first three between points 1 and 2, between points 6 and \
             7 and between points 8 and 9 ("
            )
        );
    }

    fn branch_of(mults: &[&[(f64, f64)]]) -> Branch {
        let points = mults
            .iter()
            .map(|m| Point {
                u: vec![0.0],
                alpha: 0.0,
                tangent: Vec::new(),
                eigenvalues: m.to_vec(),
                tests: [f64::NAN; 3],
                codim2: Vec::new(),
                h: 0.1,
                newton_iters: 2,
                mesh: Vec::new(),
            })
            .collect();
        Branch {
            points,
            specials: Vec::new(),
            stop: StopReason::MaxSteps,
            warnings: Vec::new(),
        }
    }

    /// The large multiplier at one point and a small one at a later point are two different
    /// findings: the text for the large one says that the stability can still be read.
    #[test]
    fn a_wrong_large_multiplier_does_not_hide_a_wrong_small_one() {
        let ok: &[(f64, f64)] = &[(1.0, 0.0), (0.3, 0.0)];
        let mut b = branch_of(&[ok, ok, ok]);
        let mut doubted = HashMap::new();
        for (i, mu) in [(2.5e13, 0.0), (0.97, 0.0), (3e13, 0.0)]
            .into_iter()
            .enumerate()
        {
            b.points[i].alpha = i as f64;
            doubted.insert(((i as f64).to_bits(), 0.0_f64.to_bits()), mu);
        }
        doubt_warning(&mut b, &doubted);
        let w = &b.warnings;
        assert_eq!(w.len(), 2, "{w:?}");
        assert!(
            w[0].starts_with("at 1 of 3 points a Floquet multiplier is wrong"),
            "{w:?}"
        );
        assert!(w[0].contains("shown as 9.700e-1"), "{w:?}");
        assert!(
            w[1].starts_with("at 2 of 3 points a large Floquet multiplier is wrong"),
            "{w:?}"
        );
        assert!(w[1].contains("shown as 2.500e13"), "{w:?}");
    }

    #[test]
    fn a_fold_is_seen_across_one_flat_point_whose_multiplier_is_one() {
        let of = |mults: &[f64]| {
            let at: Vec<[(f64, f64); 2]> = mults.iter().map(|&m| [(1.0, 0.0), (m, 0.0)]).collect();
            let mut b = branch_of(&at.iter().map(|m| &m[..]).collect::<Vec<_>>());
            b.points.iter_mut().for_each(|p| p.codim2 = vec![1e-9]);
            flat_folds(&b)
        };
        assert_eq!(of(&[0.5, 1.5]), [(0, 1)]);
        // A point whose multiplier is 1 to rounding has no side, and hid the fold.
        assert_eq!(of(&[0.5, 1.0 + 1e-12, 1.5]), [(0, 2)]);
        assert_eq!(of(&[0.5, 1.0 + 1e-12, 0.5]), []);
        assert_eq!(of(&[0.5, 1.0, 1.0, 1.5]), []);
        // A point whose parameter is not flat is not stepped over.
        let at = [
            [(1.0, 0.0), (0.5, 0.0)],
            [(1.0, 0.0), (1.0, 0.0)],
            [(1.0, 0.0), (1.5, 0.0)],
        ];
        let mut b = branch_of(&[&at[0], &at[1], &at[2]]);
        b.points.iter_mut().for_each(|p| p.codim2 = vec![1e-9]);
        b.points[1].codim2 = vec![0.1];
        assert_eq!(flat_folds(&b), []);
    }

    #[test]
    fn a_split_double_multiplier_passes_on_its_mean() {
        // 1 +- 2e-3 is what an error of 4e-6 does to a Jordan block at 1.
        let split: &[(f64, f64)] = &[(1.002, 0.0), (0.998, 0.0), (0.3, 0.0)];
        let pair: &[(f64, f64)] = &[(1.0, 2e-3), (1.0, -2e-3), (0.3, 0.0)];
        let mut b = branch_of(&[split, pair]);
        floquet_warning(&mut b, 2);
        assert!(b.warnings.is_empty(), "{:?}", b.warnings);
        let mut b = branch_of(&[split, pair]);
        floquet_warning(&mut b, 1);
        assert_eq!(b.warnings.len(), 1);
        assert!(b.warnings[0].contains("2 of 2 points"), "{:?}", b.warnings);
    }

    #[test]
    fn a_shifted_double_multiplier_gets_a_warning() {
        let shifted: &[(f64, f64)] = &[(1.003, 0.0), (0.999, 0.0), (0.3, 0.0)];
        let good: &[(f64, f64)] = &[(1.0 + 1e-7, 0.0), (1.0 - 1e-7, 0.0), (0.3, 0.0)];
        let single: &[(f64, f64)] = &[(1.0, 0.0)];
        let mut b = branch_of(&[shifted, good]);
        floquet_warning(&mut b, 2);
        assert_eq!(b.warnings.len(), 1);
        let w = &b.warnings[0];
        assert!(w.contains("1 of 2 points") && w.contains("1.000e-3"), "{w}");
        assert!(w.contains("double"), "{w}");
        // A point without two multipliers cannot have a double one.
        let mut b = branch_of(&[single]);
        floquet_warning(&mut b, 2);
        assert!(b.warnings[0].contains("1 of 1 points") && b.warnings[0].contains("NaN"));
    }
}
