//! Continuations on a worker thread, with poll and cancel.
//!
//! [`Run::start`] spawns a thread that builds the model, follows the branch and, when
//! asked, switches at a BP and follows the second branch. The caller polls the shared
//! state without blocking, reads points as they arrive and can cancel. This is the shape
//! the C ABI wraps. The body runs under `catch_unwind`, and a panic ends in
//! [`RunState::Panicked`].
//!
//! Points reach the shared state as they are accepted. When a branch finishes, the
//! `Branch` that the continuation returns (refined specials, stop reason) replaces the
//! streamed one, so specials are visible only after that. The streamed points have an empty
//! `tangent`; the finished branch keeps it. While a branch is running its
//! stored `stop` is a placeholder and is not meaningful.

use crate::branch::{Branch, Extras, Options, Point, SpecialPoint, StopReason};
use crate::curve2::CurveSetup;
use crate::cycle::{
    CycleCurveStart, CycleStart, HomStart, continue_cycle, continue_hom_curve, continue_lpc_curve,
    continue_ns_curve, continue_pd_curve,
};
use crate::dde::{
    DdeBranch, DdeCycleBranch, DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, DdeHopfBranch,
    DdeHopfCycle, DdeMeshAdapt, HopfExtras, HopfSetup, RootOptions,
    check_cycle_floquet as dde_check_cycle_floquet,
    continue_cycle_from_hopf as dde_continue_cycle_from_hopf,
    continue_cycle_switch as dde_continue_cycle_switch,
    continue_equilibrium as dde_continue_equilibrium, continue_hopf_with as dde_continue_hopf_with,
    hopf_cycle as dde_hopf_cycle, switch_cycle_bpc as dde_switch_cycle_bpc,
};
use crate::ep::{EpSetup, continue_ep};
use crate::error::EngineError;
use crate::hopfcurve::continue_hopf_curve;
use crate::iterate::{IterSetup, iterate_rows};
use crate::ivp::{IvpOptions, IvpSetup, integrate_rows};
use crate::lpcurve::continue_lp_curve;
use crate::mapcurve::{continue_map_lp_curve, continue_map_ns_curve, continue_map_pd_curve};
use crate::mapfix::MapAsRoot;
use crate::mapiter::IteratedMap;
use crate::model::{DdeModel, Evaluator, Lowered, ModelEval, build, build_allowing_t, build_dde};
use crate::panic::{clear_last_panic, install_hook, mark_worker, payload_message, take_last_panic};
use crate::rows::{NO_ROW_MEMORY, Rows, ThinRule};
use crate::switch::{pd_start, special_index, switch_bp, switch_pd};
use pc_ir::Interp;
use pc_ode::{Model, ModelInfo};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::JoinHandle;

/// What a run follows.
#[derive(Clone, Debug)]
pub enum RunKind {
    /// An equilibrium branch from `RunSpec::setup`.
    Ep,
    /// The LP curve through an LP point, in two parameters.
    LpCurve(CurveSetup),
    /// The Hopf curve through a Hopf point, in two parameters.
    HopfCurve(CurveSetup),
    /// A branch of periodic orbits in one parameter.
    Cycle(CycleStart),
    /// The LPC curve through an LPC point of a cycle branch, in two parameters.
    LpcCurve(CycleCurveStart),
    /// The PD curve through a PD point of a cycle branch, in two parameters.
    PdCurve(CycleCurveStart),
    /// The NS curve through an NS point of a cycle branch, in two parameters.
    NsCurve(CycleCurveStart),
    /// The HOM curve of orbits homoclinic to a saddle, in two parameters.
    HomCurve(HomStart),
    /// The equilibrium branch of a delay equation from `RunSpec::setup`, with the characteristic
    /// roots counted by `RootOptions` (SPEC 8s). The continuation runs once and the branch
    /// appears when it ends, so a poll sees no points before then.
    DdeEq(RootOptions),
    /// The Hopf curve of a delay equilibrium in the two parameters `free`, from the start
    /// `setup.u0` and `setup.params` with the frequency `omega`, and the additions of `extras`
    /// (SPEC 8s, slice 2). Like `DdeEq` it runs once and the branch appears when it ends.
    DdeHopf {
        free: [usize; 2],
        omega: f64,
        extras: HopfExtras,
    },
    /// The branch of periodic orbits of a delay equation that leaves the Hopf point
    /// `setup.u0`, `setup.params` (the value of `free` in `params` is the Hopf value) with the
    /// frequency `omega` and the first-guess amplitude `eps`, on a uniform mesh of `ntst`
    /// intervals with `ncol` collocation points each, and the multipliers of `floquet` when it
    /// is set (SPEC 8s, slice 4). It runs once and the branch appears when it ends, like
    /// `DdeEq`. Slice 5 adds the mesh adaptation `adapt`, the `BPC` label `bpc` and the switch
    /// at a `BPC` named by `RunSpec::switch_at`, followed in the direction `switch_direction`
    /// (+1 along the tangent of the other branch, -1 against it).
    DdeCycle {
        free: usize,
        omega: f64,
        eps: f64,
        ntst: usize,
        ncol: usize,
        floquet: Option<DdeFloquetOptions>,
        adapt: Option<DdeMeshAdapt>,
        bpc: bool,
        switch_direction: Option<i32>,
    },
    /// An initial value run over `tspan` from the state `setup.u0` with the parameters
    /// `setup.params`. The model may depend on t.
    Ivp {
        tspan: [f64; 2],
        opts: IvpOptions,
        /// Aux values appended to every row of `u`, 0 for none.
        n_aux: usize,
        /// The tolerance of the thinning rule of SPEC section 8af-2, `None` to keep every
        /// row. A thinned run shows no rows until it ends.
        thin: Option<f64>,
        /// The split rule of the thinning (SPEC 8af-2), from the problem key `thin_rule`. It
        /// matters only when `thin` is `Some`.
        thin_rule: ThinRule,
    },
    /// Iteration of a map from iterate `n[0]` to iterate `n[1]` (SPEC section 8u), from
    /// the state `setup.u0` with the parameters `setup.params`. The map may depend on t.
    Iter {
        n: [i64; 2],
        /// Aux values appended to every row of `u`, 0 for none.
        n_aux: usize,
    },
    /// The LP curve of fixed points of a map through an LP point, in two parameters (SPEC
    /// section 8w). It runs on the map itself, not on `MapAsRoot`.
    MapLpCurve(CurveSetup),
    /// The PD curve of fixed points of a map through a PD point, in two parameters.
    MapPdCurve(CurveSetup),
    /// The NS curve of fixed points of a map through an NS point, in two parameters.
    MapNsCurve(CurveSetup),
}

/// The model a run builds its evaluator from, on the worker thread.
#[derive(Clone, Debug)]
pub enum ModelSource {
    /// The expanded model and its info; the worker lowers it. It only reads them, so a
    /// caller that keeps them shares them through the `Arc`s.
    Tree {
        model: Arc<Model>,
        info: Arc<ModelInfo>,
    },
    /// A lowered model; the worker clones it. `interp` is the interpreter of the same text
    /// (see [`Lowered::build`]), which only `Evaluator::Fallback` needs; the worker's
    /// evaluator shares it.
    Lowered {
        lowered: Arc<Lowered>,
        interp: Option<Arc<Interp>>,
    },
}

impl ModelSource {
    pub fn kind(&self) -> pc_ode::ModelKind {
        match self {
            ModelSource::Tree { info, .. } => info.kind,
            ModelSource::Lowered { lowered, .. } => lowered.kind(),
        }
    }

    /// [`build`] (`require_autonomous`) or [`build_allowing_t`].
    fn build(
        &self,
        which: Evaluator,
        require_autonomous: bool,
    ) -> Result<Box<dyn ModelEval>, EngineError> {
        match self {
            ModelSource::Tree { model, info } if require_autonomous => build(model, info, which),
            ModelSource::Tree { model, info } => build_allowing_t(model, info, which),
            ModelSource::Lowered { lowered, interp } => {
                lowered.build(interp.as_ref(), which, require_autonomous)
            }
        }
    }

    /// [`build_dde`].
    fn build_dde(&self, which: Evaluator) -> Result<DdeModel, EngineError> {
        match self {
            ModelSource::Tree { model, info } => build_dde(model, info, which),
            ModelSource::Lowered { lowered, interp } => lowered.build_dde(interp.as_ref(), which),
        }
    }
}

/// What to run. The worker builds the evaluator from `source` on its own thread.
#[derive(Clone, Debug)]
pub struct RunSpec {
    pub source: ModelSource,
    pub evaluator: Evaluator,
    pub kind: RunKind,
    /// Start of an `Ep` run. A curve run ignores it.
    pub setup: EpSetup,
    pub opts: Options,
    /// Name of a special point of the first branch, for example `"BP1"`. When set, the
    /// run switches there and follows the second branch. Only an `Ep` run and a delay cycle
    /// run (at a `BPC`) can switch.
    pub switch_at: Option<String>,
    /// The k of a run on the k-th iterate `F^k` of a map (SPEC section 8y): an `Ep` run or a
    /// map curve run. Every other run takes only 1, the default.
    pub iterate: usize,
    /// Starts an `Ep` run of a map at the PD point `setup` of `F^{iterate/2}` and follows
    /// the branch of period-`iterate` points from there (`"start":"pd"`, SPEC section 8y).
    /// Needs an even `iterate`. Default false.
    pub pd_start: bool,
    /// Test hook: wraps the evaluator in one that panics in `eval` after this many
    /// successful calls.
    #[cfg(test)]
    pub(crate) panic_after: Option<usize>,
}

impl RunSpec {
    /// A spec without a switch. `model` and `info` are a `Model` and a `ModelInfo`, or `Arc`s
    /// of them to share.
    pub fn new(
        model: impl Into<Arc<Model>>,
        info: impl Into<Arc<ModelInfo>>,
        evaluator: Evaluator,
        setup: EpSetup,
        opts: Options,
    ) -> RunSpec {
        let source = ModelSource::Tree {
            model: model.into(),
            info: info.into(),
        };
        RunSpec::from_source(source, evaluator, setup, opts)
    }

    /// [`RunSpec::new`] for any [`ModelSource`].
    pub fn from_source(
        source: ModelSource,
        evaluator: Evaluator,
        setup: EpSetup,
        opts: Options,
    ) -> RunSpec {
        RunSpec {
            source,
            evaluator,
            kind: RunKind::Ep,
            setup,
            opts,
            switch_at: None,
            iterate: 1,
            pd_start: false,
            #[cfg(test)]
            panic_after: None,
        }
    }

