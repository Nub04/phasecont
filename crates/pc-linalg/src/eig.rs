//! Eigenvalues and eigenvectors of a real square matrix.

use crate::dense::{LinalgError, check, room};
use crate::scale::{exponent, times_pow2};
use faer::MatRef;
use faer::diag::Diag;
use faer::dyn_stack::{MemBuffer, MemStack};
use faer::get_global_parallelism;
use faer::linalg::evd::{ComputeEigenvectors, evd_real, evd_scratch};
use faer::linalg::solvers::Eigen;

/// A row and a column of one index whose largest entries are further apart than this make
/// [`balanced`] look at a matrix.
const UNEVEN: f64 = 1024.0;
/// Sweeps over the matrix at most; the balancing ends by itself after a few.
const MAX_SWEEPS: usize = 100;

/// `B = D^-1 A D` with `D = diag(2^e)`: the eigenvalues are those of `A`, and `D y` is an
/// eigenvector of `A` for an eigenvector `y` of `B`.
struct Balanced {
    b: Vec<f64>,
    e: Vec<i32>,
}

impl Balanced {
    /// `D y` for `y = re + i im`, times the power of two that brings its largest part below 1.
    fn back(&self, re: &mut [f64], im: &mut [f64]) {
        let top = re
            .iter()
            .zip(im.iter())
            .zip(&self.e)
            .map(|((r, i), &e)| (r.abs().max(i.abs()), e))
            .filter(|&(m, _)| m > 0.0)
            .map(|(m, e)| exponent(m).saturating_add(e))
            .max()
            .unwrap_or(0);
        for ((r, i), &e) in re.iter_mut().zip(im).zip(&self.e) {
            let e = e.saturating_sub(top);
            *r = times_pow2(*r, e);
            *i = times_pow2(*i, e);
        }
    }
}

fn largest(values: impl Iterator<Item = f64>) -> f64 {
    values.fold(0.0, |m, v| m.max(v.abs()))
}

/// The 2-norm, without overflow of the squares.
fn norm2(values: impl Iterator<Item = f64> + Clone) -> f64 {
    let m = largest(values.clone());
    if m == 0.0 {
        return 0.0;
    }
    m * values.map(|v| (v / m) * (v / m)).sum::<f64>().sqrt()
}

/// The balanced form of the finite n-by-n column-major matrix `a`, for a matrix whose
/// states are measured in units far apart; `None` when `a` is to be used as it is.
///
/// The algorithm is that of Parlett and Reinsch (1969) with scales that are powers of two,
/// so that no digit changes, in the form that James, Langou and Lowery give as Algorithm 3
/// ("On matrix balancing and eigenvector computation", arXiv:1401.5766): the 2-norms of a
/// row and a column take the diagonal in. Leaving it out can scale a nearly triangular
/// matrix until its eigenvectors have no accurate digit.
///
/// A matrix is used as it is, with the same bits of its eigenvalues as before, unless a row
/// and its column are [`UNEVEN`], a step is taken and the balanced matrix has no larger entry
/// than it. The largest entry may stand on the diagonal, which balancing keeps: the rate of a
/// fast state there says nothing about the units of the others.
fn balanced(a: &[f64], n: usize) -> Option<Balanced> {
    // Two states with the largest entry on the diagonal have nothing to gain: balancing keeps
    // that entry, and the solver's step for a 2 by 2 block is as accurate on the matrix itself.
    if n == 2 && a[1].abs().max(a[2].abs()) <= a[0].abs().max(a[3].abs()) {
        return None;
    }
    let uneven = (0..n).any(|i| {
        let column = largest(a[n * i..n * i + n].iter().copied());
        let row = largest(a[i..].iter().step_by(n).copied());
        column > 0.0 && row > 0.0 && (column > UNEVEN * row || row > UNEVEN * column)
    });
    if !uneven {
        return None;
    }
    let mut b = Vec::new();
    b.try_reserve_exact(a.len()).ok()?;
    b.extend_from_slice(a);
    let mut e = vec![0_i32; n];
    for _ in 0..MAX_SWEEPS {
        let mut changed = false;
        for i in 0..n {
            let c = norm2(b[n * i..n * i + n].iter().copied());
            let r = norm2(b[i..].iter().step_by(n).copied());
            if !(c > 0.0 && r > 0.0 && c.is_finite() && r.is_finite()) {
                continue;
            }
            let (mut cf, mut rf, mut k) = (c, r, 0_i32);
            while cf < rf / 2.0 {
                (cf, rf, k) = (cf * 2.0, rf / 2.0, k.saturating_add(1));
            }
            while cf / 2.0 >= rf {
                (cf, rf, k) = (cf / 2.0, rf * 2.0, k.saturating_sub(1));
            }
            // A step is taken only when it lowers c^2 + r^2 by 5 percent or more.
            let m = c.max(r);
            let squares = |c: f64, r: f64| (c / m) * (c / m) + (r / m) * (r / m);
            if k == 0 || squares(cf, rf) >= 0.95 * squares(c, r) {
                continue;
            }
            // Column i is multiplied by 2^k and row i divided by it; the diagonal stays.
            // An entry that would leave the normal range would lose digits.
            let lost = |v: f64, k: i32| v != 0.0 && !times_pow2(v, k).is_normal();
            if (0..n).any(|j| {
                j != i && (lost(b[j + n * i], k) || lost(b[i + n * j], k.saturating_neg()))
            }) {
                continue;
            }
            for j in (0..n).filter(|&j| j != i) {
                b[j + n * i] = times_pow2(b[j + n * i], k);
                b[i + n * j] = times_pow2(b[i + n * j], k.saturating_neg());
            }
            e[i] = e[i].saturating_add(k);
            changed = true;
        }
        if !changed {
            break;
        }
    }
    let kept =
        e.iter().any(|&k| k != 0) && largest(b.iter().copied()) <= largest(a.iter().copied());
    kept.then_some(Balanced { b, e })
}

