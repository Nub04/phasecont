//! Characteristic roots of `x'(t) = A_0 x(t) + sum_j A_j x(t - tau_j)` (SPEC section 8c).
//!
//! The eigenvalues of a pseudospectral matrix give the starts. Newton's method on the
//! characteristic equation with a normalized null vector refines them, and the result is
//! kept only when the scaled residual is small.

use super::balance::{BADLY_SCALED, root_bound, scaled_copy};
use super::nodes::Nodes;
use crate::error::EngineError;
use pc_linalg::{LinalgError, Lu, eigenvalues, singular_values};
use std::ops::{Add, Mul, Neg, Sub};

/// Largest order `d + r n` of the pseudospectral matrix, `r` the number of states that a
/// delayed term reads.
const MAX_ORDER: usize = 4000;
/// Newton steps per start.
const NEWTON_STEPS: usize = 30;
/// A root is accepted when the scaled residual is at most this.
const RESIDUAL_BOUND: f64 = 1e-12;
/// Newton stops when `|d lambda| <= STEP_TOL (1 + |lambda|)`.
const STEP_TOL: f64 = 1e-13;
/// Roots closer than `DEDUPE_TOL (1 + |lambda|)` are one root.
const DEDUPE_TOL: f64 = 1e-11;
/// Starts with real part down to `re_min - START_SLACK (1 + |re_min|)` are refined.
const START_SLACK: f64 = 1e-6;
/// Eigenvalues of the pseudospectral matrix within `MULTIPLE_TOL (1 + |lambda|)` of a root
/// bound its multiplicity, and the zeros of `det Delta` are counted within a distance of this
/// kind of it.
const MULTIPLE_TOL: f64 = 1e-4;
/// The largest `|Re lambda tau|` whose exponential is formed where `Delta` overflows.
const EXP_REACH: f64 = 1e5;
/// The longest step of the angle on the circle that counts the zeros at a root.
const CIRCLE_STEP: f64 = 0.4;
/// That circle is given up after this many evaluations of `det Delta`, and as many more per
/// copy of the root in the list.
const CIRCLE_SAMPLES: usize = 64;
const CIRCLE_SAMPLES_PER_COPY: usize = 16;
/// Nor evaluates it more than `CIRCLE_WORK / d^3` times.
const CIRCLE_WORK: u64 = 400_000_000;
/// A circle takes at least this many evaluations, with steps of [`CIRCLE_STEP`].
const CIRCLE_LEAST: usize = 17;
/// Rounding that the bound `|lambda| <= |A_0| + sum_j |A_j| exp(-Re lambda tau_j)` of a root
/// is given, relative.
const BOUND_SLACK: f64 = 1e-6;
/// An entry of a sum of products of the matrices counts as 0 when its modulus is at most this
/// part of the sum of the moduli of its terms (SPEC section 8c, "Roots that no delayed term
/// reads").
const ROUNDINGS: f64 = 16.0 * f64::EPSILON;
/// Below this value of `rho(B) tau_max` the starts are the eigenvalues of the equation
/// without delays.
const NO_DELAY: f64 = 1e-8;
/// The line of the second count is `Re lambda = AXIS_OFFSET` times the absolute part of the
/// tolerances.
const AXIS_OFFSET: f64 = 1e-9;
/// The second count evaluates `det Delta` at most `COUNT_WORK / d^3` times and never more
/// than `COUNT_SAMPLES` times.
const COUNT_WORK: u64 = 2_000_000;
const COUNT_SAMPLES: u64 = 100_000;
/// The absolute part of the tolerances is 1 for matrices of a size from 1 to this.
const FLOOR_ONE_TO: f64 = 1e4;
/// Shift of the inverse iteration, relative to `1 + |lambda|`.
pub(super) const SHIFT: f64 = 1e-8;

/// A linear delay equation `x' = A_0 x + sum_j A_j x(t - tau_j)` with real `dim`-square
/// matrices stored row-major.
#[derive(Clone, Debug, PartialEq)]
pub struct LinearDde {
    pub dim: usize,
    pub a0: Vec<f64>,
    /// The delays `tau_j` with their matrices `A_j`.
    pub delays: Vec<(f64, Vec<f64>)>,
}

/// Which roots to look for. There are no defaults: `n` sets the size of the pseudospectral
/// matrix and `re_min` the left edge of the search.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RootOptions {
    /// Degree of the interpolation, at least 1.
    pub n: usize,
    /// Roots with `Re lambda >= re_min` are returned.
    pub re_min: f64,
}

/// A refined characteristic root.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CharRoot {
    pub re: f64,
    pub im: f64,
    /// `||Delta(lambda) v|| / (||v|| s(lambda))` with the scale `s` of SPEC section 8c.
    pub residual: f64,
}

/// The result of [`characteristic_roots`].
#[derive(Clone, Debug, PartialEq)]
pub struct RootSet {
    pub n: usize,
    /// Sorted by real part, then imaginary part, both descending. Complex roots come with
    /// their conjugates.
    pub roots: Vec<CharRoot>,
    /// Eigenvalues of the pseudospectral matrix with `Re >= re_min` that did not refine to
    /// a root, as `(re, im)`. Complex ones come with their conjugates.
    pub unrefined: Vec<(f64, f64)>,
}

#[derive(Clone, Copy, Debug)]
struct C {
    re: f64,
    im: f64,
}

impl C {
    const ZERO: C = C { re: 0.0, im: 0.0 };

    fn new(re: f64, im: f64) -> C {
        C { re, im }
    }

    fn conj(self) -> C {
        C::new(self.re, -self.im)
    }

    fn abs(self) -> f64 {
        self.re.hypot(self.im)
    }

    fn scale(self, s: f64) -> C {
        C::new(self.re * s, self.im * s)
    }

    fn is_finite(self) -> bool {
        self.re.is_finite() && self.im.is_finite()
    }

    /// `exp(-lambda tau)`.
    fn exp_neg(self, tau: f64) -> C {
        let m = pc_ir::hostmath::exp(-self.re * tau);
        let (s, c) = (self.im * tau).sin_cos();
        C::new(m * c, -m * s)
    }
}

impl Add for C {
    type Output = C;
    fn add(self, o: C) -> C {
        C::new(self.re + o.re, self.im + o.im)
    }
}

impl Sub for C {
    type Output = C;
    fn sub(self, o: C) -> C {
        C::new(self.re - o.re, self.im - o.im)
    }
}

impl Mul for C {
    type Output = C;
    fn mul(self, o: C) -> C {
        C::new(
            self.re * o.re - self.im * o.im,
            self.re * o.im + self.im * o.re,
        )
    }
}

impl Neg for C {
    type Output = C;
    fn neg(self) -> C {
        C::new(-self.re, -self.im)
    }
}

fn bad(msg: impl Into<String>) -> EngineError {
    EngineError::BadProblem(msg.into())
}

fn check_matrix(name: &str, a: &[f64], d: usize) -> Result<(), EngineError> {
    if a.len() != d * d {
        return Err(bad(format!(
            "{name} has {} entries, expected {}",
            a.len(),
            d * d
        )));
    }
    if a.iter().any(|v| !v.is_finite()) {
        return Err(bad(format!("{name} has a NaN or infinite entry")));
    }
    Ok(())
}

/// Checks the input and returns the states that a delayed term reads.
fn validate(p: &LinearDde, o: &RootOptions) -> Result<Vec<usize>, EngineError> {
    let d = p.dim;
    if d == 0 {
        return Err(bad("dim must be at least 1"));
    }
    if d > MAX_ORDER {
        return Err(bad(format!("dim {d} is too large")));
    }
    check_matrix("a0", &p.a0, d)?;
    if p.delays.is_empty() {
        return Err(bad("at least one delay is required"));
    }
    for (j, (tau, a)) in p.delays.iter().enumerate() {
        if !tau.is_finite() || *tau <= 0.0 {
            return Err(bad(format!("delay {j} is {tau}, it must be positive")));
        }
        check_matrix(&format!("the matrix of delay {j}"), a, d)?;
    }
    if o.n == 0 {
        return Err(bad("n must be at least 1"));
    }
    let read = delayed_states(p);
    let r = read.len();
    // One node block stays counted where nothing is read delayed, so that n stays bounded.
    o.n.checked_mul(r.max(1))
        .and_then(|m| m.checked_add(d))
        .filter(|&m| m <= MAX_ORDER)
        .ok_or_else(|| {
            bad(if r == d {
                format!("dim * (n + 1) must be at most {MAX_ORDER}")
            } else {
                let sum = if r == 0 {
                    format!("the number of states ({d}) plus n")
                } else {
                    format!(
                        "the number of states ({d}) plus n times the number of states read \
                         with a delay ({r})"
                    )
                };
                // With more states than this no n passes.
                let hint = if d + r.max(1) <= MAX_ORDER {
                    "; use a smaller n"
                } else {
                    ""
                };
                format!("{sum} must be at most {MAX_ORDER}{hint}")
            })
        })?;
    if !o.re_min.is_finite() {
        return Err(bad("re_min must be finite"));
    }
    let order = d + r * o.n;
    pc_linalg::room(order, order)?;
    Ok(read)
}

/// The states that a delayed term reads: the columns that are not zero in some `A_j`. Only
/// these need history nodes.
pub(super) fn delayed_states(p: &LinearDde) -> Vec<usize> {
    let d = p.dim;
    (0..d)
        .filter(|&c| {
            p.delays
                .iter()
                .any(|(_, a)| a.iter().skip(c).step_by(d).any(|v| *v != 0.0))
        })
        .collect()
}

/// The pseudospectral matrix `B_n` of order `d + r n`, column-major, where `read` holds the
/// `r` states of [`delayed_states`] (SPEC section 8c, "States that no delayed term reads").
/// The first `d` places are `x(t)`, then each node `k >= 1` has the `r` states that are read.
/// With `r = d` it is the matrix `A_n` of the block form.
fn assemble(p: &LinearDde, read: &[usize], nodes: &Nodes, n: usize) -> Vec<f64> {
    let d = p.dim;
    let r = read.len();
    let order = d + r * n;
    let mut a = vec![0.0; order * order];
    // Row block 0: A_0 on the first block column plus the interpolated delay terms.
    for (row, line) in p.a0.chunks(d).enumerate() {
        for (c, v) in line.iter().enumerate() {
            a[c * order + row] += v;
        }
    }
    for (tau, aj) in &p.delays {
        let l = nodes.lagrange_at(-tau);
        for (k, lk) in l.iter().enumerate() {
            if *lk == 0.0 {
                continue;
            }
            for (row, line) in aj.chunks(d).enumerate() {
                if k == 0 {
                    for (c, v) in line.iter().enumerate() {
                        a[c * order + row] += lk * v;
                    }
                } else {
                    for (m, &c) in read.iter().enumerate() {
                        a[(d + (k - 1) * r + m) * order + row] += lk * line[c];
                    }
                }
            }
        }
    }
    // Row blocks i >= 1: the differentiation matrix times the identity. The sample at the
    // node 0 is the state itself.
    for i in 1..=n {
        let first = d + (i - 1) * r;
        for (m, &c) in read.iter().enumerate() {
            a[c * order + first + m] = nodes.diff(i, 0);
        }
        for k in 1..=n {
            let dik = nodes.diff(i, k);
            for m in 0..r {
                a[(d + (k - 1) * r + m) * order + first + m] = dik;
            }
        }
    }
    a
}

/// `(D_ik)` for `i, k >= 1`, column-major. Its eigenvalues are those of `A_n` that
/// [`assemble`] leaves out, `d - r` times each. They approximate no root, but Newton carries
/// some of them to a root that no eigenvalue of `B_n` is near when `n` is small.
fn node_matrix(nodes: &Nodes, n: usize) -> Vec<f64> {
    let mut a = vec![0.0; n * n];
    for k in 1..=n {
        for i in 1..=n {
            a[(k - 1) * n + i - 1] = nodes.diff(i, k);
        }
    }
    a
}

/// `Delta(lambda)` and `Delta'(lambda)`, row-major.
fn delta(p: &LinearDde, lam: C) -> (Vec<C>, Vec<C>) {
    let d = p.dim;
    let mut dl = vec![C::ZERO; d * d];
    let mut dp = vec![C::ZERO; d * d];
    for r in 0..d {
        for c in 0..d {
            dl[r * d + c] = C::new(-p.a0[r * d + c], 0.0);
        }
        dl[r * d + r] = dl[r * d + r] + lam;
        dp[r * d + r] = C::new(1.0, 0.0);
    }
    for (tau, a) in &p.delays {
        let e = lam.exp_neg(*tau);
        for i in 0..d * d {
            dl[i] = dl[i] - e.scale(a[i]);
            dp[i] = dp[i] + e.scale(tau * a[i]);
        }
    }
    (dl, dp)
}

