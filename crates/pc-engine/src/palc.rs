//! Pseudo-arclength continuation with step control (SPEC section 5).
//!
//! The tangent solves the bordered system `[F_x; v_prevᵀ] v = e_N` and is scaled to unit
//! length. A step predicts `x + h v` and corrects with Newton's method on
//! `G(x) = (F(x), vᵀ(x - x_k) - h)`. The scheme follows Keller (1977) and Allgower and
//! Georg (1990), Chapter 2; the step rules and tolerances are those of SPEC section 5.

use crate::branch::{Branch, Options, Point, SpecialPoint, StopReason};
use crate::error::EngineError;
use crate::locate::{BP_POLE, OTHER_FAILURE, detect_tests, distance, on_step};
use crate::lost::{self, Spectrum};
use crate::problem::Problem;
use crate::tests_fn;
use pc_linalg::{null_right, singular_values};
use std::sync::atomic::{AtomicBool, Ordering};

/// Maps an error met during a run to the reason the branch stops. Every error that ends a
/// run goes through here, so this is the only place where errors become a `StopReason`.
/// A singular bordered matrix at a branch point is not an error of the run: `correct` accepts
/// a predictor that already solves the system, and `tangent_or_kernel` turns it into a zero
/// of psi_BP. A singular matrix at a trial iterate of a step halves the step, as a failed
/// corrector does. Other singular matrices reach here and stop the run.
pub(crate) fn classify(e: EngineError) -> StopReason {
    match e {
        EngineError::Singular(_) => StopReason::Singular,
        EngineError::Cancelled => StopReason::Cancelled,
        other => StopReason::Error(other),
    }
}

/// Inf-norm that propagates NaN: any NaN element gives NaN, so `norm_inf(v) <= tol` is
/// false for a vector with a NaN in it.
pub(crate) fn norm_inf(v: &[f64]) -> f64 {
    v.iter().fold(0.0, |m, x| {
        if m.is_nan() || x.is_nan() {
            f64::NAN
        } else {
            m.max(x.abs())
        }
    })
}

fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

/// Outcome of one corrector call.
pub(crate) enum Corrected {
    Done {
        x: Vec<f64>,
        iters: usize,
    },
    /// No convergence (or a non-finite model value); the caller may shorten the step.
    Failed,
    Stop(StopReason),
}

/// Numbers of work vectors per unknown that one step may take beside its dense blocks: the
/// new point twice (kept and handed to the reader) with its state, tangent and mesh, and
/// the vectors of the corrector, the tangent and the tests.
const STEP_VECTORS: usize = 64;

/// Numbers of vectors per unknown that a step takes beside its dense blocks. A step measured up
/// to 600 states takes at most about 20; a part of them is there before the question is asked.
const BLOCK_VECTORS: usize = 8;

/// Numbers per unknown that one step of a problem with its own storage, a cycle, takes anew
/// (measured: about 5).
const MESH_VECTORS: usize = 8;

/// The numbers that one step of a dense problem holds beside the points: its blocks
/// ([`Problem::step_blocks`]), its vectors and what the matrix products pack, those of its
/// eigenvalues included. 0 for a problem that keeps its Jacobian in its own storage.
fn dense_step(p: &dyn Problem) -> usize {
    let n = p.dim();
    if p.jacobian_len() != n.saturating_sub(1).saturating_mul(n) {
        return 0;
    }
    n.saturating_mul(n)
        .saturating_mul(p.step_blocks())
        .saturating_add(n.saturating_mul(BLOCK_VECTORS))
        .saturating_add(pc_linalg::reflector_numbers(n))
}

/// What a step says when the memory does not give what it takes.
const NO_STEP_MEMORY: &str = "not enough memory for another step; ask for fewer steps, fewer \
    states or, for a cycle, a smaller NTST";

/// What a branch says when even its first step does not fit: fewer steps would not help.
const NO_FIRST_STEP_MEMORY: &str =
    "not enough memory for a step; ask for fewer states or, for a cycle, a smaller NTST";

/// What a run says when its list of points cannot grow.
const NO_POINT_MEMORY: &str = "not enough memory to keep more points; the points up to here are \
    kept, so ask for fewer steps";

/// The memory that one question for room is about, and the fewest and the most points it is
/// about. A branch of fewer points than the fewest is not asked about.
const POINT_ROOM_BYTES: usize = 4 << 20;
const POINT_ROOM_FIRST: usize = 16;
const POINT_ROOM_MOST: usize = 256;

/// Makes sure that the next points can be kept, so that a long run ends with a stop and not
/// with an abort of the process. Asks the list for the places of some more points, and the
/// memory for what they hold: twice, since a run keeps a copy for the callers that read it
/// while it runs. It also leaves, for each point so far, half of what a point holds, 192
/// bytes, which is what is made of the points when the run ends, and a `Point`, which is what
/// the list of that copy takes when it grows, and 1 MiB; or `step` bytes, what a step takes
/// beside its point, when that is more. Gives the number of points
/// up to which no further question is needed, or `None` when the memory does not give it.
fn point_room(points: &mut Vec<Point>, step: usize) -> Option<usize> {
    let held = points.last().map_or(0, |p| {
        let reals = p.u.len() + p.tangent.len() + p.codim2.len() + p.mesh.len();
        reals * 8 + p.eigenvalues.len() * 16
    }) + size_of::<Point>()
        + 64;
    let most = (POINT_ROOM_BYTES / held).clamp(1, POINT_ROOM_MOST);
    let more = points.len().min(most);
    points.try_reserve(more).ok()?;
    // A run either goes on, and takes a step, or it ends, and makes its result: not both.
    let spare = points
        .len()
        .checked_mul(held / 2 + 192 + size_of::<Point>())?
        .checked_add(1 << 20)?
        .max(step);
    let mut probe: Vec<u8> = Vec::new();
    probe
        .try_reserve_exact(held.checked_mul(2 * more)?.checked_add(spare)?)
        .ok()?;
    std::hint::black_box(probe.as_ptr());
    Some(points.len() + more)
}

/// Holds `numbers` numbers, for a part of a run that comes after its branch, while the points
/// of the branch are made; an error when they cannot be had.
pub(crate) fn keep_room(numbers: usize) -> Result<Vec<f64>, EngineError> {
    let no = pc_linalg::LinalgError::NoRoom {
        rows: 1,
        cols: numbers,
    };
    let mut kept: Vec<f64> = Vec::new();
    kept.try_reserve_exact(numbers).map_err(|_| no)?;
    // The optimizer may drop an unused allocation and take it as done.
    std::hint::black_box(kept.as_ptr());
    Ok(kept)
}

/// The warning of a run whose step became too small because the model gave no finite value.
pub(crate) const NOT_FINITE_STOP: &str = "the step became too small because the model is not a \
    finite number (NaN or infinity) just past the last point; check where its right-hand side \
    is defined, for example the argument of a square root or a logarithm";

/// A cancel that came while a tangent was sought ends here, before the eigenvalues of the
/// point, which take the longest on a model with many states.
pub(crate) fn unless_cancelled(cancel: &AtomicBool) -> Result<(), EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    Ok(())
}

