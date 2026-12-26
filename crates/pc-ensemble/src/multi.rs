//! One ensemble on several devices at once (SPEC section 8an-1).
//!
//! The members `0..M` are cut into contiguous chunks. Each device is a [`Lane`] with its own
//! thread, takes chunks from a shared [`Queue`] and writes the part it gets back into one
//! merged [`EnsembleResult`] at the chunk's range ([`EnsembleResult::place`]). The result comes
//! back in the caller's member order, together with the lane that ran every member.
//!
//! A member's bits do not depend on its batch, its neighbours or the launch cuts, so the
//! merged result equals, member by member, the result of a single run on the device that ran
//! that member. The coordinator moves no bit of a member; it only decides which device runs
//! it.
//!
//! The lanes are runners, the shape of [`crate::selftest::Runner`], so a test gives the
//! coordinator fake devices that wait, fail, panic or perturb a bit. [`run_devices`] builds
//! the lanes of real devices from [`run_on`].
//!
//! Scheduling follows weighted factoring: a lane that asks for work gets a share of what is
//! left that is proportional to its measured throughput, down to a floor, and the last
//! members go out in floor-sized chunks so that the lanes finish together (Hummel, Schmidt,
//! Uma and Wein, "Load-sharing in heterogeneous systems via weighted factoring", SPAA 1996;
//! the full citation is unverified, and the scheme is a plan and not a formula whose
//! correctness is cited). The scheme decides only which lane runs a member.
//!
//! Errors, panics and cancellation. The coordinator owns an internal flag that the lanes
//! read. It is raised when the caller's flag is set or when a lane fails, and it never writes
//! the caller's flag, so a failed call leaves that flag as it was. A real error beats
//! [`EnsembleError::Cancelled`], and among real errors the lowest lane index wins. There is no
//! failover and no retry.

use std::ops::Range;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use crate::device::{Backend, DeviceInfo};
use crate::gpu::guard;
use crate::job::{EnsembleError, EnsembleResult, Job, Label, Params, Precision, validate};
use crate::run::run_on;

/// The stack of a lane thread, the size of the ens worker's (8 MiB). The worker's own constant
/// lives in `pc-ffi`, which this crate does not depend on.
pub const LANE_STACK_BYTES: usize = 8 << 20;

/// The floor of [`default_chunk_min`].
pub const CHUNK_MIN_FLOOR: usize = 4096;

/// The most lanes of one call: the lane index of a member is stored in a byte.
pub const MAX_LANES: usize = 255;

/// How often the coordinator looks at the caller's cancel flag while it waits for the lanes.
const POLL: Duration = Duration::from_millis(5);