/// The real embedding of the complex `k`-square row-major matrix `m`, column-major of order
/// `2k`: `[[Re, -Im], [Im, Re]]`.
fn embed(m: &[C], k: usize) -> Vec<f64> {
    let n = 2 * k;
    let mut out = vec![0.0; n * n];
    for r in 0..k {
        for c in 0..k {
            let z = m[r * k + c];
            out[c * n + r] = z.re;
            out[(k + c) * n + r] = -z.im;
            out[c * n + k + r] = z.im;
            out[(k + c) * n + k + r] = z.re;
        }
    }
    out
}

/// The square root of `sum`, the sum of the squares of `values`; where that sum is no normal
/// number, so that a square has under- or overflowed, each value is first divided by the
/// largest one (SPEC section 8c, "Size of the numbers").
fn root_of_squares(sum: f64, values: impl Iterator<Item = f64> + Clone) -> f64 {
    if sum.is_normal() || sum.is_nan() {
        return sum.sqrt();
    }
    let top = values.clone().fold(0.0_f64, |m, v| m.max(v.abs()));
    if top == 0.0 || !top.is_finite() {
        return top;
    }
    top * values.map(|v| (v / top) * (v / top)).sum::<f64>().sqrt()
}

fn frobenius(a: &[f64]) -> f64 {
    root_of_squares(a.iter().map(|v| v * v).sum(), a.iter().copied())
}

/// `x 2^e`, also where `2^e` alone is out of range.
fn times_pow2(x: f64, e: i64) -> f64 {
    let e = e.clamp(-3000, 3000);
    let power = |k: i64| f64::from_bits(((k + 1023) as u64) << 52);
    let third = e / 3;
    x * power(third) * power(third) * power(e - 2 * third)
}

/// The binary exponent of a finite `x` that is not 0 (-1023 for a subnormal one).
fn exponent_of(x: f64) -> i64 {
    ((x.to_bits() >> 52) & 0x7ff) as i64 - 1023
}

/// `exp(x)` as `m 2^k` with `m` from 0.7 to 1.5. Beyond `|x| = EXP_REACH` the value at that
/// bound is given, which dwarfs or vanishes beside every number of a double.
fn exp_parts(x: f64) -> (f64, i64) {
    // ln 2 in two parts (Cody and Waite), so that `k ln 2` is taken away without its rounding.
    const LN2_HI: f64 = f64::from_bits(0x3fe6_2e42_fee0_0000);
    const LN2_LO: f64 = f64::from_bits(0x3dea_39ef_3579_3c76);
    let x = x.clamp(-EXP_REACH, EXP_REACH);
    let k = (x * std::f64::consts::LOG2_E).round();
    (
        pc_ir::hostmath::exp((x - k * LN2_HI) - k * LN2_LO),
        k as i64,
    )
}

/// Whether no entry of [`delta`] can overflow, from the norms alone: a bound that costs one
/// exponential for each delay. A zero matrix whose exponential overflows makes it false, as
/// their product is not a number.
fn surely_finite(p: &LinearDde, norms: &(f64, Vec<f64>), lam: C) -> bool {
    let bound = p
        .delays
        .iter()
        .zip(&norms.1)
        .fold(lam.abs() + norms.0, |s, ((tau, _), nj)| {
            s + pc_ir::hostmath::exp(-lam.re * tau) * (nj * tau.max(1.0))
        });
    bound <= f64::MAX / 16.0
}

/// [`delta`], and where an entry of it or of its derivative overflows, both with row `i` times
/// `2^-shift[i]`, which brings its largest term near 1; `shift` is empty else. A scaling of the
/// rows leaves the null vectors, the Newton step, `arg det Delta` and `Delta^-1 Delta'` as
/// they are.
fn delta_rows(p: &LinearDde, norms: &(f64, Vec<f64>), lam: C) -> (Vec<C>, Vec<C>, Vec<i64>) {
    let (dl, dp) = delta(p, lam);
    if surely_finite(p, norms, lam) || dl.iter().chain(&dp).all(|z| z.is_finite()) {
        return (dl, dp, Vec::new());
    }
    let d = p.dim;
    // exp(-lambda tau) of each delay as a number of size 1 and its power of two.
    let factors: Vec<(C, i64)> = p
        .delays
        .iter()
        .map(|(tau, _)| {
            let (m, k) = exp_parts(-lam.re * tau);
            let (s, c) = (lam.im * tau).sin_cos();
            (C::new(m * c, -m * s), k)
        })
        .collect();
    let mut shift = vec![0_i64; d];
    for ((tau, a), &(_, k)) in p.delays.iter().zip(&factors) {
        for (row, line) in shift.iter_mut().zip(a.chunks(d)) {
            for &v in line.iter().filter(|v| **v != 0.0) {
                *row = (*row).max(k + exponent_of(v) + exponent_of(tau.max(1.0)));
            }
        }
    }
    let mut dl = vec![C::ZERO; d * d];
    let mut dp = vec![C::ZERO; d * d];
    for r in 0..d {
        for c in 0..d {
            dl[r * d + c] = C::new(times_pow2(-p.a0[r * d + c], -shift[r]), 0.0);
        }
        let one = times_pow2(1.0, -shift[r]);
        dl[r * d + r] = dl[r * d + r] + C::new(times_pow2(lam.re, -shift[r]), lam.im * one);
        dp[r * d + r] = C::new(one, 0.0);
    }
    for ((tau, a), &(e, k)) in p.delays.iter().zip(&factors) {
        for (i, &v) in a.iter().enumerate().filter(|(_, v)| **v != 0.0) {
            // The entry and the delay as numbers of size 1 too, so that no product overflows.
            let (ev, et) = (exponent_of(v), exponent_of(*tau));
            let (v, tau) = (times_pow2(v, -ev), times_pow2(*tau, -et));
            let at = k + ev - shift[i / d];
            let t = e.scale(v);
            dl[i] = dl[i] - C::new(times_pow2(t.re, at), times_pow2(t.im, at));
            let t = e.scale(tau * v);
            dp[i] = dp[i] + C::new(times_pow2(t.re, at + et), times_pow2(t.im, at + et));
        }
    }
    (dl, dp, shift)
}

/// The scale `s(lambda)` of the residual.
fn scale(p: &LinearDde, norms: &(f64, Vec<f64>), lam: C) -> f64 {
    let mut s = lam.abs() + norms.0;
    for ((tau, _), nj) in p.delays.iter().zip(&norms.1) {
        // A zero matrix adds nothing, also where its exponential overflows.
        if *nj != 0.0 {
            s += nj * pc_ir::hostmath::exp(-lam.re * tau);
        }
    }
    s
}

fn norm2(v: &[C]) -> f64 {
    root_of_squares(
        v.iter().map(|z| z.re * z.re + z.im * z.im).sum(),
        v.iter().flat_map(|z| [z.re, z.im]),
    )
}

fn mat_vec(m: &[C], v: &[C], d: usize) -> Vec<C> {
    (0..d)
        .map(|r| (0..d).fold(C::ZERO, |acc, c| acc + m[r * d + c] * v[c]))
        .collect()
}

/// Newton's method from the start `start`. Returns the root and its scaled residual, or
/// `None` when a factorization is singular or an iterate is not finite.
///
/// A real start stays on the real axis. When that run does not settle, the start can be a
/// complex pair that the eigensolver returned as two real values, which happens for a pair
/// `+-i omega` with omega near the square root of the eigensolver's rounding. The last real
/// iterate then has a residual near omega^2, which can be below the acceptance bound, so the
/// start is run again from `start.re + i max(|start.re|, sqrt(eps)(1 + |start|))` and the
/// result with the smaller residual is kept.
///
/// A run that ends above the acceptance bound gives the iterate with the smallest residual at
/// or below the bound, where it had one: at a double root the Jacobian is singular, and the step
/// after the one that found the root can leave it.
#[cfg(test)]
fn refine(p: &LinearDde, norms: &(f64, Vec<f64>), start: C) -> Option<(C, f64)> {
    refine_marked(p, norms, start).map(|(lam, rho, _)| (lam, rho))
}

/// What [`refine_marked`] gives.
type Refined = Option<(C, f64, bool)>;

/// [`refine`] with a flag that says that the root is an earlier iterate of a run that ended
/// above the bound.
fn refine_marked(p: &LinearDde, norms: &(f64, Vec<f64>), start: C) -> Refined {
    let (mut best, mut second) = (None, None);
    match last_iterate(p, norms, start, &mut best, &mut second) {
        Some((lam, rho)) if rho <= RESIDUAL_BOUND => Some((lam, rho, false)),
        out => match best.or(second) {
            Some((lam, rho)) => Some((lam, rho, true)),
            None => out.map(|(lam, rho)| (lam, rho, false)),
        },
    }
}

/// The start beside the axis of the real value `re`, for a system with the tolerance floor
/// `floor`.
fn beside(re: f64, floor: f64) -> C {
    C::new(re, re.abs().max(f64::EPSILON.sqrt() * (floor + re.abs())))
}

/// The result of [`refine`] by the last iterates alone; `best` and `second` take the best
/// iterate of the first and of the second run.
fn last_iterate(
    p: &LinearDde,
    norms: &(f64, Vec<f64>),
    start: C,
    best: &mut Option<(C, f64)>,
    second: &mut Option<(C, f64)>,
) -> Option<(C, f64)> {
    let (lam, rho, settled) = newton(p, norms, start, best)?;
    if start.im == 0.0 && !settled {
        let from = beside(start.re, tolerance_floor(norms));
        if let Some((other, r, _)) = newton(p, norms, from, second)
            && (r < rho || !rho.is_finite())
        {
            return Some((other, r));
        }
    }
    rho.is_finite().then_some((lam, rho))
}

/// One Newton run of [`refine`]: the last iterate, its scaled residual and whether a step
/// met the step tolerance. `None` when no start vector can be computed or an iterate is not
/// finite. A Jacobian that cannot be factored ends the iteration, and the residual then
/// decides. `best` takes the iterate with the smallest residual that is at or below the bound.
fn newton(
    p: &LinearDde,
    norms: &(f64, Vec<f64>),
    start: C,
    best: &mut Option<(C, f64)>,
) -> Option<(C, f64, bool)> {
    let d = p.dim;
    let real = start.im == 0.0;
    let floor = tolerance_floor(norms);
    // Start vector: two steps of inverse iteration at a shifted eigenvalue.
    let shifted = C::new(start.re + SHIFT * (floor + start.abs()), start.im);
    let factor = Factor::new(&embed(&delta_rows(p, norms, shifted).0, d), 2 * d)?;
    let mut v: Vec<C> = (0..d)
        .map(|i| C::new(1.0 + i as f64 / (d as f64 + 1.0), 0.0))
        .collect();
    for _ in 0..2 {
        let mut rhs: Vec<f64> = v.iter().map(|z| z.re).collect();
        rhs.extend(v.iter().map(|z| z.im));
        factor.solve(&mut rhs)?;
        v = (0..d).map(|i| C::new(rhs[i], rhs[d + i])).collect();
        let nrm = norm2(&v);
        if !nrm.is_finite() || nrm == 0.0 {
            return None;
        }
        for z in &mut v {
            *z = z.scale(1.0 / nrm);
        }
    }
    // The normalization c^H v = 1 stays fixed during the iteration.
    let vhv: f64 = v.iter().map(|z| z.re * z.re + z.im * z.im).sum();
    let c: Vec<C> = v.iter().map(|z| z.scale(1.0 / vhv)).collect();
    let mut lam = start;
    let k = d + 1;
    let mut settled = false;
    for _ in 0..NEWTON_STEPS {
        let (dl, dp, shift) = delta_rows(p, norms, lam);
        let dv = mat_vec(&dl, &v, d);
        let dpv = mat_vec(&dp, &v, d);
        let rho = scaled_residual(p, norms, lam, &dv, &v, &shift);
        if rho <= RESIDUAL_BOUND && best.is_none_or(|(_, least)| rho < least) {
            *best = Some((lam, rho));
        }
        let chv = (0..d).fold(C::ZERO, |acc, i| acc + c[i].conj() * v[i]);
        let mut j = vec![C::ZERO; k * k];
        for r in 0..d {
            for col in 0..d {
                j[r * k + col] = dl[r * d + col];
            }
            j[r * k + d] = dpv[r];
        }
        for col in 0..d {
            j[d * k + col] = c[col].conj();
        }
        let mut rhs = Vec::with_capacity(2 * k);
        rhs.extend(dv.iter().map(|z| -z.re));
        rhs.push(-(chv.re - 1.0));
        rhs.extend(dv.iter().map(|z| -z.im));
        rhs.push(-chv.im);
        if Factor::new(&embed(&j, k), 2 * k)
            .and_then(|f| f.solve(&mut rhs))
            .is_none()
        {
            break;
        }
        for i in 0..d {
            v[i] = v[i] + C::new(rhs[i], rhs[k + i]);
        }
        let step = C::new(rhs[d], rhs[k + d]);
        lam = lam + step;
        if real {
            lam.im = 0.0;
            for z in &mut v {
                z.im = 0.0;
            }
        }
        if !lam.is_finite() || v.iter().any(|z| !z.is_finite()) {
            return None;
        }
        if step.abs() <= STEP_TOL * (floor + lam.abs()) {
            settled = true;
            break;
        }
    }
    let (dl, _, shift) = delta_rows(p, norms, lam);
    let rho = scaled_residual(p, norms, lam, &mat_vec(&dl, &v, d), &v, &shift);
    // Where Delta overflows, |lambda| can be so large that every step passes the step test.
    let settled = settled && (shift.is_empty() || rho <= RESIDUAL_BOUND);
    Some((lam, rho, settled))
}

