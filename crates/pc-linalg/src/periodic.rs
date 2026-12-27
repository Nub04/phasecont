//! The eigenvalues of a product of square matrices, taken from the factors.
//!
//! `M = F_{N-1} ... F_1 F_0` loses the eigenvalues that are small beside the largest one
//! once it is formed: its rounding is about eps times its largest entry. The periodic QR
//! algorithm works on the factors alone, by orthogonal similarities
//! `F_j <- Q_{j+1}^T F_j Q_j` (indices mod N), and reads each eigenvalue off the diagonal
//! blocks of the factors (Bojanczyk, Golub and Van Dooren 1992, as Ding and Cvitanovic,
//! "Periodic eigendecomposition and its application to Kuramoto-Sivashinsky system",
//! Section 4.1, describe it): `F_{N-1}` is brought to Hessenberg and the other factors to
//! triangular form, then Francis steps with two shifts run until the Hessenberg factor
//! splits into blocks of order 1 and 2. The shifts are the eigenvalues of the trailing 2 by
//! 2 block of the product, so the first column of a step is `(P^2 - tr P + det) e_1` with
//! the trace and determinant of that block.

use std::ops::Range;

use crate::dense::{LinalgError, check};
use crate::scale::times_pow2;

/// Francis steps without a split before the run is given up, 30 rounds of `EXCEPTIONAL_EVERY`.
/// A factor can leave convergence linear, so far more than the two or three of a plain matrix.
const STEPS: usize = 300;

/// Every such step takes other shifts, to end a cycle that equal moduli can hold the usual
/// ones in: `h_pp + s (7/8 +- i/2)` with `s = |h_{p,p-1}| + |h_{p-1,p-2}|`, from the last two
/// entries under the diagonal of the product. Any pair that breaks the cycle would do. This one
/// lies about as far from `h_pp` as `s`, the size of what still couples the block, and off both
/// axes through `h_pp`. They are still shifts of the product, so a split that is nearly reached
/// stays.
const EXCEPTIONAL_EVERY: usize = 10;

/// Where no row has split after twice `EXCEPTIONAL_EVERY` steps, an entry under the diagonal
/// counts as 0 up to n eps times the largest entry that the Hessenberg factor started with,
/// and that much again for every further `EXCEPTIONAL_EVERY` steps.
/// A multiplier that is there more than once leaves its block a multiple of the identity up
/// to rounding of that size, which no step splits, and the reduction of the factor has
/// rounded it by as much already.
const STALLED_AFTER: usize = 2 * EXCEPTIONAL_EVERY;

/// Balancing is applied where its scales differ by this many powers of 2 or more.
const UNBALANCED: i32 = 8;

/// Sweeps over the indices at most. Algorithm 2 ends by itself, mostly after a few hundred
/// sweeps. Long chains of states graded very steeply need more: about 40,000 for 400 states
/// graded by 1e300 a step, and past this limit from about 800 states graded by 1e250 a step.
/// Near the small end of the range of `f64`, where an entry and its sums are rounded, its
/// steps can repeat for ever. No matrix is scaled at the limit.
const SWEEPS: usize = 100_000;

/// Scales every factor of `a` by one diagonal D of powers of 2, to `D^-1 F D`, so that the
/// states come to units in which the rows and columns of the factors have like sizes. The
/// orthogonal steps keep a factor to eps of its norm, so a state in small units would take
/// the digits of the others. D balances the matrix of the largest modulus of each entry over
/// the factors, and is applied only where its exponents, 0 counted among them, lie
/// [`UNBALANCED`] or more apart and no entry leaves the range. The product has the same
/// eigenvalues.
fn balance(a: &mut [f64], n: usize) {
    if n == 0 {
        return;
    }
    let mut largest = vec![0.0_f64; n * n];
    for factor in a.chunks_exact(n * n) {
        for (m, v) in largest.iter_mut().zip(factor) {
            *m = m.max(v.abs());
        }
    }
    let d = scale_exponents(&mut largest.clone(), n);
    let low = d.iter().copied().fold(0, i32::min);
    let high = d.iter().copied().fold(0, i32::max);
    if high - low < UNBALANCED {
        return;
    }
    // An entry that a step takes to 0 is out of the later sums, so the scales can take the
    // entry itself past the largest number.
    apply_scales(&mut largest, n, &d);
    if largest.iter().all(|v| v.is_finite()) {
        apply_scales(a, n, &d);
    }
}

/// The exponents of the diagonal D that Algorithm 2 of James, Langou and Lowery ("On matrix
/// balancing and eigenvector computation", arXiv:1401.5766, after Parlett and Reinsch 1969)
/// gives with p = 1 and radix 2 for the n by n column-major matrix `m` of moduli. `m` is
/// overwritten on the way; no sum reads its diagonal. All 0 where the sweeps do not end.
fn scale_exponents(m: &mut [f64], n: usize) -> Vec<i32> {
    let mut d = vec![0; n];
    for _ in 0..SWEEPS {
        let mut converged = true;
        for (i, di) in d.iter_mut().enumerate() {
            let Some(k) = step_exponent(m, n, i) else {
                continue;
            };
            // Line 14: column i times 2^k, row i divided by it.
            for j in (0..n).filter(|&j| j != i) {
                m[i * n + j] = times_pow2(m[i * n + j], k);
                m[j * n + i] = times_pow2(m[j * n + i], -k);
            }
            *di += k;
            converged = false;
        }
        if converged {
            return d;
        }
    }
    vec![0; n]
}

