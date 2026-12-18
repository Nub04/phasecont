//! `Lu::refactor_from_fn` gives the bits of `Lu::from_fn`, errors included, whatever size the
//! workspace had before, and allocates nothing once its buffers fit.

use pc_linalg::{LinalgError, Lu};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;

thread_local! {
    static ALLOCS: Cell<u64> = const { Cell::new(0) };
}

struct Counting;

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        ALLOCS.with(|c| c.set(c.get() + 1));
        unsafe { System.alloc(l) }
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        unsafe { System.dealloc(p, l) }
    }
    unsafe fn alloc_zeroed(&self, l: Layout) -> *mut u8 {
        ALLOCS.with(|c| c.set(c.get() + 1));
        unsafe { System.alloc_zeroed(l) }
    }
    unsafe fn realloc(&self, p: *mut u8, l: Layout, n: usize) -> *mut u8 {
        ALLOCS.with(|c| c.set(c.get() + 1));
        unsafe { System.realloc(p, l, n) }
    }
}

#[global_allocator]
static A: Counting = Counting;

struct Rng(u64);
impl Rng {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    fn unit(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / (1u64 << 52) as f64 - 1.0
    }
}

fn entries(n: usize, seed: u64) -> Vec<f64> {
    let mut rng = Rng(seed);
    let mut a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
    // Small diagonal entries force row swaps.
    for j in 0..n {
        a[n * j + j] *= 1e-3;
    }
    a
}

fn same(got: &Lu, want: &Lu, n: usize, what: &str) {
    assert_eq!(got.det().to_bits(), want.det().to_bits(), "{what}: det");
    assert_eq!(
        got.min_pivot().to_bits(),
        want.min_pivot().to_bits(),
        "{what}: min pivot"
    );
    let mut rng = Rng(77 + n as u64);
    let b: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
    for transpose in [false, true] {
        let (mut x, mut y) = (b.clone(), b.clone());
        if transpose {
            got.solve_transpose(&mut x).unwrap();
            want.solve_transpose(&mut y).unwrap();
        } else {
            got.solve(&mut x).unwrap();
            want.solve(&mut y).unwrap();
        }
        let (bx, by): (Vec<u64>, Vec<u64>) = (
            x.iter().map(|v| v.to_bits()).collect(),
            y.iter().map(|v| v.to_bits()).collect(),
        );
        assert_eq!(bx, by, "{what}: solve (transpose {transpose})");
    }
}

#[test]
fn refactor_gives_the_bits_of_from_fn_for_any_sequence_of_sizes() {
    let mut ws = Lu::default();
    // Equal sizes in a row reuse the buffers, a change of size replaces them, and the sizes
    // straddle the 64-index mask of the permutation sign.
    let sizes = [5usize, 5, 5, 8, 8, 3, 64, 64, 65, 65, 130, 130, 1, 1, 17];
    for (k, &n) in sizes.iter().enumerate() {
        let a = entries(n, 1000 + k as u64);
        let f = |i: usize, j: usize| a[i + n * j];
        ws.refactor_from_fn(n, f).unwrap();
        let want = Lu::from_fn(n, f).unwrap();
        same(&ws, &want, n, &format!("step {k} n {n}"));
    }
    // n = 0 is the empty factorization.
    ws.refactor_from_fn(0, |_, _| 0.0).unwrap();
    assert_eq!(ws.det(), 1.0);
    assert_eq!(ws.min_pivot(), f64::INFINITY);
}

#[test]
fn refactor_reports_the_errors_of_from_fn_and_recovers() {
    let mut ws = Lu::default();
    for n in [4usize, 4, 9] {
        let good = entries(n, 5 + n as u64);
        let f = |i: usize, j: usize| good[i + n * j];
        ws.refactor_from_fn(n, f).unwrap();
        // A zero column is singular.
        let singular = |i: usize, j: usize| if j == 1 { 0.0 } else { good[i + n * j] };
        assert_eq!(
            ws.refactor_from_fn(n, singular).err(),
            Lu::from_fn(n, singular).err()
        );
        assert_eq!(
            ws.refactor_from_fn(n, singular).err(),
            Some(LinalgError::Singular)
        );
        // A NaN anywhere is NotFinite, before any factoring.
        let nan = |i: usize, j: usize| {
            if (i, j) == (2, 3) {
                f64::NAN
            } else {
                good[i + n * j]
            }
        };
        assert_eq!(
            ws.refactor_from_fn(n, nan).err(),
            Some(LinalgError::NotFinite)
        );
        assert_eq!(Lu::from_fn(n, nan).err(), Some(LinalgError::NotFinite));
        // The workspace factors again after an error and matches a fresh one.
        ws.refactor_from_fn(n, f).unwrap();
        same(
            &ws,
            &Lu::from_fn(n, f).unwrap(),
            n,
            &format!("after errors n {n}"),
        );
    }
}

#[test]
fn refactor_and_solve_allocate_nothing_after_the_first() {
    for n in [3usize, 8, 40, 130] {
        let mut ws = Lu::default();
        let mut b = vec![1.0; n];
        let a0 = entries(n, 1);
        ws.refactor_from_fn(n, |i, j| a0[i + n * j]).unwrap();
        ws.solve(&mut b).unwrap();
        let before = ALLOCS.with(Cell::get);
        for round in 0..10u64 {
            let a = entries(n, 100 + round);
            ws.refactor_from_fn(n, |i, j| a[i + n * j]).unwrap();
            ws.solve(&mut b).unwrap();
            ws.solve_transpose(&mut b).unwrap();
        }
        let count = ALLOCS.with(Cell::get) - before;
        // The test builds `entries` (one allocation per round); the refactor and the solves
        // allocate nothing.
        assert_eq!(count, 10, "n = {n}: {count} allocations in 10 rounds");
    }
}
