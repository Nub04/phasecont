//! Error type and dense LU with partial pivoting.

use faer::dyn_stack::{MemBuffer, MemStack};
use faer::linalg::lu::partial_pivoting::factor::{lu_in_place, lu_in_place_scratch};
use faer::linalg::lu::partial_pivoting::solve::{
    solve_in_place_scratch, solve_in_place_with_conj, solve_transpose_in_place_scratch,
    solve_transpose_in_place_with_conj,
};
use faer::mat::MatMut;
use faer::perm::PermRef;
use faer::{Conj, Mat, Par, get_global_parallelism};

use crate::scale::{MARGIN, column_exponent, row_exponent, times_pow2};

/// Failure of a dense linear algebra call.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinalgError {
    /// A slice length does not match the stated dimensions, or k exceeds the dimension.
    BadShape,
    /// The input contains NaN or infinity, or the result does.
    NotFinite,
    /// The matrix is singular to working precision.
    Singular,
    /// An iterative factorization (eigenvalues, SVD) did not converge.
    NoConvergence,
    /// A workspace could not be allocated.
    OutOfMemory,
    /// A dense matrix of this size could not be reserved.
    NoRoom { rows: usize, cols: usize },
}

impl std::fmt::Display for LinalgError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        if let LinalgError::NoRoom { rows, cols } = *self {
            let bytes = (rows as u128) * (cols as u128) * 8;
            if rows == 1 {
                return write!(
                    f,
                    "not enough memory for a dense array of {cols} numbers ({bytes} bytes)"
                );
            }
            return write!(
                f,
                "not enough memory for a dense matrix of {rows} by {cols} numbers ({bytes} bytes)"
            );
        }
        f.write_str(match self {
            LinalgError::BadShape => "dimension mismatch",
            LinalgError::NotFinite => "NaN or infinity in matrix",
            LinalgError::Singular => "matrix is singular to working precision",
            LinalgError::NoConvergence => "factorization did not converge",
            LinalgError::OutOfMemory => "not enough memory for the linear solve",
            LinalgError::NoRoom { .. } => unreachable!("written above"),
        })
    }
}

impl std::error::Error for LinalgError {}

/// From this many numbers on, [`room`] tries the reservation; smaller matrices are left to
/// the allocator, so that the solves of small models cost nothing more.
const ROOM_CHECK: usize = 1 << 17;

/// From this many numbers on, a packed matrix product is asked for ahead of time. It lies far
/// below [`ROOM_CHECK`]: the kernels that pack end the process when they are refused, and the
/// products of a matrix far below 1 MiB take a few hundred KiB. A matrix of order 28
/// or less stays under it and costs nothing more.
const PRODUCT_CHECK: usize = 1 << 13;

/// Says whether `len` doubles can be reserved, by reserving them and letting them go.
fn reserves(len: usize) -> bool {
    let mut probe: Vec<f64> = Vec::new();
    let done = probe.try_reserve_exact(len).is_ok();
    // The optimizer may drop an unused allocation and take it as done.
    std::hint::black_box(probe.as_ptr());
    done
}

/// Says whether a dense `rows` by `cols` matrix of doubles can be reserved, by reserving it
/// and letting it go. A caller asks before an allocation that would end the process when it
/// fails, and gets an error instead. It sets no budget.
pub fn room(rows: usize, cols: usize) -> Result<(), LinalgError> {
    let no = LinalgError::NoRoom { rows, cols };
    let len = rows.checked_mul(cols).ok_or(no)?;
    if len >= ROOM_CHECK && !reserves(len) {
        return Err(no);
    }
    Ok(())
}

/// At most this much of the common size of two factors is packed at once. `gemm` takes 512 or
/// what its rule makes of the first cache: 2048 for the 128 KiB of an Apple processor, and at
/// most 4096 for a cache of up to 64 KiB.
const PACKED_AT_ONCE: usize = 1 << 12;

/// The most numbers that the matrix products inside a factorization of order `n` hold in
/// packed copies of their factors, for a caller that asks for the memory of a whole step.
///
/// On x86-64 with AVX2 the kernels keep their buffers for each thread, and this is 0. On every
/// other processor faer takes the kernels of `gemm`, which allocate the copies anew in each
/// product and end the process when they are refused. With `k` the common size of the two
/// factors these are `k` numbers for each row of the result and for each column of it, the
/// columns rounded up to 4, and up to 512 columns where the processor tells no size of its last
/// cache. A factorization multiplies blocks whose common size is at most half its order, and
/// `gemm` packs at most [`PACKED_AT_ONCE`] of it at a time.
pub fn product_numbers(n: usize) -> usize {
    packed_numbers(n, n.div_ceil(2))
}

/// The numbers of the packed copies of two factors of order `n` with the common size `k`.
fn packed_numbers(n: usize, k: usize) -> usize {
    #[cfg(target_arch = "x86_64")]
    if std::arch::is_x86_feature_detected!("avx2") && std::arch::is_x86_feature_detected!("fma") {
        return 0;
    }
    let line = n.saturating_add(8);
    k.min(PACKED_AT_ONCE)
        .saturating_mul(line.max(512).saturating_add(line))
}

/// [`product_numbers`] for a decomposition of order `n` by Householder reflections: the
/// eigenvalues, the singular values and a QR factorization. The common size of the factors of
/// their products goes up to `n`.
pub fn reflector_numbers(n: usize) -> usize {
    packed_numbers(n, n)
}

/// Says whether `own` numbers and those of the products of a factorization of order `n`
/// ([`product_numbers`]) can be reserved together.
pub(crate) fn product_room(own: usize, n: usize) -> Result<(), LinalgError> {
    packed_room(own, product_numbers(n), n)
}

/// [`product_room`] for a decomposition with the products of [`reflector_numbers`].
pub(crate) fn reflector_room(own: usize, n: usize) -> Result<(), LinalgError> {
    packed_room(own, reflector_numbers(n), n)
}