/// Lines 6 to 12 of Algorithm 2 for index i: the k of the factor f = 2^k of column i where
/// that step is to be taken.
fn step_exponent(m: &[f64], n: usize, i: usize) -> Option<i32> {
    let (mut c, mut r) = (0.0, 0.0);
    for j in (0..n).filter(|&j| j != i) {
        c += m[i * n + j];
        r += m[j * n + i];
    }
    let sum = c + r;
    // A zero column or row has no factor that balances it (the paper treats such a matrix
    // apart), and sums that are no finite number have none either.
    if !(c > 0.0 && r > 0.0 && sum.is_finite()) {
        return None;
    }
    // The paper states where its two loops end: 1/2 r/c <= f^2 < 2 r/c, which is c 4^k in
    // [r/2, 2 r). `scaled` is c 4^k.
    let (mut scaled, mut k) = (c, 0);
    if scaled < 0.5 * r {
        while scaled < 0.5 * r {
            (scaled, k) = (scaled * 4.0, k + 1);
        }
    } else {
        while scaled >= 2.0 * r {
            (scaled, k) = (scaled * 0.25, k - 1);
        }
    }
    // Line 12: c f + r / f, here (c f^2 + r) / f, must be below 95 percent of c + r. Where
    // c f^2 + r is past the largest number there is no step. For k = 0 the two sides are
    // sum and 0.95 sum.
    (times_pow2(scaled + r, -k) < 0.95 * sum).then_some(k)
}

/// `D^-1 F D` for every factor F of `a`, with D = diag(2^d). Each entry is scaled once, so
/// that it loses digits only where the result itself leaves the range.
fn apply_scales(a: &mut [f64], n: usize, d: &[i32]) {
    for factor in a.chunks_exact_mut(n * n) {
        for (column, &dc) in factor.chunks_exact_mut(n).zip(d) {
            for (v, &dr) in column.iter_mut().zip(d) {
                *v = times_pow2(*v, dc - dr);
            }
        }
    }
}

/// `a`, n by n, column-major, in the units that belong to it: `D^-1 a D` with a diagonal D of
/// powers of 2 that balances it (Algorithm 2 of James, Langou and Lowery, arXiv:1401.5766),
/// or `a` as it is where those powers differ by less than 2^8. The eigenvalues are the same,
/// and an eigen solver keeps the small ones better when no state is in units far from those
/// of the others.
pub fn balanced(a: &[f64], n: usize) -> Vec<f64> {
    let mut out = a.to_vec();
    if n > 0 && out.len() == n * n {
        balance(&mut out, n);
    }
    out
}

/// The eigenvalues of `F_{N-1} ... F_0` as (re, im), sorted by re descending and then im
/// descending, complex pairs as exact conjugates. `factors` holds the n by n column-major
/// matrices F_0, F_1, ... one after another. `NotFinite` when a factor or an eigenvalue is
/// no finite number, `NoConvergence` when the steps do not end.
pub fn product_eigenvalues(factors: &[f64], n: usize) -> Result<Vec<(f64, f64)>, LinalgError> {
    if n == 0 {
        check(factors, 0, 0)?;
        return Ok(Vec::new());
    }
    let count = factors.len() / (n * n);
    if count == 0 || factors.len() != count * n * n {
        return Err(LinalgError::BadShape);
    }
    check(factors, factors.len(), 1)?;
    let mut a = Vec::new();
    a.try_reserve_exact(factors.len())
        .map_err(|_| LinalgError::OutOfMemory)?;
    a.extend_from_slice(factors);
    balance(&mut a, n);
    let mut p = Periodic {
        a,
        n,
        count,
        v: vec![0.0; n],
        w: vec![0.0; n],
    };
    p.hessenberg();
    let mut out = p.iterate()?;
    if out.iter().any(|e| !e.0.is_finite() || !e.1.is_finite()) {
        return Err(LinalgError::NotFinite);
    }
    out.sort_by(|p, q| q.0.total_cmp(&p.0).then(q.1.total_cmp(&p.1)));
    Ok(out)
}

/// Divides `x` by the power of two of its largest entry and adds that power to `e`.
fn normalize(x: &mut [f64], e: &mut i64) {
    let top = x.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
    if top > 0.0 && top.is_finite() {
        let k = ((top.to_bits() >> 52) & 0x7ff) as i32 - 1023;
        x.iter_mut().for_each(|v| *v = times_pow2(*v, -k));
        *e += i64::from(k);
    }
}

/// `m * 2^e`, where e may be far past the range of one `f64`.
fn value(m: f64, e: i64) -> f64 {
    times_pow2(m, e.clamp(-2100, 2100) as i32)
}

/// Makes x the vector v of the reflector I - beta v v^T that takes the old x to a multiple
/// of e_1, and returns beta: 0, the identity, for x = 0.
fn reflector(x: &mut [f64]) -> f64 {
    let top = x.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
    if top == 0.0 {
        return 0.0;
    }
    x.iter_mut().for_each(|v| *v /= top);
    let norm = x.iter().map(|v| v * v).sum::<f64>().sqrt();
    let head = x[0].abs();
    x[0] += norm.copysign(x[0]);
    1.0 / (norm * (norm + head))
}

/// The product of the factors, in the middle of its reduction.
struct Periodic {
    a: Vec<f64>,
    n: usize,
    count: usize,
    v: Vec<f64>,
    w: Vec<f64>,
}

impl Periodic {
    fn at(&self, j: usize, row: usize, col: usize) -> f64 {
        self.a[(j * self.n + col) * self.n + row]
    }

