//! `Condenser::heap_bytes` against the memory that the allocator handed out.

use pc_linalg::{BlockSystem, CondenseShape, Condenser};
use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicUsize, Ordering};

struct Count;

static HELD: AtomicUsize = AtomicUsize::new(0);

// SAFETY: every call goes to the system allocator with its own arguments.
unsafe impl GlobalAlloc for Count {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        HELD.fetch_add(l.size(), Ordering::Relaxed);
        // SAFETY: the caller's contract is that of `System.alloc`.
        unsafe { System.alloc(l) }
    }

    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        HELD.fetch_sub(l.size(), Ordering::Relaxed);
        // SAFETY: the caller's contract is that of `System.dealloc`.
        unsafe { System.dealloc(p, l) }
    }
}

#[global_allocator]
static ALLOCATOR: Count = Count;

/// The one test of this program, so that no other thread allocates beside it. Random
/// entries fill L and U with many times the entries of the reduced matrix, which a count
/// from the shape does not see.
#[test]
fn heap_bytes_is_about_what_a_condenser_holds() {
    let mut x = 12345_u64;
    let mut unit = move || {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        (x % 20001) as f64 / 10000.0 - 1.0
    };
    for (n, m, nint, k) in [
        (2, 4, 40, 1),
        (3, 4, 100, 1),
        (14, 4, 40, 1),
        (2, 4, 300, 2),
        (8, 7, 100, 2),
    ] {
        let s = CondenseShape::new(n, m, nint, k).unwrap();
        let blocks: Vec<f64> = (0..s.nint() * s.block_rows() * s.block_cols())
            .map(|_| unit())
            .collect();
        let bc: Vec<f64> = (0..n * (2 * n + k)).map(|_| unit()).collect();
        let border: Vec<f64> = (0..k * s.dim()).map(|_| unit()).collect();
        let rhs: Vec<f64> = (0..s.dim()).map(|_| unit()).collect();
        let mut sol = vec![0.0; s.dim()];
        let before = HELD.load(Ordering::Relaxed);
        let mut c = Condenser::new(s).unwrap();
        let sys = BlockSystem {
            blocks: &blocks,
            bc: &bc,
            border: &border,
        };
        // The second and third solve reuse the pattern of the first.
        for _ in 0..3 {
            c.solve(&sys, &rhs, &mut sol, false).unwrap();
        }
        let held = HELD.load(Ordering::Relaxed) - before;
        let said = c.heap_bytes();
        assert!(
            said > held / 5 * 3 && said < held / 5 * 8,
            "{s:?}: holds {held}, says {said}"
        );
    }
}