/// Says whether `own` numbers and `products` numbers of packed copies can be reserved
/// together, for a matrix of order `n`.
pub(crate) fn packed_room(own: usize, products: usize, n: usize) -> Result<(), LinalgError> {
    let len = own.saturating_add(products);
    if (len >= ROOM_CHECK || products >= PRODUCT_CHECK) && !reserves(len) {
        return Err(LinalgError::NoRoom { rows: n, cols: n });
    }
    Ok(())
}

/// Checks `a.len() == rows * cols` (without overflow) and that every entry is finite.
pub(crate) fn check(a: &[f64], rows: usize, cols: usize) -> Result<(), LinalgError> {
    if rows.checked_mul(cols) != Some(a.len()) {
        return Err(LinalgError::BadShape);
    }
    if a.iter().any(|x| !x.is_finite()) {
        return Err(LinalgError::NotFinite);
    }
    Ok(())
}

/// Splits a finite nonzero `x` into `(m, e)` with 0.5 <= |m| < 1 and x = m * 2^e.
fn frexp(x: f64) -> (f64, i32) {
    // A subnormal has no implicit bit; scale it into the normal range first.
    let (x, shift) = if x.is_normal() {
        (x, 0)
    } else {
        (x * 2f64.powi(64), -64)
    };
    let bits = x.to_bits();
    let biased = ((bits >> 52) & 0x7ff) as i32;
    // Replace the exponent field with that of 0.5 (biased 1022).
    let m = f64::from_bits((bits & !(0x7ff << 52)) | (1022 << 52));
    (m, biased - 1022 + shift)
}

/// m * 2^e for 0.5 <= |m| < 1. Out of range, it saturates at +-f64::MAX or at
/// +-f64::MIN_POSITIVE, keeping the sign.
fn ldexp_saturating(m: f64, e: i64) -> f64 {
    if e > 1024 {
        f64::MAX.copysign(m)
    } else if e < -1021 {
        f64::MIN_POSITIVE.copysign(m)
    } else {
        // 2m is in [1, 2) and 2^(e-1) is a normal power of two, so the product is exact.
        let p = f64::from_bits(((e - 1 + 1023) as u64) << 52);
        (2.0 * m) * p
    }
}

/// LU factorization with partial (row) pivoting of a square matrix.
///
/// The factors are kept packed in one faer `Mat`: L below the diagonal with an implicit
/// unit diagonal, U on and above it. The `Mat` has the same layout as the copy that
/// `PartialPivLu::new` factors, so the arithmetic is the same.
///
/// Where the plain factorization reports a singular matrix, [`Lu::new`] and
/// [`Lu::from_fn`] try once more on the matrix with its rows and columns scaled by powers
/// of two (SPEC section 5, "Scaled retry"). `det`, `solve`, `solve_transpose` and
/// `min_pivot` then still speak of the unscaled matrix. A matrix that the plain
/// factorization takes is not touched.
pub struct Lu {
    n: usize,
    lu: Mat<f64>,
    perm_fwd: Box<[usize]>,
    perm_bwd: Box<[usize]>,
    det: f64,
    min_pivot: f64,
    /// Set when the factors are those of the scaled matrix.
    scale: Option<Box<Scale>>,
}

/// The factored matrix is `diag(2^-row) A diag(2^-col)`.
struct Scale {
    row: Vec<i32>,
    col: Vec<i32>,
}

/// Factors and the extreme pivot magnitudes, before any pivot test.
struct Factors {
    lu: Mat<f64>,
    perm_fwd: Vec<usize>,
    perm_bwd: Vec<usize>,
    umin: f64,
    umax: f64,
}

impl Factors {
    fn of(mut m: Mat<f64>, n: usize) -> Factors {
        let par = get_global_parallelism();
        let mut perm_fwd = vec![0usize; n];
        let mut perm_bwd = vec![0usize; n];
        lu_in_place(
            m.as_mut(),
            &mut perm_fwd,
            &mut perm_bwd,
            par,
            MemStack::new(&mut MemBuffer::new(lu_in_place_scratch::<usize, f64>(
                n,
                n,
                par,
                Default::default(),
            ))),
            Default::default(),
        );
        let (umin, umax) = pivot_range(&m, n);
        Factors {
            lu: m,
            perm_fwd,
            perm_bwd,
            umin,
            umax,
        }
    }
}

impl Lu {
    /// Factors the n-by-n column-major matrix `a`.
    ///
    /// Returns `Singular` when a pivot is 0 or min |u_ii| <= n * EPSILON * max |u_ii|, and
    /// the scaled retry does not find the matrix regular either.
    ///
    /// At a branch point the bordered tangent matrix of a continuation is singular, and the
    /// threshold is relative, so the result there is `Singular` and not a tiny determinant.
    /// Callers on a branch treat `Singular` from that matrix as a zero of the branch-point
    /// test function, not as a failure of the run.
    pub fn new(a: &[f64], n: usize) -> Result<Lu, LinalgError> {
        match Lu::new_unscaled(a, n) {
            Err(LinalgError::Singular) => Lu::scaled(n, |i, j| a[i + n * j]),
            r => r,
        }
    }

    /// [`Lu::new`] without the scaled retry, for the equilibrium search whose points a front
    /// end labels. Its rule for a singular Jacobian is stated on the plain pivot test (SPEC
    /// section 8ai-2).
    pub fn new_unscaled(a: &[f64], n: usize) -> Result<Lu, LinalgError> {
        let len = n.checked_mul(n).ok_or(LinalgError::BadShape)?;
        if a.len() != len {
            return Err(LinalgError::BadShape);
        }
        check(a, n, n)?;
        if n == 0 {
            return Ok(Lu::empty());
        }
        room(n, n)?;
        Lu::factor(Mat::from_fn(n, n, |i, j| a[i + n * j]), n)
    }

