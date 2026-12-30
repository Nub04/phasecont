//! The coordinator of several devices, with fake devices (SPEC section 8an-1, MG1).
//!
//! No GPU is needed: a lane is a runner, and these tests give it CPU runs that wait, fail,
//! panic or move one bit. The threaded tests check correctness only; the chunk order a test
//! relies on is scripted with gates and barriers, not with sleeps. Every test takes `serial()`,
//! because the thread count and the allocator counters are process-wide.

mod common;

use std::alloc::{GlobalAlloc, Layout, System};
use std::ops::Range;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Barrier, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use common::*;
use pc_ensemble::cpu::run_cpu_lanes;
use pc_ensemble::device::{Backend, DeviceInfo, list_devices};
use pc_ensemble::multi::{
    Coverage, Lane, MultiRun, Queue, Schedule, default_chunk_min, next_chunk, run_devices,
    run_lanes, run_lanes_with, static_split,
};
use pc_ensemble::{
    EnsembleError, EnsembleResult, Job, Math, Method, Output, Params, Precision, run_cpu,
};
use proptest::prelude::*;

// ---------------------------------------------------------------------------------------
// Process-wide state

static LOCK: Mutex<()> = Mutex::new(());

fn serial() -> MutexGuard<'static, ()> {
    LOCK.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Counts the allocations of two exact sizes and follows the buffers of the parts, for test 12.
struct Counting;

static WATCH: AtomicUsize = AtomicUsize::new(0);
static EXACT: AtomicUsize = AtomicUsize::new(0);
static WATCH_2: AtomicUsize = AtomicUsize::new(0);
static EXACT_2: AtomicUsize = AtomicUsize::new(0);

fn note(size: usize) {
    let watch = WATCH.load(Ordering::Relaxed);
    if watch != 0 && size == watch {
        EXACT.fetch_add(1, Ordering::Relaxed);
    }
    let watch = WATCH_2.load(Ordering::Relaxed);
    if watch != 0 && size == watch {
        EXACT_2.fetch_add(1, Ordering::Relaxed);
    }
}

/// The parts that are alive, from the moment a runner builds one to the moment its state
/// buffer is freed. The allocator tells when that is, so the coordinator needs no counter of
/// its own. A part is known by the address of its `states` buffer.
const PART_SLOTS: usize = 16;
static PART_TRACKING: AtomicBool = AtomicBool::new(false);
static PART_ADDRS: [AtomicUsize; PART_SLOTS] = [const { AtomicUsize::new(0) }; PART_SLOTS];
static PARTS_ALIVE: AtomicUsize = AtomicUsize::new(0);
static PARTS_PEAK: AtomicUsize = AtomicUsize::new(0);
static PARTS_UNTRACKED: AtomicUsize = AtomicUsize::new(0);

/// Called by a fake runner when it has built `part`.
fn part_built(part: &EnsembleResult) {
    if !PART_TRACKING.load(Ordering::SeqCst) {
        return;
    }
    let addr = part.states.as_ptr() as usize;
    let slot = PART_ADDRS.iter().find(|s| {
        s.compare_exchange(0, addr, Ordering::SeqCst, Ordering::SeqCst)
            .is_ok()
    });
    if slot.is_none() {
        PARTS_UNTRACKED.fetch_add(1, Ordering::SeqCst);
        return;
    }
    let alive = PARTS_ALIVE.fetch_add(1, Ordering::SeqCst) + 1;
    PARTS_PEAK.fetch_max(alive, Ordering::SeqCst);
}

/// Called by the allocator on every free. A scan of a few atomics, and only while a test
/// follows the parts.
fn buffer_freed(addr: usize) {
    if PART_TRACKING.load(Ordering::Relaxed) {
        for slot in &PART_ADDRS {
            if slot
                .compare_exchange(addr, 0, Ordering::SeqCst, Ordering::SeqCst)
                .is_ok()
            {
                PARTS_ALIVE.fetch_sub(1, Ordering::SeqCst);
                break;
            }
        }
    }
}

// SAFETY: every method forwards to the system allocator with the arguments it got.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        note(layout.size());
        unsafe { System.alloc(layout) }
    }
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        note(layout.size());
        unsafe { System.alloc_zeroed(layout) }
    }
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        buffer_freed(ptr as usize);
        unsafe { System.dealloc(ptr, layout) }
    }
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        note(new_size);
        unsafe { System.realloc(ptr, layout, new_size) }
    }
}

#[global_allocator]
static ALLOCATOR: Counting = Counting;

// ---------------------------------------------------------------------------------------
// Fake devices

fn dev(backend: Backend, index: usize) -> DeviceInfo {
    DeviceInfo {
        backend,
        index,
        name: format!("fake {index}"),
        driver: "fake".into(),
        fp32: true,
        fp64: true,
        memory_bytes: None,
    }
}

/// How many fake lane closures (prepare or run) are executing right now, over all lanes. A
/// drop guard counts a closure from its entry to its exit, also when it panics, so a lane
/// thread that is still inside one after the call returned shows here on every OS.
static IN_LANE: AtomicUsize = AtomicUsize::new(0);

struct InLane;

impl InLane {
    fn enter() -> InLane {
        IN_LANE.fetch_add(1, Ordering::SeqCst);
        InLane
    }
}

impl Drop for InLane {
    fn drop(&mut self) {
        IN_LANE.fetch_sub(1, Ordering::SeqCst);
    }
}

/// `Lane::new` with the closures counted in `IN_LANE`. Every lane of these tests is built here.
fn fake_lane<'a>(
    device: DeviceInfo,
    prepare: impl Fn(&Job<'_>, &AtomicBool) -> Result<(), EnsembleError> + Send + Sync + 'a,
    run: impl Fn(&Job<'_>, &AtomicBool) -> Result<EnsembleResult, EnsembleError> + Send + Sync + 'a,
) -> Lane<'a> {
    Lane::new(
        device,
        move |probe, stop| {
            let _in = InLane::enter();
            prepare(probe, stop)
        },
        move |sub, stop| {
            let _in = InLane::enter();
            run(sub, stop)
        },
    )
}

/// A lane that runs the CPU backend with its own launch length and group size.
fn cpu_lane<'a>(index: usize, steps_per_launch: u64, lanes: usize) -> Lane<'a> {
    fake_lane(
        dev(Backend::Cpu, index),
        |_, _| Ok(()),
        move |job, cancel| run_cpu_lanes(job, steps_per_launch, cancel, lanes),
    )
}

/// A lane whose runner is `run`, with a prepare that does nothing.
fn lane_of<'a>(
    index: usize,
    run: impl Fn(&Job<'_>, &AtomicBool) -> Result<EnsembleResult, EnsembleError> + Send + Sync + 'a,
) -> Lane<'a> {
    fake_lane(dev(Backend::Cpu, index), |_, _| Ok(()), run)
}

fn plain(job: &Job<'_>, cancel: &AtomicBool) -> Result<EnsembleResult, EnsembleError> {
    run_cpu(job, 1 << 16, cancel)
}