/// `|Delta(lambda) v| / (|v| s(lambda))`, where `dv` is `Delta(lambda) v` with row `i` times
/// `2^-shift[i]`, `shift` being that of [`delta_rows`].
fn scaled_residual(
    p: &LinearDde,
    norms: &(f64, Vec<f64>),
    lam: C,
    dv: &[C],
    v: &[C],
    shift: &[i64],
) -> f64 {
    if shift.is_empty() {
        let s = scale(p, norms, lam);
        if s.is_finite() {
            let top = norm2(dv);
            // An exact null vector has the residual 0 also where the scale s(lambda) is 0.
            return if top == 0.0 {
                0.0
            } else {
                top / (norm2(v) * s)
            };
        }
    }
    // s(lambda) overflows: it and Delta v are taken as multiples of one large power of two.
    let factors: Vec<(f64, i64)> = p
        .delays
        .iter()
        .map(|(tau, _)| exp_parts(-lam.re * tau))
        .collect();
    let terms = factors.iter().zip(&norms.1).filter(|(_, nj)| **nj != 0.0);
    let large = terms
        .clone()
        .fold(0, |big: i64, ((_, k), &nj)| big.max(k + exponent_of(nj)));
    let s = terms.fold(
        times_pow2(lam.abs() + norms.0, -large),
        |s, (&(m, k), &nj)| {
            let e = exponent_of(nj);
            s + m * times_pow2(nj, -e) * times_pow2(1.0, k + e - large)
        },
    );
    let rows: Vec<C> = dv
        .iter()
        .enumerate()
        .map(|(i, z)| {
            let at = shift.get(i).copied().unwrap_or(0) - large;
            C::new(times_pow2(z.re, at), times_pow2(z.im, at))
        })
        .collect();
    let top = norm2(&rows);
    if top == 0.0 {
        0.0
    } else {
        top / (norm2(v) * s)
    }
}

/// A factorization of a real square matrix for one Newton or inverse iteration step. These
/// matrices are close to singular on purpose, so a matrix that `Lu` calls singular is
/// factored again by an elimination that refuses only a pivot that is exactly 0.
enum Factor {
    Lu(Lu),
    Near(NearLu),
}

impl Factor {
    /// `a` is `n` by `n`, column-major.
    fn new(a: &[f64], n: usize) -> Option<Factor> {
        match Lu::new(a, n) {
            Ok(lu) => Some(Factor::Lu(lu)),
            Err(LinalgError::Singular) => NearLu::new(a, n).map(Factor::Near),
            Err(_) => None,
        }
    }

    /// Overwrites `b` with the solution; `None` when it is not finite.
    fn solve(&self, b: &mut [f64]) -> Option<()> {
        match self {
            Factor::Lu(lu) => lu.solve(b).ok()?,
            Factor::Near(lu) => lu.solve(b),
        }
        b.iter().all(|v| v.is_finite()).then_some(())
    }
}

/// Gaussian elimination with partial pivoting, column-major.
struct NearLu {
    n: usize,
    a: Vec<f64>,
    /// Row exchanged with row `k` at step `k`.
    swaps: Vec<usize>,
}

impl NearLu {
    /// `None` when a pivot is 0 or not finite.
    fn new(a: &[f64], n: usize) -> Option<NearLu> {
        let mut a = a.to_vec();
        let mut swaps = Vec::with_capacity(n);
        for k in 0..n {
            let p = (k..n).max_by(|&i, &j| a[i + n * k].abs().total_cmp(&a[j + n * k].abs()))?;
            swaps.push(p);
            for c in 0..n {
                a.swap(k + n * c, p + n * c);
            }
            let pivot = a[k + n * k];
            if pivot == 0.0 || !pivot.is_finite() {
                return None;
            }
            for i in k + 1..n {
                a[i + n * k] /= pivot;
            }
            for c in k + 1..n {
                let top = a[k + n * c];
                for i in k + 1..n {
                    a[i + n * c] -= a[i + n * k] * top;
                }
            }
        }
        Some(NearLu { n, a, swaps })
    }

    fn solve(&self, b: &mut [f64]) {
        let n = self.n;
        for (k, &p) in self.swaps.iter().enumerate() {
            b.swap(k, p);
        }
        for k in 0..n {
            for i in k + 1..n {
                b[i] -= self.a[i + n * k] * b[k];
            }
        }
        for k in (0..n).rev() {
            b[k] /= self.a[k + n * k];
            for i in 0..k {
                b[i] -= self.a[i + n * k] * b[k];
            }
        }
    }
}

/// The Frobenius norms of `A_0` and of every `A_j`.
fn frobenius_norms(p: &LinearDde) -> (f64, Vec<f64>) {
    (
        frobenius(&p.a0),
        p.delays.iter().map(|(_, a)| frobenius(a)).collect(),
    )
}

/// The size that stands beside `|lambda|` in the absolute part of a tolerance: 1 while the
/// matrices have a size from 1 to 1e4, and in proportion to their size outside, so that
/// another unit of time moves the tolerances with the roots. 1 when all matrices are 0.
fn tolerance_floor(norms: &(f64, Vec<f64>)) -> f64 {
    let size = norms.0 + norms.1.iter().sum::<f64>();
    if size == 0.0 || (1.0..=FLOOR_ONE_TO).contains(&size) {
        1.0
    } else if size < 1.0 {
        size
    } else {
        size / FLOOR_ONE_TO
    }
}

/// `A_0 + sum_j A_j`, column-major: the matrix of the equation without its delays.
fn without_delays(p: &LinearDde) -> Vec<f64> {
    let d = p.dim;
    let mut out = vec![0.0; d * d];
    for r in 0..d {
        for c in 0..d {
            let k = r * d + c;
            out[c * d + r] = p.delays.iter().fold(p.a0[k], |s, (_, a)| s + a[k]);
        }
    }
    out
}

/// A root of the list being built.
struct Kept {
    root: C,
    residual: f64,
    /// How often it stands in the list (only its copy above the real axis, when it is one
    /// of a pair).
    times: usize,
    /// How many starts ended here, counted like `times`.
    landed: usize,
    /// The largest distance of a counted start's refinement from `root`.
    spread: f64,
    /// Off the real axis beyond the tolerance, so listed with its conjugate.
    pair: bool,
}

/// The number of zeros of `det Delta` inside the circle about `centre`, by the change of its
/// argument. `None` when a point of the circle is a zero, when the steps do not get through
/// in `budget` evaluations and when the change is not near a whole number of turns.
fn circle_count(p: &LinearDde, centre: C, radius: f64, budget: usize) -> Option<usize> {
    let at = |angle: f64| {
        let (s, c) = angle.sin_cos();
        phase(p, centre + C::new(radius * c, radius * s))
    };
    let turn = 2.0 * std::f64::consts::PI;
    let step = |trace: f64| CIRCLE_STEP.min(0.75 / (radius * trace));
    let (mut arg, _, trace) = at(0.0)?;
    let (mut angle, mut h, mut turned) = (0.0, step(trace), 0.0);
    for _ in 0..budget {
        if angle >= turn {
            let n: f64 = turned / turn;
            return ((n - n.round()).abs() < 0.1 && n.round() >= 0.0).then(|| n.round() as usize);
        }
        let h_now = h.min(turn - angle);
        let (next, _, trace) = at(angle + h_now)?;
        let change = wrap(next - arg);
        // A step that is long against the rate of the angle can hide a whole turn.
        if change.abs() > 1.0 || radius * h_now * trace > 1.5 {
            h = 0.5 * h_now;
            continue;
        }
        turned += change;
        angle += h_now;
        arg = next;
        h = step(trace);
    }
    None
}

/// Whether two circles about `lam`, those of `count_multiple` for one root, both hold two zeros
/// of `det Delta` or more. The residual alone does not say that an iterate is a root: its scale
/// grows with `exp(-Re lambda tau)`.
fn two_zeros_at(p: &LinearDde, lam: C, floor: f64, tau_max: f64) -> bool {
    let r = MULTIPLE_TOL * (floor.min(1.0 / tau_max) + lam.abs());
    let budget = (CIRCLE_SAMPLES + 2 * CIRCLE_SAMPLES_PER_COPY)
        .min(usize::try_from(CIRCLE_WORK / (p.dim as u64).pow(3)).unwrap_or(usize::MAX));
    let count = |margin: f64| circle_count(p, lam, margin, budget);
    count(0.5 * r).is_some_and(|zeros| zeros >= 2 && count(r) == Some(zeros))
}

/// Whether `det Delta` has a zero at the value `lam`, which Newton's method ended on with the
/// residual `rho` (SPEC section 8c, "A small residual at a long delay").
fn zero_at(p: &LinearDde, norms: &(f64, Vec<f64>), lam: C, rho: f64, tau_max: f64) -> bool {
    let size = lam.abs();
    let matrices = norms.0 + norms.1.iter().sum::<f64>();
    let s = scale(p, norms, lam);
    // A root has |lambda| <= |A_0| + sum_j |A_j| exp(-Re lambda tau_j) = s - |lambda|.
    if size > (1.0 + BOUND_SLACK) * (s - size) {
        return false;
    }
    // Here the bound says that lambda is a root of Delta + E with E of the size of the
    // rounding of the matrices. A computed 0, which can be an underflow, counts as a residual
    // of the rounding of a double.
    let known = if rho == 0.0 { f64::EPSILON } else { rho };
    if known * s <= RESIDUAL_BOUND * (size + matrices) {
        return true;
    }
    let radius = MULTIPLE_TOL * (size + matrices).min(1.0 / tau_max);
    let budget = (CIRCLE_SAMPLES + 2 * CIRCLE_SAMPLES_PER_COPY)
        .min(usize::try_from(CIRCLE_WORK / (p.dim as u64).pow(3)).unwrap_or(usize::MAX));
    if budget >= CIRCLE_LEAST
        && let Some(zeros) = circle_count(p, lam, radius, budget)
    {
        return zeros > 0;
    }
    // No count, for a large model or in the noise of det Delta: its Newton step, which is
    // 1 / |tr(Delta^-1 Delta')|. Delta is exactly singular at some roots, so the step is also
    // taken from beside the value.
    phase(p, lam)
        .or_else(|| phase(p, lam + C::new(0.25 * radius, 0.0)))
        .is_some_and(|(_, _, trace)| radius * trace >= 1.0)
}