fn decompose(a: &[f64], n: usize) -> Result<Eigen<f64>, LinalgError> {
    check(a, n, n)?;
    room(n, n)?;
    Eigen::new_from_real(MatRef::from_column_major_slice(a, n, n))
        .map_err(|_| LinalgError::NoConvergence)
}

/// Eigenvalues of the n-by-n column-major matrix `a` as (re, im), sorted by re descending
/// and then im descending. Complex pairs are exact conjugates of each other.
pub fn eigenvalues(a: &[f64], n: usize) -> Result<Vec<(f64, f64)>, LinalgError> {
    if n == 0 {
        check(a, n, n)?;
        return Ok(Vec::new());
    }
    check(a, n, n)?;
    let own = balanced(a, n);
    let m = own.as_ref().map_or(a, |o| &o.b);
    // The eigenvalues only: no Schur vectors and no eigenvectors are formed. This is
    // `MatRef::eigenvalues` with a workspace whose allocation can fail: that one ends the
    // process where the memory does not give it, 16 n^2 bytes and more.
    let par = get_global_parallelism();
    let no = ComputeEigenvectors::No;
    let work = evd_scratch::<f64>(n, no, no, par, Default::default());
    let no_room = LinalgError::NoRoom { rows: n, cols: n };
    let mut work = MemBuffer::try_new(work).map_err(|_| no_room)?;
    let (mut re, mut im) = (Diag::<f64>::zeros(n), Diag::<f64>::zeros(n));
    evd_real(
        MatRef::from_column_major_slice(m, n, n),
        re.as_mut(),
        im.as_mut(),
        None,
        None,
        par,
        MemStack::new(&mut work),
        Default::default(),
    )
    .map_err(|_| LinalgError::NoConvergence)?;
    let (re, im) = (re.column_vector(), im.column_vector());
    let mut ev: Vec<(f64, f64)> = (0..n).map(|i| (re[i], im[i])).collect();
    if ev.iter().any(|(r, i)| !r.is_finite() || !i.is_finite()) {
        return Err(LinalgError::NotFinite);
    }
    // Make each pair exact: for every eigenvalue with im > 0, the closest unused one with
    // im < 0 becomes its conjugate.
    let mut used = vec![false; n];
    for i in 0..n {
        if ev[i].1 > 0.0 && !used[i] {
            let mut best: Option<(usize, f64)> = None;
            for j in 0..n {
                if j != i && !used[j] && ev[j].1 < 0.0 {
                    let d = (ev[j].0 - ev[i].0).hypot(ev[j].1 + ev[i].1);
                    if best.is_none_or(|(_, bd)| d < bd) {
                        best = Some((j, d));
                    }
                }
            }
            if let Some((j, _)) = best {
                used[i] = true;
                used[j] = true;
                ev[j] = (ev[i].0, -ev[i].1);
            }
        }
    }
    ev.sort_by(|p, q| q.0.total_cmp(&p.0).then(q.1.total_cmp(&p.1)));
    Ok(ev)
}

