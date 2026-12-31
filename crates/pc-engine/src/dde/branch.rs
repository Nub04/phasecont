//! Hopf points along a branch of delay equilibria (SPEC section 8e).
//!
//! The branch is a curve of solutions of `G(x, p) = f(x, x, p) = 0`, continued by
//! `palc::run_branch` on the collapsed model. The roots of the characteristic equation are
//! counted at every point, and a step on which the count changes is bisected with
//! `palc::correct` to bracket each crossing. The method is my own, built from the definition
//! of a local bifurcation of an equilibrium; SPEC section 8e says so.

use super::eq::{Collapsed, check_params, linearize};
use super::lyap::matrix_size;
use super::roots::{
    CharRoot, LinearDde, Missed, RootOptions, RootSet, characteristic_roots, delayed_states,
    missed_unstable_roots,
};
use crate::branch::{Options, StopReason};
use crate::ep::{EpProblem, EpSetup, rounding_warning, start_equilibrium};
use crate::error::EngineError;
use crate::jumps;
use crate::locate::on_step;
use crate::lost::{self, Spectrum};
use crate::model::{DdeModel, ModelEval};
use crate::palc::{Corrected, correct, keep_room, run_branch};
use crate::panic::{is_worker, keep_last_panic, mark_worker, take_last_panic};
use pc_ir::DelayTime;
use std::ops::Range;
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

/// A pair of roots that crosses with `|Im| <= OMEGA_MIN * matrix_size` is reported as a real
/// crossing, where `matrix_size` is the size of the matrices of the linearization there (the
/// floor follows the time scale of the model, as the Hopf and Lyapunov floors do). When the
/// linearization fails the floor is `OMEGA_MIN` itself. Where the equations fall into groups
/// that do not act on each other in both directions, a pair of one group is judged against the
/// size of that group ([`a_group_carries`]), here and at the frequency of a start.
const OMEGA_MIN: f64 = super::lyap::OMEGA_MIN;
/// The same floor in a step that has an `LP` or a `BP`. Two roots that are both zero there come
/// out of the root finder apart by about the square root of the rounding error, so a pair below
/// this floor is that double root and not a crossing.
const DOUBLE_ZERO_OMEGA_MIN: f64 = 1e-5;
/// A bracket is at most this fraction of the step length wide.
const REL_WIDTH: f64 = 1e-12;
/// Halvings of one bracket.
const MAX_HALVINGS: usize = 60;
/// Crossings taken from one step.
const MAX_CROSSINGS: usize = 16;

/// One point of a branch of delay equilibria.
#[derive(Clone, Debug, PartialEq)]
pub struct DdePoint {
    pub alpha: f64,
    pub x: Vec<f64>,
    /// Characteristic roots with `Re > 0`.
    pub unstable: usize,
}

/// A Hopf point, a fold or a branch point on the branch.
#[derive(Clone, Debug, PartialEq)]
pub struct DdeSpecial {
    /// `"H"`, `"LP"` or `"BP"`.
    pub label: &'static str,
    pub alpha: f64,
    pub x: Vec<f64>,
    /// The frequency of an `H`; `None` for `LP` and `BP`.
    pub omega: Option<f64>,
    /// The two points that bracket the step.
    pub between: [usize; 2],
    /// Counts at the two ends of the bracket of an `H`, at the ends of the step for `LP`
    /// and `BP`.
    pub unstable_before: usize,
    pub unstable_after: usize,
}

/// The result of [`continue_equilibrium`].
#[derive(Clone, Debug, PartialEq)]
pub struct DdeBranch {
    pub points: Vec<DdePoint>,
    /// Sorted along the branch: by step, then by distance from the start of the step.
    pub specials: Vec<DdeSpecial>,
    pub stop: StopReason,
    pub warnings: Vec<String>,
}

/// What [`bisect_crossings`] takes for the count of a trial that found a point off the step.
/// It differs from every count, so the upper end of the bracket moves there.
const OFF_STEP: usize = usize::MAX;

/// What [`Ctx::correct_at`] finds at one offset of a step.
#[derive(Debug, PartialEq)]
enum Landing {
    On(Vec<f64>),
    /// A solution on the hyperplane that is not a point of the step.
    Off,
    Failed,
}

/// One crossing: the count is `n_lo` at `lo` and `n_hi` at `hi`.
#[derive(Clone, Debug, PartialEq)]
struct Bracket {
    lo: f64,
    hi: f64,
    n_lo: usize,
    n_hi: usize,
}

#[derive(Debug, Default)]
struct Bisection {
    brackets: Vec<Bracket>,
    /// The step had more crossings than `MAX_CROSSINGS`.
    capped: bool,
    /// The value of `h` at which `trial` failed; the search of the step ended there.
    failed_at: Option<f64>,
}

/// Brackets the crossings of one step of length `d`. `trial(h)` is the count at `X(h)`,
/// `OFF_STEP` when the point found there is off the step, or `None` when the corrector failed.
/// The count is `n_lo` at 0 and `n_hi` at `d`. A bracket whose upper end stays off the step
/// holds no crossing of the step: the search ends there, as at a failed trial.
fn bisect_crossings(
    trial: &mut dyn FnMut(f64) -> Option<usize>,
    d: f64,
    n_lo: usize,
    n_hi: usize,
) -> Bisection {
    let mut out = Bisection::default();
    let mut from = 0.0;
    let mut n_from = n_lo;
    while n_from != n_hi {
        if out.brackets.len() == MAX_CROSSINGS {
            out.capped = true;
            break;
        }
        let (mut lo, mut hi, mut n_at_hi) = (from, d, n_hi);
        for _ in 0..MAX_HALVINGS {
            if hi - lo <= REL_WIDTH * d {
                break;
            }
            let m = 0.5 * (lo + hi);
            match trial(m) {
                None => {
                    out.failed_at = Some(m);
                    return out;
                }
                Some(c) if c == n_from => lo = m,
                Some(c) => {
                    hi = m;
                    n_at_hi = c;
                }
            }
        }
        if n_at_hi == OFF_STEP {
            out.failed_at = Some(hi);
            return out;
        }
        out.brackets.push(Bracket {
            lo,
            hi,
            n_lo: n_from,
            n_hi: n_at_hi,
        });
        from = hi;
        n_from = n_at_hi;
    }
    out
}

/// The strongly connected groups of the pattern of `B = |A_0| + sum_j |A_j|`: two states are in
/// one group when each acts on the other, directly or through others. `det Delta` is the product
/// of the determinants of the groups, so every root is a root of one of them.
fn coupled_groups(lin: &LinearDde) -> Vec<Vec<usize>> {
    let n = lin.dim;
    let words = n.div_ceil(64);
    // Bit j of row i: state j acts on state i.
    let mut reach = vec![0_u64; n * words];
    for m in std::iter::once(&lin.a0).chain(lin.delays.iter().map(|(_, a)| a)) {
        for (k, _) in m.iter().enumerate().filter(|(_, v)| **v != 0.0) {
            reach[k / n * words + k % n / 64] |= 1 << (k % n % 64);
        }
    }
    let has = |reach: &[u64], i: usize, j: usize| reach[i * words + j / 64] >> (j % 64) & 1 == 1;
    // The transitive closure (Warshall), one row of bits at a time.
    for k in 0..n {
        for i in 0..n {
            if has(&reach, i, k) {
                for w in 0..words {
                    reach[i * words + w] |= reach[k * words + w];
                }
            }
        }
    }
    let both = |i: usize, j: usize| i == j || (has(&reach, i, j) && has(&reach, j, i));
    (0..n)
        .filter(|&i| (0..i).all(|j| !both(i, j)))
        .map(|i| (i..n).filter(|&j| both(i, j)).collect())
        .collect()
}