/// Sets `times` where more than one start ended at a place to the number of zeros of
/// `det Delta` there, and never above the number of those starts (SPEC section 8c,
/// "Multiple roots"). How many starts end at a root does not say its multiplicity: the
/// pseudospectral matrix has eigenvalues that are no roots, and Newton carries some of them
/// to a root; and the eigenvalues of a multiple root can lie far from it. `floor` is the
/// absolute part of the tolerances.
///
/// The roots that lie within `r = MULTIPLE_TOL (g + |lambda|)` of each other are one group,
/// with `g` the smaller of `floor` and `1 / tau_max`: `floor` alone follows the largest
/// entry, and one fast state would make `r` as wide as the distance between slow roots. The
/// zeros are counted on two circles about the group; when the two counts differ or cannot
/// be made, the group stays as it is.
///
/// The first `frozen` roots stay as they are; with `frozen > 0` the others are those of the
/// further starts ([`search_roots`]), and they add only what the circles count: in a group with
/// frozen roots the zeros that those do not list, and else that number, or the best root once
/// where no count can be made.
fn count_multiple(p: &LinearDde, kept: &mut [Kept], frozen: usize, floor: f64, tau_max: f64) {
    let near = floor.min(1.0 / tau_max);
    let radius = |k: &Kept| (MULTIPLE_TOL * (near + k.root.abs())).max(2.0 * k.spread);
    let distance = |a: C, b: C| (a - b).abs().min((a - b.conj()).abs());
    let n = kept.len();
    let mut grouped = vec![false; n];
    for first in 0..n {
        if grouped[first] {
            continue;
        }
        grouped[first] = true;
        let mut group = vec![first];
        let mut at = 0;
        while at < group.len() {
            let a = &kept[group[at]];
            for (i, b) in kept.iter().enumerate() {
                if !grouped[i] && distance(a.root, b.root) <= radius(a).max(radius(b)) {
                    grouped[i] = true;
                    group.push(i);
                }
            }
            at += 1;
        }
        if frozen > 0 && group.iter().all(|&i| i < frozen) {
            continue;
        }
        // `kept` is sorted by residual, so the first of the group is its best root; a frozen one
        // comes before the others.
        let best = &kept[first];
        let r = radius(best);
        // The circle of a group at the real axis holds the conjugates as well.
        let axis = group.iter().any(|&i| kept[i].root.im <= radius(&kept[i]));
        let copies = |k: &Kept| if axis && k.pair { 2 } else { 1 };
        let listed: usize = group
            .iter()
            .map(|&i| kept[i].times * copies(&kept[i]))
            .sum();
        let reached: usize = group
            .iter()
            .map(|&i| kept[i].landed * copies(&kept[i]))
            .sum();
        if reached < 2 {
            continue;
        }
        let centre = if axis {
            C::new(best.root.re, 0.0)
        } else {
            best.root
        };
        let extent = group.iter().fold(0.0_f64, |m, &i| {
            m.max((kept[i].root - centre).abs()).max(if axis {
                (kept[i].root.conj() - centre).abs()
            } else {
                0.0
            })
        });
        let outside = (0..n)
            .filter(|i| !group.contains(i))
            .fold(f64::INFINITY, |m, i| m.min(distance(centre, kept[i].root)));
        // Halfway to the nearest root that is not in the group, at most.
        let halfway = 0.5 * (extent + outside);
        // A circle costs `d^3` per evaluation, so a large model ends without a count.
        let budget = (CIRCLE_SAMPLES + CIRCLE_SAMPLES_PER_COPY * reached)
            .min(usize::try_from(CIRCLE_WORK / (p.dim as u64).pow(3)).unwrap_or(usize::MAX));
        let count = |margin: f64| circle_count(p, centre, (extent + margin).min(halfway), budget);
        let held: usize = group
            .iter()
            .filter(|&&i| i < frozen)
            .map(|&i| kept[i].times * copies(&kept[i]))
            .sum();
        // The copies to hand out, to the roots of the group that are not frozen.
        let mut left = if frozen == 0 {
            let Some(zeros) = count(0.5 * r) else {
                continue;
            };
            let number = zeros.min(reached);
            if number == 0 || number == listed || count(r) != Some(zeros) {
                continue;
            }
            number
        } else {
            let zeros = count(0.5 * r).filter(|&zeros| count(r) == Some(zeros));
            match zeros {
                Some(zeros) => zeros.min(reached).saturating_sub(held),
                None if held == 0 => copies(best),
                None => 0,
            }
        };
        // One copy of every root first, in the order of the residuals, then the rest. A
        // root that gets none is a second copy of a zero that another one stands for.
        let mut given = vec![0_usize; group.len()];
        for round in 0.. {
            let mut any = false;
            for (g, &i) in group.iter().enumerate() {
                let cost = copies(&kept[i]);
                let wants = if i < frozen {
                    false
                } else if round == 0 {
                    true
                } else {
                    given[g] > 0 && given[g] < kept[i].landed
                };
                if wants && cost <= left {
                    given[g] += 1;
                    left -= cost;
                    any = true;
                }
            }
            if !any {
                break;
            }
        }
        // An odd count at the real axis is a real root: a copy that no pair can take goes
        // to the first real root of the group, or makes the best one real.
        if left > 0 && axis && frozen == 0 {
            let g = group.iter().position(|&i| !kept[i].pair).unwrap_or(0);
            let k = &mut kept[group[g]];
            if k.pair {
                k.pair = false;
                k.root.im = 0.0;
            }
            given[g] += left;
        }
        for (g, &i) in group.iter().enumerate() {
            if i >= frozen {
                kept[i].times = given[g];
            }
        }
    }
}

/// Rows in reduced echelon form: row `k` has 1 in column `pivot[k]`, where every other row
/// has 0. With each entry goes the sum of the moduli of the terms that made it.
struct Echelon {
    d: usize,
    rows: Vec<(Vec<f64>, Vec<f64>)>,
    pivot: Vec<usize>,
}

/// Whether a sum whose terms have the moduli `terms` in all is 0 to rounding (SPEC section 8c,
/// "Roots that no delayed term reads").
fn is_rounding(value: f64, terms: f64) -> bool {
    value.abs() <= ROUNDINGS * terms
}

impl Echelon {
    /// Adds the row, unless it lies in the span of those that are there, up to rounding.
    /// `None` when an entry is not finite.
    fn add(&mut self, mut v: Vec<f64>, mut s: Vec<f64>) -> Option<()> {
        for ((row, size), &p) in self.rows.iter().zip(&self.pivot) {
            let f = v[p];
            if f != 0.0 {
                let entries = v.iter_mut().zip(&mut s);
                for ((x, t), (&r, &m)) in entries.zip(row.iter().zip(size)) {
                    *x -= f * r;
                    *t += f.abs() * m;
                }
                // Exactly 0 by construction, so no rounding of a term stands behind it.
                v[p] = 0.0;
                s[p] = 0.0;
            }
        }
        let mut pivot: Option<usize> = None;
        for k in 0..self.d {
            if !v[k].is_finite() || !s[k].is_finite() {
                return None;
            }
            if is_rounding(v[k], s[k]) {
                v[k] = 0.0;
            } else if pivot.is_none_or(|p| v[k].abs() > v[p].abs()) {
                pivot = Some(k);
            }
        }
        let Some(p) = pivot else {
            return Some(());
        };
        let top = v[p];
        for k in 0..self.d {
            v[k] /= top;
            s[k] /= top.abs();
        }
        for (row, size) in &mut self.rows {
            let f = row[p];
            if f != 0.0 {
                let entries = row.iter_mut().zip(size.iter_mut());
                for ((x, t), (&r, &m)) in entries.zip(v.iter().zip(&s)) {
                    *x -= f * r;
                    *t += f.abs() * m;
                    if is_rounding(*x, *t) {
                        *x = 0.0;
                    }
                }
                row[p] = 0.0;
                size[p] = 0.0;
            }
        }
        self.rows.push((v, s));
        self.pivot.push(p);
        Some(())
    }
}

/// The smallest space of rows that holds every row of every delay matrix and that
/// `r -> r A_0` maps into itself, up to rounding. `None` when that is every row, the case of
/// a model in which every state is read with a delay, directly or through other states.
fn read_rows(p: &LinearDde) -> Option<Echelon> {
    let d = p.dim;
    let mut found = Echelon {
        d,
        rows: Vec::new(),
        pivot: Vec::new(),
    };
    for (_, a) in &p.delays {
        for row in a.chunks(d) {
            if row.iter().any(|v| *v != 0.0) {
                found.add(row.to_vec(), row.iter().map(|v| v.abs()).collect())?;
                if found.pivot.len() == d {
                    return None;
                }
            }
        }
    }
    let mut next = 0;
    while next < found.pivot.len() {
        let (mut v, mut s) = (vec![0.0; d], vec![0.0; d]);
        let (row, size) = &found.rows[next];
        for (l, line) in p.a0.chunks(d).enumerate() {
            if row[l] != 0.0 || size[l] != 0.0 {
                for ((x, t), &a) in v.iter_mut().zip(&mut s).zip(line) {
                    *x += row[l] * a;
                    *t += size[l] * a.abs();
                }
            }
        }
        found.add(v, s)?;
        if found.pivot.len() == d {
            return None;
        }
        next += 1;
    }
    Some(found)
}

/// The largest subspace `V` that `A_0` maps into itself and on which every delay matrix is 0,
/// up to rounding.
struct Unread {
    /// The states that are read, one for each dimension that `V` lacks.
    pivot: Vec<usize>,
    /// The other states, one for each basis vector of `V`.
    free: Vec<usize>,
    /// The basis vectors: vector `i` is 1 at state `free[i]` and 0 at the other free states.
    basis: Vec<Vec<f64>>,
    /// The matrix of `A_0` on `V`, row-major.
    block: Vec<f64>,
}

/// `sum_k a_k x_k` over the columns `k` of `at`, and the sum of the moduli of its terms.
fn dot_at(a: &[f64], x: &[f64], at: &[usize]) -> (f64, f64) {
    at.iter().fold((0.0, 0.0), |(v, s), &k| {
        let t = a[k] * x[k];
        (v + t, s + t.abs())
    })
}

/// `V` of [`Unread`], or `None` when it is only 0. The basis is taken only when every `A_j`
/// and the part of `A_0` that would leave `V` are 0 to rounding on every vector of it.
fn unread(p: &LinearDde) -> Option<Unread> {
    let d = p.dim;
    let found = read_rows(p)?;
    let mut read = vec![false; d];
    for &c in &found.pivot {
        read[c] = true;
    }
    let free: Vec<usize> = (0..d).filter(|&c| !read[c]).collect();
    let basis: Vec<Vec<f64>> = free
        .iter()
        .map(|&f| {
            let mut v = vec![0.0; d];
            v[f] = 1.0;
            for ((row, _), &c) in found.rows.iter().zip(&found.pivot) {
                v[c] = -row[f];
            }
            v
        })
        .collect();
    let mut pivot = found.pivot;
    pivot.sort_unstable();
    // Vector `i` is 0 outside the pivot states and `free[i]`, so a product with it has these terms
    // only: the others are 0 times a finite entry, which changes no bit of either sum. In a model
    // that is read through a few states this is most of the work. The rows of every `A_j` are
    // finite, as `read_rows` took each of them in; `A_0` is looked at here.
    let finite = p.a0.iter().all(|v| v.is_finite());
    let width = if finite { pivot.len() + 1 } else { d };
    let mut columns = Vec::with_capacity(free.len() * width);
    for &f in &free {
        if finite {
            let before = pivot.partition_point(|&c| c < f);
            columns.extend_from_slice(&pivot[..before]);
            columns.push(f);
            columns.extend_from_slice(&pivot[before..]);
        } else {
            columns.extend(0..d);
        }
    }
    for (_, a) in &p.delays {
        for row in a.chunks(d) {
            for (v, at) in basis.iter().zip(columns.chunks(width)) {
                let (value, terms) = dot_at(row, v, at);
                if !is_rounding(value, terms) {
                    return None;
                }
            }
        }
    }
    let k = free.len();
    let mut block = vec![0.0; k * k];
    for (j, (v, at)) in basis.iter().zip(columns.chunks(width)).enumerate() {
        let (w, t): (Vec<f64>, Vec<f64>) = p.a0.chunks(d).map(|row| dot_at(row, v, at)).unzip();
        for &c in &pivot {
            let (mut value, mut terms) = (w[c], t[c]);
            for (i, &f) in free.iter().enumerate() {
                value -= basis[i][c] * w[f];
                terms += basis[i][c].abs() * t[f];
            }
            if !is_rounding(value, terms) {
                return None;
            }
        }
        for (i, &f) in free.iter().enumerate() {
            if !is_rounding(w[f], t[f]) {
                block[i * k + j] = w[f];
            }
        }
    }
    Some(Unread {
        pivot,
        free,
        basis,
        block,
    })
}

/// The matrix that `a` induces on the states modulo `V`, in the coordinates of the states of
/// `u.pivot`.
fn quotient(a: &[f64], d: usize, u: &Unread) -> Vec<f64> {
    let mut out = Vec::with_capacity(u.pivot.len() * u.pivot.len());
    for &r in &u.pivot {
        for &c in &u.pivot {
            let (mut value, mut terms) = (a[r * d + c], a[r * d + c].abs());
            for (v, &f) in u.basis.iter().zip(&u.free) {
                let t = v[r] * a[f * d + c];
                value -= t;
                terms += t.abs();
            }
            out.push(if is_rounding(value, terms) {
                0.0
            } else {
                value
            });
        }
    }
    out
}