/// Newton on G(x) = 0 for the hyperplane `vᵀ(x - xk) = hh`, starting at `start`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn correct(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    hh: f64,
    start: Vec<f64>,
    opts: &Options,
    cancel: &AtomicBool,
) -> Corrected {
    correct_noting(p, xk, v, hh, start, opts, cancel, &mut false)
}

/// [`correct`] that also sets `no_value` when it failed because the model gave a NaN or an
/// infinity.
#[allow(clippy::too_many_arguments)]
fn correct_noting(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    hh: f64,
    start: Vec<f64>,
    opts: &Options,
    cancel: &AtomicBool,
    no_value: &mut bool,
) -> Corrected {
    let n = p.dim();
    let mut x = start;
    let mut f = vec![0.0; n - 1];
    if let Err(e) = pc_linalg::room(1, p.jacobian_len()) {
        return Corrected::Stop(StopReason::Error(e.into()));
    }
    // A step also takes the memory of the point it gives and of its work vectors, in many
    // blocks that end the process when they are refused, and a long branch fills the memory
    // with its points. So ask for all of it first. `room` does not ask for small problems.
    let step = (p.jacobian_len().saturating_mul(2))
        .saturating_add(n.saturating_mul(STEP_VECTORS))
        .max(dense_step(p));
    if pc_linalg::room(1, step).is_err() {
        let e = EngineError::BadProblem(NO_STEP_MEMORY.into());
        return Corrected::Stop(StopReason::Error(e));
    }
    let mut jac = vec![0.0; p.jacobian_len()];
    let mut rhs = vec![0.0; n];
    let mut dx = vec![0.0; n];
    // The rounding floor of a dense problem comes from the rows of its Jacobian; any other
    // problem answers for itself.
    let dense = p.jacobian_len() == (n - 1) * n;
    // Whether the last step was at the floor, and the first iterate that was at it: in both
    // the step and the residual for a dense problem, in the step for any other.
    let mut small = false;
    let mut floor_at = None;
    for it in 1..=opts.max_newton {
        if cancel.load(Ordering::Relaxed) {
            return Corrected::Stop(StopReason::Cancelled);
        }
        let step = p
            .residual(&x, &mut f)
            .and_then(|_| p.jacobian(&x, &mut jac));
        if let Err(e) = step {
            return match e {
                EngineError::NotFinite(_) => {
                    *no_value = e.is_model_value();
                    Corrected::Failed
                }
                e => Corrected::Stop(classify(e)),
            };
        }
        if dense && small && floor_at.is_none() && residual_at_floor(&f, &jac, &x, opts.tol_f) {
            floor_at = Some(it - 1);
        }
        for i in 0..n - 1 {
            rhs[i] = -f[i];
        }
        let off: f64 = v
            .iter()
            .zip(&x)
            .zip(xk)
            .map(|((a, b), c)| a * (b - c))
            .sum();
        rhs[n - 1] = -(off - hh);
        match p.bordered_solve(&jac, v, &rhs, &mut dx) {
            Ok(_) => {}
            // A predictor that already solves G(x) = 0 to the residual tolerance on a
            // singular matrix is a branch point met exactly (ruling P2-1): accept it.
            Err(EngineError::Singular(_)) if norm_inf(&rhs) <= opts.tol_f => {
                return Corrected::Done { x, iters: it };
            }
            Err(e @ EngineError::NotFinite(_)) => {
                *no_value = e.is_model_value();
                return Corrected::Failed;
            }
            Err(e) => return Corrected::Stop(classify(e)),
        }
        if norm_inf(&dx).is_nan() {
            return Corrected::Failed;
        }
        for i in 0..n {
            x[i] += dx[i];
        }
        small = if dense {
            step_at_floor(&dx, &x, opts.tol_x)
        } else {
            p.floor_step(&x, &dx, opts.tol_x)
        };
        if !dense && small && floor_at.is_none() {
            floor_at = Some(it);
        }
        if norm_inf(&dx) <= opts.tol_x {
            match p.residual(&x, &mut f) {
                Ok(()) if norm_inf(&f) <= opts.tol_f => return Corrected::Done { x, iters: it },
                Ok(()) => {}
                Err(e @ EngineError::NotFinite(_)) => {
                    *no_value = e.is_model_value();
                    return Corrected::Failed;
                }
                Err(e) => return Corrected::Stop(classify(e)),
            }
        }
    }
    // Every iteration missed the test. At large states or parameters rounding error alone
    // can do that, so the last iterate is accepted when it is at the rounding floor. The
    // iteration count is that of the first iterate that was there, which keeps the step
    // control of a run that converges.
    if small {
        let at_floor = if dense {
            p.residual(&x, &mut f)
                .map(|()| residual_at_floor(&f, &jac, &x, opts.tol_f))
        } else {
            p.floor_residual(&x, opts.tol_f)
        };
        match at_floor {
            Ok(true) => {
                let iters = floor_at.unwrap_or(opts.max_newton);
                return Corrected::Done { x, iters };
            }
            Ok(false) => {}
            Err(e @ EngineError::NotFinite(_)) => {
                *no_value = e.is_model_value();
                return Corrected::Failed;
            }
            Err(e) => return Corrected::Stop(classify(e)),
        }
    }
    Corrected::Failed
}

/// The rounding floor in units of `f64::EPSILON` times the size of a value or of the terms
/// of an equation (SPEC section 5).
pub(crate) const FLOOR: f64 = 16.0 * f64::EPSILON;

/// Whether every |dx_i| is at most `tol_x` or at the rounding floor of the unknowns, `FLOOR`
/// times the largest |x_j|. The rounding error of one large unknown reaches the step of every
/// unknown that is coupled to it, also of one that is zero, so the size is not that of x_i
/// alone.
pub(crate) fn step_at_floor(dx: &[f64], x: &[f64], tol_x: f64) -> bool {
    let tol = tol_x.max(FLOOR * norm_inf(x));
    dx.iter().all(|d| d.abs() <= tol)
}

/// Whether every |f_i| is at most `tol_f` or at the rounding floor of equation i, whose terms
/// have the size sum_j |J_ij x_j|. `jac` is column-major with `f.len()` rows and `x.len()`
/// columns.
pub(crate) fn residual_at_floor(f: &[f64], jac: &[f64], x: &[f64], tol_f: f64) -> bool {
    let n = f.len();
    f.iter().enumerate().all(|(i, v)| {
        v.abs() <= tol_f || {
            let terms: f64 = jac
                .iter()
                .skip(i)
                .step_by(n)
                .zip(x)
                .map(|(a, x)| (a * x).abs())
                .sum();
            v.abs() <= FLOOR * terms
        }
    })
}

/// How far each unknown is moved, in units of its Newton step, to see whether the sign of
/// `psi_BP` at a point says anything. At a root of multiplicity m the Newton step is 1/m of
/// the error and a determinant that is zero there goes as the error to the power m - 1, so
/// 10 reaches past the error far enough for m up to 4.
const NOISE_REACH: f64 = 10.0;

