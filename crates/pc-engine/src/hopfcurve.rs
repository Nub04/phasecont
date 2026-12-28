//! The Hopf curve: equilibria with a pair of eigenvalues `+-i omega`, followed in two
//! parameters.
//!
//! Unknowns `x = (u, a1, kappa, a2)` (n + 3 values) with `kappa = omega^2`, equations `F = 0`
//! and a two-component bordered function `g` of `M = A^2 + kappa I`. At a Hopf point `M` has the
//! eigenvalue 0 on the real eigenplane `E` of the pair, and on `E` it acts as `a I + b J`
//! with `J` the rotation by 90 degrees (`A|E = mu I + omega J`, so `a = mu^2 - omega^2 + kappa`
//! and `b = 2 mu omega`). The bordered system
//!
//! ```text
//! [[M, W], [Vᵀ, 0]] [[X], [G]] = [[0], [I]]      (V, W: n by 2, G: 2 by 2)
//! ```
//!
//! then has `G e1 = 0` exactly when `M|E = 0`, that is `mu = 0` and `kappa = omega^2`. The two
//! equations are `g11 = G[0,0]` and `g21 = G[1,0]`. This is the minimally extended system for
//! a nullity-2 matrix of Govaerts (Numerical Methods for Bifurcations of Dynamical
//! Equilibria, SIAM 2000, Sec. 5.6; Kuznetsov, NBA Lecture 3, 2011) with the second column of
//! `G` left out. The gradient follows from `G_z = -Yᵀ M_z X e1` with
//! `[[Mᵀ, V], [Wᵀ, 0]] [[Y], [H]] = [[0], [I]]`, `M_z = A_z A + A A_z` for the state and the
//! parameters and `M_kappa = I`. The zero set of `g` does not depend on the borders, so
//! they are replaced at each evaluation of the codim-2 tests by an orthonormal basis of the
//! columns of `X` and `Y`; `VᵀX = I` keeps their orientation continuous.
//!
//! The unknown that is continued is `k = kappa / S`, and the two equations are `g / S`, where
//! `S` is a power of two fixed at the start: the largest one up to `kappa` there when that is
//! at least 2^10, and 1 below. Without it `kappa = omega^2` and `g` carry the square of the
//! time unit, so at large `omega` their rounding error is above the tolerances and `kappa`
//! alone makes the arclength. The bordered system is solved with `M / S`, which gives the
//! same `X` and `Y` and `G / S`. Points and their tangents are reported in `kappa`; the
//! step length `h` is measured in `k`. With `S = 1` every number is that of the unscaled
//! system.
//!
//! On a curve `Point.u` is `(state, a1, kappa)` and `Point.alpha` is `a2`; `Options::bounds`
//! apply to `a2`.
//!
//! Codim-2 tests along the curve (`Point.codim2`, in this order):
//! * `GH`, Bautin: the first Lyapunov coefficient `l1` at `omega = sqrt(kappa)`; NaN for
//!   `kappa <= 0`.
//! * `BT`, Bogdanov-Takens: `kappa`. It changes sign where `omega` goes through 0, which is
//!   where the Hopf curve meets the neutral saddle curve at a BT point.
//! * `ZH`, zero-Hopf: the product of the real parts of the eigenvalues outside the critical
//!   pair. A real eigenvalue crossing zero changes its sign; it is labeled only if the
//!   eigenvalue closest to the imaginary axis outside the pair is real.
//! * `HH`, Hopf-Hopf: `psi_h` of the eigenvalues outside the critical pair, labeled only if
//!   that zero is a conjugate pair (`classify_h_zero`).

use crate::branch::{Branch, Extras, Options, Point, SpecialPoint, StopReason};
use crate::codim2::{BT_NORMALIZATION, bt_coefficients, real_zero_sums};
use crate::curve2::{
    BorderedCache, CurveSetup, Model2, Watch, balanced, dot, norm, start_tangent_in_any_units,
    swap_halves,
};
use crate::ep::rounding_warning;
use crate::error::{EngineError, keep_call_limit, note_missing};
use crate::locate::{POLE_TOL, detect_tests, distance, on_step};
use crate::model::ModelEval;
use crate::normal::{
    GH_NORMALIZATION, double_hopf_at, first_lyapunov_sized, note_zero_hopf, second_lyapunov_at,
    store_double_hopf, store_zero_hopf, zero_hopf_at,
};
use crate::palc::{Corrected, classify, correct, run_branch, tangent_or_kernel};
use crate::problem::Problem;
use crate::tests_fn;
use crate::tests_fn::{
    HopfZero, classify_h_zero, classify_h_zero_without, critical_pair, psi_h, psi_h_without,
};
use pc_linalg::{Lu, eigenvalues, null_left, null_right};
use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, Ordering};

/// The index of `GH` among the codim-2 tests of the curve.
const GH: usize = 0;

/// Codim-2 labels of the Hopf curve, in the order of `Point.codim2`.
pub const HOPF_CURVE_LABELS: [&str; 4] = ["GH", "BT", "ZH", "HH"];

/// Relative size of the imaginary part below which an eigenvalue counts as real.
const REAL_TOL: f64 = 1e-8;

/// `a b` for n by n column-major matrices.
pub(crate) fn matmul(a: &[f64], b: &[f64], n: usize) -> Vec<f64> {
    let mut c = vec![0.0; n * n];
    for j in 0..n {
        for k in 0..n {
            let bkj = b[k + n * j];
            for i in 0..n {
                c[i + n * j] += a[i + n * k] * bkj;
            }
        }
    }
    c
}

/// `a v` for an n by n column-major `a`.
pub(crate) fn matvec(a: &[f64], n: usize, v: &[f64]) -> Vec<f64> {
    let mut out = vec![0.0; n];
    for (j, vj) in v.iter().enumerate() {
        for i in 0..n {
            out[i] += a[i + n * j] * vj;
        }
    }
    out
}

/// `aᵀ v` for an n by n column-major `a`.
pub(crate) fn matvec_t(a: &[f64], n: usize, v: &[f64]) -> Vec<f64> {
    (0..n).map(|j| dot(&a[n * j..n * (j + 1)], v)).collect()
}

/// `A^2 + kappa I` for the n by n column-major `a`.
fn m_matrix(a: &[f64], n: usize, kappa: f64) -> Vec<f64> {
    let mut m = matmul(a, a, n);
    for i in 0..n {
        m[i + n * i] += kappa;
    }
    m
}

