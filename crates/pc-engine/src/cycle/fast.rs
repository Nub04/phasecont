//! Floquet multipliers that the mesh cannot hold (SPEC §7).
//!
//! Gauss collocation gives a direction much faster than a mesh interval a factor near 1
//! or -1 per interval, so a multiplier can show near 1 where it is near 0 or very large.
//! Each multiplier that could be read that way is checked along its own direction: its
//! eigenvector is carried through the interval matrices, and at the Gauss points of every
//! interval the growth of its length is compared with q' F_u q, q the unit vector along
//! it (d ln|v| / dt = q' F_u q when v' = F_u v; a complex pair takes the plane of the pair
//! and the growth of its area, half of each).

use super::basis::CollocationBasis;
use pc_linalg::{Condenser, Lu, eigvecs};

/// A multiplier whose modulus is smaller than this, or larger than its inverse, is not
/// checked: it says the right thing about the stability even where its value is wrong.
pub(super) const SMALL: f64 = 1e-3;

/// A multiplier is in doubt when its direction, over the intervals where every Gauss point
/// has it decay (or every one grow), stays short of the slowest of them by more than this
/// in ln, summed over those intervals. A direction that the mesh follows has the average of
/// its rates as its growth, so it is never short of the slowest one by more than the error
/// of the mesh.
const EXCESS: f64 = 1.0;

/// No direction is checked when h T ||F_u|| stays below this on every interval: m >= 2
/// Gauss points differ from exp(z) by less than 0.01 in ln for |z| <= 1.
const SLOW: f64 = 1.0;

/// A cycle on its mesh, at the x whose monodromy matrix is checked.
pub(super) struct Orbit<'a> {
    pub(super) n: usize,
    pub(super) basis: &'a CollocationBasis,
    pub(super) mesh: &'a [f64],
    pub(super) ntst: usize,
    pub(super) period: f64,
    /// F_u at every Gauss point, n by n column-major.
    pub(super) jac_u: &'a [f64],
    /// The matrix holds numbers far above 1. The multiplier of largest modulus is then checked
    /// too when it lies outside the range: its eigenvector is the one the matrix gives well.
    pub(super) large: bool,
}

