//! Mesh adaptation for periodic orbits (SPEC §7) and, with the non-periodic end rule, for
//! homoclinic orbits (SPEC §8b). The N + 1 mesh points move so that a
//! monitor of the jumps of the m-th derivative of the orbit is equidistributed (Russell
//! and Christiansen 1978), and the orbit and the tangent are interpolated onto the new
//! mesh. N and m stay the same.
//!
//! Ported from AUTO-07p src/mesh.f90 (EQDF with IPER true and false, NEWMSH and INTERP,
//! the mesh part of ADAPT),
//! https://github.com/auto-07p/auto-07p at commit cb5dd4616be3fabd3ace9fb9f9b22fcbac9fc447,
//! BSD license, Copyright (c) 1979-2007 E. J. Doedel, California Institute of Technology,
//! and Concordia University. See THIRD_PARTY_NOTICES.md.

use super::basis::CollocationBasis;
use super::problem::try_zeros;
use crate::error::EngineError;

/// AUTO's HMACH: when no m-th derivative is above it, the mesh stays as it is.
const SMALL_DERIVATIVE: f64 = 1e-7;

/// [`new_mesh_floored`] puts a floor under the monitor when the new mesh has an interval
/// longer than this times `1 / N`.
const LONG_INTERVAL: f64 = 3.0;

/// The m-th derivative of the orbit on interval `j` into `out` (n values), from its base
/// points in `u` (point-major).
fn mth_derivative(
    basis: &CollocationBasis,
    n: usize,
    mesh: &[f64],
    u: &[f64],
    j: usize,
    out: &mut [f64],
) {
    let m = basis.m();
    let sc = pc_ir::hostmath::powi(mesh[j + 1] - mesh[j], -(m as i32));
    let dm = basis.mth_derivative();
    for (c, o) in out.iter_mut().enumerate() {
        *o = sc * (0..=m).map(|l| dm[l] * u[(j * m + l) * n + c]).sum::<f64>();
    }
}

/// The equidistribution function at the N + 1 mesh points and its slope on each interval
/// (EQDF). The slope on interval j sums, over the components, the jump of the m-th
/// derivative at its left end, over the mean length of the two intervals there, to the
/// power 1 / (m + 1). On a periodic orbit interval N - 1 takes the jump across the end of
/// the period. Otherwise it takes the jump between intervals N - 2 and N - 1 again, over
/// the length of interval N - 1, as EQDF does when IPER is false. `None` when every m-th
/// derivative is below [`SMALL_DERIVATIVE`].
fn equidistribution(
    basis: &CollocationBasis,
    n: usize,
    mesh: &[f64],
    u: &[f64],
    periodic: bool,
) -> Option<(Vec<f64>, Vec<f64>)> {
    let ntst = mesh.len() - 1;
    let pwr = 1.0 / (basis.m() as f64 + 1.0);
    let h = |j: usize| mesh[j + 1] - mesh[j];
    let mut eqf = vec![0.0; ntst + 1];
    let mut deqf = vec![0.0; ntst];
    let mut small = true;
    let (mut nd, mut hd) = (vec![0.0; n], vec![0.0; n]);
    for j in 0..ntst {
        mth_derivative(basis, n, mesh, u, j, &mut nd);
        let mut e = 0.0;
        for c in 0..n {
            if j > 0 {
                e += pc_ir::hostmath::powf((2.0 * (nd[c] - hd[c]) / (h(j - 1) + h(j))).abs(), pwr);
            }
            if nd[c].abs() > SMALL_DERIVATIVE {
                small = false;
            }
        }
        hd.copy_from_slice(&nd);
        if j > 0 {
            eqf[j] = eqf[j - 1] + h(j - 1) * e;
            deqf[j - 1] = e;
        }
    }
    // Extend by periodicity (the jump from the last interval to the first) or, on an
    // orbit that is not periodic, by extrapolation (the last jump again).
    let (j, dtav) = if periodic {
        (0, (h(ntst - 1) + h(0)) / 2.0)
    } else {
        (ntst - 2, h(ntst - 1))
    };
    mth_derivative(basis, n, mesh, u, j, &mut nd);
    let mut e = 0.0;
    for c in 0..n {
        e += pc_ir::hostmath::powf(((nd[c] - hd[c]) / dtav).abs(), pwr);
        if nd[c].abs() > SMALL_DERIVATIVE {
            small = false;
        }
    }
    eqf[ntst] = eqf[ntst - 1] + h(ntst - 1) * e;
    deqf[ntst - 1] = e;
    (!small).then_some((eqf, deqf))
}