/// Orthonormalizes the two columns of the n by 2 column-major `c` (Gram-Schmidt), keeping the
/// first column's direction. `curve` names the curve in the error texts.
pub(crate) fn orthonormalize(c: &[f64], n: usize, curve: &str) -> Result<Vec<f64>, EngineError> {
    let (c0, c1) = (&c[..n], &c[n..]);
    let n0 = norm(c0);
    if !(n0.is_finite() && n0 > 0.0) {
        return Err(EngineError::Singular(format!(
            "the border vectors of the {curve} curve"
        )));
    }
    let v0: Vec<f64> = c0.iter().map(|x| x / n0).collect();
    let d = dot(&v0, c1);
    let r: Vec<f64> = c1.iter().zip(&v0).map(|(x, y)| x - d * y).collect();
    let n1 = norm(&r);
    if !(n1.is_finite() && n1 > 0.0) {
        return Err(EngineError::Singular(format!(
            "the border vectors of the {curve} curve are parallel"
        )));
    }
    let mut out = v0;
    out.extend(r.iter().map(|x| x / n1));
    Ok(out)
}

/// The eigenvalues outside the critical pair.
fn outside_pair(eigs: &[(f64, f64)]) -> Vec<(f64, f64)> {
    let Some((i, j)) = critical_pair(eigs) else {
        return Vec::new();
    };
    eigs.iter()
        .enumerate()
        .filter(|&(k, _)| k != i && k != j)
        .map(|(_, &e)| e)
        .collect()
}

/// The frequency of the second critical pair at a double-Hopf point whose curve pair has
/// frequency `wc`: of the upper-half-plane eigenvalues, drop the one nearest `wc` and take
/// the imaginary part of the one closest to the imaginary axis.
fn second_frequency(eigs: &[(f64, f64)], wc: f64) -> Option<f64> {
    let upper: Vec<(f64, f64)> = eigs
        .iter()
        .copied()
        .filter(|e| e.1 > REAL_TOL * 1.0_f64.max(e.0.hypot(e.1)))
        .collect();
    let (k, _) = upper
        .iter()
        .enumerate()
        .min_by(|a, b| (a.1.1 - wc).abs().total_cmp(&(b.1.1 - wc).abs()))?;
    upper
        .iter()
        .enumerate()
        .filter(|&(i, _)| i != k)
        .min_by(|a, b| a.1.0.abs().total_cmp(&b.1.0.abs()))
        .map(|(_, e)| e.1)
}

/// The eigenvalue closest to the imaginary axis is real.
fn nearest_axis_is_real(rest: &[(f64, f64)]) -> bool {
    rest.iter()
        .min_by(|a, b| a.0.abs().total_cmp(&b.0.abs()))
        .is_some_and(|e| e.1.abs() <= REAL_TOL * 1.0_f64.max(e.0.hypot(e.1)))
}

/// `ZH` test: the sign of the product of the real parts of `rest` times the smallest
/// `|Re l| / max(1, |l|)` over `rest`, the construction of `psi_h`. It has the zeros and the
/// sign of the plain product but stays within [-1, 1], so a large model can neither overflow
/// it to inf nor underflow it to a false zero. NaN if `rest` is empty or not finite.
fn zh_test(rest: &[(f64, f64)]) -> f64 {
    if rest.is_empty() || rest.iter().any(|&(r, i)| !r.is_finite() || !i.is_finite()) {
        return f64::NAN;
    }
    let mut negative = false;
    let mut smin = f64::INFINITY;
    for &(r, i) in rest {
        if r == 0.0 {
            return 0.0;
        }
        negative ^= r < 0.0;
        smin = smin.min(r.abs() / 1.0_f64.max(r.hypot(i)));
    }
    if negative { -smin } else { smin }
}

/// The label of codim-2 test `i` at a zero, or `None` for a zero that is no bifurcation.
fn label_for(i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
    match i {
        2 => nearest_axis_is_real(&outside_pair(eigs)).then_some("ZH"),
        3 => (classify_h_zero(&outside_pair(eigs)) == HopfZero::Hopf).then_some("HH"),
        _ => HOPF_CURVE_LABELS.get(i).copied(),
    }
}

/// Along a Hopf curve `l1` is zero to rounding when it is at most this many times `eps` times
/// the size of the terms that make it (SPEC section 6, "`l1` along a Hopf curve"). The rule of
/// the coefficients at one point uses `ZERO_ULPS` = 1024; here a value inside the bound only
/// means that its sign is not read, so the bound stays close to the noise. Measured on models
/// on which `l1 = 0` (units of states and time from 1e-6 to 1e6, cancelling terms up to 1e7):
/// `|l1|` at most 8.5 times `eps` times the size.
const L1_ZERO_ULPS: f64 = 32.0;

/// The values of `l1` of a run that are zero to rounding, by their bits.
#[derive(Default)]
pub(crate) struct L1Noise(HashSet<u64>);

impl L1Noise {
    /// `l1` itself, noted when it is zero to rounding for terms of the size `size`.
    pub(crate) fn note(&mut self, l1: f64, size: f64) -> f64 {
        if size.is_finite() && l1.abs() <= L1_ZERO_ULPS * f64::EPSILON * size {
            self.0.insert(l1.to_bits());
        }
        l1
    }

    /// Whether `a` and `b` are both noted.
    pub(crate) fn both(&self, a: f64, b: f64) -> bool {
        self.0.contains(&a.to_bits()) && self.0.contains(&b.to_bits())
    }
}

/// What `l1` is at a point of a Hopf curve, one bit each; 0 where it has no value.
const L1_NEGATIVE: u8 = 1;
const L1_POSITIVE: u8 = 2;
const L1_NOISE: u8 = 4;

/// The class of `l1`, the codim-2 value `gh`, at every point.
pub(crate) fn l1_classes(points: &[Point], gh: usize, noise: &L1Noise) -> Vec<u8> {
    points
        .iter()
        .map(|p| match p.codim2.get(gh) {
            Some(&l) if noise.both(l, l) => L1_NOISE,
            Some(&l) if l < 0.0 => L1_NEGATIVE,
            Some(&l) if l > 0.0 => L1_POSITIVE,
            _ => 0,
        })
        .collect()
}

const FLAT_GH: &str = "the first Lyapunov coefficient cannot be told from rounding at any point of \
     this curve, so no GH point can be placed on it; where it should not be zero, write the model \
     in coordinates in which its terms are smaller";

/// At a ZH point `l1` has a pole, so the sign change there is no GH point and the failed
/// location of one says nothing to the user (SPEC section 6).
pub(crate) fn drop_pole_warnings(branch: &mut Branch) {
    let Branch {
        specials, warnings, ..
    } = branch;
    for s in specials.iter().filter(|s| s.label == "ZH" && s.index > 0) {
        let pole = format!(
            "could not locate GH between points {} and {}",
            s.index - 1,
            s.index
        );
        warnings.retain(|w| *w != pole);
    }
}