/// An eigenvalue as (re, im) and its eigenvector as (re, im).
type Pair = ((f64, f64), (Vec<f64>, Vec<f64>));

/// The vector of a balanced matrix is taken without a second look when its largest residual
/// on `a` is at most this many times `n` epsilon of the largest entry of `a`.
const SETTLED: f64 = 8.0;

/// The eigenvector of `evd` for the eigenvalue closest to `target`, moved back by `back`,
/// scaled to complex 2-norm 1 and with its component of largest modulus real and positive.
fn closest(
    evd: &Eigen<f64>,
    n: usize,
    target: (f64, f64),
    back: Option<&Balanced>,
) -> Result<Pair, LinalgError> {
    let s = evd.S().column_vector();
    let mut k = 0;
    let mut best = f64::INFINITY;
    for i in 0..n {
        let d = (s[i].re - target.0).hypot(s[i].im - target.1);
        if d < best {
            best = d;
            k = i;
        }
    }
    let u = evd.U();
    let mut re: Vec<f64> = (0..n).map(|i| u[(i, k)].re).collect();
    let mut im: Vec<f64> = (0..n).map(|i| u[(i, k)].im).collect();
    if let Some(own) = back {
        own.back(&mut re, &mut im);
    }
    let norm = re
        .iter()
        .zip(&im)
        .map(|(r, i)| r * r + i * i)
        .sum::<f64>()
        .sqrt();
    if !norm.is_finite() || norm == 0.0 {
        return Err(LinalgError::NotFinite);
    }
    // Rotate by the conjugate phase of the largest component, then scale.
    let p = (0..n)
        .max_by(|&i, &j| re[i].hypot(im[i]).total_cmp(&re[j].hypot(im[j])))
        .unwrap_or(0);
    let m = re[p].hypot(im[p]);
    let (cr, ci) = (re[p] / m, -im[p] / m);
    for i in 0..n {
        let (r, q) = (re[i], im[i]);
        re[i] = (r * cr - q * ci) / norm;
        im[i] = (r * ci + q * cr) / norm;
    }
    // The pivot component is real up to rounding; make that exact.
    im[p] = 0.0;
    Ok(((s[k].re, s[k].im), (re, im)))
}

/// The largest component of `A v - lambda v`.
fn residual(a: &[f64], n: usize, lam: (f64, f64), (re, im): &(Vec<f64>, Vec<f64>)) -> f64 {
    largest((0..n).map(|i| {
        let (mut r, mut q) = (
            lam.1 * im[i] - lam.0 * re[i],
            -lam.0 * im[i] - lam.1 * re[i],
        );
        for ((v, w), &x) in re.iter().zip(im).zip(a[i..].iter().step_by(n)) {
            r += x * v;
            q += x * w;
        }
        r.hypot(q)
    }))
}

