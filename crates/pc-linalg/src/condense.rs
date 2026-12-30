//! Condensation of parameters for the bordered block systems of orthogonal collocation
//! (Doedel, Keller and Kernévez 1991, Part II).
//!
//! The unknowns are u_0, ..., u_{Nm} (n values each) followed by k extras, so the
//! dimension is n(Nm+1)+k. The rows are N interval blocks of nm rows, then n boundary
//! rows, then k dense border rows. Interval j couples u_{jm}, ..., u_{jm+m} and the
//! extras. A dense LU of each interval's interior columns removes u_{jm+1}, ...,
//! u_{jm+m-1}. What is left is a sparse system in the mesh values u_{jm} and the extras,
//! of dimension n(N+1)+k, which faer's simplicial sparse LU solves. A back substitution
//! per interval then recovers the interior values.
//!
//! Where the reduced system was factored before, the same pivots are tried first on the
//! stored patterns, without the search for them.
//!
//! [`Condenser::factor`] keeps the interval factorizations and the reduced LU, so that
//! [`Condenser::solve_factored`] and [`Condenser::solve_transpose_factored`] solve with
//! A and A^T for further right-hand sides. The transposed solve runs the steps of the
//! block elimination in reverse: the interval triangles, the reduced system, then the
//! interval triangles again.
//!
//! The intervals can be condensed in parallel on the current rayon pool. Each interval
//! works only on its own slot of the store, and the border rows sum the interval
//! contributions in interval order, so the result has the same bits at every thread
//! count.

use faer::dyn_stack::{MemBuffer, MemStack, StackReq};
use faer::linalg::lu::partial_pivoting::factor::{lu_in_place, lu_in_place_scratch};
use faer::linalg::matmul::matmul;
use faer::linalg::triangular_solve::{
    solve_lower_triangular_in_place, solve_unit_lower_triangular_in_place,
    solve_unit_upper_triangular_in_place, solve_upper_triangular_in_place,
};
use faer::perm::{PermRef, permute_rows_in_place};
use faer::prelude::{Reborrow, ReborrowMut};
use faer::sparse::linalg::lu::simplicial::{
    SimplicialLu, factorize_simplicial_numeric_lu, factorize_simplicial_numeric_lu_scratch,
    solve_in_place_scratch, solve_transpose_in_place_scratch,
};
use faer::sparse::linalg::lu::{LuSymbolicParams, SymbolicLu, factorize_symbolic_lu};
use faer::sparse::linalg::triangular_solve::{
    solve_unit_lower_triangular_in_place as sparse_unit_lower,
    solve_unit_lower_triangular_transpose_in_place as sparse_unit_lower_t,
    solve_upper_triangular_in_place as sparse_upper,
    solve_upper_triangular_transpose_in_place as sparse_upper_t,
};
use faer::sparse::linalg::{LuError, SupernodalThreshold};
use faer::sparse::{
    CreationError, FaerError, SparseColMat, SparseColMatRef, SymbolicSparseColMat, Triplet,
};
use faer::{Accum, Conj, MatMut, MatRef, Par};
use rayon::prelude::*;

use crate::dense::{LinalgError, Lu, packed_room, product_numbers, reflector_room};
use crate::scale::{MARGIN, column_exponent, row_exponent, times_pow2};

mod refactor;
use refactor::Refactor;

/// The interval work above which [`CondenseShape::parallel_pays`] holds. Measured with
/// `timing_sequential_and_parallel` in release mode on 12 logical CPUs (m = 4, k = 2):
/// on the default pool of 12 threads a parallel solve took 1.2 to 1.5 times less time
/// from n = 10 and N = 320 (work 2.0e7), and more time below about 1e7, by up to 50
/// times at n = 2 and N = 20.
pub const PARALLEL_WORK: usize = 20_000_000;

/// Sizes of a block system: n states, m collocation points per interval, N intervals
/// and k extra unknowns with one border row each.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CondenseShape {
    n: usize,
    m: usize,
    nint: usize,
    k: usize,
}

impl CondenseShape {
    /// `BadShape` when n is 0, m is below 2, N is 0, or a size the solver forms does not
    /// fit in `usize`.
    pub fn new(n: usize, m: usize, nint: usize, k: usize) -> Result<Self, LinalgError> {
        if n == 0 || m < 2 || nint == 0 || sizes(n, m, nint, k).is_none() {
            return Err(LinalgError::BadShape);
        }
        Ok(CondenseShape { n, m, nint, k })
    }

    /// Number of states n.
    pub fn n(&self) -> usize {
        self.n
    }

    /// Collocation points per interval m.
    pub fn m(&self) -> usize {
        self.m
    }

    /// Number of intervals N.
    pub fn nint(&self) -> usize {
        self.nint
    }

    /// Number of extra unknowns and border rows k.
    pub fn k(&self) -> usize {
        self.k
    }

    /// Dimension of the full system, n(Nm+1)+k.
    pub fn dim(&self) -> usize {
        self.n * (self.nint * self.m + 1) + self.k
    }

    /// Rows of one interval block, nm.
    pub fn block_rows(&self) -> usize {
        self.n * self.m
    }

    /// Columns of one interval block, n(m+1)+k.
    pub fn block_cols(&self) -> usize {
        self.n * (self.m + 1) + self.k
    }

    /// Dimension of the reduced system, n(N+1)+k.
    pub fn reduced_dim(&self) -> usize {
        self.n * (self.nint + 1) + self.k
    }

    /// Whether condensing the intervals in parallel pays: when the interval
    /// eliminations take about N nm ni (ni + 2n + k + 1) multiply-adds, at least
    /// [`PARALLEL_WORK`].
    pub fn parallel_pays(&self) -> bool {
        let (nm, ni, ne) = (self.block_rows(), self.ni(), self.ne());
        let work = self
            .nint
            .saturating_mul(nm)
            .saturating_mul(ni)
            .saturating_mul(ni + ne + 1);
        work >= PARALLEL_WORK
    }

    /// Interior columns of one interval, n(m-1).
    fn ni(&self) -> usize {
        self.n * (self.m - 1)
    }

    /// Columns left after condensation: u_{jm}, u_{jm+m} and the extras, 2n+k.
    fn ne(&self) -> usize {
        2 * self.n + self.k
    }

    /// Length of one interval's slot in the store: the LU of the interior columns
    /// (nm by ni), Y (nm by ne+1), the border contribution (k by ne+1) and g (ni by k).
    fn stride(&self) -> usize {
        let (nm, ni, ne, k) = (self.block_rows(), self.ni(), self.ne(), self.k);
        nm * ni + nm * (ne + 1) + k * (ne + 1) + ni * k
    }

    /// Structural nonzeros of the reduced matrix.
    fn reduced_nnz(&self) -> usize {
        let (n, k) = (self.n, self.k);
        self.nint * n * self.ne() + n * (2 * n + k) + k * self.reduced_dim()
    }
}

/// Checks that every size the solver forms fits in `usize`.
fn sizes(n: usize, m: usize, nint: usize, k: usize) -> Option<()> {
    let nm = n.checked_mul(m)?;
    let bcols = n.checked_mul(m.checked_add(1)?)?.checked_add(k)?;
    let dim = n
        .checked_mul(nint.checked_mul(m)?.checked_add(1)?)?
        .checked_add(k)?;
    nint.checked_mul(nm)?.checked_mul(bcols)?;
    k.checked_mul(dim)?;
    let ni = n.checked_mul(m - 1)?;
    let ne1 = n.checked_mul(2)?.checked_add(k)?.checked_add(1)?;
    let stride = nm
        .checked_mul(ni)?
        .checked_add(nm.checked_mul(ne1)?)?
        .checked_add(k.checked_mul(ne1)?)?
        .checked_add(ni.checked_mul(k)?)?;
    nint.checked_mul(stride)?;
    let rdim = n.checked_mul(nint.checked_add(1)?)?.checked_add(k)?;
    let rb = k.checked_mul(rdim)?;
    nint.checked_mul(n)?
        .checked_mul(ne1 - 1)?
        .checked_add(n.checked_mul(ne1 - 1)?)?
        .checked_add(rb)?;
    Some(())
}

/// The matrix of a block system, all parts column-major.
///
/// `blocks` holds the N interval blocks one after another, block j at offset
/// j·nm·(n(m+1)+k). Its columns are u_{jm}, ..., u_{jm+m}, then the extras. `bc` is the
/// n by 2n+k boundary block with columns u_0, u_{Nm}, then the extras. `border` is the
/// k by n(Nm+1)+k matrix of the border rows over all unknowns. The right-hand side has
/// the same row order: the interval rows, the boundary rows, then the border rows.
#[derive(Clone, Copy, Debug)]
pub struct BlockSystem<'a> {
    pub blocks: &'a [f64],
    pub bc: &'a [f64],
    pub border: &'a [f64],
}

/// Workspace of one condensation job.
struct Work {
    buf: MemBuffer,
    perm_inv: Vec<usize>,
}

impl Work {
    fn try_new(s: &CondenseShape) -> Result<Work, LinalgError> {
        let nm = s.block_rows();
        let req = lu_in_place_scratch::<usize, f64>(nm, s.ni(), Par::Seq, Default::default());
        Ok(Work {
            buf: MemBuffer::try_new(req).map_err(|_| LinalgError::OutOfMemory)?,
            perm_inv: try_filled(nm, 0)?,
        })
    }
}

/// Sparsity pattern, symbolic factorization and buffers of the reduced system. They
/// depend on the shape only, so `Condenser::new` builds them once.
struct Reduced {
    symbolic: SymbolicSparseColMat<usize>,
    sym: SymbolicLu<usize>,
    /// Index into `vals` of each entry in the order `for_each_entry` visits them.
    pos: Vec<usize>,
    vals: Vec<f64>,
    /// Right-hand side, then the solution.
    x: Vec<f64>,
    /// The k border rows over the reduced unknowns, row-major.
    rb: Vec<f64>,
    row_perm: Vec<usize>,
    row_perm_inv: Vec<usize>,
    lu: SimplicialLu<usize, f64>,
    /// The factors on the patterns of `lu`, when the pivots stayed the same.
    again: Refactor,
    buf: MemBuffer,
}

/// Where the value of a reduced entry comes from.
#[derive(Clone, Copy)]
enum Entry {
    /// Row i of the condensed rows of interval j, remaining column q.
    Y { j: usize, i: usize, q: usize },
    /// Boundary row c, column q of `bc`.
    Bc { c: usize, q: usize },
    /// Border row r, reduced column `col`.
    Border { r: usize, col: usize },
}

/// Reduced column of remaining column q of interval j. The end point of interval j is
/// the start of interval j+1, so its columns follow those of u_{jm}.
fn reduced_col(s: &CondenseShape, j: usize, q: usize) -> usize {
    let n = s.n;
    if q < 2 * n {
        j * n + q
    } else {
        n * (s.nint + 1) + (q - 2 * n)
    }
}