/// Settles the `GH` points where `l1` is zero to rounding (SPEC section 6). A curve on which
/// every value is such has no `GH` point and one warning. On any other curve every sign
/// change of the computed `l1` is a `GH` point: the run does not look for one between two
/// values that are zero to rounding, so those are located here by the sign of `l1`. Where a
/// stretch of such values does not hold exactly one point between a negative and a positive
/// value, the run says that the points placed there can be rounding noise. `class` is
/// `l1_classes` of the points, and `gh` the codim-2 index of `l1`.
pub(crate) fn settle_gh(
    p: &mut dyn Problem,
    gh: usize,
    class: &[u8],
    branch: &mut Branch,
    opts: &Options,
    cancel: &AtomicBool,
) {
    let seen = class.iter().fold(0, |all, c| all | c);
    if seen & L1_NOISE == 0 || cancel.load(Ordering::Relaxed) {
        return;
    }
    let n = class.len();
    if seen == L1_NOISE && n > 2 {
        branch.specials.retain(|s| s.label != "GH");
        branch.warnings.retain(|w| !about_gh_step(w, 0, n));
        branch.warnings.push(FLAT_GH.to_string());
        return;
    }
    let mut said = false;
    let mut end = 0;
    while let Some(first) = (end..n).find(|&i| class[i] == L1_NOISE) {
        end = (first..n).find(|&i| class[i] != L1_NOISE).unwrap_or(n);
        let left = first.checked_sub(1).filter(|&j| class[j] != 0);
        let right = (end < n && class[end] != 0).then_some(end);
        // The special points of the steps from point `lo` to point `hi`.
        let (lo, hi) = (first.saturating_sub(1), end.min(n - 1));
        let within = |s: &SpecialPoint, a: usize, b: usize| s.index > a && s.index <= b;
        // The last point with a sign, and the next one of the other sign.
        let l1 = |i: usize| branch.points[i].codim2[gh];
        let mut last = None::<usize>;
        let mut changes = Vec::new();
        for i in (lo..=hi).filter(|&i| l1(i).is_finite() && l1(i) != 0.0) {
            if let Some(a) = last
                && (l1(a) < 0.0) != (l1(i) < 0.0)
            {
                changes.push((a, i));
            }
            last = Some(i);
        }
        for (a, b) in changes {
            // The sign change over a ZH point is the pole of l1.
            if (branch.specials.iter()).any(|s| s.label == "ZH" && within(s, a, b)) {
                continue;
            }
            branch.warnings.retain(|w| !about_gh_step(w, a, b));
            if (branch.specials.iter()).any(|s| s.label == "GH" && within(s, a, b)) {
                continue;
            }
            match gh_between(p, gh, &branch.points, (a, b), opts, cancel) {
                Ok((index, point)) => {
                    let at = branch.specials.iter().position(|s| s.index > index);
                    let sp = SpecialPoint {
                        label: "GH".to_string(),
                        index,
                        point,
                        extras: Extras::default(),
                    };
                    branch
                        .specials
                        .insert(at.unwrap_or(branch.specials.len()), sp);
                }
                Err(stop) => return end_search(branch, stop),
            }
        }
        let found = (branch.specials.iter())
            .filter(|s| s.label == "GH" && within(s, lo, hi))
            .count();
        let one = found == 1 && left.is_some() && right.is_some() && class[lo] != class[hi];
        if found > 0 && !one && !said {
            said = true;
            branch.warnings.push(format!(
                "the first Lyapunov coefficient cannot be told from rounding between points {lo} and \
                 {hi}: the GH points placed there \
                 can be rounding noise"
            ));
        }
    }
}

/// Ends the branch as a search after the run ended.
fn end_search(branch: &mut Branch, stop: StopReason) {
    match stop {
        StopReason::Error(e) => branch.end_with_error(e),
        other => branch.stop = other,
    }
}

/// Whether `w` is the warning of a failed `GH` search on one of the steps from `j` to `k`.
fn about_gh_step(w: &str, j: usize, k: usize) -> bool {
    let rest = w
        .strip_prefix("could not locate GH between points ")
        .or_else(|| w.strip_prefix("the search for GH between points "));
    rest.and_then(|r| r.split(' ').next()?.parse::<usize>().ok())
        .is_some_and(|i| i >= j && i < k)
}

