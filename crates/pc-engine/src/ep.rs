//! Equilibrium branches: the EP problem over a model.

use crate::branch::{Branch, Options, Point, START_NEWTON, StopReason};
use crate::cycle::{
    nearest_pair_is_complex, pair_factors, pair_product, pair_product_scaled, shifted_product,
    shifted_product_scaled, split_factors, times_two_500,
};
use crate::error::EngineError;
use crate::jumps;
use crate::lost::{self, Spectrum};
use crate::model::ModelEval;
use crate::normal::{SITTING_TOL, attach_map_coefficients};
use crate::palc::{NOT_FINITE_STOP, residual_at_floor, run_branch_with, step_at_floor};
use crate::problem::{Problem, dense_bordered_solve};
use crate::refine::{
    branch_point_between, branch_point_on, broken_branch_point, refine_specials, refined_hopf,
};
use crate::tests_fn::{EigenMemo, by_modulus, sign_log_without};
use pc_ir::EntryKind;
use pc_linalg::{LinalgError, Lu, LuWork, null_right, room, singular_values};
use std::sync::atomic::{AtomicBool, Ordering};

/// Where and along which parameter an equilibrium branch starts.
#[derive(Clone, Debug)]
pub struct EpSetup {
    /// Index of the continuation parameter among the model parameters.
    pub free: usize,
    /// All `n_p` parameter values; the engine appends t = 0.
    pub params: Vec<f64>,
    /// Guess for the starting equilibrium.
    pub u0: Vec<f64>,
    /// Set when the start is a special point; no special point is looked for on the first
    /// step. Default false.
    pub start_is_special: bool,
    /// First tangent (u, alpha), `n + 1` values, set by `switch_bp`. When present the run
    /// starts at `u0` without the equilibrium solve and leaves along this tangent
    /// (normalized; `Options::direction` -1 reverses it). Default `None`.
    pub tangent0: Option<Vec<f64>>,
}

impl EpSetup {
    /// Setup with the defaults of every later field.
    pub fn new(free: usize, params: Vec<f64>, u0: Vec<f64>) -> EpSetup {
        EpSetup {
            free,
            params,
            u0,
            start_is_special: false,
            tangent0: None,
        }
    }
}

/// F(u, alpha) = 0 with x = (u, alpha), alpha being parameter `free`.
///
/// On the residual `G = F - x` of a map (`ModelEval::map_residual`, SPEC section 8v) the
/// state matrix is `G_u + I = F_u`, so the stored eigenvalues are the multipliers, and the
/// two codim-2 slots hold `psi_PD = prod (mu_i + 1)` and `psi_NS = prod_{i<j} (mu_i mu_j - 1)`.
pub struct EpProblem<'a> {
    model: &'a mut dyn ModelEval,
    free: usize,
    /// Parameters with t = 0 appended; entry `free` is overwritten by alpha.
    p: Vec<f64>,
    jac_u: Vec<f64>,
    /// The x (state and alpha) at which `jac_u` holds the JacU entry, compared by bits. Set
    /// only after a successful eval into `jac_u` and cleared before any eval that overwrites it.
    jac_u_x: Vec<f64>,
    jac_u_ok: bool,
    jac_p: Vec<f64>,
    map: bool,
    detect_pd: bool,
    detect_ns: bool,
    /// The storage of the bordered solve, kept between calls for a small model.
    work: Option<LuWork>,
    memo: EigenMemo,
}

/// A factor of a PD or NS test of at most this modulus at the start of a run that begins at
/// a special point may be the factor that vanishes there, so the test is not looked at on the
/// first step. At a period doubling of F^k the multiplier of F^(2k) is 1 and the factor of PD
/// is 2; a located PD or NS point keeps its factor far below this.
const FIRST_STEP_FACTOR: f64 = 1e-4;

/// `psi_PD`, the product of mu_i + 1. Where the plain product leaves the range of f64 it is
/// NaN, which reads as "not defined here", so it is then taken from the scaled product, which
/// saturates to a signed infinity. The plain value keeps its bits wherever it is finite.
pub(crate) fn pd_test(eigs: &[(f64, f64)]) -> f64 {
    let plain = shifted_product(eigs, 1.0);
    if plain.is_finite() || !eigs.iter().all(|e| e.0.is_finite() && e.1.is_finite()) {
        return plain;
    }
    let (m, k) = shifted_product_scaled(eigs, 1.0);
    times_two_500(m, k)
}

/// Names of the codim-2 tests of a fixed point branch of a map.
const MAP_LABELS: [&str; 2] = ["PD", "NS"];

impl<'a> EpProblem<'a> {
    /// True when `jac_u` holds JacU at exactly this x, bit for bit.
    fn jac_u_hit(&self, x: &[f64]) -> bool {
        self.jac_u_ok
            && x.len() == self.jac_u_x.len()
            && x.iter()
                .zip(&self.jac_u_x)
                .all(|(a, b)| a.to_bits() == b.to_bits())
    }

    /// Notes that `jac_u` now holds JacU at `x`.
    fn remember_jac_u(&mut self, x: &[f64]) {
        if x.len() == self.jac_u_x.len() {
            self.jac_u_x.copy_from_slice(x);
            self.jac_u_ok = true;
        }
    }

