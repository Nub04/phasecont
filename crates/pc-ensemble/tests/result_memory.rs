//! The last columns of a result are built after the run. Memory that runs out there is an error
//! of the run too, and not an abort of the process.
//!
//! The allocator of this binary refuses one size once, so the test needs no memory limit and
//! names the column it takes away. It stays one test: the refused size is global.

mod common;

use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

use common::*;
use pc_ensemble::{Method, Precision, run_cpu};

/// The size in bytes that the next request for it does not get; 0 for none.
static REFUSE: AtomicUsize = AtomicUsize::new(0);

struct Refusing;

// SAFETY: every request goes to the system allocator, except that one may get no memory,
// which the contract of `alloc` allows.
unsafe impl GlobalAlloc for Refusing {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if REFUSE
            .compare_exchange(layout.size(), 0, Ordering::SeqCst, Ordering::SeqCst)
            .is_ok()
        {
            return std::ptr::null_mut();
        }
        // SAFETY: the caller's layout, handed on.
        unsafe { System.alloc(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        // SAFETY: `ptr` came from `System.alloc` with this layout.
        unsafe { System.dealloc(ptr, layout) }
    }
}

#[global_allocator]
static ALLOCATOR: Refusing = Refusing;

#[test]
fn a_result_column_that_does_not_fit_is_an_error() {
    // A count whose columns have sizes that nothing else asks for.
    let members = 100_003;
    let m = build_model(LOGISTIC_MAP);
    let x0 = vec![0.5; members];
    // status, accepted and rejected, t_reached.
    for bytes in [members, 4 * members, 8 * members] {
        for precision in [Precision::Single, Precision::Double] {
            let j = job(&m, members, &x0, &[2.5], 3.0, Method::Iter, precision);
            REFUSE.store(bytes, Ordering::SeqCst);
            let got = run_cpu(&j, u64::MAX, &AtomicBool::new(false));
            let left = REFUSE.swap(0, Ordering::SeqCst);
            assert_eq!(left, 0, "no request for {bytes} bytes was made");
            let Err(e) = got else {
                panic!("{bytes}: the run succeeded");
            };
            let e = e.to_string();
            assert!(e.contains("do not fit in memory"), "{bytes}: {e}");
        }
    }
}