/// The point of the curve the part `s` of the step of length `h` from `from` to `to`, with its
/// test values; `None` where the corrector or an evaluation fails, or the point does not lie
/// on the step (`on_step`).
fn point_on_step(
    p: &mut dyn Problem,
    (from, to): (&Point, &Point),
    (s, h): (f64, f64),
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<Option<Point>, StopReason> {
    let v = &from.tangent;
    let xk: Vec<f64> = from.u.iter().copied().chain([from.alpha]).collect();
    let start = xk.iter().zip(v).map(|(x, d)| x + s * h * d).collect();
    let (x, iters) = match correct(p, &xk, v, s * h, start, opts, cancel) {
        Corrected::Done { x, iters } => (x, iters),
        Corrected::Stop(StopReason::Cancelled) => return Err(StopReason::Cancelled),
        Corrected::Stop(r @ StopReason::Error(EngineError::CallLimit(_))) => return Err(r),
        Corrected::Failed | Corrected::Stop(_) => return Ok(None),
    };
    let reach = distance(&xk, to.u.iter().copied().chain([to.alpha]));
    if !on_step(&x, &xk, v, reach, opts.tol_x) {
        return Ok(None);
    }
    let mut unused = Vec::new();
    let built = tangent_or_kernel(p, &x, v)
        .and_then(|(t, d)| tests_fn::evaluate(p, &x, &t, d, opts, &mut unused).map(|r| (t, r)));
    let (tangent, r) = match built {
        Ok(found) => found,
        Err(e) if e.is_call_limit() || e == EngineError::Cancelled => return Err(classify(e)),
        Err(_) => return Ok(None),
    };
    let n = x.len() - 1;
    Ok(Some(Point {
        u: x[..n].to_vec(),
        alpha: x[n],
        tangent,
        eigenvalues: r.eigenvalues,
        tests: r.tests,
        codim2: r.codim2,
        h: s * h,
        newton_iters: iters,
        mesh: p.mesh(),
    }))
}

/// Makes the problem keep the vectors of `from`, where it keeps those of the last evaluation.
fn borders_of(p: &mut dyn Problem, from: &Point) -> Result<(), StopReason> {
    let xk: Vec<f64> = from.u.iter().copied().chain([from.alpha]).collect();
    p.codim2_tests(&xk, &from.tangent, &from.eigenvalues)
        .map(drop)
        .map_err(classify)
}

/// The zero of `l1` between the points `j` and `k`, where it has opposite signs and every
/// value between them is zero to rounding: the step where the computed sign changes, then
/// bisection on it. Only the sign is read, so the point is as good as the rounding of `l1`
/// allows. Returns the index of the special point and the point.
fn gh_between(
    p: &mut dyn Problem,
    gh: usize,
    points: &[Point],
    (j, k): (usize, usize),
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<(usize, Point), StopReason> {
    let negative = points[j].codim2[gh] < 0.0;
    let (mut lo, mut hi) = (j, k);
    while hi - lo > 1 {
        let mid = (lo + hi) / 2;
        let l = points[mid].codim2[gh];
        if l == 0.0 {
            return Ok((mid, points[mid].clone()));
        }
        if (l < 0.0) == negative {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    let (from, h) = (&points[lo], points[hi].h);
    borders_of(p, from)?;
    let (mut a, mut b) = (0.0, 1.0);
    let mut best = points[hi].clone();
    for _ in 0..opts.max_locate {
        if b - a <= 1e-12 {
            break;
        }
        let s = 0.5 * (a + b);
        let Some(point) = point_on_step(p, (from, &points[hi]), (s, h), opts, cancel)? else {
            break;
        };
        let l = point.codim2[gh];
        if l.is_nan() {
            break;
        }
        best = point;
        if l == 0.0 {
            break;
        }
        if (l < 0.0) == negative {
            a = s;
        } else {
            b = s;
        }
    }
    Ok((hi, best))
}

/// The sign of the determinant that passes zero at a `ZH` point, on one step, from the
/// point of the curve and its eigenvalues.
type StepSign = dyn Fn(&[f64], &[(f64, f64)]) -> f64;

/// `l1 r` in place of `l1`, where `r` has the sign change of a `ZH` point. `l1` holds the
/// inverse of `A` (on a delay curve of `Delta(0)`) once, so it has a simple pole where the
/// determinant passes zero, and its product with the determinant is continuous there (SPEC
/// section 6, "`GH` beside a zero-Hopf point").
struct PoleFree<'a> {
    inner: &'a mut dyn Problem,
    gh: usize,
    r: &'a StepSign,
}

impl Problem for PoleFree<'_> {
    fn dim(&self) -> usize {
        self.inner.dim()
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.inner.residual(x, out)
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.inner.jacobian(x, out)
    }

    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        self.inner.state_jacobian(x)
    }

    fn ep_tests(&self) -> bool {
        self.inner.ep_tests()
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        self.inner.codim2_labels()
    }

    fn codim2_tests(
        &mut self,
        x: &[f64],
        tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        let mut tests = self.inner.codim2_tests(x, tangent, eigs)?;
        tests[self.gh] *= (self.r)(&tests, eigs);
        Ok(tests)
    }
}

/// `r` of `PoleFree` on one step, from the codim-2 values and the eigenvalues of a point.
pub(crate) type OnStep = Box<StepSign>;

/// Whether `l1` has a pole at the `ZH` point at the part `zh` of the step of length `h` from
/// `from`. With a pole `l1 r` is `c r + e` beside that point, with the residue `e` not 0;
/// without one, where the real direction does not act on the pair, `e` is 0, `l1` keeps its
/// sign and `r` alone changes its sign. `c` and `e` are taken from the two points at a
/// distance on either side, and a pole shows where `e` is above `POLE_TOL` times `c r` there.
/// The points are moved apart until both have a value of `l1` and `r` has opposite signs on
/// them: a delay equation has no `l1` where `Delta(0)` is nearly singular.
fn pole_shows(
    p: &mut dyn Problem,
    gh: usize,
    (from, to): (&Point, &Point),
    zh: f64,
    r: &StepSign,
    opts: &Options,
    cancel: &AtomicBool,
) -> Result<bool, StopReason> {
    borders_of(p, from)?;
    let h = to.h;
    for apart in [1e-6, 1e-5, 1e-4] {
        let Some(a) = point_on_step(p, (from, to), (zh - apart, h), opts, cancel)? else {
            break;
        };
        let Some(b) = point_on_step(p, (from, to), (zh + apart, h), opts, cancel)? else {
            break;
        };
        let (ra, rb) = (r(&a.codim2, &a.eigenvalues), r(&b.codim2, &b.eigenvalues));
        let (qa, qb) = (a.codim2[gh] * ra, b.codim2[gh] * rb);
        if ra * rb < 0.0 && qa.is_finite() && qb.is_finite() {
            let c = (qa - qb) / (ra - rb);
            let residue = qa - c * ra;
            return Ok(residue.abs() > POLE_TOL * (c * ra).abs().max((c * rb).abs()));
        }
    }
    Ok(false)
}

/// Finds the `GH` points that share a step with a `ZH` point, where `l1` keeps its sign: the
/// pole and a zero of `l1` in one step leave no sign change. `l1 r` then changes sign, where
/// `r_from(p)` gives `r` on the step that starts at the point `p`. A step on which `l1`
/// itself changes sign is left to the search on `l1`, and a `ZH` point at which `l1` has no
/// pole (`pole_shows`) is left alone. A search that fails, as beside a second pole of `l1`
/// (a 1:2 resonance), leaves the warning that `GH` could not be located.
pub(crate) fn gh_beside_pole(
    p: &mut dyn Problem,
    gh: usize,
    class: &[u8],
    r_from: &dyn Fn(&Point) -> OnStep,
    branch: &mut Branch,
    opts: &Options,
    cancel: &AtomicBool,
) {
    let steps: Vec<(usize, Point)> = branch
        .specials
        .iter()
        .filter(|s| s.label == "ZH" && s.index > 0)
        .map(|s| (s.index, s.point.clone()))
        .collect();
    for (index, zh) in steps {
        let k = index - 1;
        let signed = |i: usize| class[i] & (L1_NEGATIVE | L1_POSITIVE);
        if signed(k) == 0
            || signed(k) != signed(index)
            || branch
                .specials
                .iter()
                .any(|s| s.label == "GH" && s.index == index)
        {
            continue;
        }
        let r = r_from(&branch.points[k]);
        let ends = [&branch.points[k], &branch.points[index]].map(|p| {
            let mut q = p.clone();
            q.codim2[gh] *= r(&q.codim2, &q.eigenvalues);
            q
        });
        let (a, b) = (ends[0].codim2[gh], ends[1].codim2[gh]);
        if !((a < 0.0 && b > 0.0) || (a > 0.0 && b < 0.0)) {
            continue;
        }
        let from = &branch.points[k];
        let h = branch.points[index].h;
        let ends_of_step = (from, &branch.points[index]);
        match pole_shows(p, gh, ends_of_step, along(from, &zh) / h, &*r, opts, cancel) {
            Ok(true) => {}
            Ok(false) => continue,
            Err(stop) => return end_search(branch, stop),
        }
        let xk: Vec<f64> = from.u.iter().copied().chain([from.alpha]).collect();
        // A problem that keeps vectors of the last evaluation takes those of this step.
        if let Err(stop) = borders_of(p, from) {
            return end_search(branch, stop);
        }
        let (mut warnings, mut found) = (Vec::new(), Vec::new());
        let searched = detect_tests(
            &mut PoleFree {
                inner: &mut *p,
                gh,
                r: &*r,
            },
            &xk,
            &from.tangent,
            h,
            &ends,
            opts,
            cancel,
            &mut warnings,
            &mut found,
            1 << (3 + gh),
        );
        if let Err(stop) = searched {
            return end_search(branch, stop);
        }
        let Some(mut sp) = found.into_iter().next() else {
            branch.warnings.push(format!(
                "could not locate GH between points {k} and {index}"
            ));
            continue;
        };
        // The point carries l1 and not the product.
        let x: Vec<f64> = sp.point.u.iter().copied().chain([sp.point.alpha]).collect();
        match p.codim2_tests(&x, &sp.point.tangent, &sp.point.eigenvalues) {
            Ok(tests) => sp.point.codim2 = tests,
            Err(e) => return branch.end_with_error(e),
        }
        sp.index = index;
        // Before the ZH point of the step when it lies before it.
        let from = &branch.points[k];
        let at = branch
            .specials
            .iter()
            .position(|s| {
                s.index > index
                    || (s.index == index && along(from, &s.point) > along(from, &sp.point))
            })
            .unwrap_or(branch.specials.len());
        branch.specials.insert(at, sp);
    }
}

/// How far `p` lies from `from` along the tangent of `from`.
fn along(from: &Point, p: &Point) -> f64 {
    let x = p.u.iter().copied().chain([p.alpha]);
    x.zip(from.u.iter().copied().chain([from.alpha]))
        .zip(&from.tangent)
        .map(|((a, b), v)| (a - b) * v)
        .sum::<f64>()
}

/// The smallest `kappa` at the start that is scaled.
const KAPPA_SCALE_MIN: f64 = 1024.0;

/// `S` of the module comment for the value of `kappa` at the start.
fn kappa_scale(kappa: f64) -> f64 {
    if kappa >= KAPPA_SCALE_MIN && kappa.is_finite() {
        // The power of two with the exponent of kappa.
        f64::from_bits(kappa.to_bits() & (0x7ff << 52))
    } else {
        1.0
    }
}

/// `M / S` for `M = A^2 + kappa I` and `kappa = k S`.
fn scaled_m(a: &[f64], n: usize, k: f64, scale: f64) -> Vec<f64> {
    let mut m = m_matrix(a, n, k * scale);
    let inv = scale.recip();
    for v in &mut m {
        *v *= inv;
    }
    m
}

/// Turns the entry `k = kappa / S` of a point, and of its tangent, into `kappa`. The tangent
/// keeps unit length. Nothing changes for `S = 1`.
fn to_kappa(point: &mut Point, scale: f64) {
    if scale == 1.0 {
        return;
    }
    let Some(k) = point.u.len().checked_sub(1) else {
        return;
    };
    point.u[k] *= scale;
    if let Some(t) = point.tangent.get_mut(k) {
        *t *= scale;
        let len = norm(&point.tangent);
        for t in &mut point.tangent {
            *t /= len;
        }
    }
}

/// `F = 0, g = 0` over a model with two free parameters.
pub struct HopfCurveProblem<'a> {
    m: Model2<'a>,
    /// n by 2, column-major.
    v_b: Vec<f64>,
    /// n by 2, column-major.
    w_b: Vec<f64>,
    /// The starting unknown `(u, a1, kappa / S, a2)`.
    x0: Vec<f64>,
    /// `S` of the module comment.
    scale: f64,
    /// `A` and the bordered LU at the x of the last `residual`, for the next `jacobian`.
    cache: Option<BorderedCache>,
    /// The GH values that are rounding noise.
    gh_noise: L1Noise,
    /// The points that miss an equation, for the warning about units.
    watch: Watch,
}

