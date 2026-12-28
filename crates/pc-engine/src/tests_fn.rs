//! Test functions on equilibrium branches (SPEC section 5).
//!
//! At every accepted point the engine stores `[psi_LP, psi_BP, psi_H]`. `psi_LP` is the
//! parameter component of the unit tangent and `psi_BP` is the determinant of the bordered
//! tangent matrix; both come from the tangent computation (the caller passes them in).
//! `psi_H` is computed here from the eigenvalues of A = F_u. Hopf points are the zeros of
//! the bialternate product 2A (.) I, whose determinant is `prod_{i<j} (l_i + l_j)`
//! (Kuznetsov, Elements of Applied Bifurcation Theory, 3rd ed., Sec. 10.2). The rescaling
//! below is our own choice. With `s_ij = (l_i + l_j) / max(1, |l_i| + |l_j|)` and `s_k`
//! the factor of smallest modulus, `psi_H = sign(prod s_ij) |s_k|`. Its modulus is at
//! most 1, so it neither overflows nor underflows to 0 away from a zero, however many
//! small factors there are. It is continuous, it has the sign of the plain product, and
//! it is 0 exactly where some factor is 0 (two factors vanishing at once also give 0).
//! The product over all pairs of a real matrix is real, so its sign is that of the real
//! part of the product of the unit phases.
//!
//! `psi_H` can be nearly flat near its zero when another factor is tiny and hardly
//! changes, so locating a zero of it on a step uses `psi_h_relative` instead: the plain
//! product divided by its modulus at the step start, computed through logarithms.

use crate::branch::Options;
use crate::error::EngineError;
use crate::problem::Problem;
use pc_linalg::{LinalgError, eigenvalues};

/// Position of each test function in `Point.tests`.
pub(crate) const LP: usize = 0;
pub(crate) const BP: usize = 1;
pub(crate) const H: usize = 2;

/// A pair of eigenvalues whose sum is at most this fraction of `|l_i| + |l_j|` sums to zero
/// up to rounding. Such a pair at both ends of a step is zero for every parameter value, as
/// that of an undamped oscillator that the model drives, and its factor says nothing.
pub(crate) const SITTING_PAIR: f64 = 1e-12;

/// `|l_i + l_j|` over `|l_i| + |l_j|`, and 0 for two zeros.
fn relative_sum(a: (f64, f64), b: (f64, f64)) -> f64 {
    let s = (a.0 + b.0).hypot(a.1 + b.1);
    if s == 0.0 {
        0.0
    } else {
        s / (a.0.hypot(a.1) + b.0.hypot(b.1))
    }
}

/// A pair of eigenvalues, by value.
pub(crate) type Pair = [(f64, f64); 2];

/// The pairs that sum to zero up to rounding.
fn zero_sums(eigs: &[(f64, f64)]) -> Vec<Pair> {
    let mut pairs = Vec::new();
    for (i, &a) in eigs.iter().enumerate() {
        for &b in &eigs[i + 1..] {
            if relative_sum(a, b) <= SITTING_PAIR {
                pairs.push([a, b]);
            }
        }
    }
    pairs
}

/// The pairs that sum to zero at both ends of a step, `a` and `b` the eigenvalues there:
/// those of the end with fewer of them, since at the other one a crossing pair may sum to
/// zero as well.
pub(crate) fn sitting_pairs(a: &[(f64, f64)], b: &[(f64, f64)]) -> Vec<Pair> {
    let (a, b) = (zero_sums(a), zero_sums(b));
    if b.len() < a.len() { b } else { a }
}

/// The pairs (i, j) of `eigs` that stand for the `sitting` pairs: for each of those the
/// nearest pair that is left. The functions below leave them out.
pub(crate) fn leave_out(eigs: &[(f64, f64)], sitting: &[Pair]) -> Vec<(usize, usize)> {
    let mut out: Vec<(usize, usize)> = Vec::with_capacity(sitting.len());
    let off = |a: (f64, f64), b: (f64, f64)| (a.0 - b.0).hypot(a.1 - b.1);
    for &[a, b] in sitting {
        let mut best: Option<(f64, usize, usize)> = None;
        for i in 0..eigs.len() {
            for j in i + 1..eigs.len() {
                let d = (off(eigs[i], a) + off(eigs[j], b)).min(off(eigs[i], b) + off(eigs[j], a));
                if best.is_none_or(|(m, _, _)| d < m) && !out.contains(&(i, j)) {
                    best = Some((d, i, j));
                }
            }
        }
        out.extend(best.map(|(_, i, j)| (i, j)));
    }
    out
}