/// An estimate of the relative error of the orbit `u` on `mesh` from the jumps of its m-th
/// derivative between the intervals, the quantity that the adaptation equidistributes
/// (Russell and Christiansen 1978): the largest h_j^(m+1) |jump| / mean length of the two
/// intervals there, over the range of the state, over the intervals and the states of a
/// periodic orbit. Its size says no error; the limit on it is measured.
pub(crate) fn jump_estimate(basis: &CollocationBasis, n: usize, mesh: &[f64], u: &[f64]) -> f64 {
    let ntst = mesh.len() - 1;
    let h = |j: usize| mesh[j + 1] - mesh[j];
    let range: Vec<f64> = (0..n)
        .map(|c| {
            let (lo, hi) = u[c..]
                .iter()
                .step_by(n)
                .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), &v| {
                    (lo.min(v), hi.max(v))
                });
            hi - lo
        })
        .collect();
    // A state that hardly moves beside the others is not judged by its own range.
    let small = 1e-8 * range.iter().fold(0.0_f64, |a, &b| a.max(b));
    let (mut left, mut right) = (vec![0.0; n], vec![0.0; n]);
    mth_derivative(basis, n, mesh, u, ntst - 1, &mut left);
    let mut jumps = vec![0.0; ntst];
    for (j, jump) in jumps.iter_mut().enumerate() {
        mth_derivative(basis, n, mesh, u, j, &mut right);
        let mean = (h((j + ntst - 1) % ntst) + h(j)) / 2.0;
        for c in (0..n).filter(|&c| range[c] > small) {
            *jump = f64::max(*jump, (right[c] - left[c]).abs() / mean / range[c]);
        }
        left.copy_from_slice(&right);
    }
    let power = basis.m() as i32 + 1;
    (0..ntst).fold(0.0, |worst, j| {
        let jump = jumps[j].max(jumps[(j + 1) % ntst]);
        f64::max(worst, pc_ir::hostmath::powi(h(j), power) * jump)
    })
}

/// The new mesh for the orbit `u` on `mesh` (NEWMSH with the same N): the points where
/// the equidistribution function takes the values i / N of its range. `None` keeps the
/// mesh: when the derivatives are small, when the monitor is zero or not finite, or when
/// the new points are not strictly increasing. `periodic` selects the end rule of
/// [`equidistribution`].
pub(crate) fn new_mesh(
    basis: &CollocationBasis,
    n: usize,
    mesh: &[f64],
    u: &[f64],
    periodic: bool,
) -> Option<Vec<f64>> {
    if mesh.len() < 3 {
        return None;
    }
    let (eqf, deqf) = equidistribution(basis, n, mesh, u, periodic)?;
    equidistribute(mesh, &eqf, &deqf)
}

/// Adds to the monitor of interval j its mean slope over the same interval shifted back
/// by each delay (in units of the period). The rows at t read the orbit at t - d, so a
/// sharp part of the orbit asks for points where it is and, one delay later, where it is
/// read.
fn add_delayed(mesh: &[f64], eqf: &mut [f64], deqf: &mut [f64], delays: &[f64]) {
    let ntst = mesh.len() - 1;
    let (old, slope) = (eqf.to_vec(), deqf.to_vec());
    // The equidistribution function of the orbit alone at s, continued periodically.
    let at = |s: f64| {
        let turn = s.floor();
        let r = s - turn;
        let j = mesh.partition_point(|&m| m <= r).clamp(1, ntst) - 1;
        turn * old[ntst] + old[j] + slope[j] * (r - mesh[j])
    };
    for j in 0..ntst {
        let h = mesh[j + 1] - mesh[j];
        for d in delays {
            let back = d.rem_euclid(1.0);
            deqf[j] += ((at(mesh[j + 1] - back) - at(mesh[j] - back)) / h).max(0.0);
        }
        eqf[j + 1] = eqf[j] + h * deqf[j];
    }
}