    /// The reflector of the `len` values in `v` on the rows from `p` of factor j, over the
    /// columns `cols`.
    fn rows(&mut self, j: usize, p: usize, len: usize, beta: f64, cols: Range<usize>) {
        let n = self.n;
        let f = &mut self.a[j * n * n..][..n * n];
        let v = &self.v[..len];
        for col in f[cols.start * n..cols.end * n].chunks_exact_mut(n) {
            let part = &mut col[p..p + len];
            let s = beta * part.iter().zip(v).map(|(a, b)| a * b).sum::<f64>();
            part.iter_mut().zip(v).for_each(|(a, b)| *a -= s * b);
        }
    }

    /// The same reflector on the columns from `p` of factor j, over the rows `rows`.
    fn cols(&mut self, j: usize, p: usize, len: usize, beta: f64, rows: Range<usize>) {
        let n = self.n;
        let f = &mut self.a[j * n * n..][..n * n];
        let (v, w) = (&self.v[..len], &mut self.w[rows.clone()]);
        w.fill(0.0);
        for (col, &vk) in f[p * n..].chunks_exact(n).zip(v) {
            w.iter_mut()
                .zip(&col[rows.clone()])
                .for_each(|(s, a)| *s += vk * a);
        }
        for (col, &vk) in f[p * n..].chunks_exact_mut(n).zip(v) {
            let vk = beta * vk;
            col[rows.clone()]
                .iter_mut()
                .zip(w.iter())
                .for_each(|(a, s)| *a -= vk * s);
        }
    }

    /// Zeroes column c of factor j below row p, rows p to p + len - 1: the reflector goes
    /// on factor j from the left and on the next factor of the cycle from the right, which
    /// leaves the eigenvalues of the product. `block` is the part that is worked on.
    fn annihilate(&mut self, j: usize, c: usize, p: usize, len: usize, block: Range<usize>) {
        let n = self.n;
        let below = (j * n + c) * n + p;
        self.v[..len].copy_from_slice(&self.a[below..below + len]);
        let beta = reflector(&mut self.v[..len]);
        if beta == 0.0 {
            return;
        }
        self.rows(j, p, len, beta, c..block.end);
        self.a[below + 1..below + len].fill(0.0);
        self.cols((j + 1) % self.count, p, len, beta, block);
    }

    /// The last factor to Hessenberg form and the others to triangular form.
    fn hessenberg(&mut self) {
        let (n, last) = (self.n, self.count - 1);
        for k in 0..n.saturating_sub(1) {
            for j in 0..last {
                self.annihilate(j, k, k, n - k, 0..n);
            }
            if k + 2 < n {
                self.annihilate(last, k, k + 1, n - k - 1, 0..n);
            }
        }
    }

    /// The product of the diagonal blocks of order `s` from row p of the triangular
    /// factors, as a 3 by 3 column-major matrix times 2^e.
    fn triangle(&self, p: usize, s: usize) -> ([f64; 9], i64) {
        let mut acc = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        let mut e = 0;
        for j in 0..self.count - 1 {
            let mut next = [0.0; 9];
            for c in 0..s {
                for r in 0..=c {
                    next[r + 3 * c] = (r..=c)
                        .map(|k| self.at(j, p + r, p + k) * acc[k + 3 * c])
                        .sum();
                }
            }
            acc = next;
            normalize(&mut acc, &mut e);
        }
        (acc, e)
    }

    /// The first column of the step on the rows `lo..hi`, hi - lo >= 3: three values, with
    /// the exceptional shifts of `EXCEPTIONAL_EVERY` when `exceptional`.
    fn shifted_column(&self, lo: usize, hi: usize, exceptional: bool) -> [f64; 3] {
        let last = self.count - 1;
        let h = |r: usize, c: usize| self.at(last, r, c);
        // The top left of the product, and its trailing 2 by 2 block.
        let (t, lead) = self.triangle(lo, 2);
        let p00 = h(lo, lo) * t[0];
        let p10 = h(lo + 1, lo) * t[0];
        let p01 = h(lo, lo) * t[3] + h(lo, lo + 1) * t[4];
        let p11 = h(lo + 1, lo) * t[3] + h(lo + 1, lo + 1) * t[4];
        let p21 = h(lo + 2, lo + 1) * t[4];
        let (u, trail) = self.triangle(hi - 3, 3);
        let p =
            |r: usize, c: usize| -> f64 { (0..=c).map(|k| h(r, hi - 3 + k) * u[k + 3 * c]).sum() };
        let (a, b, c, d) = (p(hi - 2, 1), p(hi - 2, 2), p(hi - 1, 1), p(hi - 1, 2));
        let top = lead.max(trail);
        let (s, w) = (value(1.0, lead - top), value(1.0, trail - top));
        let (tr, det) = if exceptional {
            // c and p(hi - 2, 0) are the entries under the diagonal, a and d on it.
            let size = c.abs() + p(hi - 2, 0).abs();
            let at = (d + 0.875 * size) * w;
            (2.0 * at, at * at + 0.25 * (size * w) * (size * w))
        } else {
            ((a + d) * w, (a * d - b * c) * w * w)
        };
        let (p00, p10, p01, p11, p21) = (p00 * s, p10 * s, p01 * s, p11 * s, p21 * s);
        [
            p00 * p00 + p01 * p10 - tr * p00 + det,
            p10 * (p00 + p11 - tr),
            p10 * p21,
        ]
    }

    /// The first column of a step with both shifts 0, up to the factor t00: `H T H e_1`.
    /// The product's own `P^2 e_1` is t00 times it, so it stands where t00 is as good as 0.
    fn unshifted_column(&self, lo: usize) -> [f64; 3] {
        let last = self.count - 1;
        let h = |r: usize, c: usize| self.at(last, lo + r, lo + c);
        let (t, _) = self.triangle(lo, 2);
        let (y0, y1) = (t[0] * h(0, 0) + t[3] * h(1, 0), t[4] * h(1, 0));
        [
            h(0, 0) * y0 + h(0, 1) * y1,
            h(1, 0) * y0 + h(1, 1) * y1,
            h(2, 1) * y1,
        ]
    }