/// `psi_H` of a list of eigenvalues given as (re, im). With fewer than two eigenvalues
/// there are no pairs and the result is 1. NaN in the input gives NaN.
///
/// One pass over the pairs takes the sign as [`product_sign_log`] does, without the
/// logarithms, and the smallest factor; the modulus of each eigenvalue is computed once.
pub(crate) fn psi_h(eigs: &[(f64, f64)]) -> f64 {
    if eigs.iter().any(|&(r, i)| r.is_nan() || i.is_nan()) {
        return f64::NAN;
    }
    // A small model needs no allocation for its moduli.
    let mut few = [0.0; 16];
    let mut many = Vec::new();
    let mag: &mut [f64] = match few.get_mut(..eigs.len()) {
        Some(m) => m,
        None => {
            many.resize(eigs.len(), 0.0);
            &mut many
        }
    };
    for (m, &(r, i)) in mag.iter_mut().zip(eigs) {
        *m = r.hypot(i);
    }
    let (mut ur, mut ui, mut smin) = (1.0_f64, 0.0_f64, f64::INFINITY);
    for (i, (&(ar, ai), &ma)) in eigs.iter().zip(mag.iter()).enumerate() {
        for (&(br, bi), &mb) in eigs[i + 1..].iter().zip(&mag[i + 1..]) {
            let (sr, si) = (ar + br, ai + bi);
            let m = sr.hypot(si);
            if m == 0.0 {
                return 0.0;
            }
            let (pr, pi) = (sr / m, si / m);
            (ur, ui) = (ur * pr - ui * pi, ur * pi + ui * pr);
            smin = smin.min(m / 1.0_f64.max(ma + mb));
        }
    }
    let sign = if ur < 0.0 { -1.0 } else { 1.0 };
    if smin.is_infinite() { 1.0 } else { sign * smin }
}

/// The largest state matrix that an [`EigenMemo`] keeps. A larger one would add to the
/// memory that a run needs at its peak.
const MAX_MEMO_STATES: usize = 512;

/// The last state matrix of a run whose eigenvalues were computed, and those eigenvalues.
/// The search for a special point often ends on a trial that repeats the matrix of the one
/// before, bit for bit, and the eigenvalues of a matrix are a function of its bits.
#[derive(Default)]
pub struct EigenMemo {
    /// Empty while nothing is kept.
    matrix: Vec<f64>,
    values: Vec<(f64, f64)>,
}

impl EigenMemo {
    /// [`eigenvalues`] of the n by n matrix `a`, taken from the last call when the matrix is
    /// the same. A failed computation is not kept.
    pub(crate) fn eigenvalues(
        &mut self,
        a: &[f64],
        n: usize,
    ) -> Result<Vec<(f64, f64)>, LinalgError> {
        if !self.matrix.is_empty()
            && self.matrix.len() == a.len()
            && self
                .matrix
                .iter()
                .zip(a)
                .all(|(x, y)| x.to_bits() == y.to_bits())
        {
            return Ok(self.values.clone());
        }
        let found = eigenvalues(a, n)?;
        self.matrix.clear();
        self.values.clear();
        if n <= MAX_MEMO_STATES
            && self.values.try_reserve_exact(found.len()).is_ok()
            && self.matrix.try_reserve_exact(a.len()).is_ok()
        {
            self.values.extend_from_slice(&found);
            self.matrix.extend_from_slice(a);
        }
        Ok(found)
    }
}

/// Sign and natural logarithm of the modulus of the plain product
/// `prod_{i<j} (l_i + l_j)` without the pairs in `skip`. It is real for the eigenvalues of a
/// real matrix, and stays so where the pairs left out sum to zero. The sign is that of the
/// real part of the product of the unit phases. An exact zero factor gives `(0, -inf)`; no
/// pairs give `(1, 0)`.
fn product_sign_log(eigs: &[(f64, f64)], skip: &[(usize, usize)]) -> (f64, f64) {
    let (mut ur, mut ui, mut log) = (1.0_f64, 0.0_f64, 0.0_f64);
    for (i, &(ar, ai)) in eigs.iter().enumerate() {
        for (j, &(br, bi)) in eigs.iter().enumerate().skip(i + 1) {
            if !skip.is_empty() && skip.contains(&(i, j)) {
                continue;
            }
            let (sr, si) = (ar + br, ai + bi);
            let m = sr.hypot(si);
            if m == 0.0 {
                return (0.0, f64::NEG_INFINITY);
            }
            log += m.ln();
            let (pr, pi) = (sr / m, si / m);
            (ur, ui) = (ur * pr - ui * pi, ur * pi + ui * pr);
        }
    }
    (if ur < 0.0 { -1.0 } else { 1.0 }, log)
}

/// Log modulus of the plain product at a point, the reference for `psi_h_relative`.
pub(crate) fn psi_h_log(eigs: &[(f64, f64)]) -> f64 {
    product_sign_log(eigs, &[]).1
}

/// The sign and the log modulus of the plain product without the `sitting` pairs.
pub(crate) fn psi_h_without(eigs: &[(f64, f64)], sitting: &[Pair]) -> (f64, f64) {
    product_sign_log(eigs, &leave_out(eigs, sitting))
}

/// The plain product divided by `exp(log_ref)`, with the exponent capped at 700 so it
/// stays finite. With a fixed `log_ref` this is a positive multiple of the product, so
/// near a simple zero it is linear in the crossing factor however small the other
/// factors are. Same sign as `psi_h`; NaN in the input gives NaN. A value below the range
/// of `f64` is +-`f64::MIN_POSITIVE`, as `Lu::det` does it: a factor that vanishes many
/// times over (every other eigenvalue paired with it) gets there while it is not yet 0,
/// and 0 would read as the zero itself.
pub(crate) fn psi_h_relative(eigs: &[(f64, f64)], log_ref: f64) -> f64 {
    if eigs.iter().any(|&(r, i)| r.is_nan() || i.is_nan()) {
        return f64::NAN;
    }
    over_reference(product_sign_log(eigs, &[]), log_ref)
}