/// Eigenvector `(re, im)` of the eigenvalue closest to `target`, scaled to complex 2-norm 1.
///
/// The phase is fixed so that the component of largest modulus is real and positive.
///
/// The vector of a balanced matrix, moved back, carries the rounding of that matrix times the
/// scales, which have no bound where the matrix is reducible. So its residual on `a` is
/// measured, and where it is not at rounding level the vector of `a` as it stands is computed
/// too and the one with the smaller residual is returned.
pub fn eigvec(
    a: &[f64],
    n: usize,
    target: (f64, f64),
) -> Result<(Vec<f64>, Vec<f64>), LinalgError> {
    if n == 0 || !target.0.is_finite() || !target.1.is_finite() {
        check(a, n, n)?;
        return Err(if n == 0 {
            LinalgError::BadShape
        } else {
            LinalgError::NotFinite
        });
    }
    check(a, n, n)?;
    let Some(own) = balanced(a, n) else {
        return Ok(closest(&decompose(a, n)?, n, target, None)?.1);
    };
    let limit = SETTLED * n as f64 * f64::EPSILON * largest(a.iter().copied());
    // A defective eigenvalue can leave the balanced matrix without a finite vector.
    let first = decompose(&own.b, n).and_then(|evd| closest(&evd, n, target, Some(&own)));
    let Ok((lambda, v)) = first else {
        return Ok(closest(&decompose(a, n)?, n, target, None)?.1);
    };
    let left = residual(a, n, lambda, &v);
    if left <= limit {
        return Ok(v);
    }
    match decompose(a, n).and_then(|evd| closest(&evd, n, lambda, None)) {
        Ok((_, plain)) if residual(a, n, lambda, &plain) < left => Ok(plain),
        _ => Ok(v),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dense::testutil::Rng;

    /// Companion matrix (column-major) of the monic polynomial with coefficients
    /// c[0] + c[1] x + ... + x^n.
    fn companion(c: &[f64]) -> Vec<f64> {
        let n = c.len();
        let mut a = vec![0.0; n * n];
        for i in 1..n {
            a[i + n * (i - 1)] = 1.0;
        }
        for i in 0..n {
            a[i + n * (n - 1)] = -c[i];
        }
        a
    }

    #[test]
    fn companion_real_roots() {
        // (x-1)(x-2)(x-3) = x^3 - 6x^2 + 11x - 6.
        let ev = eigenvalues(&companion(&[-6.0, 11.0, -6.0]), 3).unwrap();
        for (got, want) in ev.iter().zip([3.0, 2.0, 1.0]) {
            assert!(
                (got.0 - want).abs() < 1e-12 && got.1.abs() < 1e-12,
                "{ev:?}"
            );
        }
    }

    #[test]
    fn companion_imaginary_pair() {
        let ev = eigenvalues(&companion(&[1.0, 0.0]), 2).unwrap();
        assert!(
            ev[0].0.abs() < 1e-12 && (ev[0].1 - 1.0).abs() < 1e-12,
            "{ev:?}"
        );
        assert_eq!(ev[1], (ev[0].0, -ev[0].1));
    }

    #[test]
    fn random_pairs_are_exact_conjugates() {
        let mut rng = Rng(7);
        let n = 9;
        let a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
        let ev = eigenvalues(&a, n).unwrap();
        for w in ev.windows(2) {
            assert!(w[0].0 > w[1].0 || (w[0].0 == w[1].0 && w[0].1 >= w[1].1));
        }
        for e in ev.iter().filter(|e| e.1 > 0.0) {
            assert!(ev.contains(&(e.0, -e.1)), "{ev:?}");
        }
    }

    #[test]
    fn eigvec_residual_and_phase() {
        let mut rng = Rng(11);
        let n = 6;
        let a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
        for lam in eigenvalues(&a, n).unwrap() {
            let (vr, vi) = eigvec(&a, n, lam).unwrap();
            let norm: f64 = vr.iter().zip(&vi).map(|(r, i)| r * r + i * i).sum();
            assert!((norm - 1.0).abs() < 1e-14);
            let mut res = 0.0_f64;
            for i in 0..n {
                let (mut ar, mut ai) = (0.0, 0.0);
                for j in 0..n {
                    ar += a[i + n * j] * vr[j];
                    ai += a[i + n * j] * vi[j];
                }
                let er = ar - (lam.0 * vr[i] - lam.1 * vi[i]);
                let ei = ai - (lam.0 * vi[i] + lam.1 * vr[i]);
                res = res.max(er.hypot(ei));
            }
            assert!(res <= 1e-12, "lam={lam:?} res={res}");
            let p = (0..n)
                .max_by(|&i, &j| vr[i].hypot(vi[i]).total_cmp(&vr[j].hypot(vi[j])))
                .unwrap();
            assert!(vr[p] > 0.0 && vi[p] == 0.0);
        }
    }

    #[test]
    fn eigenvalues_match_the_full_decomposition() {
        // The values come from the Schur form without eigenvectors; they agree with the
        // eigenvalues of the full decomposition to rounding.
        for (seed, n) in [(3, 9), (5, 60), (13, 150)] {
            let mut rng = Rng(seed);
            let a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
            let ev = eigenvalues(&a, n).unwrap();
            let s = decompose(&a, n).unwrap();
            let s = s.S().column_vector();
            let scale = ev.iter().map(|e| e.0.hypot(e.1)).fold(1.0_f64, f64::max);
            for &(r, i) in &ev {
                let d = (0..n)
                    .map(|k| (s[k].re - r).hypot(s[k].im - i))
                    .fold(f64::INFINITY, f64::min);
                assert!(d <= 1e-12 * scale, "n={n} lam=({r}, {i}) d={d}");
            }
        }
    }

    #[test]
    fn a_balanced_hessenberg_with_noise_is_not_worse_than_the_matrix_as_it_stands() {
        // Upper Hessenberg, one large coupling, rounding noise below the diagonal.
        let n = 4;
        let mut a = vec![0.0; n * n];
        for i in 0..n {
            a[i + n * i] = (i + 1) as f64;
            for j in i + 1..n {
                a[i + n * j] = 1.0;
            }
            if i > 0 {
                a[i + n * (i - 1)] = 1e-22;
            }
        }
        a[n] = 1e6;
        assert!(balanced(&a, n).is_some());
        let residual = |lam: (f64, f64), v: &[(f64, f64)]| {
            (0..n)
                .map(|i| {
                    let (mut re, mut im) = (0.0, 0.0);
                    for j in 0..n {
                        re += a[i + n * j] * v[j].0;
                        im += a[i + n * j] * v[j].1;
                    }
                    let (vr, vi) = v[i];
                    (re - (lam.0 * vr - lam.1 * vi)).hypot(im - (lam.0 * vi + lam.1 * vr))
                })
                .fold(0.0_f64, f64::max)
        };
        let plain = decompose(&a, n).unwrap();
        let (s, u) = (plain.S().column_vector(), plain.U());
        for k in 0..n {
            let length = (0..n).map(|i| u[(i, k)].norm_sqr()).sum::<f64>().sqrt();
            let v: Vec<(f64, f64)> = (0..n)
                .map(|i| (u[(i, k)].re / length, u[(i, k)].im / length))
                .collect();
            let lam = (s[k].re, s[k].im);
            let (vr, vi) = eigvec(&a, n, lam).unwrap();
            let own: Vec<(f64, f64)> = vr.into_iter().zip(vi).collect();
            let (before, after) = (residual(lam, &v), residual(lam, &own));
            assert!(
                after <= before.max(1e-15 * 1e6),
                "{lam:?}: {before} {after}"
            );
        }
    }

    #[test]
    fn two_states_under_a_dominant_diagonal_are_left_as_they_are() {
        // A stiff relaxation oscillator, column-major: the units are uneven, but the largest
        // entry stays on the diagonal and the two by two step of the solver needs no help.
        assert!(balanced(&[-3e5, -1.0, 1e5, 0.0], 2).is_none());
        // With the largest entry off the diagonal it is balanced as before, and so is a
        // larger matrix under a dominant diagonal.
        assert!(balanced(&[0.0, -1.0, 1e5, 0.0], 2).is_some());
        assert!(balanced(&[-3e5, -1.0, 0.0, 1e5, 0.0, 0.0, 0.0, 0.0, -1.0], 3).is_some());
    }

    #[test]
    fn errors() {
        assert_eq!(eigenvalues(&[1.0; 3], 2), Err(LinalgError::BadShape));
        assert_eq!(eigenvalues(&[f64::NAN], 1), Err(LinalgError::NotFinite));
        assert_eq!(
            eigvec(&[1.0], 1, (f64::NAN, 0.0)),
            Err(LinalgError::NotFinite)
        );
        assert_eq!(eigvec(&[], 0, (0.0, 0.0)), Err(LinalgError::BadShape));
    }
}