type PrepareFn<'a> =
    Box<dyn Fn(&Job<'_>, &AtomicBool) -> Result<(), EnsembleError> + Send + Sync + 'a>;
type RunFn<'a> =
    Box<dyn Fn(&Job<'_>, &AtomicBool) -> Result<EnsembleResult, EnsembleError> + Send + Sync + 'a>;

/// One device of a multi-device run.
///
/// `prepare` creates whatever the device keeps between runs (the context and the compiled
/// kernel) from a job of one member and one step, and its result is discarded. `run` runs one
/// job slice and reads the cancel flag it is given.
pub struct Lane<'a> {
    pub device: DeviceInfo,
    prepare: PrepareFn<'a>,
    run: RunFn<'a>,
}

impl<'a> Lane<'a> {
    pub fn new(
        device: DeviceInfo,
        prepare: impl Fn(&Job<'_>, &AtomicBool) -> Result<(), EnsembleError> + Send + Sync + 'a,
        run: impl Fn(&Job<'_>, &AtomicBool) -> Result<EnsembleResult, EnsembleError> + Send + Sync + 'a,
    ) -> Lane<'a> {
        Lane {
            device,
            prepare: Box::new(prepare),
            run: Box::new(run),
        }
    }

    /// The lane of a real device: `prepare` runs the probe job on CUDA and OpenCL, which keep a
    /// context and a kernel between runs, and does nothing on the CPU and Metal. `run` is
    /// [`run_on`].
    pub fn of_device(device: DeviceInfo) -> Lane<'static> {
        let (for_prepare, for_run) = (device.clone(), device.clone());
        Lane::new(
            device,
            move |probe, stop| match for_prepare.backend {
                // The CPU has nothing to build, and Metal keeps no context or pipeline between
                // runs, so a probe run there would only compile a pipeline that is thrown away.
                Backend::Cpu | Backend::Metal => Ok(()),
                Backend::Cuda | Backend::OpenCl => run_on(&for_prepare, probe, stop).map(drop),
            },
            move |sub, stop| run_on(&for_run, sub, stop),
        )
    }

    /// `backend:index`, for example `cuda:0`.
    pub fn tag(&self) -> String {
        format!("{}:{}", self.device.backend.name(), self.device.index)
    }

    /// `backend:index (device name)`.
    fn full_name(&self) -> String {
        format!("{} ({})", self.tag(), self.device.name)
    }

    /// `error` with the device named in front of its text, the variant kept.
    fn named(&self, error: EnsembleError) -> EnsembleError {
        let on = |text: String| format!("on {}: {text}", self.full_name());
        match error {
            EnsembleError::BadJob(m) => EnsembleError::BadJob(on(m)),
            EnsembleError::ToleranceTooTight(m) => EnsembleError::ToleranceTooTight(on(m)),
            EnsembleError::Unsupported(m) => EnsembleError::Unsupported(on(m)),
            EnsembleError::GpuUnavailable(m) => EnsembleError::GpuUnavailable(on(m)),
            EnsembleError::GpuCompile(m) => EnsembleError::GpuCompile(on(m)),
            EnsembleError::GpuLoad(m) => EnsembleError::GpuLoad(on(m)),
            EnsembleError::GpuLaunch(m) => EnsembleError::GpuLaunch(on(m)),
            EnsembleError::GpuTimeout(m) => EnsembleError::GpuTimeout(on(m)),
            EnsembleError::Cancelled => EnsembleError::Cancelled,
        }
    }
}

/// How the members go to the lanes.
#[derive(Clone, Debug, PartialEq)]
pub enum Schedule {
    /// Chunks from the shared queue, sized by weighted factoring.
    Dynamic,
    /// One contiguous block per lane, sized in proportion to these shares ([`static_split`]).
    /// No timing enters the assignment, so the same call gives the same member-to-lane map.
    Static(Vec<f64>),
}

/// What one lane did.
#[derive(Clone, Debug, PartialEq)]
pub struct LaneStats {
    pub members: usize,
    pub chunks: usize,
    /// Seconds inside `Lane::run`, summed over the chunks.
    pub busy_seconds: f64,
}

/// The result of a multi-device run.
#[derive(Clone, Debug)]
pub struct MultiRun {
    /// The merged result in the member order of the job. Its label names the backend, device
    /// and driver of the lowest lane that ran a member.
    pub result: EnsembleResult,
    /// The lane index (position in the lane list) of every member.
    pub ran_on: Vec<u8>,
    pub lanes: Vec<LaneStats>,
}

/// The first guess of the smallest chunk: `max(4096, members / (8 * lanes))`. MG7 decides the
/// value by timing.
pub fn default_chunk_min(members: usize, lanes: usize) -> usize {
    CHUNK_MIN_FLOOR.max(members / (8 * lanes.max(1)))
}

/// The members the lane that asks gets, with `remaining` members left and a smoothed
/// throughput per lane in `weights` (members per second). It is
/// `clamp(ceil(R * w / (2 * sum w)), chunk_min, R)`, and the last `chunk_min * D` members go
/// out in chunks of `chunk_min`.
///
/// A weight that is not finite and positive (a lane that has not finished a chunk yet) counts
/// as the mean of the others, or as 1 when none is known. A `lane` past the list counts the
/// same way.
pub fn next_chunk(remaining: usize, weights: &[f64], lane: usize, chunk_min: usize) -> usize {
    if remaining == 0 {
        return 0;
    }
    let chunk_min = chunk_min.max(1);
    let d = weights.len().max(1);
    if remaining <= chunk_min.saturating_mul(d) {
        return remaining.min(chunk_min);
    }
    let known = |w: f64| w.is_finite() && w > 0.0;
    let (sum, count) = weights
        .iter()
        .filter(|&&w| known(w))
        .fold((0.0, 0usize), |(s, c), &w| (s + w, c + 1));
    let fallback = if count > 0 { sum / count as f64 } else { 1.0 };
    let weight = |i: usize| match weights.get(i) {
        Some(&w) if known(w) => w,
        _ => fallback,
    };
    let total: f64 = (0..d).map(weight).sum();
    let share = remaining as f64 * weight(lane) / (2.0 * total);
    // A NaN or an overflow of the estimate falls to the floor.
    let want = if share.is_finite() {
        share.ceil() as usize
    } else {
        chunk_min
    };
    want.clamp(chunk_min, remaining)
}

/// Cuts `members` into one contiguous block per share, with sizes in proportion to the shares
/// (largest remainder, ties to the lower index). The sizes sum to `members` and each is within
/// one member of its share. A share must be finite and not negative, and they must not all be
/// zero.
pub fn static_split(members: usize, shares: &[f64]) -> Result<Vec<usize>, EnsembleError> {
    let bad = |m: String| EnsembleError::BadJob(format!("static split: {m}"));
    if shares.is_empty() {
        return Err(bad("there are no shares".into()));
    }
    if let Some(s) = shares.iter().find(|s| !(s.is_finite() && **s >= 0.0)) {
        return Err(bad(format!(
            "a share must be finite and not negative, got {s}"
        )));
    }
    // Finite shares can still sum past `f64::MAX`. Then every share is divided by the largest
    // one first, which leaves a sum of at most the share count. Otherwise the divisor is 1.
    let sum: f64 = shares.iter().sum();
    let scale = if sum.is_finite() {
        1.0
    } else {
        shares.iter().copied().fold(0.0, f64::max)
    };
    let shares: Vec<f64> = shares.iter().map(|s| s / scale).collect();
    let total: f64 = shares.iter().sum();
    if !(total.is_finite() && total > 0.0) {
        return Err(bad("the shares must sum to a positive finite number".into()));
    }
    // Divide first: `s / total` is at most 1, so a quota cannot overflow.
    let quota: Vec<f64> = shares.iter().map(|s| s / total * members as f64).collect();
    let mut size: Vec<usize> = quota
        .iter()
        .map(|q| (q.floor() as usize).min(members))
        .collect();
    let mut sum: usize = size.iter().sum();
    // Rounding can put the sum a member or two off; fix it by the fractional parts.
    // How far a block is below (or above) its quota.
    let deficit = |size: &[usize], i: usize| quota[i] - size[i] as f64;
    while sum < members {
        let at = (0..size.len())
            .max_by(|&a, &b| {
                deficit(&size, a)
                    .total_cmp(&deficit(&size, b))
                    .then(b.cmp(&a))
            })
            .unwrap_or(0);
        size[at] += 1;
        sum += 1;
    }
    while sum > members {
        let at = (0..size.len())
            .filter(|&i| size[i] > 0)
            .min_by(|&a, &b| {
                deficit(&size, a)
                    .total_cmp(&deficit(&size, b))
                    .then(a.cmp(&b))
            })
            .unwrap_or(0);
        size[at] -= 1;
        sum -= 1;
    }
    Ok(size)
}

/// A set of indexes below a length, one bit each.
#[derive(Clone, Debug)]
struct Bits {
    words: Vec<u64>,
    len: usize,
}

impl Bits {
    fn new(len: usize) -> Bits {
        Bits {
            words: vec![0; len.div_ceil(64)],
            len,
        }
    }

    fn get(&self, i: usize) -> bool {
        (self.words[i >> 6] >> (i & 63)) & 1 != 0
    }

    fn set(&mut self, i: usize) {
        self.words[i >> 6] |= 1 << (i & 63);
    }

    /// The mask of the bits of word `w` that `range` covers.
    fn mask(range: &Range<usize>, w: usize) -> u64 {
        let (lo, hi) = (w << 6, (w << 6) + 64);
        let from = range.start.max(lo) - lo;
        let to = range.end.min(hi) - lo;
        let upper = if to == 64 { !0 } else { (1u64 << to) - 1 };
        (!0u64 << from) & upper
    }

    /// Sets every bit of `range`. The error is the first index that was set already.
    fn set_range(&mut self, range: Range<usize>) -> Result<(), usize> {
        debug_assert!(range.end <= self.len);
        if range.is_empty() {
            return Ok(());
        }
        let words = (range.start >> 6)..=((range.end - 1) >> 6);
        for w in words.clone() {
            let hit = self.words[w] & Self::mask(&range, w);
            if hit != 0 {
                return Err((w << 6) + hit.trailing_zeros() as usize);
            }
        }
        for w in words {
            self.words[w] |= Self::mask(&range, w);
        }
        Ok(())
    }

    /// The first index below the length that is not set.
    fn first_clear(&self) -> Option<usize> {
        self.words.iter().enumerate().find_map(|(w, &word)| {
            let at = (w << 6) + (!word).trailing_zeros() as usize;
            (!word != 0 && at < self.len).then_some(at)
        })
    }
}

/// Which members a run has written, to check that every member was written exactly once.
#[derive(Clone, Debug)]
pub struct Coverage(Bits);

impl Coverage {
    pub fn new(members: usize) -> Coverage {
        Coverage(Bits::new(members))
    }

    /// Marks `range` as written. Writing a member twice is a [`EnsembleError::BadJob`] "multi-device merge".
    pub fn mark(&mut self, range: Range<usize>) -> Result<(), EnsembleError> {
        if range.end > self.0.len || range.start > range.end {
            return Err(EnsembleError::BadJob(format!(
                "multi-device merge: members {} to {} are not a range of the {} members",
                range.start + 1,
                range.end,
                self.0.len
            )));
        }
        self.0.set_range(range).map_err(|at| {
            EnsembleError::BadJob(format!(
                "multi-device merge: member {} was written twice",
                at + 1
            ))
        })
    }

    /// The first member nothing wrote.
    pub fn first_gap(&self) -> Option<usize> {
        self.0.first_clear()
    }

    /// `Ok` when every member was written, else the coverage error.
    pub fn check(&self) -> Result<(), EnsembleError> {
        match self.first_gap() {
            None => Ok(()),
            Some(at) => Err(EnsembleError::BadJob(format!(
                "multi-device merge: member {} was never written",
                at + 1
            ))),
        }
    }
}

/// The queue of one dynamic run: a cursor over the members and the smoothed throughput of
/// each lane.
///
/// The first chunk of a lane is exactly `chunk_min` members, so every weight after it comes
/// from a measurement. With `members >= lanes * chunk_min` the queue keeps `chunk_min` members
/// back for every lane that has not taken its first chunk, so a lane that is still preparing
/// gets one however fast the others are.
#[derive(Clone, Debug)]
pub struct Queue {
    members: usize,
    cursor: usize,
    chunk_min: usize,
    weights: Vec<f64>,
    started: Bits,
    pending: usize,
    reserve: bool,
}

impl Queue {
    pub fn new(members: usize, lanes: usize, chunk_min: usize) -> Queue {
        let chunk_min = chunk_min.max(1);
        Queue {
            members,
            cursor: 0,
            chunk_min,
            weights: vec![0.0; lanes],
            started: Bits::new(lanes),
            pending: lanes,
            reserve: members >= lanes.saturating_mul(chunk_min),
        }
    }

    /// Members not handed out yet.
    pub fn remaining(&self) -> usize {
        self.members - self.cursor
    }

    /// The next contiguous range for `lane`, or `None` when the lane has nothing to take now.
    /// A lane that gets `None` may still find work later only if it asks again; the run loop
    /// of a lane stops at the first `None`.
    pub fn take(&mut self, lane: usize) -> Option<Range<usize>> {
        let remaining = self.remaining();
        if remaining == 0 {
            return None;
        }
        let first = !self.started.get(lane);
        let size = if first {
            remaining.min(self.chunk_min)
        } else {
            let held_back = if self.reserve {
                self.pending.saturating_mul(self.chunk_min)
            } else {
                0
            };
            let avail = remaining.saturating_sub(held_back);
            let size = next_chunk(avail, &self.weights, lane, self.chunk_min);
            // What is left above the held-back members is smaller than a chunk: it goes to
            // the lanes that still have a first chunk to take, and then to the last chunk.
            if size < self.chunk_min && avail < remaining {
                return None;
            }
            size
        };
        if size == 0 {
            return None;
        }
        if first {
            self.started.set(lane);
            self.pending -= 1;
        }
        let range = self.cursor..self.cursor + size;
        self.cursor += size;
        Some(range)
    }

    /// Records that `lane` ran `members` members in `seconds`, which moves its weight halfway
    /// to the throughput just seen.
    pub fn record(&mut self, lane: usize, members: usize, seconds: f64) {
        let seen = members as f64 / seconds.max(1e-9);
        if let Some(w) = self.weights.get_mut(lane) {
            *w = if *w > 0.0 { 0.5 * (*w + seen) } else { seen };
        }
    }

    /// The weights, 0 for a lane with no measurement yet.
    pub fn weights(&self) -> &[f64] {
        &self.weights
    }
}

/// The job for `range` of `job`: its members, their start states and, when every member has
/// its own, their parameters. A shared parameter set stays whole.
fn slice<'a>(job: &Job<'a>, range: Range<usize>) -> Job<'a> {
    let (n, n_p) = (job.model.n(), job.model.n_p());
    let mut sub = job.clone();
    sub.members = range.len();
    sub.x0 = &job.x0[range.start * n..range.end * n];
    if let Params::PerMember(p) = job.params {
        sub.params = Params::PerMember(&p[range.start * n_p..range.end * n_p]);
    }
    sub
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What the lane threads share.
struct Shared<'a, 'j> {
    job: &'a Job<'j>,
    /// The output times of the job, which every part must carry bit for bit.
    times: Vec<f64>,
    probe: Job<'j>,
    lanes: &'a [Lane<'a>],
    caller: &'a AtomicBool,
    stop: AtomicBool,
    queue: Mutex<Queue>,
    /// The block of each lane of a static run.
    blocks: Option<Vec<Range<usize>>>,
    merge: Mutex<Merge>,
}