    /// One Francis step on the rows `lo..hi`, hi - lo >= 3.
    fn step(&mut self, lo: usize, hi: usize, exceptional: bool) {
        let last = self.count - 1;
        let mut x = self.shifted_column(lo, hi, exceptional);
        // A column along e_1 makes the step the identity: the row of an eigenvalue near 0
        // stands at the top of the block then, and zero shifts take it down.
        if x[1].abs().max(x[2].abs()) <= f64::EPSILON * x[0].abs() {
            x = self.unshifted_column(lo);
        }
        if x.iter().any(|v| !v.is_finite()) || x == [0.0; 3] {
            x = [1.0, 0.5, 0.25];
        }
        self.v[..3].copy_from_slice(&x);
        let beta = reflector(&mut self.v[..3]);
        self.rows(last, lo, 3, beta, lo..hi);
        self.cols(0, lo, 3, beta, lo..hi);
        self.restore(lo, 3, lo..hi);
        // The bulge of the last factor goes down and out of the block.
        for p in lo + 1..hi - 1 {
            let len = 3.min(hi - p);
            self.annihilate(last, p - 1, p, len, lo..hi);
            self.restore(p, len, lo..hi);
        }
    }

    /// Makes the other factors triangular again in their block of order `len` from row p.
    fn restore(&mut self, p: usize, len: usize, block: Range<usize>) {
        for j in 0..self.count - 1 {
            for c in 0..len - 1 {
                self.annihilate(j, p + c, p + c, len - c, block.clone());
            }
        }
    }

    /// The eigenvalues of the block of order 1 or 2 from row p.
    fn block(&self, p: usize, s: usize, out: &mut Vec<(f64, f64)>) {
        if s == 1 {
            let (mut m, mut e) = ([1.0], 0);
            for j in 0..self.count {
                m[0] *= self.at(j, p, p);
                normalize(&mut m, &mut e);
            }
            out.push((value(m[0], e), 0.0));
            return;
        }
        // The product of the 2 by 2 blocks, and its determinant from theirs: the smaller
        // eigenvalue of a real pair comes from the determinant, without cancellation.
        let (mut acc, mut e) = ([1.0, 0.0, 0.0, 1.0], 0);
        let (mut det, mut de) = ([1.0], 0);
        for j in 0..self.count {
            let (r, c) = (p, p + 1);
            let mut f = [
                self.at(j, r, r),
                self.at(j, c, r),
                self.at(j, r, c),
                self.at(j, c, c),
            ];
            let mut ef = 0;
            normalize(&mut f, &mut ef);
            acc = [
                f[0] * acc[0] + f[2] * acc[1],
                f[1] * acc[0] + f[3] * acc[1],
                f[0] * acc[2] + f[2] * acc[3],
                f[1] * acc[2] + f[3] * acc[3],
            ];
            e += ef;
            normalize(&mut acc, &mut e);
            det[0] *= f[0] * f[3] - f[2] * f[1];
            de += 2 * ef;
            normalize(&mut det, &mut de);
        }
        let mean = 0.5 * (acc[0] + acc[3]);
        let half = 0.5 * (acc[0] - acc[3]);
        let square = half * half + acc[2] * acc[1];
        if square >= 0.0 {
            let big = mean + square.sqrt().copysign(mean);
            if big == 0.0 {
                out.extend([(0.0, 0.0); 2]);
            } else {
                out.push((value(big, e), 0.0));
                // big is the root that is larger in modulus. Where det / big comes out
                // larger still, big is the rounding of two roots that are 0 to it, and the
                // quotient of two roundings can be anything. The other root of the block
                // itself then comes from its trace, which is as small as big.
                let small = if value(det[0] / big, de - 2 * e).abs() > 2.0 * big.abs() {
                    value(2.0 * mean - big, e)
                } else {
                    value(det[0] / big, de - e)
                };
                out.push((small, 0.0));
            }
        } else {
            let (re, im) = (value(mean, e), value((-square).sqrt(), e));
            out.extend([(re, im), (re, -im)]);
        }
    }