    /// A spec for a run that starts from `kind` alone, which is any kind but `Ep`.
    /// With `Ep` the run fails with `BadProblem` because there is no equilibrium start.
    pub fn curve(
        model: impl Into<Arc<Model>>,
        info: impl Into<Arc<ModelInfo>>,
        evaluator: Evaluator,
        kind: RunKind,
        opts: Options,
    ) -> RunSpec {
        let source = ModelSource::Tree {
            model: model.into(),
            info: info.into(),
        };
        RunSpec::curve_from_source(source, evaluator, kind, opts)
    }

    /// [`RunSpec::curve`] for any [`ModelSource`].
    pub fn curve_from_source(
        source: ModelSource,
        evaluator: Evaluator,
        kind: RunKind,
        opts: Options,
    ) -> RunSpec {
        let mut spec = RunSpec::from_source(
            source,
            evaluator,
            EpSetup::new(0, Vec::new(), Vec::new()),
            opts,
        );
        spec.kind = kind;
        spec
    }
}

/// Where a run stands.
#[derive(Clone, Debug, PartialEq)]
pub enum RunState {
    Running,
    Done,
    Failed(EngineError),
    Cancelled,
    Panicked { message: String, location: String },
}

/// A snapshot of a run.
#[derive(Clone, Debug, PartialEq)]
pub struct Status {
    pub state: RunState,
    /// Points so far, per branch.
    pub points: Vec<usize>,
    /// Special points so far, per branch.
    pub specials: Vec<usize>,
}

struct Inner {
    branches: Vec<Branch>,
    state: RunState,
    /// The k of `F^k` of each branch of a map `Ep` or map curve run, by branch index;
    /// `None` (or missing) for every other branch.
    iterates: Vec<Option<usize>>,
    /// The flat rows of each IVP or ITER branch, by branch index (SPEC section 8af-1); `None`
    /// (or missing) for a branch that keeps its points in `branches`.
    rows: Vec<Option<Rows>>,
    /// The thinned rows of a finished thinned IVP branch (SPEC section 8af-2), by branch index.
    /// The worker moves them into `rows` under the hold of the lock that sets the end state, so
    /// no poll sees them while the state is still `Running`.
    pending: Vec<(usize, Rows)>,
}

struct Shared {
    inner: Mutex<Inner>,
    cancel: AtomicBool,
}

impl Shared {
    fn lock(&self) -> MutexGuard<'_, Inner> {
        // A poisoned lock only means a panic elsewhere; the data is still consistent
        // because every update is a single push or assignment.
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// What [`Run::read_points`] found for a branch.
#[derive(Debug)]
pub enum BranchRead {
    /// A flat branch (an IVP or ITER run) with rows of this many values; read it with
    /// [`Run::copy_rows`].
    Rows(usize),
    /// The points of any other branch, as [`Run::points`] returns them.
    Points(Vec<Point>),
}

/// A running or finished continuation.
pub struct Run {
    shared: Arc<Shared>,
    handle: Option<JoinHandle<()>>,
}

fn placeholder() -> Branch {
    Branch {
        points: Vec::new(),
        specials: Vec::new(),
        stop: StopReason::MaxSteps,
        warnings: Vec::new(),
    }
}

#[cfg(test)]
struct PanicEval {
    inner: Box<dyn crate::model::ModelEval>,
    left: usize,
}

#[cfg(test)]
impl crate::model::ModelEval for PanicEval {
    fn n(&self) -> usize {
        self.inner.n()
    }
    fn n_p(&self) -> usize {
        self.inner.n_p()
    }
    fn eval(
        &mut self,
        kind: &pc_ir::EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        if self.left == 0 {
            panic!("{}", String::from("eval blew up on purpose"));
        }
        self.left -= 1;
        self.inner.eval(kind, x, p, v, out)
    }
}

/// Stores the finished `branch` as branch `idx` in place of the points that were streamed, and
/// returns why it stopped. The branch moves in, and the streamed points are freed after the lock
/// is released, so a poll never waits for the free.
fn store_branch(shared: &Shared, idx: usize, branch: Branch) -> StopReason {
    let stop = branch.stop.clone();
    let streamed = std::mem::replace(&mut shared.lock().branches[idx], branch);
    drop(streamed);
    stop
}

/// Follows one branch and returns it. A branch that ends with an error stays in the run state
/// as streamed, with the error as its stop; the caller stores a finished one with
/// [`store_branch`].
fn follow(
    shared: &Shared,
    model: &mut dyn crate::model::ModelEval,
    kind: &RunKind,
    setup: &EpSetup,
    opts: &Options,
    idx: usize,
) -> Result<Branch, EngineError> {
    shared.lock().branches.push(placeholder());
    // Set once the streamed list cannot grow. The list stays the points from the start.
    let mut full = false;
    let on_point = &mut |p: &Point| {
        if full {
            return;
        }
        // Copy before the guard exists, so the lock covers only the push.
        let streamed = p.without_tangent();
        let mut g = shared.lock();
        let points = &mut g.branches[idx].points;
        match points.try_reserve(1) {
            Ok(()) => points.push(streamed),
            Err(_) => full = true,
        }
    };
    let b = match kind {
        RunKind::Ep => continue_ep(model, setup, opts, &shared.cancel, on_point),
        RunKind::LpCurve(cs) => continue_lp_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::HopfCurve(cs) => continue_hopf_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::Cycle(start) => continue_cycle(model, start, opts, &shared.cancel, on_point),
        RunKind::LpcCurve(cs) => continue_lpc_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::PdCurve(cs) => continue_pd_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::NsCurve(cs) => continue_ns_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::HomCurve(hs) => continue_hom_curve(model, hs, opts, &shared.cancel, on_point),
        // `body` sends a delay run to `body_dde` before it builds an ODE model.
        RunKind::DdeEq(_) | RunKind::DdeHopf { .. } | RunKind::DdeCycle { .. } => Err(
            EngineError::BadProblem("a delay run has no ODE model to follow".into()),
        ),
        RunKind::Ivp {
            tspan,
            opts,
            n_aux,
            thin,
            thin_rule,
        } => {
            let ivp = IvpSetup {
                x0: setup.u0.clone(),
                params: setup.params.clone(),
                t0: tspan[0],
                t1: tspan[1],
                n_aux: *n_aux,
            };
            let stride = 1 + model.n() + n_aux;
            match thin {
                None => {
                    let on_row = &mut flat_rows(shared, idx, stride);
                    integrate_rows(model, &ivp, opts, &shared.cancel, on_row).map(flat_branch)
                }
                Some(tol) => {
                    thinned_ivp(shared, idx, model, &ivp, opts, stride, (*tol, *thin_rule))
                }
            }
        }
        RunKind::Iter { n, n_aux } => {
            let it = IterSetup {
                x0: setup.u0.clone(),
                params: setup.params.clone(),
                n0: n[0],
                n1: n[1],
                n_aux: *n_aux,
            };
            let on_row = &mut flat_rows(shared, idx, 1 + model.n() + n_aux);
            iterate_rows(model, &it, &shared.cancel, on_row).map(flat_branch)
        }
        RunKind::MapLpCurve(cs) => continue_map_lp_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::MapPdCurve(cs) => continue_map_pd_curve(model, cs, opts, &shared.cancel, on_point),
        RunKind::MapNsCurve(cs) => continue_map_ns_curve(model, cs, opts, &shared.cancel, on_point),
    };
    // Keep the streamed points of a branch that failed and say that it did not finish.
    if let Err(e) = &b {
        shared.lock().branches[idx].stop = match e {
            EngineError::Cancelled => StopReason::Cancelled,
            other => StopReason::Error(other.clone()),
        };
    }
    b
}

/// Makes branch `idx` a flat branch with rows of `stride` values and returns the callback
/// that appends one row to it. Each row goes in under one hold of the lock, so a poll sees
/// whole rows only.
fn flat_rows(
    shared: &Shared,
    idx: usize,
    stride: usize,
) -> impl FnMut(f64, &[f64], &[f64], f64) -> bool + '_ {
    {
        let mut g = shared.lock();
        if g.rows.len() <= idx {
            g.rows.resize_with(idx + 1, || None);
        }
        g.rows[idx] = Some(Rows::new(stride));
    }
    move |alpha, x, aux, _h| {
        shared.lock().rows[idx]
            .as_mut()
            .is_none_or(|r| r.push(alpha, x, aux))
    }
}

/// An IVP run with the `thin` key (SPEC section 8af-2). The rows go into a store of the
/// worker, so the shared slot stays empty and a poll or a copy sees no rows while the run
/// goes on. On every end the worker returns from (End, MaxSteps, StepTooSmall, an error and
/// a cancel) it thins the rows and leaves them in `Inner::pending`; `worker` moves them into
/// the shared slot under the hold of the lock that sets the end state, so a poll sees the
/// thinned rows only with that state. A panicked run shows no rows.
fn thinned_ivp(
    shared: &Shared,
    idx: usize,
    model: &mut dyn crate::model::ModelEval,
    ivp: &IvpSetup,
    opts: &IvpOptions,
    stride: usize,
    (tol, rule): (f64, ThinRule),
) -> Result<Branch, EngineError> {
    {
        let mut g = shared.lock();
        if g.rows.len() <= idx {
            g.rows.resize_with(idx + 1, || None);
        }
        g.rows[idx] = Some(Rows::new(stride));
    }
    let mut rows = Rows::new(stride);
    let on_row = &mut |alpha: f64, x: &[f64], aux: &[f64], _h: f64| rows.push(alpha, x, aux);
    let b = integrate_rows(model, ivp, opts, &shared.cancel, on_row).map(flat_branch);
    // The state turns Cancelled while the body runs only when the run is being dropped.
    // Nothing can read its rows then, so they are not thinned.
    if shared.lock().state != RunState::Cancelled {
        rows.thin_cancel(tol, rule, &shared.cancel);
        shared.lock().pending.push((idx, rows));
    }
    b
}

/// The branch a flat run returns: no points, since its rows stay in `Inner::rows`. A run
/// that filled the memory says so in a warning, which reaches the caller of the C interface.
fn flat_branch(stop: StopReason) -> Branch {
    let warnings = match &stop {
        StopReason::Error(EngineError::BadProblem(m)) if m == NO_ROW_MEMORY => vec![m.clone()],
        _ => Vec::new(),
    };
    Branch {
        stop,
        warnings,
        ..placeholder()
    }
}