/// Whether the sign of `psi_BP` at both points says nothing: the determinant changes by at
/// least its own size when each unknown x_j moves by `NOISE_REACH` times its part of the next
/// Newton step from the point, or by its rounding floor `FLOOR` x_j where that is more. So it
/// is where the Jacobian stays singular along the branch, and not near a branch point, where
/// the determinant passes through zero along the branch alone. The measure is that of the
/// point itself, so the units of the unknowns, the equations and the parameter do not enter
/// it.
pub(crate) fn det_is_noise(p: &mut dyn Problem, ends: [&Point; 2]) -> Result<bool, StopReason> {
    for pt in ends {
        let mut x: Vec<f64> = pt.u.clone();
        x.push(pt.alpha);
        let (here, step) = match newton_step(p, &x, &pt.tangent) {
            Ok(r) => r,
            // An exactly singular matrix has a determinant that says nothing.
            Err(EngineError::Singular(_)) => continue,
            Err(e) => return Err(classify(e)),
        };
        let moved: Vec<f64> = x
            .iter()
            .zip(&step)
            .map(|(x, d)| {
                let reach = NOISE_REACH * d;
                x + if reach.abs() < (FLOOR * x).abs() {
                    FLOOR * x
                } else {
                    reach
                }
            })
            .collect();
        let there = match tangent(p, &moved, &pt.tangent) {
            Ok((_, det)) => det,
            Err(EngineError::Singular(_)) => 0.0,
            Err(e) => return Err(classify(e)),
        };
        // Not noise also where a determinant is not finite.
        let noise = here.abs() <= (there - here).abs();
        if !noise {
            return Ok(false);
        }
    }
    Ok(true)
}

/// The determinant of the bordered matrix at `x` and the Newton step there that keeps to the
/// plane across `border`.
fn newton_step(
    p: &mut dyn Problem,
    x: &[f64],
    border: &[f64],
) -> Result<(f64, Vec<f64>), EngineError> {
    let n = p.dim();
    let mut f = vec![0.0; n - 1];
    p.residual(x, &mut f)?;
    pc_linalg::room(1, p.jacobian_len())?;
    let mut jac = vec![0.0; p.jacobian_len()];
    p.jacobian(x, &mut jac)?;
    let mut rhs: Vec<f64> = f.iter().map(|f| -f).collect();
    rhs.push(0.0);
    let mut step = vec![0.0; n];
    let det = p.bordered_solve(&jac, border, &rhs, &mut step)?;
    Ok((det, step))
}

/// Unit tangent at `x` from the bordered system with the given border. Returns the
/// tangent and the determinant of the bordered matrix.
fn tangent(p: &mut dyn Problem, x: &[f64], border: &[f64]) -> Result<(Vec<f64>, f64), EngineError> {
    let n = p.dim();
    pc_linalg::room(1, p.jacobian_len())?;
    let mut jac = vec![0.0; p.jacobian_len()];
    p.jacobian(x, &mut jac)?;
    let mut rhs = vec![0.0; n];
    rhs[n - 1] = 1.0;
    let mut v = vec![0.0; n];
    let det = p.bordered_solve(&jac, border, &rhs, &mut v)?;
    let nrm = dot(&v, &v).sqrt();
    if !nrm.is_finite() || nrm == 0.0 {
        return Err(EngineError::NotFinite("tangent".into()));
    }
    for t in v.iter_mut() {
        *t /= nrm;
    }
    Ok((v, det))
}

/// Like [`tangent`], but a singular bordered matrix is not an error. At a branch point the
/// matrix is singular, which is a zero of psi_BP (ruling P2-1): the determinant is then 0
/// and the tangent comes from [`kernel_tangent`].
pub(crate) fn tangent_or_kernel(
    p: &mut dyn Problem,
    x: &[f64],
    border: &[f64],
) -> Result<(Vec<f64>, f64), EngineError> {
    match tangent(p, x, border) {
        Err(EngineError::Singular(_)) => Ok((kernel_tangent(p, x, border)?, 0.0)),
        r => r,
    }
}

/// Tangent from the null space of the n-1 by n Jacobian at `x`, for a point where the
/// bordered matrix is singular. With a one-dimensional null space (a fold met exactly, or
/// a border orthogonal to it) it is that null vector, signed so that `vᵀ prev > 0`. With
/// a two-dimensional null space (a branch point) it is `prev` projected onto the null
/// space, so the run goes straight through along the old direction.
fn kernel_tangent(p: &mut dyn Problem, x: &[f64], prev: &[f64]) -> Result<Vec<f64>, EngineError> {
    let n = p.dim();
    if p.jacobian_len() != (n - 1) * n {
        return Err(EngineError::Singular(
            "the bordered matrix is singular and this problem has no dense Jacobian".into(),
        ));
    }
    pc_linalg::room(n - 1, n)?;
    let mut jac = vec![0.0; (n - 1) * n];
    p.jacobian(x, &mut jac)?;
    let s = singular_values(&jac, n - 1, n)?;
    let two = s[n - 2] <= 1e-8 * s[0];
    let z = null_right(&jac, n - 1, n, if two { 2 } else { 1 })?;
    let mut v = vec![0.0; n];
    if two {
        for q in &z {
            let c = dot(q, prev);
            for (vi, qi) in v.iter_mut().zip(q) {
                *vi += c * qi;
            }
        }
    } else {
        v.copy_from_slice(&z[0]);
        if dot(&v, prev) < 0.0 {
            for t in v.iter_mut() {
                *t = -*t;
            }
        }
    }
    let nrm = dot(&v, &v).sqrt();
    if !nrm.is_finite() || nrm == 0.0 {
        return Err(EngineError::NotFinite("tangent".into()));
    }
    for t in v.iter_mut() {
        *t /= nrm;
    }
    Ok(v)
}

/// Builds an accepted point with its eigenvalues and test values. `det` is the determinant
/// of the bordered tangent solve at `x`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn make_point(
    p: &mut dyn Problem,
    x: &[f64],
    v: Vec<f64>,
    det: f64,
    h: f64,
    iters: usize,
    opts: &Options,
    warnings: &mut Vec<String>,
) -> Result<Point, EngineError> {
    let n = x.len() - 1;
    let t = tests_fn::evaluate(p, x, &v, det, opts, warnings)?;
    Ok(Point {
        u: x[..n].to_vec(),
        alpha: x[n],
        tangent: v,
        eigenvalues: t.eigenvalues,
        tests: t.tests,
        codim2: t.codim2,
        h,
        newton_iters: iters,
        mesh: p.mesh(),
    })
}

/// A point without test values, for a landing point whose tangent could not be computed.
fn bare_point(x: &[f64], v: Vec<f64>, h: f64, iters: usize, mesh: Vec<f64>) -> Point {
    let n = x.len() - 1;
    Point {
        u: x[..n].to_vec(),
        alpha: x[n],
        tangent: v,
        eigenvalues: Vec::new(),
        tests: [f64::NAN; 3],
        codim2: Vec::new(),
        h,
        newton_iters: iters,
        mesh,
    }
}

/// A point on a bound of alpha, found by a root search along the step.
struct Landed {
    x: Vec<f64>,
    s: f64,
    iters: usize,
}

