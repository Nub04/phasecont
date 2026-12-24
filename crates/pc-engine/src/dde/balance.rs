//! A change of units of the states that leaves every root and coefficient as it is
//! (SPEC section 8c, "Badly scaled states").
//!
//! With `B = |A_0| + sum_j |A_j|` (entrywise), a root with `Re lambda >= 0` satisfies
//! `|lambda| <= rho(B)`, and `rho(B)` does not change when a state is measured in another
//! unit. An entry of `B` that is far above `rho(B)` is a matter of units only. Then the
//! linear algebra runs on `D^-1 A D`, with `D` diagonal, its entries powers of two, so that
//! the change is exact.

use super::roots::LinearDde;

/// An entry this many times above `rho(B)` makes the computations use the scaled matrices.
pub(super) const BADLY_SCALED: f64 = 1024.0;
/// The scaled entries are at most this many times `rho(B)`.
const SCALED_TO: f64 = 4.0;
/// Below this value of `rho(B) tau_max` nothing is scaled: the matrices are then close to
/// nilpotent, as at a Bogdanov-Takens point.
const NEARLY_NILPOTENT: f64 = 1e-3;
/// Steps of the iteration for `rho(B)`.
const POWER_STEPS: usize = 100;

/// `B = |A_0| + sum_j |A_j|`, row-major.
fn magnitudes(lin: &LinearDde) -> Vec<f64> {
    let mut b: Vec<f64> = lin.a0.iter().map(|v| v.abs()).collect();
    for (_, a) in &lin.delays {
        for (s, v) in b.iter_mut().zip(a) {
            *s += v.abs();
        }
    }
    b
}

/// An upper bound of the spectral radius of the nonnegative `n`-by-`n` matrix `b`, by the
/// Collatz-Wielandt quotient `max_i (B x)_i / x_i` of a positive vector `x`.
pub(super) fn radius(b: &[f64], n: usize) -> f64 {
    let mut x = vec![1.0_f64; n];
    let mut best = f64::INFINITY;
    for _ in 0..POWER_STEPS {
        let y: Vec<f64> = b
            .chunks(n)
            .map(|row| row.iter().zip(&x).map(|(a, v)| a * v).sum())
            .collect();
        let (lo, hi) = y
            .iter()
            .zip(&x)
            .fold((f64::INFINITY, 0.0_f64), |(lo, hi), (y, x)| {
                (lo.min(y / x), hi.max(y / x))
            });
        best = best.min(hi);
        if best == 0.0 || !best.is_finite() || hi - lo <= 0.05 * hi {
            break;
        }
        let mut top = 0.0_f64;
        for (x, y) in x.iter_mut().zip(&y) {
            *x += y / best;
            top = top.max(*x);
        }
        for x in &mut x {
            *x = (*x / top).max(1e-30);
        }
    }
    best
}

/// The bound `rho(B)` of [`radius`] for the linearization.
pub(super) fn root_bound(lin: &LinearDde) -> f64 {
    radius(&magnitudes(lin), lin.dim)
}

/// The exponents `e` of `D = diag(2^e)` for which every entry of `D^-1 B D` outside the
/// diagonal is at most `SCALED_TO rho(B)`, each as small as it can be; `None` when no entry of
/// `B` is above `trigger rho(B)`.
fn exponents(lin: &LinearDde, trigger: f64) -> Option<Vec<i32>> {
    let n = lin.dim;
    let b = magnitudes(lin);
    let top = b.iter().fold(0.0_f64, |m, v| m.max(*v));
    // rho(B) is at least every diagonal entry, so most matrices need no iteration.
    let diag = (0..n).fold(0.0_f64, |m, i| m.max(b[i * n + i]));
    if top <= trigger * diag {
        return None;
    }
    let rho = radius(&b, n);
    let tau_max = lin.delays.iter().fold(0.0_f64, |m, (t, _)| m.max(*t));
    if !(rho.is_finite() && rho * tau_max > NEARLY_NILPOTENT && top > trigger * rho) {
        return None;
    }
    let target = SCALED_TO * rho;
    let mut e = vec![0_i32; n];
    // Longest paths: the product of the entries along a cycle is at most rho^length, so no
    // cycle raises an exponent and `n` sweeps are enough.
    for _ in 0..n {
        let mut changed = false;
        for i in 0..n {
            for j in 0..n {
                let v = b[i * n + j];
                if i != j && v > 0.0 {
                    let need = e[j].saturating_add((v / target).log2().ceil() as i32);
                    if need > e[i] {
                        e[i] = need.min(500);
                        changed = true;
                    }
                }
            }
        }
        if !changed {
            break;
        }
    }
    e.iter().any(|&e| e != 0).then_some(e)
}

/// `D^-1 A D` for every matrix, and the diagonal of `D`, when an entry of `B` is above
/// `trigger rho(B)`; `None` when the matrices are used as they are.
pub(super) fn scaled_copy(lin: &LinearDde, trigger: f64) -> Option<(LinearDde, Vec<f64>)> {
    let e = exponents(lin, trigger)?;
    let n = lin.dim;
    let d: Vec<f64> = e
        .iter()
        .map(|&e| f64::from_bits(((1023 + e) as u64) << 52))
        .collect();
    let scale =
        |a: &[f64]| -> Vec<f64> { (0..n * n).map(|k| a[k] / d[k / n] * d[k % n]).collect() };
    let out = LinearDde {
        dim: n,
        a0: scale(&lin.a0),
        delays: lin.delays.iter().map(|(t, a)| (*t, scale(a))).collect(),
    };
    Some((out, d))
}

/// The linearization that the computations use, with the diagonal of `D` when it is scaled.
pub(super) fn balanced(lin: LinearDde) -> (LinearDde, Option<Vec<f64>>) {
    match scaled_copy(&lin, BADLY_SCALED) {
        Some((l, d)) => (l, Some(d)),
        None => (lin, None),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dde(n: usize, a0: &[f64], a1: &[f64]) -> LinearDde {
        LinearDde {
            dim: n,
            a0: a0.to_vec(),
            delays: vec![(1.0, a1.to_vec())],
        }
    }

    #[test]
    fn well_scaled_matrices_are_left_alone() {
        let l = dde(2, &[0.0, 1.0, -4.0, 0.0], &[-1.0, 0.0, 0.0, -1.0]);
        assert!(scaled_copy(&l, BADLY_SCALED).is_none());
        assert!(scaled_copy(&dde(1, &[0.0], &[-2.0]), BADLY_SCALED).is_none());
    }

    #[test]
    fn one_large_coupling_is_brought_to_the_size_of_the_diagonal() {
        for k in [1e4, 1e9] {
            for l in [
                dde(2, &[0.0, 0.0, k, -1.0], &[-1.5, 0.0, 0.0, 0.0]),
                dde(2, &[-1.0, 0.0, 1.0 / k, 0.0], &[0.0, -k, 0.0, 0.0]),
            ] {
                let rho = root_bound(&l);
                assert!(rho < 4.0, "rho {rho}");
                let (s, d) = scaled_copy(&l, BADLY_SCALED).expect("scaled");
                for v in magnitudes(&s) {
                    assert!(v <= SCALED_TO * rho, "{v} above 4 x {rho}");
                }
                assert!(d.iter().all(|d| d.log2().fract() == 0.0));
            }
        }
    }

    #[test]
    fn the_bound_holds_for_a_jordan_block() {
        let rho = root_bound(&dde(2, &[1.0, 1e9, 0.0, 1.0], &[0.0; 4]));
        assert!((1.0..1.2).contains(&rho), "{rho}");
    }
}