/// [`follow`] on the model a run of a map needs: `F^k - x` for an `Ep` run, `F^k` for a
/// curve of fixed points (SPEC section 8y), and the model itself for every other run. Records
/// `k` as the iterate of branch `idx` for the first two.
#[allow(clippy::too_many_arguments)]
fn follow_at(
    shared: &Shared,
    model: &mut dyn crate::model::ModelEval,
    map: bool,
    k: usize,
    kind: &RunKind,
    setup: &EpSetup,
    opts: &Options,
    idx: usize,
) -> Result<Branch, EngineError> {
    let ep = matches!(kind, RunKind::Ep);
    let curve = matches!(
        kind,
        RunKind::MapLpCurve(_) | RunKind::MapPdCurve(_) | RunKind::MapNsCurve(_)
    );
    if !map || !(ep || curve) {
        return follow(shared, model, kind, setup, opts, idx);
    }
    {
        let mut g = shared.lock();
        if g.iterates.len() <= idx {
            g.iterates.resize(idx + 1, None);
        }
        g.iterates[idx] = Some(k);
    }
    let mut it = IteratedMap::new(model, k);
    if ep {
        follow(shared, &mut MapAsRoot::new(&mut it), kind, setup, opts, idx)
    } else {
        follow(shared, &mut it, kind, setup, opts, idx)
    }
}

fn body(shared: &Shared, spec: RunSpec) -> RunState {
    if spec.switch_at.is_some() && !matches!(spec.kind, RunKind::Ep | RunKind::DdeCycle { .. }) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "only an equilibrium run can switch branches".into(),
            )),
        );
    }
    // A fixed point problem of a map runs on `G = F - x` (SPEC section 8v) and the curves of
    // fixed points on `F` itself (SPEC section 8w); every other problem would read `F` as a
    // vector field.
    let map = spec.source.kind() == pc_ode::ModelKind::Map;
    let map_curve = matches!(
        spec.kind,
        RunKind::MapLpCurve(_) | RunKind::MapPdCurve(_) | RunKind::MapNsCurve(_)
    );
    if map && !(map_curve || matches!(spec.kind, RunKind::Ep | RunKind::Iter { .. })) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "a map runs only an equilibrium run, an iteration or a curve of fixed points"
                    .into(),
            )),
        );
    }
    if !map && map_curve {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "a curve of fixed points of a map needs a map".into(),
            )),
        );
    }
    let k = spec.iterate;
    if !(1..=1_000_000).contains(&k) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "iterate: expected a whole number from 1 to 1000000".into(),
            )),
        );
    }
    if k > 1 && !map {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "iterate: only a map takes this key".into(),
            )),
        );
    }
    if k > 1 && !(map_curve || matches!(spec.kind, RunKind::Ep)) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "iterate: only an EP, LP, PD or NS run of a map takes this key".into(),
            )),
        );
    }
    if spec.pd_start && !(map && matches!(spec.kind, RunKind::Ep)) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "start: only an EP run of a map takes this key".into(),
            )),
        );
    }
    if spec.pd_start && !k.is_multiple_of(2) {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "start: a start at a PD point needs an even iterate, twice the iterate of the PD point"
                    .into(),
            )),
        );
    }
    match spec.kind {
        RunKind::DdeEq(roots) => return body_dde(shared, spec, roots),
        RunKind::DdeHopf {
            free,
            omega,
            extras,
        } => return body_dde_hopf(shared, spec, free, omega, extras),
        RunKind::DdeCycle { .. } => return body_dde_cycle(shared, spec),
        _ => {}
    }
    // Only an initial value run and an iteration may depend on t.
    let allow_t = matches!(spec.kind, RunKind::Ivp { .. } | RunKind::Iter { .. });
    let built = spec.source.build(spec.evaluator, !allow_t);
    let model = match built {
        Ok(m) => m,
        Err(e) => return finish(shared, Err(e)),
    };
    #[cfg(test)]
    let model: Box<dyn crate::model::ModelEval> = match spec.panic_after {
        Some(left) => Box::new(PanicEval { inner: model, left }),
        None => model,
    };
    let mut model = model;
    let model: &mut dyn crate::model::ModelEval = model.as_mut();
    let setup = if spec.pd_start {
        match pd_start(&mut IteratedMap::new(model, k / 2), &spec.setup, k / 2) {
            Ok(s) => s,
            Err(e) => return finish(shared, Err(e)),
        }
    } else {
        spec.setup.clone()
    };
    let first = match follow_at(shared, model, map, k, &spec.kind, &setup, &spec.opts, 0) {
        Ok(b) => b,
        Err(e) => return finish(shared, Err(e)),
    };
    let Some(name) = &spec.switch_at else {
        let stop = store_branch(shared, 0, first);
        return finish_stop(shared, Ok(&stop));
    };
    if shared.cancel.load(Ordering::Relaxed) || first.stop == StopReason::Cancelled {
        let stop = store_branch(shared, 0, first);
        return finish_stop(shared, Ok(&stop));
    }
    // Only a run that switches keeps a copy: it needs the branch to find the special point.
    store_branch(shared, 0, first.clone());
    let Some(j) = special_index(&first, name) else {
        return finish(
            shared,
            Err(EngineError::BadProblem(format!(
                "no special point {name} to switch at: the first branch ended without it; \
                 give wider bounds or more steps, or a start from which the direction reaches \
                 it (a run without switch shows the labels)"
            ))),
        );
    };
    // A PD of a map leaves for the branch of period-2k points (SPEC section 8y); every other
    // switch is a BP switch on the model of branch 0.
    let pd = map && first.specials[j].label == "PD";
    let switched = if pd {
        switch_pd(&mut IteratedMap::new(model, k), &setup, &first, j)
    } else if map {
        switch_bp(
            &mut MapAsRoot::new(&mut IteratedMap::new(model, k)),
            &setup,
            &first,
            j,
            &spec.opts,
        )
    } else {
        switch_bp(model, &setup, &first, j, &spec.opts)
    };
    let next = match switched {
        Ok(s) => s,
        Err(e) => return finish(shared, Err(e)),
    };
    let k1 = if pd { 2 * k } else { k };
    match follow_at(shared, model, map, k1, &RunKind::Ep, &next, &spec.opts, 1) {
        Ok(b) => {
            let stop = store_branch(shared, 1, b);
            finish_stop(shared, Ok(&stop))
        }
        Err(e) => finish(shared, Err(e)),
    }
}

/// Follows the equilibrium branch of a delay equation (SPEC 8s). The engine returns the branch in
/// one piece, so branch 0 stays empty until the end and a cancelled run keeps no points.
fn body_dde(shared: &Shared, spec: RunSpec, roots: RootOptions) -> RunState {
    let mut model = match spec.source.build_dde(spec.evaluator) {
        Ok(m) => m,
        Err(e) => return finish(shared, Err(e)),
    };
    shared.lock().branches.push(placeholder());
    match dde_continue_equilibrium(&mut model, &spec.setup, &roots, &spec.opts, &shared.cancel) {
        Ok(b) => {
            let stop = store_branch(shared, 0, dde_branch(b));
            finish_stop(shared, Ok(&stop))
        }
        Err(e) => {
            shared.lock().branches[0].stop = match &e {
                EngineError::Cancelled => StopReason::Cancelled,
                other => StopReason::Error(other.clone()),
            };
            finish(shared, Err(e))
        }
    }
}

/// Follows the periodic orbits that leave a Hopf point of a delay equation (SPEC 8s, slices 4
/// and 5): the `floquet` check, the Hopf corrector, then the continuation, as `pc-cli dde-cycle
/// branch` does, with the `BPC` label and the mesh adaptation when the run asks for them. Like
/// `body_dde_hopf` it stores the branch when the engine returns it. A flag set at the call keeps
/// no points. A flag set during the continuation keeps the points the engine found, with stop
/// `Cancelled`.
///
/// With `switch_at` the run is five steps (SPEC 8s, slice 5). It checks the keys, corrects the
/// Hopf start and follows the first branch with `BPC` labels (it stores branch 0 at once), then
/// finds the named `BPC`, switches there and follows the other branch into branch 1. A failure
/// after step 2 keeps branch 0 and ends the run in `Failed`.
fn body_dde_cycle(shared: &Shared, spec: RunSpec) -> RunState {
    let RunKind::DdeCycle {
        free,
        omega,
        eps,
        ntst,
        ncol,
        ref floquet,
        ref adapt,
        bpc,
        switch_direction,
    } = spec.kind
    else {
        return finish(
            shared,
            Err(EngineError::BadProblem("not a delay cycle run".into())),
        );
    };
    let (floquet, adapt) = (floquet.clone(), *adapt);
    let switching = spec.switch_at.is_some();
    if switching && adapt.is_some() {
        return finish(
            shared,
            Err(EngineError::BadProblem(
                "a switch cannot be combined with mesh adaptation".into(),
            )),
        );
    }
    let mut model = match spec.source.build_dde(spec.evaluator) {
        Ok(m) => m,
        Err(e) => return finish(shared, Err(e)),
    };
    shared.lock().branches.push(placeholder());
    let mut setup = DdeCycleSetup {
        params: spec.setup.params.clone(),
        free,
        ntst,
        ncol,
    };
    let run = (|| {
        if let Some(f) = floquet.as_ref() {
            dde_check_cycle_floquet(&model, &setup, f)?;
        }
        let hopf = DdeHopfCycle {
            x: spec.setup.u0.clone(),
            omega,
            eps,
        };
        let c = dde_hopf_cycle(&mut model, &setup, &hopf, &spec.opts, &shared.cancel)?;
        setup.params[free] = c.alpha;
        let start = DdeCycleStart {
            profile: c.profile,
            period: c.period,
        };
        let (m, s, o, fl, cancel) = (
            &mut model,
            &setup,
            &spec.opts,
            floquet.as_ref(),
            &shared.cancel,
        );
        let (adapt, bpc) = (adapt.as_ref(), bpc || switching);
        dde_continue_cycle_from_hopf(m, s, &start, o, fl, adapt, bpc, cancel)
    })();
    let first = match run {
        Ok(b) => {
            let branch = dde_cycle_branch(&b);
            if !switching {
                let stop = store_branch(shared, 0, branch);
                return finish_stop(shared, Ok(&stop));
            }
            // A run that switches keeps a copy to find the special point.
            store_branch(shared, 0, branch.clone());
            (b, branch)
        }
        Err(e) => {
            shared.lock().branches[0].stop = match &e {
                EngineError::Cancelled => StopReason::Cancelled,
                other => StopReason::Error(other.clone()),
            };
            return finish(shared, Err(e));
        }
    };
    let (first_cycle, first_branch) = first;
    if shared.cancel.load(Ordering::Relaxed) || first_branch.stop == StopReason::Cancelled {
        return finish(shared, Ok(&first_branch));
    }
    let (Some(name), Some(direction)) = (spec.switch_at.as_deref(), switch_direction) else {
        return finish(
            shared,
            Err(EngineError::BadProblem("a switch needs a direction".into())),
        );
    };
    let Some(k) = special_index(&first_branch, name) else {
        return finish(
            shared,
            Err(EngineError::BadProblem(format!(
                "no special point {name} to switch at: the first branch ended without it; \
                 give wider bounds or more steps, or a start from which the direction reaches \
                 it (a run without switch shows the labels)"
            ))),
        );
    };
    let sw = match dde_switch_cycle_bpc(&mut model, &setup, &first_cycle, k) {
        Ok(sw) => sw,
        Err(e) => return finish(shared, Err(e)),
    };
    if shared.cancel.load(Ordering::Relaxed) {
        return finish(shared, Ok(&first_branch));
    }
    shared.lock().branches.push(placeholder());
    let mut opts = spec.opts.clone();
    opts.direction = f64::from(direction);
    match dde_continue_cycle_switch(
        &mut model,
        &setup,
        &sw,
        &opts,
        floquet.as_ref(),
        bpc,
        &shared.cancel,
    ) {
        Ok(b) => {
            let stop = store_branch(shared, 1, dde_cycle_branch(&b));
            finish_stop(shared, Ok(&stop))
        }
        Err(e) => {
            shared.lock().branches[1].stop = match &e {
                EngineError::Cancelled => StopReason::Cancelled,
                other => StopReason::Error(other.clone()),
            };
            finish(shared, Err(e))
        }
    }
}