/// The strongly connected parts of the graph with an edge `i -> j` where `a[i][j]` is not 0,
/// each sorted. `a` is block triangular in this order, so its eigenvalues are those of the
/// parts.
fn strong_parts(a: &[f64], n: usize) -> Vec<Vec<usize>> {
    const NEW: usize = usize::MAX;
    let (mut index, mut low) = (vec![NEW; n], vec![0; n]);
    let mut on_stack = vec![false; n];
    let (mut stack, mut walk, mut parts) = (Vec::new(), Vec::new(), Vec::new());
    let mut count = 0;
    for root in 0..n {
        if index[root] != NEW {
            continue;
        }
        walk.push((root, 0));
        while let Some(&mut (i, ref mut next)) = walk.last_mut() {
            if *next == 0 && index[i] == NEW {
                index[i] = count;
                low[i] = count;
                count += 1;
                stack.push(i);
                on_stack[i] = true;
            }
            if let Some(j) = (*next..n).find(|&j| a[i * n + j] != 0.0) {
                *next = j + 1;
                if index[j] == NEW {
                    walk.push((j, 0));
                } else if on_stack[j] {
                    low[i] = low[i].min(index[j]);
                }
                continue;
            }
            walk.pop();
            if let Some(&(parent, _)) = walk.last() {
                low[parent] = low[parent].min(low[i]);
            }
            if low[i] == index[i] {
                let at = stack.iter().rposition(|&s| s == i).unwrap_or(0);
                let mut part = stack.split_off(at);
                for &s in &part {
                    on_stack[s] = false;
                }
                part.sort_unstable();
                parts.push(part);
            }
        }
    }
    parts
}

/// The residual of the eigenvalue `z` of the `m`-square row-major `b` of the norm `size`:
/// `|(B - z) v| / (|v| (|z| + size))`, with `v` from two steps of inverse iteration, which is
/// enough at a simple eigenvalue. Where that leaves more than [`RESIDUAL_BOUND`], as at a
/// defective one, the smallest such quotient over every `v` is taken, from the smallest
/// singular value of `B - z`.
fn block_residual(b: &[f64], m: usize, z: C, size: f64) -> Result<f64, EngineError> {
    let mut apart: Vec<C> = b.iter().map(|&v| C::new(v, 0.0)).collect();
    for i in 0..m {
        apart[i * m + i] = apart[i * m + i] - z;
    }
    if let Some(rho) = iterated_residual(&apart, m, z, size)
        && rho <= RESIDUAL_BOUND
    {
        return Ok(rho);
    }
    let least = singular_values(&embed(&apart, m), 2 * m, 2 * m)?;
    Ok(least.last().map_or(0.0, |s| s / (z.abs() + size)))
}

/// The quotient of [`block_residual`] for the vector of the inverse iteration, `apart` being
/// `B - z`; `None` when the iteration gives no vector.
fn iterated_residual(apart: &[C], m: usize, z: C, size: f64) -> Option<f64> {
    // The shift follows the part itself: the rest of the model can be far larger.
    let shift = SHIFT * (tolerance_floor(&(size, Vec::new())) + z.abs());
    let mut shifted = apart.to_vec();
    for i in 0..m {
        shifted[i * m + i].re -= shift;
    }
    let factor = Factor::new(&embed(&shifted, m), 2 * m)?;
    let mut v: Vec<C> = (0..m)
        .map(|i| C::new(1.0 + i as f64 / (m as f64 + 1.0), 0.0))
        .collect();
    for _ in 0..2 {
        let mut rhs: Vec<f64> = v.iter().map(|z| z.re).collect();
        rhs.extend(v.iter().map(|z| z.im));
        factor.solve(&mut rhs)?;
        v = (0..m).map(|i| C::new(rhs[i], rhs[m + i])).collect();
        let nrm = norm2(&v);
        if !nrm.is_finite() || nrm == 0.0 {
            return None;
        }
        for x in &mut v {
            *x = x.scale(1.0 / nrm);
        }
    }
    let top = norm2(&mat_vec(apart, &v, m));
    Some(if top == 0.0 {
        0.0
    } else {
        top / (norm2(&v) * (z.abs() + size))
    })
}

/// [`eigenvalues`] of a part of the split-off block. A unit test makes it fail.
fn block_eigenvalues(columns: &[f64], m: usize) -> Result<Vec<(f64, f64)>, LinalgError> {
    #[cfg(test)]
    if tests::BLOCK_FAILS.get() {
        return Err(LinalgError::NoConvergence);
    }
    eigenvalues(columns, m)
}

/// The eigenvalues of `u.block` with `Re >= re_min`, as roots.
fn block_roots(u: &Unread, re_min: f64) -> Result<Vec<CharRoot>, EngineError> {
    let k = u.free.len();
    let mut roots = Vec::with_capacity(k);
    for part in strong_parts(&u.block, k) {
        let m = part.len();
        if m == 1 {
            let i = part[0];
            let re = u.block[i * k + i];
            if re >= re_min {
                roots.push(CharRoot {
                    re,
                    im: 0.0,
                    residual: 0.0,
                });
            }
            continue;
        }
        pc_linalg::room(m, m)?;
        let b: Vec<f64> = part
            .iter()
            .flat_map(|&i| part.iter().map(move |&j| u.block[i * k + j]))
            .collect();
        // States in very unlike units are first brought to like ones, as for the whole system
        // ("Badly scaled states"): the eigenvalue routine does not do that itself.
        let mut lin = LinearDde {
            dim: m,
            a0: b,
            delays: Vec::new(),
        };
        lin.delays = vec![(root_bound(&lin).recip(), vec![0.0; m * m])];
        let b = scaled_copy(&lin, BADLY_SCALED).map_or(lin.a0, |(scaled, _)| scaled.a0);
        let size = frobenius(&b);
        let columns: Vec<f64> = (0..m * m).map(|x| b[(x % m) * m + x / m]).collect();
        // The problem is real: one residual serves a pair, and none is formed for a root
        // that is not asked for.
        for (re, im) in block_eigenvalues(&columns, m)? {
            if im < 0.0 || re < re_min {
                continue;
            }
            let residual = block_residual(&b, m, C::new(re, im), size)?;
            roots.push(CharRoot { re, im, residual });
            if im > 0.0 {
                roots.push(CharRoot {
                    re,
                    im: -im,
                    residual,
                });
            }
        }
    }
    Ok(roots)
}

/// The transposed matrices, which have the same `det Delta`.
fn transposed(p: &LinearDde) -> LinearDde {
    let d = p.dim;
    let turn = |a: &[f64]| (0..d * d).map(|k| a[(k % d) * d + k / d]).collect();
    LinearDde {
        dim: d,
        a0: turn(&p.a0),
        delays: p.delays.iter().map(|(t, a)| (*t, turn(a))).collect(),
    }
}

/// Splits off the roots that no delayed term reads, from the columns and then from the rows,
/// until neither has one (SPEC section 8c, "Roots that no delayed term reads"): `det Delta` of
/// `p` is `prod (lambda - mu)` over these roots `mu` times `det Delta` of the smaller system.
/// `None` when there is no such root, and when the roots of a part of `Lambda` cannot be computed.
fn split_unread(
    p: &LinearDde,
    re_min: f64,
) -> Result<Option<(LinearDde, Vec<CharRoot>)>, EngineError> {
    pc_linalg::room(p.dim, 2 * p.dim)?;
    let mut rest: Option<LinearDde> = None;
    let mut roots = Vec::new();
    // Passes in a row that found nothing: one for the columns and one for the rows.
    let (mut rows, mut idle) = (false, 0);
    while idle < 2 && rest.as_ref().is_none_or(|q| q.dim > 0) {
        let current = rest.as_ref().unwrap_or(p);
        let turned = rows.then(|| transposed(current));
        let q = turned.as_ref().unwrap_or(current);
        if let Some(u) = unread(q) {
            // Where the roots of the part cannot be computed, nothing is split off, and the whole
            // model is searched.
            let Ok(part) = block_roots(&u, re_min) else {
                return Ok(None);
            };
            roots.extend(part);
            let smaller = LinearDde {
                dim: u.pivot.len(),
                a0: quotient(&q.a0, q.dim, &u),
                delays: q
                    .delays
                    .iter()
                    .map(|(t, a)| (*t, quotient(a, q.dim, &u)))
                    .collect(),
            };
            rest = Some(if rows { transposed(&smaller) } else { smaller });
            idle = 0;
        } else {
            idle += 1;
        }
        rows = !rows;
    }
    Ok(rest.map(|q| (q, roots)))
}

/// The eigenvalues of `A_n`, and its nodes; where the delays are too short to count beside the
/// rates of the model, those of the equation without them, and no nodes.
#[allow(clippy::type_complexity)]
fn matrix_eigenvalues(
    p: &LinearDde,
    read: &[usize],
    n: usize,
    tau_max: f64,
) -> Result<(Vec<(f64, f64)>, Option<Nodes>), EngineError> {
    if root_bound(p) * tau_max < NO_DELAY {
        // The rounding of the pseudospectral matrix, of size 1/tau_max, would hide the
        // roots, which are those of the equation without delays.
        pc_linalg::room(p.dim, p.dim)?;
        return Ok((eigenvalues(&without_delays(p), p.dim)?, None));
    }
    // Each large matrix is asked for right before it is made: `vec!` ends the process
    // where the memory does not give it. The first one is held beside the second.
    pc_linalg::room(n + 1, n + 1)?;
    let nodes = Nodes::chebyshev(n, tau_max);
    let order = p.dim + read.len() * n;
    pc_linalg::room(order, order)?;
    let ev = eigenvalues(&assemble(p, read, &nodes, n), order)?;
    Ok((ev, Some(nodes)))
}

/// Further starts for the smaller system of a `whole` model: each as the
/// eigenvalue of the whole model's `A_n` it comes from, the value to start from (both in the
/// upper half plane) and how often the eigenvalue stands in that spectrum. `listed` are the
/// roots that the search of the smaller system has found.
///
/// The value to start from is where Newton's method on the whole model ends from the
/// eigenvalue, where that is a root right of `re_min`. An eigenvalue that is a root within the
/// tolerance that joins roots needs no such run, as that would end there: at a listed root it
/// gives nothing, and at a root that was split off the start is the eigenvalue itself. These
/// runs are the costly ones in a large model of which much is split off. None where the
/// eigenvalues cannot be computed, as the list stands without them.
fn further_starts(whole: &Whole, o: &RootOptions, listed: &[Kept]) -> Vec<(C, C, usize)> {
    #[cfg(test)]
    tests::FURTHER_CALLS.set(tests::FURTHER_CALLS.get() + 1);
    let &(p, read, taken) = whole;
    let scaled = scaled_copy(p, BADLY_SCALED);
    let p = scaled.as_ref().map_or(p, |(p, _)| p);
    let tau_max = p.delays.iter().fold(0.0_f64, |m, (t, _)| m.max(*t));
    let norms = frobenius_norms(p);
    let floor = tolerance_floor(&norms);
    let slack = START_SLACK * (floor + o.re_min.abs());
    let Ok((ev, nodes)) = matrix_eigenvalues(p, read, o.n, tau_max) else {
        return Vec::new();
    };
    let copies = p.dim - read.len();
    let rest = nodes
        .filter(|_| copies > 0)
        .and_then(|nodes| {
            pc_linalg::room(o.n, o.n).ok()?;
            eigenvalues(&node_matrix(&nodes, o.n), o.n).ok()
        })
        .unwrap_or_default();
    let ones = ev.iter().map(|&e| (e, 1));
    ones.chain(rest.iter().map(|&e| (e, copies)))
        .filter(|&((re, im), _)| im >= 0.0 && re >= o.re_min - slack)
        .filter_map(|((re, im), weight)| {
            let start = C::new(re, im);
            let is = |root: C| (start - root).abs() <= DEDUPE_TOL * (floor + root.abs());
            if listed.iter().any(|k| is(k.root)) {
                return None;
            }
            if taken.iter().any(|r| is(C::new(r.re, r.im))) {
                return Some((start, start, weight));
            }
            let (lam, rho, _) = refine_marked(p, &norms, start)?;
            let lam = if lam.im < 0.0 { lam.conj() } else { lam };
            (rho <= RESIDUAL_BOUND && lam.re >= o.re_min).then_some((start, lam, weight))
        })
        .collect()
}

/// A model that [`split_unread`] took a part of, its [`delayed_states`] and the roots split off.
type Whole<'a> = (&'a LinearDde, &'a [usize], &'a [CharRoot]);

