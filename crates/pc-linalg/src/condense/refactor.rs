//! The reduced LU once more on the pattern and pivot order of the last factorization by
//! faer.
//!
//! While a branch is followed, the reduced matrix changes little from one solve to the
//! next, so partial pivoting mostly picks the same rows again. The patterns of L and U are
//! then the same too, and the numeric part of a left-looking column LU on a known pattern
//! and pivot order gives the factors without the search for the pattern (Gilbert and
//! Peierls, SIAM J. Sci. Stat. Comput. 9, 1988; Davis, Direct Methods for Sparse Linear
//! Systems, 2006, chapter 6).
//!
//! Every pivot is checked. It is kept only while it is strictly larger in magnitude than
//! every other candidate of its column, which is when partial pivoting has to take the
//! same row. A tie, a NaN or a larger candidate sends the matrix back to the full
//! factorization.
//!
//! The patterns are read from faer's factorization, and each column is eliminated in the
//! order in which its entries of U are stored. That is the order in which faer 0.24.4
//! computed them, so the factors have the same bits as a full factorization.
//! The unit test `a_reused_condenser_gives_the_bits_of_a_new_one` holds this for the version
//! of faer in use.

use faer::perm::PermRef;
use faer::sparse::linalg::lu::simplicial::SimplicialLu;
use faer::sparse::{SparseColMatRef, SymbolicSparseColMatRef};

/// The patterns in faer's factorization may be used again.
const HELD: u8 = 1;
/// The current factors are `lx` and `ux`, not the values in faer's factorization.
const ACTIVE: u8 = 1 << 1;
/// A buffer could not be allocated, so every factorization is a full one from now on.
const OFF: u8 = 1 << 2;

/// Attempts that fail in a row before some factorizations go without one. An attempt
/// pays already when one in three works, so only a long run of misses is worth leaving.
/// With 3 instead of 8 a 14-state cycle (58 percent of attempts work) lost a third of
/// what the attempts gain.
const MISSES_BEFORE_WAIT: u32 = 8;
/// After that many misses the next 2 factorizations go without an attempt, then 4, 8 and
/// so on up to 2 to this power.
const LONGEST_WAIT_BITS: u32 = 5;

/// Values of L and U on faer's patterns, and whether another attempt is worth it.
#[derive(Default)]
pub(super) struct Refactor {
    lx: Vec<f64>,
    ux: Vec<f64>,
    flags: u8,
    /// Attempts that failed since the last one that worked.
    misses: u32,
    /// Factorizations left before the next attempt.
    wait: u32,
}

impl Refactor {
    /// Factors `a` on the patterns and pivot order of `lu`, whose columns are taken in
    /// the order `col_perm` and whose pivot row of position j is the row i with
    /// `row_pos[i] == j`. `work` has one value per row and is overwritten.
    ///
    /// `false` when there is nothing to build on or a pivot would not be the same. The
    /// caller then factors `a` in full into `lu` and calls [`Refactor::hold`].
    pub(super) fn attempt(
        &mut self,
        lu: &SimplicialLu<usize, f64>,
        row_pos: &[usize],
        col_perm: PermRef<'_, usize>,
        a: SparseColMatRef<'_, usize, f64>,
        work: &mut [f64],
    ) -> bool {
        self.flags &= !ACTIVE;
        if self.flags & (HELD | OFF) != HELD {
            return false;
        }
        if self.wait > 0 {
            self.wait -= 1;
            return false;
        }
        let l = lu.l_factor_unsorted().symbolic();
        let u = lu.u_factor_unsorted().symbolic();
        if !(sized(&mut self.lx, l.row_idx().len()) && sized(&mut self.ux, u.row_idx().len())) {
            self.lx = Vec::new();
            self.ux = Vec::new();
            self.flags |= OFF;
            return false;
        }
        let cols = col_perm.arrays().0;
        if eliminate(l, u, row_pos, cols, a, &mut self.lx, &mut self.ux, work) {
            self.misses = 0;
            self.flags |= ACTIVE;
            return true;
        }
        self.misses = self.misses.saturating_add(1);
        if self.misses >= MISSES_BEFORE_WAIT {
            let bits = (self.misses - MISSES_BEFORE_WAIT + 1).min(LONGEST_WAIT_BITS);
            self.wait = 1 << bits;
        }
        false
    }

    /// The full factorization is about to write its patterns. Until [`Refactor::hold`]
    /// there are none to build on.
    pub(super) fn release(&mut self) {
        self.flags &= !HELD;
    }

