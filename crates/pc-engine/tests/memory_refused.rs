//! An allocation that the memory refuses ends a delay root search or a long branch with an
//! error, not the process. The allocator of this program refuses a large block once the
//! large blocks of the test thread pass a cap, as an address space limit does.

mod common;

use common::load;
use pc_engine::{
    CycleStart, EngineError, Evaluator, HopfStart, LinearDde, Options, RootOptions, StopReason,
    build, characteristic_roots, continue_cycle,
};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::sync::atomic::AtomicBool;

thread_local! {
    /// A block of at least this many bytes is large.
    static LARGE: Cell<usize> = const { Cell::new(usize::MAX) };
    /// Most bytes the large blocks of this thread may hold together.
    static CAP: Cell<usize> = const { Cell::new(usize::MAX) };
    static HELD: Cell<usize> = const { Cell::new(0) };
}

struct Capped;

/// Books a block of `size` bytes; false when it may not be had.
fn take(size: usize) -> bool {
    if size < LARGE.get() {
        return true;
    }
    let held = HELD.get().saturating_add(size);
    if held > CAP.get() {
        return false;
    }
    HELD.set(held);
    true
}

fn give(size: usize) {
    if size >= LARGE.get() {
        HELD.set(HELD.get().saturating_sub(size));
    }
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

// The pseudospectral matrix of `n = 599` and one state has 600 by 600 entries, 2.9 MB, and
// the node matrix and the work of the eigenvalues are as large or larger. Every cap between
// gives the roots or an error that names the memory.
#[test]
fn delay_roots_end_with_an_error_at_every_cap() {
    let p = LinearDde {
        dim: 1,
        a0: vec![0.0],
        delays: vec![(1.0, vec![-std::f64::consts::FRAC_PI_2])],
    };
    let o = RootOptions {
        n: 599,
        re_min: -3.0,
    };
    // The first run fills the buffers that the matrix kernels keep for each thread.
    let free = characteristic_roots(&p, &o).expect("roots");
    LARGE.set(2 << 20);
    let (mut refused, mut done) = (0, 0);
    // Where the matrix products pack their factors into new blocks, those need room too.
    let packed = (8 * pc_linalg::reflector_numbers(600)).div_ceil(1 << 20);
    for step in 0..16 + packed {
        CAP.set(step * (1 << 20));
        match characteristic_roots(&p, &o) {
            Ok(set) => {
                assert_eq!(set, free);
                done += 1;
            }
            Err(e) => {
                let text = e.to_string();
                assert!(matches!(e, EngineError::BadProblem(_)), "{text}");
                assert!(text.contains("not enough memory"), "{text}");
                assert!(text.contains("600 by 600"), "{text}");
                refused += 1;
            }
        }
    }
    CAP.set(usize::MAX);
    assert!(refused >= 2 && done >= 2, "{refused} refused, {done} done");
}

// A cycle branch of 500 intervals: after four points the memory gives no block of 1 MiB.
// The next step asks for what it takes and the run ends with the points it has.
#[test]
fn a_branch_that_fills_the_memory_keeps_its_points() {
    let (model, info) = load("hopf_c");
    let mut m = build(&model, &info, Evaluator::Jit).unwrap();
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, -1.0],
        u0: vec![0.0, 0.0],
        ntst: 500,
        ncol: 4,
    });
    let opts = Options {
        max_newton: 15,
        hmax: 0.05,
        max_steps: 12,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let mut seen = 0;
    let branch = continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {
            seen += 1;
            if seen == 4 {
                LARGE.set(1 << 20);
                CAP.set(0);
            }
        },
    )
    .unwrap();
    CAP.set(usize::MAX);
    let StopReason::Error(e) = &branch.stop else {
        panic!(
            "stop {:?} after {} points",
            branch.stop,
            branch.points.len()
        );
    };
    let text = e.to_string();
    assert!(
        text.contains("not enough memory for another step"),
        "{text}"
    );
    assert_eq!(branch.points.len(), 4);
    assert!(
        branch.warnings.iter().any(|w| text.ends_with(w.as_str())),
        "{text} / {:?}",
        branch.warnings
    );
}