    /// Checks the setup against the model.
    pub fn new(
        model: &'a mut dyn ModelEval,
        setup: &EpSetup,
    ) -> Result<EpProblem<'a>, EngineError> {
        check_setup(model, setup, true)?;
        let mut p = setup.params.clone();
        p.push(0.0);
        let (n, n_p) = (model.n(), model.n_p());
        let map = model.map_residual();
        room(n, n)?;
        room(n, n_p)?;
        Ok(EpProblem {
            model,
            free: setup.free,
            p,
            jac_u: vec![0.0; n * n],
            jac_u_x: vec![0.0; n + 1],
            jac_u_ok: false,
            jac_p: vec![0.0; n * n_p],
            map,
            detect_pd: true,
            detect_ns: true,
            work: None,
            memo: EigenMemo::default(),
        })
    }
}

/// `need_free` is false for a plain Newton solve, which never varies a parameter, so a model
/// without parameters can run it.
fn check_setup(model: &dyn ModelEval, setup: &EpSetup, need_free: bool) -> Result<(), EngineError> {
    if model.n() == 0 {
        return Err(EngineError::BadProblem("the model has no variables".into()));
    }
    if setup.params.len() != model.n_p() {
        return Err(EngineError::BadProblem(format!(
            "expected {} parameters, got {}",
            model.n_p(),
            setup.params.len()
        )));
    }
    if need_free && setup.free >= model.n_p() {
        return Err(EngineError::BadProblem(format!(
            "parameter index {} is out of range",
            setup.free
        )));
    }
    if setup.u0.len() != model.n() {
        return Err(EngineError::BadProblem(format!(
            "expected {} state values, got {}",
            model.n(),
            setup.u0.len()
        )));
    }
    Ok(())
}

impl Problem for EpProblem<'_> {
    fn dim(&self) -> usize {
        self.model.n() + 1
    }

    /// The bordered solve of the trait, in the kept storage while the matrix is small (see
    /// [`LuWork`]). What that storage does not take goes to the default route, which names
    /// the error or scales the matrix.
    fn bordered_solve(
        &mut self,
        jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        let n = self.dim();
        if self.work.is_none() {
            self.work = LuWork::new(n);
        }
        if let Some(work) = &mut self.work
            && let Some(det) = work.solve_border_row(jac, border, rhs, sol)
        {
            return Ok(det);
        }
        dense_bordered_solve(n, jac, border, rhs, sol)
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.model.n();
        self.p[self.free] = x[n];
        self.model.eval(&EntryKind::F, &x[..n], &self.p, &[], out)
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.model.n();
        self.p[self.free] = x[n];
        self.jac_u_ok = false;
        self.model
            .eval(&EntryKind::JacU, &x[..n], &self.p, &[], &mut self.jac_u)?;
        self.model.eval_jac_p_cols(
            &[self.free],
            &x[..n],
            &self.p,
            &mut self.jac_p,
            &mut out[n * n..],
        )?;
        self.remember_jac_u(x);
        out[..n * n].copy_from_slice(&self.jac_u);
        Ok(())
    }

    fn eigen_memo(&mut self) -> Option<&mut EigenMemo> {
        Some(&mut self.memo)
    }

    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        let n = self.model.n();
        self.p[self.free] = x[n];
        // `jacobian` at this very x has left JacU in `jac_u`; the evaluation is a pure
        // function of x and the parameters, so a second one would write the same bits.
        if !self.jac_u_hit(x) {
            self.jac_u_ok = false;
            self.model
                .eval(&EntryKind::JacU, &x[..n], &self.p, &[], &mut self.jac_u)?;
            self.remember_jac_u(x);
        }
        room(n, n)?;
        let mut a = self.jac_u.clone();
        if self.map {
            for i in 0..n {
                a[i + n * i] += 1.0;
            }
        }
        Ok(Some(a))
    }

    fn hopf_from(
        &mut self,
        from: &Point,
        sitting: &[[(f64, f64); 2]],
        opts: &Options,
        cancel: &AtomicBool,
    ) -> Result<Option<Vec<f64>>, EngineError> {
        let n_p = self.model.n_p();
        refined_hopf(
            &mut *self.model,
            &self.p[..n_p],
            self.free,
            from,
            sitting,
            opts,
            cancel,
        )
    }

    fn may_stay_singular(&self) -> bool {
        true
    }

    /// PD and NS of a map, each where no factor of its test is near zero at the start but
    /// those that sit there over the whole step. LP, BP and H stay out.
    fn first_step_tests(&self, a: &[(f64, f64)], b: &[(f64, f64)]) -> u64 {
        if !self.map {
            return 0;
        }
        let mut tests = 0;
        for i in 0..MAP_LABELS.len() {
            let near = near_factors(i, a, FIRST_STEP_FACTOR);
            if near == self.sitting_factors(i, a).min(self.sitting_factors(i, b)) {
                tests |= 1 << (3 + i);
            }
        }
        tests
    }

    fn sitting_sums(&self) -> bool {
        true
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        if self.map { &MAP_LABELS } else { &[] }
    }

    fn codim2_tests(
        &mut self,
        _x: &[f64],
        _tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        if !self.map {
            return Ok(Vec::new());
        }
        let have = !eigs.is_empty();
        let pd = if self.detect_pd && have {
            pd_test(eigs)
        } else {
            f64::NAN
        };
        let ns = if self.detect_ns && have {
            pair_product(eigs)
        } else {
            f64::NAN
        };
        Ok(vec![pd, ns])
    }

    fn codim2_scaled(&self, i: usize, _x: &[f64], eigs: &[(f64, f64)]) -> Option<(f64, i32)> {
        match i {
            0 if self.map => Some(shifted_product_scaled(eigs, 1.0)),
            1 if self.map => Some(pair_product_scaled(eigs)),
            _ => None,
        }
    }

    /// A zero of `psi_NS` is an NS point only when the pair with product closest to 1 is
    /// complex; a real pair with product 1 is a neutral saddle and gets no label.
    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        match i {
            0 => Some("PD"),
            1 => nearest_pair_is_complex(eigs).then_some("NS"),
            _ => None,
        }
    }

    fn branch_point_on(
        &mut self,
        ends: [&Point; 2],
        opts: &Options,
        cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        let n_p = self.model.n_p();
        branch_point_on(
            &mut *self.model,
            &self.p[..n_p],
            self.free,
            ends,
            opts,
            cancel,
        )
    }

    fn false_branch_point(
        &mut self,
        at: Option<&Point>,
        reach: f64,
        opts: &Options,
        cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        let Some(at) = at else {
            return Ok(true);
        };
        let n_p = self.model.n_p();
        broken_branch_point(
            &mut *self.model,
            &self.p[..n_p],
            self.free,
            at,
            reach,
            opts,
            cancel,
        )
    }

    fn checks_other_branch(&self) -> bool {
        true
    }

    fn branch_point_between(
        &mut self,
        from: &Point,
        to: &Point,
        reach: f64,
        opts: &Options,
        cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        let n_p = self.model.n_p();
        branch_point_between(
            &mut *self.model,
            &self.p[..n_p],
            self.free,
            [from, to],
            reach,
            opts,
            cancel,
        )
    }

    /// The multipliers of a map (pairs for NS) that sit at the bifurcation value of the test
    /// up to rounding.
    fn sitting_factors(&self, i: usize, eigs: &[(f64, f64)]) -> usize {
        if !self.map {
            return 0;
        }
        near_factors(i, eigs, SITTING_TOL)
    }

    fn codim2_without(&self, i: usize, eigs: &[(f64, f64)], m: usize) -> (f64, f64) {
        sign_log_without(&map_factors(i, eigs), m)
    }

    /// An NS point is judged by the pair nearest to 1 among those that do not sit there.
    fn codim2_label_without(
        &self,
        i: usize,
        eigs: &[(f64, f64)],
        m: usize,
    ) -> Option<&'static str> {
        if i != 1 || m == 0 {
            return self.codim2_label(i, eigs);
        }
        // The pairs (j, k) in the order of `pair_factors`.
        let pairs: Vec<(usize, usize)> = (0..eigs.len())
            .flat_map(|j| (j + 1..eigs.len()).map(move |k| (j, k)))
            .collect();
        let at = *by_modulus(&map_factors(i, eigs)).get(m)?;
        let (j, k) = pairs[at];
        nearest_pair_is_complex(&[eigs[j], eigs[k]]).then_some("NS")
    }
}