/// The merged result, filled by the lanes.
struct Merge {
    head: Option<EnsembleResult>,
    cover: Coverage,
    ran_on: Vec<u8>,
    /// The label of the first part of each lane.
    labels: Vec<Option<Label>>,
}

struct Outcome {
    stats: LaneStats,
    error: Option<EnsembleError>,
}

impl Shared<'_, '_> {
    fn cancelled(&self) -> bool {
        if self.caller.load(Ordering::SeqCst) {
            self.stop.store(true, Ordering::SeqCst);
        }
        self.stop.load(Ordering::SeqCst)
    }

    /// Runs one lane to the end: prepare, then chunks until there are none or the run stops.
    fn run_lane(&self, i: usize) -> Outcome {
        let lane = &self.lanes[i];
        let mut stats = LaneStats {
            members: 0,
            chunks: 0,
            busy_seconds: 0.0,
        };
        let body = guard(|| self.lane_body(i, &mut stats));
        let error = match body {
            Ok(Ok(())) => None,
            Ok(Err(e)) => Some(e),
            Err(text) => Some(EnsembleError::GpuLaunch(format!(
                "panic in lane {}: {text}",
                lane.full_name()
            ))),
        };
        if error.is_some() {
            // The first failure stops the other lanes at their next check.
            self.stop.store(true, Ordering::SeqCst);
        }
        Outcome { stats, error }
    }