impl Orbit<'_> {
    /// Whether some interval can hold a direction faster than it can follow.
    pub(super) fn can_be_fast(&self) -> bool {
        let (n, m) = (self.n, self.basis.m());
        let intervals = self.jac_u.chunks_exact(m * n * n).take(self.ntst);
        intervals.enumerate().any(|(j, interval)| {
            let ht = (self.period * (self.mesh[j + 1] - self.mesh[j])).abs();
            interval.chunks_exact(n * n).any(|a| {
                let row = |r: usize| a[r..].iter().step_by(n).map(|v| v.abs()).sum::<f64>();
                (0..n).any(|r| ht * row(r) > SLOW)
            })
        })
    }

    /// The first multiplier of `eigs`, the eigenvalues of `mono`, that is in doubt, as it
    /// is shown. `lus` are the factorizations that the monodromy matrix kept, `tangent` is
    /// u'(0), and `bound` is how far from 1 the trivial multiplier can be.
    pub(super) fn doubted(
        &self,
        condenser: &Condenser,
        lus: &[Lu],
        mono: &[f64],
        eigs: &[(f64, f64)],
        tangent: &[f64],
        bound: f64,
    ) -> Option<(f64, f64)> {
        // One entry for a real multiplier and one for a complex pair.
        let blocks: Vec<(f64, f64)> = eigs.iter().copied().filter(|z| z.1 >= 0.0).collect();
        let in_range = |z: &(f64, f64)| z.0.hypot(z.1).ln().abs() <= -SMALL.ln();
        let size = |z: &(f64, f64)| z.0.hypot(z.1);
        let largest = blocks.iter().map(size).fold(1.0 / SMALL, f64::max);
        let dominant = |z: &(f64, f64)| self.large && size(z) >= largest;
        if !blocks.iter().any(|z| in_range(z) || dominant(z)) {
            return None;
        }
        let vectors = eigvecs(mono, self.n, &blocks).ok()?;
        let dist = |z: &(f64, f64)| (z.0 - 1.0).hypot(z.1);
        let columns: Vec<Vec<f64>> = blocks
            .iter()
            .zip(vectors)
            .map(|(z, (mut re, im))| {
                if z.1 > 0.0 {
                    re.extend(im);
                }
                orthonormalize(&mut re, self.n);
                re
            })
            .collect();
        // The trivial multiplier belongs to u'(0). Of those near 1 it is the one whose
        // direction lies most along it, and the nearest one when u'(0) says nothing.
        let along = |v: &[f64]| {
            let square: f64 = v
                .chunks(self.n)
                .map(|c| {
                    c.iter()
                        .zip(tangent)
                        .map(|(a, b)| a * b)
                        .sum::<f64>()
                        .powi(2)
                })
                .sum();
            let share = square / tangent.iter().map(|t| t * t).sum::<f64>();
            if share.is_finite() { share } else { 0.0 }
        };
        let trivial = (0..blocks.len())
            .filter(|&i| dist(&blocks[i]) <= bound)
            .max_by(|&a, &b| {
                let by_share = along(&columns[a]).total_cmp(&along(&columns[b]));
                by_share.then(dist(&blocks[b]).total_cmp(&dist(&blocks[a])))
            });
        // Those that could be read on the wrong side first, then the large one.
        let short = |i: &usize| {
            Some(*i) != trivial && self.falls_short(condenser, lus, &columns[*i], blocks[*i])
        };
        let near = (0..blocks.len()).filter(|&i| in_range(&blocks[i]));
        let far = (0..blocks.len()).filter(|&i| dominant(&blocks[i]));
        near.chain(far).find(short).map(|i| blocks[i])
    }

    /// Whether the direction `v` (n by 1 or n by 2, orthonormal) of the multiplier `z`
    /// falls short of the rates at its Gauss points (see `EXCESS`).
    fn falls_short(&self, condenser: &Condenser, lus: &[Lu], v: &[f64], z: (f64, f64)) -> bool {
        let (n, m) = (self.n, self.basis.m());
        let k = v.len() / n;
        let mut left = v.to_vec();
        let mut right = vec![0.0; n * k];
        let mut inner = vec![0.0; n * (m - 1) * k];
        let mut at = vec![0.0; n * k];
        let (mut growth, mut excess) = (0.0_f64, 0.0_f64);
        for (j, lu) in lus.iter().enumerate().take(self.ntst) {
            if condenser
                .carry(j, lu, &left, &mut right, &mut inner)
                .is_err()
            {
                return false;
            }
            let ht = self.period * (self.mesh[j + 1] - self.mesh[j]);
            let (mut low, mut high) = (f64::INFINITY, f64::NEG_INFINITY);
            for i in 0..m {
                // The collocation polynomial at Gauss point i.
                let first = self.basis.value_at_node(i, 0);
                let last = self.basis.value_at_node(i, m);
                for (e, a) in at.iter_mut().enumerate() {
                    let (r, c) = (e % n, e / n);
                    *a = first * left[e] + last * right[e];
                    for l in 1..m {
                        let u = inner[c * n * (m - 1) + (l - 1) * n + r];
                        *a += self.basis.value_at_node(i, l) * u;
                    }
                }
                orthonormalize(&mut at, n);
                let jac = &self.jac_u[(j * m + i) * n * n..][..n * n];
                let mut rate = 0.0;
                for q in at.chunks_exact(n) {
                    for (column, &qc) in jac.chunks_exact(n).zip(q) {
                        rate += qc * column.iter().zip(q).map(|(a, b)| a * b).sum::<f64>();
                    }
                }
                let rate = ht * rate / k as f64;
                low = low.min(rate);
                high = high.max(rate);
            }
            let grown = orthonormalize(&mut right, n) / k as f64;
            growth += grown;
            if high < 0.0 {
                excess += (grown - high).max(0.0);
            } else if low > 0.0 {
                excess += (low - grown).max(0.0);
            }
            std::mem::swap(&mut left, &mut right);
        }
        // The vector has to grow as its multiplier says. Where it drifted to a larger
        // direction it says nothing about this one.
        excess > EXCESS && (growth - z.0.hypot(z.1).ln()).abs() <= 1.0
    }
}

/// Makes the columns of the n-row matrix `v` orthonormal, in order, and returns ln of the
/// volume that they spanned: -inf when they were dependent or zero.
fn orthonormalize(v: &mut [f64], n: usize) -> f64 {
    let mut volume = 0.0;
    for c in 0..v.len() / n {
        let (done, rest) = v.split_at_mut(c * n);
        let column = &mut rest[..n];
        for q in done.chunks_exact(n) {
            let dot: f64 = q.iter().zip(column.iter()).map(|(a, b)| a * b).sum();
            column.iter_mut().zip(q).for_each(|(a, b)| *a -= dot * b);
        }
        let norm = column.iter().map(|a| a * a).sum::<f64>().sqrt();
        volume += norm.ln();
        if norm > 0.0 {
            column.iter_mut().for_each(|a| *a /= norm);
        }
    }
    volume
}