/// Waits until `flag` is set, with a time-out.
fn wait_for(flag: &AtomicBool) {
    let end = Instant::now() + Duration::from_secs(20);
    while !flag.load(Ordering::SeqCst) {
        assert!(Instant::now() < end, "the flag was never set");
        std::thread::sleep(Duration::from_millis(1));
    }
}

/// Waits until `stop` is set (a lane that is held in a chunk), with a time-out.
fn hold_until(stop: &AtomicBool) {
    let end = Instant::now() + Duration::from_secs(20);
    while !stop.load(Ordering::SeqCst) {
        assert!(Instant::now() < end, "the run was never stopped");
        std::thread::sleep(Duration::from_millis(1));
    }
}

// ---------------------------------------------------------------------------------------
// Jobs

/// Start states that stay in the basin of Van der Pol, from integer arithmetic only.
fn x0s(members: usize) -> Vec<f64> {
    (0..members)
        .flat_map(|i| {
            let a = (i * 7919 % 1000) as f64 / 1000.0;
            let b = (i * 104_729 % 1000) as f64 / 1000.0;
            [0.5 + 1.5 * a, -1.0 + 2.0 * b]
        })
        .collect()
}

fn mus(members: usize) -> Vec<f64> {
    (0..members)
        .map(|i| 0.2 + 1.8 * ((i * 6007 % 997) as f64 / 997.0))
        .collect()
}

fn same(a: &EnsembleResult, b: &EnsembleResult, what: &str) {
    assert_eq!(a.n, b.n, "{what}");
    assert_eq!(a.members, b.members, "{what}");
    assert_eq!(bits(&a.times), bits(&b.times), "{what}: times");
    assert_eq!(bits(&a.states), bits(&b.states), "{what}: states");
    assert_eq!(a.status, b.status, "{what}: status");
    assert_eq!(bits(&a.t_reached), bits(&b.t_reached), "{what}: t_reached");
    assert_eq!(a.accepted, b.accepted, "{what}: accepted");
    assert_eq!(a.rejected, b.rejected, "{what}: rejected");
}

/// The lane closures still running (`IN_LANE`, on every OS), plus on Linux the threads named
/// `pc-lane-*` that are alive. The count is 0 when no lane thread outlives the call.
///
/// The `/proc` part is an extra check that only Linux has, and it also sees a lane thread that
/// is past its last closure. A joined thread can show in `/proc` for a moment after its `join`
/// returns, so it waits up to 2 s for that count to reach 0; a thread that outlives the call
/// stays in the count.
fn live_lane_threads() -> usize {
    IN_LANE.load(Ordering::SeqCst) + proc_lane_threads()
}

#[cfg(target_os = "linux")]
fn proc_lane_threads() -> usize {
    let count = || {
        let names = std::fs::read_dir("/proc/self/task")
            .expect("read /proc/self/task")
            .filter_map(|e| std::fs::read_to_string(e.ok()?.path().join("comm")).ok());
        names.filter(|n| n.starts_with("pc-lane-")).count()
    };
    let end = Instant::now() + Duration::from_secs(2);
    loop {
        let n = count();
        if n == 0 || Instant::now() > end {
            return n;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

#[cfg(not(target_os = "linux"))]
fn proc_lane_threads() -> usize {
    0
}

/// What a prepare saw: members, per-member parameter values, precision, math and step limit.
type Probe = (usize, usize, Precision, Math, u32);

fn run_ok(job: &Job<'_>, lanes: &[Lane<'_>], schedule: &Schedule, chunk_min: usize) -> MultiRun {
    let r = run_lanes_with(job, lanes, schedule, chunk_min, &AtomicBool::new(false))
        .expect("multi run");
    assert_eq!(
        IN_LANE.load(Ordering::SeqCst),
        0,
        "a lane closure was still running when the call returned"
    );
    r
}

// ---------------------------------------------------------------------------------------
// 1. Equal to one device, bit for bit

#[test]
fn three_lanes_give_the_bits_of_one_run() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 10_007;
    let x0 = x0s(members);
    let mu = mus(members);
    for precision in [Precision::Single, Precision::Double] {
        let dp5 = match precision {
            Precision::Single => DP5_SINGLE,
            Precision::Double => DP5_STD,
        };
        for method in [Method::Rk4 { dt: 0.02 }, dp5] {
            for per_member in [false, true] {
                for samples in [false, true] {
                    let mut j = job(&m, members, &x0, &[1.5], 1.0, method, precision);
                    if per_member {
                        j.params = Params::PerMember(&mu);
                    }
                    if samples {
                        j.output = Output::Samples(vec![0.25, 0.5, 0.75, 1.0]);
                    }
                    let what =
                        format!("{precision:?} {method:?} per_member {per_member} {samples}");
                    let whole = run_cpu(&j, 1 << 16, &NO_CANCEL()).unwrap();
                    let lanes = [
                        cpu_lane(0, 16, 1),
                        cpu_lane(1, 65_536, 4),
                        cpu_lane(2, u64::MAX, 2),
                    ];
                    let r = run_ok(&j, &lanes, &Schedule::Dynamic, 700);
                    same(&r.result, &whole, &what);
                    assert_eq!(r.result.label, whole.label, "{what}");
                    assert_eq!(r.ran_on.len(), members, "{what}");
                    assert!(r.lanes.iter().all(|l| l.chunks >= 1), "{what}");
                }
            }
        }
    }
}

#[test]
fn the_default_chunk_size_and_the_static_split_give_the_same_bits() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 10_007;
    let x0 = x0s(members);
    let j = job(
        &m,
        members,
        &x0,
        &[1.5],
        1.0,
        Method::Rk4 { dt: 0.02 },
        Precision::Double,
    );
    let whole = run_cpu(&j, 1 << 16, &NO_CANCEL()).unwrap();
    let lanes = [cpu_lane(0, 16, 1), cpu_lane(1, u64::MAX, 4)];
    let default = run_lanes(&j, &lanes, &Schedule::Dynamic, &NO_CANCEL()).unwrap();
    same(&default.result, &whole, "default chunk");
    let fixed = run_lanes(&j, &lanes, &Schedule::Static(vec![1.0, 3.0]), &NO_CANCEL()).unwrap();
    same(&fixed.result, &whole, "static 1:3");
    // 1:3 of 10,007 members: 2,501.75 and 7,505.25, so 2,502 and 7,505.
    assert_eq!(fixed.lanes[0].members, 2502);
    assert_eq!(fixed.lanes[1].members, 7505);
    assert!(fixed.ran_on[..2502].iter().all(|&l| l == 0));
    assert!(fixed.ran_on[2502..].iter().all(|&l| l == 1));
    // One member on one lane is one chunk of the whole job.
    let one = run_lanes(&j, &lanes[..1], &Schedule::Dynamic, &NO_CANCEL()).unwrap();
    same(&one.result, &whole, "one lane");
}

// ---------------------------------------------------------------------------------------
// 2. Closed form, unchanged limits