    fn lane_body(&self, i: usize, stats: &mut LaneStats) -> Result<(), EnsembleError> {
        let lane = &self.lanes[i];
        if self.cancelled() {
            return Err(EnsembleError::Cancelled);
        }
        (lane.prepare)(&self.probe, &self.stop).map_err(|e| lane.named(e))?;
        match &self.blocks {
            Some(blocks) => {
                let range = blocks[i].clone();
                if !range.is_empty() {
                    if self.cancelled() {
                        return Err(EnsembleError::Cancelled);
                    }
                    self.chunk(i, range, stats)?;
                }
            }
            None => loop {
                if lock(&self.queue).remaining() == 0 {
                    break;
                }
                if self.cancelled() {
                    return Err(EnsembleError::Cancelled);
                }
                let Some(range) = lock(&self.queue).take(i) else {
                    break;
                };
                self.chunk(i, range, stats)?;
            },
        }
        Ok(())
    }

    /// Runs `range` on lane `i` and writes the part into the merged result.
    fn chunk(
        &self,
        i: usize,
        range: Range<usize>,
        stats: &mut LaneStats,
    ) -> Result<(), EnsembleError> {
        let lane = &self.lanes[i];
        let sub = slice(self.job, range.clone());
        let started = Instant::now();
        let part = (lane.run)(&sub, &self.stop).map_err(|e| lane.named(e))?;
        let seconds = started.elapsed().as_secs_f64();
        self.place(i, range.clone(), part)
            .map_err(|e| lane.named(e))?;
        stats.members += range.len();
        stats.chunks += 1;
        stats.busy_seconds += seconds;
        lock(&self.queue).record(i, range.len(), seconds);
        Ok(())
    }