impl<'a> HopfCurveProblem<'a> {
    /// Checks the setup, takes `kappa` from the critical eigenvalue pair at the start and the
    /// borders from the null spaces of `A^2 + kappa I` there.
    pub fn new(
        model: &'a mut dyn ModelEval,
        setup: &CurveSetup,
    ) -> Result<HopfCurveProblem<'a>, EngineError> {
        let mut m = Model2::new(model, setup)?;
        let n = m.n;
        if n < 2 {
            return Err(EngineError::BadProblem(
                "a Hopf curve needs at least two state variables".into(),
            ));
        }
        let s = setup.start();
        m.set(&s);
        let a = m.jac_u(&s[..n])?;
        let eigs = eigenvalues(&a, n)?;
        let (i, j) = critical_pair(&eigs)
            .filter(|_| classify_h_zero(&eigs) == HopfZero::Hopf)
            .ok_or_else(|| {
                EngineError::BadProblem(
                    "the start is not a Hopf point: A has no complex pair near the imaginary \
                     axis"
                        .into(),
                )
            })?;
        let mu = 0.5 * (eigs[i].0 + eigs[j].0);
        let omega = 0.5 * (eigs[i].1 - eigs[j].1).abs();
        let kappa = omega * omega - mu * mu;
        let scale = kappa_scale(kappa);
        let mm = scaled_m(&a, n, kappa / scale, scale);
        let v_b = null_right(&mm, n, n, 2)?.concat();
        let w_b = null_left(&mm, n, n, 2)?.concat();
        let mut x0 = s[..n + 1].to_vec();
        x0.push(kappa / scale);
        x0.push(s[n + 1]);
        Ok(HopfCurveProblem {
            m,
            v_b,
            w_b,
            x0,
            scale,
            cache: None,
            gh_noise: L1Noise::default(),
            watch: Watch::default(),
        })
    }

    /// The starting unknown `(u, a1, kappa / S, a2)`.
    pub fn start(&self) -> &[f64] {
        &self.x0
    }

    /// The bordered matrix `[[M, W], [Vᵀ, 0]]`, (n + 2) square.
    fn bordered(&self, mm: &[f64]) -> Vec<f64> {
        let n = self.m.n;
        let s = n + 2;
        let mut b = vec![0.0; s * s];
        for j in 0..n {
            b[s * j..s * j + n].copy_from_slice(&mm[n * j..n * (j + 1)]);
            for k in 0..2 {
                b[n + k + s * j] = self.v_b[j + n * k];
            }
        }
        for k in 0..2 {
            b[s * (n + k)..s * (n + k) + n].copy_from_slice(&self.w_b[n * k..n * (k + 1)]);
        }
        b
    }

    /// The columns of `X` (n by 2) and of `Y` (n by 2) of the bordered solves at `mm`.
    fn solves(&self, mm: &[f64]) -> Result<(Vec<f64>, Vec<f64>), EngineError> {
        let lu = Lu::new(&self.bordered(mm), self.m.n + 2)?;
        self.solves_lu(&lu)
    }

    /// The same solves with the bordered LU already factored.
    fn solves_lu(&self, lu: &Lu) -> Result<(Vec<f64>, Vec<f64>), EngineError> {
        let n = self.m.n;
        let s = n + 2;
        let (mut xs, mut ys) = (Vec::with_capacity(2 * n), Vec::with_capacity(2 * n));
        for k in 0..2 {
            let mut x = vec![0.0; s];
            x[n + k] = 1.0;
            lu.solve(&mut x)?;
            xs.extend_from_slice(&x[..n]);
            let mut y = vec![0.0; s];
            y[n + k] = 1.0;
            lu.solve_transpose(&mut y)?;
            ys.extend_from_slice(&y[..n]);
        }
        Ok((xs, ys))
    }

    /// Adds the normal form coefficients to the codim-2 points of a finished run. A point
    /// whose coefficient cannot be computed keeps `coefficient = None`. A recursion cap error
    /// is returned instead (SPEC 8af-5); the points annotated before it keep their values.
    fn annotate(&mut self, branch: &mut Branch) -> Result<(), EngineError> {
        let n = self.m.n;
        for sp in branch.specials.iter_mut() {
            if !matches!(sp.label.as_str(), "GH" | "BT" | "ZH" | "HH") {
                continue;
            }
            let mut x = sp.point.u.clone();
            x.push(sp.point.alpha);
            self.m.set_pair(x[n], x[n + 2]);
            let u = &x[..n];
            let kappa = x[n + 1];
            match sp.label.as_str() {
                "GH" => {
                    if kappa > 0.0 {
                        let omega = kappa.sqrt();
                        let l2 = second_lyapunov_at(&mut self.m.at(u), omega).map(Some);
                        if let Some(l2) = keep_call_limit(l2, |e| {
                            note_missing(&mut branch.warnings, &sp.label, sp.point.alpha, &e)
                        })? {
                            sp.extras.coefficient = Some(l2);
                            sp.extras.omega = Some(omega);
                            sp.extras.normalization = Some(GH_NORMALIZATION.to_string());
                        }
                    }
                }
                "ZH" => {
                    if kappa > 0.0 {
                        let omega = kappa.sqrt();
                        let z = zero_hopf_at(&mut self.m.at(u), omega).map(Some);
                        if let Some(z) = keep_call_limit(z, |e| {
                            note_zero_hopf(&mut branch.warnings, sp.point.alpha, &e)
                        })? {
                            store_zero_hopf(&mut sp.extras, &z, omega);
                        }
                    }
                }
                "HH" => {
                    let wc = kappa.max(0.0).sqrt();
                    let a = keep_call_limit(self.m.jac_u(u).map(Some), |_| None)?;
                    let w2 = a
                        .and_then(|a| eigenvalues(&a, n).ok())
                        .and_then(|eigs| second_frequency(&eigs, wc));
                    if let Some(wo) = w2 {
                        let (w1, w2) = (wc.max(wo), wc.min(wo));
                        let d = double_hopf_at(&mut self.m.at(u), w1, w2).map(Some);
                        if let Some(d) = keep_call_limit(d, |e| {
                            note_missing(&mut branch.warnings, &sp.label, sp.point.alpha, &e)
                        })? {
                            store_double_hopf(&mut sp.extras, &d, w1, w2);
                        }
                    }
                }
                _ => {
                    let ab = bt_coefficients(&mut self.m, u).map(Some);
                    if let Some((a, b)) = keep_call_limit(ab, |e| {
                        note_missing(&mut branch.warnings, &sp.label, sp.point.alpha, &e)
                    })? {
                        sp.extras.coefficient = Some(a);
                        sp.extras.coefficient2 = Some(b);
                        sp.extras.normalization = Some(BT_NORMALIZATION.to_string());
                    }
                }
            }
        }
        Ok(())
    }
}