/// The indices of `factors` from the smallest modulus to the largest.
pub(crate) fn by_modulus(factors: &[(f64, f64)]) -> Vec<usize> {
    let size: Vec<f64> = factors.iter().map(|f| f.0.hypot(f.1)).collect();
    let mut order: Vec<usize> = (0..factors.len()).collect();
    order.sort_by(|&i, &j| size[i].total_cmp(&size[j]));
    order
}

/// Sign and log modulus of the product of `factors` without the `m` of smallest modulus, as
/// `psi_h_without` gives them.
pub(crate) fn sign_log_without(factors: &[(f64, f64)], m: usize) -> (f64, f64) {
    let (mut ur, mut ui, mut log) = (1.0_f64, 0.0_f64, 0.0_f64);
    for &i in by_modulus(factors).iter().skip(m) {
        let (fr, fi) = factors[i];
        let size = fr.hypot(fi);
        if size == 0.0 {
            return (0.0, f64::NEG_INFINITY);
        }
        (ur, ui) = (
            ur * (fr / size) - ui * (fi / size),
            ur * (fi / size) + ui * (fr / size),
        );
        log += size.ln();
    }
    (if ur < 0.0 { -1.0 } else { 1.0 }, log)
}

/// The value `sign exp(log - log_ref)` of `psi_h_relative`.
pub(crate) fn over_reference((sign, log): (f64, f64), log_ref: f64) -> f64 {
    if sign == 0.0 {
        return 0.0;
    }
    let v = pc_ir::hostmath::exp((log - log_ref).min(700.0));
    sign * if v < f64::MIN_POSITIVE {
        f64::MIN_POSITIVE
    } else {
        v
    }
}

/// What a zero of `psi_H` is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HopfZero {
    /// The vanishing pair is a complex conjugate pair off the real axis.
    Hopf,
    /// The vanishing pair is real (+-lambda), or complex but not conjugate.
    NeutralSaddle,
    /// Fewer than two eigenvalues, so `psi_H` has no zero.
    NoPair,
}

/// Scaled sums up to this count as a tie for the smallest one, and among them a conjugate
/// pair off the real axis is the critical pair.
const TIE: f64 = 1e-8;

/// Whether `a` and `b` are a conjugate pair off the real axis.
pub(crate) fn conjugate_pair(a: (f64, f64), b: (f64, f64)) -> bool {
    let tol = 1e-8 * 1.0_f64.max(a.0.hypot(a.1));
    (a.0 - b.0).abs() <= tol && (a.1 + b.1).abs() <= tol && a.1.abs() > tol
}

/// The pair (i, j) of eigenvalues with the smallest `|l_i + l_j| / max(1, |l_i| + |l_j|)`,
/// the pair `psi_H` is closest to zero for. Where sums of several pairs are at most `TIE`, a
/// conjugate pair off the real axis goes first, the smallest such one. Its sum must then be at
/// most `TIE` of `|l_i| + |l_j|` too: in slow units of time the divisor 1 would let any slow
/// pair tie, one that is well damped also. `None` for fewer than two eigenvalues.
pub(crate) fn critical_pair(eigs: &[(f64, f64)]) -> Option<(usize, usize)> {
    critical_pair_without(eigs, &[])
}

/// [`critical_pair`] among the pairs that are not in `skip`.
fn critical_pair_without(eigs: &[(f64, f64)], skip: &[(usize, usize)]) -> Option<(usize, usize)> {
    let mut best: Option<(f64, usize, usize)> = None;
    let mut hopf: Option<(f64, usize, usize)> = None;
    for i in 0..eigs.len() {
        for j in i + 1..eigs.len() {
            if !skip.is_empty() && skip.contains(&(i, j)) {
                continue;
            }
            let (a, b) = (eigs[i], eigs[j]);
            let sum = (a.0 + b.0).hypot(a.1 + b.1);
            let size = a.0.hypot(a.1) + b.0.hypot(b.1);
            let s = sum / 1.0_f64.max(size);
            if best.is_none_or(|(m, _, _)| s < m) {
                best = Some((s, i, j));
            }
            let tie = s <= TIE && sum / size <= TIE;
            if tie && hopf.is_none_or(|(m, _, _)| s < m) && conjugate_pair(a, b) {
                hopf = Some((s, i, j));
            }
        }
    }
    hopf.or(best).map(|(_, i, j)| (i, j))
}

/// Decides what a zero of `psi_H` at a point with these eigenvalues is. Takes the
/// `critical_pair`. It is a Hopf point when that pair is a conjugate pair with
/// `|im| > 1e-8 max(1, |l|)`, else a neutral saddle.
/// Task 7 calls this at located zeros of `psi_H` to choose the label `H` or `NSA`.
pub fn classify_h_zero(eigs: &[(f64, f64)]) -> HopfZero {
    classify_h_zero_without(eigs, &[])
}

/// The two eigenvalues that a zero of `psi_H` is about, without the `sitting` pairs; `None`
/// where there are fewer than two.
pub(crate) fn critical_values(eigs: &[(f64, f64)], sitting: &[Pair]) -> Option<Pair> {
    let (i, j) = critical_pair_without(eigs, &leave_out(eigs, sitting))?;
    Some([eigs[i], eigs[j]])
}