/// A delay cycle branch as a [`Branch`]. `u` is the profile followed by the period, `alpha` the
/// free parameter and `eigenvalues` the leading multipliers by modulus (empty without
/// `floquet`). `tests[0]` is the trivial multiplier error, NaN without `floquet`, and there is
/// no tangent or codim-2 value. `mesh` is the adapted mesh of the point and is empty on a run
/// without adaptation (the mesh is then uniform). A special has the point of the engine and no
/// extras.
fn dde_cycle_branch(b: &DdeCycleBranch) -> Branch {
    use crate::dde::DdeCyclePoint;
    let point = |p: &DdeCyclePoint| {
        // The exact size: a push on a full copy takes twice the memory, which a run that
        // stopped for memory does not have.
        let mut u = Vec::with_capacity(p.profile.len() + 1);
        u.extend_from_slice(&p.profile);
        u.push(p.period);
        Point {
            u,
            alpha: p.alpha,
            tangent: Vec::new(),
            eigenvalues: p.multipliers.clone(),
            tests: [p.trivial_error, f64::NAN, f64::NAN],
            codim2: Vec::new(),
            h: p.h,
            newton_iters: p.newton_iters,
            mesh: p.mesh.clone(),
        }
    };
    Branch {
        points: b.points.iter().map(point).collect(),
        specials: b
            .specials
            .iter()
            .map(|s| SpecialPoint {
                label: s.label.clone(),
                index: s.index,
                point: point(&s.point),
                extras: Extras {
                    refined: false,
                    ..Extras::default()
                },
            })
            .collect(),
        stop: b.stop.clone(),
        warnings: b.warnings.clone(),
    }
}

/// Follows the Hopf curve of a delay equilibrium (SPEC 8s, slice 2). Like `body_dde` it stores
/// the branch when the engine returns it. A flag set at the call keeps no points. A flag set
/// during the run keeps the points the engine found, with stop `Cancelled`.
fn body_dde_hopf(
    shared: &Shared,
    spec: RunSpec,
    free: [usize; 2],
    omega: f64,
    extras: HopfExtras,
) -> RunState {
    let mut model = match spec.source.build_dde(spec.evaluator) {
        Ok(m) => m,
        Err(e) => return finish(shared, Err(e)),
    };
    shared.lock().branches.push(placeholder());
    let setup = HopfSetup {
        free,
        params: spec.setup.params.clone(),
        x0: spec.setup.u0.clone(),
        omega,
    };
    match dde_continue_hopf_with(&mut model, &setup, &spec.opts, &shared.cancel, &extras) {
        Ok(b) => {
            let stop = store_branch(shared, 0, dde_hopf_branch(b));
            finish_stop(shared, Ok(&stop))
        }
        Err(e) => {
            shared.lock().branches[0].stop = match &e {
                EngineError::Cancelled => StopReason::Cancelled,
                other => StopReason::Error(other.clone()),
            };
            finish(shared, Err(e))
        }
    }
}

/// A delay Hopf curve as a [`Branch`]. `u` is `[x, alpha1, kappa]`, `alpha` is the second free
/// parameter and `codim2` is `[l1, hh]`, NaN where the engine has `None`. A special has the row
/// of its point with both NaN. There is no tangent, eigenvalue, mesh, step length or iteration
/// count. `omega2` of an `HH` special goes in `extras.values`, followed by its coefficients
/// (SPEC 8s, slice 3) for a `ZH` or `HH` special of a run with that option.
fn dde_hopf_branch(b: DdeHopfBranch) -> Branch {
    let point = |alpha: [f64; 2], x: &[f64], kappa: f64, l1: f64, hh: f64| {
        let mut u = Vec::with_capacity(x.len() + 2);
        u.extend_from_slice(x);
        u.push(alpha[0]);
        u.push(kappa);
        Point {
            u,
            alpha: alpha[1],
            tangent: Vec::new(),
            eigenvalues: Vec::new(),
            tests: [f64::NAN; 3],
            codim2: vec![l1, hh],
            h: 0.0,
            newton_iters: 0,
            mesh: Vec::new(),
        }
    };
    Branch {
        points: b
            .points
            .into_iter()
            .map(|p| {
                point(
                    p.alpha,
                    &p.x,
                    p.kappa,
                    p.l1.unwrap_or(f64::NAN),
                    p.hh.unwrap_or(f64::NAN),
                )
            })
            .collect(),
        specials: b
            .specials
            .iter()
            .map(|s| {
                let mut extras = Extras {
                    omega: (s.kappa > 0.0).then(|| s.kappa.sqrt()),
                    refined: false,
                    ..Extras::default()
                };
                if s.label == "GH" {
                    extras.coefficient = s.l2;
                    extras.normalization = Some(DDE_GH_NORMALIZATION.to_string());
                }
                if let Some(w2) = s.omega2 {
                    extras.values.push(("omega2".to_string(), w2));
                }
                extras
                    .values
                    .extend(s.coefficients.iter().map(|(n, v)| (n.to_string(), *v)));
                SpecialPoint {
                    label: s.label.to_string(),
                    index: s.index,
                    point: point(s.alpha, &s.x, s.kappa, f64::NAN, f64::NAN),
                    extras,
                }
            })
            .collect(),
        stop: b.stop,
        warnings: b.warnings,
    }
}

/// The normalization of the second Lyapunov coefficient of a delay Hopf curve (SPEC 8g-2).
pub const DDE_GH_NORMALIZATION: &str = "|q|=1, p Delta'(i omega) q=1";

/// A delay equilibrium branch as a [`Branch`]. The root count of a point goes in `tests[0]` as
/// a float, with the other two tests NaN, and there is no tangent, eigenvalue, step length or
/// iteration count. A special point carries both counts in `extras.values`.
fn dde_branch(b: DdeBranch) -> Branch {
    let point = |alpha: f64, x: Vec<f64>, count: usize| Point {
        u: x,
        alpha,
        tangent: Vec::new(),
        eigenvalues: Vec::new(),
        tests: [count as f64, f64::NAN, f64::NAN],
        codim2: Vec::new(),
        h: 0.0,
        newton_iters: 0,
        mesh: Vec::new(),
    };
    Branch {
        points: b
            .points
            .into_iter()
            .map(|p| point(p.alpha, p.x, p.unstable))
            .collect(),
        specials: b
            .specials
            .into_iter()
            .map(|s| SpecialPoint {
                label: s.label.to_string(),
                index: s.between[1],
                point: point(s.alpha, s.x, s.unstable_after),
                extras: Extras {
                    omega: s.omega,
                    values: vec![
                        ("unstable_before".to_string(), s.unstable_before as f64),
                        ("unstable_after".to_string(), s.unstable_after as f64),
                    ],
                    refined: false,
                    ..Extras::default()
                },
            })
            .collect(),
        stop: b.stop,
        warnings: b.warnings,
    }
}

/// Final state from the result of the last branch (R15c).
fn finish(shared: &Shared, r: Result<&Branch, EngineError>) -> RunState {
    finish_stop(shared, r.map(|b| &b.stop))
}

/// [`finish`] for a branch that is already stored: only its stop reason matters.
///
/// A stop on a recursion cap hit ends the run `Failed` with that error (SPEC 8af-5, Errors), so
/// the caller sees an error and not a normal end. So does a stop on a model error, which is a
/// model that cannot be evaluated (a failed JIT compile, a call helper that failed), not a
/// numeric event. The points and the stop reason stay on the branch. Every other
/// `StopReason::Error` still ends `Done`: a NaN in `simulate` or an iterate, a Newton failure or
/// a bad problem is a stop reason with a warning.
fn finish_stop(shared: &Shared, r: Result<&StopReason, EngineError>) -> RunState {
    let cancelled = shared.cancel.load(Ordering::Relaxed);
    match r {
        _ if cancelled => RunState::Cancelled,
        Ok(stop) if *stop == StopReason::Cancelled => RunState::Cancelled,
        Ok(StopReason::Error(e)) if e.is_call_limit() || matches!(e, EngineError::Model(_)) => {
            RunState::Failed(e.clone())
        }
        Ok(_) => RunState::Done,
        Err(EngineError::Cancelled) => RunState::Cancelled,
        Err(e) => RunState::Failed(e),
    }
}