    /// Steps until the Hessenberg factor has split, and the eigenvalues of its blocks.
    fn iterate(&mut self) -> Result<Vec<(f64, f64)>, LinalgError> {
        let (n, last) = (self.n, self.count - 1);
        let h = &self.a[last * n * n..];
        let size = h.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
        let mut out = Vec::with_capacity(n);
        let (mut hi, mut steps) = (n, 0);
        while hi > 0 {
            let stalled = if steps >= STALLED_AFTER {
                (n * (steps / EXCEPTIONAL_EVERY - 1)) as f64 * f64::EPSILON * size
            } else {
                0.0
            };
            let mut lo = hi - 1;
            while lo > 0 {
                // Wilkinson's test of an entry under the diagonal against the two diagonal
                // entries beside it, as Ahues and Tisseur state it ("A new deflation criterion
                // for the QR algorithm", LAPACK Working Note 122, 1997, (1.2), with eps = 2^-52
                // where they write u). Where both are 0 the largest entry that the factor
                // started with stands for them, as the norm does in their (1.1).
                let beside = self.at(last, lo - 1, lo - 1).abs() + self.at(last, lo, lo).abs();
                let beside = if beside > 0.0 { beside } else { size };
                if self.at(last, lo, lo - 1).abs() <= (f64::EPSILON * beside).max(stalled) {
                    self.a[(last * n + lo - 1) * n + lo] = 0.0;
                    break;
                }
                lo -= 1;
            }
            if hi - lo <= 2 {
                self.block(lo, hi - lo, &mut out);
                (hi, steps) = (lo, 0);
                continue;
            }
            steps += 1;
            if steps > STEPS {
                return Err(LinalgError::NoConvergence);
            }
            self.step(lo, hi, steps % EXCEPTIONAL_EVERY == 0);
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dense::Lu;
    use crate::dense::testutil::Rng;
    use crate::eig::eigenvalues;

    const HALVINGS: u32 = 5;
    const NINT: usize = 1 << HALVINGS;

    /// One multiplier of the product a test builds: a real one, the pair `r exp(+-i t)`,
    /// or the double multiplier 1 with a Jordan block.
    #[derive(Clone, Copy, Debug)]
    enum Mu {
        Real(f64),
        Pair(f64, f64),
        DoubleOne,
    }

    fn values(mus: &[Mu]) -> Vec<(f64, f64)> {
        let mut out = Vec::new();
        for &mu in mus {
            match mu {
                Mu::Real(v) => out.push((v, 0.0)),
                Mu::Pair(r, t) => {
                    out.extend([(r * t.cos(), r * t.sin()), (r * t.cos(), -r * t.sin())])
                }
                Mu::DoubleOne => out.extend([(1.0, 0.0), (1.0, 0.0)]),
            }
        }
        out
    }

    /// The block diagonal factor j of NINT whose product has the multipliers `mus`.
    fn diagonal(mus: &[Mu], n: usize, j: usize) -> Vec<f64> {
        let part = |v: f64| (0..HALVINGS).fold(v.abs(), |r, _| r.sqrt());
        let mut d = vec![0.0; n * n];
        let mut at = 0;
        for &mu in mus {
            match mu {
                Mu::Real(v) => {
                    d[at + n * at] = if j == 0 && v < 0.0 { -part(v) } else { part(v) };
                    at += 1;
                }
                Mu::Pair(r, t) => {
                    let (c, s) = ((t / NINT as f64).cos(), (t / NINT as f64).sin());
                    let r = part(r);
                    d[at + n * at] = r * c;
                    d[at + 1 + n * at] = r * s;
                    d[at + n * (at + 1)] = -r * s;
                    d[at + 1 + n * (at + 1)] = r * c;
                    at += 2;
                }
                Mu::DoubleOne => {
                    d[at + n * at] = 1.0;
                    d[at + 1 + n * (at + 1)] = 1.0;
                    if j == 0 {
                        d[at + n * (at + 1)] = 1.0;
                    }
                    at += 2;
                }
            }
        }
        d
    }

    fn mul(a: &[f64], b: &[f64], n: usize) -> Vec<f64> {
        let mut c = vec![0.0; n * n];
        for j in 0..n {
            for k in 0..n {
                for i in 0..n {
                    c[i + n * j] += a[i + n * k] * b[k + n * j];
                }
            }
        }
        c
    }

    /// The factors F_j = S_{j+1} D_j S_j^-1, indices mod NINT. `spread` is how far S is
    /// from orthogonal: 0 gives orthogonal matrices.
    fn factors(mus: &[Mu], spread: f64, seed: u64) -> (Vec<f64>, usize) {
        let n = values(mus).len();
        let mut rng = Rng(seed);
        let bases: Vec<Vec<f64>> = (0..NINT)
            .map(|_| {
                let mut q: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
                for c in 0..n {
                    for _ in 0..2 {
                        for p in 0..c {
                            let dot: f64 = (0..n).map(|i| q[i + n * p] * q[i + n * c]).sum();
                            for i in 0..n {
                                q[i + n * c] -= dot * q[i + n * p];
                            }
                        }
                        let norm = (0..n).map(|i| q[i + n * c].powi(2)).sum::<f64>().sqrt();
                        (0..n).for_each(|i| q[i + n * c] /= norm);
                    }
                }
                let shear: Vec<f64> = (0..n * n)
                    .map(|e| {
                        let (i, j) = (e % n, e / n);
                        if i == j {
                            1.0
                        } else if i < j {
                            spread * rng.unit()
                        } else {
                            0.0
                        }
                    })
                    .collect();
                mul(&q, &shear, n)
            })
            .collect();
        let mut out = Vec::new();
        for j in 0..NINT {
            let left = mul(&bases[(j + 1) % NINT], &diagonal(mus, n, j), n);
            let lu = Lu::new(&bases[j], n).unwrap();
            // F S_j = left, row by row: S_j^T f = row of left.
            let mut f = vec![0.0; n * n];
            for i in 0..n {
                let mut row: Vec<f64> = (0..n).map(|k| left[i + n * k]).collect();
                lu.solve_transpose(&mut row).unwrap();
                (0..n).for_each(|k| f[i + n * k] = row[k]);
            }
            out.extend(f);
        }
        (out, n)
    }

    /// Every multiplier is found, to `tol` of its own size.
    fn finds(mus: &[Mu], spread: f64, tol: f64) {
        for seed in [1, 2, 3] {
            let (f, n) = factors(mus, spread, seed);
            let got = product_eigenvalues(&f, n).unwrap();
            let mut left = got.clone();
            for want in values(mus) {
                let size = want.0.hypot(want.1);
                let dist = |g: &(f64, f64)| (g.0 - want.0).hypot(g.1 - want.1) / size;
                let k = (0..left.len())
                    .min_by(|&a, &b| dist(&left[a]).total_cmp(&dist(&left[b])))
                    .unwrap();
                assert!(
                    dist(&left[k]) <= tol,
                    "{mus:?} spread {spread} seed {seed}: {want:?} is missing in {got:?}"
                );
                left.remove(k);
            }
        }
    }

    #[test]
    fn a_large_multiplier_leaves_the_others_right() {
        use Mu::*;
        let b = [
            Real(4.4e13),
            Real(1.0),
            Real(0.94),
            Real(-0.11),
            Real(-0.39),
        ];
        let c = [
            Real(3e81),
            Real(1.0),
            Real(0.2846),
            Real(-0.051),
            Real(-0.847),
        ];
        for spread in [0.0, 1.0] {
            finds(&b, spread, 1e-9);
            finds(&c, spread, 1e-9);
        }
    }

    #[test]
    fn multipliers_of_any_size_side_by_side() {
        use Mu::*;
        finds(&[Real(1e40), Real(1e20), Real(1.0), Real(-0.5)], 0.0, 1e-9);
        // A factor holds its smallest direction to eps of its largest: here 1e4 per factor.
        finds(&[Real(1e60), Real(1.0), Real(1e-60)], 0.0, 1e-9);
        finds(&[Real(1e300), Real(1e290), Real(1e280)], 0.0, 1e-9);
        finds(
            &[Pair(1e20, 1.0), Pair(1.0, 2.0), Real(1.0), Pair(1e-10, 0.5)],
            0.0,
            1e-9,
        );
        finds(
            &[Pair(1e30, 3.0), Real(-1e12), Real(1.0), Real(-1.0)],
            0.5,
            1e-8,
        );
    }

    #[test]
    fn multipliers_on_the_unit_circle_beside_a_large_one() {
        use Mu::*;
        // The double 1 of a fold of cycles with a Jordan block is good to about the square
        // root of the rounding.
        finds(&[Real(4.4e13), DoubleOne, Real(-1.0), Real(0.5)], 0.0, 1e-6);
        finds(
            &[Real(4.4e13), Real(1.0), Real(-1.0), Pair(1.0, 0.7)],
            0.0,
            1e-9,
        );
        finds(
            &[Real(1.0), Real(1.0), Real(-1.0), Real(-1.0), Real(1e15)],
            0.0,
            1e-9,
        );
        finds(&[Pair(1.0, 0.7), Pair(1.0, 0.7), Real(1.0)], 0.0, 1e-9);
    }

    /// A multiplier that is there three times beside larger ones: its block is a multiple
    /// of the identity up to rounding, which no step splits.
    #[test]
    fn a_state_in_small_units_keeps_its_multipliers() {
        // 30 factors D H diag(1.1, 1, 0.5) H D^-1 with H a reflector and D the units of
        // the states, so that the entries of one factor lie 18 orders of magnitude apart.
        let v = [1.0_f64, 2.0, -1.5];
        let vv: f64 = v.iter().map(|x| x * x).sum();
        let h = |i: usize, j: usize| f64::from(u8::from(i == j)) - 2.0 * v[i] * v[j] / vv;
        let units = [1e-9, 1.0, 1e3];
        let mut f = Vec::new();
        for j in 0..3 {
            for i in 0..3 {
                let s: f64 = [1.1, 1.0, 0.5]
                    .iter()
                    .enumerate()
                    .map(|(k, l)| h(i, k) * l * h(k, j))
                    .sum();
                f.push(units[i] * s / units[j]);
            }
        }
        let factors = f.repeat(30);
        let found = product_eigenvalues(&factors, 3).unwrap();
        for (e, want) in found.iter().zip([1.1_f64.powi(30), 1.0, 0.5_f64.powi(30)]) {
            assert!((e.0 / want - 1.0).abs() < 1e-9 && e.1 == 0.0, "{found:?}");
        }
    }

    #[test]
    fn equal_multipliers_end() {
        use Mu::*;
        let small = Real(5e-28);
        for spread in [0.0, 0.5, 1.0] {
            finds(
                &[Real(4e163), Real(1.0), Real(0.99), small, small, small],
                spread,
                1e-9,
            );
            finds(
                &[small, small, small, small, Real(1e13), Real(1.0)],
                spread,
                1e-9,
            );
            finds(
                &[Real(-1.0), Real(-1.0), Real(-1.0), Real(1e20), Real(1.0)],
                spread,
                1e-9,
            );
        }
    }

    /// The row with the multiplier 0 stands at the top: the product has no coupling below it,
    /// so a shifted step starts with e_1 and does nothing, however often.
    #[test]
    fn a_multiplier_of_nearly_zero_at_the_top_ends() {
        // 40 factors diag(1e-8, 1, 1, 1), then an upper Hessenberg one. The product is
        // [[h11 t, H12], [H21 t, H22]] with t = 1e-320: 0 and the eigenvalues of H22.
        let h = [
            [1.12, 0.66, -3.93, 0.3],
            [-0.43, -0.26, 0.76, 0.2],
            [0.0, -0.5, -1.99, 0.1],
            [0.0, 0.0, 0.7, 0.5],
        ];
        let mut f = Vec::new();
        for _ in 0..40 {
            f.extend((0..16).map(|e| match (e % 4, e / 4) {
                (0, 0) => 1e-8,
                (r, c) if r == c => 1.0,
                _ => 0.0,
            }));
        }
        f.extend((0..16).map(|e| h[e % 4][e / 4]));
        let low: Vec<f64> = (0..9).map(|e| h[1 + e % 3][1 + e / 3]).collect();
        let got = product_eigenvalues(&f, 4).unwrap();
        for want in eigenvalues(&low, 3)
            .unwrap()
            .into_iter()
            .chain([(0.0, 0.0)])
        {
            let near = got
                .iter()
                .map(|g| (g.0 - want.0).hypot(g.1 - want.1))
                .fold(f64::INFINITY, f64::min);
            assert!(near <= 1e-12, "{want:?} in {got:?}");
        }
    }

    /// A block of order 2 whose two multipliers are 0 to the rounding of the block has a
    /// larger root that is that rounding, and the determinant divided by it can be anything.
    #[test]
    fn a_double_multiplier_of_zero_stays_at_zero() {
        // One factor with lambda^2 (lambda^2 + lambda - 1).
        let one = [
            0., 0., 0., 1., 1., 0., -1., 0., 0., 0., 0., 1., 1., 1., 0., -1.,
        ];
        // Three factors whose product has the multipliers 1, 0 and 0.
        let three = [
            -1., -1., -1., 1., 0., 1., 0., -1., -1., 0., 1., -1., 1., 0., 1., 0., 0., 0., -1., -1.,
            0., 0., 0., 1., -1., 0., 0.,
        ];
        let half = 0.5 * 5.0_f64.sqrt();
        let cases: [(&[f64], usize, &[f64]); 2] = [
            (&one, 4, &[half - 0.5, 0.0, 0.0, -half - 0.5]),
            (&three, 3, &[1.0, 0.0, 0.0]),
        ];
        for (f, n, want) in cases {
            let got = product_eigenvalues(f, n).unwrap();
            for (g, w) in got.iter().zip(want) {
                assert!((g.0 - w).hypot(g.1) < 1e-6, "{got:?}");
            }
        }
    }

    #[test]
    fn it_agrees_with_the_product_where_that_is_well_conditioned() {
        let mut rng = Rng(5);
        for n in 1..=8 {
            for count in [1, 2, 3, 7] {
                let f: Vec<f64> = (0..count * n * n).map(|_| rng.unit()).collect();
                let mut prod = f[..n * n].to_vec();
                for a in f.chunks_exact(n * n).skip(1) {
                    prod = mul(a, &prod, n);
                }
                let want = eigenvalues(&prod, n).unwrap();
                let got = product_eigenvalues(&f, n).unwrap();
                let scale = want.iter().map(|e| e.0.hypot(e.1)).fold(1.0_f64, f64::max);
                for w in &want {
                    let d = got
                        .iter()
                        .map(|g| (g.0 - w.0).hypot(g.1 - w.1))
                        .fold(f64::INFINITY, f64::min);
                    assert!(d <= 1e-8 * scale, "n={n} count={count}: {w:?} in {got:?}");
                }
                for e in got.iter().filter(|e| e.1 > 0.0) {
                    assert!(got.contains(&(e.0, -e.1)), "{got:?}");
                }
            }
        }
    }

    #[test]
    fn shapes_and_values_that_are_no_numbers() {
        assert_eq!(product_eigenvalues(&[], 0), Ok(Vec::new()));
        assert_eq!(product_eigenvalues(&[], 2), Err(LinalgError::BadShape));
        assert_eq!(
            product_eigenvalues(&[1.0; 6], 2),
            Err(LinalgError::BadShape)
        );
        assert_eq!(
            product_eigenvalues(&[f64::NAN], 1),
            Err(LinalgError::NotFinite)
        );
        // A product past the largest number is an error, not an infinite multiplier.
        assert_eq!(
            product_eigenvalues(&[1e200, 1e200], 1),
            Err(LinalgError::NotFinite)
        );
        assert_eq!(
            product_eigenvalues(&[1e-200, 1e-200], 1),
            Ok(vec![(0.0, 0.0)])
        );
        assert_eq!(product_eigenvalues(&[0.0; 9], 3), Ok(vec![(0.0, 0.0); 3]));
    }

    /// The column sum and the row sum of index i without the diagonal.
    fn sums(a: &[f64], n: usize, i: usize) -> (f64, f64) {
        let off = (0..n).filter(|&j| j != i);
        let column = off.clone().map(|j| a[i * n + j].abs()).sum();
        (column, off.map(|j| a[j * n + i].abs()).sum())
    }

    #[test]
    fn balancing_leaves_no_step_that_lowers_a_sum_by_5_percent() {
        let mut rng = Rng(11);
        let mut applied = 0;
        for case in 0..3000 {
            let n = 2 + case % 7;
            // Sizes from 2^-60 to 2^60, a third of the entries 0 in every other matrix.
            let a: Vec<f64> = (0..n * n)
                .map(|_| {
                    let e = (rng.next_u64() % 121) as i32 - 60;
                    let zero = case % 2 == 1 && rng.next_u64().is_multiple_of(3);
                    if zero { 0.0 } else { times_pow2(rng.unit(), e) }
                })
                .collect();
            let mut moduli: Vec<f64> = a.iter().map(|v| v.abs()).collect();
            let d = scale_exponents(&mut moduli, n);
            // D^-1 a D.
            let b: Vec<f64> = (0..n * n)
                .map(|e| times_pow2(a[e], d[e / n] - d[e % n]))
                .collect();
            for i in 0..n {
                let (c, r) = sums(&b, n, i);
                if c > 0.0 && r > 0.0 {
                    for k in -200..=200 {
                        let stepped = times_pow2(c, k) + times_pow2(r, -k);
                        assert!(stepped >= 0.95 * (c + r), "case {case}, {i}, {k}: {c} {r}");
                    }
                }
            }
            // The scaled matrix comes back where the exponents, 0 among them, are 8 apart.
            let low = d.iter().fold(0, |l, &e| l.min(e));
            let high = d.iter().fold(0, |h, &e| h.max(e));
            let want = if high - low >= 8 { &b } else { &a };
            applied += usize::from(high - low >= 8);
            assert_eq!(&balanced(&a, n), want, "case {case}");
        }
        assert!(applied > 1000, "{applied}");
    }

    #[test]
    fn balancing_keeps_the_eigenvalues() {
        // B = [[2, 1], [1, 3]] with the second state in units of 2^-30.
        let u = 2f64.powi(30);
        let a = [2.0, u, 1.0 / u, 3.0];
        let b = balanced(&a, 2);
        assert_eq!(b, [2.0, 1.0, 1.0, 3.0]);
        let root = 0.5 * 5.0_f64.sqrt();
        for (e, want) in eigenvalues(&b, 2)
            .unwrap()
            .iter()
            .zip([2.5 + root, 2.5 - root])
        {
            assert!((e.0 - want).abs() < 1e-12 && e.1 == 0.0, "{e:?} {want}");
        }
    }

    #[test]
    fn balancing_ends_on_every_matrix() {
        // Nothing to do, or no size at all.
        assert_eq!(balanced(&[], 0), Vec::<f64>::new());
        assert_eq!(balanced(&[5.0], 1), [5.0]);
        assert_eq!(balanced(&[0.0; 9], 3), [0.0; 9]);
        // A zero column sum or row sum has no scale that balances it.
        let one_way = [1.0, 0.0, 1e200, 1.0];
        assert_eq!(balanced(&one_way, 2), one_way);
        // Sums that are no finite number.
        for big in [f64::INFINITY, f64::MAX] {
            let a = [1.0, big, big, 1.0];
            assert_eq!(balanced(&a, 2), a);
        }
        let a = [1.0, f64::NAN, 1e200, 1.0];
        let b = balanced(&a, 2);
        assert!(b[1].is_nan() && b[2] == 1e200, "{b:?}");
        // c 4^k is past the largest number although c + r is not.
        let a = [0.0, 4.6e307, 1e308, 0.0];
        assert_eq!(balanced(&a, 2), a);
        // At the smallest numbers the rounding of c / 4 lets every sweep take a step.
        let (one, two) = (f64::from_bits(1), f64::from_bits(2));
        let a = [0.0, two, one, 0.0];
        assert_eq!(balanced(&a, 2), a);
        // The steps take the entry in row 1 of column 4 to 0 on the way, and the scales they
        // end at would bring it to 2^1050.
        let mut a = [0.0; 25];
        for (row, column, e) in [
            (3, 1, -850),
            (4, 2, 900),
            (1, 3, 100),
            (2, 3, 950),
            (0, 4, 600),
            (1, 4, -650),
            (2, 4, -800),
        ] {
            a[column * 5 + row] = times_pow2(1.0, e);
        }
        assert_eq!(balanced(&a, 5), a);
        // Entries near the two ends of the range come together.
        let a = [0.0, 1e300, 1e-300, 0.0];
        let b = balanced(&a, 2);
        assert!((0.5..2.0).contains(&(b[1] / b[2])), "{b:?}");
        assert!((b[1] * b[2] - 1.0).abs() < 1e-15, "{b:?}");
    }

    /// The usual shifts of a signed cycle are both 0 and leave it as it is, so it splits by
    /// the exceptional shifts only. Its eigenvalues are the n-th roots of its sign.
    #[test]
    fn a_cycle_ends_by_the_exceptional_shifts() {
        let mut rng = Rng(3);
        for n in 3..=12 {
            for sign in [1.0, -1.0] {
                let mut cycle = vec![0.0; n * n];
                (0..n)
                    .for_each(|i| cycle[(i + 1) % n + n * i] = if i + 1 < n { 1.0 } else { sign });
                let one: Vec<f64> = (0..n * n)
                    .map(|e| f64::from(u8::from(e % n == e / n)))
                    .collect();
                for count in [1, 2, 7, 40] {
                    // A reflector at every joint leaves the product similar to the cycle.
                    let joints: Vec<Vec<f64>> = (0..count)
                        .map(|_| {
                            let v: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
                            let vv: f64 = v.iter().map(|x| x * x).sum();
                            (0..n * n)
                                .map(|e| one[e] - 2.0 * v[e % n] * v[e / n] / vv)
                                .collect()
                        })
                        .collect();
                    for turned in [false, true] {
                        let mut f = Vec::new();
                        for j in 0..count {
                            let d = if j == 0 { &cycle } else { &one };
                            if turned {
                                f.extend(mul(&mul(&joints[(j + 1) % count], d, n), &joints[j], n));
                            } else {
                                f.extend_from_slice(d);
                            }
                        }
                        let got = product_eigenvalues(&f, n).unwrap();
                        for k in 0..n {
                            let turn = if sign > 0.0 { 0.0 } else { 0.5 };
                            let a = std::f64::consts::TAU * (k as f64 + turn) / n as f64;
                            let near = got
                                .iter()
                                .map(|g| (g.0 - a.cos()).hypot(g.1 - a.sin()))
                                .fold(f64::INFINITY, f64::min);
                            assert!(near <= 1e-12, "n {n} sign {sign} count {count}: {got:?}");
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn equal_moduli_with_both_signs_end() {
        use Mu::*;
        let right = std::f64::consts::FRAC_PI_2;
        for r in [1.0, 3.0] {
            finds(&[Real(r), Real(-r), Pair(r, right)], 0.0, 1e-9);
            finds(
                &[Pair(r, 0.3), Pair(r, right), Pair(r, 2.8), Real(-r)],
                0.0,
                1e-9,
            );
            finds(
                &[Real(r), Real(r), Real(-r), Real(-r), Pair(r, 1.0)],
                0.0,
                1e-9,
            );
        }
    }
}