/// How many factors of codim-2 test `i` of a map have a modulus of at most `tol`. Asked at
/// every step, so it builds no list.
fn near_factors(i: usize, mu: &[(f64, f64)], tol: f64) -> usize {
    match i {
        0 => split_factors(mu.iter().map(|m| (m.0 + 1.0, m.1)), tol).0,
        1 => split_factors(pair_factors(mu), tol).0,
        _ => 0,
    }
}

/// The factors of codim-2 test `i` of a map: `mu + 1` for PD, `mu_j mu_k - 1` for NS.
fn map_factors(i: usize, mu: &[(f64, f64)]) -> Vec<(f64, f64)> {
    match i {
        0 => mu.iter().map(|m| (m.0 + 1.0, m.1)).collect(),
        1 => pair_factors(mu).collect(),
        _ => Vec::new(),
    }
}

/// Newton's method on F(u) = 0 at the parameters of `setup`, from `setup.u0`. Uses the
/// tolerances and the iteration cap of the corrector; gives `NewtonFailed` otherwise.
pub fn equilibrium(
    model: &mut dyn ModelEval,
    setup: &EpSetup,
    opts: &Options,
) -> Result<Vec<f64>, EngineError> {
    newton_equilibrium(model, setup, opts, false, None)
}

/// A root has settled when the last step moved no component by more than this part of the
/// largest state, or by more than `tol_x` times it where the caller asked for less, so only
/// states far below 1 take more steps. It has settled as well when the new state is at most
/// this part of that step, as at a root where every state is zero.
const SETTLED: f64 = 1e-6;

/// Most Newton steps a search takes after the tolerances accepted a point that has not
/// settled: a degenerate root at zero never settles.
const EXTRA_STEPS: usize = 8;

/// Largest ratio of the last Newton step to the one before at which the degenerate accept
/// takes a point. Newton reaches a root of order m with steps that shrink by (m - 1) / m,
/// so the orders up to 10 pass. On a tail where the right-hand side only decays towards
/// zero, as `exp(x)` does towards minus infinity, the steps keep nearly their length.
const TAIL_RATIO: f64 = 0.9;