fn worker(shared: Arc<Shared>, run_body: impl FnOnce(&Shared) -> RunState) {
    mark_worker();
    clear_last_panic();
    // The evaluators of recursive functions read the cancel flag inside one evaluation.
    let body =
        AssertUnwindSafe(|| pc_ir::machine::with_cancel(&shared.cancel, || run_body(&shared)));
    let state = match catch_unwind(body) {
        Ok(s) => s,
        Err(payload) => {
            let (message, location) = take_last_panic()
                .unwrap_or_else(|| (payload_message(payload.as_ref()), "unknown".to_string()));
            RunState::Panicked { message, location }
        }
    };
    let mut g = shared.lock();
    let pending = std::mem::take(&mut g.pending);
    // A panicked run reports zero rows (SPEC 8af-2), so its thinned rows are dropped.
    if !matches!(state, RunState::Panicked { .. }) {
        for (idx, rows) in pending {
            g.rows[idx] = Some(rows);
        }
    }
    g.state = state;
}

impl Run {
    /// Installs the panic hook on first use. That replaces the process-wide hook and chains
    /// to the previous one for every thread that is not an engine worker.
    ///
    /// Spawns the worker thread (named "pc-engine-run", 8 MiB stack) and returns at once.
    /// If the thread cannot be spawned the run is `Failed` from the start.
    pub fn start(spec: RunSpec) -> Run {
        Run::spawn(move |shared| body(shared, spec))
    }

    /// Starts a run whose body panics at once, through the same worker wrapper as
    /// `start`. For the FFI panic tests only.
    #[doc(hidden)]
    pub fn start_panicking() -> Run {
        Run::spawn(|_| panic!("start_panicking"))
    }