impl Problem for HopfCurveProblem<'_> {
    fn swap_start_basis(&mut self) -> bool {
        self.cache = None;
        swap_halves(&mut self.v_b)
    }

    fn step_blocks(&self) -> usize {
        10
    }

    fn dim(&self) -> usize {
        self.m.n + 3
    }

    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.m.n;
        self.m.set_pair(x[n], x[n + 2]);
        let u = &x[..n];
        self.m.f(u, &mut out[..n])?;
        self.cache = None;
        let a = self.m.jac_u(u)?;
        let mm = scaled_m(&a, n, x[n + 1], self.scale);
        let s = n + 2;
        let lu = Lu::new(&self.bordered(&mm), s)?;
        let mut xg = vec![0.0; s];
        xg[n] = 1.0;
        lu.solve(&mut xg)?;
        out[n] = xg[n];
        out[n + 1] = xg[n + 1];
        self.watch.residual(x, out);
        self.cache = Some(BorderedCache::new(x, a, lu));
        Ok(())
    }

    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        let n = self.m.n;
        let rows = n + 2;
        self.m.set_pair(x[n], x[n + 2]);
        let u = &x[..n];
        let (a, xs, ys) = match self.cache.take() {
            Some(c) if c.is_at(x) => {
                let (xs, ys) = self.solves_lu(&c.lu)?;
                (c.a, xs, ys)
            }
            _ => {
                let a = self.m.jac_u(u)?;
                let (xs, ys) = self.solves(&scaled_m(&a, n, x[n + 1], self.scale))?;
                (a, xs, ys)
            }
        };
        let fa = self.m.f_a(u)?;
        let x0 = &xs[..n];
        let y = [&ys[..n], &ys[n..]];
        let ax0 = matvec(&a, n, x0);
        let aty = [matvec_t(&a, n, y[0]), matvec_t(&a, n, y[1])];
        out.fill(0.0);
        let inv = self.scale.recip();
        for j in 0..n {
            out[rows * j..rows * j + n].copy_from_slice(&a[n * j..n * (j + 1)]);
        }
        out[rows * n..rows * n + n].copy_from_slice(&fa[..n]);
        out[rows * (n + 2)..rows * (n + 2) + n].copy_from_slice(&fa[n..]);
        for col in 0..n + 3 {
            if col == n + 1 {
                for i in 0..2 {
                    out[n + i + rows * col] = -dot(y[i], x0);
                }
            } else {
                // Coordinate k of (u, a1, a2) for the columns of u, a1 and a2.
                let k = if col <= n { col } else { n + 1 };
                let t1 = self.m.a_z_q(u, &ax0, k)?;
                let t2 = self.m.a_z_q(u, x0, k)?;
                for i in 0..2 {
                    out[n + i + rows * col] = -(dot(y[i], &t1) + dot(&aty[i], &t2)) * inv;
                }
            }
        }
        self.watch.jacobian(out);
        Ok(())
    }

    fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        let n = self.m.n;
        self.m.set_pair(x[n], x[n + 2]);
        Ok(Some(self.m.jac_u(&x[..n])?))
    }

    fn ep_tests(&self) -> bool {
        false
    }

    fn codim2_labels(&self) -> &'static [&'static str] {
        &HOPF_CURVE_LABELS
    }

    fn codim2_tests(
        &mut self,
        x: &[f64],
        tangent: &[f64],
        eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        let n = self.m.n;
        self.m.set_pair(x[n], x[n + 2]);
        let u = &x[..n];
        let kappa = x[n + 1] * self.scale;
        let gh = if kappa > 0.0 {
            let l1 = first_lyapunov_sized(&mut self.m.at(u), kappa.sqrt());
            let (l1, size) = keep_call_limit(l1, |_| (f64::NAN, 0.0))?;
            self.gh_noise.note(l1, size)
        } else {
            f64::NAN
        };
        let (zh, hh) = zh_hh_tests(kappa, eigs);
        // New borders from the solution of the bordered systems at this point.
        let a = self.m.jac_u(u)?;
        let scale = self.scale;
        self.watch.point(x, tangent, n, Some(n + 1), |unit| {
            (
                (scale * x[n + 1]).abs().sqrt(),
                curve_terms(x, &balanced(&a, unit, n), n, scale),
            )
        });
        let (xs, ys) = self.solves(&scaled_m(&a, n, x[n + 1], self.scale))?;
        self.cache = None;
        self.v_b = orthonormalize(&xs, n, "Hopf")?;
        self.w_b = orthonormalize(&ys, n, "Hopf")?;
        Ok(vec![gh, kappa, zh, hh])
    }

    fn crossing_ok(&self, i: usize, a: f64, b: f64) -> bool {
        // GH is the first test of `codim2_tests`.
        i != 0 || !self.gh_noise.both(a, b)
    }

    fn codim2_label(&self, i: usize, eigs: &[(f64, f64)]) -> Option<&'static str> {
        label_for(i, eigs)
    }

    fn sitting_factors(&self, i: usize, eigs: &[(f64, f64)]) -> usize {
        // HH is the fourth test of `codim2_tests`, a product of pair sums.
        if i != 3 {
            return 0;
        }
        real_zero_sums(&outside_pair(eigs)).len()
    }

    fn codim2_without(&self, _i: usize, eigs: &[(f64, f64)], m: usize) -> (f64, f64) {
        let rest = outside_pair(eigs);
        let mut sitting = real_zero_sums(&rest);
        sitting.truncate(m);
        psi_h_without(&rest, &sitting)
    }

    fn codim2_label_without(
        &self,
        i: usize,
        eigs: &[(f64, f64)],
        m: usize,
    ) -> Option<&'static str> {
        if i != 3 || m == 0 {
            return label_for(i, eigs);
        }
        let rest = outside_pair(eigs);
        let mut sitting = real_zero_sums(&rest);
        sitting.truncate(m);
        (classify_h_zero_without(&rest, &sitting) == HopfZero::Hopf).then_some("HH")
    }
}