/// Newton's method from `start`, and its result where that is a root (or an iterate of a run
/// that did not settle, at a double one): the residual is at most the bound, and `det Delta`
/// has a zero there. A value left of `re_min` is not asked for that.
fn accepted(
    p: &LinearDde,
    norms: &(f64, Vec<f64>),
    start: C,
    re_min: f64,
    floor: f64,
    tau_max: f64,
) -> Option<(C, f64, bool)> {
    refine_marked(p, norms, start).filter(|&(lam, rho, earlier)| {
        rho <= RESIDUAL_BOUND
            && (!earlier || two_zeros_at(p, lam, floor, tau_max))
            && (lam.re < re_min || zero_at(p, norms, lam, rho, tau_max))
    })
}

/// The root `(re, im)` that Newton's method reaches from `i omega`, accepted by the checks that
/// [`characteristic_roots`] makes of its own roots, or `None`. A root left of `-omega / 2` is
/// not checked for a zero beside it.
pub(super) fn root_from(p: &LinearDde, omega: f64) -> Option<(f64, f64)> {
    let scaled = scaled_copy(p, BADLY_SCALED);
    let p = scaled.as_ref().map_or(p, |(p, _)| p);
    let tau_max = p.delays.iter().fold(0.0_f64, |m, (t, _)| m.max(*t));
    let norms = frobenius_norms(p);
    let floor = tolerance_floor(&norms);
    let start = C::new(0.0, omega);
    accepted(p, &norms, start, -0.5 * omega, floor, tau_max).map(|(lam, ..)| (lam.re, lam.im))
}

/// Adds the root `lam` of the run from `start`, which stands `weight` times in the spectrum,
/// to `kept`, or counts it for the root of `kept[from..]` that it is.
fn keep(kept: &mut Vec<Kept>, from: usize, lam: C, rho: f64, start: C, weight: usize, floor: f64) {
    let tol = DEDUPE_TOL * (floor + lam.abs());
    let at = match kept[from..]
        .iter()
        .position(|k| (lam - k.root).abs() <= tol)
    {
        Some(i) => from + i,
        None => {
            kept.push(Kept {
                root: lam,
                residual: rho,
                times: 0,
                landed: 0,
                spread: 0.0,
                // A root this close to the real axis is its own conjugate within the
                // tolerance.
                pair: lam.im > 0.0 && 2.0 * lam.im > DEDUPE_TOL * (floor + lam.abs()),
            });
            kept.len() - 1
        }
    };
    // The starts that end at a root bound its multiplicity. Where the zeros of
    // `det Delta` cannot be counted, the eigenvalues that the pseudospectral matrix has
    // near the root give it.
    let k = &mut kept[at];
    k.spread = k.spread.max((lam - k.root).abs());
    let away = (start - k.root).abs();
    // A start above the axis stands for its conjugate too.
    let stands_for = weight * (1 + usize::from(!k.pair && start.im > 0.0));
    k.landed += stands_for;
    if away <= MULTIPLE_TOL * (floor + k.root.abs()) && (!k.pair || away <= k.root.im) {
        k.times += stands_for;
    }
}

/// Adds the roots of `more` that are none of `kept[..listed]`, each with the copies that the
/// count of the zeros about it gives, and changes none of those.
fn add_new(
    p: &LinearDde,
    kept: &mut Vec<Kept>,
    listed: usize,
    more: &mut [(C, f64, C, usize, bool)],
    n: usize,
    floor: f64,
    tau_max: f64,
) {
    more.sort_by(|x, y| x.4.cmp(&y.4).then(x.1.total_cmp(&y.1)));
    for &mut (lam, rho, start, weight, _) in more {
        let tol = DEDUPE_TOL * (floor + lam.abs());
        if !kept[..listed].iter().any(|k| (lam - k.root).abs() <= tol) {
            keep(kept, listed, lam, rho, start, weight, floor);
        }
    }
    for k in &mut kept[listed..] {
        k.times = k.times.clamp(1, p.dim * (n + 1));
        k.landed = k.landed.min(p.dim * (n + 1));
    }
    count_multiple(p, kept, listed, floor, tau_max);
}

/// Finds the characteristic roots of `p` with `Re lambda >= o.re_min` (SPEC section 8c).
pub fn characteristic_roots(p: &LinearDde, o: &RootOptions) -> Result<RootSet, EngineError> {
    let read = validate(p, o)?;
    let Some((rest, unread)) = split_unread(p, o.re_min)? else {
        return search_roots(p, &read, o, 0, None);
    };
    let mut set = if rest.dim == 0 {
        RootSet {
            n: o.n,
            roots: Vec::new(),
            unrefined: Vec::new(),
        }
    } else {
        // The pseudospectral matrix of `p` has the eigenvalues of that of the smaller system, those
        // of the subspace and those of the node matrix once for each dimension of the subspace.
        // These stay starts, so that the smaller system is searched with the same ones.
        // The whole model has the same roots as the smaller system and those split off. At an
        // `n` that is too small, Newton's method on it can end at one that it does not reach
        // on the smaller system from any eigenvalue ([`further_starts`]).
        let whole = (p, &read[..], &unread[..]);
        search_roots(
            &rest,
            &delayed_states(&rest),
            o,
            p.dim - rest.dim,
            Some(whole),
        )?
    };
    set.roots.extend(unread);
    set.roots
        .sort_by(|x, y| y.re.total_cmp(&x.re).then(y.im.total_cmp(&x.im)));
    Ok(set)
}

/// The roots that the pseudospectral matrix and Newton's method find, for a system that
/// [`split_unread`] has nothing more to take from. `read` are its [`delayed_states`], `split` the
/// number of dimensions that [`split_unread`] took from the model (0 when it took none).
/// `whole` is the model that a part was taken from, whose [`further_starts`] can only add roots;
/// they are made where an eigenvalue of `B_n` right of `re_min` led to no root beside itself.
fn search_roots(
    p: &LinearDde,
    read: &[usize],
    o: &RootOptions,
    split: usize,
    whole: Option<Whole>,
) -> Result<RootSet, EngineError> {
    let zero = |a: &[f64]| a.iter().all(|v| *v == 0.0);
    if zero(&p.a0) && p.delays.iter().all(|(_, a)| zero(a)) {
        // det Delta = lambda^d.
        let root = CharRoot {
            re: 0.0,
            im: 0.0,
            residual: 0.0,
        };
        return Ok(RootSet {
            n: o.n,
            roots: vec![root; if o.re_min <= 0.0 { p.dim } else { 0 }],
            unrefined: Vec::new(),
        });
    }
    // The roots of D^-1 A D are those of A.
    let scaled = scaled_copy(p, BADLY_SCALED);
    let p = scaled.as_ref().map_or(p, |(p, _)| p);
    let tau_max = p.delays.iter().fold(0.0_f64, |m, (t, _)| m.max(*t));
    let norms = frobenius_norms(p);
    let floor = tolerance_floor(&norms);
    // The starts are the eigenvalues of `A_n`, the matrix with nodes for every state: those of
    // `ev` once and those of `rest` `copies` times.
    let copies = p.dim - read.len() + split;
    let (ev, nodes) = matrix_eigenvalues(p, read, o.n, tau_max)?;
    let rest = match &nodes {
        Some(nodes) if copies > 0 => {
            pc_linalg::room(o.n, o.n)?;
            eigenvalues(&node_matrix(nodes, o.n), o.n)?
        }
        _ => Vec::new(),
    };
    let slack = START_SLACK * (floor + o.re_min.abs());
    // Each root with its residual, the eigenvalue it was refined from, how often that
    // eigenvalue stands in the spectrum of `A_n` and the flag of `refine_marked`.
    let mut found: Vec<(C, f64, C, usize, bool)> = Vec::new();
    let mut unrefined: Vec<(f64, f64)> = Vec::new();
    let ones = ev.iter().map(|&e| (e, 1));
    // Whether every eigenvalue of `B_n` right of `re_min` led to a root beside itself: the degree
    // `n` is then large enough, and no further start is asked for.
    let mut resolved = true;
    // The real eigenvalues in the strip whose run gave no root beside them.
    let mut astray: Vec<(f64, usize)> = Vec::new();
    for (i, ((re, im), weight)) in ones.chain(rest.iter().map(|&e| (e, copies))).enumerate() {
        if im < 0.0 || re < o.re_min - slack {
            continue;
        }
        let end = accepted(p, &norms, C::new(re, im), o.re_min, floor, tau_max);
        let beside_it = |lam: C| (lam - C::new(re, im)).abs() <= MULTIPLE_TOL * (floor + lam.abs());
        if im == 0.0 && !end.is_some_and(|(lam, ..)| beside_it(lam)) {
            astray.push((re, weight));
        }
        match end {
            Some((lam, rho, earlier)) => {
                let start = C::new(re, im);
                let away = (lam - start).abs().min((lam.conj() - start).abs());
                let near = away <= MULTIPLE_TOL * (floor + lam.abs());
                resolved &= near || re < o.re_min || i >= ev.len();
                if lam.re >= o.re_min {
                    // The problem is real, so work on the upper half plane.
                    let lam = if lam.im < 0.0 { lam.conj() } else { lam };
                    found.push((lam, rho, C::new(re, im), weight, earlier));
                }
            }
            _ => {
                if re >= o.re_min {
                    resolved &= i >= ev.len();
                    unrefined.extend(std::iter::repeat_n((re, im), weight));
                    if im > 0.0 {
                        unrefined.extend(std::iter::repeat_n((re, -im), weight));
                    }
                }
            }
        }
    }
    // Two starts can refine to the same root. Keep the one with the smaller residual, and an
    // earlier iterate only where no run ended at the root.
    found.sort_by(|x, y| x.4.cmp(&y.4).then(x.1.total_cmp(&y.1)));
    let mut kept: Vec<Kept> = Vec::new();
    for &(lam, rho, start, weight, _) in &found {
        keep(&mut kept, 0, lam, rho, start, weight, floor);
    }
    for k in &mut kept {
        k.times = k.times.clamp(1, p.dim * (o.n + 1));
        k.landed = k.landed.min(p.dim * (o.n + 1));
    }
    // A start at a root stands for a copy of it also where Newton's method carried it to
    // another root: the Jacobian is singular at a double root, and its two eigenvalues
    // need not end there both.
    for k in &mut kept {
        let near = MULTIPLE_TOL * (floor + k.root.abs());
        let at_root = found
            .iter()
            .map(|&(_, _, start, weight, _)| (start, weight, (start - k.root).abs()))
            .filter(|&(_, _, away)| away <= near && (!k.pair || away <= k.root.im))
            .map(|(start, weight, _)| weight * (1 + usize::from(!k.pair && start.im > 0.0)))
            .sum();
        k.landed = k.landed.max(at_root);
    }
    count_multiple(p, &mut kept, 0, floor, tau_max);
    if let Some(whole) = whole.filter(|_| !resolved) {
        let listed = kept.len();
        let mut more: Vec<(C, f64, C, usize, bool)> = Vec::new();
        // The runs made here: those from two values that are one root end alike.
        let mut tried: Vec<(C, Refined)> = Vec::new();
        for (start, via, weight) in further_starts(&whole, o, &kept) {
            let tol = DEDUPE_TOL * (floor + via.abs());
            // It is in the list already.
            if kept[..listed].iter().any(|k| (via - k.root).abs() <= tol) {
                continue;
            }
            let end = match tried.iter().find(|(v, _)| (via - *v).abs() <= tol) {
                Some(&(_, end)) => end,
                None => {
                    let end = accepted(p, &norms, via, o.re_min, floor, tau_max)
                        .filter(|(lam, ..)| lam.re >= o.re_min);
                    tried.push((via, end));
                    end
                }
            };
            if let Some((lam, rho, earlier)) = end {
                let lam = if lam.im < 0.0 { lam.conj() } else { lam };
                more.push((lam, rho, start, weight, earlier));
            }
        }
        add_new(p, &mut kept, listed, &mut more, o.n, floor, tau_max);
    }
    // A real start whose run gives no root beside it can still lead to one from beside the
    // axis. On the real axis the run ends at a real value, left of `re_min` for one, or at
    // none, as the last bits of the start choose, while the run from beside the axis does not
    // depend on them. A root that it finds is added where it is none of those listed, and
    // nothing that is listed changes.
    let listed = kept.len();
    let mut more: Vec<(C, f64, C, usize, bool)> = astray
        .into_iter()
        .filter_map(|(re, weight)| {
            let end = accepted(p, &norms, beside(re, floor), o.re_min, floor, tau_max)?;
            let (lam, rho, earlier) = end;
            let lam = if lam.im < 0.0 { lam.conj() } else { lam };
            (lam.re >= o.re_min).then_some((lam, rho, C::new(re, 0.0), weight, earlier))
        })
        .collect();
    add_new(p, &mut kept, listed, &mut more, o.n, floor, tau_max);
    let mut roots = Vec::with_capacity(2 * kept.len());
    for k in kept {
        let root = CharRoot {
            re: k.root.re,
            im: k.root.im,
            residual: k.residual,
        };
        roots.extend(std::iter::repeat_n(root, k.times));
        if k.pair {
            roots.extend(std::iter::repeat_n(
                CharRoot {
                    im: -k.root.im,
                    ..root
                },
                k.times,
            ));
        }
    }
    roots.sort_by(|x, y| y.re.total_cmp(&x.re).then(y.im.total_cmp(&x.im)));
    unrefined.sort_by(|x, y| y.0.total_cmp(&x.0).then(y.1.total_cmp(&x.1)));
    Ok(RootSet {
        n: o.n,
        roots,
        unrefined,
    })
}