    fn spawn(run_body: impl FnOnce(&Shared) -> RunState + Send + 'static) -> Run {
        install_hook();
        let shared = Arc::new(Shared {
            inner: Mutex::new(Inner {
                branches: Vec::new(),
                state: RunState::Running,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        });
        let s2 = Arc::clone(&shared);
        let spawned = std::thread::Builder::new()
            .name("pc-engine-run".into())
            .stack_size(8 << 20)
            .spawn(move || worker(s2, run_body));
        let handle = match spawned {
            Ok(h) => Some(h),
            Err(e) => {
                shared.lock().state =
                    RunState::Failed(EngineError::BadProblem(format!("cannot spawn worker: {e}")));
                None
            }
        };
        Run { shared, handle }
    }

    /// Why the worker thread could not be started, for the caller of [`Run::start`] to
    /// report as its own failure; `None` when it runs. Ask before [`Run::wait`].
    pub fn spawn_error(&self) -> Option<String> {
        match &self.shared.lock().state {
            RunState::Failed(EngineError::BadProblem(why)) if self.handle.is_none() => {
                Some(why.clone())
            }
            _ => None,
        }
    }

    /// A snapshot of the run. Does not block on the worker.
    pub fn poll(&self) -> Status {
        // Read the finished flag first: the worker sets the state before it ends, so a
        // finished worker with a state of Running never wrote one.
        let ended = self.handle.as_ref().is_some_and(|h| h.is_finished());
        let g = self.shared.lock();
        let state = if ended && g.state == RunState::Running {
            RunState::Panicked {
                message: "worker ended without a state".into(),
                location: "unknown".into(),
            }
        } else {
            g.state.clone()
        };
        let count = |(i, b): (usize, &Branch)| match g.rows.get(i) {
            Some(Some(r)) => r.len(),
            _ => b.points.len(),
        };
        Status {
            state,
            points: g.branches.iter().enumerate().map(count).collect(),
            specials: g.branches.iter().map(|b| b.specials.len()).collect(),
        }
    }

    /// Up to `count` points of `branch` from index `start`; empty when out of range.
    ///
    /// While a branch runs, and after a branch that failed, the points have an empty
    /// `tangent`; a branch that finished keeps it.
    ///
    /// # Panics
    ///
    /// On a flat branch (an IVP or ITER run), which keeps rows, not points: read it with
    /// [`Run::copy_rows`]. [`Run::row_stride`] tells the two kinds apart.
    pub fn points(&self, branch: usize, start: usize, count: usize) -> Vec<Point> {
        let g = self.shared.lock();
        if matches!(g.rows.get(branch), Some(Some(_))) {
            drop(g);
            panic!("branch {branch} holds flat rows; read it with copy_rows");
        }
        match g.branches.get(branch) {
            Some(b) => b.points.iter().skip(start).take(count).cloned().collect(),
            None => Vec::new(),
        }
    }

    /// [`Run::points`] or [`Run::row_stride`] for `branch`, decided under one hold of the lock.
    ///
    /// The worker adds a branch as a placeholder and turns it flat in a later hold, so a
    /// caller that asks [`Run::row_stride`] and then [`Run::points`] can see the branch change
    /// between the two calls and hit the panic of [`Run::points`]. This never panics: a flat
    /// branch gives [`BranchRead::Rows`] and any other branch (or a missing one) gives
    /// [`BranchRead::Points`], the same points [`Run::points`] returns.
    pub fn read_points(&self, branch: usize, start: usize, count: usize) -> BranchRead {
        let g = self.shared.lock();
        if let Some(Some(r)) = g.rows.get(branch) {
            return BranchRead::Rows(r.stride());
        }
        BranchRead::Points(match g.branches.get(branch) {
            Some(b) => b.points.iter().skip(start).take(count).cloned().collect(),
            None => Vec::new(),
        })
    }

    /// [`Run::read_points`] without the copy: `f` gets the points `start..start + count` of
    /// `branch`, as many of them as exist, or the row width of a flat branch, under one hold
    /// of the lock. So a caller takes them all from the same state of the run, also when the
    /// worker stores the finished branch meanwhile. `f` must not call this run.
    pub fn with_points<R>(
        &self,
        branch: usize,
        start: usize,
        count: usize,
        f: impl FnOnce(Result<&[Point], usize>) -> R,
    ) -> R {
        let g = self.shared.lock();
        if let Some(Some(r)) = g.rows.get(branch) {
            return f(Err(r.stride()));
        }
        let points = g.branches.get(branch).map_or(&[][..], |b| &b.points[..]);
        let start = start.min(points.len());
        let end = start.saturating_add(count).min(points.len());
        f(Ok(&points[start..end]))
    }

    /// The width of the rows of `branch` when it is a flat branch (an IVP or ITER run,
    /// SPEC section 8af-1): 1 + n + the number of aux values. `None` for any other branch
    /// and a missing one.
    pub fn row_stride(&self, branch: usize) -> Option<usize> {
        match self.shared.lock().rows.get(branch) {
            Some(Some(r)) => Some(r.stride()),
            _ => None,
        }
    }

    /// Copies rows `start..start + count` of the flat `branch`, or as many of them as exist,
    /// into the front of `out` and returns how many it copied. Each row is
    /// `[alpha, x, aux]`, `alpha` the time or the iterate number.
    ///
    /// An error when `branch` is not a flat branch or `out` does not hold `count` rows of
    /// [`Run::row_stride`] values.
    pub fn copy_rows(
        &self,
        branch: usize,
        start: usize,
        count: usize,
        out: &mut [f64],
    ) -> Result<usize, EngineError> {
        let g = self.shared.lock();
        let Some(Some(r)) = g.rows.get(branch) else {
            return Err(EngineError::BadProblem(format!(
                "branch {branch} is not a branch of rows"
            )));
        };
        if count.checked_mul(r.stride()) != Some(out.len()) {
            return Err(EngineError::BadProblem(format!(
                "copy_rows: {count} rows of {} values do not fit {} values",
                r.stride(),
                out.len()
            )));
        }
        Ok(r.copy(start, count, out))
    }

    /// The special points of `branch`; empty until the branch has finished.
    pub fn specials(&self, branch: usize) -> Vec<SpecialPoint> {
        let g = self.shared.lock();
        g.branches
            .get(branch)
            .map(|b| b.specials.clone())
            .unwrap_or_default()
    }

    /// The label, index and extras of each special point of `branch`, in order, without
    /// cloning the points; empty until the branch has finished.
    pub fn special_infos(&self, branch: usize) -> Vec<(String, usize, Extras)> {
        let g = self.shared.lock();
        g.branches
            .get(branch)
            .map(|b| {
                b.specials
                    .iter()
                    .map(|s| (s.label.clone(), s.index, s.extras.clone()))
                    .collect()
            })
            .unwrap_or_default()
    }

    /// Up to `count` special points of `branch` from index `start`; empty when out of range.
    pub fn specials_range(&self, branch: usize, start: usize, count: usize) -> Vec<SpecialPoint> {
        let g = self.shared.lock();
        g.branches
            .get(branch)
            .map(|b| b.specials.iter().skip(start).take(count).cloned().collect())
            .unwrap_or_default()
    }

    /// Why `branch` stopped. After a failed branch this is `StopReason::Error`. While the
    /// branch is running it is a placeholder. `None` when the branch does not exist.
    pub fn stop(&self, branch: usize) -> Option<StopReason> {
        self.shared
            .lock()
            .branches
            .get(branch)
            .map(|b| b.stop.clone())
    }

    /// The k of `F^k` that `branch` runs on: `Some` for each branch of a map `Ep` run or map
    /// curve run (SPEC section 8y), `None` for every other branch and a missing one.
    pub fn iterate(&self, branch: usize) -> Option<usize> {
        self.shared.lock().iterates.get(branch).copied().flatten()
    }

    /// The warnings of `branch`; empty when the branch does not exist.
    pub fn warnings(&self, branch: usize) -> Vec<String> {
        self.shared
            .lock()
            .branches
            .get(branch)
            .map(|b| b.warnings.clone())
            .unwrap_or_default()
    }

    /// Asks the worker to stop. Returns at once.
    pub fn cancel(&self) {
        self.shared.cancel.store(true, Ordering::Relaxed);
    }

    /// Waits for the worker and returns the final status.
    pub fn join(mut self) -> Status {
        self.wait();
        self.poll()
    }

    /// Blocks until the worker has ended, without consuming the run, so the branches stay
    /// readable afterwards. Safe to call more than once; `Drop` calls it again as a no-op.
    /// If the worker thread died outside its panic catch, the state becomes `Panicked`.
    pub fn wait(&mut self) {
        if let Some(h) = self.handle.take() {
            // The body catches panics itself; an error here would mean the thread
            // died outside it, and the state would still say Running.
            let died = h.join().is_err();
            let mut g = self.shared.lock();
            if g.state == RunState::Running {
                g.state = RunState::Panicked {
                    message: if died {
                        "worker thread died".into()
                    } else {
                        "worker ended without a state".into()
                    },
                    location: "unknown".into(),
                };
            }
        }
    }
}

impl Drop for Run {
    fn drop(&mut self) {
        // A dropped run is thrown away. The state says so before the cancel flag does.
        {
            let mut g = self.shared.lock();
            if g.state == RunState::Running {
                g.state = RunState::Cancelled;
            }
        }
        self.cancel();
        self.wait();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cycle::{CYCLE_LABELS, HopfStart};
    use pc_ode::{FsLoader, Severity, SourceMap, load};
    use std::path::Path;

    fn test_model(name: &str) -> (Model, ModelInfo) {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("tests/models")
            .join(name);
        let mut map = SourceMap::new();
        let mut loader = FsLoader::new();
        let top = loader.load_top(&mut map, &path).unwrap();
        let loaded = load(top, &mut map, &mut loader);
        assert!(
            loaded
                .diagnostics
                .iter()
                .all(|d| d.severity != Severity::Error)
        );
        (loaded.expanded, loaded.info)
    }

    fn lorenz_spec() -> RunSpec {
        let (model, info) = test_model("lorenz.ode");
        let setup = EpSetup::new(1, vec![10.0, 0.5, 8.0 / 3.0], vec![0.0, 0.0, 0.0]);
        let opts = Options {
            h0: 0.01,
            hmax: 0.01,
            max_steps: 1000,
            bounds: (f64::NEG_INFINITY, 2.0),
            ..Options::default()
        };
        RunSpec::new(model, info, Evaluator::Jit, setup, opts)
    }

    #[test]
    fn a_cycle_run_follows_the_orbits_from_a_hopf_point() {
        let (model, info) = test_model("hopf_c.ode");
        let (ntst, ncol) = (10, 3);
        let start = CycleStart::Hopf(HopfStart {
            free: 0,
            params: vec![0.0, -1.0],
            u0: vec![0.0, 0.0],
            ntst,
            ncol,
        });
        let opts = Options {
            hmax: 0.05,
            max_steps: 40,
            bounds: (f64::NEG_INFINITY, 0.2),
            ..Options::default()
        };
        let spec = RunSpec::curve(model, info, Evaluator::Jit, RunKind::Cycle(start), opts);
        let run = Run::start(spec);
        while run.poll().state == RunState::Running {
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let st = run.poll();
        assert_eq!(st.state, RunState::Done);
        assert!(st.points[0] > 3, "{:?}", st.points);
        for p in run.points(0, 0, usize::MAX) {
            assert_eq!(p.u.len(), 2 * (ntst * ncol + 1) + 1);
            assert_eq!(p.mesh.len(), ntst + 1);
            assert_eq!(p.eigenvalues.len(), 2);
            assert_eq!(p.codim2.len(), CYCLE_LABELS.len());
        }
    }

    #[test]
    fn an_lpc_curve_run_follows_the_bautin_fold() {
        // On bautin_lpc.ode the LPC curve is b1 = -b2^2 / 4 with r^2 = b2 / 2, and the
        // period is 2 pi / (1 + g r^2).
        let (model, info) = test_model("bautin_lpc.ode");
        let (ntst, ncol) = (8, 3);
        let r = 0.5_f64.sqrt();
        let pts = ntst * ncol + 1;
        let orbit = (0..pts)
            .flat_map(|k| {
                let t = std::f64::consts::TAU * k as f64 / (pts - 1) as f64;
                [r * t.cos(), r * t.sin()]
            })
            .collect();
        let start = CycleCurveStart {
            free: [0, 1],
            params: vec![-0.25, 1.0, 0.5],
            orbit,
            period: std::f64::consts::TAU / (1.0 + 0.5 * r * r),
            mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
            ntst,
            ncol,
        };
        let opts = Options {
            max_newton: 15,
            hmax: 0.05,
            max_steps: 30,
            bounds: (0.8, 1.2),
            ..Options::default()
        };
        let spec = RunSpec::curve(model, info, Evaluator::Jit, RunKind::LpcCurve(start), opts);
        let run = Run::start(spec);
        while run.poll().state == RunState::Running {
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let st = run.poll();
        assert_eq!(st.state, RunState::Done);
        assert!(st.points[0] > 3, "{:?}", st.points);
        for p in run.points(0, 0, usize::MAX) {
            // u = (profile, T, a1) and alpha = a2.
            assert_eq!(p.u.len(), 2 * (ntst * ncol + 1) + 2);
            assert_eq!(p.mesh.len(), ntst + 1);
            assert_eq!(p.eigenvalues.len(), 2);
            assert_eq!(p.codim2.len(), crate::cycle::LPC_CURVE_LABELS.len());
            let b1 = p.u[p.u.len() - 1];
            assert!((b1 + p.alpha * p.alpha / 4.0).abs() < 1e-3, "b1 {b1}");
        }
    }

    #[test]
    fn a_panic_in_eval_becomes_panicked_and_later_runs_work() {
        let mut spec = lorenz_spec();
        spec.panic_after = Some(0);
        let st = Run::start(spec).join();
        match st.state {
            RunState::Panicked { message, location } => {
                assert_eq!(message, "eval blew up on purpose");
                assert!(
                    location.replace('\\', "/").contains("src/run.rs:"),
                    "{location}"
                );
                let mut parts = location.rsplitn(3, ':');
                assert!(parts.next().unwrap().parse::<u32>().is_ok());
                assert!(parts.next().unwrap().parse::<u32>().is_ok());
            }
            other => panic!("expected Panicked, got {other:?}"),
        }
        // The same binary keeps running, and a second run succeeds.
        let st = Run::start(lorenz_spec()).join();
        assert_eq!(st.state, RunState::Done);
        assert!(st.points[0] > 10);
    }

    #[test]
    fn start_panicking_ends_panicked_with_a_location() {
        let st = Run::start_panicking().join();
        match st.state {
            RunState::Panicked { message, location } => {
                assert!(!message.is_empty());
                assert_ne!(location, "unknown");
            }
            other => panic!("expected Panicked, got {other:?}"),
        }
    }

    #[test]
    fn finish_maps_cancel_per_r15c() {
        let sh = Shared {
            inner: Mutex::new(Inner {
                branches: Vec::new(),
                state: RunState::Running,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        };
        assert_eq!(
            finish(&sh, Err(EngineError::Cancelled)),
            RunState::Cancelled
        );
        let other = EngineError::BadProblem("x".into());
        assert_eq!(
            finish(&sh, Err(other.clone())),
            RunState::Failed(other.clone())
        );
        sh.cancel.store(true, Ordering::Relaxed);
        assert_eq!(finish(&sh, Err(other)), RunState::Cancelled);
    }

    fn bare_point(alpha: f64) -> Point {
        Point {
            u: vec![alpha, 2.0 * alpha],
            alpha,
            tangent: vec![0.0, 0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [0.0; 3],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 2,
            mesh: Vec::new(),
        }
    }

    fn empty_shared() -> Shared {
        Shared {
            inner: Mutex::new(Inner {
                branches: Vec::new(),
                state: RunState::Running,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        }
    }

    /// A run whose shared state is `sh` and that has no worker.
    fn run_over(sh: Shared) -> Run {
        Run {
            shared: Arc::new(sh),
            handle: None,
        }
    }

    #[test]
    fn read_points_survives_a_branch_that_turns_flat() {
        let sh = empty_shared();
        sh.lock().branches.push(placeholder());
        let run = run_over(sh);
        // Before the worker sets the rows, the branch reads as points.
        assert!(matches!(run.read_points(0, 0, 4), BranchRead::Points(p) if p.is_empty()));
        assert_eq!(run.row_stride(0), None);
        // The worker turns the branch flat in a later hold of the lock.
        run.shared.lock().rows = vec![Some(Rows::new(3))];
        // The old two-step read (stride, then points) would panic here.
        assert!(matches!(run.read_points(0, 0, 4), BranchRead::Rows(3)));
        // A missing branch is empty points, as with `points`.
        assert!(matches!(run.read_points(7, 0, 4), BranchRead::Points(p) if p.is_empty()));
    }

    #[test]
    fn read_points_matches_points_on_a_points_branch() {
        let sh = empty_shared();
        let mut b = placeholder();
        b.points = (0..5).map(|k| bare_point(f64::from(k))).collect();
        sh.lock().branches.push(b);
        let run = run_over(sh);
        let BranchRead::Points(got) = run.read_points(0, 1, 3) else {
            panic!("expected points");
        };
        let want = run.points(0, 1, 3);
        assert_eq!(got.len(), 3);
        assert_eq!(got.len(), want.len());
        for (a, b) in got.iter().zip(&want) {
            assert_eq!(a.alpha.to_bits(), b.alpha.to_bits());
        }
    }

    #[test]
    fn with_points_gives_one_state_of_the_run_and_holds_it() {
        let sh = empty_shared();
        let mut b = placeholder();
        b.points = (0..5).map(|k| bare_point(f64::from(k))).collect();
        sh.lock().branches.push(b);
        let run = run_over(sh);
        for (start, count, want) in [(0, 9, 5), (1, 3, 3), (5, 1, 0), (9, usize::MAX, 0)] {
            run.with_points(0, start, count, |r| {
                // The worker cannot store another branch while the points are read.
                assert!(run.shared.inner.try_lock().is_err());
                let got = r.expect("points");
                assert_eq!(got.len(), want, "start {start}, count {count}");
                if want > 0 {
                    assert_eq!(got[0].alpha, start as f64);
                }
            });
        }
        run.with_points(7, 0, 4, |r| {
            assert!(r.expect("a missing branch").is_empty())
        });
        run.shared.lock().rows = vec![Some(Rows::new(3))];
        run.with_points(0, 0, 4, |r| assert_eq!(r.map(<[Point]>::len), Err(3)));
    }

    #[test]
    fn the_finished_branch_moves_into_the_run_state() {
        let sh = empty_shared();
        // Two streamed points, then a finished branch with three.
        let mut streamed = placeholder();
        streamed.points = vec![bare_point(1.0), bare_point(2.0)];
        sh.lock().branches.push(streamed);
        let mut done = placeholder();
        done.points = (0..3).map(|k| bare_point(f64::from(k))).collect();
        done.stop = StopReason::Bounds;
        done.warnings = vec!["w".into()];
        let (ptr, expected) = (done.points.as_ptr(), done.clone());
        let stop = store_branch(&sh, 0, done);
        assert_eq!(stop, StopReason::Bounds);
        let g = sh.lock();
        // The same allocation, so nothing was copied, and the same content.
        assert_eq!(g.branches[0].points.as_ptr(), ptr);
        assert_eq!(g.branches[0], expected);
    }

    #[test]
    fn storing_a_branch_leaves_the_other_branches_alone() {
        let sh = empty_shared();
        for k in 0..2 {
            let mut b = placeholder();
            b.points = vec![bare_point(f64::from(k))];
            sh.lock().branches.push(b);
        }
        let before = sh.lock().branches[0].clone();
        let mut done = placeholder();
        done.points = vec![bare_point(7.0), bare_point(8.0)];
        done.stop = StopReason::End;
        store_branch(&sh, 1, done);
        let g = sh.lock();
        assert_eq!(g.branches[0], before);
        assert_eq!(g.branches[1].points.len(), 2);
        assert_eq!(g.branches[1].stop, StopReason::End);
    }

    #[test]
    fn finish_stop_fails_a_run_that_stopped_on_a_cap_hit_or_a_model_error_and_no_other() {
        let sh = empty_shared();
        let cap = EngineError::CallLimit("a call of sum".into());
        assert_eq!(
            finish_stop(&sh, Ok(&StopReason::Error(cap.clone()))),
            RunState::Failed(cap.clone())
        );
        // A model error stop is a model that cannot run.
        let m = EngineError::Model("the JIT could not compile an entry".into());
        assert_eq!(
            finish_stop(&sh, Ok(&StopReason::Error(m.clone()))),
            RunState::Failed(m)
        );
        // Every other error stop still ends `Done` with its stop reason, as before: a NaN in
        // `simulate` or an iterate is a stop reason with a warning, not an error.
        for e in [
            EngineError::NotFinite("F".into()),
            EngineError::NewtonFailed {
                iters: 3,
                residual: 1.0,
            },
            EngineError::BadProblem("x".into()),
        ] {
            assert_eq!(
                finish_stop(&sh, Ok(&StopReason::Error(e.clone()))),
                RunState::Done,
                "{e:?}"
            );
        }
        // A cancel request wins over a cap hit.
        sh.cancel.store(true, Ordering::Relaxed);
        assert_eq!(
            finish_stop(&sh, Ok(&StopReason::Error(cap))),
            RunState::Cancelled
        );
    }

    #[test]
    fn finish_stop_agrees_with_finish() {
        let sh = empty_shared();
        let mut b = placeholder();
        let cap = StopReason::Error(EngineError::CallLimit("a call of f".into()));
        for stop in [
            StopReason::End,
            StopReason::Cancelled,
            StopReason::Bounds,
            cap,
        ] {
            b.stop = stop.clone();
            assert_eq!(finish_stop(&sh, Ok(&stop)), finish(&sh, Ok(&b)));
        }
        sh.cancel.store(true, Ordering::Relaxed);
        assert_eq!(finish_stop(&sh, Ok(&StopReason::End)), finish(&sh, Ok(&b)));
    }

    #[test]
    fn poll_after_panicked_keeps_the_streamed_points() {
        let mut spec = lorenz_spec();
        // Enough successful evaluations for a few points to stream before the panic.
        spec.panic_after = Some(40);
        let run = Run::start(spec);
        let t0 = std::time::Instant::now();
        while run.poll().state == RunState::Running {
            assert!(t0.elapsed().as_secs() < 30);
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let a = run.poll();
        let b = run.poll();
        assert!(matches!(a.state, RunState::Panicked { .. }));
        assert_eq!(a, b);
        let streamed = a.points.first().copied().unwrap_or(0);
        assert!(streamed > 0, "no point streamed before the panic");
        assert_eq!(run.points(0, 0, 10).len(), streamed.min(10));
        assert!(run.specials(0).is_empty());
    }

    #[test]
    fn streamed_points_have_no_tangent_and_a_finished_branch_keeps_it() {
        let run = Run::start(lorenz_spec());
        let t0 = std::time::Instant::now();
        while run.poll().state == RunState::Running {
            assert!(t0.elapsed().as_secs() < 30);
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let pts = run.points(0, 0, usize::MAX);
        assert!(!pts.is_empty());
        assert!(pts.iter().all(|p| !p.tangent.is_empty()));

        let mut spec = lorenz_spec();
        spec.panic_after = Some(40);
        let run = Run::start(spec);
        let t0 = std::time::Instant::now();
        while run.poll().state == RunState::Running {
            assert!(t0.elapsed().as_secs() < 30);
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let pts = run.points(0, 0, usize::MAX);
        assert!(!pts.is_empty());
        assert!(pts.iter().all(|p| p.tangent.is_empty()));
    }

    #[test]
    fn special_infos_and_specials_range_match_specials() {
        let run = Run::start(lorenz_spec());
        let t0 = std::time::Instant::now();
        while run.poll().state == RunState::Running {
            assert!(t0.elapsed().as_secs() < 30);
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let all = run.specials(0);
        let infos = run.special_infos(0);
        assert_eq!(infos.len(), all.len());
        for (i, s) in infos.iter().zip(&all) {
            assert_eq!((&i.0, i.1, &i.2), (&s.label, s.index, &s.extras));
        }
        for (start, count) in [(0, 1), (1, 2), (0, usize::MAX), (5, 3)] {
            let got = run.specials_range(0, start, count);
            let want: Vec<_> = all.iter().skip(start).take(count).cloned().collect();
            assert_eq!(got, want);
        }
        assert!(run.special_infos(9).is_empty());
        assert!(run.specials_range(9, 0, 1).is_empty());
    }

    #[test]
    fn a_worker_that_ends_without_a_state_is_reported() {
        let shared = Arc::new(Shared {
            inner: Mutex::new(Inner {
                branches: Vec::new(),
                state: RunState::Running,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        });
        let handle = std::thread::spawn(|| {});
        let run = Run {
            shared,
            handle: Some(handle),
        };
        let t0 = std::time::Instant::now();
        loop {
            let st = run.poll();
            if let RunState::Panicked { message, .. } = &st.state {
                assert_eq!(message, "worker ended without a state");
                break;
            }
            assert!(t0.elapsed().as_secs() < 30, "{st:?}");
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        let st = run.join();
        assert!(matches!(st.state, RunState::Panicked { .. }));
    }

    #[test]
    fn warnings_come_from_the_branch_and_are_empty_for_a_missing_one() {
        let mut b = placeholder();
        b.warnings.push("first".into());
        let shared = Arc::new(Shared {
            inner: Mutex::new(Inner {
                branches: vec![b, placeholder()],
                state: RunState::Done,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        });
        let run = Run {
            shared,
            handle: None,
        };
        assert_eq!(run.warnings(0), ["first"]);
        assert!(run.warnings(1).is_empty());
        assert!(run.warnings(2).is_empty());
    }

    #[test]
    fn str_and_string_payloads_give_their_text() {
        let a = catch_unwind(|| panic!("static text")).unwrap_err();
        assert_eq!(payload_message(a.as_ref()), "static text");
        let b = catch_unwind(|| panic!("{}", String::from("owned text"))).unwrap_err();
        assert_eq!(payload_message(b.as_ref()), "owned text");
    }

    #[test]
    fn a_delay_branch_keeps_the_root_count_in_the_first_test() {
        let b = dde_branch(DdeBranch {
            points: vec![
                crate::dde::DdePoint {
                    alpha: 0.5,
                    x: vec![1.0],
                    unstable: 0,
                },
                crate::dde::DdePoint {
                    alpha: 0.7,
                    x: vec![1.5],
                    unstable: 2,
                },
            ],
            specials: vec![crate::dde::DdeSpecial {
                label: "H",
                alpha: 0.6,
                x: vec![1.25],
                omega: Some(1.5),
                between: [0, 1],
                unstable_before: 0,
                unstable_after: 2,
            }],
            stop: StopReason::Bounds,
            warnings: vec!["w".to_string()],
        });
        assert_eq!(b.points.len(), 2);
        assert_eq!(b.points[1].tests[0], 2.0);
        assert!(b.points[1].tests[1].is_nan() && b.points[1].tests[2].is_nan());
        assert!(b.points[0].tangent.is_empty() && b.points[0].eigenvalues.is_empty());
        let s = &b.specials[0];
        assert_eq!(
            (s.label.as_str(), s.index, s.extras.omega),
            ("H", 1, Some(1.5))
        );
        assert_eq!(s.point.tests[0], 2.0);
        assert_eq!(
            s.extras.values,
            [
                ("unstable_before".to_string(), 0.0),
                ("unstable_after".to_string(), 2.0)
            ]
        );
        assert_eq!(b.stop, StopReason::Bounds);
        assert_eq!(b.warnings, ["w"]);
    }

    #[test]
    fn a_delay_hopf_branch_has_two_codim2_values_and_no_ode_data() {
        use crate::dde::{DdeHopfPoint, DdeHopfSpecial};
        let p = |a1: f64, a2: f64, kappa: f64, l1: Option<f64>, hh: Option<f64>| DdeHopfPoint {
            alpha: [a1, a2],
            x: vec![0.5, -0.5],
            kappa,
            omega: (kappa > 0.0).then(|| kappa.sqrt()),
            l1,
            hh,
        };
        let s = |label: &'static str, kappa: f64, l2: Option<f64>, omega2: Option<f64>| {
            DdeHopfSpecial {
                label,
                alpha: [1.5, 0.25],
                x: vec![0.5, -0.5],
                kappa,
                index: 1,
                l2,
                omega2,
                coefficients: Vec::new(),
            }
        };
        let b = dde_hopf_branch(DdeHopfBranch {
            points: vec![
                p(1.0, 0.0, 2.25, Some(-0.5), None),
                p(1.2, 0.1, 2.25, None, Some(0.75)),
            ],
            specials: vec![
                s("GH", 2.25, Some(0.125), None),
                s("HH", 4.0, None, Some(3.0)),
                s("BT", -1.0, None, None),
            ],
            stop: StopReason::Bounds,
            warnings: vec!["w".to_string()],
        });
        // u = [x, alpha1, kappa]; alpha is the second parameter; codim2 is [l1, hh].
        assert_eq!(b.points[0].u, [0.5, -0.5, 1.0, 2.25]);
        assert_eq!(b.points[0].alpha, 0.0);
        assert_eq!(b.points[0].codim2[0], -0.5);
        assert!(b.points[0].codim2[1].is_nan());
        assert!(b.points[1].codim2[0].is_nan());
        assert_eq!(b.points[1].codim2[1], 0.75);
        assert!(b.points[0].tangent.is_empty() && b.points[0].eigenvalues.is_empty());
        assert!(b.points[0].mesh.is_empty());
        assert!(b.points[0].tests.iter().all(|t| t.is_nan()));
        // GH: l2 as the coefficient and the normalization text of SPEC 8g-2.
        let gh = &b.specials[0];
        assert_eq!((gh.label.as_str(), gh.index), ("GH", 1));
        assert_eq!(gh.extras.omega, Some(1.5));
        assert_eq!(gh.extras.coefficient, Some(0.125));
        assert_eq!(
            gh.extras.normalization.as_deref(),
            Some("|q|=1, p Delta'(i omega) q=1")
        );
        assert!(!gh.extras.refined);
        assert!(gh.point.codim2.iter().all(|c| c.is_nan()));
        assert_eq!(gh.point.u, [0.5, -0.5, 1.5, 2.25]);
        assert_eq!(gh.point.alpha, 0.25);
        // HH: omega2 in the values, no coefficient, no normalization.
        let hh = &b.specials[1];
        assert_eq!(hh.extras.omega, Some(2.0));
        assert_eq!(hh.extras.values, [("omega2".to_string(), 3.0)]);
        assert!(hh.extras.coefficient.is_none() && hh.extras.normalization.is_none());
        // BT: kappa < 0 has no omega.
        assert_eq!(b.specials[2].extras.omega, None);
        assert_eq!(b.stop, StopReason::Bounds);
        assert_eq!(b.warnings, ["w"]);
    }

    #[test]
    fn a_delay_cycle_branch_keeps_the_orbit_the_period_and_the_multipliers() {
        use crate::dde::{DdeCycleBranch, DdeCyclePoint, DdeCycleSpecial};
        let p = |alpha: f64, period: f64, mu: &[(f64, f64)], err: f64| DdeCyclePoint {
            profile: vec![0.0, 0.5, 1.0],
            period,
            alpha,
            h: 0.25,
            newton_iters: 3,
            multipliers: mu.to_vec(),
            trivial_error: err,
            mesh: Vec::new(),
        };
        let s = |label: &str, index: usize, point: DdeCyclePoint| DdeCycleSpecial {
            label: label.to_string(),
            index,
            point,
        };
        let first = p(1.5, 6.0, &[(1.0, 0.0), (0.5, 0.25)], 1e-12);
        let b = dde_cycle_branch(&DdeCycleBranch {
            points: vec![first.clone(), p(1.25, 6.5, &[], f64::NAN)],
            specials: vec![
                s("LPC", 0, first.clone()),
                s("PD", 1, p(1.25, 6.5, &[(-1.0, 0.0)], 2e-9)),
                s("NS", 1, p(1.2, 6.6, &[(0.5, 0.8660254037844386)], 3e-9)),
            ],
            stop: StopReason::Bounds,
            warnings: vec!["w".to_string()],
        });
        // u is the profile followed by T; the multipliers are the eigenvalues; the trivial
        // error is tests[0]; no codim-2 values, mesh or tangent.
        assert_eq!(b.points[0].u, [0.0, 0.5, 1.0, 6.0]);
        assert_eq!(b.points[0].alpha, 1.5);
        assert_eq!(b.points[0].eigenvalues, [(1.0, 0.0), (0.5, 0.25)]);
        assert_eq!(b.points[0].tests[0], 1e-12);
        assert!(b.points[0].tests[1].is_nan() && b.points[0].tests[2].is_nan());
        assert_eq!((b.points[0].h, b.points[0].newton_iters), (0.25, 3));
        assert!(b.points[1].eigenvalues.is_empty() && b.points[1].tests[0].is_nan());
        for q in &b.points {
            assert!(q.codim2.is_empty() && q.mesh.is_empty() && q.tangent.is_empty());
        }
        let labels: Vec<_> = b
            .specials
            .iter()
            .map(|s| (s.label.as_str(), s.index))
            .collect();
        assert_eq!(labels, [("LPC", 0), ("PD", 1), ("NS", 1)]);
        assert_eq!(b.specials[1].point.u, [0.0, 0.5, 1.0, 6.5]);
        assert_eq!(b.specials[1].point.eigenvalues, [(-1.0, 0.0)]);
        assert_eq!(b.specials[2].point.alpha, 1.2);
        assert!(b.specials.iter().all(|s| !s.extras.refined));
        assert_eq!(b.stop, StopReason::Bounds);
        assert_eq!(b.warnings, ["w"]);
    }

    #[test]
    fn a_delay_cycle_branch_keeps_the_bpc_specials_and_the_adapted_meshes() {
        use crate::dde::{DdeCycleBranch, DdeCyclePoint, DdeCycleSpecial};
        let p = |alpha: f64, mesh: &[f64]| DdeCyclePoint {
            profile: vec![0.0, 0.5, 1.0],
            period: 6.0,
            alpha,
            h: 0.25,
            newton_iters: 2,
            multipliers: Vec::new(),
            trivial_error: f64::NAN,
            mesh: mesh.to_vec(),
        };
        let bpc = p(1.45, &[0.0, 0.25, 1.0]);
        let b = dde_cycle_branch(&DdeCycleBranch {
            points: vec![p(1.4, &[0.0, 0.5, 1.0]), bpc.clone()],
            specials: vec![DdeCycleSpecial {
                label: "BPC".to_string(),
                index: 1,
                point: bpc,
            }],
            stop: StopReason::MaxSteps,
            warnings: Vec::new(),
        });
        // Each point and each special keeps its own mesh.
        assert_eq!(b.points[0].mesh, [0.0, 0.5, 1.0]);
        assert_eq!(b.points[1].mesh, [0.0, 0.25, 1.0]);
        assert_eq!(b.specials[0].label, "BPC");
        assert_eq!(b.specials[0].index, 1);
        assert_eq!(b.specials[0].point.mesh, [0.0, 0.25, 1.0]);
        // `special_index` finds it by label and ordinal, which the switch relies on.
        assert_eq!(special_index(&b, "BPC1"), Some(0));
        assert_eq!(special_index(&b, "bpc1"), Some(0));
        assert_eq!(special_index(&b, "BPC2"), None);
        assert_eq!(special_index(&b, "LPC1"), None);
    }

    /// SPEC 8af-2, While running: a thinned run shows no rows until its end state is set,
    /// and then shows the thinned rows. The check runs on the worker after the IVP has
    /// returned and before the worker sets the state, the gap a poll fell into on CI.
    #[test]
    fn a_thinned_run_shows_its_rows_only_with_its_end_state() {
        let (model, info) = test_model("lorenz.ode");
        let kind = RunKind::Ivp {
            tspan: [0.0, 2.0],
            opts: IvpOptions::default(),
            n_aux: 0,
            thin: Some(1e-3),
            thin_rule: ThinRule::default(),
        };
        let (tx, rx) = std::sync::mpsc::channel();
        let run = Run::spawn(move |shared| {
            let mut m = build_allowing_t(&model, &info, Evaluator::Jit).unwrap();
            let setup = EpSetup::new(0, vec![10.0, 28.0, 8.0 / 3.0], vec![1.0, 1.0, 1.0]);
            let opts = Options::default();
            let b = follow_at(shared, m.as_mut(), false, 1, &kind, &setup, &opts, 0);
            let seen = {
                let g = shared.lock();
                (g.state.clone(), g.rows[0].as_ref().map(|r| r.len()))
            };
            tx.send(seen).unwrap();
            let stop = store_branch(shared, 0, b.unwrap());
            finish_stop(shared, Ok(&stop))
        });
        let st = run.join();
        let (state, rows) = rx.recv().unwrap();
        assert_eq!(state, RunState::Running);
        assert_eq!(rows, Some(0), "rows were visible while the run was running");
        assert_eq!(st.state, RunState::Done);
        assert!(st.points[0] >= 2, "points {:?}", st.points);
    }

    /// Freeing a running thinned run discards it, so its rows are not thinned first.
    #[test]
    fn a_dropped_run_skips_the_thinning() {
        let (model, info) = test_model("lorenz.ode");
        let kind = RunKind::Ivp {
            tspan: [0.0, 2.0],
            opts: IvpOptions::default(),
            n_aux: 0,
            thin: Some(1e-3),
            thin_rule: ThinRule::default(),
        };
        let shared = Arc::new(Shared {
            inner: Mutex::new(Inner {
                branches: Vec::new(),
                state: RunState::Running,
                iterates: Vec::new(),
                rows: Vec::new(),
                pending: Vec::new(),
            }),
            cancel: AtomicBool::new(false),
        });
        drop(Run {
            shared: Arc::clone(&shared),
            handle: None,
        });
        assert_eq!(shared.lock().state, RunState::Cancelled);
        let mut m = build_allowing_t(&model, &info, Evaluator::Jit).unwrap();
        let setup = EpSetup::new(0, vec![10.0, 28.0, 8.0 / 3.0], vec![1.0, 1.0, 1.0]);
        let opts = Options::default();
        let _ = follow_at(&shared, m.as_mut(), false, 1, &kind, &setup, &opts, 0);
        assert!(shared.lock().pending.is_empty());
    }

    /// A thread that cannot be started leaves a run without a worker, and that is no fault of
    /// the problem. A run that failed on its own has been waited for.
    #[test]
    fn a_run_without_a_worker_reports_why() {
        let run = |state| Run {
            shared: Arc::new(Shared {
                inner: Mutex::new(Inner {
                    branches: Vec::new(),
                    state,
                    iterates: Vec::new(),
                    rows: Vec::new(),
                    pending: Vec::new(),
                }),
                cancel: AtomicBool::new(false),
            }),
            handle: None,
        };
        let failed = EngineError::BadProblem("cannot spawn worker: no memory".into());
        assert_eq!(
            run(RunState::Failed(failed)).spawn_error().as_deref(),
            Some("cannot spawn worker: no memory")
        );
        assert_eq!(run(RunState::Running).spawn_error(), None);
        assert_eq!(run(RunState::Done).spawn_error(), None);
        let mut live = Run::spawn(|_| RunState::Done);
        assert_eq!(live.spawn_error(), None);
        live.wait();
    }
}