/// Cuts the step from `xk` back so that alpha lands on `bound`. `sgn` is +1 for an upper
/// bound and -1 for a lower one, so that g(s) = sgn (alpha(s) - bound) is negative inside.
/// Illinois regula falsi on s in [0, 1]; each trial is corrected on the hyperplane
/// `vᵀ(x - xk) = s h` from the predictor point, like the locating of SPEC section 5.
///
/// The best trial (smallest `|g|`) is kept. A trial with `|g| <= opts.tol_refine` ends the
/// search. When no trial gets there, as when rounding noise in F holds alpha off the bound,
/// the best one is still accepted when `|g| <= opts.tol_x (1 + |bound|)` or `|g|` is at the
/// rounding floor of the unknowns, and the caller warns. A
/// corrector failure inside the landing returns `NewtonFailed`; it does not shrink `s`.
///
/// A trial that does not lie on the step to `x1` (`on_step`) is never the landed point, also
/// where its alpha is on the bound, as a point of another part of the curve can be. It still
/// narrows the bracket, since the search passes such a trial where the bound is at a pole.
#[allow(clippy::too_many_arguments)]
fn land_on_bound(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    h: f64,
    x1: &[f64],
    bound: f64,
    sgn: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Landed, StopReason> {
    let n = xk.len();
    let g = |x: &[f64]| sgn * (x[n - 1] - bound);
    let (mut a, mut fa) = (0.0, g(xk));
    let (mut b, mut fb) = (1.0, g(x1));
    let mut side = 0i8;
    let mut best: Option<Landed> = None;
    let reach = distance(xk, x1.iter().copied());
    for _ in 0..opts.max_locate {
        let s = (a * fb - b * fa) / (fb - fa);
        let start: Vec<f64> = xk.iter().zip(v).map(|(x, t)| x + s * h * t).collect();
        let (x, iters) = match correct(p, xk, v, s * h, start, opts, cancel) {
            Corrected::Done { x, iters } => (x, iters),
            Corrected::Failed => {
                return Err(StopReason::Error(EngineError::NewtonFailed {
                    iters: opts.max_newton,
                    residual: f64::NAN,
                }));
            }
            Corrected::Stop(r) => return Err(r),
        };
        let fs = g(&x);
        let on = on_step(&x, xk, v, reach, opts.tol_x);
        let hit = on && fs.abs() <= opts.tol_refine;
        let better = on && best.as_ref().is_none_or(|l| fs.abs() < g(&l.x).abs());
        if better {
            best = Some(Landed { x, s, iters });
        }
        if hit {
            break;
        }
        if fs * fb > 0.0 {
            b = s;
            fb = fs;
            if side == -1 {
                fa /= 2.0;
            }
            side = -1;
        } else {
            a = s;
            fa = fs;
            if side == 1 {
                fb /= 2.0;
            }
            side = 1;
        }
    }
    match best {
        // The last term is the rounding floor of alpha where states or parameters are large.
        Some(l)
            if g(&l.x).abs()
                <= opts
                    .tol_refine
                    .max(opts.tol_x * (1.0 + bound.abs()))
                    .max(FLOOR * norm_inf(&l.x)) =>
        {
            Ok(l)
        }
        Some(l) => Err(StopReason::Error(EngineError::NewtonFailed {
            iters: opts.max_locate,
            residual: g(&l.x).abs(),
        })),
        None if opts.max_locate == 0 => Err(StopReason::Error(EngineError::BadProblem(
            "max_locate is zero".into(),
        ))),
        None => Err(StopReason::Error(EngineError::NewtonFailed {
            iters: opts.max_locate,
            residual: f64::NAN,
        })),
    }
}

/// How far the corrected point `x1` is from the predictor `x + h v`. It is orthogonal to
/// the unit tangent `v`, since the corrector keeps `vᵀ(x1 - x) = h`.
pub(crate) fn off_predictor(x: &[f64], v: &[f64], h: f64, x1: &[f64]) -> f64 {
    x1.iter()
        .zip(x.iter().zip(v))
        .map(|(x1, (x, v))| {
            let d = x1 - x - h * v;
            d * d
        })
        .sum::<f64>()
        .sqrt()
}

/// The cosine of the angle between the tangents at the two ends of a step below which a
/// step without a special point is looked at for a jump onto another branch (about 8
/// degrees).
const TURN_COS: f64 = 0.99;

/// How far a step taken back may end from where the step began, as a fraction of its
/// length, for the step to have stayed on its curve.
const LEADS_BACK: f64 = 0.05;

/// The points, the present one and those before it, whose changes give the units in which
/// a turn and a way back are measured too.
const UNIT_POINTS: usize = 4;

/// A state that changes by less than this part of the largest state is rounding.
const UNIT_FLOOR: f64 = 1024.0 * f64::EPSILON;

/// A state that changes by at most this many times `tol_x` is one the corrector leaves to
/// noise, as a resting state is, so it has no unit.
const UNIT_NOISE: f64 = 100.0;

/// The turn that counts in those units, about 26 degrees. A fold turns by less on most of its
/// steps, so that few runs without a crossing pay for a step taken back.
const UNIT_TURN_COS: f64 = 0.9;

/// Unknown `i` of a point: the states, and after them the parameter.
fn unknown_at(pt: &Point, i: usize) -> f64 {
    pt.u.get(i).copied().unwrap_or(pt.alpha)
}

/// The points whose changes give the units on the last step, and the change at or below
/// which a state has no unit.
fn unit_window(points: &[Point], tol_x: f64) -> (&[Point], f64) {
    let last = &points[points.len().saturating_sub(UNIT_POINTS)..];
    let largest = last.iter().fold(0.0_f64, |m, p| m.max(norm_inf(&p.u)));
    (last, (UNIT_NOISE * tol_x).max(UNIT_FLOOR * largest))
}

/// The unit of unknown `i`: how much it changed over the points of `last`. In these units a
/// step looks the same whatever the states and the parameter are measured in. A state whose
/// change is noise or rounding has no unit (0) and is not looked at.
fn unit_of((last, noise): (&[Point], f64), i: usize) -> f64 {
    let (lo, hi) = last
        .iter()
        .map(|p| unknown_at(p, i))
        .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), x| {
            (lo.min(x), hi.max(x))
        });
    let moved = hi - lo;
    if i < last[0].u.len() && moved <= noise {
        0.0
    } else {
        moved
    }
}

/// Whether the tangent turns between the ends of the step by more than [`UNIT_TURN_COS`] allows
/// in the plane of one state and the parameter, each in its unit. One state that turns is
/// seen beside any number of states that do not.
fn turns_in_units(from: &Point, to: &Point, window: (&[Point], f64)) -> bool {
    let n = from.u.len();
    let (w_a, a, b) = (unit_of(window, n), from.tangent[n], to.tangent[n]);
    (0..n).any(|i| {
        let (s, t) = (from.tangent[i] * w_a, to.tangent[i] * w_a);
        let w = unit_of(window, i);
        // The vectors (t_i / w, t_alpha / w_a), times w w_a.
        let (c, d) = (a * w, b * w);
        let norms = (s * s + c * c) * (t * t + d * d);
        w > 0.0 && norms > 0.0 && s * t + c * d < UNIT_TURN_COS * norms.sqrt()
    })
}