#[test]
fn the_merged_result_meets_the_closed_form_limits_of_the_self_test() {
    let _g = serial();
    let members = 240;
    let scaled = |got: f64, exact: f64| (got - exact).abs() / (1.0 + exact.abs());
    for precision in [Precision::Single, Precision::Double] {
        // The methods and limits of `analytic-rk4` and `analytic-dp5` in `selftest.rs`.
        let rk4 = (
            Method::Rk4 { dt: 0.01 },
            match precision {
                Precision::Single => 1e-5,
                Precision::Double => 1e-9,
            },
        );
        let dp5 = match precision {
            Precision::Single => (DP5_SINGLE, 1e-3),
            Precision::Double => (
                Method::Dp5 {
                    rtol: 1e-9,
                    atol: 1e-11,
                    hmax: f64::INFINITY,
                },
                1e-8,
            ),
        };
        for (method, limit) in [rk4, dp5] {
            let lanes = [
                cpu_lane(0, 16, 1),
                cpu_lane(1, 65_536, 4),
                cpu_lane(2, u64::MAX, 2),
            ];
            // Decay with one rate per member.
            let m = build_model(DECAY);
            let a: Vec<f64> = (0..members)
                .map(|i| 0.6 + 0.7 * i as f64 / (members - 1) as f64)
                .collect();
            let x0: Vec<f64> = (0..members)
                .map(|i| 0.1 + 0.8 * (i % 10) as f64 / 9.0)
                .collect();
            let mut j = job(&m, members, &x0, &[0.0], 1.0, method, precision);
            j.params = Params::PerMember(&a);
            let r = run_ok(&j, &lanes, &Schedule::Dynamic, 16);
            let worst = (0..members)
                .map(|i| {
                    let exact = x0[i] * pc_ir::hostmath::exp(-a[i]);
                    scaled(r.result.state(i, 0)[0], exact)
                })
                .fold(0.0, f64::max);
            assert!(
                worst <= limit,
                "decay {precision:?} {method:?}: {worst:e} > {limit:e}"
            );

            // The harmonic oscillator over one period.
            let m = build_model(OSC);
            let x0: Vec<f64> = (0..members)
                .flat_map(|i| [0.1 + 0.8 * (i % 8) as f64 / 7.0, 0.2 + 0.1 * (i % 5) as f64])
                .collect();
            let t1 = std::f64::consts::TAU;
            let j = job(&m, members, &x0, &[], t1, method, precision);
            let r = run_ok(&j, &lanes, &Schedule::Dynamic, 16);
            let worst = (0..members)
                .flat_map(|i| {
                    let (x, v) = (x0[2 * i], x0[2 * i + 1]);
                    let exact = [x * t1.cos() + v * t1.sin(), v * t1.cos() - x * t1.sin()];
                    let got = r.result.state(i, 0);
                    [scaled(got[0], exact[0]), scaled(got[1], exact[1])]
                })
                .fold(0.0, f64::max);
            assert!(
                worst <= limit,
                "osc {precision:?} {method:?}: {worst:e} > {limit:e}"
            );

            // Logistic growth.
            let m = build_model(LOGISTIC);
            let x0: Vec<f64> = (0..members)
                .map(|i| 0.1 + 0.8 * (i % 9) as f64 / 8.0)
                .collect();
            let j = job(&m, members, &x0, &[], 2.0, method, precision);
            let r = run_ok(&j, &lanes, &Schedule::Dynamic, 16);
            let worst = (0..members)
                .map(|i| {
                    let e = pc_ir::hostmath::exp(2.0);
                    let exact = x0[i] * e / (1.0 - x0[i] + x0[i] * e);
                    scaled(r.result.state(i, 0)[0], exact)
                })
                .fold(0.0, f64::max);
            assert!(
                worst <= limit,
                "logistic {precision:?} {method:?}: {worst:e} > {limit:e}"
            );
        }
    }
}

// ---------------------------------------------------------------------------------------
// 3. Chunker properties

/// Takes every chunk of a queue in the order `order` asks for them (lane = value mod D).
fn drain(
    members: usize,
    d: usize,
    chunk_min: usize,
    weights: &[f64],
    order: &[usize],
) -> Vec<Range<usize>> {
    let mut q = Queue::new(members, d, chunk_min);
    // Give each lane its measured weight, the way a run does after a chunk.
    for (lane, &w) in weights.iter().enumerate() {
        if w > 0.0 {
            q.record(lane, 1000, 1000.0 / w);
        }
    }
    let mut out = Vec::new();
    let mut k = 0;
    let mut idle = 0;
    while q.remaining() > 0 {
        // The lanes ask in the scripted order first and in turn after it, so every lane asks.
        let lane = if k < order.len() { order[k] % d } else { k % d };
        k += 1;
        match q.take(lane) {
            Some(r) => {
                idle = 0;
                out.push(r);
            }
            None => {
                idle += 1;
                // Every lane that can take something has been asked and none could: the rest
                // is held for a lane that has not asked yet, which cannot happen here.
                assert!(
                    idle <= 4 * d + order.len(),
                    "stuck with {} left",
                    q.remaining()
                );
            }
        }
    }
    out
}

proptest! {
    #![proptest_config(ProptestConfig { cases: 300, ..ProptestConfig::default() })]

    #[test]
    fn chunks_are_disjoint_cover_the_members_and_stay_above_the_floor(
        members in 1usize..200_000,
        d in 1usize..6,
        chunk_min in 1usize..5000,
        weights in proptest::collection::vec(0.0f64..1000.0, 1..6),
        order in proptest::collection::vec(0usize..6, 1..40),
    ) {
        let _g = serial();
        let weights: Vec<f64> = (0..d).map(|i| weights[i % weights.len()]).collect();
        let chunks = drain(members, d, chunk_min, &weights, &order);
        let mut at = 0;
        for (i, c) in chunks.iter().enumerate() {
            prop_assert_eq!(c.start, at, "chunk {} is not contiguous", i);
            prop_assert!(!c.is_empty());
            at = c.end;
            if i + 1 < chunks.len() {
                prop_assert!(c.len() >= chunk_min, "chunk {} has {} < {}", i, c.len(), chunk_min);
            }
        }
        prop_assert_eq!(at, members);
        // The pure function never exceeds what is left.
        for remaining in [0, 1, chunk_min, members] {
            for lane in 0..d {
                let c = next_chunk(remaining, &weights, lane, chunk_min);
                prop_assert!(c <= remaining);
                prop_assert!(remaining == 0 || c >= 1);
                prop_assert!(c >= chunk_min.min(remaining));
            }
        }
    }

    #[test]
    fn the_static_split_sums_to_the_members_and_each_block_is_within_one_of_its_share(
        members in 0usize..5_000_000,
        shares in proptest::collection::vec(0.0f64..100.0, 1..8),
    ) {
        let _g = serial();
        prop_assume!(shares.iter().sum::<f64>() > 1e-6);
        let sizes = static_split(members, &shares).unwrap();
        prop_assert_eq!(sizes.len(), shares.len());
        prop_assert_eq!(sizes.iter().sum::<usize>(), members);
        let total: f64 = shares.iter().sum();
        for (s, share) in sizes.iter().zip(&shares) {
            let quota = members as f64 * share / total;
            prop_assert!((*s as f64 - quota).abs() < 1.0 + 1e-6, "{} vs {}", s, quota);
        }
    }
}