/// [`new_mesh`] for a periodic orbit of a delay equation. The rows of such an orbit read it
/// at the delayed points too, so an interval can matter where the orbit itself is flat, and
/// the monitor, which reads only the orbit there, may give it no points. Where the mesh of
/// [`new_mesh`] has an interval longer than [`LONG_INTERVAL`] / N, the monitor of the places
/// where the orbit is read one delay later is added ([`add_delayed`]) and then the mean value
/// of the monitor everywhere, so no interval of the result is longer than 2 / N.
pub(crate) fn new_mesh_floored(
    basis: &CollocationBasis,
    n: usize,
    mesh: &[f64],
    u: &[f64],
    delays: &[f64],
) -> Option<Vec<f64>> {
    if mesh.len() < 3 {
        return None;
    }
    let ntst = mesh.len() - 1;
    let (mut eqf, mut deqf) = equidistribution(basis, n, mesh, u, true)?;
    let new = equidistribute(mesh, &eqf, &deqf)?;
    let long = LONG_INTERVAL / ntst as f64;
    if new.windows(2).all(|w| w[1] - w[0] <= long) {
        return Some(new);
    }
    add_delayed(mesh, &mut eqf, &mut deqf, delays);
    // The mesh runs from 0 to 1, so the total of the monitor is its mean value.
    let floor = eqf[ntst];
    for d in &mut deqf {
        *d += floor;
    }
    for (e, s) in eqf.iter_mut().zip(mesh) {
        *e += floor * (s - mesh[0]);
    }
    equidistribute(mesh, &eqf, &deqf)
}

/// The mesh with the same N on which the equidistribution function `eqf`, with the slopes
/// `deqf`, takes the values i / N of its range (NEWMSH).
fn equidistribute(mesh: &[f64], eqf: &[f64], deqf: &[f64]) -> Option<Vec<f64>> {
    let ntst = mesh.len() - 1;
    let total = eqf[ntst];
    if !(total.is_finite() && total > 0.0) {
        return None;
    }
    let dal = total / ntst as f64;
    let mut new = vec![0.0; ntst + 1];
    new[0] = mesh[0];
    let mut j = 1;
    for (j1, t) in new.iter_mut().enumerate().take(ntst).skip(1) {
        // The interval of the old mesh in which the equidistribution function reaches
        // j1 * dal. It exists because eqf ascends to total > j1 * dal.
        let uneq = j1 as f64 * dal;
        while j <= ntst && eqf[j] <= uneq {
            j += 1;
        }
        j -= 1;
        let (x1, x2) = (uneq - eqf[j], eqf[j + 1] - uneq);
        *t = if x1 <= x2 {
            mesh[j] + x1 / deqf[j]
        } else {
            // Rounds better when uneq is closer to eqf[j + 1].
            mesh[j + 1] - x2 / deqf[j]
        };
    }
    new[ntst] = mesh[ntst];
    let increasing = new.windows(2).all(|w| w[1] > w[0]);
    let finite = new.iter().all(|t| t.is_finite());
    (increasing && finite).then_some(new)
}