/// The largest part of `v` in units.
fn size_in_units(v: &[f64], units: &[f64]) -> f64 {
    v.iter()
        .zip(units)
        .filter(|(_, w)| **w > 0.0)
        .fold(0.0_f64, |m, (v, w)| m.max(v.abs() / w))
}

/// Whether the step taken back from `to`, against its tangent and of the length of the step
/// that reached it, comes within [`LEADS_BACK`] of that length of `from`. On a smooth curve it
/// all but returns to `from`; from a point on another branch it follows that branch. That is
/// judged in the units of the unknowns as they are where `raw` turned, and in `units` where
/// they turned there, so that a state that is small against the parameter counts. A
/// corrector that fails or meets a singular matrix says nothing, so the answer is then yes; only
/// a cancel or a recursion cap error ends the run.
fn leads_back(
    p: &mut dyn Problem,
    from: &Point,
    to: &Point,
    raw: bool,
    units: Option<&[f64]>,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<(bool, bool), StopReason> {
    let unknowns = |pt: &Point| -> Vec<f64> { pt.u.iter().copied().chain([pt.alpha]).collect() };
    let (a, b) = (unknowns(from), unknowns(to));
    let along: Vec<f64> = b.iter().zip(&a).map(|(b, a)| b - a).collect();
    let h = dot(&from.tangent, &along);
    let back: Vec<f64> = to.tangent.iter().map(|t| -t).collect();
    let start = b.iter().zip(&back).map(|(x, t)| x + h * t).collect();
    match correct(p, &b, &back, h, start, opts, cancel) {
        Corrected::Done { x, .. } => {
            let off: Vec<f64> = x.iter().zip(&a).map(|(x, a)| x - a).collect();
            let raw_back = !raw || dot(&off, &off).sqrt() <= LEADS_BACK * h.abs();
            let unit_back = units
                .is_none_or(|w| size_in_units(&off, w) <= LEADS_BACK * size_in_units(&along, w));
            Ok((raw_back, unit_back))
        }
        Corrected::Stop(
            r @ (StopReason::Cancelled | StopReason::Error(EngineError::CallLimit(_))),
        ) => Err(r),
        Corrected::Failed | Corrected::Stop(_) => Ok((true, true)),
    }
}

/// Whether a step that found no special point may have gone to another branch: it turned,
/// the step back does not return, and a branch point lies by it.
fn stepped_over(
    p: &mut dyn Problem,
    points: &[Point],
    h: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, StopReason> {
    let k = points.len() - 1;
    let (from, to) = (&points[k - 1], &points[k]);
    let raw = dot(&from.tangent, &to.tangent) < TURN_COS;
    let window = unit_window(points, opts.tol_x);
    let scaled = turns_in_units(from, to, window);
    if !(raw || scaled) {
        return Ok(false);
    }
    let units: Option<Vec<f64>> =
        scaled.then(|| (0..=from.u.len()).map(|i| unit_of(window, i)).collect());
    let units = units.as_deref();
    let (raw_back, unit_back) = leads_back(p, from, to, raw, units, opts, cancel)?;
    Ok(!(raw_back && unit_back)
        && p.branch_point_between(from, to, h, opts, cancel)
            .map_err(classify)?)
}

/// Whether the sign change of `psi_BP` on the last step, between the last two of `points`,
/// shows that the step went from one branch to another (`Problem::false_branch_point`):
/// no branch point was located there, or the one in `found` is none.
fn broken_step(
    p: &mut dyn Problem,
    points: &[Point],
    found: &[SpecialPoint],
    h: f64,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, StopReason> {
    let k = points.len() - 1;
    let (a, b) = (
        points[k - 1].tests[tests_fn::BP],
        points[k].tests[tests_fn::BP],
    );
    let mut located = false;
    for sp in found.iter().filter(|sp| sp.label == "BP") {
        located = true;
        let reach = 2.0 * h.max(sp.point.h);
        if p.false_branch_point(Some(&sp.point), reach, opts, cancel)
            .map_err(classify)?
        {
            return Ok(true);
        }
    }
    // A step over a branch point onto the other branch keeps the sign of every test.
    if found.is_empty() && p.checks_other_branch() && stepped_over(p, points, h, opts, cancel)? {
        return Ok(true);
    }
    if located || !((a < 0.0 && b > 0.0) || (a > 0.0 && b < 0.0)) {
        return Ok(false);
    }
    if p.may_stay_singular() && det_is_noise(p, [&points[k - 1], &points[k]])? {
        return Ok(false);
    }
    p.false_branch_point(None, 2.0 * h, opts, cancel)
        .map_err(classify)
}

/// Whether a state changed far more on the last step of `points` than the curve gives: with
/// states far below 1 a step can jump past folds to another part of the curve, where no sign
/// changes either.
fn jumped(p: &dyn Problem, points: &[Point], opts: &Options) -> bool {
    p.checks_other_branch()
        && crate::ep::state_jump(&points[points.len() - 2..], opts.tol_x).is_some()
}

/// The run as it was before the first step that was refused because a state jumped.
struct Held {
    points: usize,
    specials: usize,
    warnings: usize,
    doubted: usize,
    x: Vec<f64>,
    v: Vec<f64>,
    h: f64,
}

impl Held {
    /// Whether the shorter steps got on up to `at`: the curve turned in the parameter, or it
    /// was followed farther than the refused step reached.
    fn passed(&self, at: &Point) -> bool {
        let n = self.x.len();
        let (from, dir) = (self.x[n - 1], self.v[n - 1]);
        at.tangent[n - 1] * dir < 0.0 || (at.alpha - from) * dir.signum() > self.h
    }
}

/// The tests to look at on the last step of `points`, test t in bit t: all of them, but on
/// the first step of a run from a special point only those of `Problem::first_step_tests`.
fn first_step_tests(p: &dyn Problem, start_is_special: bool, points: &[Point]) -> u64 {
    if start_is_special && points.len() == 2 {
        p.first_step_tests(&points[0].eigenvalues, &points[1].eigenvalues)
    } else {
        u64::MAX
    }
}

/// Says that the step to point `k` was taken although it may have left the branch; the
/// first three such steps of a run are named.
fn warn_doubt(warnings: &mut Vec<String>, seen: &mut usize, k: usize, opts: &Options) {
    *seen += 1;
    if *seen <= 3 {
        warnings.push(format!(
            "the run may have changed branch near point {k}: no step down to Hmin = {:e} \
             stayed close to the curve, so check the points there",
            opts.hmin
        ));
    } else if *seen == 4 {
        warnings.push("the run may have changed branch at further points".into());
    }
}

/// Continues the curve of `p` from the solution `x0`. The first tangent has the sign of
/// `opts.direction` in its last component. Errors before the first point exists (bad
/// options, a singular first tangent, an evaluation error at `x0`) are returned; any
/// later problem ends the branch with a [`StopReason`] and keeps the points so far.
pub fn continue_branch(
    p: &mut dyn Problem,
    x0: &[f64],
    opts: &Options,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    run_branch(p, x0, None, opts, false, cancel, on_point)
}

/// The step-control fields of `opts` that `run_branch` needs: finite positive `h0`, `hmin`
/// and `hmax >= hmin`, and at least one Newton iteration.
pub(crate) fn check_step_options(opts: &Options) -> Result<(), EngineError> {
    let finite = opts.h0.is_finite() && opts.hmin.is_finite() && opts.hmax.is_finite();
    if !(finite
        && opts.hmin > 0.0
        && opts.h0 > 0.0
        && opts.hmax >= opts.hmin
        && opts.max_newton >= 1)
    {
        return Err(EngineError::BadProblem(step_options_message(opts)));
    }
    Ok(())
}

/// A number in a message: with an exponent where the plain form is a row of zeros.
pub(crate) fn num(x: f64) -> String {
    if x != 0.0 && !(1e-4..1e6).contains(&x.abs()) {
        format!("{x:e}")
    } else {
        format!("{x}")
    }
}

/// Says which step option is wrong where the two values of it are known.
fn step_options_message(opts: &Options) -> String {
    let base = "bad step control options";
    if opts.hmin > 0.0 && opts.hmax.is_finite() && opts.hmax < opts.hmin {
        format!(
            "{base}: Hmax = {} is below Hmin = {}; raise Hmax or lower Hmin",
            num(opts.hmax),
            num(opts.hmin)
        )
    } else if opts.h0.is_finite() && opts.h0 <= 0.0 {
        format!("{base}: H0 = {} must be positive", num(opts.h0))
    } else {
        base.into()
    }
}

/// Whether the failed searches of a step, whose `flags` `detect_tests` returned and whose
/// warnings are `new`, all failed at a pole and one of them says so. On such a step one
/// eigenvalue of a flow changes sides with no special point (SPEC section 5).
fn told_at_pole(flags: &Result<u8, StopReason>, new: &[String]) -> bool {
    matches!(flags, Ok(f) if *f != 0 && f & OTHER_FAILURE == 0)
        && new.iter().any(|w| w.starts_with("could not locate "))
}

/// [`run_branch_with`] for a run that does not search a step again.
pub(crate) fn run_branch(
    p: &mut dyn Problem,
    x0: &[f64],
    tangent0: Option<&[f64]>,
    opts: &Options,
    start_is_special: bool,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    run_branch_with(
        p,
        x0,
        tangent0,
        opts,
        start_is_special,
        None,
        cancel,
        on_point,
        &mut Vec::new(),
    )
}

/// [`continue_branch`] with the flag of `EpSetup::start_is_special`: when set, no special
/// point is looked for on the first step. With `tangent0` the first tangent is that vector
/// (normalized, times the sign of `opts.direction`) instead of the bordered solve; this is
/// how a run leaves a branch point on the other branch.
/// With `spectrum` a step whose change its special points do not explain is searched again
/// (`lost::search_again`). `poles` gets the steps, k for the one from point k, on which every
/// search that failed did so at a pole (`told_at_pole`).
#[allow(clippy::too_many_arguments)]
pub(crate) fn run_branch_with(
    p: &mut dyn Problem,
    x0: &[f64],
    tangent0: Option<&[f64]>,
    opts: &Options,
    start_is_special: bool,
    spectrum: Option<Spectrum>,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
    poles: &mut Vec<usize>,
) -> Result<Branch, EngineError> {
    let n = p.dim();
    if n < 2 || x0.len() != n {
        return Err(EngineError::BadProblem(
            "the start has the wrong length".into(),
        ));
    }
    check_step_options(opts)?;
    // The first point takes what a step takes.
    if pc_linalg::room(1, dense_step(p)).is_err() {
        return Err(EngineError::BadProblem(NO_FIRST_STEP_MEMORY.into()));
    }
    let (mut v, det) = match tangent0 {
        Some(t0) => {
            if t0.len() != n {
                return Err(EngineError::BadProblem(
                    "the initial tangent has the wrong length".into(),
                ));
            }
            let nrm = dot(t0, t0).sqrt();
            if !nrm.is_finite() || nrm == 0.0 {
                return Err(EngineError::BadProblem(
                    "the initial tangent is zero or not finite".into(),
                ));
            }
            let s = if opts.direction < 0.0 { -1.0 } else { 1.0 } / nrm;
            let v: Vec<f64> = t0.iter().map(|c| c * s).collect();
            // Only the determinant is wanted; at a branch point it is about 0.
            let (_, det) = tangent_or_kernel(p, x0, &v)?;
            (v, det)
        }
        None => {
            let mut border = vec![0.0; n];
            border[n - 1] = 1.0;
            let (mut v, mut det) = tangent_or_kernel(p, x0, &border)?;
            if v[n - 1] * opts.direction < 0.0 {
                for t in v.iter_mut() {
                    *t = -*t;
                }
                // det[J; w] is linear in the border w, so a flipped tangent flips the
                // determinant.
                det = -det;
            }
            (v, det)
        }
    };
    let mut warnings = Vec::new();
    let mut x = x0.to_vec();
    unless_cancelled(cancel)?;
    let first = make_point(p, &x, v.clone(), det, 0.0, 0, opts, &mut warnings)?;
    on_point(&first);
    let mut points = vec![first];
    let mut specials = Vec::new();
    let (lo, hi) = opts.bounds;
    // Where to go back to when the steps shorter than a refused jump do not get on. The
    // points taken since are given out only once they stay.
    let mut held: Option<Held> = None;
    let stop = 'run: {
        if let Err(e) = p.accept(&x) {
            break 'run classify(e);
        }
        if x[n - 1] < lo || x[n - 1] > hi {
            break 'run StopReason::Bounds;
        }
        let mut h = opts.h0.min(opts.hmax);
        // Why the last attempt failed, where that is the reason if no shorter step is left.
        let mut singular = false;
        let mut no_value = false;
        let mut landing = None;
        // The tests for a step that left the branch are for equilibrium branches.
        let guarded = p.ep_tests();
        // Steps that were taken although they may have left the branch.
        let mut doubted = 0;
        // The number of points that there is room for, as far as it was asked.
        let mut room_for = POINT_ROOM_FIRST;
        let step_bytes = match dense_step(p) {
            0 => p.dim().saturating_mul(MESH_VECTORS),
            numbers => numbers,
        }
        .saturating_mul(size_of::<f64>());
        // Set once the shorter steps did not get on: a jump is then taken as it is.
        let mut take_jumps = false;
        loop {
            if cancel.load(Ordering::Relaxed) {
                break 'run StopReason::Cancelled;
            }
            if (points.len() > opts.max_steps || h < opts.hmin)
                && let Some(back) = held.take()
            {
                points.truncate(back.points);
                specials.truncate(back.specials);
                warnings.truncate(back.warnings);
                poles.retain(|&k| k + 1 < back.points);
                (doubted, x, v, h) = (back.doubted, back.x, back.v, back.h);
                (take_jumps, landing) = (true, None);
            }
            if points.len() > opts.max_steps {
                break 'run StopReason::MaxSteps;
            }
            if points.len() >= room_for {
                let Some(more) = point_room(&mut points, step_bytes) else {
                    let e = EngineError::BadProblem(NO_POINT_MEMORY.into());
                    break 'run StopReason::Error(e);
                };
                room_for = more;
            }
            if h < opts.hmin {
                if let Some((bound, e)) = landing {
                    warnings.push(format!(
                        "the point on the bound {bound} could not be computed with any step"
                    ));
                    break 'run e;
                }
                if no_value && !singular {
                    warnings.push(NOT_FINITE_STOP.into());
                }
                // A singular matrix that no shorter step avoided is the reason.
                break 'run if singular {
                    StopReason::Singular
                } else {
                    StopReason::StepTooSmall
                };
            }
            // Whether no shorter step is left, so that a doubtful one is taken.
            let last_try = h / 2.0 < opts.hmin;
            // Corrector, halving h on failure.
            let start: Vec<f64> = x.iter().zip(&v).map(|(a, t)| a + h * t).collect();
            no_value = false;
            let corrected = correct_noting(p, &x, &v, h, start, opts, cancel, &mut no_value);
            singular = matches!(corrected, Corrected::Stop(StopReason::Singular));
            landing = None;
            let (x1, iters) = match corrected {
                Corrected::Done { x, iters } => (x, iters),
                // A singular matrix at a trial iterate is no point of the curve, so a
                // shorter step may pass it.
                Corrected::Failed | Corrected::Stop(StopReason::Singular) => {
                    h /= 2.0;
                    p.adapt(&mut x, &mut v, true);
                    continue;
                }
                Corrected::Stop(r) => break 'run r,
            };
            // Next to zero amplitude a turn of the parameter is rounding, and nothing further
            // can be computed: the curve ends at the point before.
            if p.in_zero_tail()
                && let Some(before) = points.len().checked_sub(2)
                && (x1[n - 1] - x[n - 1]) * (x[n - 1] - points[before].alpha) <= 0.0
            {
                break 'run StopReason::StepTooSmall;
            }
            // A converged point farther from the predictor than the step is long may lie on
            // another part of the curve.
            let mut doubt = guarded && off_predictor(&x, &v, h, &x1) > h;
            if doubt && !last_try {
                h /= 2.0;
                p.adapt(&mut x, &mut v, true);
                continue;
            }
            // What a doubtful step leaves behind and a retry takes back.
            let kept = (warnings.len(), specials.len());
            // Bounds: cut the step back so alpha lands on the bound.
            let a1 = x1[n - 1];
            if a1 < lo || a1 > hi {
                let (bound, sgn) = if a1 > hi { (hi, 1.0) } else { (lo, -1.0) };
                if sgn * (x[n - 1] - bound) >= -opts.tol_refine {
                    break 'run StopReason::Bounds;
                }
                let l = match land_on_bound(p, &x, &v, h, &x1, bound, sgn, opts, cancel) {
                    Ok(l) => l,
                    // A landing that fails or ends far away is tried again from a shorter
                    // step, as a failed corrector is.
                    Err(
                        e @ (StopReason::Singular
                        | StopReason::Error(EngineError::NewtonFailed { .. })),
                    ) => {
                        landing = Some((bound, e));
                        h /= 2.0;
                        p.adapt(&mut x, &mut v, true);
                        continue;
                    }
                    Err(r) => break 'run r,
                };
                if guarded && off_predictor(&x, &v, l.s * h, &l.x) > h {
                    if !last_try {
                        h /= 2.0;
                        p.adapt(&mut x, &mut v, true);
                        continue;
                    }
                    doubt = true;
                }
                let off = (l.x[n - 1] - bound).abs();
                if off > opts.tol_refine {
                    warnings.push(format!(
                        "the point on the bound {bound} is {off:.1e} away from it"
                    ));
                }
                // The landed point is kept even when its tangent or tests fail.
                let built = match tangent_or_kernel(p, &l.x, &v) {
                    // A cancel during the tangent ends the run at the point before: this
                    // one without its eigenvalues would not be the point of a full run.
                    Ok(_) if cancel.load(Ordering::Relaxed) => break 'run StopReason::Cancelled,
                    Ok((vn, d)) => {
                        make_point(p, &l.x, vn, d, l.s * h, l.iters, opts, &mut warnings)
                    }
                    Err(e) => Err(e),
                };
                let (pt, reason) = match built {
                    Ok(pt) => (pt, StopReason::Bounds),
                    Err(e) => {
                        // A recursion cap hit ends the run with its error. The bare point
                        // is dropped: its tests are NaN, which the cap error must never
                        // become (SPEC 8af-5, Errors).
                        if e.is_call_limit() {
                            break 'run StopReason::Error(e);
                        }
                        let bare = bare_point(&l.x, v.clone(), l.s * h, l.iters, p.mesh());
                        if e == EngineError::Cancelled {
                            (bare, StopReason::Cancelled)
                        } else {
                            warnings.push(format!("tests at the bound point are missing: {e}"));
                            (bare, StopReason::Bounds)
                        }
                    }
                };
                if !guarded {
                    on_point(&pt);
                }
                points.push(pt);
                let only = first_step_tests(p, start_is_special, &points);
                let mut found = detect_tests(
                    p,
                    &x,
                    &v,
                    l.s * h,
                    &points,
                    opts,
                    cancel,
                    &mut warnings,
                    &mut specials,
                    only,
                );
                if guarded && found.is_ok() && !(start_is_special && points.len() == 2) {
                    // A sign change of psi_BP through a pole is no sign of another branch.
                    let broken = match found {
                        Ok(f) if f & BP_POLE != 0 => Ok(false),
                        _ => broken_step(p, &points, &specials[kept.1..], h, opts, cancel),
                    };
                    match broken {
                        Ok(false) => {}
                        Ok(true) if !last_try => {
                            points.pop();
                            warnings.truncate(kept.0);
                            specials.truncate(kept.1);
                            h /= 2.0;
                            p.adapt(&mut x, &mut v, true);
                            continue;
                        }
                        Ok(true) => doubt = true,
                        Err(r) => found = Err(r),
                    }
                }
                if let Some(kind) = spectrum
                    && found.is_ok()
                    && !(start_is_special && points.len() == 2)
                    && let Err(r) = lost::search_again(
                        kind,
                        p,
                        (&x, &v, l.s * h),
                        &points,
                        opts,
                        cancel,
                        &mut warnings,
                        &mut specials,
                        kept,
                    )
                {
                    found = Err(r);
                }
                if told_at_pole(&found, &warnings[kept.0..]) {
                    poles.push(points.len() - 2);
                }
                if doubt {
                    warn_doubt(&mut warnings, &mut doubted, points.len() - 1, opts);
                }
                if guarded && held.is_none() {
                    on_point(&points[points.len() - 1]);
                }
                break 'run found.err().unwrap_or(reason);
            }
            let built = tangent_or_kernel(p, &x1, &v).and_then(|(vn, d)| {
                unless_cancelled(cancel)?;
                make_point(p, &x1, vn, d, h, iters, opts, &mut warnings)
            });
            let pt = match built {
                Ok(pt) => pt,
                Err(e) => break 'run classify(e),
            };
            let vn = pt.tangent.clone();
            // Alpha that moved against a tangent which points the same way at both ends has
            // turned back and forth inside the step, or has left the branch.
            let da = x1[n - 1] - x[n - 1];
            if guarded
                && v[n - 1] * vn[n - 1] > 0.0
                && da * v[n - 1] < 0.0
                && da.abs() > opts.tol_x.max(FLOOR * norm_inf(&x1))
            {
                if !last_try {
                    warnings.truncate(kept.0);
                    h /= 2.0;
                    p.adapt(&mut x, &mut v, true);
                    continue;
                }
                doubt = true;
            }
            // Only an equilibrium step can be taken back after its special points were sought.
            if !guarded {
                on_point(&pt);
            }
            points.push(pt);
            let only = first_step_tests(p, start_is_special, &points);
            let mut found = detect_tests(
                p,
                &x,
                &v,
                h,
                &points,
                opts,
                cancel,
                &mut warnings,
                &mut specials,
                only,
            );
            if guarded && found.is_ok() && !(start_is_special && points.len() == 2) {
                let jump = !take_jumps && !last_try && jumped(p, &points, opts);
                // A sign change of psi_BP through a pole is no sign of another branch.
                let broken = match (jump, &found) {
                    (true, _) => Ok(true),
                    (false, Ok(f)) if f & BP_POLE != 0 => Ok(false),
                    (false, _) => broken_step(p, &points, &specials[kept.1..], h, opts, cancel),
                };
                match broken {
                    Ok(false) => {}
                    Ok(true) if !last_try => {
                        points.pop();
                        warnings.truncate(kept.0);
                        specials.truncate(kept.1);
                        if jump && held.is_none() {
                            held = Some(Held {
                                points: points.len(),
                                specials: kept.1,
                                warnings: kept.0,
                                doubted,
                                x: x.clone(),
                                v: v.clone(),
                                h,
                            });
                        }
                        h /= 2.0;
                        p.adapt(&mut x, &mut v, true);
                        continue;
                    }
                    Ok(true) => doubt = true,
                    Err(r) => found = Err(r),
                }
            }
            if let Some(kind) = spectrum
                && found.is_ok()
                && !(start_is_special && points.len() == 2)
                && let Err(r) = lost::search_again(
                    kind,
                    p,
                    (&x, &v, h),
                    &points,
                    opts,
                    cancel,
                    &mut warnings,
                    &mut specials,
                    kept,
                )
            {
                found = Err(r);
            }
            if told_at_pole(&found, &warnings[kept.0..]) {
                poles.push(points.len() - 2);
            }
            if doubt {
                warn_doubt(&mut warnings, &mut doubted, points.len() - 1, opts);
            }
            if let Some(back) = held.take_if(|back| back.passed(&points[points.len() - 1])) {
                points[back.points..].iter().for_each(&mut *on_point);
            } else if guarded && held.is_none() {
                on_point(&points[points.len() - 1]);
            }
            if let Err(r) = found {
                break 'run r;
            }
            if let Err(e) = p.accept(&x1) {
                break 'run classify(e);
            }
            x = x1;
            v = vn;
            p.adapt(&mut x, &mut v, false);
            if iters <= 3 {
                h = (1.3 * h).min(opts.hmax);
            }
        }
    };
    // A run that ended while points were held keeps them.
    if let Some(back) = held {
        points[back.points..].iter().for_each(on_point);
    }
    // A caller of the C interface reads the warnings, not the text of the stop.
    if let StopReason::Error(EngineError::BadProblem(m)) = &stop
        && (m == NO_STEP_MEMORY || m == NO_POINT_MEMORY)
    {
        warnings.push(m.clone());
    }
    if stop == StopReason::StepTooSmall && points.len() == 1 && opts.h0 < opts.hmin {
        warnings.push(format!(
            "no step was taken: H0 = {} is below Hmin = {}; raise H0 or lower Hmin",
            num(opts.h0),
            num(opts.hmin)
        ));
    }
    Ok(Branch {
        points,
        specials,
        stop,
        warnings,
    })
}

#[cfg(test)]
mod other_branch_tests {
    use super::*;

    /// A curve problem, which has no check for a step onto another branch.
    struct Curve;

    impl Problem for Curve {
        fn dim(&self) -> usize {
            1
        }
        fn residual(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            panic!("a step was taken back where nothing is asked about another branch");
        }
        fn jacobian(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            panic!("a step was taken back where nothing is asked about another branch");
        }
    }

    #[test]
    fn a_problem_without_the_check_does_not_take_a_turned_step_back() {
        let point = |u: f64, alpha: f64, tangent: [f64; 2]| Point {
            u: vec![u],
            alpha,
            tangent: tangent.to_vec(),
            eigenvalues: Vec::new(),
            tests: [1.0; 3],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        // The tangent turns by 90 degrees and no test changes its sign.
        let points = [point(0.0, 0.0, [1.0, 0.0]), point(0.1, 0.0, [0.0, 1.0])];
        let cancel = AtomicBool::new(false);
        let broken = broken_step(&mut Curve, &points, &[], 0.1, &Options::default(), &cancel);
        assert!(matches!(broken, Ok(false)));
    }

    /// An equilibrium problem whose matrix is singular at the first iterate of the step
    /// taken back.
    struct SingularBack;

    impl Problem for SingularBack {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, _: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = 1.0;
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.fill(0.0);
            Ok(())
        }
        fn checks_other_branch(&self) -> bool {
            true
        }
    }

    #[test]
    fn a_step_back_that_meets_a_singular_matrix_does_not_end_the_run() {
        let point = |u: f64, alpha: f64, tangent: [f64; 2]| Point {
            u: vec![u],
            alpha,
            tangent: tangent.to_vec(),
            eigenvalues: Vec::new(),
            tests: [1.0; 3],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let points = [point(0.0, 0.0, [1.0, 0.0]), point(0.1, 0.0, [0.0, 1.0])];
        let cancel = AtomicBool::new(false);
        let p = &mut SingularBack;
        let broken = broken_step(p, &points, &[], 0.1, &Options::default(), &cancel);
        assert!(matches!(broken, Ok(false)), "{:?}", broken.err());
    }
}

#[cfg(test)]
mod far_landing_tests {
    use super::*;

    /// The curve `alpha = x0`, `x1 = 0`, except near `x0 = 0.05`, where the corrector reaches
    /// `x1 = 100`: another part of the curve on the same hyperplanes, on the bound 0.05 there.
    struct Sheets;
    impl Problem for Sheets {
        fn dim(&self) -> usize {
            3
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            let far = (x[0] - 0.05).abs() < 0.01;
            out[0] = x[1] - if far { 100.0 } else { 0.0 };
            out[1] = x[2] - x[0];
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            // Column-major: d/dx0, d/dx1, d/dalpha.
            out.copy_from_slice(&[0.0, -1.0, 1.0, 0.0, 0.0, 1.0]);
            Ok(())
        }
    }

    #[test]
    fn a_far_point_on_the_bound_is_not_landed_on() {
        let landed = land_on_bound(
            &mut Sheets,
            &[0.0, 0.0, 0.0],
            &[1.0, 0.0, 0.0],
            0.1,
            &[0.1, 0.0, 0.1],
            0.05,
            1.0,
            &Options::default(),
            &AtomicBool::new(false),
        );
        match landed {
            Ok(l) => panic!("landed on {:?}", l.x),
            Err(e) => assert!(
                matches!(e, StopReason::Error(EngineError::NewtonFailed { .. })),
                "{e:?}"
            ),
        }
    }
}