/// [`classify_h_zero`] without the `sitting` pairs.
pub(crate) fn classify_h_zero_without(eigs: &[(f64, f64)], sitting: &[Pair]) -> HopfZero {
    let Some([a, b]) = critical_values(eigs, sitting) else {
        return HopfZero::NoPair;
    };
    if conjugate_pair(a, b) {
        HopfZero::Hopf
    } else {
        HopfZero::NeutralSaddle
    }
}

fn push_once(w: &mut Vec<String>, msg: &str) {
    if !w.iter().any(|m| m == msg) {
        w.push(msg.to_string());
    }
}

/// `Ok(None)` when the eigenvalue computation did not converge: the run goes on without
/// eigenvalues at this point and a warning is added once. Other errors are passed on.
fn settle_eigenvalues(
    r: Result<Vec<(f64, f64)>, LinalgError>,
    warnings: &mut Vec<String>,
) -> Result<Option<Vec<(f64, f64)>>, EngineError> {
    match r {
        Ok(e) => Ok(Some(e)),
        Err(LinalgError::NoConvergence) => {
            push_once(warnings, "eigenvalues did not converge at some points");
            Ok(None)
        }
        Err(e) => Err(e.into()),
    }
}

/// Test values and eigenvalues at one point.
pub(crate) struct PointTests {
    pub tests: [f64; 3],
    pub codim2: Vec<f64>,
    pub eigenvalues: Vec<(f64, f64)>,
}

impl PointTests {
    /// Value of test `t` in the unified index space of `locate`: 0..3 are `tests`, and
    /// `3 + i` is `codim2[i]`. A missing value is NaN.
    pub fn value(&self, t: usize) -> f64 {
        value_at(&self.tests, &self.codim2, t)
    }
}

/// Test `t` of a point in the unified index space (see `PointTests::value`).
pub(crate) fn value_at(tests: &[f64; 3], codim2: &[f64], t: usize) -> f64 {
    if t < 3 {
        tests[t]
    } else {
        codim2.get(t - 3).copied().unwrap_or(f64::NAN)
    }
}

/// Side of the square matrix `a` given as a column-major vector.
fn side(len: usize) -> usize {
    let n = len.isqrt();
    debug_assert_eq!(n * n, len);
    n
}