#[test]
fn the_static_split_refuses_shares_it_cannot_cut() {
    let _g = serial();
    for shares in [
        vec![],
        vec![0.0, 0.0],
        vec![1.0, -1.0],
        vec![1.0, f64::NAN],
        vec![f64::INFINITY],
    ] {
        assert!(
            matches!(static_split(10, &shares), Err(EnsembleError::BadJob(_))),
            "{shares:?}"
        );
    }
    assert_eq!(static_split(10, &[1.0, 1.0]).unwrap(), [5, 5]);
    assert_eq!(static_split(11, &[1.0, 1.0]).unwrap(), [6, 5]);
    assert_eq!(static_split(7, &[0.0, 1.0, 0.0]).unwrap(), [0, 7, 0]);
    assert_eq!(static_split(0, &[1.0, 2.0]).unwrap(), [0, 0]);
}

#[test]
fn the_static_split_cuts_finite_shares_whose_sum_overflows() {
    let _g = serial();
    // Each share is finite, but their sum is past `f64::MAX`.
    assert_eq!(static_split(10, &[1e308, 1e308]).unwrap(), [5, 5]);
    assert_eq!(static_split(11, &[1e308, 1e308]).unwrap(), [6, 5]);
    assert_eq!(
        static_split(9, &[f64::MAX, f64::MAX, f64::MAX]).unwrap(),
        [3, 3, 3]
    );
    // The proportion survives the rescale: 1:3 of 8 members.
    assert_eq!(static_split(8, &[0.5e308, 1.5e308]).unwrap(), [2, 6]);
    assert_eq!(static_split(8, &[f64::MAX, 0.0]).unwrap(), [8, 0]);
}

#[test]
fn the_chunk_rule_matches_its_formula() {
    let _g = serial();
    // clamp(ceil(R w / (2 sum w)), floor, R) while more than floor * D members are left.
    assert_eq!(next_chunk(10_000, &[1.0, 3.0], 1, 100), 3750);
    assert_eq!(next_chunk(10_000, &[1.0, 3.0], 0, 100), 1250);
    // The floor.
    assert_eq!(next_chunk(10_000, &[1.0, 1000.0], 0, 100), 100);
    // The last floor * D members go out in floor-sized chunks.
    assert_eq!(next_chunk(200, &[1.0, 3.0], 1, 100), 100);
    assert_eq!(next_chunk(150, &[1.0, 3.0], 1, 100), 100);
    assert_eq!(next_chunk(60, &[1.0, 3.0], 1, 100), 60);
    assert_eq!(next_chunk(0, &[1.0], 0, 100), 0);
    // A lane with no weight yet counts as the mean of the others.
    assert_eq!(next_chunk(10_000, &[0.0, 2.0], 0, 100), 2500);
    assert_eq!(next_chunk(10_000, &[0.0, 0.0], 1, 100), 2500);
    assert_eq!(default_chunk_min(1000, 2), 4096);
    assert_eq!(default_chunk_min(10_000_000, 2), 625_000);
}

// ---------------------------------------------------------------------------------------
// 4. Balance in a discrete-event simulation

/// Runs the queue with simulated time: the lane that is free first asks, and a lane that
/// takes `r` members is busy for `cost(r) / rate`. Returns (members, finish time) per lane and
/// the first chunk of each lane.
fn simulate(
    members: usize,
    rates: &[f64],
    chunk_min: usize,
    cost: impl Fn(Range<usize>) -> f64,
) -> (Vec<usize>, Vec<f64>, Vec<usize>) {
    let d = rates.len();
    let mut q = Queue::new(members, d, chunk_min);
    let mut free_at = vec![0.0f64; d];
    let mut got = vec![0usize; d];
    let mut first = vec![0usize; d];
    let mut done = vec![false; d];
    while q.remaining() > 0 && done.iter().any(|d| !d) {
        // The free lane that is free soonest, the lower index first.
        let lane = (0..d)
            .filter(|&l| !done[l])
            .min_by(|&a, &b| free_at[a].total_cmp(&free_at[b]).then(a.cmp(&b)))
            .unwrap();
        match q.take(lane) {
            None => done[lane] = true,
            Some(r) => {
                if got[lane] == 0 {
                    first[lane] = r.len();
                }
                let seconds = cost(r.clone()) / rates[lane];
                got[lane] += r.len();
                free_at[lane] += seconds;
                q.record(lane, r.len(), seconds);
            }
        }
    }
    (got, free_at, first)
}

#[test]
fn simulated_lanes_finish_together_in_proportion_to_their_rates() {
    let _g = serial();
    let members = 1_000_000;
    let chunk_min = 4096;
    for rates in [
        vec![1.0, 3.0, 6.0],
        vec![1.0, 1.0],
        vec![5.0, 1.0],
        vec![1.0, 2.0, 3.0, 4.0],
    ] {
        let (got, finish, first) = simulate(members, &rates, chunk_min, |r| r.len() as f64);
        let total: f64 = rates.iter().sum();
        assert_eq!(got.iter().sum::<usize>(), members, "{rates:?}");
        assert!(
            first.iter().all(|&f| f == chunk_min),
            "{rates:?}: {first:?}"
        );
        for (l, (&g, &rate)) in got.iter().zip(&rates).enumerate() {
            let want = members as f64 * rate / total;
            assert!(
                (g as f64 - want).abs() <= 0.15 * want,
                "{rates:?} lane {l}: {g} members, {want:.0} expected"
            );
        }
        let slowest = rates.iter().cloned().fold(f64::INFINITY, f64::min);
        let (lo, hi) = (
            finish.iter().cloned().fold(f64::INFINITY, f64::min),
            finish.iter().cloned().fold(0.0, f64::max),
        );
        assert!(
            hi - lo <= chunk_min as f64 / slowest,
            "{rates:?}: finish times {lo} to {hi}, one floor chunk of the slowest lane is {}",
            chunk_min as f64 / slowest
        );
        assert!(hi <= 1.15 * members as f64 / total, "{rates:?}: wall {hi}");
    }
}

#[test]
fn a_cost_that_grows_with_the_member_index_is_balanced_by_the_tail() {
    let _g = serial();
    let members = 1_000_000;
    let chunk_min = 4096;
    // Member i costs 1 + 2 i / M: the last member costs three times the first.
    let cost = |r: Range<usize>| {
        let (a, b) = (r.start as f64, r.end as f64);
        (b - a) + (b * b - a * a) / members as f64
    };
    let total_cost = cost(0..members);
    for rates in [vec![1.0, 3.0, 6.0], vec![1.0, 1.0]] {
        let (got, finish, first) = simulate(members, &rates, chunk_min, cost);
        assert_eq!(got.iter().sum::<usize>(), members, "{rates:?}");
        assert!(first.iter().all(|&f| f == chunk_min), "{rates:?}");
        let sum: f64 = rates.iter().sum();
        let hi = finish.iter().cloned().fold(0.0, f64::max);
        assert!(
            hi <= 1.15 * total_cost / sum,
            "{rates:?}: wall {hi} for {}",
            total_cost / sum
        );
    }
}