    /// Factors the n-by-n matrix whose entry (i, j) is `f(i, j)`, without a column-major
    /// copy of it. `f` is called once per entry, and again for each entry when the plain
    /// factorization finds the matrix singular. `NotFinite` when `f` returns NaN or
    /// infinity, before any factoring.
    pub fn from_fn(n: usize, mut f: impl FnMut(usize, usize) -> f64) -> Result<Lu, LinalgError> {
        if n == 0 {
            return Ok(Lu::empty());
        }
        room(n, n)?;
        let mut finite = true;
        let m = Mat::from_fn(n, n, |i, j| {
            let v = f(i, j);
            finite &= v.is_finite();
            v
        });
        if !finite {
            return Err(LinalgError::NotFinite);
        }
        match Lu::factor(m, n) {
            Err(LinalgError::Singular) => Lu::scaled(n, f),
            r => r,
        }
    }

    /// Factors the n-by-n matrix made of `rows` (its first n - 1 rows, column-major) and
    /// `last` (its last row), the bordered matrix of a continuation. It is [`Lu::from_fn`]
    /// on that matrix, with the same values in the same places and the same results, but it
    /// copies each column at once instead of asking for one entry at a time. `BadShape` when
    /// n is 0 or a length does not fit.
    pub fn from_border_row(n: usize, rows: &[f64], last: &[f64]) -> Result<Lu, LinalgError> {
        if n == 0 || last.len() != n || (n - 1).checked_mul(n) != Some(rows.len()) {
            return Err(LinalgError::BadShape);
        }
        room(n, n)?;
        let mut m = Mat::<f64>::with_capacity(n, n);
        // The stride is the row capacity.
        assert!(m.col_stride() >= n as isize);
        // Both stay valid and unchanged until `m` is moved or reallocated, which happens
        // only after the last write.
        let stride = m.col_stride();
        let base = m.as_ptr_mut();
        let mut finite = true;
        // SAFETY: `base` points to the storage of `m`, `stride` rows (at least n, asserted)
        // by at least n columns (`with_capacity` reserves the columns asked for).
        // - Each write is at `base + j * stride + i` with j < n (`last` has n entries) and
        //   i < n, so it is inside that storage.
        // - `col` has n - 1 doubles (`rows` has (n - 1) * n, checked above) and does not
        //   overlap the storage, which was allocated here; a slice pointer is aligned.
        // - `set_dims(n, n)` needs n rows and n columns within the capacity and every entry
        //   initialized: for every j < n the loop writes the entries 0 to n - 2 (the copy)
        //   and n - 1 of column j, and nothing between the loop and the call can leave it.
        unsafe {
            for (j, &end) in last.iter().enumerate() {
                let col = &rows[(n - 1) * j..(n - 1) * (j + 1)];
                let to = base.offset(j as isize * stride);
                std::ptr::copy_nonoverlapping(col.as_ptr(), to, n - 1);
                to.add(n - 1).write(end);
                finite &= col.iter().fold(end.is_finite(), |a, v| a & v.is_finite());
            }
            m.set_dims(n, n);
        }
        if !finite {
            return Err(LinalgError::NotFinite);
        }
        match Lu::factor(m, n) {
            Err(LinalgError::Singular) => Lu::scaled(n, |i, j| {
                if i + 1 < n {
                    rows[(n - 1) * j + i]
                } else {
                    last[j]
                }
            }),
            r => r,
        }
    }

    fn empty() -> Lu {
        Lu {
            n: 0,
            lu: Mat::zeros(0, 0),
            perm_fwd: Box::new([]),
            perm_bwd: Box::new([]),
            det: 1.0,
            min_pivot: f64::INFINITY,
            scale: None,
        }
    }

    fn factor(m: Mat<f64>, n: usize) -> Result<Lu, LinalgError> {
        product_room(0, n)?;
        let f = Factors::of(m, n);
        if fails_pivot_test(f.umin, f.umax, n) {
            return Err(LinalgError::Singular);
        }
        Lu::finish(f, n, None)
    }

    /// The scaled retry. The matrix is scaled columns first and, in a second attempt, rows
    /// first: rows first suits rows with rates of very different size, columns first
    /// suits variables in very different units. The attempt whose smallest pivot is
    /// largest against the size of its scaled matrix is taken, if it is above
    /// [`MARGIN`]; `Singular` otherwise.
    fn scaled(n: usize, mut f: impl FnMut(usize, usize) -> f64) -> Result<Lu, LinalgError> {
        let mut best: Option<(f64, Factors, Scale)> = None;
        for columns_first in [true, false] {
            // A second copy of a large matrix must not end the process either.
            room(n, n)?;
            let mut m = Mat::from_fn(n, n, &mut f);
            let mut s = Scale {
                row: vec![0; n],
                col: vec![0; n],
            };
            for columns in [columns_first, !columns_first] {
                for k in 0..n {
                    let at = |l: usize| if columns { (l, k) } else { (k, l) };
                    let max = (0..n).fold(0.0_f64, |a, l| a.max(m[at(l)].abs()));
                    let e = if columns {
                        column_exponent(max)
                    } else {
                        row_exponent(max)
                    };
                    if e != 0 {
                        for l in 0..n {
                            m[at(l)] = times_pow2(m[at(l)], -e);
                        }
                        if columns {
                            s.col[k] = e;
                        } else {
                            s.row[k] = e;
                        }
                    }
                }
            }
            if s.row.iter().chain(&s.col).all(|&e| e == 0) {
                continue;
            }
            let mut size = 0.0_f64;
            for j in 0..n {
                for i in 0..n {
                    size = size.max(m[(i, j)].abs());
                }
            }
            product_room(0, n)?;
            let fac = Factors::of(m, n);
            let ratio = fac.umin / fac.umax.max(size);
            if ratio > MARGIN && best.as_ref().is_none_or(|b| ratio > b.0) {
                best = Some((ratio, fac, s));
            }
        }
        match best {
            Some((_, fac, s)) => Lu::finish(fac, n, Some(Box::new(s))),
            None => Err(LinalgError::Singular),
        }
    }