/// [`equilibrium`] for a front end that labels what it finds. A singular Jacobian is a
/// degenerate equilibrium (a zero eigenvalue, as at `x' = x^3`) in two cases. Newton reaches
/// such a point only linearly, and the pivot ratio of the LU factorization falls below its
/// threshold before `|dx| <= tol_x`. The point comes back as converged when `F` is exactly
/// zero at it, or when at least two Newton steps have been taken, the last step lowered the
/// largest `|F|`, that value is at most `tol_f`, and the largest `|dx|` of the last step is
/// at most `TAIL_RATIO` times that of the step before it. Anything else at a singular Jacobian is
/// `Singular`: the pivot test is relative and `tol_f` is absolute, so a badly scaled
/// Jacobian with a small `F` says nothing about an equilibrium, at the start or after one
/// step (`x' = 1e-11 (1 - x) y`, `y' = -1e8 (y - 1)` from (0, 1e4)). No rule here proves
/// closeness: the point can be farther from the equilibrium than `tol_x` (`x' = x^3` is
/// accepted about 1e-8 away), and the rule closes the known probes only. `equilibrium`
/// keeps the error, since a branch must not start at a singular point without a start
/// tangent.
///
/// `tol_x` is absolute, so it can accept a point where a step is still as large as the state,
/// as for a root far below 1. The search then goes on while the steps shrink, for at most
/// `EXTRA_STEPS` more and within `max_newton`, until the root has settled (see `SETTLED`);
/// where that does not happen, as at a degenerate root, the accepted point stays.
pub fn equilibrium_degenerate(
    model: &mut dyn ModelEval,
    setup: &EpSetup,
    opts: &Options,
) -> Result<Vec<f64>, EngineError> {
    newton_equilibrium(model, setup, opts, true, None)
}