/// Reduced column of column q of the boundary block.
fn bc_col(s: &CondenseShape, q: usize) -> usize {
    let n = s.n;
    if q < n {
        q
    } else if q < 2 * n {
        s.nint * n + (q - n)
    } else {
        n * (s.nint + 1) + (q - 2 * n)
    }
}

/// Block column of remaining column q: u_{jm} is block columns 0..n, and u_{jm+m} and
/// the extras follow the ni interior columns.
fn rest_col(s: &CondenseShape, q: usize) -> usize {
    if q < s.n { q } else { q + s.ni() }
}

/// Visits the reduced entries in a fixed order: the condensed rows of each interval,
/// the boundary rows, then the dense border rows. No (row, column) pair repeats.
fn for_each_entry(s: &CondenseShape, mut f: impl FnMut(usize, usize, Entry)) {
    let (n, nint, k) = (s.n, s.nint, s.k);
    for j in 0..nint {
        for i in 0..n {
            for q in 0..s.ne() {
                f(j * n + i, reduced_col(s, j, q), Entry::Y { j, i, q });
            }
        }
    }
    for c in 0..n {
        for q in 0..2 * n + k {
            f(nint * n + c, bc_col(s, q), Entry::Bc { c, q });
        }
    }
    let nmesh = n * (nint + 1);
    for r in 0..k {
        for col in 0..s.reduced_dim() {
            f(nmesh + r, col, Entry::Border { r, col });
        }
    }
}

/// A vector of `len` copies of `v`, or `OutOfMemory` instead of an abort.
fn try_filled<T: Clone>(len: usize, v: T) -> Result<Vec<T>, LinalgError> {
    let mut x = Vec::new();
    x.try_reserve_exact(len)
        .map_err(|_| LinalgError::OutOfMemory)?;
    x.resize(len, v);
    Ok(x)
}

fn faer_err(e: FaerError) -> LinalgError {
    match e {
        FaerError::OutOfMemory => LinalgError::OutOfMemory,
        _ => LinalgError::BadShape,
    }
}

/// Which pivot test a factorization uses.
#[derive(Clone, Copy)]
enum PivotLimit {
    /// Singular at a pivot of at most dim·EPSILON times the largest one.
    Plain,
    /// The scaled retry: singular at a pivot of at most [`MARGIN`] times the larger of the
    /// largest pivot and this size of the scaled system.
    Scaled(f64),
}

/// Relative pivot test on the diagonal of U, taken in elimination order. A pivot that is 0
/// or at most `limit` allows, against the largest pivot before the first non-finite one,
/// means `Singular`. A non-finite pivot after that (an overflow, since the input is
/// finite) means `NotFinite`.
fn check_pivots(
    diag: impl Iterator<Item = f64>,
    dim: usize,
    limit: PivotLimit,
) -> Result<(), LinalgError> {
    let mut umin = f64::INFINITY;
    let mut umax = 0.0_f64;
    let mut finite = true;
    for d in diag {
        if !d.is_finite() {
            finite = false;
            break;
        }
        umin = umin.min(d.abs());
        umax = umax.max(d.abs());
    }
    let low = match limit {
        PivotLimit::Plain => dim as f64 * f64::EPSILON * umax,
        PivotLimit::Scaled(size) => MARGIN * umax.max(size),
    };
    if umin == 0.0 || umin <= low {
        return Err(LinalgError::Singular);
    }
    if finite {
        Ok(())
    } else {
        Err(LinalgError::NotFinite)
    }
}

/// The exponents of a block system scaled by powers of two, `diag(2^-row) A diag(2^-col)`:
/// `row` in the order of the right-hand side, `col` in the order of the unknowns.
struct Scaling {
    row: Vec<i32>,
    col: Vec<i32>,
}

/// A block system scaled by powers of two, with its scaling and its largest entry.
struct ScaledSystem {
    blocks: Vec<f64>,
    bc: Vec<f64>,
    border: Vec<f64>,
    scaling: Scaling,
    size: f64,
}

impl ScaledSystem {
    fn system(&self) -> BlockSystem<'_> {
        BlockSystem {
            blocks: &self.blocks,
            bc: &self.bc,
            border: &self.border,
        }
    }

    /// Scales the columns and then the rows of `sys`, or the rows first, by the rules of
    /// [`column_exponent`] and [`row_exponent`]. `None` when nothing is scaled.
    fn new(
        s: &CondenseShape,
        sys: &BlockSystem<'_>,
        columns_first: bool,
    ) -> Result<Option<ScaledSystem>, LinalgError> {
        let dim = s.dim();
        let mut blocks = try_filled(sys.blocks.len(), 0.0)?;
        blocks.copy_from_slice(sys.blocks);
        let mut bc = try_filled(sys.bc.len(), 0.0)?;
        bc.copy_from_slice(sys.bc);
        let mut border = try_filled(sys.border.len(), 0.0)?;
        border.copy_from_slice(sys.border);
        let mut row = try_filled(dim, 0)?;
        let mut col = try_filled(dim, 0)?;
        let mut max = try_filled(dim, 0.0_f64)?;
        for columns in [columns_first, !columns_first] {
            max.fill(0.0);
            for_each_value(s, &mut blocks, &mut bc, &mut border, |i, j, v| {
                let k = if columns { j } else { i };
                max[k] = max[k].max(v.abs());
            });
            let e = if columns { &mut col } else { &mut row };
            for (e, &m) in e.iter_mut().zip(&max) {
                *e = if columns {
                    column_exponent(m)
                } else {
                    row_exponent(m)
                };
            }
            let e = &*e;
            for_each_value(s, &mut blocks, &mut bc, &mut border, |i, j, v| {
                *v = times_pow2(*v, -e[if columns { j } else { i }]);
            });
        }
        if row.iter().chain(&col).all(|&e| e == 0) {
            return Ok(None);
        }
        let mut size = 0.0_f64;
        for_each_value(s, &mut blocks, &mut bc, &mut border, |_, _, v| {
            size = size.max(v.abs());
        });
        Ok(Some(ScaledSystem {
            blocks,
            bc,
            border,
            scaling: Scaling { row, col },
            size,
        }))
    }
}

/// Visits every stored value of a block system with its row and its column in the full
/// matrix.
fn for_each_value(
    s: &CondenseShape,
    blocks: &mut [f64],
    bc: &mut [f64],
    border: &mut [f64],
    mut f: impl FnMut(usize, usize, &mut f64),
) {
    let (n, m, nint, k) = (s.n, s.m, s.nint, s.k);
    let (nm, bcols) = (s.block_rows(), s.block_cols());
    let extras = n * (nint * m + 1);
    for (j, blk) in blocks.chunks_mut(nm * bcols).enumerate() {
        for (q, column) in blk.chunks_mut(nm).enumerate() {
            let col = if q < n * (m + 1) {
                j * m * n + q
            } else {
                extras + q - n * (m + 1)
            };
            for (r, v) in column.iter_mut().enumerate() {
                f(j * nm + r, col, v);
            }
        }
    }
    for (q, column) in bc.chunks_mut(n).enumerate() {
        let col = if q < n {
            q
        } else if q < 2 * n {
            nint * m * n + q - n
        } else {
            extras + q - 2 * n
        };
        for (r, v) in column.iter_mut().enumerate() {
            f(nint * nm + r, col, v);
        }
    }
    if k > 0 {
        for (col, column) in border.chunks_mut(k).enumerate() {
            for (r, v) in column.iter_mut().enumerate() {
                f(nint * nm + n + r, col, v);
            }
        }
    }
}

/// `v[i] * 2^-e[i]`.
fn scale_by(v: &[f64], e: &[i32]) -> Result<Vec<f64>, LinalgError> {
    let mut out = try_filled(v.len(), 0.0)?;
    for ((o, &v), &e) in out.iter_mut().zip(v).zip(e) {
        *o = times_pow2(v, -e);
    }
    Ok(out)
}

/// Solver for block systems of one shape. It keeps the condensed intervals and the
/// reduced LU of the last system it factored, from which [`Condenser::monodromy`] forms
/// the monodromy matrix and the factored solves reuse the factorization.
pub struct Condenser {
    shape: CondenseShape,
    store: Vec<f64>,
    /// The row permutation of each interval's LU, nm entries per interval.
    perms: Vec<usize>,
    /// Per interval, U^-T times the interior entries of the transposed right-hand side
    /// (ni values), then Y1^T times that (2n+k values).
    twork: Vec<f64>,
    work: Work,
    red: Reduced,
    /// The store holds the condensed intervals of one system.
    valid: bool,
    /// The reduced LU of that system is factored too.
    factored: bool,
    /// The scaling of the factored system when the plain factorization found it singular.
    scale: Option<Box<Scaling>>,
    /// The pivot test of the factorization in progress.
    limit: PivotLimit,
}

impl Condenser {
    /// Builds the reduced pattern and allocates every buffer the solves need, so a
    /// later solve allocates little. `OutOfMemory` when an allocation fails.
    pub fn new(shape: CondenseShape) -> Result<Condenser, LinalgError> {
        let s = shape;
        let rdim = s.reduced_dim();
        let nnz = s.reduced_nnz();
        let mut triplets: Vec<Triplet<usize, usize, f64>> = Vec::new();
        triplets
            .try_reserve_exact(nnz)
            .map_err(|_| LinalgError::OutOfMemory)?;
        for_each_entry(&s, |row, col, _| triplets.push(Triplet::new(row, col, 1.0)));
        let (symbolic, _) =
            SparseColMat::<usize, f64>::try_new_from_triplets(rdim, rdim, &triplets)
                .map_err(|e| match e {
                    CreationError::Generic(e) => faer_err(e),
                    CreationError::OutOfBounds { .. } => LinalgError::BadShape,
                })?
                .into_parts();
        let mut pos = try_filled(nnz, 0usize)?;
        {
            let (cp, ri) = (symbolic.col_ptr(), symbolic.row_idx());
            for (p, t) in pos.iter_mut().zip(&triplets) {
                let (lo, hi) = (cp[t.col], cp[t.col + 1]);
                let off = ri[lo..hi]
                    .binary_search(&t.row)
                    .map_err(|_| LinalgError::BadShape)?;
                *p = lo + off;
            }
        }
        drop(triplets);
        let sym = factorize_symbolic_lu(
            symbolic.as_ref(),
            LuSymbolicParams {
                supernodal_flop_ratio_threshold: SupernodalThreshold::FORCE_SIMPLICIAL,
                ..Default::default()
            },
        )
        .map_err(faer_err)?;
        let req = StackReq::any_of(&[
            factorize_simplicial_numeric_lu_scratch::<usize, f64>(rdim, rdim),
            solve_in_place_scratch::<usize, f64>(rdim, 1, Par::Seq),
            solve_transpose_in_place_scratch::<usize, f64>(rdim, 1, Par::Seq),
        ]);
        let red = Reduced {
            symbolic,
            sym,
            pos,
            vals: try_filled(nnz, 0.0)?,
            x: try_filled(rdim, 0.0)?,
            rb: try_filled(s.k * rdim, 0.0)?,
            row_perm: try_filled(rdim, 0)?,
            row_perm_inv: try_filled(rdim, 0)?,
            lu: SimplicialLu::new(),
            again: Refactor::default(),
            buf: MemBuffer::try_new(req).map_err(|_| LinalgError::OutOfMemory)?,
        };
        Ok(Condenser {
            shape,
            store: try_filled(s.nint * s.stride(), 0.0)?,
            perms: try_filled(s.nint * s.block_rows(), 0)?,
            twork: try_filled(s.nint * (s.ni() + s.ne()), 0.0)?,
            work: Work::try_new(&s)?,
            red,
            valid: false,
            factored: false,
            scale: None,
            limit: PivotLimit::Plain,
        })
    }

