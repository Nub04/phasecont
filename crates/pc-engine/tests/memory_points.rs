//! A branch whose points no longer fit in memory ends with an error and keeps the points it
//! has, whether its problem is small or large. The allocator of this program refuses every
//! block once the blocks of the test thread pass a cap, as an address space limit does.

mod common;

use common::load;
use pc_engine::{
    Branch, CurveSetup, CycleStart, DdeCycleSetup, DdeCycleStart, DdeHopfCycle, EpSetup, Evaluator,
    HopfStart, ModelEval, Options, Point, RootOptions, StopReason, build, build_dde,
    continue_cycle, continue_ep, continue_hopf_curve, dde_continue_cycle_from_hopf,
    dde_continue_equilibrium, dde_hopf_cycle,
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

/// `name` with `n` further states that hang on each other, so that a step takes several
/// blocks of `n` by `n` numbers.
fn with_chain(head: &str, n: usize) -> String {
    let mut s = head.to_string();
    for i in 0..n {
        let next = if i + 1 < n {
            format!("+0.5*z{}", i + 1)
        } else {
            String::new()
        };
        s += &format!("z{i}'=-(1+0.01*{i})*z{i}{next}\n");
    }
    s + "done\n"
}

/// Runs `run` with every room from `from` to `to` bytes in steps of `by`. No room may end
/// the process, and the largest must give the whole branch.
fn every_room(from: usize, to: usize, by: usize, run: &mut dyn FnMut() -> Option<usize>) {
    let whole = run().expect("a branch without a cap");
    let mut last = None;
    for room in (from..=to).step_by(by) {
        last = capped(room, &mut *run);
    }
    assert_eq!(last, Some(whole), "the largest room does not fit");
}

#[test]
fn a_step_of_a_large_equilibrium_problem_ends_with_an_error_not_the_process() {
    let mut m = from_text(&with_chain("par a=0\nx'=a-x\n", 260));
    let setup = EpSetup::new(0, vec![0.0], vec![0.0; 261]);
    let opts = Options {
        hmax: 0.05,
        max_steps: 2,
        ..Options::default()
    };
    every_room(5 << 18, 6 << 20, 1 << 18, &mut || {
        let cancel = AtomicBool::new(false);
        let b = continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).ok()?;
        (b.stop == StopReason::MaxSteps).then_some(b.points.len())
    });
}

/// A Hopf curve takes some ten blocks of the size of its Jacobian at each step, after many
/// points as well as after few. The run keeps a copy of each point, as a caller does that reads
/// a run while it runs.
#[test]
fn a_step_of_a_large_hopf_curve_ends_with_an_error_not_the_process() {
    let head = "par mu=0,w=1\nx'=mu*x-w*y-x*(x*x+y*y)\ny'=w*x+mu*y-y*(x*x+y*y)\n";
    let mut m = from_text(&with_chain(head, 138));
    let setup = CurveSetup::new([0, 1], vec![0.0, 1.0], vec![0.0; 140]);
    let opts = Options {
        hmax: 0.05,
        max_steps: 100,
        ..Options::default()
    };
    every_room(2 << 20, 5 << 20, 3 << 20, &mut || {
        let cancel = AtomicBool::new(false);
        let mut copy = Vec::new();
        let mut keep = |p: &Point| copy.push(p.clone());
        let b = continue_hopf_curve(m.as_mut(), &setup, &opts, &cancel, &mut keep).ok()?;
        (b.stop == StopReason::MaxSteps).then_some(b.points.len())
    });
}

/// The roots of each point are found after the branch, so the points must leave the memory
/// for their matrices.
#[test]
fn a_long_delay_branch_of_a_large_model_keeps_the_room_for_its_roots() {
    let mut t = "par r=1.3, tau=1\nx'=r*x*(1-delay(x,tau))\n".to_string();
    for i in 1..150 {
        t += &format!("z{i}'=-z{i}+0.1*delay(x,tau)\n");
    }
    t += "done\n";
    let mut map = SourceMap::new();
    let top = map.add("t.ode", t);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let mut u = vec![0.1; 150];
    u[0] = 1.0;
    let setup = EpSetup::new(0, vec![1.3, 1.0], u);
    let opts = Options {
        hmax: 1e-4,
        h0: 1e-4,
        max_steps: 10_000_000,
        bounds: (1.2, 1.5),
        ..Options::default()
    };
    let roots = RootOptions { n: 2, re_min: -0.1 };
    // The first run of a thread also takes its buffers for matrix products.
    let warm = Options {
        max_steps: 2,
        ..opts.clone()
    };
    dde_continue_equilibrium(&mut m, &setup, &roots, &warm, &AtomicBool::new(false))
        .expect("a branch");
    // Three matrices of order 450 take 4.6 MiB. Where the matrix products pack their factors
    // into new blocks, the room for those comes on top, for the roots and for a step.
    let packed = 8 * (pc_linalg::reflector_numbers(450) + pc_linalg::reflector_numbers(151));
    let b = capped((6 << 20) + packed, || {
        dde_continue_equilibrium(&mut m, &setup, &roots, &opts, &AtomicBool::new(false))
    })
    .expect("a branch");
    ended_for_memory(&b.stop, b.points.len(), &b.warnings, 10);
}

/// Where not even the first step has room, no smaller number of steps helps.
#[test]
fn a_large_problem_without_room_for_its_first_step_does_not_ask_for_fewer_steps() {
    let mut m = from_text(&with_chain("par a=0\nx'=a-x\n", 260));
    let setup = EpSetup::new(0, vec![0.0], vec![0.0; 261]);
    let opts = Options {
        max_steps: 2,
        ..Options::default()
    };
    // The first run of a thread also takes its buffers for matrix products.
    let cancel = AtomicBool::new(false);
    continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).expect("a branch");
    let e = capped(3 << 19, || {
        continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {})
    })
    .expect_err("no room for a step")
    .to_string();
    assert!(e.contains("not enough memory"), "{e}");
    assert!(e.contains("fewer states"), "{e}");
    assert!(!e.contains("fewer steps"), "{e}");
}