/// Evaluates the test functions at `x`. `tangent` is the unit tangent there and `det` the
/// determinant of the bordered tangent solve (0 when that matrix was singular).
/// A test whose `detect_*` option is off is NaN. Eigenvalues are stored whenever the
/// problem has a state block, whose side is the state dimension n (`dim() - 1` on an
/// equilibrium branch, less on a curve). A failed eigenvalue computation gives no
/// eigenvalues, NaN `psi_H` and a warning, and the run goes on. A problem that is not an equilibrium problem
/// (`ep_tests` false) leaves `psi_LP`, `psi_BP` and `psi_H` NaN and fills `codim2` instead.
pub(crate) fn evaluate(
    p: &mut dyn Problem,
    x: &[f64],
    tangent: &[f64],
    det: f64,
    opts: &Options,
    warnings: &mut Vec<String>,
) -> Result<PointTests, EngineError> {
    let ep = p.ep_tests();
    let mut eig_failed = false;
    let eigs = match p.state_jacobian(x)? {
        Some(a) => {
            let n_state = side(a.len());
            let found = match p.eigen_memo() {
                Some(memo) => memo.eigenvalues(&a, n_state),
                None => eigenvalues(&a, n_state),
            };
            let mut computed = settle_eigenvalues(found, warnings)?;
            if let Some(eigs) = computed.as_mut() {
                p.refine_eigenvalues(x, eigs)?;
            }
            match computed {
                Some(e) => e,
                None => {
                    eig_failed = true;
                    Vec::new()
                }
            }
        }
        None => Vec::new(),
    };
    let mut tests = [f64::NAN; 3];
    if ep {
        if opts.detect_lp {
            tests[LP] = tangent[tangent.len() - 1];
        }
        if opts.detect_h && !eig_failed && !eigs.is_empty() {
            tests[H] = psi_h(&eigs);
        }
    }
    if opts.detect_bp && p.bp_label().is_some() {
        tests[BP] = det;
    }
    let codim2 = p.codim2_tests(x, tangent, &eigs)?;
    Ok(PointTests {
        tests,
        codim2,
        eigenvalues: eigs,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A stub with a state block whose Jacobian is a fixed 2 by 2 matrix.
    struct Stub(Vec<f64>);
    impl Problem for Stub {
        fn dim(&self) -> usize {
            3
        }
        fn residual(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn state_jacobian(&mut self, _: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
            Ok(Some(self.0.clone()))
        }
    }

    #[test]
    fn a_failed_eigenvalue_computation_is_a_warning_not_an_error() {
        let mut w = Vec::new();
        for _ in 0..2 {
            let r = settle_eigenvalues(Err(LinalgError::NoConvergence), &mut w);
            assert_eq!(r.unwrap(), None);
        }
        assert_eq!(w, ["eigenvalues did not converge at some points"]);
        assert!(settle_eigenvalues(Err(LinalgError::NotFinite), &mut w).is_err());
        let ok = settle_eigenvalues(Ok(vec![(1.0, 0.0)]), &mut w).unwrap();
        assert_eq!(ok, Some(vec![(1.0, 0.0)]));
    }

    #[test]
    fn evaluate_passes_a_non_finite_jacobian_on_as_an_error() {
        let mut p = Stub(vec![f64::NAN, 0.0, 0.0, 1.0]);
        let mut w = Vec::new();
        let r = evaluate(
            &mut p,
            &[0.0; 3],
            &[0.0, 0.0, 1.0],
            1.0,
            &Options::default(),
            &mut w,
        );
        assert!(r.is_err());
        let mut p = Stub(vec![-1.0, 0.0, 0.0, -2.0]);
        let r = evaluate(
            &mut p,
            &[0.0; 3],
            &[0.0, 0.0, 1.0],
            1.0,
            &Options::default(),
            &mut w,
        )
        .unwrap();
        assert_eq!(r.eigenvalues.len(), 2);
        assert!(w.is_empty());
    }

    /// A curve-like problem: five unknowns, a 2 by 2 state block and one codim-2 test.
    struct CurveStub;
    impl Problem for CurveStub {
        fn dim(&self) -> usize {
            5
        }
        fn residual(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn state_jacobian(&mut self, _: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
            Ok(Some(vec![0.0, 1.0, -1.0, 0.0]))
        }
        fn ep_tests(&self) -> bool {
            false
        }
        fn codim2_tests(
            &mut self,
            _: &[f64],
            _: &[f64],
            eigs: &[(f64, f64)],
        ) -> Result<Vec<f64>, EngineError> {
            Ok(vec![eigs.len() as f64])
        }
    }

    #[test]
    fn a_curve_problem_fills_codim2_and_leaves_the_equilibrium_tests_nan() {
        let mut w = Vec::new();
        let r = evaluate(
            &mut CurveStub,
            &[0.0; 5],
            &[0.0, 0.0, 0.0, 0.0, 1.0],
            1.0,
            &Options::default(),
            &mut w,
        )
        .unwrap();
        assert!(r.tests.iter().all(|t| t.is_nan()));
        assert_eq!(r.eigenvalues.len(), 2);
        assert_eq!(r.codim2, [2.0]);
        assert_eq!(r.value(3), 2.0);
        assert!(r.value(4).is_nan());
        assert!(w.is_empty());
    }

    /// Small linear congruential generator, values in [-1, 1).
    struct Lcg(u64);
    impl Lcg {
        fn next(&mut self) -> f64 {
            self.0 = self
                .0
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            ((self.0 >> 11) as f64 / (1u64 << 53) as f64) * 2.0 - 1.0
        }
    }

    #[test]
    fn two_by_two_hand_cases() {
        // A = [[a, -1], [1, a]] has eigenvalues a +- i, one pair with sum 2a.
        for a in [-0.5, 0.25] {
            let e = eigenvalues(&[a, 1.0, -1.0, a], 2).unwrap();
            let want = 2.0 * a / 1.0_f64.max(2.0 * (a * a + 1.0).sqrt());
            assert!((psi_h(&e) - want).abs() < 1e-14, "a = {a}");
        }
        let e = eigenvalues(&[0.0, 1.0, -1.0, 0.0], 2).unwrap();
        assert!(psi_h(&e).abs() < 1e-15);
        // Real eigenvalues 1 and -1: neutral saddle, zero.
        let e = eigenvalues(&[0.0, 1.0, 1.0, 0.0], 2).unwrap();
        assert!(psi_h(&e).abs() < 1e-15);
        // One eigenvalue: no pair, psi_H = 1.
        assert_eq!(psi_h(&[(-3.0, 0.0)]), 1.0);
        assert_eq!(psi_h(&[]), 1.0);
    }

    #[test]
    fn three_by_three_hand_cases() {
        // diag(1, 2, 3): every factor is 1.
        let d = |a: f64, b: f64, c: f64| eigenvalues(&[a, 0.0, 0.0, 0.0, b, 0.0, 0.0, 0.0, c], 3);
        assert!((psi_h(&d(1.0, 2.0, 3.0).unwrap()) - 1.0).abs() < 1e-15);
        assert!((psi_h(&d(-1.0, -2.0, -3.0).unwrap()) + 1.0).abs() < 1e-15);
        // diag(-1, 1, 2): the pair (-1, 1) vanishes.
        assert!(psi_h(&d(-1.0, 1.0, 2.0).unwrap()).abs() < 1e-15);
        // Sign flips across the zero: diag(-1, 1 +- d, 2).
        let lo = psi_h(&d(-1.0, 0.9, 2.0).unwrap());
        let hi = psi_h(&d(-1.0, 1.1, 2.0).unwrap());
        assert!(lo < 0.0 && hi > 0.0, "{lo} {hi}");
    }

    #[test]
    fn scaling_keeps_the_sign_of_the_plain_product() {
        let mut g = Lcg(12345);
        for _ in 0..20 {
            let a: Vec<f64> = (0..36).map(|_| 3.0 * g.next()).collect();
            let e = eigenvalues(&a, 6).unwrap();
            let (mut pr, mut pi, mut smin) = (1.0_f64, 0.0_f64, f64::INFINITY);
            for i in 0..6 {
                for j in i + 1..6 {
                    let (sr, si) = (e[i].0 + e[j].0, e[i].1 + e[j].1);
                    (pr, pi) = (pr * sr - pi * si, pr * si + pi * sr);
                    let d = 1.0_f64.max(e[i].0.hypot(e[i].1) + e[j].0.hypot(e[j].1));
                    smin = smin.min(sr.hypot(si) / d);
                }
            }
            let scaled = psi_h(&e);
            assert!(scaled * pr > 0.0, "{scaled} {pr}");
            // The modulus is that of the smallest scaled factor.
            assert!(
                (scaled.abs() - smin).abs() <= 1e-10 * smin,
                "{scaled} {smin}"
            );
        }
    }

    #[test]
    fn many_small_factors_do_not_underflow() {
        // A pair mu +- i and 38 slow real modes near -1e-3: 703 slow pairs whose plain
        // scaled product is far below the smallest f64.
        for mu in [-1e-3, -1e-9, 1e-9, 1e-3] {
            let mut e = vec![(mu, 1.0), (mu, -1.0)];
            e.extend((0..38).map(|k| (-1e-3 * (1.0 + k as f64 / 100.0), 0.0)));
            let v = psi_h(&e);
            // The smallest factor is 2 mu / max(1, 2 |mu + i|). The 703 negative slow
            // factors flip the sign and the cross factors pair up to a positive phase.
            let want = -mu / (mu * mu + 1.0).sqrt();
            assert!((v - want).abs() <= 1e-8 * want.abs(), "mu {mu}: {v}");
            if mu < 0.0 {
                assert!(v > 0.0, "mu {mu}: {v}");
            } else {
                assert!(v < 0.0, "mu {mu}: {v}");
            }
        }
    }

    #[test]
    fn a_tie_for_the_smallest_factor_gives_one_value() {
        // 0.2 / (2 |0.1 + i|) = 0.4 / (2 |0.2 + 2i|): the two conjugate pairs tie.
        let e = [(0.1, 1.0), (0.1, -1.0), (0.2, 2.0), (0.2, -2.0)];
        let v = psi_h(&e);
        let mut r = e;
        r.reverse();
        assert_eq!(v, psi_h(&r));
        let want = 0.1 / 0.1_f64.hypot(1.0);
        assert!((v - want).abs() < 1e-15, "{v} {want}");
    }

    #[test]
    fn an_exact_zero_factor_gives_zero() {
        let e = [(0.0, 1.0), (0.0, -1.0), (0.0, 2.0), (0.0, -2.0)];
        assert_eq!(psi_h(&e), 0.0);
        assert_eq!(psi_h_relative(&e, 0.0), 0.0);
        assert_eq!(psi_h_log(&e), f64::NEG_INFINITY);
    }

    #[test]
    fn relative_value_is_the_plain_product_over_a_constant() {
        // mu +- i next to the real pair 0.3, -(0.3 + c). The bounded psi_H has the size of
        // the factor -c for |mu| > c, but the relative value stays linear in mu.
        let c = 1e-12;
        let eigs = |mu: f64| [(mu, 1.0), (mu, -1.0), (0.3, 0.0), (-(0.3 + c), 0.0)];
        // The factor 0.3 - (0.3 + c) as f64 rounds it, so the reference uses the rounded value.
        let ce = (0.3 + c) - 0.3;
        let plain = |mu: f64| {
            2.0 * mu * -ce * (mu + 0.3).hypot(1.0).powi(2) * (mu - 0.3 - c).hypot(1.0).powi(2)
        };
        let l = psi_h_log(&eigs(-0.05));
        assert!((l - plain(-0.05).abs().ln()).abs() < 1e-12);
        for mu in [-0.05, -1e-6, -1e-9, 1e-9, 0.02] {
            let v = psi_h_relative(&eigs(mu), l);
            let want = plain(mu) / plain(-0.05).abs();
            assert!(
                (v - want).abs() <= 1e-10 * want.abs(),
                "mu {mu}: {v} {want}"
            );
            assert_eq!(v.signum(), psi_h(&eigs(mu)).signum(), "mu {mu}");
        }
        assert_eq!(psi_h(&eigs(-1e-6)), psi_h(&eigs(-1e-9)));
    }

    #[test]
    fn relative_value_with_many_small_factors_is_finite() {
        let eigs = |mu: f64| {
            let mut e = vec![(mu, 1.0), (mu, -1.0)];
            e.extend((0..38).map(|k| (-1e-3 * (1.0 + k as f64 / 100.0), 0.0)));
            e
        };
        let l = psi_h_log(&eigs(-1e-3));
        assert!(l.is_finite());
        // About mu / -1e-3, since the slow factors barely move.
        let v = psi_h_relative(&eigs(1e-9), l);
        assert!(v < 0.0 && (v.abs() - 1e-6).abs() < 1e-8, "{v}");
    }

    /// Sixty-five equal factors put the zero at order 65, so the product falls below f64 long
    /// before its factor is 0. The value keeps the sign and is not read as the zero.
    #[test]
    fn a_relative_value_below_f64_keeps_its_sign() {
        let eigs = |a: f64| {
            let mut e = vec![(a, 0.0)];
            e.extend([(-1e-6, 0.0); 65]);
            e
        };
        let l = psi_h_log(&eigs(-0.1));
        // 65 factors a - 1e-6: (4e-7 / 0.1)^65 is about 1e-351.
        assert_eq!(psi_h_relative(&eigs(1.4e-6), l), f64::MIN_POSITIVE);
        assert_eq!(psi_h_relative(&eigs(0.6e-6), l), -f64::MIN_POSITIVE);
        assert_eq!(psi_h_relative(&eigs(1e-6), l), 0.0);
    }

    #[test]
    fn nan_input_gives_nan() {
        assert!(psi_h(&[(f64::NAN, 0.0), (1.0, 0.0)]).is_nan());
    }

    #[test]
    fn zero_kinds() {
        // Hopf: +- 2i and a stable real eigenvalue.
        let e = [(-3.0, 0.0), (0.0, 2.0), (0.0, -2.0)];
        assert_eq!(classify_h_zero(&e), HopfZero::Hopf);
        // Neutral saddle: +-1.
        let e = [(1.0, 0.0), (-1.0, 0.0), (-4.0, 0.0)];
        assert_eq!(classify_h_zero(&e), HopfZero::NeutralSaddle);
        // Conjugate pair with a tiny imaginary part is not Hopf.
        let e = [(0.0, 1e-12), (0.0, -1e-12)];
        assert_eq!(classify_h_zero(&e), HopfZero::NeutralSaddle);
        // Complex +-lambda that is not a conjugate pair.
        let e = [(1.0, 1.0), (-1.0, -1.0)];
        assert_eq!(classify_h_zero(&e), HopfZero::NeutralSaddle);
        assert_eq!(classify_h_zero(&[(1.0, 0.0)]), HopfZero::NoPair);
        // The smallest scaled pair decides, not a larger one.
        let e = [(0.0, 5.0), (0.0, -5.0), (2.0, 0.0), (-2.1, 0.0)];
        assert_eq!(classify_h_zero(&e), HopfZero::Hopf);
    }

    /// `psi_h` as two loops over the pairs, the sign with the logarithms and then the
    /// smallest factor.
    fn psi_h_two_passes(eigs: &[(f64, f64)]) -> f64 {
        if eigs.iter().any(|&(r, i)| r.is_nan() || i.is_nan()) {
            return f64::NAN;
        }
        let (sign, _) = product_sign_log(eigs, &[]);
        if sign == 0.0 {
            return 0.0;
        }
        let mut smin = f64::INFINITY;
        for (i, &(ar, ai)) in eigs.iter().enumerate() {
            for &(br, bi) in &eigs[i + 1..] {
                let d = 1.0_f64.max(ar.hypot(ai) + br.hypot(bi));
                smin = smin.min((ar + br).hypot(ai + bi) / d);
            }
        }
        if smin.is_infinite() { 1.0 } else { sign * smin }
    }

    #[test]
    fn psi_h_has_the_bits_of_two_passes() {
        let inf = f64::INFINITY;
        let mut lists: Vec<Vec<(f64, f64)>> = vec![
            vec![],
            vec![(2.0, 0.0)],
            vec![(1.0, 0.0), (-1.0, 0.0)],
            vec![(0.0, 2.0), (0.0, -2.0), (-3.0, 0.0)],
            vec![(0.0, 0.0), (0.0, 0.0)],
            vec![(0.0, 0.0), (-0.0, -0.0), (1.0, 0.0)],
            vec![(1.0, 0.0), (1.0, 0.0), (1.0, 0.0)],
            vec![(3.0, 0.0), (-3.0, 0.0), (inf, 0.0)],
            vec![(inf, 0.0), (-inf, 0.0)],
            vec![(inf, 0.0), (-inf, 0.0), (-1.0, 0.0)],
            vec![(inf, 0.0), (inf, 0.0)],
            vec![(0.0, inf), (0.0, -inf), (-1.0, 0.0)],
            vec![(f64::MAX, 0.0), (f64::MAX, 0.0), (-1.0, 0.0)],
            vec![(f64::MIN_POSITIVE, 0.0), (-f64::MIN_POSITIVE, 5e-324)],
            vec![(f64::NAN, 0.0), (1.0, 0.0)],
            vec![(1.0, 0.0), (0.0, f64::NAN)],
        ];
        // Real and paired eigenvalues around the sizes at which the moduli move to the heap.
        let mut seed = 1_u64;
        let mut next = move || {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
            (seed >> 11) as f64 / (1_u64 << 52) as f64 - 1.0
        };
        for n in [2, 3, 5, 15, 16, 17, 18, 40, 41] {
            let mut e: Vec<(f64, f64)> = Vec::new();
            while e.len() + 2 <= n {
                let (r, i) = (10.0 * next(), 3.0 * next());
                if next() < 0.0 {
                    e.extend([(r, i), (r, -i)]);
                } else {
                    e.extend([(r, 0.0), (i, 0.0)]);
                }
            }
            e.resize(n, (next(), 0.0));
            lists.push(e);
        }
        for e in &lists {
            assert_eq!(psi_h(e).to_bits(), psi_h_two_passes(e).to_bits(), "{e:?}");
        }
    }

    fn bits(e: &[(f64, f64)]) -> Vec<(u64, u64)> {
        e.iter().map(|&(r, i)| (r.to_bits(), i.to_bits())).collect()
    }

    #[test]
    fn a_memo_gives_the_bits_of_eigenvalues() {
        let mut memo = EigenMemo::default();
        let matrices: [(&[f64], usize); 7] = [
            (&[-2.0], 1),
            (&[0.0], 1),
            (&[-0.0], 1),
            (&[1.0, 2.0, -3.0, 0.5], 2),
            (&[1.0, 2.0, -3.0, 0.5 + f64::EPSILON], 2),
            (&[2.0, 0.0, 0.0, 2.0], 2),
            (&[1.0, -4.0, 1.0, 1.0], 2),
        ];
        for (a, n) in matrices.into_iter().chain(matrices) {
            let want = bits(&eigenvalues(a, n).unwrap());
            // The second call takes the kept values.
            for _ in 0..2 {
                assert_eq!(bits(&memo.eigenvalues(a, n).unwrap()), want, "{a:?}");
            }
        }
    }

    #[test]
    fn a_memo_computes_again_when_a_bit_changes() {
        let mut memo = EigenMemo::default();
        let a = [1.0, 0.0, 0.0, 2.0];
        memo.eigenvalues(&a, 2).unwrap();
        // Values that no computation gives show which call takes the kept ones.
        memo.values = vec![(7.0, 7.0); 2];
        assert_eq!(memo.eigenvalues(&a, 2).unwrap(), [(7.0, 7.0); 2]);
        for other in [
            [1.0, -0.0, 0.0, 2.0],
            [1.0, 0.0, 0.0, 2.0 + f64::EPSILON * 2.0],
        ] {
            memo.matrix = a.to_vec();
            memo.values = vec![(7.0, 7.0); 2];
            let got = memo.eigenvalues(&other, 2).unwrap();
            assert_eq!(bits(&got), bits(&eigenvalues(&other, 2).unwrap()));
        }
        memo.matrix = vec![2.0];
        memo.values = vec![(7.0, 7.0)];
        assert_eq!(memo.eigenvalues(&a, 2).unwrap().len(), 2);
    }

    #[test]
    fn a_memo_keeps_no_failed_computation() {
        let mut memo = EigenMemo::default();
        let bad = [f64::NAN, 0.0, 0.0, 1.0];
        let good = [-1.0, 0.0, 0.0, -2.0];
        for _ in 0..2 {
            assert_eq!(memo.eigenvalues(&bad, 2), eigenvalues(&bad, 2));
        }
        let want = bits(&eigenvalues(&good, 2).unwrap());
        assert_eq!(bits(&memo.eigenvalues(&good, 2).unwrap()), want);
        assert!(memo.eigenvalues(&bad, 2).is_err());
        assert!(memo.eigenvalues(&[1.0; 3], 2).is_err());
        assert_eq!(bits(&memo.eigenvalues(&good, 2).unwrap()), want);
        assert_eq!(memo.eigenvalues(&[], 0).unwrap(), []);
        assert_eq!(memo.eigenvalues(&[], 0).unwrap(), []);
    }

    #[test]
    fn a_memo_keeps_no_large_matrix() {
        for (n, kept) in [(MAX_MEMO_STATES, true), (MAX_MEMO_STATES + 1, false)] {
            let mut a = vec![0.0; n * n];
            for i in 0..n {
                a[i + n * i] = -1.0 - i as f64;
            }
            let mut memo = EigenMemo::default();
            memo.eigenvalues(&[1.0], 1).unwrap();
            let got = memo.eigenvalues(&a, n).unwrap();
            assert_eq!(bits(&got), bits(&eigenvalues(&a, n).unwrap()));
            assert_eq!(memo.matrix.len(), if kept { n * n } else { 0 });
            assert_eq!(bits(&memo.eigenvalues(&a, n).unwrap()), bits(&got));
        }
    }

    /// A [`Stub`] with a memo, whose refinement changes the eigenvalues that it is given.
    struct Kept(Vec<f64>, Option<EigenMemo>);
    impl Problem for Kept {
        fn dim(&self) -> usize {
            3
        }
        fn residual(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Ok(())
        }
        fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
            let mut a = self.0.clone();
            a[0] += x[2];
            Ok(Some(a))
        }
        fn eigen_memo(&mut self) -> Option<&mut EigenMemo> {
            self.1.as_mut()
        }
        fn refine_eigenvalues(
            &mut self,
            _: &[f64],
            eigs: &mut [(f64, f64)],
        ) -> Result<(), EngineError> {
            for e in eigs {
                e.0 += 0.25;
            }
            Ok(())
        }
    }

    #[test]
    fn a_point_is_the_same_with_and_without_a_memo() {
        let a = vec![-1.0, 3.0, -3.0, -1.0];
        let mut with = Kept(a.clone(), Some(EigenMemo::default()));
        let mut without = Kept(a, None);
        let opts = Options::default();
        let mut w = Vec::new();
        // The second and third points repeat the matrix of the first, the last two do not.
        for s in [0.0, 0.0, 0.0, 0.5, 0.0] {
            let x = [0.0, 0.0, s];
            let new = evaluate(&mut with, &x, &[0.0, 0.0, 1.0], 1.0, &opts, &mut w).unwrap();
            let old = evaluate(&mut without, &x, &[0.0, 0.0, 1.0], 1.0, &opts, &mut w).unwrap();
            assert_eq!(bits(&new.eigenvalues), bits(&old.eigenvalues), "{s}");
            assert_eq!(
                new.tests.map(f64::to_bits),
                old.tests.map(f64::to_bits),
                "{s}"
            );
        }
        assert!(w.is_empty());
    }
}