/// What a second count of the roots with a positive real part adds to a root set.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Missed {
    /// There are `all` such roots, and the set lists `listed` of them (both right of the
    /// line of the count).
    Count { all: usize, listed: usize },
    /// The count was needed and could not be made.
    NotCounted,
}

/// The number of roots with a positive real part, when it differs from what `set`, the
/// result of [`characteristic_roots`] for `p` and `o`, lists (SPEC section 8c, "A second
/// count"): the degree `n` is then too small, or a root was lost. `None` when the two agree
/// and when `n` is large enough for the check to be left out.
pub fn missed_unstable_roots(p: &LinearDde, o: &RootOptions, set: &RootSet) -> Option<Missed> {
    let scaled = scaled_copy(p, BADLY_SCALED);
    let p = scaled.as_ref().map_or(p, |(p, _)| p);
    let tau_max = p.delays.iter().fold(0.0_f64, |m, (t, _)| m.max(*t));
    let bound = root_bound(p);
    // A root with Re >= 0 has |lambda| <= bound, and the pseudospectral matrix of degree n
    // resolves exp(lambda theta) on the delay interval far beyond |lambda| tau_max = n/2.
    let reach = bound * tau_max;
    if reach.is_nan() || reach <= o.n as f64 / 2.0 {
        return None;
    }
    // The line of the count stands a little to the right of the axis, so that a root on the
    // axis, at a Hopf point or a fold, is not on it.
    let sigma = AXIS_OFFSET * tolerance_floor(&frobenius_norms(p));
    let Some(count) = winding_count(p, sigma, bound, tau_max) else {
        return Some(Missed::NotCounted);
    };
    let found = set.roots.iter().filter(|r| r.re > sigma).count();
    (count != found).then_some(Missed::Count {
        all: count,
        listed: found,
    })
}

/// `1 / z`, also where `|z|^2` over- or underflows; `None` when `z` is 0 or not finite.
fn reciprocal(z: C) -> Option<C> {
    let size = z.re * z.re + z.im * z.im;
    if size.is_normal() {
        return Some(z.conj().scale(1.0 / size));
    }
    let top = z.re.abs().max(z.im.abs());
    (top > 0.0 && top.is_finite()).then(|| {
        let w = C::new(z.re / top, z.im / top);
        w.conj().scale(1.0 / (w.re * w.re + w.im * w.im) / top)
    })
}

/// A complex number `z 2^e`, the larger part of `z` from 1 to 2, or 0: a double has too few
/// powers of two to eliminate `Delta` far left of the axis.
#[derive(Clone, Copy)]
struct Wide {
    z: C,
    e: i64,
}

impl Wide {
    const ZERO: Wide = Wide { z: C::ZERO, e: 0 };

    fn new(z: C, e: i64) -> Wide {
        let top = z.re.abs().max(z.im.abs());
        if top == 0.0 {
            return Wide::ZERO;
        }
        let k = exponent_of(top);
        Wide {
            z: C::new(times_pow2(z.re, -k), times_pow2(z.im, -k)),
            e: e + k,
        }
    }

    fn times(self, o: Wide) -> Wide {
        Wide::new(self.z * o.z, self.e + o.e)
    }

    fn minus(self, o: Wide) -> Wide {
        if o.z.re == 0.0 && o.z.im == 0.0 {
            return self;
        }
        if self.z.re == 0.0 && self.z.im == 0.0 {
            return Wide { z: -o.z, e: o.e };
        }
        let e = self.e.max(o.e);
        let at = |x: Wide| C::new(times_pow2(x.z.re, x.e - e), times_pow2(x.z.im, x.e - e));
        Wide::new(at(self) - at(o), e)
    }

    /// Whether `self` is the larger one, by its larger part.
    fn above(self, o: Wide) -> bool {
        let top = |x: Wide| x.z.re.abs().max(x.z.im.abs());
        top(o) == 0.0 || (top(self) != 0.0 && (self.e, top(self)) > (o.e, top(o)))
    }
}

/// [`phase`] where an entry of `Delta` or `Delta'` overflows a double: the same elimination in
/// numbers with their own powers of two. A row scaling alone would drop the entries of a row
/// without their delayed terms, which decide where the delayed terms cancel between rows.
fn phase_wide(p: &LinearDde, lam: C) -> Option<(f64, f64, f64)> {
    let d = p.dim;
    let mut a = vec![Wide::ZERO; d * d];
    let mut b = vec![Wide::ZERO; d * d];
    for r in 0..d {
        for c in 0..d {
            a[r * d + c] = Wide::new(C::new(-p.a0[r * d + c], 0.0), 0);
        }
        a[r * d + r] = a[r * d + r].minus(Wide::new(-lam, 0));
        b[r * d + r] = Wide::new(C::new(1.0, 0.0), 0);
    }
    for (tau, m) in &p.delays {
        let (size, k) = exp_parts(-lam.re * tau);
        let (s, c) = (lam.im * tau).sin_cos();
        let e = Wide::new(C::new(size * c, -size * s), k);
        let tau = Wide::new(C::new(*tau, 0.0), 0);
        for (i, &v) in m.iter().enumerate().filter(|(_, v)| **v != 0.0) {
            let term = Wide::new(C::new(v, 0.0), 0).times(e);
            a[i] = a[i].minus(term);
            let t = term.times(tau);
            b[i] = b[i].minus(Wide { z: -t.z, e: t.e });
        }
    }
    let reciprocal_of = |x: Wide| reciprocal(x.z).map(|z| Wide::new(z, -x.e));
    let plain = |x: Wide| C::new(times_pow2(x.z.re, x.e), times_pow2(x.z.im, x.e));
    let mut arg = 0.0;
    for k in 0..d {
        let at = (k + 1..d).fold(k, |best, i| {
            if a[i * d + k].above(a[best * d + k]) {
                i
            } else {
                best
            }
        });
        if at != k {
            arg += std::f64::consts::PI;
            for c in 0..d {
                a.swap(k * d + c, at * d + c);
                b.swap(k * d + c, at * d + c);
            }
        }
        let pivot = a[k * d + k];
        let inv = reciprocal_of(pivot)?;
        arg += pivot.z.im.atan2(pivot.z.re);
        for i in k + 1..d {
            let f = a[i * d + k].times(inv);
            for c in k + 1..d {
                a[i * d + c] = a[i * d + c].minus(f.times(a[k * d + c]));
            }
            for c in 0..d {
                b[i * d + c] = b[i * d + c].minus(f.times(b[k * d + c]));
            }
        }
    }
    let mut norm = 0.0;
    let mut trace = C::new(0.0, 0.0);
    for k in (0..d).rev() {
        let inv = reciprocal_of(a[k * d + k])?;
        for c in 0..d {
            let mut v = b[k * d + c];
            for j in k + 1..d {
                v = v.minus(a[k * d + j].times(b[j * d + c]));
            }
            b[k * d + c] = v.times(inv);
            let x = plain(b[k * d + c]);
            norm += x.re * x.re + x.im * x.im;
            if c == k {
                trace = trace + x;
            }
        }
    }
    trace.abs().is_finite().then(|| {
        let parts = b.iter().map(|&x| plain(x)).flat_map(|z| [z.re, z.im]);
        let norm = root_of_squares(norm, parts);
        (wrap(arg), norm.max(trace.re.abs()), trace.abs())
    })
}

/// `arg det Delta(lambda)` and the larger of the Frobenius norm of `Delta^-1 Delta'`, which
/// is near the inverse of the distance to the nearest root, and of the absolute value of the
/// real part of its trace, which is the rate of the angle along the line; then the absolute
/// value of that trace, which bounds the rate of the angle along any path. `None` when
/// `Delta` cannot be factored.
fn phase(p: &LinearDde, lam: C) -> Option<(f64, f64, f64)> {
    let d = p.dim;
    let (mut a, mut b) = delta(p, lam);
    if a.iter().chain(&b).any(|z| !z.is_finite()) {
        return phase_wide(p, lam);
    }
    let mut arg = 0.0;
    // Gaussian elimination with partial pivoting of [Delta | Delta'].
    for k in 0..d {
        let at = (k..d).max_by(|&i, &j| a[i * d + k].abs().total_cmp(&a[j * d + k].abs()))?;
        if at != k {
            arg += std::f64::consts::PI;
            for c in 0..d {
                a.swap(k * d + c, at * d + c);
                b.swap(k * d + c, at * d + c);
            }
        }
        let pivot = a[k * d + k];
        let inv = reciprocal(pivot)?;
        arg += pivot.im.atan2(pivot.re);
        for i in k + 1..d {
            let f = a[i * d + k] * inv;
            for c in k + 1..d {
                a[i * d + c] = a[i * d + c] - f * a[k * d + c];
            }
            for c in 0..d {
                b[i * d + c] = b[i * d + c] - f * b[k * d + c];
            }
        }
    }
    let mut norm = 0.0;
    let mut trace = C::new(0.0, 0.0);
    for k in (0..d).rev() {
        let pivot = a[k * d + k];
        let inv = reciprocal(pivot)?;
        for c in 0..d {
            let mut v = b[k * d + c];
            for j in k + 1..d {
                v = v - a[k * d + j] * b[j * d + c];
            }
            let v = v * inv;
            b[k * d + c] = v;
            norm += v.re * v.re + v.im * v.im;
            if c == k {
                trace = trace + v;
            }
        }
    }
    // The norm can overflow where the trace does not, and a circle needs the trace only.
    trace.abs().is_finite().then(|| {
        let parts = b.iter().copied().flat_map(|z| [z.re, z.im]);
        let norm = root_of_squares(norm, parts);
        (wrap(arg), norm.max(trace.re.abs()), trace.abs())
    })
}

/// The angle in `(-pi, pi]` that differs from `a` by a multiple of `2 pi`.
fn wrap(a: f64) -> f64 {
    let turn = 2.0 * std::f64::consts::PI;
    a - turn * (a / turn).round()
}

/// `arg det(I - M/lambda)` with `M = lambda I - Delta(lambda)`, followed from infinity, for
/// `|lambda| >= 2 bound`. `wrapped` is its value up to a multiple of `2 pi`. The eigenvalues
/// of `M` are at most `bound` in size there, so the angle is `-sum_k Im tr((M/lambda)^k) / k`,
/// and `K` terms with `2^K > d` leave an error below 1/2, which settles the multiple.
fn tail_angle(p: &LinearDde, lambda: C, wrapped: f64) -> f64 {
    let d = p.dim;
    // Also where |lambda|^2 is no normal number, in very slow or fast units of time.
    let inverse = reciprocal(lambda).unwrap_or(C::ZERO);
    let mut m = delta(p, lambda).0;
    for (k, v) in m.iter_mut().enumerate() {
        let diagonal = if k % (d + 1) == 0 {
            lambda
        } else {
            C::new(0.0, 0.0)
        };
        *v = (diagonal - *v) * inverse;
    }
    let terms = usize::BITS - d.leading_zeros();
    let mut power = m.clone();
    let mut series = 0.0;
    for k in 1..=terms {
        series -= (0..d).map(|i| power[i * (d + 1)].im).sum::<f64>() / f64::from(k);
        if k < terms {
            let mut next = vec![C::new(0.0, 0.0); d * d];
            for (row, out) in power.chunks(d).zip(next.chunks_mut(d)) {
                for (a, right) in row.iter().zip(m.chunks(d)) {
                    for (o, b) in out.iter_mut().zip(right) {
                        *o = *o + *a * *b;
                    }
                }
            }
            power = next;
        }
    }
    let turn = 2.0 * std::f64::consts::PI;
    wrapped + turn * ((series - wrapped) / turn).round()
}