// ---------------------------------------------------------------------------------------
// 5. An error beats Cancelled and names the device

fn small_job<'a>(m: &'a pc_ir::IrModel, x0: &'a [f64], members: usize) -> Job<'a> {
    job(
        m,
        members,
        x0,
        &[1.5],
        0.5,
        Method::Rk4 { dt: 0.05 },
        Precision::Double,
    )
}

#[test]
fn a_lane_error_names_the_device_stops_the_others_and_leaves_no_thread() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 100;
    let x0 = x0s(members);
    let j = small_job(&m, &x0, members);
    let flag = AtomicBool::new(false);
    let chunks = [AtomicUsize::new(0), AtomicUsize::new(0)];
    let held = AtomicBool::new(false);
    let lanes = [
        // Lane 0 is held in its first chunk until the run stops.
        lane_of(0, |job, stop| {
            chunks[0].fetch_add(1, Ordering::SeqCst);
            held.store(true, Ordering::SeqCst);
            hold_until(stop);
            plain(job, stop).and(Err(EnsembleError::Cancelled))
        }),
        // Lane 1 fails on its second chunk.
        lane_of(1, |job, stop| {
            if chunks[1].fetch_add(1, Ordering::SeqCst) == 1 {
                // Fail only while lane 0 is held in its first chunk.
                wait_for(&held);
                return Err(EnsembleError::GpuLaunch("device lost".into()));
            }
            plain(job, stop)
        }),
    ];
    let err = run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &flag).unwrap_err();
    match &err {
        EnsembleError::GpuLaunch(t) => {
            assert!(t.starts_with("on cpu:1 (fake 1): "), "{t}");
            assert!(t.contains("device lost"), "{t}");
        }
        other => panic!("expected GpuLaunch, got {other:?}"),
    }
    assert_eq!(
        chunks[0].load(Ordering::SeqCst),
        1,
        "lane 0 started no second chunk"
    );
    assert!(chunks[1].load(Ordering::SeqCst) >= 2);
    assert!(
        !flag.load(Ordering::SeqCst),
        "the caller's flag was written"
    );
    assert_eq!(live_lane_threads(), 0, "a lane thread outlived the call");
}

#[test]
fn the_lowest_lane_wins_when_two_lanes_fail_together() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(50);
    let j = small_job(&m, &x0, 50);
    for _ in 0..200 {
        let both = Barrier::new(2);
        let lanes = [
            lane_of(0, |_, _| {
                both.wait();
                Err(EnsembleError::GpuTimeout("watchdog".into()))
            }),
            lane_of(1, |_, _| {
                both.wait();
                Err(EnsembleError::GpuLaunch("lost".into()))
            }),
        ];
        match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &NO_CANCEL()) {
            Err(EnsembleError::GpuTimeout(t)) => {
                assert!(t.starts_with("on cpu:0 (fake 0): "), "{t}")
            }
            other => panic!("expected the error of lane 0, got {other:?}"),
        }
    }
}

#[test]
fn a_failing_prepare_is_handled_like_a_failing_chunk() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(50);
    let j = small_job(&m, &x0, 50);
    // Lane 0 waits in prepare until the run stops; lane 1 fails to compile.
    let lanes = [
        fake_lane(
            dev(Backend::Cpu, 0),
            |_, stop| {
                hold_until(stop);
                Ok(())
            },
            plain,
        ),
        fake_lane(
            dev(Backend::Cpu, 1),
            |_, _| Err(EnsembleError::GpuCompile("bad kernel".into())),
            plain,
        ),
    ];
    match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &NO_CANCEL()) {
        Err(EnsembleError::GpuCompile(t)) => {
            assert!(
                t.starts_with("on cpu:1 (fake 1): ") && t.contains("bad kernel"),
                "{t}"
            )
        }
        other => panic!("expected GpuCompile, got {other:?}"),
    }
    // Two prepares that fail together: the lower lane.
    for _ in 0..50 {
        let both = Barrier::new(2);
        let lanes = [
            fake_lane(
                dev(Backend::Cpu, 0),
                |_, _| {
                    both.wait();
                    Err(EnsembleError::GpuUnavailable("no driver".into()))
                },
                plain,
            ),
            fake_lane(
                dev(Backend::Cpu, 1),
                |_, _| {
                    both.wait();
                    Err(EnsembleError::GpuCompile("bad".into()))
                },
                plain,
            ),
        ];
        match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &NO_CANCEL()) {
            Err(EnsembleError::GpuUnavailable(t)) => assert!(t.starts_with("on cpu:0 "), "{t}"),
            other => panic!("expected the error of lane 0, got {other:?}"),
        }
    }
}

// ---------------------------------------------------------------------------------------
// 6. Panic

#[test]
fn a_panic_in_a_lane_is_a_launch_error_and_the_next_call_runs() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 100;
    let x0 = x0s(members);
    let j = small_job(&m, &x0, members);
    let flag = AtomicBool::new(false);
    let seen_stop = AtomicBool::new(false);
    let held = AtomicBool::new(false);
    let lanes = [
        lane_of(0, |job, stop| {
            held.store(true, Ordering::SeqCst);
            hold_until(stop);
            seen_stop.store(true, Ordering::SeqCst);
            plain(job, stop).and(Err(EnsembleError::Cancelled))
        }),
        lane_of(1, |_, _| {
            wait_for(&held);
            panic!("boom in the runner")
        }),
    ];
    match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &flag) {
        Err(EnsembleError::GpuLaunch(t)) => {
            assert!(t.starts_with("panic in lane cpu:1 (fake 1): "), "{t}");
            assert!(t.contains("boom in the runner"), "{t}");
        }
        other => panic!("expected GpuLaunch, got {other:?}"),
    }
    assert!(seen_stop.load(Ordering::SeqCst), "lane 0 was not cancelled");
    assert!(
        !flag.load(Ordering::SeqCst),
        "the caller's flag was written"
    );
    assert_eq!(live_lane_threads(), 0);

    // A panic in prepare is the same error.
    let lanes = [
        cpu_lane(0, u64::MAX, 1),
        fake_lane(
            dev(Backend::Cpu, 1),
            |_, _| panic!("boom in prepare"),
            plain,
        ),
    ];
    match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &flag) {
        Err(EnsembleError::GpuLaunch(t)) => assert!(
            t.contains("panic in lane cpu:1") && t.contains("boom in prepare"),
            "{t}"
        ),
        other => panic!("expected GpuLaunch, got {other:?}"),
    }

    // The same flag and healthy lanes: the call runs.
    let lanes = [cpu_lane(0, u64::MAX, 1), cpu_lane(1, 16, 2)];
    let r = run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &flag).expect("healthy call");
    same(
        &r.result,
        &plain(&j, &NO_CANCEL()).unwrap(),
        "after a panic",
    );
}

// ---------------------------------------------------------------------------------------
// 7. Cancel