    /// Determinant and smallest pivot of factors that passed their pivot test.
    fn finish(f: Factors, n: usize, scale: Option<Box<Scale>>) -> Result<Lu, LinalgError> {
        let Factors {
            lu: m,
            perm_fwd,
            perm_bwd,
            mut umin,
            ..
        } = f;
        if (0..n).any(|i| !m[(i, i)].is_finite()) {
            return Err(LinalgError::NotFinite);
        }
        let (mant, mut exp) = pivot_product(&m, n);
        if let Some(s) = &scale {
            exp += s
                .row
                .iter()
                .chain(&s.col)
                .map(|&e| i64::from(e))
                .sum::<i64>();
            // The pivots of the unscaled matrix in the same pivot order.
            umin = (0..n).fold(f64::INFINITY, |a, i| {
                a.min(times_pow2(m[(i, i)].abs(), s.row[perm_fwd[i]] + s.col[i]))
            });
        }
        let mut det = ldexp_saturating(mant, exp);
        if odd_permutation(&perm_fwd, &mut vec![0u64; n.div_ceil(64)]) {
            det = -det;
        }
        Ok(Lu {
            n,
            lu: m,
            perm_fwd: perm_fwd.into_boxed_slice(),
            perm_bwd: perm_bwd.into_boxed_slice(),
            det,
            min_pivot: umin,
            scale,
        })
    }

    /// Overwrites `b` with A^-1 b. `BadShape` when `b.len() != n`.
    pub fn solve(&self, b: &mut [f64]) -> Result<(), LinalgError> {
        self.check_rhs(b)?;
        if let Some(s) = &self.scale {
            Lu::unscale(b, &s.row);
        }
        if self.n > 0 {
            let par = get_global_parallelism();
            // The packed matrix is both factors: the unit lower solve reads only the strict
            // lower triangle, the upper solve reads the diagonal and above.
            solve_in_place_with_conj(
                self.lu.as_ref(),
                self.lu.as_ref(),
                self.perm(),
                Conj::No,
                MatMut::from_column_major_slice_mut(b, self.n, 1),
                par,
                MemStack::new(&mut MemBuffer::new(solve_in_place_scratch::<usize, f64>(
                    self.n, 1, par,
                ))),
            );
        }
        if let Some(s) = &self.scale {
            Lu::unscale(b, &s.col);
        }
        Ok(())
    }

    /// Overwrites `b` with A^-T b. `BadShape` when `b.len() != n`.
    pub fn solve_transpose(&self, b: &mut [f64]) -> Result<(), LinalgError> {
        self.check_rhs(b)?;
        if let Some(s) = &self.scale {
            Lu::unscale(b, &s.col);
        }
        if self.n > 0 {
            let par = get_global_parallelism();
            solve_transpose_in_place_with_conj(
                self.lu.as_ref(),
                self.lu.as_ref(),
                self.perm(),
                Conj::No,
                MatMut::from_column_major_slice_mut(b, self.n, 1),
                par,
                MemStack::new(&mut MemBuffer::new(solve_transpose_in_place_scratch::<
                    usize,
                    f64,
                >(self.n, 1, par))),
            );
        }
        if let Some(s) = &self.scale {
            Lu::unscale(b, &s.row);
        }
        Ok(())
    }

    /// `b[i] * 2^-e[i]`, the scaling of a right-hand side or of a solution.
    fn unscale(b: &mut [f64], e: &[i32]) {
        for (v, &e) in b.iter_mut().zip(e) {
            *v = times_pow2(*v, -e);
        }
    }

    fn perm(&self) -> PermRef<'_, usize> {
        // SAFETY: both arrays came from lu_in_place, which fills a permutation and its inverse.
        unsafe { PermRef::new_unchecked(&self.perm_fwd, &self.perm_bwd, self.n) }
    }

    /// Determinant, with the sign of the row swaps counted. A determinant outside the f64
    /// range saturates at +-f64::MAX or +-f64::MIN_POSITIVE with its sign, so it is never
    /// 0, infinite or NaN.
    pub fn det(&self) -> f64 {
        self.det
    }

    /// Smallest |u_ii| of the factorization: a bounded measure of the distance to a singular
    /// matrix, with the same zero as the determinant. `INFINITY` for n = 0.
    pub fn min_pivot(&self) -> f64 {
        self.min_pivot
    }

    fn check_rhs(&self, b: &[f64]) -> Result<(), LinalgError> {
        if b.len() == self.n {
            Ok(())
        } else {
            Err(LinalgError::BadShape)
        }
    }
}

/// The smallest and the largest modulus of the pivots of packed LU factors.
fn pivot_range(lu: &Mat<f64>, n: usize) -> (f64, f64) {
    let mut umin = f64::INFINITY;
    let mut umax = 0.0_f64;
    for i in 0..n {
        let d = lu[(i, i)];
        umin = umin.min(d.abs());
        umax = umax.max(d.abs());
    }
    (umin, umax)
}

/// Whether the plain factorization counts as that of a singular matrix.
fn fails_pivot_test(umin: f64, umax: f64, n: usize) -> bool {
    umin == 0.0 || umin <= (n as f64) * f64::EPSILON * umax
}

/// Product of the pivots as mantissa * 2^exp, so that no partial product overflows or
/// underflows. Scaling by a power of two is exact, so the result has the same bits as a
/// plain running product whenever that product stays normal.
fn pivot_product(lu: &Mat<f64>, n: usize) -> (f64, i64) {
    let mut mant = 1.0;
    let mut exp = 0i64;
    for i in 0..n {
        let (mm, e) = frexp(lu[(i, i)]);
        let (mm, e2) = frexp(mant * mm);
        mant = mm;
        exp += i64::from(e) + i64::from(e2);
    }
    (mant, exp)
}