/// `det A` on the step that starts at `from`, from the eigenvalues, divided by the moduli at
/// `from` of all of them but the smallest, so that the product neither overflows nor
/// underflows on a large model.
fn det_from(from: &Point) -> OnStep {
    let mut logs: Vec<f64> = from
        .eigenvalues
        .iter()
        .map(|&(re, im)| re.hypot(im).ln())
        .collect();
    logs.sort_by(f64::total_cmp);
    let others: f64 = logs.iter().skip(1).sum();
    Box::new(move |_, eigs| {
        let mut log = -others;
        let mut negative = false;
        for &(re, im) in eigs {
            log += re.hypot(im).ln();
            // A conjugate pair has a positive product.
            negative ^= im == 0.0 && re < 0.0;
        }
        let det = pc_ir::hostmath::exp(log);
        if negative { -det } else { det }
    })
}

/// The size of the terms of M / S at the unknown `x` of the Hopf curve, from the moduli of the
/// state Jacobian `A` and of k.
fn curve_terms(x: &[f64], a: &[f64], n: usize, scale: f64) -> f64 {
    let a: Vec<f64> = a.iter().map(|v| v.abs()).collect();
    let square = matmul(&a, &a, n).into_iter().fold(0.0_f64, f64::max);
    square / scale + x[n + 1].abs()
}

/// Follows the Hopf curve through the Hopf point of `setup` in the parameters `setup.free`.
/// `Options::bounds` bound `a2`, the second parameter. The first tangent points to
/// increasing `u[0]` (see `start_tangent`); `Options::direction` -1 reverses it. Codim-2
/// points on the way are listed in `Branch::specials` without refinement.
pub fn continue_hopf_curve(
    model: &mut dyn ModelEval,
    setup: &CurveSetup,
    opts: &Options,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    let mut problem = HopfCurveProblem::new(model, setup)?;
    let scale = problem.scale;
    let x = problem.start().to_vec();
    let mut f = vec![0.0; x.len() - 1];
    problem.residual(&x, &mut f)?;
    let res = f.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
    if res.is_nan() || res > opts.tol_f {
        return Err(EngineError::BadProblem(format!(
            "the start is not on the Hopf curve: the residual is {res:e}; start from a refined \
             Hopf point"
        )));
    }
    let n = problem.m.n;
    // The frequency at the start, the rate of the curve.
    let rate = (scale * x[n + 1]).abs().sqrt();
    let terms = |x: &[f64], a: &[f64]| curve_terms(x, a, n, scale);
    let (tangent, any_units) =
        start_tangent_in_any_units(&mut problem, &x, n, rate, &|a| terms(&x, a))?;
    // The points are reported in kappa while the run is under way, as at its end.
    let mut report = |p: &Point| {
        if scale == 1.0 {
            on_point(p);
        } else {
            let mut q = p.clone();
            to_kappa(&mut q, scale);
            on_point(&q);
        }
    };
    let mut branch = run_branch(
        &mut problem,
        &x,
        Some(&tangent),
        opts,
        false,
        cancel,
        &mut report,
    )?;
    problem.watch.warn(&mut branch, any_units, opts);
    drop_pole_warnings(&mut branch);
    let class = l1_classes(&branch.points, GH, &problem.gh_noise);
    gh_beside_pole(
        &mut problem,
        GH,
        &class,
        &det_from,
        &mut branch,
        opts,
        cancel,
    );
    settle_gh(&mut problem, GH, &class, &mut branch, opts, cancel);
    for p in &mut branch.points {
        to_kappa(p, scale);
    }
    for sp in &mut branch.specials {
        to_kappa(&mut sp.point, scale);
    }
    // A recursion cap error in an annotation ends the run with that error and keeps the branch.
    if let Err(e) = problem.annotate(&mut branch) {
        branch.end_with_error(e);
    }
    // A point ends with a1 and kappa.
    rounding_warning(&mut branch, &setup.params, &setup.free, &[0], opts);
    Ok(branch)
}