/// Interpolates `vals`, n values at each base point of `old` with the m of `basis`, onto
/// the base points of `new` with `new_m` points per interval (INTERP). Both meshes run
/// from 0 to 1, and as in INTERP their numbers of intervals may differ. `OutOfMemory`
/// (as `BadProblem`) when the result cannot be allocated.
pub(crate) fn interpolate(
    basis: &CollocationBasis,
    n: usize,
    old: &[f64],
    new: &[f64],
    new_m: usize,
    vals: &[f64],
) -> Result<Vec<f64>, EngineError> {
    let m = basis.m();
    let (old_n, new_n) = (old.len() - 1, new.len() - 1);
    let mut out = try_zeros(
        new_n
            .checked_mul(new_m)
            .and_then(|k| k.checked_add(1))
            .and_then(|k| k.checked_mul(n)),
    )?;
    let mut w = vec![0.0; m + 1];
    let mut j = 1;
    for j1 in 0..new_n {
        let dt = new[j1 + 1] - new[j1];
        for i in 0..new_m {
            let z = new[j1] + i as f64 * dt / new_m as f64;
            while j <= old_n && old[j] <= z {
                j += 1;
            }
            j = (j - 1).min(old_n - 1);
            basis.values((z - old[j]) / (old[j + 1] - old[j]), &mut w);
            let at = (j1 * new_m + i) * n;
            for c in 0..n {
                out[at + c] = (0..=m).map(|l| w[l] * vals[(j * m + l) * n + c]).sum();
            }
        }
    }
    let (last, old_last) = (new_n * new_m * n, old_n * m * n);
    out[last..last + n].copy_from_slice(&vals[old_last..old_last + n]);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The orbit at the base points of `mesh` for a function of tau.
    fn sample(basis: &CollocationBasis, mesh: &[f64], f: impl Fn(f64) -> f64) -> Vec<f64> {
        let m = basis.m();
        let mut u = Vec::new();
        for j in 0..mesh.len() - 1 {
            for i in 0..m {
                let h = mesh[j + 1] - mesh[j];
                u.push(f(mesh[j] + h * i as f64 / m as f64));
            }
        }
        u.push(f(mesh[mesh.len() - 1]));
        u
    }

    fn uniform(ntst: usize) -> Vec<f64> {
        (0..=ntst).map(|j| j as f64 / ntst as f64).collect()
    }

    #[test]
    fn interpolation_reproduces_polynomials_of_degree_m() {
        let basis = CollocationBasis::new(3).unwrap();
        let old = uniform(5);
        let new = [0.0, 0.1, 0.35, 0.4, 0.8, 1.0];
        let f = |t: f64| 2.0 - t + 3.0 * t * t - 4.0 * t.powi(3);
        let u = interpolate(&basis, 1, &old, &new, 3, &sample(&basis, &old, f)).unwrap();
        for (a, b) in u.iter().zip(sample(&basis, &new, f)) {
            assert!((a - b).abs() <= 1e-13, "{a} {b}");
        }
    }

    /// The PD switch interpolates onto a mesh with other N and m.
    #[test]
    fn interpolation_changes_the_number_of_intervals_and_points() {
        let (b3, b4) = (
            CollocationBasis::new(3).unwrap(),
            CollocationBasis::new(4).unwrap(),
        );
        let old = uniform(5);
        let new = [0.0, 0.05, 0.2, 0.35, 0.5, 0.6, 0.9, 1.0];
        let f = |t: f64| 1.0 + 2.0 * t - 5.0 * t * t + 3.0 * t.powi(3);
        let u = interpolate(&b3, 1, &old, &new, 4, &sample(&b3, &old, f)).unwrap();
        let want = sample(&b4, &new, f);
        assert_eq!(u.len(), want.len());
        for (a, b) in u.iter().zip(want) {
            assert!((a - b).abs() <= 1e-13, "{a} {b}");
        }
    }

    #[test]
    fn small_derivatives_keep_the_mesh() {
        let basis = CollocationBasis::new(4).unwrap();
        let mesh = uniform(8);
        let u = sample(&basis, &mesh, |t| 1.0 + 0.1 * t);
        assert_eq!(new_mesh(&basis, 1, &mesh, &u, true), None);
    }

    /// A steep front at tau = 0.5 pulls mesh points towards it.
    #[test]
    fn mesh_points_move_to_a_steep_front() {
        let basis = CollocationBasis::new(4).unwrap();
        let mesh = uniform(20);
        let f = |t: f64| ((t - 0.5) / 0.02).tanh();
        let u = sample(&basis, &mesh, f);
        let new = new_mesh(&basis, 1, &mesh, &u, true).unwrap();
        assert_eq!((new[0], new[20]), (0.0, 1.0));
        assert!(new.windows(2).all(|w| w[1] > w[0]));
        let near = |m: &[f64]| m.iter().filter(|t| (*t - 0.5).abs() < 0.1).count();
        assert!(near(&new) > near(&mesh), "{new:?}");
    }

    /// Without periodicity the last slope repeats the jump between intervals N - 2 and
    /// N - 1, over the length of interval N - 1.
    #[test]
    fn non_periodic_end_rule() {
        let basis = CollocationBasis::new(3).unwrap();
        let mesh = [0.0, 0.1, 0.3, 0.45, 0.7, 1.0];
        let f = |t: f64| (3.0 * t).exp() + (t - 0.4).powi(5);
        let u = sample(&basis, &mesh, f);
        let (_, deqf) = equidistribution(&basis, 1, &mesh, &u, false).unwrap();
        let (_, deqf_p) = equidistribution(&basis, 1, &mesh, &u, true).unwrap();
        let ntst = mesh.len() - 1;
        let (mut a, mut b) = ([0.0], [0.0]);
        mth_derivative(&basis, 1, &mesh, &u, ntst - 2, &mut a);
        mth_derivative(&basis, 1, &mesh, &u, ntst - 1, &mut b);
        let want = ((a[0] - b[0]) / (mesh[ntst] - mesh[ntst - 1]))
            .abs()
            .powf(0.25);
        assert!(
            (deqf[ntst - 1] - want).abs() <= 1e-12 * want,
            "{} {want}",
            deqf[ntst - 1]
        );
        // The interior slopes do not depend on the end rule.
        for j in 0..ntst - 1 {
            assert_eq!(deqf[j], deqf_p[j]);
        }
    }

    /// Where the monitor leaves a long flat stretch, the floor keeps every interval at most
    /// 2 / N, and a mesh without a long interval stays that of [`new_mesh`].
    #[test]
    fn the_floor_acts_only_on_a_long_interval() {
        let basis = CollocationBasis::new(4).unwrap();
        let mesh = uniform(20);
        let longest = |m: &[f64]| m.windows(2).map(|w| w[1] - w[0]).fold(0.0, f64::max) * 20.0;
        let u = sample(&basis, &mesh, |t| ((t - 0.5) / 0.02).tanh());
        let plain = new_mesh(&basis, 1, &mesh, &u, true).unwrap();
        let floored = new_mesh_floored(&basis, 1, &mesh, &u, &[]).unwrap();
        assert!(longest(&plain) > LONG_INTERVAL, "{:?}", longest(&plain));
        assert!(longest(&floored) <= 2.0 + 1e-12, "{:?}", longest(&floored));
        let u = sample(&basis, &mesh, |t| (2.0 * std::f64::consts::PI * t).sin());
        let plain = new_mesh(&basis, 1, &mesh, &u, true).unwrap();
        assert!(longest(&plain) <= LONG_INTERVAL);
        assert_eq!(new_mesh_floored(&basis, 1, &mesh, &u, &[]), Some(plain));
    }

    /// The periodic rule sees a jump across tau = 1 that an orbit with different ends does
    /// not have, and crowds the last interval; the non-periodic rule does not.
    #[test]
    fn non_periodic_mesh_ignores_the_wrap() {
        let basis = CollocationBasis::new(4).unwrap();
        let mesh = uniform(10);
        let u = sample(&basis, &mesh, |t| t.powi(5));
        let p = new_mesh(&basis, 1, &mesh, &u, true).unwrap();
        let q = new_mesh(&basis, 1, &mesh, &u, false).unwrap();
        assert_eq!((q[0], q[10]), (0.0, 1.0));
        assert!(q.windows(2).all(|w| w[1] > w[0]));
        assert!(q[10] - q[9] > p[10] - p[9], "{p:?} {q:?}");
    }
}