    /// The shape this solver was built for.
    pub fn shape(&self) -> CondenseShape {
        self.shape
    }

    /// About the heap this solver holds now: its buffers, and after a factorization the
    /// entries of L and U, which can be many times those of the reduced matrix.
    pub fn heap_bytes(&self) -> usize {
        let r = &self.red;
        let words = self.store.capacity()
            + self.perms.capacity()
            + self.twork.capacity()
            + r.pos.capacity()
            + r.vals.capacity()
            + r.x.capacity()
            + r.rb.capacity()
            + r.row_perm.capacity()
            + r.row_perm_inv.capacity();
        // Each entry of L and U has a row index and a value, faer leaves spare room behind
        // them, and a factorization on the same patterns holds its own values.
        let factors = match r.lu.nrows() {
            0 => 0,
            _ => {
                r.lu.l_factor_unsorted().symbolic().row_idx().len()
                    + r.lu.u_factor_unsorted().symbolic().row_idx().len()
            }
        };
        // The row indices of the reduced matrix.
        let pattern = r.vals.len();
        8 * (words + pattern) + 40 * factors + r.buf.len()
    }

    /// Solves the system `sys` with right-hand side `rhs` into `sol`. With `parallel`
    /// set, the intervals are condensed on the current rayon pool.
    ///
    /// `BadShape` when a length does not match the shape, `NotFinite` for NaN or
    /// infinity in the input or the result, `Singular` when an interval's interior
    /// columns or the reduced system are singular to working precision, and
    /// `OutOfMemory` when a workspace cannot be allocated.
    ///
    /// Where the plain factorization reports a singular matrix, the system is scaled by
    /// powers of two and factored once more (SPEC section 5, "Scaled retry"). This
    /// holds for [`Condenser::condense_intervals`] and [`Condenser::factor`] too, and the
    /// later factored solves and [`Condenser::monodromy`] speak of the unscaled system.
    pub fn solve(
        &mut self,
        sys: &BlockSystem<'_>,
        rhs: &[f64],
        sol: &mut [f64],
        parallel: bool,
    ) -> Result<(), LinalgError> {
        let dim = self.shape.dim();
        if rhs.len() != dim || sol.len() != dim {
            return Err(LinalgError::BadShape);
        }
        self.check_system(sys, rhs)?;
        self.with_retry(sys, parallel, |c, sys| {
            let scaled;
            let rhs = match &c.scale {
                Some(s) => {
                    scaled = scale_by(rhs, &s.row)?;
                    &scaled[..]
                }
                None => rhs,
            };
            c.condense_all(sys, rhs, parallel)?;
            c.factor_reduced(sys)?;
            c.reduced_rhs(rhs);
            c.solve_reduced()?;
            c.back_substitute(sol, parallel);
            c.unscale_solution(sol)
        })?;
        self.valid = true;
        self.factored = true;
        Ok(())
    }

    /// Condenses the intervals of `sys` without solving the system, so that
    /// [`Condenser::monodromy`] then gives the monodromy matrix of `sys`. The errors are
    /// those of [`Condenser::solve`] for the interval blocks.
    pub fn condense_intervals(
        &mut self,
        sys: &BlockSystem<'_>,
        parallel: bool,
    ) -> Result<(), LinalgError> {
        self.check_system(sys, &[])?;
        self.with_retry(sys, parallel, |c, sys| c.condense_all(sys, &[], parallel))?;
        self.valid = true;
        Ok(())
    }

    /// Condenses the intervals of `sys` and factors the reduced system, for later
    /// [`Condenser::solve_factored`] and [`Condenser::solve_transpose_factored`] calls.
    /// [`Condenser::monodromy`] then gives the monodromy matrix of `sys`. The errors are
    /// those of [`Condenser::solve`] for the matrix.
    pub fn factor(&mut self, sys: &BlockSystem<'_>, parallel: bool) -> Result<(), LinalgError> {
        self.check_system(sys, &[])?;
        self.with_retry(sys, parallel, |c, sys| {
            c.condense_all(sys, &[], parallel)?;
            c.factor_reduced(sys)
        })?;
        self.valid = true;
        self.factored = true;
        Ok(())
    }

