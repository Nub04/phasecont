//! A dense factorization that the memory refuses ends with an error, not the process. On a
//! processor whose matrix products pack their factors into new buffers, those count too. The
//! allocator of this program refuses a large block once the large blocks of the test thread
//! pass a cap, as an address space limit does.

use pc_linalg::{LinalgError, Lu, eigenvalues, eigvecs, invariant_bases, singular_values};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;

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

/// A cap step in bytes. A block from this size on is large.
const STEP: usize = 1 << 20;

/// Runs `f` at the caps from nothing to 40 MiB: an error names the memory, and a result is
/// that of a run without a cap.
fn at_every_cap<T: PartialEq>(name: &str, f: impl Fn() -> Result<T, LinalgError>) {
    // The first run fills the buffers that the matrix kernels keep for each thread.
    let free = f().unwrap_or_else(|e| panic!("{name}: {e}"));
    LARGE.set(STEP);
    let (mut refused, mut done) = (0, 0);
    for step in (0..16).chain([24, 40]) {
        CAP.set(step * STEP);
        let got = f();
        CAP.set(usize::MAX);
        match got {
            Ok(v) => {
                assert!(v == free, "{name}: another result at {step} MiB");
                done += 1;
            }
            Err(e) => {
                assert!(matches!(e, LinalgError::NoRoom { .. }), "{name}: {e}");
                refused += 1;
            }
        }
    }
    LARGE.set(usize::MAX);
    assert!(
        refused > 0 && done > 0,
        "{name}: {refused} refused, {done} done"
    );
}

const N: usize = 400;

/// A matrix of numbers in [-1, 1).
fn dense() -> Vec<f64> {
    let mut x = 88_172_645_463_325_252_u64;
    (0..N * N)
        .map(|_| {
            x ^= x << 13;
            x ^= x >> 7;
            x ^= x << 17;
            (x % 20001) as f64 / 10000.0 - 1.0
        })
        .collect()
}

fn solved(a: &[f64]) -> Result<Vec<f64>, LinalgError> {
    let mut b = vec![1.0; N];
    Lu::new(a, N)?.solve(&mut b)?;
    Ok(b)
}

#[test]
fn factors() {
    let a = dense();
    at_every_cap("factors", || solved(&a));
}

// Columns of far different sizes are factored again after scaling.
#[test]
fn scaled_factors() {
    let mut a = dense();
    for v in &mut a[..N * N / 2] {
        *v *= 1e30;
    }
    at_every_cap("scaled factors", || solved(&a));
}

#[test]
fn eigenvalues_and_vectors() {
    let a = dense();
    at_every_cap("eigenvalues", || eigenvalues(&a, N));
    let ev = eigenvalues(&a, N).expect("eigenvalues");
    at_every_cap("eigenvectors", || eigvecs(&a, N, &ev[..1]));
}

#[test]
fn the_singular_values() {
    let a = dense();
    at_every_cap("singular values", || singular_values(&a, N, N));
}

#[test]
fn bases_of_the_invariant_subspaces() {
    let mut a = dense();
    for i in 0..N {
        a[i + N * i] += if i < N / 2 { -50.0 } else { 50.0 };
    }
    at_every_cap("invariant bases", || invariant_bases(&a, N, N / 2));
}