#[test]
fn a_cancel_lets_each_lane_start_at_most_one_more_chunk() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 3000;
    let x0 = x0s(members);
    let j = small_job(&m, &x0, members);
    let flag = AtomicBool::new(false);
    let finished = AtomicUsize::new(0);
    let started_after = AtomicUsize::new(0);
    let slow = |job: &Job<'_>, stop: &AtomicBool| {
        if flag.load(Ordering::SeqCst) {
            started_after.fetch_add(1, Ordering::SeqCst);
        }
        std::thread::sleep(Duration::from_millis(1));
        let r = plain(job, stop);
        finished.fetch_add(1, Ordering::SeqCst);
        // No lane goes on to another chunk before the flag is set.
        wait_for(&flag);
        r
    };
    let lanes = [lane_of(0, slow), lane_of(1, slow), lane_of(2, slow)];
    let result = std::thread::scope(|s| {
        s.spawn(|| {
            // After the first chunk has completed, set the caller's flag.
            while finished.load(Ordering::SeqCst) == 0 {
                std::thread::yield_now();
            }
            flag.store(true, Ordering::SeqCst);
        });
        run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &flag)
    });
    assert_eq!(result.unwrap_err(), EnsembleError::Cancelled);
    let after = started_after.load(Ordering::SeqCst);
    assert!(
        after <= lanes.len(),
        "{after} chunks started after the cancel"
    );
    assert!(
        flag.load(Ordering::SeqCst),
        "the flag stays as the caller left it"
    );
    assert_eq!(live_lane_threads(), 0);
}

#[test]
fn a_flag_set_before_the_call_runs_nothing_not_even_prepare() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(100);
    let j = small_job(&m, &x0, 100);
    let ran = AtomicUsize::new(0);
    let lanes = [0, 1].map(|i| {
        fake_lane(
            dev(Backend::Cpu, i),
            |_, _| {
                ran.fetch_add(1, Ordering::SeqCst);
                Ok(())
            },
            |job, stop| {
                ran.fetch_add(1, Ordering::SeqCst);
                plain(job, stop)
            },
        )
    });
    let flag = AtomicBool::new(true);
    for schedule in [Schedule::Dynamic, Schedule::Static(vec![1.0, 1.0])] {
        let r = run_lanes_with(&j, &lanes, &schedule, 10, &flag);
        assert_eq!(r.unwrap_err(), EnsembleError::Cancelled);
    }
    assert_eq!(ran.load(Ordering::SeqCst), 0);
    assert!(flag.load(Ordering::SeqCst));
}

// ---------------------------------------------------------------------------------------
// 8. Lane contract errors

#[test]
fn a_part_that_breaks_the_lane_contract_is_a_bad_job_that_names_the_lane() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 60;
    let x0 = x0s(members);
    let j = small_job(&m, &x0, members);
    type Break = fn(&mut EnsembleResult);
    let breaks: [(&str, Break); 7] = [
        ("members", |r| r.members += 1),
        ("states", |r| r.n += 1),
        ("times", |r| r.times[0] += 1.0),
        ("math", |r| r.label.math = Math::Fma),
        ("precision", |r| r.label.precision = Precision::Single),
        ("empty", |r| {
            r.members = 0;
            r.states.clear();
            r.status.clear();
            r.t_reached.clear();
            r.accepted.clear();
            r.rejected.clear();
        }),
        ("columns", |r| {
            r.accepted.pop();
        }),
    ];
    for bad_lane in [0, 1] {
        for (what, bend) in breaks {
            let lanes = [0, 1].map(|i| {
                lane_of(i, move |job, stop| {
                    let mut r = plain(job, stop)?;
                    if i == bad_lane {
                        bend(&mut r);
                    }
                    Ok(r)
                })
            });
            match run_lanes_with(&j, &lanes, &Schedule::Dynamic, 10, &NO_CANCEL()) {
                Err(EnsembleError::BadJob(t)) => {
                    assert!(
                        t.contains(&format!("on cpu:{bad_lane} (fake {bad_lane}): ")),
                        "{what}: {t}"
                    );
                    assert!(t.contains("multi-device merge"), "{what}: {t}");
                }
                other => panic!("{what} on lane {bad_lane}: expected BadJob, got {other:?}"),
            }
        }
    }
}

#[test]
fn the_coverage_check_finds_a_member_that_nothing_wrote_or_that_was_written_twice() {
    let _g = serial();
    let mut c = Coverage::new(200);
    c.mark(0..70).unwrap();
    c.mark(130..200).unwrap();
    assert_eq!(c.first_gap(), Some(70));
    let t = match c.check() {
        Err(EnsembleError::BadJob(t)) => t,
        other => panic!("expected BadJob, got {other:?}"),
    };
    assert!(
        t.contains("multi-device merge") && t.contains("member 71"),
        "{t}"
    );
    c.mark(70..130).unwrap();
    assert_eq!(c.first_gap(), None);
    c.check().unwrap();
    // A second write of any member, at the edge of a word or inside one.
    for r in [0..1, 63..65, 199..200, 100..150] {
        let t = match c.mark(r.clone()) {
            Err(EnsembleError::BadJob(t)) => t,
            other => panic!("{r:?}: expected BadJob, got {other:?}"),
        };
        assert!(
            t.contains("multi-device merge") && t.contains("twice"),
            "{t}"
        );
    }
    assert!(Coverage::new(10).mark(5..11).is_err());
    // Members that are an exact multiple of 64 and an empty set.
    let mut c = Coverage::new(128);
    c.mark(0..128).unwrap();
    assert_eq!(c.first_gap(), None);
    assert_eq!(Coverage::new(0).first_gap(), None);
}

// ---------------------------------------------------------------------------------------
// 9. Which device ran what

/// Adds one ulp to the last state component of every member the lane runs.
fn bump(mut r: EnsembleResult) -> EnsembleResult {
    let n = r.n;
    for chunk in r.states.chunks_mut(n) {
        let last = chunk.last_mut().unwrap();
        *last = f64::from_bits(last.to_bits() + 1);
    }
    r
}