    fn place(
        &self,
        i: usize,
        range: Range<usize>,
        part: EnsembleResult,
    ) -> Result<(), EnsembleError> {
        let job = self.job;
        let mut merge = lock(&self.merge);
        let bad = |m: String| EnsembleError::BadJob(format!("multi-device merge: {m}"));
        if part.label.precision != job.precision || part.label.math != job.math {
            return Err(bad(format!(
                "the lane ran in {} precision with math {}, and the job asks for {} with math {}",
                part.label.precision.name(),
                part.label.math.name(),
                job.precision.name(),
                job.math.name()
            )));
        }
        if part.n != job.model.n() {
            return Err(bad(format!(
                "the lane returned {} states per member, and the model has {}",
                part.n,
                job.model.n()
            )));
        }
        let same_times = part.times.len() == self.times.len()
            && part
                .times
                .iter()
                .zip(&self.times)
                .all(|(a, b)| a.to_bits() == b.to_bits());
        if !same_times {
            return Err(bad(
                "the lane returned other output times than the job has".into()
            ));
        }
        merge.cover.mark(range.clone())?;
        if merge.labels[i].is_none() {
            merge.labels[i] = Some(part.label.clone());
        }
        if merge.head.is_none() {
            merge.head = Some(EnsembleResult::with_members_like(&part, job.members)?);
        }
        if let Some(head) = &mut merge.head {
            head.place(range.clone(), part)?;
        }
        merge.ran_on[range].fill(i as u8);
        Ok(())
    }
}