    /// A full factorization succeeded: its patterns can be used again.
    pub(super) fn hold(&mut self) {
        self.flags |= HELD;
    }

    /// L and U of the last [`Refactor::attempt`] that worked, on the patterns of `lu`.
    /// `None` when the current factors are the ones in `lu`.
    #[allow(clippy::type_complexity)]
    pub(super) fn factors<'a>(
        &'a self,
        lu: &'a SimplicialLu<usize, f64>,
    ) -> Option<(
        SparseColMatRef<'a, usize, f64>,
        SparseColMatRef<'a, usize, f64>,
    )> {
        (self.flags & ACTIVE != 0).then(|| {
            (
                SparseColMatRef::new(lu.l_factor_unsorted().symbolic(), &self.lx[..]),
                SparseColMatRef::new(lu.u_factor_unsorted().symbolic(), &self.ux[..]),
            )
        })
    }
}

/// Makes `v` `len` long without an abort when memory runs out.
fn sized(v: &mut Vec<f64>, len: usize) -> bool {
    if v.len() != len {
        v.clear();
        if v.try_reserve_exact(len).is_err() {
            return false;
        }
        v.resize(len, 0.0);
    }
    true
}

/// The numeric factorization column by column. L stores the unit diagonal first in each
/// column and U stores the pivot last, both with rows numbered by pivot position.
#[allow(clippy::too_many_arguments)]
fn eliminate(
    l: SymbolicSparseColMatRef<'_, usize>,
    u: SymbolicSparseColMatRef<'_, usize>,
    row_pos: &[usize],
    cols: &[usize],
    a: SparseColMatRef<'_, usize, f64>,
    lx: &mut [f64],
    ux: &mut [f64],
    work: &mut [f64],
) -> bool {
    let (lp, li) = (l.col_ptr(), l.row_idx());
    let (up, ui) = (u.col_ptr(), u.row_idx());
    let (ap, ai, av) = (a.symbolic().col_ptr(), a.symbolic().row_idx(), a.val());
    work.fill(0.0);
    for (j, &col) in cols.iter().enumerate() {
        for p in ap[col]..ap[col + 1] {
            work[row_pos[ai[p]]] += av[p];
        }
        // Each entry of U above the diagonal is final when its turn comes, and its column
        // of L is then subtracted from the rows below.
        let diag = up[j + 1] - 1;
        for e in up[j]..diag {
            let k = ui[e];
            let ukj = work[k];
            work[k] = 0.0;
            ux[e] = ukj;
            let below = lp[k] + 1..lp[k + 1];
            for (&i, &lik) in li[below.clone()].iter().zip(&lx[below]) {
                work[i] -= lik * ukj;
            }
        }
        let pivot = work[j];
        work[j] = 0.0;
        let (first, end) = (lp[j] + 1, lp[j + 1]);
        let size = pivot.abs();
        // With a NaN on either side the comparison is false, as it has to be.
        if !li[first..end].iter().all(|&i| size > work[i].abs()) {
            return false;
        }
        ux[diag] = pivot;
        let inverse = pivot.recip();
        lx[first - 1] = 1.0;
        for q in first..end {
            let i = li[q];
            lx[q] = work[i] * inverse;
            work[i] = 0.0;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use faer::dyn_stack::{MemBuffer, MemStack};
    use faer::sparse::linalg::lu::simplicial::{
        factorize_simplicial_numeric_lu, factorize_simplicial_numeric_lu_scratch,
    };
    use faer::sparse::{SparseColMat, Triplet};

    use super::super::{BlockSystem, CondenseShape, Condenser};
    use super::*;
    use crate::dense::testutil::Rng;

    /// A small matrix whose pattern is every entry, with faer's factorization of it.
    struct Full {
        a: SparseColMat<usize, f64>,
        order: Vec<usize>,
        order_inv: Vec<usize>,
        row: Vec<usize>,
        row_pos: Vec<usize>,
        lu: SimplicialLu<usize, f64>,
    }

    impl Full {
        /// `values` column-major, n by n.
        fn new(n: usize, values: &[f64]) -> Full {
            let t: Vec<Triplet<usize, usize, f64>> = (0..n * n)
                .map(|p| Triplet::new(p % n, p / n, values[p]))
                .collect();
            let mut f = Full {
                a: SparseColMat::try_new_from_triplets(n, n, &t).unwrap(),
                order: (0..n).collect(),
                order_inv: (0..n).collect(),
                row: vec![0; n],
                row_pos: vec![0; n],
                lu: SimplicialLu::new(),
            };
            f.factor();
            f
        }

        fn factor(&mut self) {
            let n = self.row.len();
            let mut buf =
                MemBuffer::new(factorize_simplicial_numeric_lu_scratch::<usize, f64>(n, n));
            factorize_simplicial_numeric_lu(
                &mut self.row,
                &mut self.row_pos,
                &mut self.lu,
                self.a.as_ref(),
                PermRef::new_checked(&self.order, &self.order_inv, n),
                MemStack::new(&mut buf),
            )
            .unwrap();
        }

        /// An attempt on the patterns of `self` with the values `values`.
        fn attempt(&self, again: &mut Refactor, values: &[f64]) -> bool {
            let n = self.row.len();
            let a = SparseColMatRef::new(self.a.symbolic(), values);
            let mut work = vec![7.0; n];
            again.attempt(
                &self.lu,
                &self.row_pos,
                PermRef::new_checked(&self.order, &self.order_inv, n),
                a,
                &mut work,
            )
        }

        /// The values of L and U that `again` holds, and those of faer on the same
        /// matrix, up to the lengths that the patterns use.
        fn compare(&self, again: &Refactor, values: &[f64]) {
            let n = self.row.len();
            let fresh = Full::new(n, values);
            assert_eq!(fresh.row, self.row, "pivot order of {values:?}");
            let (l, u) = again.factors(&self.lu).unwrap();
            for (mine, theirs) in [
                (l, fresh.lu.l_factor_unsorted()),
                (u, fresh.lu.u_factor_unsorted()),
            ] {
                let end = theirs.symbolic().col_ptr()[n];
                assert_eq!(mine.symbolic().col_ptr(), theirs.symbolic().col_ptr());
                assert_eq!(
                    mine.symbolic().row_idx()[..end],
                    theirs.symbolic().row_idx()[..end]
                );
                for (p, (x, y)) in mine.val()[..end].iter().zip(theirs.val()).enumerate() {
                    assert_eq!(x.to_bits(), y.to_bits(), "entry {p} of {values:?}: {x} {y}");
                }
            }
        }
    }

    fn held(f: &Full) -> Refactor {
        let mut again = Refactor::default();
        assert!(!f.attempt(&mut again, f.a.val()), "nothing to build on yet");
        again.hold();
        again
    }

    #[test]
    fn small_matrices_with_unusual_values_match_faer() {
        // One unknown: the only candidate is taken whatever it is.
        let one = Full::new(1, &[2.0]);
        let mut again = held(&one);
        for v in [
            3.0,
            -0.0,
            0.0,
            f64::INFINITY,
            f64::NEG_INFINITY,
            f64::NAN,
            f64::MIN_POSITIVE / 8.0,
        ] {
            assert!(one.attempt(&mut again, &[v]), "{v}");
            one.compare(&again, &[v]);
        }
        // Two unknowns, row 0 is the first pivot. A zero below it and in U, both signs.
        let two = Full::new(2, &[4.0, 1.0, 2.0, 3.0]);
        let mut again = held(&two);
        for v in [
            [4.0, 1.0, 2.0, 3.0],
            [-5.0, 0.0, 2.0, 3.0],
            [5.0, -0.0, -0.0, 3.0],
            [5.0, 1.0, 0.0, -0.0],
            [1e308, 1e-308, 1e308, -1e308],
        ] {
            assert!(two.attempt(&mut again, &v), "{v:?}");
            two.compare(&again, &v);
        }
    }

    #[test]
    fn a_pivot_that_is_not_strictly_the_largest_is_refused() {
        let two = Full::new(2, &[4.0, 1.0, 2.0, 3.0]);
        for v in [
            [1.0, 1.0, 2.0, 3.0],
            [1.0, -1.0, 2.0, 3.0],
            [1.0, 2.0, 2.0, 3.0],
            [0.0, -0.0, 2.0, 3.0],
            [f64::NAN, 1.0, 2.0, 3.0],
            [1.0, f64::NAN, 2.0, 3.0],
            [f64::INFINITY, f64::NEG_INFINITY, 2.0, 3.0],
        ] {
            let mut again = held(&two);
            assert!(!two.attempt(&mut again, &v), "{v:?}");
            assert!(again.factors(&two.lu).is_none());
        }
    }

    #[test]
    fn misses_in_a_row_make_it_wait_longer_each_time() {
        let two = Full::new(2, &[4.0, 1.0, 2.0, 3.0]);
        let (good, bad) = ([4.0, 1.0, 2.0, 3.0], [1.0, 4.0, 2.0, 3.0]);
        let mut again = held(&two);
        // Two misses, then a success that forgets them.
        for _ in 0..MISSES_BEFORE_WAIT - 1 {
            assert!(!two.attempt(&mut again, &bad));
        }
        assert_eq!((again.misses, again.wait), (MISSES_BEFORE_WAIT - 1, 0));
        assert!(two.attempt(&mut again, &good));
        assert_eq!((again.misses, again.wait), (0, 0));
        for _ in 0..MISSES_BEFORE_WAIT {
            assert!(!two.attempt(&mut again, &bad));
        }
        for bits in 1..=LONGEST_WAIT_BITS + 2 {
            let wait = 1 << bits.min(LONGEST_WAIT_BITS);
            assert_eq!(again.wait, wait, "wait number {bits}");
            // Good values are not looked at while it waits.
            for _ in 0..wait {
                assert!(!two.attempt(&mut again, &good));
                assert!(again.factors(&two.lu).is_none());
            }
            assert!(!two.attempt(&mut again, &bad));
        }
        for _ in 0..again.wait {
            assert!(!two.attempt(&mut again, &good));
        }
        assert!(two.attempt(&mut again, &good));
        assert_eq!((again.misses, again.wait), (0, 0));
        two.compare(&again, &good);
    }

    #[test]
    fn without_memory_it_stays_with_the_full_factorization() {
        let mut v = vec![1.0; 3];
        assert!(!sized(&mut v, usize::MAX / 16));
        let two = Full::new(2, &[4.0, 1.0, 2.0, 3.0]);
        let mut again = held(&two);
        again.flags |= OFF;
        assert!(!two.attempt(&mut again, two.a.val()));
        again.hold();
        assert!(!two.attempt(&mut again, two.a.val()));
        assert!(again.factors(&two.lu).is_none());
    }

    /// The parts of a block system.
    #[derive(Clone)]
    struct Parts {
        blocks: Vec<f64>,
        bc: Vec<f64>,
        border: Vec<f64>,
    }

    impl Parts {
        fn len(s: &CondenseShape) -> (usize, usize, usize) {
            (
                s.nint() * s.block_rows() * s.block_cols(),
                s.n() * (2 * s.n() + s.k()),
                s.k() * s.dim(),
            )
        }

        fn new(s: &CondenseShape, mut value: impl FnMut() -> f64) -> Parts {
            let (a, b, c) = Parts::len(s);
            Parts {
                blocks: (0..a).map(|_| value()).collect(),
                bc: (0..b).map(|_| value()).collect(),
                border: (0..c).map(|_| value()).collect(),
            }
        }

        fn each(&mut self) -> impl Iterator<Item = &mut f64> {
            self.blocks
                .iter_mut()
                .chain(&mut self.bc)
                .chain(&mut self.border)
        }

        fn view(&self) -> BlockSystem<'_> {
            BlockSystem {
                blocks: &self.blocks,
                bc: &self.bc,
                border: &self.border,
            }
        }
    }

    fn used_again(c: &Condenser) -> bool {
        c.red.again.factors(&c.red.lu).is_some()
    }

    /// `kept` and a new `Condenser`, which has nothing to build on, give the same bits
    /// and the same errors for `sys` in every call that reads the reduced factors.
    fn same_as_new(kept: &mut Condenser, sys: &Parts, rhs: &[f64], parallel: bool, factor: bool) {
        let s = kept.shape();
        let mut new = Condenser::new(s).unwrap();
        let (mut a, mut b) = (vec![0.0; s.dim()], vec![0.0; s.dim()]);
        let check = |a: &[f64], b: &[f64], what: &str| {
            for (i, (x, y)) in a.iter().zip(b).enumerate() {
                assert_eq!(x.to_bits(), y.to_bits(), "{what} {s:?} index {i}: {x} {y}");
            }
        };
        let (ka, na) = if factor {
            (
                kept.factor(&sys.view(), parallel),
                new.factor(&sys.view(), parallel),
            )
        } else {
            (
                kept.solve(&sys.view(), rhs, &mut a, parallel),
                new.solve(&sys.view(), rhs, &mut b, parallel),
            )
        };
        assert_eq!(ka, na, "{s:?}");
        if ka.is_err() {
            return;
        }
        check(&a, &b, "solve");
        for _ in 0..2 {
            let ka = kept.solve_factored(rhs, &mut a, parallel);
            assert_eq!(ka, new.solve_factored(rhs, &mut b, parallel));
            if ka.is_ok() {
                check(&a, &b, "solve_factored");
            }
            let ka = kept.solve_transpose_factored(rhs, &mut a, parallel);
            assert_eq!(ka, new.solve_transpose_factored(rhs, &mut b, parallel));
            if ka.is_ok() {
                check(&a, &b, "solve_transpose_factored");
            }
        }
    }

    /// Random systems that change a little or a lot from step to step, with ties, exact
    /// zeros of both signs, very large ratios and mostly zero blocks. This is the guard
    /// for a new version of faer.
    #[test]
    fn a_reused_condenser_gives_the_bits_of_a_new_one() {
        let mut rng = Rng(0x9e37_79b9);
        let mut used = [0u32; 4];
        for case in 0..1200 {
            let kind = case % 4;
            let mut pick = |n: usize| ((rng.unit() + 1.0) * 0.5 * n as f64) as usize % n;
            let (n, m) = (1 + pick(4), 2 + pick(3));
            let (nint, k) = (1 + pick(6), pick(3));
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let value = |rng: &mut Rng| match kind {
                0 => rng.unit(),
                1 => {
                    let t = [0.0, 1.0, -1.0, 2.0, 0.5, -0.0, 0.0, 0.0];
                    t[((rng.unit() + 1.0) * 4.0) as usize % 8]
                }
                2 => rng.unit() * 2f64.powi((rng.unit() * 60.0) as i32 * 9),
                _ => {
                    let v = rng.unit();
                    if rng.unit() < -1.0 / 3.0 { v } else { 0.0 }
                }
            };
            let mut sys = Parts::new(&s, || value(&mut rng));
            let mut kept = Condenser::new(s).unwrap();
            for step in 0..8 {
                if step > 0 {
                    let amp = if step % 4 == 3 { 1.0 } else { 1e-3 };
                    for v in sys.each() {
                        if kind != 1 {
                            *v *= 1.0 + amp * rng.unit();
                        } else if rng.unit() < -0.95 {
                            *v = value(&mut rng);
                        }
                    }
                }
                let rhs: Vec<f64> = (0..s.dim())
                    .map(|_| {
                        if kind == 2 {
                            rng.unit()
                        } else {
                            value(&mut rng)
                        }
                    })
                    .collect();
                let parallel = rng.unit() < -0.6;
                let factor = rng.unit() < -0.33;
                same_as_new(&mut kept, &sys, &rhs, parallel, factor);
                used[kind] += u32::from(used_again(&kept));
            }
        }
        // Without this the test would pass with no second factorization on a pattern.
        assert!(used.iter().all(|&u| u > 50), "{used:?}");
    }

    #[test]
    fn errors_and_the_scaled_retry_leave_nothing_behind() {
        let mut rng = Rng(11);
        for (n, m, nint, k) in [(1, 2, 1, 0), (2, 3, 4, 2), (3, 4, 5, 1)] {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let bcols = s.block_cols();
            let mut good = Parts::new(&s, || rng.unit());
            for j in 0..nint {
                for r in 0..s.block_rows() {
                    good.blocks[j * s.block_rows() * bcols + r + s.block_rows() * r] +=
                        bcols as f64;
                }
            }
            for c in 0..n {
                good.bc[c + n * (n + c)] += (2 * n + k) as f64;
            }
            for r in 0..k {
                good.border[r + k * (n * (nint * m + 1) + r)] += s.dim() as f64;
            }
            let rhs: Vec<f64> = (0..s.dim()).map(|_| rng.unit()).collect();
            // A zero boundary row is a singular reduced system, a huge one overflows, and
            // a tiny one needs the scaled retry.
            let changed = |factor: f64| {
                let mut p = good.clone();
                for q in 0..2 * n + k {
                    p.bc[n * q] *= factor;
                }
                p
            };
            let mut kept = Condenser::new(s).unwrap();
            for sys in [
                good.clone(),
                changed(0.0),
                good.clone(),
                changed(1e308),
                good.clone(),
                changed(1e-300),
                changed(1e-300),
                good.clone(),
                good.clone(),
            ] {
                same_as_new(&mut kept, &sys, &rhs, false, false);
            }
            assert!(used_again(&kept), "{s:?}");
        }
    }
}