    /// Runs `run` on `sys`. When it reports a singular matrix, runs it again on `sys`
    /// scaled columns first, then on `sys` scaled rows first, with the pivot test of the
    /// scaled retry. `self.scale` then holds the scaling of the run that succeeded.
    /// `parallel` says whether `run` condenses the intervals in parallel.
    fn with_retry(
        &mut self,
        sys: &BlockSystem<'_>,
        parallel: bool,
        mut run: impl FnMut(&mut Condenser, &BlockSystem<'_>) -> Result<(), LinalgError>,
    ) -> Result<(), LinalgError> {
        self.valid = false;
        self.factored = false;
        self.scale = None;
        self.limit = PivotLimit::Plain;
        // Each thread that takes part factors one interval block at a time.
        let cols = self.shape.block_cols();
        let threads = match parallel {
            true => rayon::current_num_threads().min(self.shape.nint),
            false => 1,
        };
        let packed = product_numbers(cols).saturating_mul(threads);
        packed_room(0, packed, cols).map_err(|_| LinalgError::OutOfMemory)?;
        let plain = run(self, sys);
        if plain != Err(LinalgError::Singular) {
            return plain;
        }
        for columns_first in [true, false] {
            let Some(s) = ScaledSystem::new(&self.shape, sys, columns_first)? else {
                continue;
            };
            let copy = s.system();
            self.limit = PivotLimit::Scaled(s.size);
            self.scale = Some(Box::new(Scaling {
                row: s.scaling.row.clone(),
                col: s.scaling.col.clone(),
            }));
            match run(self, &copy) {
                Err(LinalgError::Singular) => self.scale = None,
                r => return r,
            }
        }
        Err(LinalgError::Singular)
    }

    /// Takes the column scaling of a scaled system out of its solution.
    fn unscale_solution(&self, sol: &mut [f64]) -> Result<(), LinalgError> {
        if let Some(s) = &self.scale {
            for (v, &e) in sol.iter_mut().zip(&s.col) {
                *v = times_pow2(*v, -e);
            }
            if sol.iter().any(|v| !v.is_finite()) {
                return Err(LinalgError::NotFinite);
            }
        }
        Ok(())
    }

    /// Solves A x = `rhs` into `sol` with the factorization of the last successful
    /// [`Condenser::factor`] or [`Condenser::solve`]. `BadShape` without one or when a
    /// length does not match the shape, and `NotFinite` for NaN or infinity in `rhs` or
    /// the result. An error leaves the factorization in place.
    pub fn solve_factored(
        &mut self,
        rhs: &[f64],
        sol: &mut [f64],
        parallel: bool,
    ) -> Result<(), LinalgError> {
        self.check_factored(rhs, sol)?;
        let scaled;
        let rhs = match &self.scale {
            Some(s) => {
                scaled = scale_by(rhs, &s.row)?;
                &scaled[..]
            }
            None => rhs,
        };
        let s = self.shape;
        let (nm, stride) = (s.block_rows(), s.stride());
        let inner = &rhs[..s.nint * nm];
        if parallel {
            self.store
                .par_chunks_mut(stride)
                .zip(self.perms.par_chunks(nm))
                .zip(inner.par_chunks(nm))
                .for_each(|((slot, perm), rj)| eliminate_rhs(&s, rj, perm, slot));
        } else {
            for ((slot, perm), rj) in self
                .store
                .chunks_mut(stride)
                .zip(self.perms.chunks(nm))
                .zip(inner.chunks(nm))
            {
                eliminate_rhs(&s, rj, perm, slot);
            }
        }
        self.reduced_rhs(rhs);
        self.solve_reduced()?;
        self.back_substitute(sol, parallel);
        self.unscale_solution(sol)?;
        if sol.iter().any(|v| !v.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        Ok(())
    }

    /// Solves A^T y = `rhs` into `sol` with the factorization of the last successful
    /// [`Condenser::factor`] or [`Condenser::solve`]. `rhs` is ordered like the unknowns
    /// and `sol` like the rows of A. The errors are those of
    /// [`Condenser::solve_factored`].
    pub fn solve_transpose_factored(
        &mut self,
        rhs: &[f64],
        sol: &mut [f64],
        parallel: bool,
    ) -> Result<(), LinalgError> {
        self.check_factored(rhs, sol)?;
        // A^T y = c for the scaled system takes c over the column scaling and gives y
        // times the row scaling.
        let scaled;
        let rhs = match &self.scale {
            Some(s) => {
                scaled = scale_by(rhs, &s.col)?;
                &scaled[..]
            }
            None => rhs,
        };
        let s = self.shape;
        let (n, m, nint, k) = (s.n, s.m, s.nint, s.k);
        let (nm, ni, ne) = (s.block_rows(), s.ni(), s.ne());
        let (nmesh, stride, tstride) = (n * (nint + 1), s.stride(), ni + ne);
        // With A = [A_II A_IR; A_RI A_RR] over the interior and remaining unknowns and the
        // Schur complement S, A^T y = c gives S^T y_R = c_R - (A_II^-1 A_IR)^T c_I and
        // y_I = A_II^-T (c_I - A_RI^T y_R). Per interval A_II = L11 U and
        // A_II^-1 A_IR = U^-1 Y1, so the first step needs v = U^-T c_I and Y1^T v.
        let first = |(j, (tw, slot)): (usize, (&mut [f64], &[f64]))| {
            let (v, t) = tw.split_at_mut(ni);
            v.copy_from_slice(&rhs[j * m * n + n..][..ni]);
            let (lu, y) = slot.split_at(nm * ni);
            let l11 = MatRef::from_column_major_slice(lu, nm, ni).submatrix(0, 0, ni, ni);
            let mut vm = MatMut::from_column_major_slice_mut(v, ni, 1);
            solve_lower_triangular_in_place(l11.transpose(), vm.rb_mut(), Par::Seq);
            let y1 = MatRef::from_column_major_slice(&y[..nm * ne], nm, ne).submatrix(0, 0, ni, ne);
            matmul(
                MatMut::from_column_major_slice_mut(t, ne, 1),
                Accum::Replace,
                y1.transpose(),
                vm.rb(),
                1.0,
                Par::Seq,
            );
        };
        if parallel {
            self.twork
                .par_chunks_mut(tstride)
                .zip(self.store.par_chunks(stride))
                .enumerate()
                .for_each(first);
        } else {
            self.twork
                .chunks_mut(tstride)
                .zip(self.store.chunks(stride))
                .enumerate()
                .for_each(first);
        }
        let s = &self.shape;
        let red = &mut self.red;
        for jj in 0..=nint {
            red.x[jj * n..(jj + 1) * n].copy_from_slice(&rhs[jj * m * n..][..n]);
        }
        red.x[nmesh..].copy_from_slice(&rhs[n * (nint * m + 1)..]);
        for (j, tw) in self.twork.chunks(tstride).enumerate() {
            for (q, t) in tw[ni..].iter().enumerate() {
                red.x[reduced_col(s, j, q)] -= t;
            }
        }
        let rdim = s.reduced_dim();
        let rows = PermRef::new_checked(&red.row_perm, &red.row_perm_inv, rdim);
        let cols = red.sym.col_perm();
        let mut x = MatMut::from_column_major_slice_mut(&mut red.x, rdim, 1);
        let stack = MemStack::new(&mut red.buf);
        match red.again.factors(&red.lu) {
            None => {
                red.lu
                    .solve_transpose_in_place_with_conj(rows, cols, Conj::No, x, Par::Seq, stack);
            }
            // The same factors transposed: columns into order, U^T, L^T, rows back.
            Some((l, u)) => {
                permute_rows_in_place(x.rb_mut(), cols, stack);
                sparse_upper_t(u, Conj::No, x.rb_mut(), Par::Seq);
                sparse_unit_lower_t(l, Conj::No, x.rb_mut(), Par::Seq);
                permute_rows_in_place(x.rb_mut(), rows.inverse(), stack);
            }
        }
        if red.x.iter().any(|v| !v.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        let (xr, store, perms) = (&red.x, &self.store, &self.perms);
        // y_I = L11^-T (v - L21^T y_c - g y_b), where y_c are the condensed rows of the
        // interval and y_b the border rows, then the rows go back to their order in A.
        let last = |(j, (out, tw)): (usize, (&mut [f64], &mut [f64]))| {
            let slot = &store[j * stride..(j + 1) * stride];
            let perm = &perms[j * nm..(j + 1) * nm];
            let v = &mut tw[..ni];
            let yc = &xr[j * n..(j + 1) * n];
            let (lu, rest) = slot.split_at(nm * ni);
            let g = &rest[nm * (ne + 1) + k * (ne + 1)..];
            let l = MatRef::from_column_major_slice(lu, nm, ni);
            let mut vm = MatMut::from_column_major_slice_mut(v, ni, 1);
            matmul(
                vm.rb_mut(),
                Accum::Add,
                l.submatrix(ni, 0, n, ni).transpose(),
                MatRef::from_column_major_slice(yc, n, 1),
                -1.0,
                Par::Seq,
            );
            if k > 0 {
                matmul(
                    vm.rb_mut(),
                    Accum::Add,
                    MatRef::from_column_major_slice(g, ni, k),
                    MatRef::from_column_major_slice(&xr[nmesh..], k, 1),
                    -1.0,
                    Par::Seq,
                );
            }
            let l11 = l.submatrix(0, 0, ni, ni);
            solve_unit_upper_triangular_in_place(l11.transpose(), vm, Par::Seq);
            for (r, &vr) in v.iter().enumerate() {
                out[perm[r]] = vr;
            }
            for (i, &yi) in yc.iter().enumerate() {
                out[perm[ni + i]] = yi;
            }
        };
        let (inner, tail) = sol.split_at_mut(nint * nm);
        if parallel {
            inner
                .par_chunks_mut(nm)
                .zip(self.twork.par_chunks_mut(tstride))
                .enumerate()
                .for_each(last);
        } else {
            inner
                .chunks_mut(nm)
                .zip(self.twork.chunks_mut(tstride))
                .enumerate()
                .for_each(last);
        }
        tail[..n].copy_from_slice(&xr[nint * n..nmesh]);
        tail[n..].copy_from_slice(&xr[nmesh..]);
        if let Some(s) = &self.scale {
            for (v, &e) in sol.iter_mut().zip(&s.row) {
                *v = times_pow2(*v, -e);
            }
        }
        if sol.iter().any(|v| !v.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        Ok(())
    }

    /// `BadShape` without a factorization or for a wrong length, `NotFinite` for NaN or
    /// infinity in `rhs`.
    fn check_factored(&self, rhs: &[f64], sol: &[f64]) -> Result<(), LinalgError> {
        let dim = self.shape.dim();
        if !self.factored || rhs.len() != dim || sol.len() != dim {
            return Err(LinalgError::BadShape);
        }
        if rhs.iter().any(|x| !x.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        Ok(())
    }

    /// `BadShape` when a part of `sys` has the wrong length, `NotFinite` for NaN or
    /// infinity in `sys` or `rhs`. Finiteness is checked here so that the error kind does
    /// not depend on which interval a parallel run reaches first.
    fn check_system(&self, sys: &BlockSystem<'_>, rhs: &[f64]) -> Result<(), LinalgError> {
        let s = self.shape;
        if sys.blocks.len() != s.nint * s.block_rows() * s.block_cols()
            || sys.bc.len() != s.n * (2 * s.n + s.k)
            || sys.border.len() != s.k * s.dim()
        {
            return Err(LinalgError::BadShape);
        }
        let all = [sys.blocks, sys.bc, sys.border, rhs];
        if all.iter().any(|v| v.iter().any(|x| !x.is_finite())) {
            return Err(LinalgError::NotFinite);
        }
        Ok(())
    }

    /// Condenses every interval into its slot of the store. `rhs` needs only the
    /// interval rows. The error is that of the first interval that fails, on one thread
    /// or on several: a singular interval leads to the scaled retry and an overflow does
    /// not.
    fn condense_all(
        &mut self,
        sys: &BlockSystem<'_>,
        rhs: &[f64],
        parallel: bool,
    ) -> Result<(), LinalgError> {
        let s = self.shape;
        let (nm, stride) = (s.block_rows(), s.stride());
        let limit = self.limit;
        if parallel {
            let done = self
                .store
                .par_chunks_mut(stride)
                .zip(self.perms.par_chunks_mut(nm))
                .enumerate()
                .try_for_each_init(
                    || Work::try_new(&s),
                    |w, (j, (slot, perm))| {
                        let w = w.as_mut().map_err(|e| *e)?;
                        condense(&s, sys, rhs, j, slot, perm, w, limit)
                    },
                );
            if done.is_ok() {
                return done;
            }
            // Which failure the threads meet first depends on their timing, so the
            // intervals are taken again in order.
        }
        let slots = self.store.chunks_mut(stride).zip(self.perms.chunks_mut(nm));
        for (j, (slot, perm)) in slots.enumerate() {
            condense(&s, sys, rhs, j, slot, perm, &mut self.work, limit)?;
        }
        Ok(())
    }

    /// Assembles the reduced matrix from the condensed intervals and factors it.
    fn factor_reduced(&mut self, sys: &BlockSystem<'_>) -> Result<(), LinalgError> {
        let s = self.shape;
        let (n, m, nint, k) = (s.n, s.m, s.nint, s.k);
        let (nm, ni, ne) = (s.block_rows(), s.ni(), s.ne());
        let (rdim, nmesh, stride) = (s.reduced_dim(), n * (nint + 1), s.stride());
        let red = &mut self.red;
        // Border rows: the mesh and extra entries move over unchanged, then each
        // interval's contribution is subtracted in interval order.
        for r in 0..k {
            let row = &mut red.rb[r * rdim..(r + 1) * rdim];
            for jj in 0..=nint {
                for c in 0..n {
                    row[jj * n + c] = sys.border[r + k * (jj * m * n + c)];
                }
            }
            for e in 0..k {
                row[nmesh + e] = sys.border[r + k * (n * (nint * m + 1) + e)];
            }
            for (j, slot) in self.store.chunks(stride).enumerate() {
                let contrib = &slot[nm * ni + nm * (ne + 1)..][..k * (ne + 1)];
                for q in 0..ne {
                    row[reduced_col(&s, j, q)] -= contrib[r + k * q];
                }
            }
        }
        let store = &self.store;
        let (vals, pos, rb) = (&mut red.vals, &red.pos, &red.rb);
        let mut t = 0;
        for_each_entry(&s, |_, _, e| {
            vals[pos[t]] = match e {
                Entry::Y { j, i, q } => store[j * stride + nm * ni + ni + i + nm * q],
                Entry::Bc { c, q } => sys.bc[c + n * q],
                Entry::Border { r, col } => rb[r * rdim + col],
            };
            t += 1;
        });
        let a = SparseColMatRef::new(red.symbolic.as_ref(), &red.vals);
        // `red.x` holds nothing until the right-hand side is assembled, so it is the
        // work vector of the attempt.
        let cols = red.sym.col_perm();
        if !red
            .again
            .attempt(&red.lu, &red.row_perm_inv, cols, a, &mut red.x)
        {
            red.again.release();
            factorize_simplicial_numeric_lu(
                &mut red.row_perm,
                &mut red.row_perm_inv,
                &mut red.lu,
                a,
                cols,
                MemStack::new(&mut red.buf),
            )
            .map_err(|e| match e {
                LuError::SymbolicSingular { .. } => LinalgError::Singular,
                LuError::Generic(e) => faer_err(e),
            })?;
            red.again.hold();
        }
        let u = match red.again.factors(&red.lu) {
            Some((_, u)) => u,
            None => red.lu.u_factor_unsorted(),
        };
        let (cp, uv) = (u.symbolic().col_ptr(), u.val());
        check_pivots((0..rdim).map(|j| uv[cp[j + 1] - 1]), rdim, self.limit)
    }

    /// Assembles the reduced right-hand side into `red.x` from the rhs column of the
    /// condensed intervals and the boundary and border rows of `rhs`.
    fn reduced_rhs(&mut self, rhs: &[f64]) {
        let s = self.shape;
        let (n, nint, k) = (s.n, s.nint, s.k);
        let (nm, ni, ne) = (s.block_rows(), s.ni(), s.ne());
        let (nmesh, stride) = (n * (nint + 1), s.stride());
        let x = &mut self.red.x;
        for r in 0..k {
            let mut b = rhs[nint * nm + n + r];
            for slot in self.store.chunks(stride) {
                b -= slot[nm * ni + nm * (ne + 1) + r + k * ne];
            }
            x[nmesh + r] = b;
        }
        for (j, slot) in self.store.chunks(stride).enumerate() {
            let y = &slot[nm * ni..];
            for i in 0..n {
                x[j * n + i] = y[ni + i + nm * ne];
            }
        }
        for c in 0..n {
            x[nint * n + c] = rhs[nint * nm + c];
        }
    }

    /// Solves the factored reduced system in place in `red.x`.
    fn solve_reduced(&mut self) -> Result<(), LinalgError> {
        let rdim = self.shape.reduced_dim();
        let red = &mut self.red;
        let rows = PermRef::new_checked(&red.row_perm, &red.row_perm_inv, rdim);
        let cols = red.sym.col_perm();
        let mut x = MatMut::from_column_major_slice_mut(&mut red.x, rdim, 1);
        let stack = MemStack::new(&mut red.buf);
        match red.again.factors(&red.lu) {
            None => {
                red.lu
                    .solve_in_place_with_conj(rows, cols, Conj::No, x, Par::Seq, stack);
            }
            // P A Q^T = L U: rows into pivot order, L, U, columns back.
            Some((l, u)) => {
                permute_rows_in_place(x.rb_mut(), rows, stack);
                sparse_unit_lower(l, Conj::No, x.rb_mut(), Par::Seq);
                sparse_upper(u, Conj::No, x.rb_mut(), Par::Seq);
                permute_rows_in_place(x.rb_mut(), cols.inverse(), stack);
            }
        }
        if red.x.iter().any(|v| !v.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        Ok(())
    }

    /// Recovers the interior values of each interval from the reduced solution.
    fn back_substitute(&self, sol: &mut [f64], parallel: bool) {
        let s = self.shape;
        let (n, m, nint, k) = (s.n, s.m, s.nint, s.k);
        let (nm, ni, ne) = (s.block_rows(), s.ni(), s.ne());
        let (nmesh, stride) = (n * (nint + 1), s.stride());
        let xr = &self.red.x;
        // Slot j of `sol` is u_{jm} followed by the interior values z of interval j:
        // U z = Y1_rhs - Y1_rest w, with w = (u_{jm}, u_{jm+m}, extras).
        let body = |(j, (out, slot)): (usize, (&mut [f64], &[f64]))| {
            out[..n].copy_from_slice(&xr[j * n..(j + 1) * n]);
            let z = &mut out[n..];
            let (lu, y) = slot.split_at(nm * ni);
            z.copy_from_slice(&y[nm * ne..nm * ne + ni]);
            for q in 0..ne {
                let wq = if q < 2 * n {
                    xr[j * n + q]
                } else {
                    xr[nmesh + q - 2 * n]
                };
                for (zc, yc) in z.iter_mut().zip(&y[nm * q..nm * q + ni]) {
                    *zc -= yc * wq;
                }
            }
            let u = MatRef::from_column_major_slice(lu, nm, ni).submatrix(0, 0, ni, ni);
            solve_upper_triangular_in_place(
                u,
                MatMut::from_column_major_slice_mut(z, ni, 1),
                Par::Seq,
            );
        };
        let (inner, tail) = sol.split_at_mut(nint * m * n);
        if parallel {
            inner
                .par_chunks_mut(m * n)
                .zip(self.store.par_chunks(stride))
                .enumerate()
                .for_each(body);
        } else {
            inner
                .chunks_mut(m * n)
                .zip(self.store.chunks(stride))
                .enumerate()
                .for_each(body);
        }
        tail[..n].copy_from_slice(&xr[nint * n..nmesh]);
        tail[n..].copy_from_slice(&xr[nmesh..nmesh + k]);
    }

    /// The monodromy matrix of the system of the last successful solve, factor or
    /// condense_intervals, n by n column-major: the product over the intervals of
    /// -C_R^-1 C_L, where C_L and C_R are the condensed columns of u_{jm} and u_{jm+m}.
    /// `BadShape` before one, and `Singular` when some C_R is singular.
    pub fn monodromy(&self) -> Result<Vec<f64>, LinalgError> {
        self.product(None)
    }

    /// [`Condenser::monodromy`], which also leaves the factorization of C_R of every
    /// interval in `keep`, in order, for [`Condenser::carry`].
    pub fn monodromy_keeping(&self, keep: &mut Vec<Lu>) -> Result<Vec<f64>, LinalgError> {
        keep.clear();
        self.product(Some(keep))
    }

    fn product(&self, mut keep: Option<&mut Vec<Lu>>) -> Result<Vec<f64>, LinalgError> {
        if !self.valid {
            return Err(LinalgError::BadShape);
        }
        let s = self.shape;
        let n = s.n;
        // The products below have the common size n, as those of reflections do.
        reflector_room(n.saturating_mul(n).saturating_mul(4), n)?;
        let mut mono = vec![0.0; n * n];
        for i in 0..n {
            mono[i + n * i] = 1.0;
        }
        let mut cl = vec![0.0; n * n];
        let mut cr = vec![0.0; n * n];
        let mut next = vec![0.0; n * n];
        for (j, slot) in self.store.chunks(s.stride()).enumerate() {
            self.interval_columns(j, slot, &mut cl, &mut cr);
            let lu = Lu::new(&cr, n)?;
            matmul(
                MatMut::from_column_major_slice_mut(&mut next, n, n),
                Accum::Replace,
                MatRef::from_column_major_slice(&cl, n, n),
                MatRef::from_column_major_slice(&mono, n, n),
                -1.0,
                Par::Seq,
            );
            for col in next.chunks_mut(n) {
                lu.solve(col)?;
            }
            if let Some(keep) = keep.as_deref_mut() {
                keep.push(lu);
            }
            std::mem::swap(&mut mono, &mut next);
        }
        if mono.iter().any(|v| !v.is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        Ok(mono)
    }

    /// The matrices -C_R^-1 C_L of the intervals, n by n column-major one after another,
    /// whose product is [`Condenser::monodromy`], for a caller that must not multiply them.
    /// `BadShape` before a solve, `Singular` when some C_R is singular.
    pub fn interval_transfers(&self) -> Result<Vec<f64>, LinalgError> {
        if !self.valid {
            return Err(LinalgError::BadShape);
        }
        let s = self.shape;
        let n = s.n;
        let mut out = Vec::new();
        out.try_reserve_exact(s.nint * n * n)
            .map_err(|_| LinalgError::OutOfMemory)?;
        let mut cl = vec![0.0; n * n];
        let mut cr = vec![0.0; n * n];
        for (j, slot) in self.store.chunks(s.stride()).enumerate() {
            self.interval_columns(j, slot, &mut cl, &mut cr);
            let lu = Lu::new(&cr, n)?;
            for col in cl.chunks_mut(n) {
                col.iter_mut().for_each(|v| *v = -*v);
                lu.solve(col)?;
            }
            out.extend_from_slice(&cl);
        }
        Ok(out)
    }

    /// The condensed columns C_L and C_R of u_{jm} and u_{jm+m} of interval j, n by n
    /// column-major, from its slot of the store.
    fn interval_columns(&self, j: usize, slot: &[f64], cl: &mut [f64], cr: &mut [f64]) {
        let s = self.shape;
        let n = s.n;
        let (nm, ni) = (s.block_rows(), s.ni());
        let y = &slot[nm * ni..];
        for q in 0..n {
            for i in 0..n {
                cl[i + n * q] = y[ni + i + nm * q];
                cr[i + n * q] = y[ni + i + nm * (n + q)];
            }
        }
        // The blocks of a scaled system act on the unknowns times their column scales,
        // which the transfer of one interval takes out.
        if let Some(sc) = &self.scale {
            let at = |jj: usize| &sc.col[jj * s.m * n..][..n];
            for (part, e) in [(cl, at(j)), (cr, at(j + 1))] {
                for (column, &e) in part.chunks_mut(n).zip(e) {
                    for v in column {
                        *v = times_pow2(*v, e);
                    }
                }
            }
        }
    }

    /// The columns `left` of u_{jm}, n by k column-major, carried over interval j by the
    /// variational equation: `right` = -C_R^-1 C_L `left` at u_{jm+m}, and `inner`, n(m-1)
    /// by k, the values at the base points between. `lu` is the factorization of C_R that
    /// [`Condenser::monodromy_keeping`] left for this interval. `BadShape` when a length
    /// does not fit, `Singular` when the interior block is.
    pub fn carry(
        &self,
        j: usize,
        lu: &Lu,
        left: &[f64],
        right: &mut [f64],
        inner: &mut [f64],
    ) -> Result<(), LinalgError> {
        let s = self.shape;
        let (n, m) = (s.n, s.m);
        let (nm, ni) = (s.block_rows(), s.ni());
        let k = left.len() / n;
        if !self.valid || j >= s.nint || left.len() != n * k {
            return Err(LinalgError::BadShape);
        }
        if right.len() != n * k || inner.len() != ni * k {
            return Err(LinalgError::BadShape);
        }
        let slot = &self.store[j * s.stride()..(j + 1) * s.stride()];
        let (interior, y) = slot.split_at(nm * ni);
        let mut cl = vec![0.0; n * n];
        let mut cr = vec![0.0; n * n];
        self.interval_columns(j, slot, &mut cl, &mut cr);
        for (to, from) in right.chunks_mut(n).zip(left.chunks(n)) {
            to.fill(0.0);
            for (column, &v) in cl.chunks(n).zip(from) {
                to.iter_mut().zip(column).for_each(|(a, &c)| *a -= c * v);
            }
            lu.solve(to)?;
        }
        // U z = -Y1 (u_{jm}, u_{jm+m}), in the unknowns of a scaled system where there is
        // one (see `back_substitute`).
        let exponents = |at: usize, len: usize| self.scale.as_ref().map(|sc| &sc.col[at..][..len]);
        let ends = [exponents(j * m * n, n), exponents((j + 1) * m * n, n)];
        let between = exponents(j * m * n + n, ni);
        for (k, z) in inner.chunks_mut(ni.max(1)).enumerate() {
            z.fill(0.0);
            for (end, values) in [left, &*right].into_iter().enumerate() {
                for i in 0..n {
                    let mut w = values[i + n * k];
                    if let Some(e) = ends[end] {
                        w = times_pow2(w, e[i]);
                    }
                    let column = &y[nm * (end * n + i)..][..ni];
                    z.iter_mut().zip(column).for_each(|(a, &c)| *a -= c * w);
                }
            }
            let u = MatRef::from_column_major_slice(interior, nm, ni).submatrix(0, 0, ni, ni);
            solve_upper_triangular_in_place(
                u,
                MatMut::from_column_major_slice_mut(z, ni, 1),
                Par::Seq,
            );
            if let Some(e) = between {
                z.iter_mut()
                    .zip(e)
                    .for_each(|(a, &e)| *a = times_pow2(*a, -e));
            }
        }
        Ok(())
    }
}

/// Condenses interval j into `slot` and its row permutation P into `perm`: the LU of its
/// interior columns, Y = P (rest | rhs) with Y1 <- L11^-1 Y1 and Y2 <- Y2 - L21 Y1, and
/// the border contribution g^T Y1 with U^T g = the border entries of the interior
/// columns. An empty `rhs` stands for zeros.
#[allow(clippy::too_many_arguments)]
fn condense(
    s: &CondenseShape,
    sys: &BlockSystem<'_>,
    rhs: &[f64],
    j: usize,
    slot: &mut [f64],
    perm: &mut [usize],
    w: &mut Work,
    limit: PivotLimit,
) -> Result<(), LinalgError> {
    let (n, m, k) = (s.n, s.m, s.k);
    let (nm, ni, ne, bcols) = (s.block_rows(), s.ni(), s.ne(), s.block_cols());
    let blk = &sys.blocks[j * nm * bcols..(j + 1) * nm * bcols];
    let (lu, rest) = slot.split_at_mut(nm * ni);
    let (y, rest) = rest.split_at_mut(nm * (ne + 1));
    let (contrib, g) = rest.split_at_mut(k * (ne + 1));
    lu.copy_from_slice(&blk[nm * n..nm * (n + ni)]);
    let _ = lu_in_place(
        MatMut::from_column_major_slice_mut(lu, nm, ni),
        perm,
        &mut w.perm_inv,
        Par::Seq,
        MemStack::new(&mut w.buf),
        Default::default(),
    );
    let l = MatRef::from_column_major_slice(lu, nm, ni);
    check_pivots((0..ni).map(|i| l[(i, i)]), nm, limit)?;
    for q in 0..ne {
        let src = &blk[nm * rest_col(s, q)..][..nm];
        for (r, d) in y[nm * q..nm * (q + 1)].iter_mut().enumerate() {
            *d = src[perm[r]];
        }
    }
    if rhs.is_empty() {
        y[nm * ne..].fill(0.0);
    } else {
        let rj = &rhs[j * nm..(j + 1) * nm];
        for (r, d) in y[nm * ne..].iter_mut().enumerate() {
            *d = rj[perm[r]];
        }
    }
    let l11 = l.submatrix(0, 0, ni, ni);
    let l21 = l.submatrix(ni, 0, n, ni);
    let mut ym = MatMut::from_column_major_slice_mut(y, nm, ne + 1);
    let (mut y1, y2) = ym.rb_mut().split_at_row_mut(ni);
    solve_unit_lower_triangular_in_place(l11, y1.rb_mut(), Par::Seq);
    matmul(y2, Accum::Add, l21, y1.rb(), -1.0, Par::Seq);
    if k > 0 {
        let base = j * m * n + n;
        for r in 0..k {
            for c in 0..ni {
                g[c + ni * r] = sys.border[r + k * (base + c)];
            }
        }
        let mut gm = MatMut::from_column_major_slice_mut(g, ni, k);
        solve_lower_triangular_in_place(l11.transpose(), gm.rb_mut(), Par::Seq);
        matmul(
            MatMut::from_column_major_slice_mut(contrib, k, ne + 1),
            Accum::Replace,
            gm.rb().transpose(),
            y1.rb(),
            1.0,
            Par::Seq,
        );
    }
    Ok(())
}

/// Puts the interval rows `rj` of a new right-hand side through the elimination that
/// `condense` stored in `slot` and `perm`: the rhs column of Y and of the border
/// contribution.
fn eliminate_rhs(s: &CondenseShape, rj: &[f64], perm: &[usize], slot: &mut [f64]) {
    let (n, k) = (s.n, s.k);
    let (nm, ni, ne) = (s.block_rows(), s.ni(), s.ne());
    let (lu, rest) = slot.split_at_mut(nm * ni);
    let (y, rest) = rest.split_at_mut(nm * (ne + 1));
    let (contrib, g) = rest.split_at_mut(k * (ne + 1));
    let d = &mut y[nm * ne..];
    for (r, dr) in d.iter_mut().enumerate() {
        *dr = rj[perm[r]];
    }
    let l = MatRef::from_column_major_slice(lu, nm, ni);
    let mut dm = MatMut::from_column_major_slice_mut(d, nm, 1);
    let (mut d1, d2) = dm.rb_mut().split_at_row_mut(ni);
    solve_unit_lower_triangular_in_place(l.submatrix(0, 0, ni, ni), d1.rb_mut(), Par::Seq);
    matmul(
        d2,
        Accum::Add,
        l.submatrix(ni, 0, n, ni),
        d1.rb(),
        -1.0,
        Par::Seq,
    );
    if k > 0 {
        matmul(
            MatMut::from_column_major_slice_mut(&mut contrib[k * ne..], k, 1),
            Accum::Replace,
            MatRef::from_column_major_slice(g, ni, k).transpose(),
            d1.rb(),
            1.0,
            Par::Seq,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dense::testutil::Rng;

    /// A random system with a heavy diagonal, so the full matrix, the interior blocks
    /// and the reduced system are well conditioned.
    struct Sys {
        blocks: Vec<f64>,
        bc: Vec<f64>,
        border: Vec<f64>,
        rhs: Vec<f64>,
    }

    impl Sys {
        fn random(s: &CondenseShape, rng: &mut Rng) -> Sys {
            let (n, k, nint) = (s.n(), s.k(), s.nint());
            let (nm, bcols, dim) = (s.block_rows(), s.block_cols(), s.dim());
            let mut blocks: Vec<f64> = (0..nint * nm * bcols).map(|_| rng.unit()).collect();
            for j in 0..nint {
                for r in 0..nm {
                    blocks[j * nm * bcols + r + nm * r] += bcols as f64;
                }
            }
            let mut bc: Vec<f64> = (0..n * (2 * n + k)).map(|_| rng.unit()).collect();
            for c in 0..n {
                bc[c + n * (n + c)] += (2 * n + k) as f64;
            }
            let mut border: Vec<f64> = (0..k * dim).map(|_| rng.unit()).collect();
            for r in 0..k {
                border[r + k * (n * (nint * s.m() + 1) + r)] += dim as f64;
            }
            let rhs = (0..dim).map(|_| rng.unit()).collect();
            Sys {
                blocks,
                bc,
                border,
                rhs,
            }
        }

        fn view(&self) -> BlockSystem<'_> {
            BlockSystem {
                blocks: &self.blocks,
                bc: &self.bc,
                border: &self.border,
            }
        }

        /// The full matrix as (row, column, value) entries.
        fn entries(&self, s: &CondenseShape) -> Vec<(usize, usize, f64)> {
            let (n, m, k, nint) = (s.n(), s.m(), s.k(), s.nint());
            let (nm, bcols, dim) = (s.block_rows(), s.block_cols(), s.dim());
            let ext = n * (nint * m + 1);
            let mut e = Vec::new();
            for j in 0..nint {
                for c in 0..bcols {
                    let col = if c < n * (m + 1) {
                        j * m * n + c
                    } else {
                        ext + c - n * (m + 1)
                    };
                    for r in 0..nm {
                        e.push((j * nm + r, col, self.blocks[j * nm * bcols + r + nm * c]));
                    }
                }
            }
            for q in 0..2 * n + k {
                let col = if q < n {
                    q
                } else if q < 2 * n {
                    nint * m * n + q - n
                } else {
                    ext + q - 2 * n
                };
                for c in 0..n {
                    e.push((nint * nm + c, col, self.bc[c + n * q]));
                }
            }
            for col in 0..dim {
                for r in 0..k {
                    e.push((nint * nm + n + r, col, self.border[r + k * col]));
                }
            }
            e
        }

        fn dense(&self, s: &CondenseShape) -> Vec<f64> {
            let dim = s.dim();
            let mut a = vec![0.0; dim * dim];
            for (r, c, v) in self.entries(s) {
                a[r + dim * c] += v;
            }
            a
        }
    }

    const SHAPES: [(usize, usize, usize, usize); 5] = [
        (1, 2, 1, 0),
        (2, 3, 4, 2),
        (3, 4, 5, 2),
        (2, 7, 3, 3),
        (4, 2, 6, 1),
    ];

    fn max_abs(v: &[f64]) -> f64 {
        v.iter().fold(0.0_f64, |m, x| m.max(x.abs()))
    }

    fn max_diff(a: &[f64], b: &[f64]) -> f64 {
        a.iter()
            .zip(b)
            .fold(0.0_f64, |m, (p, q)| m.max((p - q).abs()))
    }

    fn solve(s: &CondenseShape, sys: &Sys, parallel: bool) -> Vec<f64> {
        let mut c = Condenser::new(*s).unwrap();
        let mut x = vec![0.0; s.dim()];
        c.solve(&sys.view(), &sys.rhs, &mut x, parallel).unwrap();
        x
    }

    #[test]
    fn matches_dense_lu_with_small_backward_error() {
        let mut rng = Rng(7);
        for (n, m, nint, k) in SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let x = solve(&s, &sys, false);
            let dim = s.dim();
            let a = sys.dense(&s);
            let mut xd = sys.rhs.clone();
            Lu::new(&a, dim).unwrap().solve(&mut xd).unwrap();
            let err = max_diff(&x, &xd);
            assert!(err <= 1e-10 * max_abs(&xd), "{n} {m} {nint} {k}: {err}");
            let anorm = (0..dim)
                .map(|i| (0..dim).map(|j| a[i + dim * j].abs()).sum::<f64>())
                .fold(0.0_f64, f64::max);
            let res: Vec<f64> = (0..dim)
                .map(|i| (0..dim).map(|j| a[i + dim * j] * x[j]).sum::<f64>() - sys.rhs[i])
                .collect();
            let back = max_abs(&res) / (anorm * max_abs(&x) + max_abs(&sys.rhs));
            assert!(back <= 1e-13, "{n} {m} {nint} {k}: backward error {back}");
        }
    }

    #[test]
    fn matches_sparse_lu_of_the_full_matrix() {
        use faer::linalg::solvers::Solve;
        let mut rng = Rng(11);
        for (n, m, nint, k) in SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let x = solve(&s, &sys, false);
            let t: Vec<_> = sys
                .entries(&s)
                .into_iter()
                .map(|(r, c, v)| Triplet::new(r, c, v))
                .collect();
            let dim = s.dim();
            let a = SparseColMat::<usize, f64>::try_new_from_triplets(dim, dim, &t).unwrap();
            let lu = a.as_ref().sp_lu().unwrap();
            let mut xs = sys.rhs.clone();
            lu.solve_in_place(MatMut::from_column_major_slice_mut(&mut xs, dim, 1));
            let err = max_diff(&x, &xs);
            assert!(err <= 1e-10 * max_abs(&xs), "{n} {m} {nint} {k}: {err}");
        }
    }

    #[test]
    fn parallel_pays_only_for_large_systems() {
        let pays = |n, nint| CondenseShape::new(n, 4, nint, 2).unwrap().parallel_pays();
        assert!(!pays(2, 640));
        assert!(!pays(4, 640));
        assert!(!pays(10, 160));
        assert!(pays(10, 320));
        assert!(pays(20, 50));
    }

    #[test]
    fn same_bits_sequential_and_in_a_pool() {
        let s = CondenseShape::new(2, 3, 37, 2).unwrap();
        let sys = Sys::random(&s, &mut Rng(3));
        let seq = solve(&s, &sys, false);
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(4)
            .build()
            .unwrap();
        let (par, mono_par) = pool.install(|| {
            let mut c = Condenser::new(s).unwrap();
            let mut x = vec![0.0; s.dim()];
            c.solve(&sys.view(), &sys.rhs, &mut x, true).unwrap();
            (x, c.monodromy().unwrap())
        });
        let mut c = Condenser::new(s).unwrap();
        let mut x = vec![0.0; s.dim()];
        c.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
        let mono_seq = c.monodromy().unwrap();
        let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
        assert_eq!(bits(&seq), bits(&par));
        assert_eq!(bits(&x), bits(&par));
        assert_eq!(bits(&mono_seq), bits(&mono_par));
    }

    /// The monodromy matrix from per-interval transfer maps of the full blocks: with
    /// the extras fixed, [B_int | B_R] [z; u_R] = -B_L u_L, and u_R is the last n rows.
    fn transfer_product(s: &CondenseShape, sys: &Sys) -> Vec<f64> {
        let (n, nint) = (s.n(), s.nint());
        let (nm, bcols) = (s.block_rows(), s.block_cols());
        let mut mono = vec![0.0; n * n];
        for i in 0..n {
            mono[i + n * i] = 1.0;
        }
        for j in 0..nint {
            let blk = &sys.blocks[j * nm * bcols..(j + 1) * nm * bcols];
            let lu = Lu::new(&blk[nm * n..nm * (n + nm)], nm).unwrap();
            let mut next = vec![0.0; n * n];
            for q in 0..n {
                let mut b: Vec<f64> = (0..nm)
                    .map(|r| {
                        -(0..n)
                            .map(|c| blk[r + nm * c] * mono[c + n * q])
                            .sum::<f64>()
                    })
                    .collect();
                lu.solve(&mut b).unwrap();
                next[n * q..n * (q + 1)].copy_from_slice(&b[nm - n..]);
            }
            mono = next;
        }
        mono
    }

    #[test]
    fn the_interval_transfers_multiply_to_the_monodromy() {
        let mut rng = Rng(6);
        for (n, m, nint, k) in SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let mut c = Condenser::new(s).unwrap();
            assert_eq!(c.interval_transfers(), Err(LinalgError::BadShape));
            let mut x = vec![0.0; s.dim()];
            c.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            let t = c.interval_transfers().unwrap();
            assert_eq!(t.len(), nint * n * n);
            let mut prod = t[..n * n].to_vec();
            for a in t.chunks_exact(n * n).skip(1) {
                prod = (0..n * n)
                    .map(|e| {
                        (0..n)
                            .map(|l| a[e % n + n * l] * prod[l + n * (e / n)])
                            .sum()
                    })
                    .collect();
            }
            let mono = c.monodromy().unwrap();
            let err = max_diff(&mono, &prod);
            assert!(err <= 1e-9 * max_abs(&mono), "{n} {m} {nint} {k}: {err}");
        }
    }

    #[test]
    fn monodromy_matches_the_product_of_transfer_maps() {
        let mut rng = Rng(5);
        for (n, m, nint, k) in SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let mut c = Condenser::new(s).unwrap();
            assert_eq!(c.monodromy(), Err(LinalgError::BadShape));
            let mut x = vec![0.0; s.dim()];
            c.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            let mono = c.monodromy().unwrap();
            let want = transfer_product(&s, &sys);
            let err = max_diff(&mono, &want);
            assert!(err <= 1e-9 * max_abs(&want), "{n} {m} {nint} {k}: {err}");
        }
    }

    #[test]
    fn condense_intervals_gives_the_monodromy_of_solve() {
        let mut rng = Rng(6);
        for (n, m, nint, k) in SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let mut c = Condenser::new(s).unwrap();
            let mut x = vec![0.0; s.dim()];
            c.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            let want = c.monodromy().unwrap();
            for parallel in [false, true] {
                let mut d = Condenser::new(s).unwrap();
                d.condense_intervals(&sys.view(), parallel).unwrap();
                assert_eq!(d.monodromy().unwrap(), want, "{n} {m} {nint} {k}");
            }
        }
        let s = CondenseShape::new(2, 3, 4, 2).unwrap();
        let sys = Sys::random(&s, &mut Rng(2));
        let mut c = Condenser::new(s).unwrap();
        let short = BlockSystem {
            bc: &sys.bc[1..],
            ..sys.view()
        };
        assert_eq!(
            c.condense_intervals(&short, false),
            Err(LinalgError::BadShape)
        );
        let mut blocks = sys.blocks.clone();
        blocks[0] = f64::INFINITY;
        let bad = BlockSystem {
            blocks: &blocks,
            ..sys.view()
        };
        assert_eq!(
            c.condense_intervals(&bad, false),
            Err(LinalgError::NotFinite)
        );
        assert_eq!(c.monodromy(), Err(LinalgError::BadShape));
    }

    /// `diag(2^row) A diag(2^col)` and the right-hand side `diag(2^row) b` of a system.
    fn rescaled(s: &CondenseShape, sys: &Sys, row: &[i32], col: &[i32]) -> Sys {
        let mut out = Sys {
            blocks: sys.blocks.clone(),
            bc: sys.bc.clone(),
            border: sys.border.clone(),
            rhs: sys.rhs.clone(),
        };
        for_each_value(
            s,
            &mut out.blocks,
            &mut out.bc,
            &mut out.border,
            |i, j, v| {
                *v = times_pow2(*v, row[i] + col[j]);
            },
        );
        for (v, &e) in out.rhs.iter_mut().zip(row) {
            *v = times_pow2(*v, e);
        }
        out
    }

    /// Units for a system: every second variable is measured in units of 2^-unit and its
    /// equation carries the rate 2^rate. The matrix then has rows and columns of very
    /// different size.
    fn units(s: &CondenseShape, unit: i32, rate: i32) -> (Vec<i32>, Vec<i32>) {
        let (n, m, nint, k) = (s.n(), s.m(), s.nint(), s.k());
        let of = |v: usize| (unit * (v % 2) as i32, rate * (v % 2) as i32);
        let row = (0..nint * m * n)
            .chain(0..n)
            .map(|i| of(i % n))
            .map(|(u, r)| r - u)
            .chain((0..k).map(|_| 0))
            .collect();
        let col = (0..n * (nint * m + 1))
            .map(|j| of(j % n).0)
            .chain((0..k).map(|_| 0))
            .collect();
        (row, col)
    }

    #[test]
    fn a_badly_scaled_system_is_solved_as_the_well_scaled_one() {
        let mut rng = Rng(21);
        let mut retried = 0;
        for (n, m, nint, k) in FACTOR_SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let dim = s.dim();
            let mut plain = Condenser::new(s).unwrap();
            let mut x = vec![0.0; dim];
            plain.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            assert!(plain.scale.is_none(), "{n} {m} {nint} {k}");
            let mono = plain.monodromy().unwrap();
            let lu = Lu::new(&sys.dense(&s), dim).unwrap();
            let mut xt = sys.rhs.clone();
            lu.solve_transpose(&mut xt).unwrap();
            for (unit, rate) in [(27, 0), (0, 55), (30, 25)] {
                let (row, col) = units(&s, unit, rate);
                let bad = rescaled(&s, &sys, &row, &col);
                for parallel in [false, true] {
                    let mut c = Condenser::new(s).unwrap();
                    let mut y = vec![0.0; dim];
                    c.solve(&bad.view(), &bad.rhs, &mut y, parallel).unwrap();
                    retried += usize::from(c.scale.is_some());
                    let back: Vec<f64> = y
                        .iter()
                        .zip(&col)
                        .map(|(&v, &e)| times_pow2(v, e))
                        .collect();
                    let tag = format!("{n} {m} {nint} {k} unit {unit} rate {rate}");
                    let err = max_diff(&back, &x);
                    assert!(err <= 1e-8 * max_abs(&x), "{tag}: solve {err}");

                    c.factor(&bad.view(), parallel).unwrap();
                    c.solve_factored(&bad.rhs, &mut y, parallel).unwrap();
                    let back: Vec<f64> = y
                        .iter()
                        .zip(&col)
                        .map(|(&v, &e)| times_pow2(v, e))
                        .collect();
                    let err = max_diff(&back, &x);
                    assert!(err <= 1e-8 * max_abs(&x), "{tag}: factored {err}");

                    let b: Vec<f64> = sys
                        .rhs
                        .iter()
                        .zip(&col)
                        .map(|(&v, &e)| times_pow2(v, e))
                        .collect();
                    c.solve_transpose_factored(&b, &mut y, parallel).unwrap();
                    let back: Vec<f64> = y
                        .iter()
                        .zip(&row)
                        .map(|(&v, &e)| times_pow2(v, e))
                        .collect();
                    let err = max_diff(&back, &xt);
                    assert!(err <= 1e-8 * max_abs(&xt), "{tag}: transpose {err}");

                    let end = nint * m * n;
                    let got = c.monodromy().unwrap();
                    let back: Vec<f64> = (0..n * n)
                        .map(|p| times_pow2(got[p], col[end + p % n] - col[p / n]))
                        .collect();
                    let err = max_diff(&back, &mono);
                    assert!(err <= 1e-8 * max_abs(&mono), "{tag}: monodromy {err}");

                    let mut d = Condenser::new(s).unwrap();
                    d.condense_intervals(&bad.view(), parallel).unwrap();
                    assert!(d.monodromy().is_ok(), "{tag}");
                }
            }
        }
        assert!(retried > 10, "only {retried} systems needed the retry");
    }

    #[test]
    fn a_singular_system_stays_singular_after_the_retry() {
        let mut rng = Rng(22);
        for (n, m, nint, k) in FACTOR_SHAPES {
            if k == 0 {
                continue;
            }
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let mut sys = Sys::random(&s, &mut rng);
            let dim = s.dim();
            // The first border row is zero, and then it is the last boundary row.
            for col in 0..dim {
                sys.border[k * col] = 0.0;
            }
            let (row, col) = units(&s, 0, 55);
            for sys in [&sys, &rescaled(&s, &sys, &row, &col)] {
                let mut c = Condenser::new(s).unwrap();
                assert_eq!(c.factor(&sys.view(), false), Err(LinalgError::Singular));
                assert!(c.scale.is_none());
            }
        }
    }

    /// Shapes with k from 0 to 4 for the factored solves.
    const FACTOR_SHAPES: [(usize, usize, usize, usize); 7] = [
        (1, 2, 1, 0),
        (2, 3, 4, 1),
        (3, 4, 5, 2),
        (2, 4, 3, 3),
        (3, 2, 6, 4),
        (4, 3, 5, 4),
        (2, 7, 3, 3),
    ];

    #[test]
    fn factored_solves_match_dense_lu() {
        let mut rng = Rng(13);
        for (n, m, nint, k) in FACTOR_SHAPES {
            let s = CondenseShape::new(n, m, nint, k).unwrap();
            let sys = Sys::random(&s, &mut rng);
            let dim = s.dim();
            let lu = Lu::new(&sys.dense(&s), dim).unwrap();
            let mut c = Condenser::new(s).unwrap();
            c.factor(&sys.view(), false).unwrap();
            for _ in 0..2 {
                let b: Vec<f64> = (0..dim).map(|_| rng.unit()).collect();
                let mut x = vec![0.0; dim];
                c.solve_factored(&b, &mut x, false).unwrap();
                let mut xd = b.clone();
                lu.solve(&mut xd).unwrap();
                let err = max_diff(&x, &xd);
                assert!(err <= 1e-10 * max_abs(&xd), "{n} {m} {nint} {k}: {err}");
                c.solve_transpose_factored(&b, &mut x, false).unwrap();
                let mut xt = b.clone();
                lu.solve_transpose(&mut xt).unwrap();
                let err = max_diff(&x, &xt);
                assert!(
                    err <= 1e-10 * max_abs(&xt),
                    "{n} {m} {nint} {k}: transpose {err}"
                );
            }
            // The factorization holds the same condensed intervals as a solve.
            let mut d = Condenser::new(s).unwrap();
            let mut x = vec![0.0; dim];
            d.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            assert_eq!(c.monodromy().unwrap(), d.monodromy().unwrap());
            // A solve leaves its factorization for later factored solves.
            let mut y = vec![0.0; dim];
            d.solve_factored(&sys.rhs, &mut y, false).unwrap();
            assert!(
                max_diff(&x, &y) <= 1e-12 * max_abs(&x),
                "{n} {m} {nint} {k}"
            );
        }
    }

    #[test]
    fn factored_solves_same_bits_in_a_pool() {
        let s = CondenseShape::new(2, 3, 37, 3).unwrap();
        let mut rng = Rng(4);
        let sys = Sys::random(&s, &mut rng);
        let b: Vec<f64> = (0..s.dim()).map(|_| rng.unit()).collect();
        let run = |parallel: bool| {
            let mut c = Condenser::new(s).unwrap();
            c.factor(&sys.view(), parallel).unwrap();
            let mut x = vec![0.0; s.dim()];
            let mut y = vec![0.0; s.dim()];
            c.solve_factored(&b, &mut x, parallel).unwrap();
            c.solve_transpose_factored(&b, &mut y, parallel).unwrap();
            (x, y)
        };
        let seq = run(false);
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(4)
            .build()
            .unwrap();
        let par = pool.install(|| run(true));
        let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
        assert_eq!(bits(&seq.0), bits(&par.0));
        assert_eq!(bits(&seq.1), bits(&par.1));
    }

    #[test]
    fn factored_solve_errors() {
        let s = CondenseShape::new(2, 3, 4, 2).unwrap();
        let sys = Sys::random(&s, &mut Rng(8));
        let dim = s.dim();
        let mut x = vec![0.0; dim];
        let mut c = Condenser::new(s).unwrap();
        assert_eq!(
            c.solve_factored(&sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            c.solve_transpose_factored(&sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        // Condensed intervals without the reduced factorization.
        c.condense_intervals(&sys.view(), false).unwrap();
        assert_eq!(
            c.solve_factored(&sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        c.factor(&sys.view(), false).unwrap();
        assert_eq!(
            c.solve_factored(&sys.rhs[1..], &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            c.solve_transpose_factored(&sys.rhs, &mut x[1..], false),
            Err(LinalgError::BadShape)
        );
        let mut rhs = sys.rhs.clone();
        rhs[5] = f64::NAN;
        assert_eq!(
            c.solve_factored(&rhs, &mut x, false),
            Err(LinalgError::NotFinite)
        );
        assert_eq!(
            c.solve_transpose_factored(&rhs, &mut x, false),
            Err(LinalgError::NotFinite)
        );
        // A bad right-hand side leaves the factorization usable.
        c.solve_factored(&sys.rhs, &mut x, false).unwrap();
        // A failed factorization cannot be reused.
        let mut bad = Sys::random(&s, &mut Rng(8));
        for col in 0..dim {
            bad.border[1 + s.k() * col] = 0.0;
        }
        assert_eq!(c.factor(&bad.view(), false), Err(LinalgError::Singular));
        assert_eq!(
            c.solve_factored(&sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            c.solve_transpose_factored(&sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(c.monodromy(), Err(LinalgError::BadShape));
    }

    #[test]
    fn reuse_across_solves() {
        let s = CondenseShape::new(3, 4, 5, 2).unwrap();
        let mut rng = Rng(9);
        let mut c = Condenser::new(s).unwrap();
        for _ in 0..2 {
            let sys = Sys::random(&s, &mut rng);
            let mut x = vec![0.0; s.dim()];
            c.solve(&sys.view(), &sys.rhs, &mut x, false).unwrap();
            assert_eq!(x, solve(&s, &sys, false));
        }
    }

    #[test]
    fn bad_shapes_and_lengths() {
        for (n, m, nint, k) in [
            (0, 2, 1, 0),
            (1, 1, 1, 0),
            (1, 2, 0, 0),
            (usize::MAX / 2, 2, 2, 0),
        ] {
            assert_eq!(
                CondenseShape::new(n, m, nint, k),
                Err(LinalgError::BadShape)
            );
        }
        let s = CondenseShape::new(2, 3, 4, 2).unwrap();
        let sys = Sys::random(&s, &mut Rng(1));
        let mut c = Condenser::new(s).unwrap();
        let mut x = vec![0.0; s.dim()];
        let short = BlockSystem {
            blocks: &sys.blocks[1..],
            ..sys.view()
        };
        assert_eq!(
            c.solve(&short, &sys.rhs, &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            c.solve(&sys.view(), &sys.rhs[1..], &mut x, false),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            c.solve(&sys.view(), &sys.rhs, &mut x[1..], false),
            Err(LinalgError::BadShape)
        );
        let mut rhs = sys.rhs.clone();
        rhs[3] = f64::NAN;
        assert_eq!(
            c.solve(&sys.view(), &rhs, &mut x, false),
            Err(LinalgError::NotFinite)
        );
        assert_eq!(c.monodromy(), Err(LinalgError::BadShape));
    }

    #[test]
    fn singular_interval_and_singular_reduced_system() {
        let s = CondenseShape::new(2, 3, 4, 2).unwrap();
        let (n, nm, k) = (s.n(), s.block_rows(), s.k());
        let mut x = vec![0.0; s.dim()];
        // Unknown u_1 (the first interior column of interval 0) appears nowhere.
        let mut sys = Sys::random(&s, &mut Rng(2));
        sys.blocks[nm * n..nm * (n + 1)].fill(0.0);
        for r in 0..k {
            sys.border[r + k * n] = 0.0;
        }
        for parallel in [false, true] {
            let mut c = Condenser::new(s).unwrap();
            assert_eq!(
                c.solve(&sys.view(), &sys.rhs, &mut x, parallel),
                Err(LinalgError::Singular)
            );
        }
        // A zero border row.
        let mut sys = Sys::random(&s, &mut Rng(2));
        for col in 0..s.dim() {
            sys.border[1 + k * col] = 0.0;
        }
        let mut c = Condenser::new(s).unwrap();
        assert_eq!(
            c.solve(&sys.view(), &sys.rhs, &mut x, false),
            Err(LinalgError::Singular)
        );
        assert_eq!(c.monodromy(), Err(LinalgError::BadShape));
    }

    /// Fills the interior columns of interval `j` so that its elimination overflows after a
    /// finite pivot.
    fn overflow_interval(s: &CondenseShape, sys: &mut Sys, j: usize) {
        let (n, nm, ni) = (s.n(), s.block_rows(), s.ni());
        let blk = &mut sys.blocks[j * nm * s.block_cols()..];
        for c in 0..ni {
            for r in 0..nm {
                blk[r + nm * (n + c)] = match (c, r) {
                    (0, 0) => 1e308,
                    (0, _) => -9e307,
                    _ => 1.7e308,
                };
            }
        }
    }

    #[test]
    fn several_threads_report_the_error_of_the_first_interval() {
        let s = CondenseShape::new(2, 3, 64, 2).unwrap();
        let (n, nm) = (s.n(), s.block_rows());
        for (singular, first) in [
            (0, LinalgError::Singular),
            (63, LinalgError::NotFinite),
            (31, LinalgError::NotFinite),
        ] {
            let mut sys = Sys::random(&s, &mut Rng(4));
            for j in 0..64 {
                overflow_interval(&s, &mut sys, j);
            }
            let at = singular * nm * s.block_cols();
            sys.blocks[at + nm * n..at + nm * (n + 1)].fill(0.0);
            let mut c = Condenser::new(s).unwrap();
            assert_eq!(c.condense_all(&sys.view(), &sys.rhs, false), Err(first));
            for run in 0..300 {
                assert_eq!(
                    c.condense_all(&sys.view(), &sys.rhs, true),
                    Err(first),
                    "singular interval {singular}, run {run}"
                );
            }
        }
    }

    /// The timings behind the parallel threshold of the cycle problem. Run with
    /// `cargo test --release -p pc-linalg timing -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn timing_sequential_and_parallel() {
        use std::time::Instant;
        let median = |c: &mut Condenser, sys: &Sys, x: &mut [f64], par: bool| {
            let mut t: Vec<f64> = (0..15)
                .map(|_| {
                    let start = Instant::now();
                    c.solve(&sys.view(), &sys.rhs, x, par).unwrap();
                    start.elapsed().as_secs_f64()
                })
                .collect();
            t.sort_by(f64::total_cmp);
            t[t.len() / 2]
        };
        for threads in [2, 4, 6, 12] {
            let pool = rayon::ThreadPoolBuilder::new()
                .num_threads(threads)
                .build()
                .unwrap();
            for n in [2, 4, 10] {
                for nint in [20, 40, 80, 160, 320, 640] {
                    let s = CondenseShape::new(n, 4, nint, 2).unwrap();
                    let sys = Sys::random(&s, &mut Rng(5));
                    let mut c = Condenser::new(s).unwrap();
                    let mut x = vec![0.0; s.dim()];
                    let seq = median(&mut c, &sys, &mut x, false);
                    let par = pool.install(|| median(&mut c, &sys, &mut x, true));
                    println!(
                        "threads {threads:2} n {n:2} N {nint:3}: seq {:8.1} us, par {:8.1} us, \
                         speedup {:.2}",
                        seq * 1e6,
                        par * 1e6,
                        seq / par
                    );
                }
            }
        }
    }
}