/// Runs `job` on `lanes` with the default smallest chunk ([`default_chunk_min`]). See
/// [`run_lanes_with`].
pub fn run_lanes(
    job: &Job<'_>,
    lanes: &[Lane<'_>],
    schedule: &Schedule,
    caller_cancel: &AtomicBool,
) -> Result<MultiRun, EnsembleError> {
    run_lanes_with(
        job,
        lanes,
        schedule,
        default_chunk_min(job.members, lanes.len()),
        caller_cancel,
    )
}

/// Runs `job` on the devices of `devices`, one lane each, with [`run_on`].
pub fn run_devices(
    devices: &[DeviceInfo],
    job: &Job<'_>,
    schedule: &Schedule,
    caller_cancel: &AtomicBool,
) -> Result<MultiRun, EnsembleError> {
    let lanes: Vec<Lane<'static>> = devices.iter().cloned().map(Lane::of_device).collect();
    run_lanes(job, &lanes, schedule, caller_cancel)
}

/// Runs `job` on `lanes`, `chunk_min` being the smallest chunk of a dynamic run.
///
/// Every lane runs `prepare` first, in parallel, and joins the queue when its prepare has
/// returned. A flag that is set before the call gives [`EnsembleError::Cancelled`] before any
/// lane runs. The scope of the lane threads ends only when every thread has returned, so no
/// thread outlives the call.
pub fn run_lanes_with(
    job: &Job<'_>,
    lanes: &[Lane<'_>],
    schedule: &Schedule,
    chunk_min: usize,
    caller_cancel: &AtomicBool,
) -> Result<MultiRun, EnsembleError> {
    let bad = |m: String| EnsembleError::BadJob(m);
    let checked = validate(job)?;
    // `validate` has refused an empty sample list.
    let first_time = checked.times[0];
    if lanes.is_empty() {
        return Err(bad("a multi-device run needs at least one lane".into()));
    }
    if lanes.len() > MAX_LANES {
        return Err(bad(format!(
            "a multi-device run takes at most {MAX_LANES} lanes, got {}",
            lanes.len()
        )));
    }
    if chunk_min == 0 {
        return Err(bad("the smallest chunk must be at least 1 member".into()));
    }
    let blocks = match schedule {
        Schedule::Dynamic => None,
        Schedule::Static(shares) => {
            if shares.len() != lanes.len() {
                return Err(bad(format!(
                    "a static schedule has {} shares for {} lanes",
                    shares.len(),
                    lanes.len()
                )));
            }
            let mut at = 0;
            Some(
                static_split(job.members, shares)?
                    .into_iter()
                    .map(|len| {
                        at += len;
                        at - len..at
                    })
                    .collect::<Vec<_>>(),
            )
        }
    };
    if caller_cancel.load(Ordering::SeqCst) {
        return Err(EnsembleError::Cancelled);
    }
    let shared = Shared {
        job,
        times: checked.times,
        probe: probe_of(job, first_time),
        lanes,
        caller: caller_cancel,
        stop: AtomicBool::new(false),
        queue: Mutex::new(Queue::new(job.members, lanes.len(), chunk_min)),
        blocks,
        merge: Mutex::new(Merge {
            head: None,
            cover: Coverage::new(job.members),
            ran_on: vec![0; job.members],
            labels: vec![None; lanes.len()],
        }),
    };
    let outcomes = run_threads(&shared);
    finish(shared, outcomes)
}

/// The job that builds a lane's kernel: the first member for one step, in the precision, math
/// and method of `job`. The kernel text depends on none of what this changes (the member count,
/// the output times and the step limit). It ends at `first`, the first output time of `job`: the
/// whole span as one sample interval can be over the step limit of a job that is valid.
fn probe_of<'j>(job: &Job<'j>, first: f64) -> Job<'j> {
    let mut one = slice(job, 0..1);
    one.output = crate::job::Output::Final;
    one.t1 = first;
    // Single precision refuses a time that moves by a part of the run, and the probe is a
    // much shorter run than the job. It takes the job's times as single numbers, which do not
    // move.
    if job.precision == Precision::Single {
        one.t0 = f64::from(job.t0 as f32);
        one.t1 = f64::from(first as f32);
    }
    one.max_steps = 1;
    one
}