#[test]
fn ran_on_says_which_device_made_each_member() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 1000;
    let x0 = x0s(members);
    let j = job(
        &m,
        members,
        &x0,
        &[1.5],
        1.0,
        Method::Rk4 { dt: 0.02 },
        Precision::Double,
    );
    let mut j = j;
    j.output = Output::Samples(vec![0.5, 1.0]);
    let solo = [
        plain(&j, &NO_CANCEL()).unwrap(),
        bump(plain(&j, &NO_CANCEL()).unwrap()),
    ];
    let lanes = [
        lane_of(0, plain),
        lane_of(1, |job, stop| plain(job, stop).map(bump)),
    ];
    let r = run_ok(&j, &lanes, &Schedule::Dynamic, 40);
    let per = 2 * 2;
    for i in 0..members {
        let lane = r.ran_on[i] as usize;
        assert!(lane < 2);
        assert_eq!(
            bits(&r.result.states[i * per..(i + 1) * per]),
            bits(&solo[lane].states[i * per..(i + 1) * per]),
            "member {i} on lane {lane}"
        );
        assert_eq!(r.result.status[i], solo[lane].status[i]);
        assert_eq!(r.result.accepted[i], solo[lane].accepted[i]);
    }
    assert_eq!(r.lanes.iter().map(|l| l.members).sum::<usize>(), members);
    assert!(
        r.lanes.iter().map(|l| l.chunks).sum::<usize>() >= 2,
        "{:?}",
        r.lanes
    );
    for (l, stats) in r.lanes.iter().enumerate() {
        assert_eq!(
            r.ran_on.iter().filter(|&&x| x as usize == l).count(),
            stats.members
        );
    }

    // A static run is the same twice.
    let a = run_ok(&j, &lanes, &Schedule::Static(vec![1.0, 1.0]), 40);
    let b = run_ok(&j, &lanes, &Schedule::Static(vec![1.0, 1.0]), 40);
    assert_eq!(a.ran_on, b.ran_on);
    assert_eq!(bits(&a.result.states), bits(&b.result.states));
    assert!(a.ran_on[..500].iter().all(|&l| l == 0));
    assert!(a.ran_on[500..].iter().all(|&l| l == 1));
}

// ---------------------------------------------------------------------------------------
// 10. Every lane takes a chunk

#[test]
fn every_lane_takes_a_chunk_whatever_its_speed() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 600;
    let x0 = x0s(members);
    let j = small_job(&m, &x0, members);
    // Per member delays of 1, 10 and 100 microseconds, and a prepare of 40 ms on the slowest,
    // so the others could empty the queue before it is ready.
    let lane = |i: usize, per_member: u64, prepare_ms: u64| {
        fake_lane(
            dev(Backend::Cpu, i),
            move |_, _| {
                std::thread::sleep(Duration::from_millis(prepare_ms));
                Ok(())
            },
            move |job, stop| {
                std::thread::sleep(Duration::from_micros(per_member * job.members as u64));
                plain(job, stop)
            },
        )
    };
    let lanes = [lane(0, 1, 0), lane(1, 10, 0), lane(2, 100, 40)];
    let r = run_ok(&j, &lanes, &Schedule::Dynamic, 50);
    for l in 0..3 {
        assert!(
            r.lanes[l].chunks >= 1,
            "lane {l} took no chunk: {:?}",
            r.lanes
        );
        assert!(r.ran_on.contains(&(l as u8)), "lane {l} ran nothing");
    }
    // The first chunk of every lane is the floor.
    assert!(r.lanes.iter().all(|l| l.members >= 50));
    same(&r.result, &plain(&j, &NO_CANCEL()).unwrap(), "speeds");
}

// ---------------------------------------------------------------------------------------
// 11. Fault hooks

#[cfg(feature = "fault-injection")]
#[test]
fn a_fault_armed_for_one_device_does_not_fail_a_launch_on_another() {
    use pc_ensemble::fault::*;
    let _g = serial();
    // Drain whatever an earlier test left armed.
    for b in [Backend::Cuda, Backend::OpenCl] {
        for i in 0..3 {
            while take_launch_fault_for(b, i) || take_panic_fault_for(b, i) {}
        }
    }
    arm_launch_fault_on(Backend::Cuda, 1);
    assert!(
        !take_launch_fault_for(Backend::Cuda, 0),
        "device 0 used the fault of device 1"
    );
    assert!(
        !take_launch_fault_for(Backend::OpenCl, 1),
        "another backend used it"
    );
    assert!(take_launch_fault_for(Backend::Cuda, 1));
    assert!(!take_launch_fault_for(Backend::Cuda, 1), "one shot");

    arm_panic_fault_on(Backend::OpenCl, 0);
    assert!(!take_panic_fault_for(Backend::Cuda, 0));
    assert!(
        !take_launch_fault_for(Backend::OpenCl, 0),
        "a panic fault is not a launch fault"
    );
    assert!(take_panic_fault_for(Backend::OpenCl, 0));
    assert!(!take_panic_fault_for(Backend::OpenCl, 0));

    // The process-global flags of the single-device tests keep their old meaning: any device
    // takes one, once.
    arm_launch_fault();
    assert!(take_launch_fault_for(Backend::Cuda, 3));
    assert!(!take_launch_fault_for(Backend::Cuda, 0));
    arm_panic_fault();
    assert!(take_panic_fault_for(Backend::OpenCl, 2));
    assert!(!take_panic_fault_for(Backend::OpenCl, 2));

    // A device fault goes first and leaves the global one armed.
    arm_launch_fault();
    arm_launch_fault_on(Backend::Cuda, 0);
    assert!(take_launch_fault_for(Backend::Cuda, 0));
    assert!(
        take_launch_fault_for(Backend::Cuda, 0),
        "the global fault is still armed"
    );
    assert!(!take_launch_fault_for(Backend::Cuda, 0));

    // Arming a device twice is one fault.
    arm_launch_fault_on(Backend::Cuda, 2);
    arm_launch_fault_on(Backend::Cuda, 2);
    assert!(take_launch_fault_for(Backend::Cuda, 2));
    assert!(!take_launch_fault_for(Backend::Cuda, 2));
}

// ---------------------------------------------------------------------------------------
// 12. Host memory

/// A CPU lane whose runner reports every part it builds to `part_built`.
fn tracked_lane<'a>(index: usize, steps_per_launch: u64, lanes: usize) -> Lane<'a> {
    fake_lane(
        dev(Backend::Cpu, index),
        |_, _| Ok(()),
        move |job, cancel| {
            let part = run_cpu_lanes(job, steps_per_launch, cancel, lanes)?;
            part_built(&part);
            Ok(part)
        },
    )
}