/// Whether the row permutation has the sign -1: (-1)^(n - number of cycles). `seen` is one
/// bit for each row, all clear.
fn odd_permutation(perm: &[usize], seen: &mut [u64]) -> bool {
    let n = perm.len();
    let mut cycles = 0usize;
    for start in 0..n {
        if seen[start / 64] >> (start % 64) & 1 == 0 {
            cycles += 1;
            let mut j = start;
            while seen[j / 64] >> (j % 64) & 1 == 0 {
                seen[j / 64] |= 1 << (j % 64);
                j = perm[j];
            }
        }
    }
    (n - cycles) % 2 == 1
}

/// The largest matrix that a [`LuWork`] holds. A kept matrix of a large model would raise
/// the memory that a run needs at its peak and could end a run that fits without it.
pub const MAX_WORK: usize = 64;

/// The storage of one factorization and solve, kept for the next matrix of the same size. A
/// branch of a small model solves one bordered system after another, and
/// [`Lu::from_border_row`] takes six allocations for each.
pub struct LuWork {
    /// Read once, so that the workspace of the solve fits every later call.
    par: Par,
    lu: Mat<f64>,
    perm_fwd: Vec<usize>,
    perm_bwd: Vec<usize>,
    factor: MemBuffer,
    solve: MemBuffer,
}

impl LuWork {
    /// The storage for `n` by `n` matrices, or `None` when n is 0 or above [`MAX_WORK`], or
    /// when an allocation is refused. The caller then factors with [`Lu`].
    pub fn new(n: usize) -> Option<LuWork> {
        if n == 0 || n > MAX_WORK {
            return None;
        }
        let par = get_global_parallelism();
        let mut lu = Mat::<f64>::new();
        lu.try_reserve(n, n).ok()?;
        // Within the reserved capacity, so this only writes the entries.
        lu.resize_with(n, n, |_, _| 0.0);
        let index = || {
            let mut v = Vec::new();
            v.try_reserve_exact(n).ok()?;
            v.resize(n, 0usize);
            Some(v)
        };
        Some(LuWork {
            par,
            lu,
            perm_fwd: index()?,
            perm_bwd: index()?,
            factor: MemBuffer::try_new(lu_in_place_scratch::<usize, f64>(
                n,
                n,
                par,
                Default::default(),
            ))
            .ok()?,
            solve: MemBuffer::try_new(solve_in_place_scratch::<usize, f64>(n, 1, par)).ok()?,
        })
    }

