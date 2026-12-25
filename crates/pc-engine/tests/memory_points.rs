//! A branch whose points no longer fit in memory ends with an error and keeps the points it
//! has, whether its problem is small or large. The allocator of this program refuses every
//! block once the blocks of the test thread pass a cap, as an address space limit does.

mod common;

use common::load;
use pc_engine::{
    Branch, CycleStart, DdeCycleSetup, DdeCycleStart, DdeHopfCycle, EpSetup, Evaluator, HopfStart,
    ModelEval, Options, RootOptions, StopReason, build, build_dde, continue_cycle, continue_ep,
    dde_continue_cycle_from_hopf, dde_continue_equilibrium, dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::sync::atomic::AtomicBool;

thread_local! {
    /// Most bytes the blocks of this thread may hold together.
    static CAP: Cell<usize> = const { Cell::new(usize::MAX) };
    static HELD: Cell<usize> = const { Cell::new(0) };
}

struct Capped;

/// Books a block of `size` bytes; false when it may not be had.
fn take(size: usize) -> bool {
    let held = HELD.get().saturating_add(size);
    if held > CAP.get() {
        return false;
    }
    HELD.set(held);
    true
}

fn give(size: usize) {
    HELD.set(HELD.get().saturating_sub(size));
}

// SAFETY: every call goes to `System` unchanged, or returns null without one.
unsafe impl GlobalAlloc for Capped {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if !take(layout.size()) {
            return std::ptr::null_mut();
        }
        unsafe { System.alloc(layout) }
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if !take(layout.size()) {
            return std::ptr::null_mut();
        }
        unsafe { System.alloc_zeroed(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        give(layout.size());
        unsafe { System.dealloc(ptr, layout) }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        // The old block is held until the new one exists.
        if !take(new_size) {
            return std::ptr::null_mut();
        }
        let new = unsafe { System.realloc(ptr, layout, new_size) };
        give(if new.is_null() {
            new_size
        } else {
            layout.size()
        });
        new
    }
}

#[global_allocator]
static ALLOCATOR: Capped = Capped;

/// Runs `run` with `room` more bytes than the thread holds now.
fn capped<R>(room: usize, run: impl FnOnce() -> R) -> R {
    CAP.set(HELD.get() + room);
    let out = run();
    CAP.set(usize::MAX);
    out
}

const TEXT: &str = "not enough memory to keep more points";

/// The branch ended for memory with `at_least` points or more, and its warnings say so.
#[track_caller]
fn ended_for_memory(stop: &StopReason, points: usize, warnings: &[String], at_least: usize) {
    let StopReason::Error(e) = stop else {
        panic!("stop {stop:?} after {points} points");
    };
    let text = e.to_string();
    assert!(text.contains(TEXT), "{text}");
    assert!(points >= at_least, "{points} points");
    assert!(
        warnings.iter().any(|w| w.contains(TEXT)),
        "{text} / {warnings:?}"
    );
}

/// `kept` is the first `kept.points.len()` points of `free`.
#[track_caller]
fn same_as(kept: &Branch, free: &Branch) {
    assert_eq!(free.points.len(), kept.points.len());
    for (a, b) in kept.points.iter().zip(&free.points) {
        assert_eq!(a.alpha.to_bits(), b.alpha.to_bits());
        assert_eq!(a.u, b.u);
    }
}

fn from_text(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

#[test]
fn a_long_equilibrium_branch_keeps_its_points() {
    let mut m = from_text("par a=0\nx'=a-x\ny'=x-2*y\ndone\n");
    let setup = EpSetup::new(0, vec![0.0], vec![0.0, 0.0]);
    let opts = |max_steps| Options {
        hmax: 0.01,
        max_steps,
        ..Options::default()
    };
    let run = |m: &mut dyn ModelEval, max_steps| {
        continue_ep(
            m,
            &setup,
            &opts(max_steps),
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .expect("a branch")
    };
    let kept = capped(8 << 20, || run(m.as_mut(), 10_000_000));
    ended_for_memory(&kept.stop, kept.points.len(), &kept.warnings, 2000);
    let free = run(m.as_mut(), kept.points.len() - 1);
    same_as(&kept, &free);
}

#[test]
fn a_long_cycle_branch_keeps_its_points() {
    let (model, info) = load("hopf_c");
    let mut m = build(&model, &info, Evaluator::Jit).unwrap();
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, -1.0],
        u0: vec![0.0, 0.0],
        ntst: 20,
        ncol: 4,
    });
    let opts = |max_steps| Options {
        max_newton: 15,
        hmax: 2e-4,
        max_steps,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let run = |m: &mut dyn ModelEval, max_steps| {
        continue_cycle(
            m,
            &start,
            &opts(max_steps),
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .expect("a branch")
    };
    let kept = capped(8 << 20, || run(m.as_mut(), 10_000_000));
    ended_for_memory(&kept.stop, kept.points.len(), &kept.warnings, 500);
    let free = run(m.as_mut(), kept.points.len() - 1);
    same_as(&kept, &free);
}

/// The delay branch makes a second list of its points after the run, which the memory
/// that the run leaves must hold.
#[test]
fn a_long_delay_branch_keeps_its_points() {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=1.3, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n");
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![1.3, 1.0], vec![1.0]);
    let opts = Options {
        hmax: 2e-5,
        h0: 2e-5,
        max_steps: 10_000_000,
        bounds: (1.2, 1.5),
        ..Options::default()
    };
    let roots = RootOptions {
        n: 10,
        re_min: -0.5,
    };
    let b = capped(2 << 20, || {
        dde_continue_equilibrium(&mut m, &setup, &roots, &opts, &AtomicBool::new(false))
    })
    .expect("a branch");
    ended_for_memory(&b.stop, b.points.len(), &b.warnings, 200);
}

/// A delay cycle keeps a profile at each point, and its branch is turned into points of the
/// delay kind when the run ends.
#[test]
fn a_long_delay_cycle_branch_keeps_its_points() {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=1.6, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n");
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let mut setup = DdeCycleSetup {
        params: vec![std::f64::consts::FRAC_PI_2, 1.0],
        free: 0,
        ntst: 12,
        ncol: 3,
    };
    let cancel = AtomicBool::new(false);
    let opts = |max_steps| Options {
        hmax: 2e-4,
        h0: 2e-4,
        max_newton: 30,
        max_steps,
        bounds: (1.0, 3.0),
        ..Options::default()
    };
    let hopf = DdeHopfCycle {
        x: vec![1.0],
        omega: std::f64::consts::FRAC_PI_2,
        eps: 0.05,
    };
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts(1), &cancel).expect("the first orbit");
    setup.params[0] = c.alpha;
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let mut run = |max_steps| {
        dde_continue_cycle_from_hopf(
            &mut m,
            &setup,
            &start,
            &opts(max_steps),
            None,
            None,
            false,
            &cancel,
        )
        .expect("a branch")
    };
    let kept = capped(8 << 20, || run(10_000_000));
    ended_for_memory(&kept.stop, kept.points.len(), &kept.warnings, 100);
    let free = run(kept.points.len() - 1);
    assert_eq!(free.points.len(), kept.points.len());
    for (a, b) in kept.points.iter().zip(&free.points) {
        assert_eq!(a.alpha.to_bits(), b.alpha.to_bits());
        assert_eq!(a.period.to_bits(), b.period.to_bits());
        assert_eq!(a.profile, b.profile);
    }
}