#[test]
fn the_merge_is_allocated_once_and_at_most_one_part_per_lane_is_alive() {
    let _g = serial();
    let m = build_model(VDP);
    // 40,009 members of 2 states, one output time: a merged state column of 640,144 bytes and
    // a merged `t_reached` column of 320,072 bytes. No part has either size.
    let members = 40_009;
    let x0 = x0s(members);
    let j = job(
        &m,
        members,
        &x0,
        &[1.5],
        0.2,
        Method::Rk4 { dt: 0.1 },
        Precision::Double,
    );
    let lanes = [
        tracked_lane(0, u64::MAX, 4),
        tracked_lane(1, 16, 2),
        tracked_lane(2, 65_536, 1),
    ];
    EXACT.store(0, Ordering::SeqCst);
    EXACT_2.store(0, Ordering::SeqCst);
    PARTS_ALIVE.store(0, Ordering::SeqCst);
    PARTS_PEAK.store(0, Ordering::SeqCst);
    PARTS_UNTRACKED.store(0, Ordering::SeqCst);
    WATCH.store(members * 2 * 8, Ordering::SeqCst);
    WATCH_2.store(members * 8, Ordering::SeqCst);
    PART_TRACKING.store(true, Ordering::SeqCst);
    let r = run_lanes_with(&j, &lanes, &Schedule::Dynamic, 1000, &NO_CANCEL());
    PART_TRACKING.store(false, Ordering::SeqCst);
    WATCH.store(0, Ordering::SeqCst);
    WATCH_2.store(0, Ordering::SeqCst);
    let r = r.expect("multi run");
    assert_eq!(
        EXACT.load(Ordering::SeqCst),
        1,
        "the merged state column was allocated more than once"
    );
    assert_eq!(
        EXACT_2.load(Ordering::SeqCst),
        1,
        "the merged t_reached column was allocated more than once"
    );
    assert_eq!(r.result.states.len(), members * 2);
    assert_eq!(
        r.result.states.capacity(),
        members * 2,
        "the column was grown after it was allocated"
    );
    assert_eq!(
        r.result.t_reached.capacity(),
        members,
        "the t_reached column was grown after it was allocated"
    );
    // A part counts from the moment its runner built it until its buffer was freed, so a
    // coordinator that kept the parts and merged at the end would show more than one per lane.
    let peak = PARTS_PEAK.load(Ordering::SeqCst);
    assert_eq!(
        PARTS_UNTRACKED.load(Ordering::SeqCst),
        0,
        "more parts than slots"
    );
    assert!(
        r.lanes.iter().map(|l| l.chunks).sum::<usize>() > lanes.len(),
        "the run must have more chunks than lanes for the count to mean anything"
    );
    assert!(
        (1..=lanes.len()).contains(&peak),
        "{peak} parts alive at once, for {} lanes",
        lanes.len()
    );
    assert_eq!(
        PARTS_ALIVE.load(Ordering::SeqCst),
        0,
        "a part was still alive after the call"
    );
    same(&r.result, &plain(&j, &NO_CANCEL()).unwrap(), "memory");
}

// ---------------------------------------------------------------------------------------
// Other behavior of the coordinator

#[test]
fn a_part_label_decides_the_label_of_the_merge_and_the_lowest_lane_names_the_device() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(100);
    let j = small_job(&m, &x0, 100);
    let named = |i: usize| {
        lane_of(i, move |job, stop| {
            let mut r = plain(job, stop)?;
            r.label.backend = format!("fake{i}");
            r.label.device = format!("card {i}");
            r.label.driver = format!("driver {i}");
            Ok(r)
        })
    };
    let lanes = [named(0), named(1), named(2)];
    for _ in 0..20 {
        let r = run_ok(&j, &lanes, &Schedule::Dynamic, 10);
        assert_eq!(r.result.label.device, "card 0");
        assert_eq!(r.result.label.backend, "fake0");
        assert_eq!(r.result.label.driver, "driver 0");
    }
}

#[test]
fn bad_calls_are_refused_before_any_lane_runs() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(100);
    let j = small_job(&m, &x0, 100);
    let ran = AtomicUsize::new(0);
    let counted = || {
        lane_of(0, |job, stop| {
            ran.fetch_add(1, Ordering::SeqCst);
            plain(job, stop)
        })
    };
    let cases: [(&str, Result<MultiRun, EnsembleError>); 5] = [
        (
            "no lanes",
            run_lanes(&j, &[], &Schedule::Dynamic, &NO_CANCEL()),
        ),
        (
            "too many lanes",
            run_lanes(
                &j,
                &(0..256).map(|_| counted()).collect::<Vec<_>>(),
                &Schedule::Dynamic,
                &NO_CANCEL(),
            ),
        ),
        (
            "wrong share count",
            run_lanes(
                &j,
                &[counted()],
                &Schedule::Static(vec![1.0, 1.0]),
                &NO_CANCEL(),
            ),
        ),
        (
            "zero floor",
            run_lanes_with(&j, &[counted()], &Schedule::Dynamic, 0, &NO_CANCEL()),
        ),
        (
            "zero shares",
            run_lanes(&j, &[counted()], &Schedule::Static(vec![0.0]), &NO_CANCEL()),
        ),
    ];
    for (what, r) in cases {
        assert!(matches!(r, Err(EnsembleError::BadJob(_))), "{what}: {r:?}");
    }
    // An invalid job is the error `validate` gives, before any lane runs.
    let mut bad = small_job(&m, &x0, 100);
    bad.t1 = bad.t0;
    assert!(matches!(
        run_lanes(&bad, &[counted()], &Schedule::Dynamic, &NO_CANCEL()),
        Err(EnsembleError::BadJob(_))
    ));
    assert_eq!(ran.load(Ordering::SeqCst), 0);
}

#[test]
fn prepare_gets_a_job_of_one_member_and_one_step() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 100;
    let x0 = x0s(members);
    let mu = mus(members);
    let mut j = small_job(&m, &x0, members);
    j.params = Params::PerMember(&mu);
    j.output = Output::Samples(vec![0.25, 0.5]);
    let seen: Mutex<Vec<Probe>> = Mutex::new(Vec::new());
    let lanes = [fake_lane(
        dev(Backend::Cpu, 0),
        |p, _| {
            let params = match p.params {
                Params::PerMember(v) => v.len(),
                Params::Shared(_) => 0,
            };
            seen.lock()
                .unwrap()
                .push((p.members, params, p.precision, p.math, p.max_steps));
            assert_eq!(bits(p.x0), bits(&x0[..2]), "the probe is member 0");
            Ok(())
        },
        plain,
    )];
    run_ok(&j, &lanes, &Schedule::Dynamic, 10);
    assert_eq!(
        *seen.lock().unwrap(),
        [(1, 1, Precision::Double, Math::Exact, 1)]
    );
}

#[test]
fn real_cpu_devices_run_through_run_devices() {
    let _g = serial();
    let m = build_model(VDP);
    let members = 5000;
    let x0 = x0s(members);
    let j = job(
        &m,
        members,
        &x0,
        &[1.5],
        0.5,
        Method::Rk4 { dt: 0.05 },
        Precision::Double,
    );
    let cpu = list_devices().devices[0].clone();
    assert_eq!(cpu.backend, Backend::Cpu);
    // The CPU twice: allowed for correctness tests, the CPU lane takes no thread budget.
    let r = run_devices(&[cpu.clone(), cpu], &j, &Schedule::Dynamic, &NO_CANCEL()).unwrap();
    same(&r.result, &plain(&j, &NO_CANCEL()).unwrap(), "run_devices");
    assert_eq!(r.result.label.backend, "cpu");
}

#[test]
fn a_device_that_is_not_there_is_an_error_that_names_it() {
    let _g = serial();
    let m = build_model(VDP);
    let x0 = x0s(100);
    let j = small_job(&m, &x0, 100);
    // Index 99 is no CUDA device on any machine, with or without a driver.
    let ghost = dev(Backend::Cuda, 99);
    let cpu = list_devices().devices[0].clone();
    match run_devices(&[cpu, ghost], &j, &Schedule::Dynamic, &NO_CANCEL()) {
        Err(EnsembleError::GpuUnavailable(t)) => {
            assert!(t.starts_with("on cuda:99 (fake 99): "), "{t}")
        }
        other => panic!("expected GpuUnavailable, got {other:?}"),
    }
    assert_eq!(live_lane_threads(), 0);
}