/// Whether one group of coupled equations carries the frequency `w` (SPEC section 8e): there
/// are two or more groups, and for one of them `w` is above its floor (`factor` times the size
/// of the group's own matrices, `factor` where that is zero) and `carries` says yes of the
/// group's equations, its states and that floor.
pub(super) fn a_group_carries(
    lin: &LinearDde,
    w: f64,
    factor: f64,
    mut carries: impl FnMut(&LinearDde, &[usize], f64) -> Result<bool, EngineError>,
) -> Result<bool, EngineError> {
    let groups = coupled_groups(lin);
    if groups.len() < 2 {
        return Ok(false);
    }
    for group in &groups {
        let own = block(lin, group);
        let size = matrix_size(&own);
        let floor = factor * if size > 0.0 { size } else { 1.0 };
        if w > floor && carries(&own, group, floor)? {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Whether the root `mu = (re, im)` of one group is the pair `re +- i w`, nearer to it than to
/// the real axis, and above the floor of the group.
pub(super) fn is_the_pair(mu: (f64, f64), re: f64, w: f64, floor: f64) -> bool {
    mu.1.abs() > floor && (mu.0 - re).hypot(mu.1.abs() - w) <= 0.5 * w
}

/// The equations of the states `group` alone.
fn block(lin: &LinearDde, group: &[usize]) -> LinearDde {
    let n = lin.dim;
    let part = |a: &[f64]| -> Vec<f64> {
        group
            .iter()
            .flat_map(|&i| group.iter().map(move |&j| a[i * n + j]))
            .collect()
    };
    LinearDde {
        dim: group.len(),
        a0: part(&lin.a0),
        delays: lin.delays.iter().map(|(t, a)| (*t, part(a))).collect(),
    }
}

/// The roots of one group of coupled equations, or `None` to leave the group out: where the
/// eigenvalue solve fails on a group, the crossing is judged without it. A full memory, a
/// cancel and a recursion cap end the run, as they do for the whole linearization.
fn group_roots(found: Result<RootSet, EngineError>) -> Result<Option<RootSet>, EngineError> {
    match found {
        Ok(set) => Ok(Some(set)),
        Err(EngineError::Singular(_) | EngineError::NotFinite(_)) => Ok(None),
        Err(e) => Err(e),
    }
}

/// Roots with `Re > 0`.
fn count(set: &RootSet) -> usize {
    set.roots.iter().filter(|r| r.re > 0.0).count()
}

/// The size of the largest of the roots within `floor` of zero, when there are two or more.
fn two_near_zero(set: &RootSet, floor: f64) -> Option<f64> {
    let mut near = set
        .roots
        .iter()
        .map(|r| r.re.hypot(r.im))
        .filter(|size| *size <= floor);
    let (a, b) = (near.next()?, near.next()?);
    Some(near.fold(a.max(b), f64::max))
}

/// The roots on each side of the imaginary axis, and those too close to say.
fn side_count(set: &RootSet) -> Option<lost::Count> {
    let roots: Vec<(f64, f64)> = set.roots.iter().map(|r| (r.re, r.im)).collect();
    lost::count(Spectrum::Roots, &roots)
}

/// Candidates with `Re > 0` that did not refine: while there is one, the set does not say how
/// many roots are unstable.
fn open(set: &RootSet) -> usize {
    set.unrefined.iter().filter(|r| r.0 > 0.0).count()
}

/// How sure the count of unstable roots at one state is.
#[derive(Clone, Copy, PartialEq)]
enum Count {
    Sure,
    /// The list has candidates of positive real part.
    Open,
    /// A second count finds `all` roots where the list has `listed`.
    Missed {
        all: usize,
        listed: usize,
    },
    /// The second count was needed and could not be made; `open` as for `Open`.
    NotCounted {
        open: bool,
    },
}

/// What the counts of the points of a branch say when they are not all known.
#[derive(Default)]
struct Unknown {
    /// Points where the degree `n` missed roots: how many, and the first with the two counts.
    missed: usize,
    first_missed: Option<(usize, usize, usize)>,
    /// Points with a candidate of positive real part: how many, and the first.
    open: usize,
    first_open: Option<usize>,
    /// Points where the second count could not be made: how many, and the first.
    uncounted: usize,
    first_uncounted: Option<usize>,
}

/// The root with the smallest positive real part.
fn leading_positive(set: &RootSet) -> Option<CharRoot> {
    set.roots
        .iter()
        .filter(|r| r.re > 0.0)
        .min_by(|a, b| a.re.total_cmp(&b.re))
        .copied()
}

/// The points of a delay branch whose pseudospectral matrix has at least this order have
/// their roots computed several at a time. Measured on 14 threads: a branch of orders 17 and
/// 25 took longer with threads, one of order 33 a tenth less time and one of order 73 almost
/// a third less.
const SIDE_BY_SIDE_ORDER: usize = 40;
/// About the memory that the solves running side by side may take together.
const SIDE_BY_SIDE_BYTES: usize = 128 << 20;
/// About the address space that a helper thread takes beside its solve: its stack and, with
/// glibc, an allocation arena of its own, for which twice 64 MiB are mapped at first.
const HELPER_BYTES: usize = 130 << 20;

/// How many of the root solves of a branch run side by side, from `lin`, the linear
/// equation of one of its points, and the degree `n`: the limit that the other parallel
/// parts of the engine obey, `RAYON_NUM_THREADS` or the number of logical cores, as far as
/// the memory of the solves allows, and 1 for a small matrix. Under a limit on the address
/// space a run takes fewer: a solve that finds no memory ends the process, so the helpers
/// must leave the room that one thread works in.
fn side_by_side(lin: &LinearDde, n: usize) -> usize {
    let order = delayed_states(lin)
        .len()
        .saturating_mul(n)
        .saturating_add(lin.dim);
    if order < SIDE_BY_SIDE_ORDER {
        return 1;
    }
    let limit = std::env::var("RAYON_NUM_THREADS")
        .ok()
        .and_then(|s| s.parse().ok())
        .filter(|&threads: &usize| threads > 0)
        .unwrap_or_else(|| std::thread::available_parallelism().map_or(1, usize::from));
    // The matrix, its balanced copy and the work of the eigenvalue routine, for the
    // largest matrix of the model, with every state delayed.
    let largest = n.saturating_add(1).saturating_mul(lin.dim);
    let each = largest.saturating_mul(largest).saturating_mul(64);
    let mut threads = limit.min(SIDE_BY_SIDE_BYTES / each.max(1)).max(1);
    let numbers = (HELPER_BYTES.saturating_add(each) / size_of::<f64>())
        .saturating_add(pc_linalg::reflector_numbers(largest));
    while threads > 1 && pc_linalg::room(threads, numbers).is_err() {
        threads /= 2;
    }
    threads
}

/// The helper threads of [`on_threads`] that run in the process now. Runs that go on side by
/// side share the helpers that one run alone would start.
static HELPERS: AtomicUsize = AtomicUsize::new(0);

/// A part of a count of running helper threads, given back when dropped.
struct Reserved<'a> {
    running: &'a AtomicUsize,
    count: usize,
}

impl<'a> Reserved<'a> {
    /// Up to `want` helpers, as far as `running` stays within `most`.
    fn new(running: &'a AtomicUsize, want: usize, most: usize) -> Self {
        let mut now = running.load(Ordering::Relaxed);
        loop {
            let count = want.min(most.saturating_sub(now));
            match running.compare_exchange_weak(
                now,
                now + count,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => return Reserved { running, count },
                Err(seen) => now = seen,
            }
        }
    }
}

impl Drop for Reserved<'_> {
    fn drop(&mut self) {
        self.running.fetch_sub(self.count, Ordering::Relaxed);
    }
}

/// `f` of each of `items`, in their order, on up to `threads` threads with the caller as one
/// of them, and no more helper threads than `threads - 1` in `running`. `None` for an item
/// that `cancel` kept from being taken. A panic on a thread reaches the caller with its
/// message, and on an engine worker with its place too.
fn on_threads<T: Sync, R: Send + Sync>(
    items: &[T],
    threads: usize,
    running: &AtomicUsize,
    cancel: &AtomicBool,
    f: impl Fn(&T) -> R + Sync,
) -> Vec<Option<R>> {
    let next = AtomicUsize::new(0);
    let done: Vec<OnceLock<R>> = items.iter().map(|_| OnceLock::new()).collect();
    let work = || {
        while !cancel.load(Ordering::Relaxed) {
            let i = next.fetch_add(1, Ordering::Relaxed);
            let (Some(item), Some(slot)) = (items.get(i), done.get(i)) else {
                break;
            };
            // Each index is taken once, so the slot is empty.
            let _ = slot.set(f(item));
        }
    };
    let reserved = Reserved::new(
        running,
        threads.min(items.len()).saturating_sub(1),
        threads.saturating_sub(1),
    );
    let worker = is_worker();
    // A helper records a panic as its caller does and hands the record back.
    let help = || {
        if worker {
            mark_worker();
        }
        catch_unwind(AssertUnwindSafe(work)).map_err(|panic| (panic, take_last_panic()))
    };
    std::thread::scope(|scope| {
        // Where a thread cannot be started, the others and the caller do its share.
        let helpers: Vec<_> = (0..reserved.count)
            .map_while(|_| std::thread::Builder::new().spawn_scoped(scope, help).ok())
            .collect();
        work();
        for helper in helpers {
            match helper.join() {
                Ok(Ok(())) => {}
                Ok(Err((panic, record))) => {
                    keep_last_panic(record);
                    resume_unwind(panic);
                }
                Err(panic) => resume_unwind(panic),
            }
        }
    });
    done.into_iter().map(OnceLock::into_inner).collect()
}

/// Gives `take` each point of `points` with its roots, in their order. `linear` makes the
/// linear equations one after another, `threads` at a time, and `solve` gives their roots on
/// that many threads. A run ends with the error and at the point at which it would end with
/// one point at a time: an error of `linear` waits for the points before it, and a solve
/// that failed beside others is made again on its own, with the memory that it has then.
fn in_windows<C, L: Sync, S: Send + Sync>(
    c: &mut C,
    points: Range<usize>,
    threads: usize,
    cancel: &AtomicBool,
    mut linear: impl FnMut(&mut C, usize) -> Result<L, EngineError>,
    solve: impl Fn(&L) -> Result<S, EngineError> + Sync,
    mut take: impl FnMut(&mut C, usize, S) -> Result<(), EngineError>,
) -> Result<(), EngineError> {
    let check = || match cancel.load(Ordering::Relaxed) {
        true => Err(EngineError::Cancelled),
        false => Ok(()),
    };
    let mut start = points.start;
    while start < points.end {
        let end = points.end.min(start.saturating_add(threads.max(1)));
        let mut lins = Vec::with_capacity(end - start);
        let mut failed = None;
        for i in start..end {
            check()?;
            match linear(c, i) {
                Ok(lin) => lins.push(lin),
                Err(e) => {
                    failed = Some(e);
                    break;
                }
            }
        }
        let mut ahead = match threads {
            0 | 1 => Vec::new(),
            _ => on_threads(&lins, threads, &HELPERS, cancel, &solve),
        }
        .into_iter();
        for (i, lin) in (start..).zip(&lins) {
            check()?;
            let set = match ahead.next() {
                Some(Some(Ok(set))) => set,
                _ => solve(lin)?,
            };
            take(c, i, set)?;
        }
        if let Some(e) = failed {
            return Err(e);
        }
        start = end;
    }
    Ok(())
}

/// Everything a trial needs: the model, the setup and the options of the run.
struct Ctx<'a> {
    m: &'a mut DdeModel,
    setup: &'a EpSetup,
    roots: &'a RootOptions,
    opts: &'a Options,
    cancel: &'a AtomicBool,
    /// Root sets with candidates that did not converge, and the first one.
    unrefined: usize,
    first_unrefined: Option<String>,
}