/// The zeros of `det Delta` with `Re lambda > sigma`, by the argument principle on the line
/// `Re lambda = sigma`. With `N` that number and `phi` the change of `arg det Delta(sigma +
/// i omega)` from `omega = 0` to infinity, `N = d/2 - phi/pi`. Above `omega = R = 2 bound`
/// the determinant is `lambda^d det(I - M/lambda)`, and `tail_angle` gives the rest of `phi`.
fn winding_count(p: &LinearDde, sigma: f64, bound: f64, tau_max: f64) -> Option<usize> {
    let d = p.dim as f64;
    let end = 2.0 * bound + sigma;
    if !(end.is_finite() && end > 0.0) {
        return None;
    }
    // The delayed terms turn once in 2 pi / tau_max.
    let longest = (2.0 / tau_max).min(end / 16.0);
    // A budget in flops, so that a large model or a very stiff one ends without a count.
    let mut budget = (COUNT_WORK / (p.dim as u64).pow(3)).clamp(1_000, COUNT_SAMPLES);
    let on_line = |omega: f64| phase(p, C::new(sigma, omega)).filter(|at| at.1.is_finite());
    let (mut at, mut omega) = (on_line(0.0)?, 0.0);
    let mut step = longest.min(0.75 / at.1);
    let mut turned = 0.0;
    while omega < end {
        budget = budget.checked_sub(1)?;
        let h = step.min(end - omega);
        let next = on_line(omega + h)?;
        let change = wrap(next.0 - at.0);
        // A step that is long against the distance to a root can hide a whole turn.
        if change.abs() > 1.0 || h * next.1 > 1.0 {
            step = 0.5 * h;
            if omega + step <= omega {
                return None;
            }
            continue;
        }
        turned += change;
        omega += h;
        at = next;
        step = longest.min(0.75 / at.1);
    }
    let half = std::f64::consts::FRAC_PI_2;
    let angle = end.atan2(sigma);
    let rest = tail_angle(p, C::new(sigma, end), wrap(at.0 - d * angle));
    let phi = turned + d * (half - angle) - rest;
    let n = d / 2.0 - phi / std::f64::consts::PI;
    ((n - n.round()).abs() < 0.1 && n.round() >= 0.0).then(|| n.round() as usize)
}

#[cfg(test)]
mod tests {
    use super::*;

    thread_local!(pub(super) static BLOCK_FAILS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) });
    thread_local!(pub(super) static FURTHER_CALLS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) });

    /// `x' = A_0 x` with the pair `+-i omega`, written as in the HH floor test.
    fn pair(omega: f64) -> LinearDde {
        LinearDde {
            dim: 2,
            a0: vec![0.0, 1.0, -(omega * omega), 0.0],
            delays: vec![(1.0, vec![0.0; 4])],
        }
    }

    fn norms(p: &LinearDde) -> (f64, Vec<f64>) {
        (
            frobenius(&p.a0),
            p.delays.iter().map(|(_, a)| frobenius(a)).collect(),
        )
    }

    // With 300 states a circle cannot be paid for, and the Newton step of det Delta decides;
    // with 2 the circle does. State 0 has `x' = -x(t - 200) / 2`, the others `x' = -x`.
    #[test]
    fn a_zero_is_told_from_a_small_residual_with_and_without_a_circle() {
        for d in [2, 300] {
            let mut a0 = vec![0.0; d * d];
            let mut a1 = vec![0.0; d * d];
            for i in 1..d {
                a0[i * d + i] = -1.0;
            }
            a1[0] = -0.5;
            let p = LinearDde {
                dim: d,
                a0,
                delays: vec![(200.0, a1)],
            };
            let norms = norms(&p);
            let (root, _) = refine(&p, &norms, C::new(0.0, 0.0157)).expect("a root");
            // Delta is exactly singular at -1.
            for z in [root, C::new(-1.0, 0.0)] {
                assert!(zero_at(&p, &norms, z, 0.0, 200.0), "d {d}: {z:?}");
            }
            assert!(
                !zero_at(&p, &norms, C::new(-0.3, 0.2), 1e-30, 200.0),
                "d {d}"
            );
        }
    }

    // The eigensolver can return a pair `+-i omega` with omega near 1e-7 as two real values
    // (seen on the Intel macOS runner). Newton on the real axis then has no root to settle
    // on, and its last iterate has a residual near omega^2, below the acceptance bound.
    // These are the starts that runner gave at omega = 1.0001 x the HH floor at s = 1.
    #[test]
    fn a_real_start_that_does_not_settle_finds_the_complex_pair() {
        let omega = 2.220_668_093_855_238e-7;
        let p = pair(omega);
        for re in [7.325_032_541_691_764e-8, -7.325_039_123_268_355e-8] {
            let (lam, rho) = refine(&p, &norms(&p), C::new(re, 0.0)).expect("a root");
            assert!(rho <= RESIDUAL_BOUND, "start {re:e}: rho {rho:e}");
            assert!(lam.re.abs() <= 1e-15, "start {re:e}: {lam:?}");
            assert!(
                (lam.im.abs() - omega).abs() <= 1e-12 * omega,
                "start {re:e}: {lam:?}"
            );
        }
    }

    // A real root that Newton reaches keeps its exact zero imaginary part.
    #[test]
    fn a_real_start_at_a_real_root_stays_real() {
        let p = LinearDde {
            dim: 2,
            a0: vec![0.0, 1.0, 1e-14, 0.0],
            delays: vec![(1.0, vec![0.0; 4])],
        };
        let (lam, rho) = refine(&p, &norms(&p), C::new(1.1e-7, 0.0)).expect("a root");
        assert!(rho <= RESIDUAL_BOUND, "rho {rho:e}");
        assert_eq!(lam.im, 0.0, "{lam:?}");
        assert!((lam.re - 1e-7).abs() <= 1e-12 * 1e-7, "{lam:?}");
    }

    // `x_0' = -x_0 + x_0(t - 1) / 2` and `x_1' = -2 x_1`, which nothing delayed reads. Several
    // eigenvalues of the whole model's matrix are roots to the last digits.
    #[test]
    fn no_run_is_made_on_the_whole_model_at_a_root_that_is_listed() {
        let p = LinearDde {
            dim: 2,
            a0: vec![-1.0, 0.0, 0.0, -2.0],
            delays: vec![(1.0, vec![0.5, 0.0, 0.0, 0.0])],
        };
        let o = RootOptions {
            n: 20,
            re_min: -3.0,
        };
        let set = characteristic_roots(&p, &o).unwrap();
        let is_split_off = |r: &&CharRoot| r.re == -2.0 && r.im == 0.0;
        let taken: Vec<CharRoot> = set.roots.iter().filter(is_split_off).copied().collect();
        assert_eq!(taken.len(), 1, "{:?}", set.roots);
        let listed: Vec<Kept> = set
            .roots
            .iter()
            .filter(|r| !is_split_off(r) && r.im >= 0.0)
            .map(|r| Kept {
                root: C::new(r.re, r.im),
                residual: r.residual,
                times: 1,
                landed: 1,
                spread: 0.0,
                pair: r.im > 0.0,
            })
            .collect();
        assert!(!listed.is_empty(), "{:?}", set.roots);
        let starts = further_starts(&(&p, &[0], &taken), &o, &listed);
        for &(start, via, _) in &starts {
            for k in &listed {
                assert!(
                    (start - k.root).abs() > DEDUPE_TOL * (1.0 + k.root.abs()),
                    "a run from the listed root {:?}",
                    k.root
                );
            }
            if (start - C::new(-2.0, 0.0)).abs() <= 1e-12 {
                assert_eq!((via.re, via.im), (start.re, start.im));
            }
        }
        // The split-off root is a start of the smaller system.
        assert!(
            starts
                .iter()
                .any(|(start, ..)| (*start - C::new(-2.0, 0.0)).abs() <= 1e-12),
            "no start at -2"
        );
    }

    // The model of the test above. At `n = 20` every eigenvalue right of -3 has its root beside
    // it; with a delay of 300 at `n = 4` it has not.
    #[test]
    fn no_further_start_is_asked_for_where_the_degree_resolves_the_roots() {
        let mut p = LinearDde {
            dim: 2,
            a0: vec![-1.0, 0.0, 0.0, -2.0],
            delays: vec![(1.0, vec![0.5, 0.0, 0.0, 0.0])],
        };
        let o = RootOptions {
            n: 20,
            re_min: -3.0,
        };
        FURTHER_CALLS.set(0);
        characteristic_roots(&p, &o).unwrap();
        assert_eq!(FURTHER_CALLS.get(), 0);
        p.delays[0].0 = 300.0;
        characteristic_roots(&p, &RootOptions { n: 4, ..o }).unwrap();
        assert_eq!(FURTHER_CALLS.get(), 1);
    }

    // `x_0' = -x_0 + x_0(t - 1) / 2`, and two states that nothing delayed reads with the roots
    // `-2 +- i`.
    #[test]
    fn the_whole_model_is_searched_where_a_split_off_block_has_no_eigenvalues() {
        let p = LinearDde {
            dim: 3,
            a0: vec![-1.0, 0.0, 0.0, 0.0, -2.0, 1.0, 0.0, -1.0, -2.0],
            delays: vec![(1.0, vec![0.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])],
        };
        let o = RootOptions {
            n: 20,
            re_min: -3.0,
        };
        let split = characteristic_roots(&p, &o).unwrap();
        BLOCK_FAILS.set(true);
        let whole = characteristic_roots(&p, &o);
        BLOCK_FAILS.set(false);
        let whole = whole.unwrap();
        assert_eq!(whole.roots.len(), split.roots.len(), "{:?}", whole.roots);
        for (x, y) in whole.roots.iter().zip(&split.roots) {
            assert!((x.re - y.re).hypot(x.im - y.im) <= 1e-12, "{x:?} {y:?}");
        }
    }

    // Two states are read, through one delayed entry, and six are not: every product with a
    // basis vector is formed over three columns of eight, with the bits of the full sum.
    #[test]
    fn the_block_of_a_split_off_part_has_the_bits_of_the_full_products() {
        let d = 8;
        let mut a0 = vec![0.0; d * d];
        for r in 0..d {
            for c in 0..d {
                if (r < 2) == (c < 2) || (r >= 2 && c < 2) {
                    a0[r * d + c] = 0.1 + 1.0 / (1 + r + 3 * c) as f64;
                }
            }
        }
        let mut a1 = vec![0.0; d * d];
        a1[1] = 0.7;
        let p = LinearDde {
            dim: d,
            a0,
            delays: vec![(1.0, a1)],
        };
        let u = unread(&p).unwrap();
        assert_eq!(u.pivot, [0, 1]);
        for (j, v) in u.basis.iter().enumerate() {
            for (i, &f) in u.free.iter().enumerate() {
                let full: f64 = (0..d).fold(0.0, |s, c| s + p.a0[f * d + c] * v[c]);
                let block = u.block[i * u.free.len() + j];
                assert_eq!(block.to_bits(), full.to_bits(), "{i} {j}");
            }
        }
    }

    // `Delta = l + e^(1 - l)`, whose derivative is 0 at `l = 1`. From a real start beside 1 the
    // first Newton step goes to about -2e14, where `Delta` overflows and every later step is
    // small against `l`, so the step test passes. That run has not settled: the start is run
    // again from beside the axis and finds a root. The same holds with the start and the
    // matrix moved by a few units in the last place, so on every platform.
    #[test]
    fn a_real_start_that_leaves_for_where_delta_overflows_is_run_a_second_time() {
        for m in [-3.0, 0.0, 3.0] {
            let b = -std::f64::consts::E * (1.0 + m * f64::EPSILON);
            let p = LinearDde {
                dim: 1,
                a0: vec![0.0],
                delays: vec![(1.0, vec![b])],
            };
            let norms = frobenius_norms(&p);
            for beside in [1e-14, 2e-14, 4e-14] {
                for k in [-4.0, 0.0, 4.0] {
                    let start = C::new((1.0 + beside) * (1.0 + k * f64::EPSILON), 0.0);
                    let what = format!("{m} {beside:e} {k}");
                    let (far, _, settled) =
                        newton(&p, &norms, start, &mut None).expect("a last iterate");
                    assert!(far.re < -1e13 && !settled, "{what}: {} {settled}", far.re);
                    assert!(!delta_rows(&p, &norms, far).2.is_empty(), "{what}");
                    let (root, rho) = refine(&p, &norms, start).expect("a root");
                    assert!(rho <= RESIDUAL_BOUND, "{what}: {rho:e}");
                    let off = (root.re - 0.394_979_082_707_293)
                        .hypot(root.im.abs() - 1.788_188_041_383_629);
                    assert!(off <= 1e-12, "{what}: {} {}", root.re, root.im);
                }
            }
        }
    }
}
