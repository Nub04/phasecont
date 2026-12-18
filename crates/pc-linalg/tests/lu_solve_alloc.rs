//! A solve with an existing `Lu` takes its scratch memory from a per-thread buffer, so after the
//! first call it allocates nothing.

use pc_linalg::Lu;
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

fn allocations<R>(f: impl FnOnce() -> R) -> (R, u64) {
    let before = ALLOCS.with(Cell::get);
    let r = f();
    (r, ALLOCS.with(Cell::get) - before)
}

#[test]
fn solves_allocate_nothing_after_the_first() {
    for n in [3usize, 8, 40, 130] {
        let a: Vec<f64> = (0..n * n)
            .map(|k| {
                let (i, j) = (k % n, k / n);
                if i == j {
                    n as f64 + 1.0
                } else {
                    ((i * 7 + j * 3) % 5) as f64 * 0.1
                }
            })
            .collect();
        let lu = Lu::new(&a, n).unwrap();
        let mut b = vec![1.0; n];
        lu.solve(&mut b).unwrap();
        lu.solve_transpose(&mut b).unwrap();
        let ((), count) = allocations(|| {
            for _ in 0..10 {
                lu.solve(&mut b).unwrap();
                lu.solve_transpose(&mut b).unwrap();
            }
        });
        assert_eq!(count, 0, "n = {n}: 20 solves allocated {count} times");
    }
}