impl Ctx<'_> {
    /// The linear equation at the full state `x = (u, alpha)`.
    fn linear_at(&mut self, x: &[f64]) -> Result<LinearDde, EngineError> {
        let n = x.len() - 1;
        let mut p = self.setup.params.clone();
        p[self.setup.free] = x[n];
        linearize(self.m, &x[..n], &p)
    }

    /// Counts `set` when some of its candidates did not converge.
    fn note(&mut self, set: &RootSet, what: &str) {
        if !set.unrefined.is_empty() {
            self.unrefined += 1;
            if self.first_unrefined.is_none() {
                self.first_unrefined = Some(what.to_string());
            }
        }
    }

    /// The roots at the full state `x = (u, alpha)`.
    fn roots_at(&mut self, x: &[f64], what: &str) -> Result<RootSet, EngineError> {
        let lin = self.linear_at(x)?;
        let set = characteristic_roots(&lin, self.roots)?;
        self.note(&set, what);
        Ok(set)
    }

    /// The size of the linearization at `x = (u, alpha)`, which scales the floors under the
    /// frequency of a crossing; 1 where it is zero or the linearization fails.
    /// A recursion cap error is returned, as by the other evaluations of this pass (SPEC 8af-5).
    fn omega_scale(&mut self, x: &[f64]) -> Result<f64, EngineError> {
        let n = x.len() - 1;
        let mut p = self.setup.params.clone();
        p[self.setup.free] = x[n];
        match linearize(self.m, &x[..n], &p).map(|lin| matrix_size(&lin)) {
            Ok(size) if size > 0.0 => Ok(size),
            Err(e) if e.is_call_limit() => Err(e),
            _ => Ok(1.0),
        }
    }

    /// Whether the pair `r`, which is below the floor of the whole linearization at `x`, is a
    /// pair of one group of coupled equations: above the floor of that group (`factor` times the
    /// size of the group's own matrices, or `factor` where that is zero), and the group's own
    /// count of unstable roots differs at the two `ends` of the bracket, the offsets along `v`
    /// from `xk`. False when all the equations are one group, and when the linearization fails.
    fn pair_of_a_group(
        &mut self,
        x: &[f64],
        (xk, v, d): (&[f64], &[f64], f64),
        ends: [f64; 2],
        r: CharRoot,
        factor: f64,
    ) -> Result<bool, EngineError> {
        let n = x.len() - 1;
        let mut p = self.setup.params.clone();
        p[self.setup.free] = x[n];
        let lin = match linearize(self.m, &x[..n], &p) {
            Ok(lin) => lin,
            Err(e) if e.is_call_limit() || e == EngineError::Cancelled => return Err(e),
            Err(_) => return Ok(false),
        };
        let w = r.im.abs();
        a_group_carries(&lin, w, factor, |own, group, floor| {
            self.check_cancel()?;
            let Some(set) = group_roots(characteristic_roots(own, self.roots))? else {
                return Ok(false);
            };
            if !set
                .roots
                .iter()
                .any(|m| is_the_pair((m.re, m.im), r.re, w, floor))
            {
                return Ok(false);
            }
            // The floor alone does not show a crossing: where rounding of the whole system
            // moves its count, a pair of this group that crosses nothing can lead.
            let mut counts = [None; 2];
            for (n_u, h) in counts.iter_mut().zip(ends) {
                if let Landing::On(at) = self.correct_at(xk, v, h, d)? {
                    *n_u = self.group_count(&at, group)?;
                }
            }
            Ok(matches!(counts, [Some(a), Some(b)] if a != b))
        })
    }

    /// The count of unstable roots of the equations of `group` alone at `x = (u, alpha)`, or
    /// `None` where the linearization or the root search of the group fails.
    fn group_count(&mut self, x: &[f64], group: &[usize]) -> Result<Option<usize>, EngineError> {
        let n = x.len() - 1;
        let mut p = self.setup.params.clone();
        p[self.setup.free] = x[n];
        let lin = match linearize(self.m, &x[..n], &p) {
            Ok(lin) => lin,
            Err(e) if e.is_call_limit() || e == EngineError::Cancelled => return Err(e),
            Err(_) => return Ok(None),
        };
        self.check_cancel()?;
        let found = characteristic_roots(&block(&lin, group), self.roots);
        Ok(group_roots(found)?.map(|set| count(&set)))
    }

    /// `X(h)`: the solution of `G = 0` on the hyperplane `v^T (X - xk) = h`. It is `Off` when
    /// the solution found does not lie on the step, whose end is at the distance `d` from
    /// `xk` (`locate::on_step`, SPEC section 5).
    fn correct_at(
        &mut self,
        xk: &[f64],
        v: &[f64],
        h: f64,
        d: f64,
    ) -> Result<Landing, EngineError> {
        let start: Vec<f64> = xk.iter().zip(v).map(|(a, t)| a + h * t).collect();
        let mut c = Collapsed { m: &mut *self.m };
        let mut problem = EpProblem::new(&mut c, self.setup)?;
        match correct(&mut problem, xk, v, h, start, self.opts, self.cancel) {
            Corrected::Done { x, .. } if on_step(&x, xk, v, d, self.opts.tol_x) => {
                Ok(Landing::On(x))
            }
            Corrected::Done { .. } => Ok(Landing::Off),
            Corrected::Failed => Ok(Landing::Failed),
            Corrected::Stop(StopReason::Cancelled) => Err(EngineError::Cancelled),
            Corrected::Stop(StopReason::Error(e)) => Err(e),
            Corrected::Stop(_) => Ok(Landing::Failed),
        }
    }

    /// The number of unstable roots at `x = (u, alpha)`, whose roots are `set`. A second count
    /// (`missed_unstable_roots`) replaces the number of a set that lost roots; else the
    /// candidates of positive real part are counted with the roots, so that a state that may be
    /// unstable is not reported as stable.
    fn unstable_at(&mut self, x: &[f64], set: &RootSet) -> Result<(usize, Count), EngineError> {
        let n = x.len() - 1;
        let mut p = self.setup.params.clone();
        p[self.setup.free] = x[n];
        let lin = linearize(self.m, &x[..n], &p)?;
        let second = missed_unstable_roots(&lin, self.roots, set);
        if let Some(Missed::Count { all, listed }) = second {
            return Ok((all, Count::Missed { all, listed }));
        }
        let candidates = open(set);
        let how = match second {
            Some(_) => Count::NotCounted {
                open: candidates > 0,
            },
            None if candidates > 0 => Count::Open,
            None => Count::Sure,
        };
        Ok((count(set) + candidates, how))
    }

    /// The count of point `i` and whether a crossing may be bracketed from it.
    fn point_count(
        &mut self,
        x: &[f64],
        set: &RootSet,
        i: usize,
        unknown: &mut Unknown,
    ) -> Result<(usize, bool), EngineError> {
        let (unstable, how) = self.unstable_at(x, set)?;
        match how {
            Count::Sure => {}
            Count::Open => {
                unknown.open += 1;
                unknown.first_open.get_or_insert(i);
            }
            Count::Missed { all, listed } => {
                unknown.missed += 1;
                unknown.first_missed.get_or_insert((i, all, listed));
            }
            Count::NotCounted { open } => {
                unknown.uncounted += 1;
                unknown.first_uncounted.get_or_insert(i);
                if open {
                    unknown.open += 1;
                    unknown.first_open.get_or_insert(i);
                }
            }
        }
        let known = matches!(how, Count::Sure | Count::NotCounted { open: false });
        Ok((unstable, known))
    }

    fn check_cancel(&self) -> Result<(), EngineError> {
        if self.cancel.load(Ordering::Relaxed) {
            Err(EngineError::Cancelled)
        } else {
            Ok(())
        }
    }
}