    /// Solves A sol = rhs for the matrix of `rows` and `last` as in [`Lu::from_border_row`]
    /// and returns det A: the bits of that factorization and of [`Lu::solve`].
    ///
    /// `None`, with `sol` untouched, for a wrong length, a value that is not finite or a
    /// matrix that the plain factorization does not take. The caller then goes through
    /// [`Lu::from_border_row`], which names the error or takes the scaled retry. Every call
    /// writes all that it reads, so nothing is left of an earlier one.
    pub fn solve_border_row(
        &mut self,
        rows: &[f64],
        last: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Option<f64> {
        let n = self.lu.nrows();
        let m = n - 1;
        if rows.len() != m * n || last.len() != n || rhs.len() != n || sol.len() != n {
            return None;
        }
        let mut finite = true;
        for (j, &end) in last.iter().enumerate() {
            let col = &rows[m * j..m * (j + 1)];
            let to = self.lu.col_as_slice_mut(j);
            to[..m].copy_from_slice(col);
            to[m] = end;
            finite &= col.iter().fold(end.is_finite(), |a, v| a & v.is_finite());
        }
        if !finite {
            return None;
        }
        let (_, perm) = lu_in_place(
            self.lu.as_mut(),
            &mut self.perm_fwd,
            &mut self.perm_bwd,
            self.par,
            MemStack::new(&mut self.factor),
            Default::default(),
        );
        let (umin, umax) = pivot_range(&self.lu, n);
        if fails_pivot_test(umin, umax, n) || (0..n).any(|i| !self.lu[(i, i)].is_finite()) {
            return None;
        }
        let (mant, exp) = pivot_product(&self.lu, n);
        let mut det = ldexp_saturating(mant, exp);
        if odd_permutation(perm.arrays().0, &mut [0u64; MAX_WORK.div_ceil(64)]) {
            det = -det;
        }
        sol.copy_from_slice(rhs);
        solve_in_place_with_conj(
            self.lu.as_ref(),
            self.lu.as_ref(),
            perm,
            Conj::No,
            MatMut::from_column_major_slice_mut(sol, n, 1),
            self.par,
            MemStack::new(&mut self.solve),
        );
        Some(det)
    }
}

#[cfg(test)]
pub(crate) mod testutil {
    /// SplitMix64 generator for tests.
    pub struct Rng(pub u64);
    impl Rng {
        pub fn next_u64(&mut self) -> u64 {
            self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
            let mut z = self.0;
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            z ^ (z >> 31)
        }
        /// Uniform in [-1, 1).
        pub fn unit(&mut self) -> f64 {
            (self.next_u64() >> 11) as f64 / (1u64 << 52) as f64 - 1.0
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testutil::Rng;
    use super::*;

    fn matvec(a: &[f64], n: usize, x: &[f64], transpose: bool) -> Vec<f64> {
        (0..n)
            .map(|i| {
                (0..n)
                    .map(|j| if transpose { a[j + n * i] } else { a[i + n * j] } * x[j])
                    .sum()
            })
            .collect()
    }

    #[test]
    fn residuals_random_well_conditioned() {
        let mut rng = Rng(42);
        for n in 1..=20 {
            // Diagonally dominant, so well conditioned.
            let mut a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
            for i in 0..n {
                a[i + n * i] += n as f64 + 1.0;
            }
            let b: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
            let bn = b.iter().fold(0.0_f64, |m, x| m.max(x.abs()));
            let lu = Lu::new(&a, n).unwrap();
            for transpose in [false, true] {
                let mut x = b.clone();
                if transpose {
                    lu.solve_transpose(&mut x).unwrap();
                } else {
                    lu.solve(&mut x).unwrap();
                }
                let ax = matvec(&a, n, &x, transpose);
                let r = ax
                    .iter()
                    .zip(&b)
                    .fold(0.0_f64, |m, (p, q)| m.max((p - q).abs()));
                assert!(r <= 1e-12 * bn, "n={n} transpose={transpose} r={r}");
            }
        }
    }

    #[test]
    fn det_sign_on_permutations() {
        // Transposition (one swap): det -1. 3-cycle: det +1. Identity: +1.
        let swap = [0.0, 1.0, 1.0, 0.0];
        assert_eq!(Lu::new(&swap, 2).unwrap().det(), -1.0);
        // Column-major 3-cycle: e0 -> e1 -> e2 -> e0.
        let cyc = [0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0];
        assert_eq!(Lu::new(&cyc, 3).unwrap().det(), 1.0);
        // Swap of rows 0 and 2 of a 3x3 identity.
        let p = [0.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0];
        assert_eq!(Lu::new(&p, 3).unwrap().det(), -1.0);
        let id = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        assert_eq!(Lu::new(&id, 3).unwrap().det(), 1.0);
    }

    #[test]
    fn det_hand_3x3() {
        // Rows: [2 0 1; 1 3 2; 1 1 1]. det = 2(3-2) - 0 + 1(1-3) = 0 is singular, so use
        // rows [2 0 1; 1 3 2; 1 1 4]: det = 2(12-2) - 0 + 1(1-3) = 18.
        let a = [2.0, 1.0, 1.0, 0.0, 3.0, 1.0, 1.0, 2.0, 4.0];
        let d = Lu::new(&a, 3).unwrap().det();
        assert!((d - 18.0).abs() < 1e-13, "{d}");
        // First pivot forces a swap: rows [0 1; 1 0] scaled, det = -6.
        let b = [0.0, 2.0, 3.0, 0.0];
        let d = Lu::new(&b, 2).unwrap().det();
        assert!((d + 6.0).abs() < 1e-13, "{d}");
    }

    fn diag(d: &[f64]) -> Vec<f64> {
        let n = d.len();
        let mut a = vec![0.0; n * n];
        for (i, x) in d.iter().enumerate() {
            a[i * n + i] = *x;
        }
        a
    }

    #[test]
    fn det_out_of_range_keeps_its_sign() {
        // 60 pivots of 2^20 give 2^1200, and 60 of 2^-20 give 2^-1200. Both are outside
        // f64, so the determinant saturates at the largest finite or the smallest normal
        // magnitude and keeps its sign.
        let big = 2f64.powi(20);
        let mut d = vec![big; 60];
        assert_eq!(Lu::new(&diag(&d), 60).unwrap().det(), f64::MAX);
        d[7] = -big;
        assert_eq!(Lu::new(&diag(&d), 60).unwrap().det(), -f64::MAX);
        let mut d = vec![1.0 / big; 60];
        assert_eq!(Lu::new(&diag(&d), 60).unwrap().det(), f64::MIN_POSITIVE);
        d[0] = -1.0 / big;
        assert_eq!(Lu::new(&diag(&d), 60).unwrap().det(), -f64::MIN_POSITIVE);
    }

    #[test]
    fn min_pivot_is_the_smallest_pivot_magnitude() {
        let lu = Lu::new(&diag(&[1.0, 1.0, 1.0, 1.0]), 4).unwrap();
        assert_eq!(lu.min_pivot(), 1.0);
        let lu = Lu::new(&diag(&[2.0, 0.5, 3.0]), 3).unwrap();
        assert_eq!(lu.min_pivot(), 0.5);
        // A negative entry counts by its magnitude.
        let lu = Lu::new(&diag(&[2.0, -0.25, 3.0]), 3).unwrap();
        assert_eq!(lu.min_pivot(), 0.25);
        // No pivots, no smallest one.
        assert_eq!(Lu::new(&[], 0).unwrap().min_pivot(), f64::INFINITY);
        // The scaled diagonals keep their exact value where the determinant saturates.
        let big = Lu::new(&diag(&[1e200; 5]), 5).unwrap();
        assert_eq!(big.min_pivot(), 1e200);
        let small = Lu::new(&diag(&[1e-200; 5]), 5).unwrap();
        assert_eq!(small.min_pivot(), 1e-200);
        // A row swap does not change the magnitudes: [0 2; 3 0] has pivots 3 and 2.
        let lu = Lu::new(&[0.0, 2.0, 3.0, 0.0], 2).unwrap();
        assert_eq!(lu.min_pivot(), 2.0);
    }

    #[test]
    fn frexp_and_ldexp() {
        // faer forms the reciprocal of a pivot, which overflows for a subnormal pivot, so
        // Lu::new reports NotFinite there and the subnormal branch of frexp is tested here.
        let sub = f64::from_bits(1 << 44);
        assert!(sub > 0.0 && !sub.is_normal());
        assert_eq!(frexp(sub), (0.5, -1029));
        assert_eq!(frexp(-sub), (-0.5, -1029));
        assert_eq!(frexp(1.0), (0.5, 1));
        assert_eq!(frexp(-0.75), (-0.75, 0));
        assert_eq!(frexp(f64::MAX), (f64::MAX / 2f64.powi(1023) / 2.0, 1024));
        assert_eq!(ldexp_saturating(0.5, 1), 1.0);
        assert_eq!(ldexp_saturating(-0.75, 0), -0.75);
        let (m, e) = frexp(f64::MAX);
        assert_eq!(ldexp_saturating(m, i64::from(e)), f64::MAX);
        let (m, e) = frexp(f64::MIN_POSITIVE);
        assert_eq!(ldexp_saturating(m, i64::from(e)), f64::MIN_POSITIVE);
        assert_eq!(ldexp_saturating(0.5, 1025), f64::MAX);
        assert_eq!(ldexp_saturating(-0.5, -1022), -f64::MIN_POSITIVE);
        assert_eq!(
            Lu::new(&diag(&[sub, 2f64.powi(-1000)]), 2).err(),
            Some(LinalgError::NotFinite)
        );
    }

    #[test]
    fn det_partial_products_out_of_range() {
        // 60 pivots of 2^20 then 60 of 2^-20: a plain running product overflows to
        // infinity halfway, but the determinant is exactly 1.
        let big = 2f64.powi(20);
        let mut d = vec![big; 60];
        d.extend(std::iter::repeat_n(1.0 / big, 60));
        assert_eq!(Lu::new(&diag(&d), 120).unwrap().det(), 1.0);
        // The same in the other order underflows to 0 in a plain product.
        d.reverse();
        assert_eq!(Lu::new(&diag(&d), 120).unwrap().det(), 1.0);
    }

    #[test]
    fn det_in_range_matches_the_plain_product() {
        // 2^1000 and 2^-1000 fit in f64 and come out exactly.
        let big = 2f64.powi(20);
        let d = vec![big; 50];
        assert_eq!(Lu::new(&diag(&d), 50).unwrap().det(), 2f64.powi(1000));
        let d = vec![1.0 / big; 50];
        assert_eq!(Lu::new(&diag(&d), 50).unwrap().det(), 2f64.powi(-1000));
        // Rounded products give the same bits as a plain running product.
        let d = [1.1, 3.7, -0.3, 2.9, 1.0 / 3.0, 7.25];
        let plain = d.iter().product::<f64>();
        assert_eq!(
            Lu::new(&diag(&d), 6).unwrap().det().to_bits(),
            plain.to_bits()
        );
    }

    #[test]
    fn singular_and_shape_errors() {
        let rank1 = [1.0, 2.0, 3.0, 2.0, 4.0, 6.0, 3.0, 6.0, 9.0];
        assert_eq!(Lu::new(&rank1, 3).err(), Some(LinalgError::Singular));
        assert_eq!(Lu::new(&[0.0; 4], 2).err(), Some(LinalgError::Singular));
        assert_eq!(Lu::new(&[1.0; 3], 2).err(), Some(LinalgError::BadShape));
        assert_eq!(
            Lu::new(&[1.0, f64::NAN, 0.0, 1.0], 2).err(),
            Some(LinalgError::NotFinite)
        );
        let lu = Lu::new(&[1.0, 0.0, 0.0, 1.0], 2).unwrap();
        assert_eq!(lu.solve(&mut [1.0; 3]), Err(LinalgError::BadShape));
        assert_eq!(lu.solve_transpose(&mut [1.0]), Err(LinalgError::BadShape));
    }
}

#[cfg(test)]
mod border_row_tests {
    use super::testutil::Rng;
    use super::*;