/// How many lane threads have returned, with the condition variable the coordinator waits on.
struct Finished {
    count: Mutex<usize>,
    changed: Condvar,
}

/// Counts a lane thread as finished when it is dropped, also if the body unwinds.
struct Done<'a>(&'a Finished);

impl Drop for Done<'_> {
    fn drop(&mut self) {
        *lock(&self.0.count) += 1;
        self.0.changed.notify_all();
    }
}

/// Starts a named thread per lane, waits for all of them and polls the caller's flag while it
/// waits. The outcomes are in lane order.
fn run_threads(shared: &Shared<'_, '_>) -> Vec<Outcome> {
    let finished = Finished {
        count: Mutex::new(0),
        changed: Condvar::new(),
    };
    // The rayon pool starts its workers on first use, and a thread inherits the name of the one
    // that starts it. Start the pool here, so that its workers are not named after a lane.
    crate::cpu::cpu_threads();
    thread::scope(|scope| {
        let mut started: Vec<(usize, thread::ScopedJoinHandle<'_, Outcome>)> = Vec::new();
        let mut outcomes: Vec<Option<Outcome>> = (0..shared.lanes.len()).map(|_| None).collect();
        for (i, slot) in outcomes.iter_mut().enumerate() {
            let spawned = thread::Builder::new()
                .name(format!("pc-lane-{i}"))
                .stack_size(LANE_STACK_BYTES)
                .spawn_scoped(scope, {
                    let finished = &finished;
                    move || {
                        let _done = Done(finished);
                        shared.run_lane(i)
                    }
                });
            match spawned {
                Ok(handle) => started.push((i, handle)),
                Err(e) => {
                    shared.stop.store(true, Ordering::SeqCst);
                    *slot = Some(Outcome {
                        stats: LaneStats {
                            members: 0,
                            chunks: 0,
                            busy_seconds: 0.0,
                        },
                        error: Some(EnsembleError::GpuLaunch(format!(
                            "could not start the thread of lane {}: {e}",
                            shared.lanes[i].full_name()
                        ))),
                    });
                }
            }
        }
        let mut count = lock(&finished.count);
        while *count < started.len() {
            if shared.caller.load(Ordering::SeqCst) {
                shared.stop.store(true, Ordering::SeqCst);
            }
            count = finished
                .changed
                .wait_timeout(count, POLL)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        drop(count);
        for (i, handle) in started {
            outcomes[i] = Some(handle.join().unwrap_or_else(|_| Outcome {
                stats: LaneStats {
                    members: 0,
                    chunks: 0,
                    busy_seconds: 0.0,
                },
                error: Some(EnsembleError::GpuLaunch(format!(
                    "the thread of lane {} ended in a panic",
                    shared.lanes[i].full_name()
                ))),
            }));
        }
        outcomes.into_iter().flatten().collect()
    })
}

/// Picks the error of the run or builds its result.
fn finish(shared: Shared<'_, '_>, outcomes: Vec<Outcome>) -> Result<MultiRun, EnsembleError> {
    let caller_set = shared.caller.load(Ordering::SeqCst);
    let merge = shared
        .merge
        .into_inner()
        .unwrap_or_else(PoisonError::into_inner);
    // A real error beats a cancel, and the lowest lane wins among real errors.
    let mut cancelled = caller_set && merge.cover.first_gap().is_some();
    let mut real = None;
    let mut lanes = Vec::with_capacity(outcomes.len());
    for o in outcomes {
        match o.error {
            Some(EnsembleError::Cancelled) => cancelled = true,
            Some(e) if real.is_none() => real = Some(e),
            _ => {}
        }
        lanes.push(o.stats);
    }
    if let Some(e) = real {
        return Err(e);
    }
    if cancelled {
        return Err(EnsembleError::Cancelled);
    }
    merge.cover.check()?;
    let Some(mut result) = merge.head else {
        return Err(EnsembleError::BadJob(
            "multi-device merge: no lane returned a part".into(),
        ));
    };
    // The label names a device that did not depend on timing: the lowest lane that ran.
    if let Some(label) = merge.labels.iter().flatten().next() {
        result.label.backend = label.backend.clone();
        result.label.device = label.device.clone();
        result.label.driver = label.driver.clone();
    }
    Ok(MultiRun {
        result,
        ran_on: merge.ran_on,
        lanes,
    })
}