/// The equilibrium that a run starts from: [`equilibrium`] with the cap of the start (see
/// `Options::start_newton`), ended by `cancel`, and with the likely causes of a singular
/// Jacobian in the message.
pub(crate) fn start_equilibrium(
    model: &mut dyn ModelEval,
    setup: &EpSetup,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Vec<f64>, EngineError> {
    let changed = opts.max_newton != Options::default().max_newton;
    let cap = opts.start_newton.unwrap_or(if changed {
        opts.max_newton
    } else {
        START_NEWTON
    });
    let opts = Options {
        max_newton: cap,
        ..opts.clone()
    };
    newton_equilibrium(model, setup, &opts, false, Some(cancel)).map_err(|e| match e {
        EngineError::Singular(_) => EngineError::Singular(
            "the Jacobian is singular in the Newton iteration for the first point; likely \
             causes are a start value where the equations are flat, so that Newton cannot \
             step (try another start), a conserved quantity (use it to remove one \
             variable), two equations that say the same, or a start on a fold or a branch \
             point"
                .into(),
        ),
        e => e,
    })
}

pub(crate) fn newton_equilibrium(
    model: &mut dyn ModelEval,
    setup: &EpSetup,
    opts: &Options,
    accept_degenerate: bool,
    cancel: Option<&AtomicBool>,
) -> Result<Vec<f64>, EngineError> {
    check_setup(model, setup, false)?;
    let n = model.n();
    room(n, n)?;
    let mut p = setup.params.clone();
    p.push(0.0);
    let mut u = setup.u0.clone();
    let mut f = vec![0.0; n];
    let mut jac = vec![0.0; n * n];
    let mut res = f64::INFINITY;
    // Whether the last step was at the rounding floor.
    let mut small = false;
    // Largest |F| at the iterate before the last completed step; infinite before a step.
    let mut before = f64::INFINITY;
    // Largest |dx| of the last completed step and of the one before it; infinite before a step.
    let mut last_step = f64::INFINITY;
    let mut prev_step = f64::INFINITY;
    // The point that the tolerances accepted, while the search goes on for its digits.
    let mut accepted: Option<Vec<f64>> = None;
    // The steps since then, the accepting one included.
    let mut since = 0;
    // `steps` is the number of completed Newton steps: every earlier iteration took one.
    for steps in 0..opts.max_newton {
        if cancel.is_some_and(|c| c.load(Ordering::Relaxed)) {
            return Err(EngineError::Cancelled);
        }
        let evaluated = model
            .eval(&EntryKind::F, &u, &p, &[], &mut f)
            .and_then(|()| model.eval(&EntryKind::JacU, &u, &p, &[], &mut jac));
        if let Err(e) = evaluated {
            return accepted.map_or(Err(e), finite_state);
        }
        let finite = f.iter().all(|v| v.is_finite());
        let fmax = f.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
        // A solve that starts a run takes the scaled retry, so that rates of very different
        // size are no singular matrix. The search that a front end labels keeps the plain
        // pivot test: its accept rule below is stated on it (SPEC 8ai-2).
        let factored = if accept_degenerate {
            Lu::new_unscaled(&jac, n)
        } else {
            Lu::new(&jac, n)
        };
        let lu = match factored {
            Ok(lu) => lu,
            // See `equilibrium_degenerate` for the rule.
            Err(LinalgError::Singular)
                if accept_degenerate
                    && finite
                    && (f.iter().all(|v| *v == 0.0)
                        || (steps >= 2
                            && fmax <= opts.tol_f
                            && fmax < before
                            && last_step <= TAIL_RATIO * prev_step)) =>
            {
                return finite_state(accepted.unwrap_or(u));
            }
            Err(e) => return accepted.map_or(Err(e.into()), finite_state),
        };
        before = fmax;
        for fi in f.iter_mut() {
            *fi = -*fi;
        }
        if let Err(e) = lu.solve(&mut f) {
            return accepted.map_or(Err(e.into()), finite_state);
        }
        let mut dxn = 0.0_f64;
        for (ui, d) in u.iter_mut().zip(&f) {
            *ui += d;
            dxn = dxn.max(d.abs());
        }
        prev_step = last_step;
        last_step = dxn;
        small = step_at_floor(&f, &u, opts.tol_x);
        let size = u.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
        let settled =
            !accept_degenerate || dxn <= SETTLED.max(opts.tol_x) * size || size <= SETTLED * dxn;
        if accepted.is_some() && dxn >= prev_step {
            break;
        }
        if let Err(e) = model.eval(&EntryKind::F, &u, &p, &[], &mut f) {
            return accepted.map_or(Err(e), finite_state);
        }
        res = f.iter().fold(0.0, |m, v| m.max(v.abs()));
        if dxn <= opts.tol_x && res <= opts.tol_f {
            if settled {
                return finite_state(u);
            }
            if accepted.is_none() {
                accepted = Some(u.clone());
            }
        }
        since += usize::from(accepted.is_some());
        if since > EXTRA_STEPS {
            break;
        }
    }
    if let Some(u) = accepted {
        return finite_state(u);
    }
    // At a large state rounding error alone can fail both tests (SPEC section 5).
    if small && residual_at_floor(&f, &jac, &u, opts.tol_f) {
        return finite_state(u);
    }
    Err(EngineError::NewtonFailed {
        iters: opts.max_newton,
        residual: res,
    })
}

/// A converged state, unless one of its values is infinite: `F` can be exactly zero there,
/// as for `exp(x) - exp(2 x)` at minus infinity, and that is no equilibrium.
fn finite_state(u: Vec<f64>) -> Result<Vec<f64>, EngineError> {
    if u.iter().all(|v| v.is_finite()) {
        Ok(u)
    } else {
        Err(EngineError::NotFinite(
            "a state of the Newton iteration, so no equilibrium was found".into(),
        ))
    }
}

/// Continues the equilibrium found from `setup.u0` along parameter `setup.free`. Each LP,
/// BP and H found on the way is refined with its defining system afterwards (see
/// `refine_specials`). On the residual of a map (SPEC section 8v) the H test is off, PD and
/// NS follow `Options::detect_pd` and `Options::detect_ns`, and the PD and NS points get
/// their normal form coefficients without refinement.
pub fn continue_ep(
    model: &mut dyn ModelEval,
    setup: &EpSetup,
    opts: &Options,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    // With a first tangent the start is a branch point, where A is singular, so Newton on
    // F(u) = 0 is skipped and the start must already be an equilibrium. A special start
    // without a tangent (LP, H or BP) skips it too, since A is singular at an LP and a
    // fixed-alpha solve fails there.
    let special = setup.start_is_special && setup.tangent0.is_none();
    let u = if setup.tangent0.is_some() || special {
        check_setup(model, setup, true)?;
        setup.u0.clone()
    } else {
        start_equilibrium(model, setup, opts, cancel)?
    };
    let mut start = setup.clone();
    start.u0 = u.clone();
    let mut x = u;
    x.push(setup.params[setup.free]);
    let map = model.map_residual();
    let map_opts = Options {
        detect_h: false,
        ..opts.clone()
    };
    let opts = if map { &map_opts } else { opts };
    let mut problem = EpProblem::new(model, &start)?;
    problem.detect_pd = opts.detect_pd;
    problem.detect_ns = opts.detect_ns;
    let mut tangent0 = setup.tangent0.clone();
    if tangent0.is_some() || special {
        let mut f = vec![0.0; x.len() - 1];
        problem.residual(&x, &mut f)?;
        let res = f.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
        if res.is_nan() || res > opts.tol_f {
            let what = if special {
                "the special start point is not an equilibrium"
            } else {
                "the start of the switched branch is not an equilibrium"
            };
            return Err(EngineError::BadProblem(what.into()));
        }
    }
    if special {
        tangent0 = Some(special_tangent(&mut problem, &x)?);
    }
    let mut poles = Vec::new();
    let mut branch = run_branch_with(
        &mut problem,
        &x,
        tangent0.as_deref(),
        opts,
        setup.start_is_special,
        lost_kind(map, opts),
        cancel,
        on_point,
        &mut poles,
    )?;
    drop(problem);
    if branch.stop != StopReason::Cancelled {
        refine_specials(model, &setup.params, setup.free, opts, cancel, &mut branch);
        // A recursion cap error in the coefficients ends the run with that error (SPEC 8af-5).
        if map
            && let Err(e) = attach_map_coefficients(model, &setup.params, setup.free, &mut branch)
        {
            branch.end_with_error(e);
        }
    }
    lost_warnings(&mut branch, map, opts, setup.start_is_special, &poles);
    rounding_warning(&mut branch, &setup.params, &[setup.free], &[], opts);
    jumps::warn_branch(&mut branch, model.jumps(&[setup.free]), map);
    Ok(branch)
}

/// The warning of a run that ends with `step_too_small` where a state or a parameter is so
/// large that rounding error can exceed the absolute tolerances of the corrector (SPEC
/// section 5).
/// `free` are the parameters that move: their values are those of the point, not of
/// `params`. `skip` lists the entries of a point that are neither a state nor a parameter, such
/// as the period of a cycle, counted from the end of the point.
pub(crate) fn rounding_warning(
    branch: &mut Branch,
    params: &[f64],
    free: &[usize],
    skip: &[usize],
    opts: &Options,
) {
    // A stop that a value which is not finite caused is not one of rounding.
    let no_value = branch.warnings.iter().position(|w| w == NOT_FINITE_STOP);
    let Some(last) = branch.points.last() else {
        return;
    };
    // A first step below Hmin takes no step for another reason, which the run says itself.
    if branch.stop != StopReason::StepTooSmall || (branch.points.len() == 1 && opts.h0 < opts.hmin)
    {
        return;
    }
    let fixed = params
        .iter()
        .enumerate()
        .filter(|(i, _)| !free.contains(i))
        .map(|(_, v)| v);
    let values = last
        .u
        .iter()
        .rev()
        .enumerate()
        .filter(|(i, _)| !skip.contains(i))
        .map(|(_, v)| v);
    let largest = values
        .chain([&last.alpha])
        .chain(fixed)
        .fold(0.0_f64, |m, v| m.max(v.abs()));
    // Eight units in the last place: the rounding noise of a right-hand side is a few units.
    let large = largest.is_finite() && largest * (8.0 * f64::EPSILON) >= opts.tol_x.min(opts.tol_f);
    if let Some(at) = no_value {
        // At small values the stop says enough, as it did before.
        if !large {
            branch.warnings.remove(at);
        }
    } else if large {
        let power = (largest * f64::EPSILON * 1e3).log10().ceil() as i32;
        branch.warnings.push(format!(
            "the step became too small where states or parameters reach {largest:.1e}; \
             rounding error at that size can exceed the absolute tolerances TolX = {:e} and \
             TolF = {:e}; if the branch does not end at the edge of the model's domain, raise \
             both (for example to 1e{power}) or rescale the model",
            opts.tol_x, opts.tol_f
        ));
    }
}

/// What the values of an equilibrium or fixed point branch are, for the steps whose special
/// points do not explain the change; `None` for a run that does not look for every kind of
/// point, which is not checked.
fn lost_kind(map: bool, opts: &Options) -> Option<Spectrum> {
    let third = if map {
        opts.detect_pd && opts.detect_ns
    } else {
        opts.detect_h
    };
    let kind = if map { Spectrum::Map } else { Spectrum::Flow };
    (opts.detect_lp && opts.detect_bp && third).then_some(kind)
}

/// A step on which a state changed by more than this part of its own size, and `JUMP_MISS`
/// times more than the tangents at both ends give for the change of the parameter, may have
/// landed on another part of the curve. That is so with states far below 1, where the
/// arclength is that of the parameter alone.
const JUMP_SIZE: f64 = 0.5;
const JUMP_MISS: f64 = 10.0;

/// The first such step of the branch, as the index of its first point. A change within 100
/// `tol_x` counts as none, and a step across a fold is not judged.
pub(crate) fn state_jump(points: &[Point], tol_x: f64) -> Option<usize> {
    points.windows(2).position(|w| {
        let (a, b) = (&w[0], &w[1]);
        let n = a.u.len();
        let (va, vb) = (a.tangent[n], b.tangent[n]);
        let da = b.alpha - a.alpha;
        va * vb > 0.0
            && (0..n).any(|i| {
                let (x0, x1) = (a.u[i], b.u[i]);
                let moved = (x1 - x0).abs();
                moved > JUMP_SIZE * x0.abs().max(x1.abs())
                    && moved > 100.0 * tol_x
                    && moved * va.abs() > JUMP_MISS * (a.tangent[i] * da).abs()
                    && moved * vb.abs() > JUMP_MISS * (b.tangent[i] * da).abs()
            })
    })
}

/// Adds the warnings of `lost::lost_points` to an equilibrium or fixed point branch. Each step
/// in `poles` passed a pole, which accounts for one eigenvalue of a flow, as a BP does. A
/// multiplier of a map stays outside the circle there.
fn lost_warnings(
    branch: &mut Branch,
    map: bool,
    opts: &Options,
    skip_first: bool,
    poles: &[usize],
) {
    if let Some(k) = state_jump(&branch.points, opts.tol_x) {
        branch.warnings.push(format!(
            "a state changed far more than the curve gives between points {k} and {}, so the \
             run may have jumped to another part of the curve; check the points there with a \
             smaller Hmax, or with the states in larger units",
            k + 1
        ));
    }
    let Some(kind) = lost_kind(map, opts) else {
        return;
    };
    // The unit of the band: 1, or for a flow that stays below it everywhere, as in slow units
    // of time, the largest part of an eigenvalue on the branch. One unit for all points, so that
    // rounding noise at a point where all values vanish stays on neither side.
    // The larger of the two parts stands for the modulus, which needs no square root.
    let unit = if kind == Spectrum::Flow {
        branch
            .points
            .iter()
            .flat_map(|p| &p.eigenvalues)
            .fold(0.0_f64, |m, z| m.max(z.0.abs()).max(z.1.abs()))
            .min(1.0)
    } else {
        1.0
    };
    let points: Vec<_> = branch
        .points
        .iter()
        .map(|p| (p.alpha, lost::count_in(kind, &p.eigenvalues, unit)))
        .collect();
    let poles = if map { &[] } else { poles };
    let specials = branch.specials.iter().map(|s| (s.index, s.label.as_str()));
    let specials = specials.chain(poles.iter().map(|&k| (k + 1, "BP")));
    let found = lost::lost_points(kind, &points, specials, skip_first, &[]);
    branch.warnings.extend(found);
}

/// Relative size of the smallest singular value of `[F_u F_alpha]` below which the matrix
/// counts as rank deficient. This is the constant `palc::kernel_tangent` uses to tell a
/// two-dimensional null space from a one-dimensional one.
const RANK_TOL: f64 = 1e-8;

/// First tangent at a special start. The `n` by `n + 1` matrix `[F_u F_alpha]` has a
/// one-dimensional null space at an LP and at an H, so the tangent is that null vector.
/// At a BP the rank is `n - 1`, no single tangent exists, and the start is refused.
///
/// The sign is fixed so that the alpha component is positive; at an LP that component is
/// zero up to rounding, and then the first state component of size above `RANK_TOL` is made
/// positive instead. `Options::direction` -1 reverses the result in `run_branch`.
fn special_tangent(problem: &mut EpProblem<'_>, x: &[f64]) -> Result<Vec<f64>, EngineError> {
    let n = x.len() - 1;
    let mut jac = vec![0.0; n * (n + 1)];
    problem.jacobian(x, &mut jac)?;
    let s = singular_values(&jac, n, n + 1)?;
    if s.iter().any(|v| !v.is_finite()) {
        return Err(EngineError::NotFinite("Jacobian at the start".into()));
    }
    if s[n - 1] <= RANK_TOL * s[0] {
        return Err(EngineError::BadProblem(
            "the start is a branch point, where the tangent is not unique; \
             start from a point of the branch before it, and use Switch there to follow \
             the other branch as well; if that run finds no BP there, as where three or more \
             branches cross, start on the other branch itself"
                .into(),
        ));
    }
    let mut t = null_right(&jac, n, n + 1, 1)?.swap_remove(0);
    let lead = if t[n].abs() > RANK_TOL {
        t[n]
    } else {
        t.iter()
            .copied()
            .find(|c| c.abs() > RANK_TOL)
            .unwrap_or(1.0)
    };
    if lead < 0.0 {
        for c in t.iter_mut() {
            *c = -*c;
        }
    }
    Ok(t)
}

#[cfg(test)]
mod tests {
    use super::*;
    use pc_linalg::MAX_WORK;

    /// A model of n states, for the solves that never ask it for a value.
    struct Sizes(usize);

    impl ModelEval for Sizes {
        fn n(&self) -> usize {
            self.0
        }
        fn n_p(&self) -> usize {
            1
        }
        fn eval(
            &mut self,
            _: &EntryKind,
            _: &[f64],
            _: &[f64],
            _: &[f64],
            _: &mut [f64],
        ) -> Result<(), EngineError> {
            Ok(())
        }
    }

    /// The override of the bordered solve answers as the default route does, below, at and
    /// above the size up to which it keeps its storage, after a failed call as before one.
    #[test]
    fn the_bordered_solve_of_an_equilibrium_branch_is_that_of_the_trait() {
        let bits = |v: &[f64]| v.iter().map(|a| a.to_bits()).collect::<Vec<u64>>();
        for states in [1, 2, 9, MAX_WORK - 1, MAX_WORK] {
            let n = states + 1;
            let mut model = Sizes(states);
            let setup = EpSetup::new(0, vec![0.0], vec![0.0; states]);
            let mut problem = EpProblem::new(&mut model, &setup).unwrap();
            let mut seed = 0x9E37_79B9_u64;
            let mut draw = move || {
                seed = seed.wrapping_mul(0x5851_F42D_4C95_7F2D).wrapping_add(1);
                (seed >> 11) as f64 / (1u64 << 52) as f64 - 1.0
            };
            let jac: Vec<f64> = (0..states * n).map(|_| draw()).collect();
            let border: Vec<f64> = (0..n).map(|_| draw()).collect();
            let rhs: Vec<f64> = (0..n).map(|_| draw()).collect();
            let mut not_finite = border.clone();
            not_finite[0] = f64::NAN;
            let zero = vec![0.0; n];
            // diag(1, .., 1e20), which only the scaled retry takes.
            let mut far = vec![0.0; states * n];
            for k in 0..states {
                far[k + states * k] = 1.0;
            }
            let mut far_border = zero.clone();
            far_border[states] = 1e20;
            let cases: [(&[f64], &[f64], usize); 8] = [
                (&jac, &border, n),
                (&jac, &not_finite, n),
                (&jac, &border, n),
                (&jac, &zero, n),
                (&far, &far_border, n),
                (&jac[1..], &border, n),
                (&jac, &border, n - 1),
                (&jac, &border, n),
            ];
            for (jac, border, len) in cases {
                let mut got = vec![7.0; len];
                let mut want = vec![7.0; len];
                let a = problem.bordered_solve(jac, border, &rhs, &mut got);
                let b = dense_bordered_solve(n, jac, border, &rhs, &mut want);
                assert_eq!(
                    a.map(f64::to_bits).map_err(|e| e.to_string()),
                    b.map(f64::to_bits).map_err(|e| e.to_string()),
                    "n = {n}"
                );
                assert_eq!(bits(&got), bits(&want), "n = {n}");
            }
            assert_eq!(problem.work.is_some(), n <= MAX_WORK, "n = {n}");
        }
    }

    /// `u' = p0 - u^2`, counting the evaluations of each entry.
    struct Counting {
        jac_u: usize,
        jac_p: usize,
    }

    impl ModelEval for Counting {
        fn n(&self) -> usize {
            1
        }
        fn n_p(&self) -> usize {
            2
        }
        fn eval(
            &mut self,
            kind: &EntryKind,
            x: &[f64],
            p: &[f64],
            _v: &[f64],
            out: &mut [f64],
        ) -> Result<(), EngineError> {
            match kind {
                EntryKind::F => out[0] = p[0] - x[0] * x[0],
                EntryKind::JacU => {
                    self.jac_u += 1;
                    out[0] = -2.0 * x[0];
                }
                EntryKind::JacP => {
                    self.jac_p += 1;
                    out[0] = 1.0;
                    out[1] = 0.0;
                }
                _ => {}
            }
            Ok(())
        }
    }

    fn setup() -> EpSetup {
        EpSetup {
            free: 0,
            params: vec![1.0, 0.0],
            u0: vec![1.0],
            start_is_special: false,
            tangent0: None,
        }
    }

    #[test]
    fn state_jacobian_reuses_jac_u_at_the_same_x_only() {
        let mut model = Counting { jac_u: 0, jac_p: 0 };
        let mut ep = EpProblem::new(&mut model, &setup()).unwrap();
        let mut out = vec![0.0; 2];
        let x = [1.0, 1.0];
        // Nothing to reuse before a `jacobian` call.
        assert_eq!(ep.state_jacobian(&x).unwrap(), Some(vec![-2.0]));
        ep.jacobian(&x, &mut out).unwrap();
        // The same x reuses JacU, and gives the same matrix.
        assert_eq!(ep.state_jacobian(&x).unwrap(), Some(vec![-2.0]));
        assert_eq!(ep.state_jacobian(&x).unwrap(), Some(vec![-2.0]));
        // A different state or a different alpha, even by one bit, evaluates again.
        let y = [f64::from_bits(1.0f64.to_bits() + 1), 1.0];
        assert_eq!(ep.state_jacobian(&y).unwrap(), Some(vec![-2.0 * y[0]]));
        let z = [1.0, 2.0];
        ep.jacobian(&x, &mut out).unwrap();
        assert_eq!(ep.state_jacobian(&z).unwrap(), Some(vec![-2.0]));
        drop(ep);
        // JacU: 1 (first state_jacobian) + 1 + 1 (y) + 1 (jacobian) + 1 (z).
        assert_eq!(model.jac_u, 5);
        assert_eq!(model.jac_p, 2);
    }

    /// The signs of test `i` at both ends of a step without the factors that sit at both.
    fn rest(ep: &EpProblem, i: usize, a: &[(f64, f64)], b: &[(f64, f64)]) -> (usize, f64, f64) {
        let m = ep.sitting_factors(i, a).min(ep.sitting_factors(i, b));
        (
            m,
            ep.codim2_without(i, a, m).0,
            ep.codim2_without(i, b, m).0,
        )
    }

    #[test]
    fn a_held_multiplier_is_left_out_of_the_test() {
        let mut model = Counting { jac_u: 0, jac_p: 0 };
        let mut ep = EpProblem::new(&mut model, &setup()).unwrap();
        let held = (-1.0 + 2e-16, 0.0);
        let a = [held, (-0.9, 0.0)];
        let b = [(-1.0 - 2e-16, 0.0), (-0.95, 0.0)];
        // Off the residual of a map nothing is left out.
        assert_eq!(rest(&ep, 0, &a, &b).0, 0);
        ep.map = true;
        // The other multiplier stays on one side of -1.
        assert_eq!(rest(&ep, 0, &a, &b), (1, 1.0, 1.0));
        // It crosses -1 in the same step.
        assert_eq!(rest(&ep, 0, &a, &[held, (-1.1, 0.0)]), (1, 1.0, -1.0));
        // The number that sits differs between the ends: the fewer count.
        let c = [(-1.0 - 1e-9, 0.0), (-0.95, 0.0)];
        assert_eq!(rest(&ep, 0, &a, &c).0, 0);
        assert_eq!(rest(&ep, 0, &a, &[held, (-1.0, 0.0)]).0, 1);
        // Nothing sits.
        assert_eq!(rest(&ep, 0, &[(-0.9, 0.0)], &[(-1.1, 0.0)]).0, 0);
    }

    #[test]
    fn a_held_neutral_pair_is_left_out_of_the_test_and_of_the_label() {
        let mut model = Counting { jac_u: 0, jac_p: 0 };
        let mut ep = EpProblem::new(&mut model, &setup()).unwrap();
        ep.map = true;
        // A pair on the unit circle and a second pair of modulus `r`.
        let at = |r: f64| [(0.6, 0.8), (0.6, -0.8), (0.0, r), (0.0, -r)];
        let (m, x, y) = rest(&ep, 1, &at(0.9), &at(0.95));
        assert_eq!((m, x), (1, y));
        // The second pair leaves the circle in the same step.
        let (m, x, y) = rest(&ep, 1, &at(0.9), &at(1.1));
        assert_eq!((m, x), (1, -y));
        assert_eq!(ep.codim2_label_without(1, &at(1.0 + 1e-9), 1), Some("NS"));
        // Beside the held pair a real pair with product 1 is a neutral saddle.
        let saddle = [(0.6, 0.8), (0.6, -0.8), (2.0, 0.0), (0.5, 0.0)];
        assert_eq!(ep.codim2_label_without(1, &saddle, 1), None);
        // No pair sits.
        assert_eq!(rest(&ep, 1, &[(0.0, 0.9), (0.0, -0.9)], &at(0.9)).0, 0);
        // Other tests of the problem have no such rule.
        assert_eq!(rest(&ep, 2, &at(0.9), &at(0.95)).0, 0);
    }
}