    /// Everything a factorization holds or returns, as bits.
    #[derive(Debug, PartialEq)]
    struct Seen {
        lu: Vec<u64>,
        perm: Vec<usize>,
        det: u64,
        min_pivot: u64,
        solved: Vec<u64>,
        solved_transpose: Vec<u64>,
        scaled: bool,
        stride: isize,
    }

    fn seen(r: Result<Lu, LinalgError>) -> Result<Seen, LinalgError> {
        r.map(|f| {
            let n = f.n;
            let rhs: Vec<f64> = (0..n).map(|i| 1.0 - 0.3 * i as f64).collect();
            let mut x = rhs.clone();
            f.solve(&mut x).unwrap();
            let mut y = rhs;
            f.solve_transpose(&mut y).unwrap();
            let bits = |v: &[f64]| v.iter().map(|a| a.to_bits()).collect();
            Seen {
                lu: (0..n * n).map(|k| f.lu[(k % n, k / n)].to_bits()).collect(),
                perm: f.perm_fwd.to_vec(),
                det: f.det.to_bits(),
                min_pivot: f.min_pivot.to_bits(),
                solved: bits(&x),
                solved_transpose: bits(&y),
                scaled: f.scale.is_some(),
                stride: f.lu.col_stride(),
            }
        })
    }

    /// Both constructors on the matrix of `rows` and `last`.
    fn same(rows: &[f64], last: &[f64]) -> Result<Seen, LinalgError> {
        let n = last.len();
        let old = seen(Lu::from_fn(n, |i, j| {
            if i + 1 < n {
                rows[(n - 1) * j + i]
            } else {
                last[j]
            }
        }));
        let new = seen(Lu::from_border_row(n, rows, last));
        assert_eq!(new, old, "n = {n}, rows {rows:?}, last {last:?}");
        new
    }

    #[test]
    fn a_border_row_matrix_factors_as_from_fn_does() {
        let mut rng = Rng(7);
        for n in (1..=9).chain([16, 17, 64, 129, 200]) {
            let rows: Vec<f64> = (0..(n - 1) * n).map(|_| rng.unit()).collect();
            let last: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
            let good = same(&rows, &last).expect("a random matrix is regular");
            assert!(!good.scaled);
            // Not finite in the copied rows and in the last row, at the first and last place.
            for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
                for at in [0, n - 1] {
                    let mut l = last.clone();
                    l[at] = bad;
                    assert_eq!(same(&rows, &l), Err(LinalgError::NotFinite));
                }
                if n > 1 {
                    for at in [0, rows.len() - 1] {
                        let mut r = rows.clone();
                        r[at] = bad;
                        assert_eq!(same(&r, &last), Err(LinalgError::NotFinite));
                    }
                }
            }
            // A call after a failed one.
            assert_eq!(same(&rows, &last), Ok(good));
        }
    }

