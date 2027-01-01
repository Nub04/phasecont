//! `free_handle` on an ensemble that is inside a kernel compile. The compile is a test hook
//! that sleeps, so no GPU is needed; `ensemble_free_cuda.rs` does the same with NVRTC.

use std::ffi::{CStr, c_char};
use std::ptr;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use pckern::{PcApiV1, debug_ensemble_build, pc_api_v1};

const PC_ERR_PANIC: i32 = 1;
const PC_ERR_BAD_PROBLEM: i32 = 6;
const SOON: Duration = Duration::from_secs(3);
const LONG: Duration = Duration::from_secs(30);

/// One test at a time: they count the worker threads of the process.
fn alone() -> MutexGuard<'static, ()> {
    static LOCK: Mutex<()> = Mutex::new(());
    LOCK.lock().unwrap_or_else(PoisonError::into_inner)
}

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        unsafe { &*p }
    }
}

fn last_error() -> String {
    let p = (api().last_error)();
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// The compiles that have begun, over every start of this test binary.
static COMPILES: AtomicUsize = AtomicUsize::new(0);

fn start(key: u64, millis: u64, panics: bool) -> u64 {
    let id = debug_ensemble_build(key, millis, panics, &COMPILES);
    assert_ne!(id, 0);
    id
}

/// Waits until a compile has begun since the count was `before`, 10 s at most. If none does,
/// the checks that follow fail with their own messages.
fn compile_begun(before: usize) {
    let began = Instant::now();
    while COMPILES.load(Ordering::SeqCst) == before && began.elapsed() < Duration::from_secs(10) {
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn free(id: u64) -> Duration {
    let began = Instant::now();
    assert_eq!((api().free_handle)(id), 0, "{}", last_error());
    began.elapsed()
}

/// The code and the message of the run once it has ended.
fn end(id: u64) -> (i32, String) {
    let began = Instant::now();
    loop {
        let mut s: *mut c_char = ptr::null_mut();
        let rc = unsafe { (api().ens_poll)(id, &mut s) };
        if rc != 0 {
            return (rc, last_error());
        }
        let text = unsafe { CStr::from_ptr(s) }.to_string_lossy().into_owned();
        unsafe { (api().free_string)(s) };
        if !text.contains("\"running\"") {
            return (0, text);
        }
        assert!(began.elapsed() < Duration::from_secs(60), "no end");
        std::thread::sleep(Duration::from_millis(2));
    }
}

fn built(id: u64) {
    let (rc, why) = end(id);
    assert_eq!(rc, PC_ERR_BAD_PROBLEM, "{why}");
    assert!(why.contains("debug build done"), "{why}");
}

/// The ensemble workers that are alive, where the system lists them.
fn workers() -> Option<usize> {
    let tasks = std::fs::read_dir("/proc/self/task").ok()?;
    Some(
        tasks
            .filter_map(|t| std::fs::read_to_string(t.ok()?.path().join("comm")).ok())
            .filter(|name| name.trim() == "pckern-ensemble")
            .count(),
    )
}

/// Waits until no more than `count` workers are alive, `limit` at most. Linux still lists a
/// thread for some milliseconds after the join of it has returned.
fn down_to(count: usize, limit: Duration) {
    let began = Instant::now();
    while let Some(n) = workers().filter(|&n| n > count) {
        assert!(began.elapsed() < limit, "{n} workers");
        std::thread::sleep(Duration::from_millis(5));
    }
}

#[test]
fn free_during_a_compile_returns_at_once_and_the_kernel_is_kept() {
    let _alone = alone();
    let began = Instant::now();
    let before = COMPILES.load(Ordering::SeqCst);
    let first = start(1, 5000, false);
    compile_begun(before);
    let took = free(first);
    assert!(took < SOON, "{took:?}");
    // The same kernel waits for the compile that was left behind and does not compile again,
    // which would take a minute.
    let second = start(1, 60_000, false);
    built(second);
    let all = began.elapsed();
    assert!(all > Duration::from_millis(4900), "{all:?}");
    assert!(all < Duration::from_secs(30), "{all:?}");
    free(second);
    down_to(0, LONG);
}

#[test]
fn another_kernel_does_not_wait_and_a_waiting_run_frees_at_once() {
    let _alone = alone();
    let first = start(2, 6000, false);
    std::thread::sleep(Duration::from_millis(100));
    let waiter = start(2, 6000, false);
    std::thread::sleep(Duration::from_millis(100));
    let waiter_free = free(waiter);
    assert!(waiter_free < SOON, "{waiter_free:?}");
    let t = Instant::now();
    let other = start(3, 10, false);
    built(other);
    assert!(t.elapsed() < SOON, "{:?}", t.elapsed());
    free(other);
    let took = free(first);
    assert!(took < SOON, "{took:?}");
    down_to(0, LONG);
}

#[test]
fn a_panic_in_an_abandoned_compile_stays_in_its_thread() {
    let _alone = alone();
    let first = start(4, 500, true);
    std::thread::sleep(Duration::from_millis(100));
    let waiter = start(4, 10, false);
    let took = free(first);
    assert!(took < SOON, "{took:?}");
    // The waiting run compiles the kernel itself after the panic.
    built(waiter);
    free(waiter);
    down_to(0, LONG);
    // A panic of a worker that is still held reaches the next poll, as before.
    let held = start(5, 10, true);
    let (rc, why) = end(held);
    assert_eq!(rc, PC_ERR_PANIC, "{why}");
    assert!(why.contains("debug ensemble build panic"), "{why}");
    free(held);
}

#[test]
fn fifty_starts_and_frees_during_one_compile_leave_one_thread() {
    let _alone = alone();
    down_to(0, LONG);
    let memory = || {
        let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
        let field = |name: &str| {
            status
                .lines()
                .find_map(|l| l.strip_prefix(name))
                .map_or_else(|| "?".into(), |v| v.trim().to_owned())
        };
        format!(
            "threads {}, resident {}, virtual {}",
            field("Threads:"),
            field("VmRSS:"),
            field("VmSize:")
        )
    };
    println!("before: {}", memory());
    let first = start(6, 8000, false);
    std::thread::sleep(Duration::from_millis(100));
    let took = free(first);
    assert!(took < SOON, "{took:?}");
    let mut slowest = Duration::ZERO;
    for _ in 0..50 {
        let again = start(6, 8000, false);
        std::thread::sleep(Duration::from_millis(2));
        slowest = slowest.max(free(again));
    }
    println!("during: {}, slowest free {slowest:?}", memory());
    assert!(slowest < SOON, "{slowest:?}");
    // At most the thread of the compile is left, long before the compile ends.
    down_to(1, SOON);
    down_to(0, LONG);
    println!("after: {}", memory());
}