fn norm(v: &[f64]) -> f64 {
    v.iter().map(|a| a * a).sum::<f64>().sqrt()
}

/// Continues the equilibrium of `model` found from `setup.u0` along the declared parameter
/// `setup.free` and reports the Hopf points, folds and branch points on the way
/// (SPEC section 8e). `setup.params` holds the declared parameters only. `opts.detect_h` is
/// ignored, and `setup.tangent0` and `setup.start_is_special` are not used. A cancelled run
/// is `Err(EngineError::Cancelled)`.
pub fn continue_equilibrium(
    model: &mut DdeModel,
    setup: &EpSetup,
    roots: &RootOptions,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<DdeBranch, EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    if roots.re_min >= 0.0 || roots.re_min.is_nan() {
        return Err(EngineError::BadProblem(format!(
            "re_min is {}; it must be negative so that every root with a positive real part \
             is searched for",
            roots.re_min
        )));
    }
    check_params(model, &setup.params)?;
    if setup.free >= model.n_user_params {
        return Err(EngineError::BadProblem(format!(
            "parameter index {} is out of range",
            setup.free
        )));
    }
    let free_is_delay = model
        .delays
        .iter()
        .any(|s| matches!(s.time, DelayTime::Param(j) if j == setup.free));
    if free_is_delay && (opts.bounds.0 <= 0.0 || opts.bounds.0.is_nan()) {
        return Err(EngineError::BadProblem(
            "the free parameter is a delay time, so bounds must have a lower bound above 0".into(),
        ));
    }
    let mut opts = opts.clone();
    opts.detect_h = false;

    // The start: Newton on G at the starting value of alpha.
    let mut collapsed = Collapsed { m: &mut *model };
    let u0 = start_equilibrium(&mut collapsed, setup, &opts, cancel)?;
    let mut start = setup.clone();
    start.u0 = u0.clone();
    let mut x0 = u0;
    x0.push(setup.params[setup.free]);

    let mut ctx = Ctx {
        m: model,
        setup: &start,
        roots,
        opts: &opts,
        cancel,
        unrefined: 0,
        first_unrefined: None,
    };
    // Counting the first point here reports a bad `n` before the run starts.
    let lin = ctx.linear_at(&x0)?;
    let first = characteristic_roots(&lin, ctx.roots)?;
    ctx.note(&first, "point 0");

    // The roots of every point are found after the branch and take three matrices of this
    // order, which the points of the branch must leave free.
    let order = ctx.roots.n.saturating_add(1).saturating_mul(x0.len() - 1);
    let matrices = order
        .saturating_mul(order)
        .saturating_mul(3)
        .saturating_add(pc_linalg::reflector_numbers(order));
    // Small ones are covered by what each point question leaves beside the points, and a
    // small block held through the branch would only split the heap.
    let roots_room = match matrices < 1 << 17 {
        true => None,
        false => Some(keep_room(matrices)?),
    };
    let mut branch = {
        let mut c = Collapsed { m: &mut *ctx.m };
        let mut problem = EpProblem::new(&mut c, &start)?;
        run_branch(&mut problem, &x0, None, &opts, false, cancel, &mut |_| {})?
    };
    drop(roots_room);
    // `run_branch` keeps the points before a cancel. This function returns no partial branch,
    // and the loops below see the flag only when there are two points or more.
    if branch.stop == StopReason::Cancelled {
        return Err(EngineError::Cancelled);
    }
    rounding_warning(&mut branch, &setup.params, &[setup.free], &[], &opts);
    let mask = Collapsed { m: &mut *ctx.m }.jumps(&[setup.free]);
    jumps::warn_branch(&mut branch, mask, false);
    let mut warnings = branch.warnings.clone();

    // The states move out of the points and then into the delay points at the end, so that
    // a run which stopped for memory needs no second copy of them.
    let states: Vec<Vec<f64>> = branch
        .points
        .iter_mut()
        .map(|p| {
            let mut x = std::mem::take(&mut p.u);
            x.reserve_exact(1);
            x.push(p.alpha);
            x
        })
        .collect();
    let mut unknown = Unknown::default();
    let mut counts = Vec::with_capacity(states.len());
    let mut sides = Vec::with_capacity(states.len());
    let mut known = Vec::with_capacity(states.len());
    // Point 0 is solved already. The later points are solved `threads` at a time and
    // counted in their order.
    let mut counted = |ctx: &mut Ctx<'_>, i: usize, set: RootSet| {
        let x = &states[i];
        let (unstable, sure) = ctx.point_count(x, &set, i, &mut unknown)?;
        counts.push(unstable);
        known.push(sure);
        // A count that is not known has a warning of its own.
        sides.push(if sure { side_count(&set) } else { None });
        Ok::<_, EngineError>(())
    };
    if !states.is_empty() {
        ctx.check_cancel()?;
        counted(&mut ctx, 0, first.clone())?;
    }
    // Asked here, where the points of the branch take their memory already.
    let threads = side_by_side(&lin, ctx.roots.n);
    drop(lin);
    let (roots, cancel) = (ctx.roots, ctx.cancel);
    in_windows(
        &mut ctx,
        1..states.len(),
        threads,
        cancel,
        |ctx, i| ctx.linear_at(&states[i]),
        |lin| characteristic_roots(lin, roots),
        |ctx, i, set| {
            ctx.note(&set, &format!("point {i}"));
            counted(ctx, i, set)
        },
    )?;
    // The steps that have a warning of their own about their crossings.
    let mut told = Vec::new();

    // (step, distance from the start of the step, special)
    let mut found: Vec<(usize, f64, DdeSpecial)> = Vec::new();
    for sp in &branch.specials {
        let label = match sp.label.as_str() {
            "LP" => "LP",
            "BP" => "BP",
            _ => continue,
        };
        if sp.index == 0 || sp.index >= states.len() {
            continue;
        }
        let k = sp.index - 1;
        let mut x = sp.point.u.clone();
        x.push(sp.point.alpha);
        let d = norm(
            &x.iter()
                .zip(&states[k])
                .map(|(a, b)| a - b)
                .collect::<Vec<_>>(),
        );
        found.push((
            k,
            d,
            DdeSpecial {
                label,
                alpha: sp.point.alpha,
                x: sp.point.u.clone(),
                omega: None,
                between: [k, k + 1],
                unstable_before: counts[k],
                unstable_after: counts[k + 1],
            },
        ));
    }

    for k in 0..states.len().saturating_sub(1) {
        let (n0, n1) = (counts[k], counts[k + 1]);
        // No crossing is bracketed from a count that is not known.
        if n0 == n1 || !(known[k] && known[k + 1]) {
            continue;
        }
        let warned = warnings.len();
        ctx.check_cancel()?;
        let (xk, xk1) = (&states[k], &states[k + 1]);
        let diff: Vec<f64> = xk1.iter().zip(xk).map(|(a, b)| a - b).collect();
        let d = norm(&diff);
        if !(d.is_finite() && d > 0.0) {
            continue;
        }
        let v: Vec<f64> = diff.iter().map(|a| a / d).collect();

        let mut err: Option<EngineError> = None;
        let bis = {
            let mut trial = |h: f64| -> Option<usize> {
                let what = format!("a bisection trial in the step from point {k}");
                let run = ctx.correct_at(xk, &v, h, d).and_then(|x| match x {
                    Landing::On(x) => {
                        let set = ctx.roots_at(&x, &what)?;
                        ctx.unstable_at(&x, &set)
                            .map(|(unstable, _)| Some(unstable))
                    }
                    Landing::Off => Ok(Some(OFF_STEP)),
                    Landing::Failed => Ok(None),
                });
                match run {
                    Ok(c) => c,
                    Err(e) => {
                        err = Some(e);
                        None
                    }
                }
            };
            bisect_crossings(&mut trial, d, n0, n1)
        };
        if let Some(e) = err {
            return Err(e);
        }
        if let Some(h) = bis.failed_at {
            warnings.push(format!(
                "the corrector failed at h = {h:e} inside the step from point {k} to point {}, \
                 so the crossings after that are not located",
                k + 1
            ));
        }
        if bis.capped {
            warnings.push(format!(
                "the step from point {k} to point {} has more than {MAX_CROSSINGS} crossings; \
                 only the first {MAX_CROSSINGS} are reported",
                k + 1
            ));
        }
        let explained = branch
            .specials
            .iter()
            .any(|s| s.index == k + 1 && (s.label == "LP" || s.label == "BP"));
        // An LP or BP of the step before that lies at point k: its crossing is one that
        // the count places at the start of this step.
        let near = 10.0 * opts.tol_x * (1.0 + xk.iter().fold(0.0_f64, |m, a| m.max(a.abs())));
        let at_start = branch.specials.iter().any(|s| {
            s.index == k
                && (s.label == "LP" || s.label == "BP")
                && s.point.u.iter().zip(xk).all(|(a, b)| (a - b).abs() <= near)
                && (s.point.alpha - xk[s.point.u.len()]).abs() <= near
        });
        let mut real_unexplained = false;
        let mut double_zero = None;
        for b in &bis.brackets {
            // The roots at the end with the larger count.
            let h_end = if b.n_hi > b.n_lo { b.hi } else { b.lo };
            let x_end = if h_end <= 0.0 {
                Landing::On(xk.clone())
            } else if h_end >= d {
                Landing::On(xk1.clone())
            } else {
                ctx.correct_at(xk, &v, h_end, d)?
            };
            let Landing::On(x_end) = x_end else {
                warnings.push(format!(
                    "the corrector failed at the end of a bracket in the step from point {k} to \
                     point {}, so that crossing is not classified",
                    k + 1
                ));
                continue;
            };
            let set = ctx.roots_at(&x_end, "a classification point")?;
            let why = match ctx.unstable_at(&x_end, &set)?.1 {
                Count::Open | Count::NotCounted { open: true } => {
                    Some("a root with a positive real part did not converge")
                }
                Count::Missed { .. } => Some("the roots do not match a second count (raise n)"),
                Count::Sure | Count::NotCounted { open: false } => None,
            };
            if let Some(why) = why {
                warnings.push(format!(
                    "{why} at a crossing between points {k} and {}, so no Hopf point is \
                     reported for it",
                    k + 1
                ));
                continue;
            }
            let lead = leading_positive(&set);
            // A fold or a branch point lies in this step or at its start.
            let at_fold = explained || (at_start && b.lo <= near);
            let size = ctx.omega_scale(&x_end)?;
            let factor = if at_fold {
                DOUBLE_ZERO_OMEGA_MIN
            } else {
                OMEGA_MIN
            };
            // The pair at `+-i omega` that crosses, when the lead root is one.
            let pair = match lead {
                Some(r) if r.im.abs() > size * factor => Some(r),
                Some(r) if r.im != 0.0 => {
                    let ends = [b.lo - near, b.hi + near];
                    ctx.pair_of_a_group(&x_end, (xk, &v, d), ends, r, factor)?
                        .then_some(r)
                }
                _ => None,
            };
            match pair {
                Some(r) => {
                    let n = x_end.len() - 1;
                    found.push((
                        k,
                        0.5 * (b.lo + b.hi),
                        DdeSpecial {
                            label: "H",
                            alpha: x_end[n],
                            x: x_end[..n].to_vec(),
                            omega: Some(r.im.abs()),
                            between: [k, k + 1],
                            unstable_before: b.n_lo,
                            unstable_after: b.n_hi,
                        },
                    ));
                }
                _ => {
                    if !at_fold {
                        real_unexplained = true;
                    } else if let Some(r) = lead.filter(|r| r.im.abs() > OMEGA_MIN * size) {
                        double_zero = Some(("a pair with the imaginary part", r.im.abs()));
                    } else if let Some(w) = two_near_zero(&set, DOUBLE_ZERO_OMEGA_MIN * size) {
                        // Rounding can also leave the two on the real axis.
                        double_zero = double_zero.or(Some(("two real roots of the size", w)));
                    }
                }
            }
        }
        if let Some((as_what, w)) = double_zero {
            warnings.push(format!(
                "between points {k} and {} two roots are zero together at the fold or branch \
                 point, a double zero root as at a Bogdanov-Takens point; they come out as \
                 {as_what} {w:.1e}, which is not reported as H",
                k + 1
            ));
        }
        if real_unexplained {
            warnings.push(format!(
                "a real root crosses zero between points {k} and {} and no LP or BP is \
                 reported there",
                k + 1
            ));
        }
        if warnings.len() > warned {
            told.push(k);
        }
    }
    if opts.detect_lp && opts.detect_bp {
        let sides: Vec<_> = branch
            .points
            .iter()
            .zip(&sides)
            .map(|(p, &c)| (p.alpha, c))
            .collect();
        // One H stands for every pair that crosses there: its two counts say how many.
        let labels = found.iter().flat_map(|(k, _, s)| {
            let pairs = match s.label {
                "H" => (s.unstable_after.abs_diff(s.unstable_before) / 2).max(1),
                _ => 1,
            };
            std::iter::repeat_n((k + 1, s.label), pairs)
        });
        warnings.extend(lost::lost_points(
            Spectrum::Roots,
            &sides,
            labels,
            false,
            &told,
        ));
    }
    if let Some((i, all, listed)) = unknown.first_missed {
        let what = if all > listed {
            format!(
                "roots with a positive real part are missing (first: point {i}, {listed} of {all} found)"
            )
        } else {
            format!(
                "the roots do not match a second count (first: point {i}, {listed} listed, {all} counted)"
            )
        };
        warnings.push(format!(
            "n = {} is too small for this delay: at {} points {what}. The count of unstable \
             roots there is from the second count and no Hopf point is reported next to these \
             points; raise n",
            ctx.roots.n, unknown.missed
        ));
    }
    if let Some(i) = unknown.first_uncounted {
        warnings.push(format!(
            "the rates of the model times the longest delay are large for n = {}: at {} points \
             the unstable roots could not be counted a second way, so some may be missing (first: \
             point {i}); check that a larger n lists the same ones (this warning can stay)",
            ctx.roots.n, unknown.uncounted
        ));
    }
    if let Some(i) = unknown.first_open {
        warnings.push(format!(
            "at {} points a root with a positive real part did not converge (first: point \
             {i}): the count of unstable roots includes it and no Hopf point is reported next \
             to these points",
            unknown.open
        ));
    }
    if ctx.unrefined > 0 {
        warnings.push(format!(
            "{} root sets had candidates that did not converge (first: {}); the root count may \
             be too low there, so raise n",
            ctx.unrefined,
            ctx.first_unrefined.as_deref().unwrap_or("unknown")
        ));
    }

    found.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)));
    let points = states
        .into_iter()
        .zip(&counts)
        .map(|(mut x, &unstable)| {
            let n = x.len() - 1;
            let alpha = x[n];
            x.truncate(n);
            DdePoint { alpha, x, unstable }
        })
        .collect();
    Ok(DdeBranch {
        points,
        specials: found.into_iter().map(|(_, _, s)| s).collect(),
        stop: branch.stop,
        warnings,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The count is the number of `jumps` at or below `h`.
    fn jumps_trial(jumps: Vec<f64>) -> impl FnMut(f64) -> Option<usize> {
        move |h| Some(jumps.iter().filter(|&&j| j <= h).count())
    }

    // A search that fails on one group leaves that group out; a cancel and a full memory end the
    // run, as a recursion cap does.
    #[test]
    fn a_failed_search_on_a_group_ends_the_run_only_when_it_must() {
        for numeric in [
            EngineError::Singular("no convergence".into()),
            EngineError::NotFinite("a linear algebra result".into()),
        ] {
            assert!(matches!(group_roots(Err(numeric)), Ok(None)));
        }
        for ends in [
            EngineError::Cancelled,
            EngineError::BadProblem("not enough memory".into()),
            EngineError::CallLimit("a call".into()),
        ] {
            assert_eq!(group_roots(Err(ends.clone())), Err(ends));
        }
    }

    // More states than one word of bits: a ring of 70 is one group, and a state that only drives
    // it is another.
    #[test]
    fn groups_of_more_states_than_a_word_holds() {
        let n = 71;
        let mut a0 = vec![0.0; n * n];
        for i in 0..70 {
            a0[i * n + (i + 1) % 70] = 1.0;
        }
        a0[3 * n + 70] = 1.0;
        let mut lin = LinearDde {
            dim: n,
            a0,
            delays: Vec::new(),
        };
        assert_eq!(
            coupled_groups(&lin),
            [(0..70).collect::<Vec<_>>(), vec![70]]
        );
        // An entry of a delayed matrix couples as one of A_0 does.
        let mut back = vec![0.0; n * n];
        back[70 * n + 5] = 1e-300;
        lin.delays.push((1.0, back));
        assert_eq!(coupled_groups(&lin), [(0..71).collect::<Vec<_>>()]);
    }

    // Beyond 0.6 the corrector finds points off the step: no crossing lies between 0.6 and the
    // end, and the one at 0.3 is bracketed all the same.
    #[test]
    fn a_bracket_that_ends_off_the_step_is_no_crossing() {
        let mut trial = |h: f64| {
            Some(if h > 0.6 {
                OFF_STEP
            } else {
                usize::from(h >= 0.3)
            })
        };
        let out = bisect_crossings(&mut trial, 1.0, 0, 2);
        assert_eq!(out.brackets.len(), 1, "{out:?}");
        assert!((out.brackets[0].lo - 0.3).abs() <= 1e-11, "{out:?}");
        assert_eq!(out.brackets[0].n_hi, 1);
        let failed = out.failed_at.unwrap();
        assert!((failed - 0.6).abs() <= 1e-11, "{out:?}");
    }

    #[test]
    fn brackets_contain_the_jumps_and_are_narrow() {
        let d = 2.0;
        let jumps = vec![0.3 * d, 0.7 * d];
        let mut t = jumps_trial(jumps.clone());
        let b = bisect_crossings(&mut t, d, 0, 2);
        assert!(!b.capped);
        assert_eq!(b.failed_at, None);
        assert_eq!(b.brackets.len(), 2);
        for (br, j) in b.brackets.iter().zip(&jumps) {
            assert!(br.lo < *j && *j <= br.hi, "{br:?} misses {j}");
            assert!(br.hi - br.lo <= REL_WIDTH * d, "{br:?} is wide");
        }
        assert_eq!((b.brackets[0].n_lo, b.brackets[0].n_hi), (0, 1));
        assert_eq!((b.brackets[1].n_lo, b.brackets[1].n_hi), (1, 2));
    }

    #[test]
    fn a_count_that_jumps_by_two_at_once_is_one_crossing() {
        let d = 1.0;
        let mut t = jumps_trial(vec![0.4, 0.4]);
        let b = bisect_crossings(&mut t, d, 0, 2);
        assert_eq!(b.brackets.len(), 1);
        assert_eq!((b.brackets[0].n_lo, b.brackets[0].n_hi), (0, 2));
    }

    #[test]
    fn twenty_jumps_give_sixteen_crossings_and_the_cap_flag() {
        let d = 1.0;
        let jumps: Vec<f64> = (1..=20).map(|i| f64::from(i) / 21.0).collect();
        let mut t = jumps_trial(jumps);
        let b = bisect_crossings(&mut t, d, 0, 20);
        assert_eq!(b.brackets.len(), MAX_CROSSINGS);
        assert!(b.capped);
        assert_eq!(b.failed_at, None);
    }

    #[test]
    fn exactly_sixteen_jumps_are_not_capped() {
        let d = 1.0;
        let jumps: Vec<f64> = (1..=16).map(|i| f64::from(i) / 17.0).collect();
        let mut t = jumps_trial(jumps);
        let b = bisect_crossings(&mut t, d, 0, 16);
        assert_eq!(b.brackets.len(), 16);
        assert!(!b.capped);
    }

    #[test]
    fn a_failed_trial_ends_the_search_and_keeps_earlier_crossings() {
        let d = 1.0;
        let jumps = [0.2, 0.8];
        let mut t = |h: f64| -> Option<usize> {
            if h > 0.5 {
                None
            } else {
                Some(jumps.iter().filter(|&&j| j <= h).count())
            }
        };
        let b = bisect_crossings(&mut t, d, 0, 2);
        assert_eq!(b.brackets.len(), 1, "{b:?}");
        assert!(b.brackets[0].lo < 0.2 && 0.2 <= b.brackets[0].hi);
        let h = b.failed_at.expect("the failure is recorded");
        assert!(h > 0.5 && h <= d, "failed at {h}");
    }

    #[test]
    fn a_failure_in_the_first_search_gives_no_crossing() {
        let mut t = |_: f64| -> Option<usize> { None };
        let b = bisect_crossings(&mut t, 1.0, 0, 1);
        assert!(b.brackets.is_empty());
        assert_eq!(b.failed_at, Some(0.5));
    }

    #[test]
    fn equal_counts_give_nothing() {
        let mut t = |_: f64| -> Option<usize> { panic!("no trial is needed") };
        let b = bisect_crossings(&mut t, 1.0, 3, 3);
        assert!(b.brackets.is_empty() && !b.capped && b.failed_at.is_none());
    }

    /// `x' = -x(t) + sum of the neighbours, delayed`, a ring of `n` states, with rates and
    /// coupling that `scale` moves a little.
    fn ring(n: usize, scale: f64) -> LinearDde {
        let mut a0 = vec![0.0; n * n];
        let mut a1 = vec![0.0; n * n];
        for i in 0..n {
            a0[i * n + i] = -1.0 - 0.1 * i as f64;
            a1[i * n + (i + 1) % n] = 1.2 * scale;
            a1[i * n + (i + n - 1) % n] = -0.4;
        }
        LinearDde {
            dim: n,
            a0,
            delays: vec![(1.5 * scale, a1)],
        }
    }

    type Bits = (Vec<[u64; 3]>, Vec<[u64; 2]>);

    fn bits(set: &RootSet) -> Bits {
        (
            set.roots
                .iter()
                .map(|r| [r.re, r.im, r.residual].map(f64::to_bits))
                .collect(),
            set.unrefined
                .iter()
                .map(|r| [r.0, r.1].map(f64::to_bits))
                .collect(),
        )
    }

    #[test]
    fn roots_on_threads_have_the_bits_of_roots_one_after_another() {
        let o = RootOptions {
            n: 16,
            re_min: -1.0,
        };
        let mut lins: Vec<LinearDde> = (0..9).map(|k| ring(5, 1.0 + 0.03 * k as f64)).collect();
        // One equation that the search refuses, in the middle.
        lins[4].a0[0] = f64::NAN;
        let cancel = AtomicBool::new(false);
        let serial: Vec<_> = lins.iter().map(|l| characteristic_roots(l, &o)).collect();
        assert!(serial[4].is_err() && serial.iter().filter(|r| r.is_ok()).count() == 8);
        assert!(serial.iter().flatten().all(|s| !s.roots.is_empty()));
        for threads in [1, 2, 4, 9, 40] {
            let side = on_threads(&lins, threads, &AtomicUsize::new(0), &cancel, |l| {
                characteristic_roots(l, &o)
            });
            assert_eq!(side.len(), lins.len());
            for (i, (a, b)) in side.iter().zip(&serial).enumerate() {
                match (a.as_ref().expect("solved"), b) {
                    (Ok(a), Ok(b)) => assert_eq!(bits(a), bits(b), "{threads} threads, {i}"),
                    (Err(a), Err(b)) => assert_eq!(a.to_string(), b.to_string()),
                    other => panic!("{threads} threads, {i}: {other:?}"),
                }
            }
        }
        cancel.store(true, Ordering::Relaxed);
        let side = on_threads(&lins, 4, &AtomicUsize::new(0), &cancel, |l| {
            characteristic_roots(l, &o)
        });
        assert!(side.iter().all(Option::is_none));
        let none = on_threads(
            &[] as &[LinearDde],
            4,
            &AtomicUsize::new(0),
            &cancel,
            |_| (),
        );
        assert!(none.is_empty());
    }

    #[test]
    fn a_panic_on_a_thread_reaches_the_caller_with_its_message() {
        let cancel = AtomicBool::new(false);
        let items: Vec<usize> = (0..64).collect();
        let caller = std::thread::current().id();
        // Only a helper thread panics, and the caller waits until one has taken an item.
        let taken = AtomicBool::new(false);
        let running = AtomicUsize::new(0);
        crate::panic::install_hook();
        let (message, record) = crate::panic::recording(|| {
            let caught = catch_unwind(AssertUnwindSafe(|| {
                on_threads(&items, 4, &running, &cancel, |_| {
                    if std::thread::current().id() != caller {
                        taken.store(true, Ordering::Release);
                        panic!("a helper failed");
                    }
                    while !taken.load(Ordering::Acquire) {
                        std::thread::yield_now();
                    }
                })
            }));
            (
                caught.expect_err("the panic of the helper"),
                take_last_panic(),
            )
        });
        assert_eq!(message.downcast_ref::<&str>(), Some(&"a helper failed"));
        // On an engine worker the place of the panic comes with it.
        let (text, place) = record.expect("the record of the helper");
        assert_eq!(text, "a helper failed");
        assert!(place.contains("branch.rs"), "{place}");
        assert_eq!(running.load(Ordering::Relaxed), 0);
    }

    #[test]
    fn runs_side_by_side_share_the_helper_threads() {
        let cancel = AtomicBool::new(false);
        let items: Vec<usize> = (0..64).collect();
        let caller = std::thread::current().id();
        // Three of the three helpers of a run with four threads are taken elsewhere: the
        // caller does all of it.
        let running = AtomicUsize::new(3);
        let ran = on_threads(&items, 4, &running, &cancel, |_| {
            std::thread::current().id()
        });
        assert!(ran.iter().all(|id| *id == Some(caller)));
        assert_eq!(running.load(Ordering::Relaxed), 3);
        // What is free is taken and given back.
        for (busy, want, most, count) in [(0, 3, 3, 3), (1, 3, 3, 2), (5, 3, 3, 0), (0, 0, 7, 0)] {
            let running = AtomicUsize::new(busy);
            let reserved = Reserved::new(&running, want, most);
            assert_eq!(
                (reserved.count, running.load(Ordering::Relaxed)),
                (count, busy + count)
            );
            drop(reserved);
            assert_eq!(running.load(Ordering::Relaxed), busy);
        }
    }

    #[test]
    fn a_small_matrix_is_solved_on_the_caller() {
        let small = ring(3, 1.0);
        assert_eq!(side_by_side(&small, 4), 1);
        assert_eq!(side_by_side(&small, SIDE_BY_SIDE_ORDER / 3 - 2), 1);
        // 3 delayed states at degree 64 give an order of 195.
        let one_core = std::thread::available_parallelism().map_or(1, usize::from) == 1;
        if !one_core && std::env::var_os("RAYON_NUM_THREADS").is_none() {
            assert!(side_by_side(&ring(3, 1.0), 64) > 1);
        }
        // A matrix too large to hold twice is solved one at a time.
        assert_eq!(side_by_side(&ring(2, 1.0), 1 << 20), 1);
    }

    /// The points that [`in_windows`] takes and how it ends, where `linear`, `solve` and
    /// `take` fail at the given points and the run is cancelled after point `cancel_at`.
    fn run_windows(
        threads: usize,
        [linear, solve, take, cancel_at]: [usize; 4],
    ) -> (Vec<(usize, usize)>, Result<(), EngineError>) {
        let cancel = AtomicBool::new(false);
        let mut taken = Vec::new();
        let fail = |what: &str, i: usize| EngineError::BadProblem(format!("{what} at {i}"));
        let end = in_windows(
            &mut taken,
            1..12,
            threads,
            &cancel,
            |_, i| match i == linear {
                true => Err(fail("linear", i)),
                false => Ok(i),
            },
            |&i| match i == solve {
                true => Err(fail("solve", i)),
                false => Ok(10 * i),
            },
            |taken, i, set| {
                if i == take {
                    return Err(fail("take", i));
                }
                taken.push((i, set));
                if i == cancel_at {
                    cancel.store(true, Ordering::Relaxed);
                }
                Ok(())
            },
        );
        (taken, end)
    }

    #[test]
    fn windows_end_where_one_point_at_a_time_ends() {
        const NONE: usize = usize::MAX;
        let cases = [
            [NONE; 4],
            [5, NONE, NONE, NONE],
            [1, NONE, NONE, NONE],
            [NONE, 4, NONE, NONE],
            [NONE, NONE, 7, NONE],
            [5, NONE, 3, NONE],
            [5, 4, NONE, NONE],
            [3, 4, 4, NONE],
            [NONE, 11, 11, NONE],
            [NONE, NONE, NONE, 2],
            [6, NONE, NONE, 2],
        ];
        for case in cases {
            let serial = run_windows(1, case);
            for threads in [0, 2, 3, 4, 11, 40] {
                assert_eq!(run_windows(threads, case), serial, "{threads} {case:?}");
            }
        }
        let all: Vec<(usize, usize)> = (1..12).map(|i| (i, 10 * i)).collect();
        assert_eq!(run_windows(4, cases[0]), (all, Ok(())));
        assert_eq!(run_windows(4, cases[9]).1, Err(EngineError::Cancelled));
    }
}