    #[test]
    fn a_border_row_matrix_keeps_ties_zeros_and_singular_cases() {
        // Equal pivot candidates, both zeros, size 1.
        assert!(same(&[1.0, -1.0], &[1.0, 1.0]).is_ok());
        assert!(same(&[0.0, -0.0, -0.0, 1.0, 1.0, 0.0], &[1.0, 1.0, -0.0]).is_ok());
        assert!(same(&[], &[-3.0]).is_ok());
        assert_eq!(same(&[], &[-0.0]), Err(LinalgError::Singular));
        // Two equal rows, and a zero matrix.
        assert_eq!(same(&[1.0, 2.0], &[1.0, 2.0]), Err(LinalgError::Singular));
        assert_eq!(same(&[0.0; 6], &[0.0; 3]), Err(LinalgError::Singular));
    }

    #[test]
    fn a_border_row_matrix_takes_the_scaled_retry() {
        // diag(1, 1e20, 1): the plain pivot test calls it singular, the scaled one does not.
        let s = same(&[1.0, 0.0, 0.0, 1e20, 0.0, 0.0], &[0.0, 0.0, 1.0]).expect("scaled");
        assert!(s.scaled);
    }

    #[test]
    fn a_border_row_matrix_of_a_wrong_shape_is_an_error() {
        for (n, rows, last) in [
            (0usize, 0usize, 0usize),
            (2, 1, 2),
            (2, 3, 2),
            (2, 2, 1),
            (2, 2, 3),
            (usize::MAX, 0, 0),
        ] {
            let r = Lu::from_border_row(n, &vec![0.0; rows], &vec![0.0; last]);
            assert_eq!(r.err(), Some(LinalgError::BadShape), "{n} {rows} {last}");
        }
    }
}

#[cfg(test)]
mod work_tests {
    use super::testutil::Rng;
    use super::*;

    /// One solve in the kept storage beside [`Lu::from_border_row`]. Where the plain
    /// factorization takes the matrix the bits are the same; else the storage refuses and
    /// leaves `sol` as it was. Returns whether it took the matrix.
    fn compare(work: &mut LuWork, rows: &[f64], last: &[f64], rhs: &[f64]) -> bool {
        let n = last.len();
        let bits = |v: &[f64]| v.iter().map(|a| a.to_bits()).collect::<Vec<u64>>();
        let mut sol = vec![-0.625; n];
        let got = work.solve_border_row(rows, last, rhs, &mut sol);
        match Lu::from_border_row(n, rows, last) {
            Ok(lu) if lu.scale.is_none() => {
                let mut want = rhs.to_vec();
                lu.solve(&mut want).unwrap();
                let det = got.expect("the plain factorization takes this matrix");
                assert_eq!(det.to_bits(), lu.det().to_bits(), "n = {n}");
                assert_eq!(bits(&sol), bits(&want), "n = {n}");
                true
            }
            _ => {
                assert_eq!(got, None, "n = {n}");
                assert_eq!(bits(&sol), bits(&vec![-0.625; n]));
                false
            }
        }
    }

    #[test]
    fn the_kept_storage_solves_to_the_same_bits() {
        let mut rng = Rng(11);
        for n in [1, 2, 3, 4, 9, 10, 17, 63, MAX_WORK] {
            let mut work = LuWork::new(n).expect("a small workspace");
            let m = n - 1;
            for round in 0..4 {
                let rows: Vec<f64> = (0..m * n).map(|_| rng.unit()).collect();
                let last: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
                let mut rhs: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
                if round == 1 {
                    // A right-hand side that is not finite, and both zeros, pass as in `solve`.
                    rhs[0] = f64::NAN;
                    rhs[m] = f64::INFINITY;
                } else if round == 2 {
                    rhs.iter_mut().for_each(|v| *v = -0.0);
                }
                assert!(compare(&mut work, &rows, &last, &rhs));
                // A refused matrix in between: not finite, then singular.
                let mut bad = last.clone();
                bad[m] = f64::NAN;
                assert!(!compare(&mut work, &rows, &bad, &rhs));
                assert!(compare(&mut work, &rows, &last, &rhs));
                assert!(!compare(&mut work, &rows, &vec![0.0; n], &rhs));
                if n > 1 {
                    let mut twice = rows.clone();
                    for j in 0..n {
                        twice[m * j] = last[j];
                    }
                    assert!(!compare(&mut work, &twice, &last, &rhs));
                }
                assert!(compare(&mut work, &rows, &last, &rhs));
            }
        }
    }

    #[test]
    fn the_kept_storage_refuses_what_needs_the_scaled_retry_or_overflows() {
        let mut work = LuWork::new(3).unwrap();
        // diag(1, 1e20, 1), which only the scaled retry takes.
        assert!(!compare(
            &mut work,
            &[1.0, 0.0, 0.0, 1e20, 0.0, 0.0],
            &[0.0, 0.0, 1.0],
            &[1.0, 2.0, 3.0],
        ));
        // Ties among the pivot candidates and a negative zero.
        assert!(compare(
            &mut work,
            &[0.0, 1.0, 1.0, 0.0, -0.0, -0.0],
            &[1.0, 1.0, 1.0],
            &[-0.0, 1.0, 2.0],
        ));
        // Elimination that overflows.
        let big = f64::MAX;
        let mut work = LuWork::new(2).unwrap();
        compare(&mut work, &[big, big], &[-big, big], &[1.0, 1.0]);
    }

    #[test]
    fn the_kept_storage_has_a_limit_and_checks_lengths() {
        assert!(LuWork::new(0).is_none());
        assert!(LuWork::new(MAX_WORK + 1).is_none());
        assert!(LuWork::new(usize::MAX).is_none());
        let mut work = LuWork::new(2).unwrap();
        let mut sol = [5.0, 5.0];
        for (rows, last, rhs) in [(1, 2, 2), (2, 1, 2), (2, 2, 3)] {
            let r = work.solve_border_row(
                &vec![1.0; rows],
                &vec![1.0; last],
                &vec![1.0; rhs],
                &mut sol,
            );
            assert_eq!(r, None);
        }
        assert_eq!(
            work.solve_border_row(&[1.0, 0.0], &[0.0, 1.0], &[1.0, 1.0], &mut sol[..1]),
            None
        );
        assert_eq!(sol, [5.0, 5.0]);
    }
}