/// The ZH and HH test values from the spectrum `eigs` at `kappa`. Past a BT point
/// (`kappa <= 0`) the critical pair is no Hopf pair, so both are NaN there.
fn zh_hh_tests(kappa: f64, eigs: &[(f64, f64)]) -> (f64, f64) {
    if kappa <= 0.0 {
        return (f64::NAN, f64::NAN);
    }
    let rest = outside_pair(eigs);
    let hh = if rest.len() >= 2 {
        psi_h(&rest)
    } else {
        f64::NAN
    };
    (zh_test(&rest), hh)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn critical_pair_finds_the_imaginary_pair() {
        let e = [(-3.0, 0.0), (1e-10, 2.0), (1e-10, -2.0)];
        assert_eq!(critical_pair(&e), Some((1, 2)));
        assert_eq!(critical_pair(&e[..1]), None);
    }

    #[test]
    fn zh_label_needs_a_real_eigenvalue_on_the_axis() {
        // A pair +-2i beside a zero eigenvalue and a stable one is a ZH point.
        let zh = [(0.0, 2.0), (0.0, -2.0), (0.0, 0.0), (-1.0, 0.0)];
        assert_eq!(label_for(2, &zh), Some("ZH"));
        assert_eq!(zh_test(&outside_pair(&zh)), 0.0);
        // A second pair on the axis makes the product vanish too, but it is an HH point.
        let hh = [(0.0, 2.0), (0.0, -2.0), (0.0, 3.0), (0.0, -3.0)];
        assert_eq!(label_for(2, &hh), None);
        assert_eq!(label_for(3, &hh), Some("HH"));
        // A stable real eigenvalue next to the pair gives a nonzero product, so no zero is found.
        let none = [(0.0, 2.0), (0.0, -2.0), (-1.0, 0.0)];
        assert!(zh_test(&outside_pair(&none)) < 0.0);
    }

    #[test]
    fn zh_test_has_the_sign_and_zeros_of_the_product_and_stays_bounded() {
        // Sign of the product of the real parts, size of the scaled real part nearest zero.
        assert_eq!(zh_test(&[(-3.0, 0.0), (0.5, 0.0)]), -0.5);
        assert_eq!(zh_test(&[(-3.0, 0.0), (-0.5, 0.0)]), 0.5);
        // A real part above 1 in modulus is scaled by the modulus: -4 / 4 = -1.
        assert_eq!(zh_test(&[(-4.0, 0.0)]), -1.0);
        // A pair counts twice, so it never flips the sign; its scale is the modulus 5.
        assert_eq!(zh_test(&[(-3.0, 4.0), (-3.0, -4.0), (2.0, 0.0)]), 0.6);
        // An exact zero real part is an exact zero of the test, as for the product.
        assert_eq!(zh_test(&[(-1.0, 0.0), (0.0, 0.0)]), 0.0);
        assert!(zh_test(&[(-1.0, 0.0), (f64::NAN, 0.0)]).is_nan());
        assert!(zh_test(&[]).is_nan());
    }

    #[test]
    fn zh_test_is_finite_where_the_plain_product_overflows_or_underflows() {
        // 198 real parts near -1e6 (a large diffusion model): the plain product is inf.
        let big: Vec<(f64, f64)> = (0..198).map(|k| (-1.0e6 - f64::from(k), 0.0)).collect();
        assert!(big.iter().map(|e| e.0).product::<f64>().is_infinite());
        assert_eq!(zh_test(&big), 1.0);
        let mut one_unstable = big.clone();
        one_unstable[0].0 = 1.0e6;
        assert_eq!(zh_test(&one_unstable), -1.0);
        // 120 real parts near -1e-6: the plain product is an exact zero, which the locator
        // would read as a ZH point. The bounded test keeps the sign and the size 1e-6.
        let small: Vec<(f64, f64)> = (0..120).map(|_| (-1.0e-6, 0.0)).collect();
        assert_eq!(small.iter().map(|e| e.0).product::<f64>(), 0.0);
        assert_eq!(zh_test(&small), 1.0e-6);
    }

    #[test]
    fn zh_and_hh_tests_are_off_for_nonpositive_kappa() {
        let e = [(0.0, 2.0), (0.0, -2.0), (0.0, 0.0), (-1.0, 0.0)];
        let (zh, _) = zh_hh_tests(4.0, &e);
        assert_eq!(zh, 0.0);
        for kappa in [0.0, -1.0] {
            let (zh, hh) = zh_hh_tests(kappa, &e);
            assert!(zh.is_nan() && hh.is_nan(), "kappa {kappa}");
        }
    }

    #[test]
    fn hh_label_rejects_a_neutral_saddle_among_the_rest() {
        // Real eigenvalues +-2 outside the pair sum to zero, which is no HH point.
        let ns = [(0.0, 1.0), (0.0, -1.0), (2.0, 0.0), (-2.0, 0.0)];
        assert_eq!(label_for(3, &ns), None);
        // With fewer than two eigenvalues outside the pair there is no HH test.
        let few = [(0.0, 1.0), (0.0, -1.0), (-2.0, 0.0)];
        assert_eq!(label_for(3, &few), None);
        assert!(zh_test(&outside_pair(&few[..2])).is_nan());
    }

    #[test]
    fn orthonormalize_keeps_the_first_direction() {
        let v = orthonormalize(&[3.0, 0.0, 1.0, 2.0], 2, "Hopf").unwrap();
        assert_eq!(v, vec![1.0, 0.0, 0.0, 1.0]);
        assert!(orthonormalize(&[1.0, 0.0, 2.0, 0.0], 2, "Hopf").is_err());
    }

    /// A curve of which `settle_gh` must not need another point.
    struct NoSearch;

    impl Problem for NoSearch {
        fn dim(&self) -> usize {
            2
        }

        fn residual(&mut self, _x: &[f64], _out: &mut [f64]) -> Result<(), EngineError> {
            panic!("a GH point was searched for")
        }

        fn jacobian(&mut self, _x: &[f64], _out: &mut [f64]) -> Result<(), EngineError> {
            panic!("a GH point was searched for")
        }

        fn codim2_tests(
            &mut self,
            _x: &[f64],
            _tangent: &[f64],
            _eigs: &[(f64, f64)],
        ) -> Result<Vec<f64>, EngineError> {
            panic!("a GH point was searched for")
        }
    }

    #[test]
    fn a_stretch_of_small_l1_after_a_point_without_one_does_not_reach_back() {
        // Point 2 has no l1, and points 3 and 4 are zero to rounding. The change of sign
        // from point 0 to point 1 is none of this stretch: the run has judged it.
        let l1 = [1.0, -1.0, f64::NAN, 1e-30, 2e-30, 1.0];
        let point = |&l: &f64| Point {
            u: vec![0.0],
            alpha: 0.0,
            tangent: vec![1.0, 0.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN; 3],
            codim2: vec![l],
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let warned = "could not locate GH between points 0 and 1".to_string();
        let mut branch = Branch {
            points: l1.iter().map(point).collect(),
            specials: Vec::new(),
            stop: StopReason::Bounds,
            warnings: vec![warned.clone()],
        };
        let class = [L1_POSITIVE, L1_NEGATIVE, 0, L1_NOISE, L1_NOISE, L1_POSITIVE];
        let cancel = AtomicBool::new(false);
        settle_gh(
            &mut NoSearch,
            0,
            &class,
            &mut branch,
            &Options::default(),
            &cancel,
        );
        assert!(branch.specials.is_empty(), "{:?}", branch.specials);
        assert_eq!(branch.warnings, [warned]);
    }
}
