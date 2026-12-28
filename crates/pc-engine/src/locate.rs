//! Locating special points between two accepted points (SPEC section 5).
//!
//! When a test function changes sign strictly between points k and k+1, the zero is found
//! on the step with Illinois regula falsi on s in [0, 1] (Dowell and Jarratt, BIT 11, 1971,
//! the Illinois modification of regula falsi). The trial point at s is the corrector
//! solution on the hyperplane `v_kᵀ(x - x_k) = s h` started from the predictor
//! `x_k + s h v_k`, and the tangent and psi_BP at it use the border `v_k`, as at the
//! accepted point k+1. A corrector can reach another part of the curve on that hyperplane, so
//! a trial that does not lie on the step (`on_step`) is a failed trial.
//! The values at s = 0 and s = 1 are the stored test values, except
//! for H, where every value is the plain product scaled by its modulus at point k
//! (`psi_h_relative`), and for a long product over the multipliers (PD, NS and the curve tests
//! built the same way) that underflowed to 0 or to a subnormal at an end of the step, where
//! both ends and every trial use the product in units of a power of two
//! (`Problem::codim2_scaled`). A zero of an equilibrium test found here is not refined; the
//! defining systems of Task 8 do that. A zero of a codim-2 test is polished by Newton's
//! method along the curve (`refine_zero`) and flagged `refined` when that converges.

use crate::branch::{Extras, Options, Point, SpecialPoint, StopReason};
use crate::cycle::times_two_500;
use crate::error::EngineError;
use crate::normal::zero_to_rounding;
use crate::palc::{
    Corrected, FLOOR, classify, correct, det_is_noise, norm_inf, off_predictor, tangent_or_kernel,
    unless_cancelled,
};
use crate::problem::Problem;
use crate::tests_fn::{self, BP, H, HopfZero, LP, Pair, classify_h_zero_without, value_at};
use pc_linalg::singular_values;
use std::sync::atomic::AtomicBool;

/// A located zero of a codim-2 test counts only if its value is at most this fraction of the
/// smaller end value of the step. A sign change through a pole (the first Lyapunov coefficient
/// at a zero-Hopf point, say) leaves the search at a large value and fails this check.
pub(crate) const POLE_TOL: f64 = 1e-2;

/// A BP or H search passes a pole only where a value at its bracket grew to more than this
/// times the value at that end of the step (`locate_one` states the whole rule). A jump between
/// two finite values stays near the values beside it.
const POLE_GROWTH: f64 = 10.0;

/// The bits of what `detect_tests` returns (see there).
pub(crate) const BP_POLE: u8 = 1 << BP;
pub(crate) const OTHER_FAILURE: u8 = 1 << 3;

/// A codim-2 value at an end of a step of at most this times the other values around it is
/// zero up to rounding. Landings measured at 1e-17 to 1e-15 against values of 1e-4 and more.
const ROUND_END: f64 = 1e-10;

/// The values around a rounding-level one must be larger than this. A test that is zero along
/// the whole curve leaves rounding noise at every point (1e-18 on the Lotka-Volterra line of
/// centres), and one of those values far below the others is no point.
const TEST_FLOOR: f64 = 1e-12;

/// Whether `x` is at rounding level against `other` and against `before`, where that is a
/// number.
fn at_rounding(x: f64, other: f64, before: f64) -> bool {
    let small = |y: f64| y.abs() > TEST_FLOOR && x.abs() <= ROUND_END * y.abs();
    small(other) && (before.is_nan() || small(before))
}

/// The bracket width, as arclength on the step, at which a search that used every trial counts
/// as unfinished: the accuracy SPEC section 5 states for a point that is not refined.
const WIDE_BRACKET: f64 = 1e-8;

/// A search needs this many trials before a wide bracket means that it stalled. A smaller
/// `max_locate` is the caller's own cap and is left as it is.
const STALL_TRIALS: usize = 8;

/// Newton steps `refine_zero` takes before it gives up.
const REFINE_ITERS: usize = 8;

/// The step from point k, with the data every trial needs.
struct Step<'a> {
    xk: &'a [f64],
    v: &'a [f64],
    h: f64,
    /// The distance from the start of the step to its end (`distance`).
    reach: f64,
    /// The point at the start of the step.
    from: &'a Point,
}

/// The distance from `xk` to the point `end`.
pub(crate) fn distance(xk: &[f64], end: impl IntoIterator<Item = f64>) -> f64 {
    let d2: f64 = xk.iter().zip(end).map(|(a, b)| (b - a) * (b - a)).sum();
    d2.sqrt()
}

/// Whether a point `x` that a search found lies on the step from `xk` with the tangent `v`:
/// across `v` it is no farther from `xk` than the end of the step is from the start, `reach`
/// (SPEC section 5). A point of another part of the curve can lie on the same hyperplane
/// `v^T (x - xk)`, far across. The rounding of the corrector is allowed on top.
pub(crate) fn on_step(x: &[f64], xk: &[f64], v: &[f64], reach: f64, tol_x: f64) -> bool {
    let along: f64 = v
        .iter()
        .zip(x.iter().zip(xk))
        .map(|(v, (a, b))| v * (a - b))
        .sum();
    let off = off_predictor(xk, v, along, x);
    off <= reach || off <= reach + (x.len() as f64).sqrt() * tol_x.max(FLOOR * norm_inf(x))
}

/// Whether a state of `pt` is far from its value at `from`, the start of the step, by the rule
/// for a jump (`state_jump`, SPEC section 5) on an equilibrium or fixed point branch. That
/// rule is the same in any scale, which `on_step` is not where the parameter's units are far
/// larger than a state's; it does depend on the origin of a state, against whose size it
/// measures the change.
pub(crate) fn jumps_off(p: &dyn Problem, from: &Point, pt: &Point, tol_x: f64) -> bool {
    p.checks_other_branch() && crate::ep::state_jump(&[from.clone(), pt.clone()], tol_x).is_some()
}

enum Trial {
    Ok(Point),
    Failed,
    Stop(StopReason),
}

/// Corrects at `s` on the step and evaluates the tests there. A cancel is a `Stop`. A
/// failed corrector, a point off the step (`on_step`), a failed tangent or a NaN value of
/// test `t` is `Failed`, and so is any other error: a locate failure never stops the run. A recursion cap error is a `Stop`
/// too, so it is never hidden as a failed trial (SPEC 8af-5).
fn trial(
    p: &mut dyn Problem,
    st: &Step,
    s: f64,
    t: usize,
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
) -> Trial {
    let start: Vec<f64> = st
        .xk
        .iter()
        .zip(st.v)
        .map(|(x, d)| x + s * st.h * d)
        .collect();
    let (x, iters) = match correct(p, st.xk, st.v, s * st.h, start, opts, cancel) {
        Corrected::Done { x, iters } => (x, iters),
        Corrected::Failed => return Trial::Failed,
        Corrected::Stop(StopReason::Cancelled) => return Trial::Stop(StopReason::Cancelled),
        // A recursion cap hit stops the run, so it is never a failed trial (SPEC 8af-5).
        Corrected::Stop(r @ StopReason::Error(EngineError::CallLimit(_))) => return Trial::Stop(r),
        // Any other stop reason is a failure of this trial only (ruling: never stop the run
        // because of a locate failure).
        Corrected::Stop(_) => return Trial::Failed,
    };
    if !on_step(&x, st.xk, st.v, st.reach, opts.tol_x) {
        return Trial::Failed;
    }
    let built = tangent_or_kernel(p, &x, st.v).and_then(|(vn, d)| {
        unless_cancelled(cancel)?;
        tests_fn::evaluate(p, &x, &vn, d, opts, warnings).map(|r| (vn, r))
    });
    match built {
        Ok((vn, r)) if !r.value(t).is_nan() => {
            let n = x.len() - 1;
            let pt = Point {
                u: x[..n].to_vec(),
                alpha: x[n],
                tangent: vn,
                eigenvalues: r.eigenvalues,
                tests: r.tests,
                codim2: r.codim2,
                h: s * st.h,
                newton_iters: iters,
                mesh: p.mesh(),
            };
            if jumps_off(p, st.from, &pt, opts.tol_x) {
                return Trial::Failed;
            }
            Trial::Ok(pt)
        }
        Err(EngineError::Cancelled) => Trial::Stop(StopReason::Cancelled),
        Err(e) if e.is_call_limit() => Trial::Stop(StopReason::Error(e)),
        _ => Trial::Failed,
    }
}

/// Whether `a` and `b` are nonzero and of opposite sign. The product `a * b` cannot say that:
/// for two values near 1e-170, such as a determinant over many slow states, it is a signed zero.
fn opposite(a: f64, b: f64) -> bool {
    (a < 0.0 && b > 0.0) || (a > 0.0 && b < 0.0)
}

/// What the search on a step compares.
#[derive(Clone, Copy)]
enum Score<'a> {
    /// The stored test values.
    Stored,
    /// `psi_h_relative` against this log modulus (test H), without these pairs of
    /// eigenvalues, which sum to zero over the whole step.
    Hopf(f64, &'a [Pair]),
    /// `Problem::codim2_scaled` in units of 2^(500 k) with this k, for a long product whose
    /// stored value at an end of the step underflowed.
    Product(i32),
    /// `Problem::codim2_without` this many factors, against this log modulus.
    Without(f64, usize),
}

/// The value of test `t` that `how` names, at the point `x` with these stored values.
fn score(
    p: &dyn Problem,
    how: Score<'_>,
    t: usize,
    x: &[f64],
    (tests, codim2, eigs): (&[f64; 3], &[f64], &[(f64, f64)]),
) -> f64 {
    match how {
        Score::Stored => value_at(tests, codim2, t),
        Score::Hopf(l, []) => tests_fn::psi_h_relative(eigs, l),
        Score::Hopf(l, sitting) => {
            tests_fn::over_reference(tests_fn::psi_h_without(eigs, sitting), l)
        }
        Score::Product(k0) => p
            .codim2_scaled(t - 3, x, eigs)
            .map_or(f64::NAN, |(m, k)| times_two_500(m, k - k0)),
        Score::Without(l, held) => tests_fn::over_reference(p.codim2_without(t - 3, eigs, held), l),
    }
}

/// The unknown `(u, alpha)` of a stored point.
fn unknown(pt: &Point) -> Vec<f64> {
    pt.u.iter().copied().chain([pt.alpha]).collect()
}

/// The end values of test `t`, rewritten when one stored end of a codim-2 long product is 0,
/// subnormal or infinite: both ends in units of the power of two at point k, so that the sign
/// and the size are those of the product itself. `None` when the stored values are what there
/// is.
fn underflowed_ends(
    p: &dyn Problem,
    t: usize,
    (a, b): (f64, f64),
    (pk, pk1): (&Point, &Point),
) -> Option<(f64, f64, i32)> {
    if t < 3 || a.is_nan() || b.is_nan() || (a.is_normal() && b.is_normal()) {
        return None;
    }
    let (ma, ka) = p.codim2_scaled(t - 3, &unknown(pk), &pk.eigenvalues)?;
    let (mb, kb) = p.codim2_scaled(t - 3, &unknown(pk1), &pk1.eigenvalues)?;
    let k0 = if ma != 0.0 { ka } else { kb };
    Some((times_two_500(ma, ka - k0), times_two_500(mb, kb - k0), k0))
}

/// Whether `a` and `b` are nonzero and of the same sign, without their product.
fn same_sign(a: f64, b: f64) -> bool {
    (a > 0.0 && b > 0.0) || (a < 0.0 && b < 0.0)
}

/// What a test of a step is taken without, since it stays zero along the whole step.
#[derive(Clone, Copy)]
struct Without<'a> {
    /// Pairs of eigenvalues that sum to zero there (test H).
    pairs: &'a [Pair],
    /// The number of factors of a codim-2 long product that sit at zero there.
    factors: usize,
}

/// Label of a zero of test `t` at a point with these eigenvalues; `None` for a zero of
/// psi_H that has no pair behind it. Tests 0..3 are the equilibrium tests; `3 + i` is codim-2
/// test `i` of the problem, which names it. Both are judged without what `left` names.
fn label(p: &dyn Problem, t: usize, eigs: &[(f64, f64)], left: Without) -> Option<&'static str> {
    match t {
        LP => Some("LP"),
        BP => Some(p.bp_label().unwrap_or("BP")),
        H => match classify_h_zero_without(eigs, left.pairs) {
            HopfZero::Hopf => Some("H"),
            HopfZero::NeutralSaddle => Some("NSA"),
            HopfZero::NoPair => None,
        },
        _ => p.codim2_label_without(t - 3, eigs, left.factors),
    }
}

/// What `label_at` finds at a zero of a test.
enum Zero {
    Named(&'static str),
    /// No pair is behind the zero of psi_H, or the problem drops its codim-2 zero.
    Nameless,
    /// Two eigenvalues are zero at once: no point, and the warning is given.
    TwoZeros,
}

/// Two critical eigenvalues are zero together where their modulus is at most this part of the
/// largest at the other points of the step, and the second smallest singular value of the
/// Jacobian at most this part of the smallest one there.
const ZERO_PAIR: f64 = 1e-8;

/// Whether the two critical eigenvalues `a`, `b` at `pt` are zero at once with two independent
/// null vectors, as where several branches meet. One Jordan block, as at a Bogdanov-Takens
/// point, has one null vector: its second smallest singular value does not fall on the step.
/// An exact conjugate pair whose imaginary part is above the rounding of the Jacobian is a
/// pair off the real axis, however slow, and no two zeros.
fn two_zeros(
    p: &mut dyn Problem,
    pt: &Point,
    ends: &[&Point],
    [a, b]: Pair,
) -> Result<bool, StopReason> {
    let modulus = |z: &(f64, f64)| z.0.hypot(z.1);
    let size = ends
        .iter()
        .flat_map(|e| &e.eigenvalues)
        .fold(0.0_f64, |m, z| m.max(modulus(z)));
    if modulus(&a).max(modulus(&b)) > ZERO_PAIR * size {
        return Ok(false);
    }
    let mut beside = 0.0_f64;
    for e in ends {
        if let Some(s) = singular_at(p, e)? {
            beside = beside.max(s[s.len() - 1]);
        }
    }
    Ok(singular_at(p, pt)?.is_some_and(|s| {
        let slow_pair = a.0 == b.0 && a.1 == -b.1 && !zero_to_rounding(a.1, s[0]);
        !slow_pair && s[s.len() - 2] <= ZERO_PAIR * beside
    }))
}

/// [`label`] of a zero of test `t` at the point `pt`, `ends` the other points of its step. A
/// zero of psi_H is judged with the Jacobian there too (`two_zeros`, `hopf_pair`). Two zero
/// eigenvalues at once add a warning that names `near`, the point of the branch.
fn label_at(
    p: &mut dyn Problem,
    t: usize,
    pt: &Point,
    ends: &[&Point],
    left: Without,
    near: usize,
    warnings: &mut Vec<String>,
) -> Result<Zero, StopReason> {
    let named = |l: Option<&'static str>| l.map_or(Zero::Nameless, Zero::Named);
    if t != H {
        return Ok(named(label(&*p, t, &pt.eigenvalues, left)));
    }
    let Some(pair) = tests_fn::critical_values(&pt.eigenvalues, left.pairs) else {
        return Ok(Zero::Nameless);
    };
    if two_zeros(p, pt, ends, pair)? {
        warnings.push(format!(
            "two eigenvalues are zero at once near point {near}, so a branch point where \
             several branches meet is possible; to look for them, start a run from an \
             equilibrium beside it, or add a small coupling to the model"
        ));
        return Ok(Zero::TwoZeros);
    }
    Ok(Zero::Named(if hopf_pair(p, pt, ends, pair)? {
        "H"
    } else {
        "NSA"
    }))
}

/// A pair of another point of the step whose imaginary part is within this factor of that of
/// the critical pair counts as the same pair there.
const SAME_PAIR: f64 = 4.0;

/// The singular values of the Jacobian at `pt`, `None` for a problem without one.
fn singular_at(p: &mut dyn Problem, pt: &Point) -> Result<Option<Vec<f64>>, StopReason> {
    let Some(a) = p.state_jacobian(&unknown(pt)).map_err(classify)? else {
        return Ok(None);
    };
    let n = a.len().isqrt();
    Ok(singular_values(&a, n, n).ok())
}

/// Whether the critical pair `a`, `b` of psi_H at `pt` is a pair off the real axis (SPEC
/// section 5). A pair above the floor of `conjugate_pair` is one. Below it, as in slow units
/// of time, the pair has to be told from rounding noise: it is there at the other points of
/// the step too, and the Jacobian is farther than rounding from a singular one, or is singular
/// for a separate zero eigenvalue beside the pair, as at a zero-Hopf point.
fn hopf_pair(
    p: &mut dyn Problem,
    pt: &Point,
    ends: &[&Point],
    [a, b]: Pair,
) -> Result<bool, StopReason> {
    if tests_fn::conjugate_pair(a, b) {
        return Ok(true);
    }
    let w = a.1.abs();
    let same = |z: &(f64, f64)| z.1 > 0.0 && z.1 <= SAME_PAIR * w && w <= SAME_PAIR * z.1;
    if !(a.0 == b.0 && a.1 == -b.1 && w > 0.0)
        || !ends.iter().all(|e| e.eigenvalues.iter().any(same))
    {
        return Ok(false);
    }
    let apart = pt
        .eigenvalues
        .iter()
        .any(|z| z.0.hypot(z.1) <= ZERO_PAIR * w);
    Ok(singular_at(p, pt)?.is_some_and(|s| apart || !zero_to_rounding(s[s.len() - 1], s[0])))
}

fn special(label: &str, index: usize, point: Point) -> SpecialPoint {
    SpecialPoint {
        label: label.to_string(),
        index,
        point,
        extras: Extras::default(),
    }
}

/// Finds the zero of test `t` on the step; `fa` and `fb` are its values at the ends, of
/// opposite sign. `how` names what a trial is scored with: its stored value,
/// `psi_h_relative` (test H) or a long product rebuilt from its multipliers. Returns
/// `Ok(None)` when the search fails, and also when a codim-2 test ends at a value above
/// `POLE_TOL` times its smaller end value, since that sign change is a pole and not a zero.
/// So is a BP or H search that passes a pole, which sets `pole`. That is so where at neither
/// end of the bracket the latest trial came nearer to zero than the one before it, a value at
/// an end of the bracket grew to more than `POLE_GROWTH` times the value at that end of the
/// step, and the point the search would give is farther from zero than the end of the step
/// on its side.
/// The LP test is a part of a unit vector and has no pole.
///
/// Regula falsi creeps where the test spans many orders of magnitude over one step. A search
/// that used all `max_locate` trials and left a bracket wider than `WIDE_BRACKET` is finished
/// by up to `max_locate` bisection steps; a codim-2 search only when it would be dropped.
/// The `bool` returned is
/// true when a bisected search still has such a bracket. A search that ended on a failed
/// trial is not bisected and does not warn. Where the bisection moved away from the trial
/// that had the smallest value, `left` gets that trial.
#[allow(clippy::too_many_arguments)]
fn locate_one(
    p: &mut dyn Problem,
    st: &Step,
    t: usize,
    (fa, fb): (f64, f64),
    how: Score<'_>,
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
    left: &mut Option<Point>,
    pole: &mut bool,
) -> Result<Option<(f64, Point, bool)>, StopReason> {
    let (mut lo, mut hi, mut flo, mut fhi) = (0.0, 1.0, fa, fb);
    let mut side = 0i8;
    // The values at the ends of the bracket, without the halving of the Illinois rule, and
    // for each end whether its latest trial came nearer to zero (bit 0 lo, bit 1 hi).
    let (mut vlo, mut vhi) = (fa, fb);
    let mut fell = 0u8;
    // Parameter, value and point of the trial that is nearest to zero.
    let mut best: Option<(f64, f64, Point)> = None;
    let mut ran_out = true;
    for _ in 0..opts.max_locate {
        if (hi - lo) * st.h <= 1e-13 {
            ran_out = false;
            break;
        }
        let mut s = (lo * fhi - hi * flo) / (fhi - flo);
        if !(s > lo && s < hi) {
            s = 0.5 * (lo + hi);
        }
        let (s, pt) = match trial(p, st, s, t, opts, cancel, warnings) {
            Trial::Ok(pt) => (s, pt),
            Trial::Stop(r) => return Err(r),
            // One retry at the midpoint of the bracket.
            Trial::Failed => {
                let m = 0.5 * (lo + hi);
                match trial(p, st, m, t, opts, cancel, warnings) {
                    Trial::Ok(pt) => (m, pt),
                    Trial::Stop(r) => return Err(r),
                    Trial::Failed => {
                        ran_out = false;
                        break;
                    }
                }
            }
        };
        let data = (&pt.tests, pt.codim2.as_slice(), pt.eigenvalues.as_slice());
        let fs = score(&*p, how, t, &unknown(&pt), data);
        // A determinant or an H product below the range of f64 is +-f64::MIN_POSITIVE
        // (`Lu::det`, `psi_h_relative`): only its sign is known, so among such trials the
        // latest, nearest to the zero, is kept.
        if best.as_ref().is_none_or(|(_, b, _)| {
            fs.abs() < b.abs() || (fs.abs() == b.abs() && b.abs() == f64::MIN_POSITIVE)
        }) {
            best = Some((s, fs, pt));
        }
        if fs == 0.0 {
            ran_out = false;
            break;
        }
        if same_sign(fs, fhi) {
            hi = s;
            fell = (fell & !2) | (u8::from(fs.abs() < vhi.abs()) << 1);
            (fhi, vhi) = (fs, fs);
            if side == -1 {
                flo /= 2.0;
            }
            side = -1;
        } else {
            lo = s;
            fell = (fell & !1) | u8::from(fs.abs() < vlo.abs());
            (flo, vlo) = (fs, fs);
            if side == 1 {
                fhi /= 2.0;
            }
            side = 1;
        }
    }
    let wide = |lo: f64, hi: f64| (hi - lo) * st.h > WIDE_BRACKET;
    let mut unfinished = false;
    let tol = POLE_TOL * fa.abs().min(fb.abs());
    // A codim-2 search that creeps and has a value below `tol` is left as it is, since extra
    // trials would only change what a problem keeps between evaluations. One that the pole
    // guard below would drop is bisected as well: a product over many multipliers can change
    // by many powers of ten in one step.
    let kept = t >= 3 && best.as_ref().is_some_and(|(_, v, _)| v.abs() <= tol);
    if !kept && ran_out && opts.max_locate >= STALL_TRIALS && wide(lo, hi) {
        // Bisection halves the bracket whatever the values are.
        let mut last = None;
        for _ in 0..opts.max_locate {
            if (hi - lo) * st.h <= 1e-13 {
                break;
            }
            let s = 0.5 * (lo + hi);
            let pt = match trial(p, st, s, t, opts, cancel, warnings) {
                Trial::Ok(pt) => pt,
                Trial::Stop(r) => return Err(r),
                Trial::Failed => break,
            };
            let data = (&pt.tests, pt.codim2.as_slice(), pt.eigenvalues.as_slice());
            let fs = score(&*p, how, t, &unknown(&pt), data);
            last = Some((s, fs, pt));
            if fs == 0.0 {
                (lo, hi) = (s, s);
                break;
            }
            if same_sign(fs, fhi) {
                fell = (fell & !2) | (u8::from(fs.abs() < vhi.abs()) << 1);
                (hi, vhi) = (s, fs);
            } else {
                fell = (fell & !1) | u8::from(fs.abs() < vlo.abs());
                (lo, vlo) = (s, fs);
            }
        }
        unfinished = wide(lo, hi);
        // The trial with the smallest value so far stays when the bisection closed in on
        // it. Outside the bracket it may be far from the zero, so the last trial replaces it.
        if let Some(l) = last
            && !best
                .as_ref()
                .is_some_and(|(s, v, _)| (lo..=hi).contains(s) && v.abs() <= l.1.abs())
        {
            *left = best.replace(l).map(|(_, _, pt)| pt);
        }
    }
    let grew = |v: f64, end: f64| v.abs() > POLE_GROWTH * end.abs();
    *pole = (t == BP || t == H)
        && fell == 0
        && (grew(vlo, fa) || grew(vhi, fb))
        && best
            .as_ref()
            .is_some_and(|&(_, v, _)| v.abs() > if same_sign(v, fa) { fa } else { fb }.abs());
    // A search that ended on a failed trial still returns the best valid trial so far.
    Ok(best
        .filter(|(_, v, _)| !*pole && (t < 3 || v.abs() <= tol))
        .map(|(s, _, pt)| (s, pt, unfinished)))
}

/// Polishes the located zero `pt` of codim-2 test `t` with Newton's method along the curve.
/// The point is on the curve already, so the system [F(x); test(x)] = 0 reduces to one
/// unknown, the arclength along the tangent: the slope of the test is a forward difference
/// along the tangent, each step is a corrector solve of that length from the current
/// point, and the run ends when a step is shorter than `tol_x` (scaled by 1 + |x|). The
/// result is `Ok(None)`, and the caller keeps `pt`, when the test is undefined or flat
/// nearby, a step is longer than the step being searched, the corrector fails, the point
/// leaves the step, or the iteration does not converge. Only a cancel or a recursion cap
/// error is an `Err`.
#[allow(clippy::too_many_arguments)]
fn refine_zero(
    p: &mut dyn Problem,
    st: &Step,
    t: usize,
    how: Score<'_>,
    pt: &Point,
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
) -> Result<Option<Point>, StopReason> {
    // Any error but a cancel or a recursion limit only means that this point stays
    // unrefined. A recursion limit stops the run, so it is never hidden as an unrefined point.
    fn give_up<T>(e: EngineError) -> Result<Option<T>, StopReason> {
        match e {
            EngineError::Cancelled => Err(StopReason::Cancelled),
            e @ EngineError::CallLimit(_) => Err(StopReason::Error(e)),
            _ => Ok(None),
        }
    }
    let mut cur = pt.clone();
    let mut x: Vec<f64> = cur.u.iter().copied().chain([cur.alpha]).collect();
    let (mut tau, mut det) = match tangent_or_kernel(p, &x, st.v) {
        Ok(r) => r,
        Err(e) => return give_up(e),
    };
    for _ in 0..REFINE_ITERS {
        let data = (
            &cur.tests,
            cur.codim2.as_slice(),
            cur.eigenvalues.as_slice(),
        );
        let val = score(&*p, how, t, &x, data);
        if val == 0.0 {
            return Ok(Some(cur));
        }
        let scale = 1.0 + x.iter().map(|a| a * a).sum::<f64>().sqrt();
        let eps = f64::EPSILON.sqrt() * scale;
        let xe: Vec<f64> = x.iter().zip(&tau).map(|(a, d)| a + eps * d).collect();
        if let Err(e) = unless_cancelled(cancel) {
            return give_up(e);
        }
        let slope = match tests_fn::evaluate(p, &xe, &tau, det, opts, warnings) {
            Ok(r) => {
                let data = (&r.tests, r.codim2.as_slice(), r.eigenvalues.as_slice());
                (score(&*p, how, t, &xe, data) - val) / eps
            }
            Err(e) => return give_up(e),
        };
        let ds = -val / slope;
        if !ds.is_finite() || ds.abs() > st.h.abs() {
            return Ok(None);
        }
        let start: Vec<f64> = x.iter().zip(&tau).map(|(a, d)| a + ds * d).collect();
        let (xn, iters) = match correct(p, &x, &tau, ds, start, opts, cancel) {
            Corrected::Done { x, iters } => (x, iters),
            Corrected::Stop(StopReason::Cancelled) => return Err(StopReason::Cancelled),
            Corrected::Stop(r @ StopReason::Error(EngineError::CallLimit(_))) => return Err(r),
            Corrected::Failed | Corrected::Stop(_) => return Ok(None),
        };
        let (tn, dn) = match tangent_or_kernel(p, &xn, &tau) {
            Ok(r) => r,
            Err(e) => return give_up(e),
        };
        if let Err(e) = unless_cancelled(cancel) {
            return give_up(e);
        }
        let r = match tests_fn::evaluate(p, &xn, &tn, dn, opts, warnings) {
            Ok(r) if !r.value(t).is_nan() => r,
            Ok(_) => return Ok(None),
            Err(e) => return give_up(e),
        };
        // The step coordinate s h of the new point, which must stay between the end points.
        let along: f64 =
            st.v.iter()
                .zip(xn.iter().zip(st.xk))
                .map(|(v, (a, b))| v * (a - b))
                .sum();
        if along * st.h < 0.0
            || along.abs() > st.h.abs()
            || !on_step(&xn, st.xk, st.v, st.reach, opts.tol_x)
        {
            return Ok(None);
        }
        let n = xn.len() - 1;
        cur = Point {
            u: xn[..n].to_vec(),
            alpha: xn[n],
            tangent: tn.clone(),
            eigenvalues: r.eigenvalues,
            tests: r.tests,
            codim2: r.codim2,
            h: along,
            newton_iters: iters,
            mesh: p.mesh(),
        };
        x = xn;
        tau = tn;
        det = dn;
        if ds.abs() <= opts.tol_x * scale {
            return Ok((!jumps_off(p, st.from, &cur, opts.tol_x)).then_some(cur));
        }
    }
    Ok(None)
}

/// [`detect_tests`] for every test.
#[cfg(test)]
#[allow(clippy::too_many_arguments)]
pub(crate) fn detect_step(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    h: f64,
    points: &[Point],
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
    specials: &mut Vec<SpecialPoint>,
) -> Result<(), StopReason> {
    detect_tests(
        p,
        xk,
        v,
        h,
        points,
        opts,
        cancel,
        warnings,
        specials,
        u64::MAX,
    )
    .map(drop)
}

/// Looks for sign changes of the tests whose bit is set in `only` (test t in bit t) between
/// the last two points of `points` (points k and k+1, with k = len - 2) and appends the
/// special points found, ordered by s, to `specials`. `xk`, `v` and `h` describe the step
/// that reached point k+1: the start, its tangent and the length of the step. Only a cancel
/// or a recursion cap error is returned as an `Err`; a failed search pushes a warning. A run
/// that starts at a special point looks at fewer tests on its first step, and gives the
/// start point no label there. The result has bit t set when the sign change of test t, BP or
/// H, is a pass through a pole (`locate_one`), and `OTHER_FAILURE` when a test has no point
/// for another reason. A pole of psi_BP says nothing about another branch (`BP_POLE`).
#[allow(clippy::too_many_arguments)]
pub(crate) fn detect_tests(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    h: f64,
    points: &[Point],
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
    specials: &mut Vec<SpecialPoint>,
    only: u64,
) -> Result<u8, StopReason> {
    // Trials write to a scratch vector; its entries are merged without repeats.
    let mut scratch = Vec::new();
    let r = detect_inner(
        p,
        xk,
        v,
        h,
        points,
        opts,
        cancel,
        &mut scratch,
        warnings,
        specials,
        only,
    );
    for w in scratch {
        if !warnings.contains(&w) {
            warnings.push(w);
        }
    }
    r
}

#[allow(clippy::too_many_arguments)]
fn detect_inner(
    p: &mut dyn Problem,
    xk: &[f64],
    v: &[f64],
    h: f64,
    points: &[Point],
    opts: &Options,
    cancel: &AtomicBool,
    scratch: &mut Vec<String>,
    warnings: &mut Vec<String>,
    specials: &mut Vec<SpecialPoint>,
    only: u64,
) -> Result<u8, StopReason> {
    let k = match points.len().checked_sub(2) {
        Some(k) => k,
        None => return Ok(0),
    };
    let (pk, pk1) = (&points[k], &points[k + 1]);
    let reach = distance(xk, pk1.u.iter().copied().chain([pk1.alpha]));
    let st = Step {
        xk,
        v,
        h,
        reach,
        from: pk,
    };
    // What the result tells.
    let mut flags = 0_u8;
    let mut found: Vec<(f64, SpecialPoint)> = Vec::new();
    let n_tests = 3 + pk.codim2.len().min(pk1.codim2.len());
    for t in 0..n_tests {
        if t < 64 && only & (1 << t) == 0 {
            continue;
        }
        let (a, b) = (
            value_at(&pk.tests, &pk.codim2, t),
            value_at(&pk1.tests, &pk1.codim2, t),
        );
        // A long product that underflowed or overflowed is compared by its own sign and size
        // instead.
        let stored = (a, b);
        let ends = underflowed_ends(&*p, t, stored, (pk, pk1));
        // Any other test whose value overflowed has no sign change to locate. NaN is the
        // quiet "not defined here", so an infinite value gets a warning instead.
        if ends.is_none() && (a.is_infinite() || b.is_infinite()) {
            flags |= OTHER_FAILURE;
            let name = slot_name(&*p, t);
            warnings.push(format!(
                "{name} is not finite between points {k} and {}; the test was skipped there",
                k + 1
            ));
            continue;
        }
        let (a, b, how) = match ends {
            Some((a, b, k0)) => (a, b, Score::Product(k0)),
            None => (a, b, Score::Stored),
        };
        // Pairs of eigenvalues that sum to zero at both ends of the step, up to rounding,
        // sum to zero for every parameter value. Their factors make psi_H noise or zero, so
        // it is taken without them. The stored value is at most `SITTING_PAIR` then.
        let small = |x: f64| x.abs() <= tests_fn::SITTING_PAIR;
        let sitting = if t == H && p.sitting_sums() && small(a) && small(b) {
            tests_fn::sitting_pairs(&pk.eigenvalues, &pk1.eigenvalues)
        } else {
            Vec::new()
        };
        let sitting = sitting.as_slice();
        let (a, b, how) = if sitting.is_empty() {
            (a, b, how)
        } else {
            let (sa, la) = tests_fn::psi_h_without(&pk.eigenvalues, sitting);
            let end = tests_fn::psi_h_without(&pk1.eigenvalues, sitting);
            (
                sa,
                tests_fn::over_reference(end, la),
                Score::Hopf(la, sitting),
            )
        };
        // The same for a factor of a long product that sits at zero at both ends: it leaves
        // the product exactly 0 or of the sign of rounding.
        let mut held = 0;
        if t >= 3 && !a.is_nan() && !b.is_nan() {
            held = p.sitting_factors(t - 3, &pk.eigenvalues);
            if held > 0 {
                held = held.min(p.sitting_factors(t - 3, &pk1.eigenvalues));
            }
        }
        let (a, b, how) = if held == 0 {
            (a, b, how)
        } else {
            let (sa, la) = p.codim2_without(t - 3, &pk.eigenvalues, held);
            let end = p.codim2_without(t - 3, &pk1.eigenvalues, held);
            (
                sa,
                tests_fn::over_reference(end, la),
                Score::Without(la, held),
            )
        };
        let without = Without {
            pairs: sitting,
            factors: held,
        };
        // A Jacobian that is singular to working precision gives psi_BP as an exact 0. Where
        // that is so at both ends of the step after a BP, the BP was taken at the first such
        // point, which can lie far before the branch point.
        let bp_label = p.bp_label().unwrap_or("BP");
        if t == BP
            && a == 0.0
            && b == 0.0
            && specials.iter().any(|s| s.index == k && s.label == bp_label)
        {
            warnings.push(format!(
                "the position of the {bp_label} near point {k} is uncertain: the Jacobian stays \
                 singular to rounding beyond it; run the branch from the other side to see where \
                 that stretch ends"
            ));
        }
        // Where the Jacobian stays singular the sign of psi_BP is that of rounding.
        if t == BP
            && (opposite(a, b) || a == 0.0 || b == 0.0)
            && p.may_stay_singular()
            && det_is_noise(p, [pk, pk1])?
            && !p
                .branch_point_on([pk, pk1], opts, cancel)
                .map_err(classify)?
        {
            flags |= OTHER_FAILURE;
            scratch.push(
                "the Jacobian stays singular to rounding on part of the branch, so no BP point \
                 is reported there; look for an equation that does not depend on one of the \
                 variables to first order"
                    .into(),
            );
            continue;
        }
        // The first point is the start of the run, so a zero there was not reported before.
        // Later, a zero at point k was reported by the step that reached it. A test that is
        // also zero at the second point, or undefined there, is not a crossing of zero: the
        // coefficient of a model that has none is zero on the whole curve.
        // A problem can refuse a codim-2 bracket by its values (`Problem::crossing_ok`), which
        // keeps rounding noise around zero from becoming a label. The hook sees the codim-2
        // index and is not asked about the LP, BP and H slots.
        let bracket = opposite(a, b) || ((a == 0.0) != (b == 0.0) && !(a.is_nan() || b.is_nan()));
        // `Problem::noise_bracket` does the same from the eigenvalues at both ends.
        if t >= 3
            && bracket
            && (!p.crossing_ok(t - 3, stored.0, stored.1)
                || p.noise_bracket(t - 3, &pk.eigenvalues, &pk1.eigenvalues))
        {
            continue;
        }
        // A run that starts on a Hopf point leaves psi_H at the rounding level of the crossing
        // pair there. Without the sitting pairs that value is not noise all along the step, so
        // it is the point, on either side of zero. With the sitting pairs in it such a value
        // was exactly 0 or was noise, so only steps with sitting pairs come here.
        if k == 0
            && t == H
            && !sitting.is_empty()
            && a != 0.0
            && b != 0.0
            && a.abs() <= ROUND_END * b.abs()
            && let Zero::Named(l) = label_at(p, t, pk, &[pk1], without, k, warnings)?
        {
            found.push((0.0, special(l, 0, pk.clone())));
            continue;
        }
        if k == 0
            && a == 0.0
            && !b.is_nan()
            && b != 0.0
            && let Zero::Named(l) = label_at(p, t, pk, &[pk1], without, k, warnings)?
        {
            found.push((0.0, special(l, 0, pk.clone())));
        }
        // NaN on either side skips the test.
        if a.is_nan() || b.is_nan() || a == 0.0 {
            continue;
        }
        if b == 0.0 {
            if let Zero::Named(l) = label_at(p, t, pk1, &[pk], without, k + 1, warnings)? {
                found.push((1.0, special(l, k + 1, pk1.clone())));
            }
        } else if opposite(a, b) {
            // The value one point before the step, NaN where there is none.
            let before = || {
                k.checked_sub(1).map_or(f64::NAN, |j| {
                    value_at(&points[j].tests, &points[j].codim2, t)
                })
            };
            // The stored psi_H can be flat near its zero when another factor is tiny, so
            // the search on H uses the plain product scaled by its modulus at point k.
            let (ends, how) = if t == H && sitting.is_empty() {
                let l = tests_fn::psi_h_log(&pk.eigenvalues);
                let fb = tests_fn::psi_h_relative(&pk1.eigenvalues, l);
                ((a.signum(), fb), Score::Hopf(l, &[]))
            } else {
                ((a, b), how)
            };
            let mut left = None;
            let mut pole = false;
            let located = locate_one(
                p, &st, t, ends, how, opts, cancel, scratch, &mut left, &mut pole,
            )?;
            // `pole` is set for BP and H only.
            if pole {
                flags |= 1 << t;
            }
            // The bisection may have gone to another zero of the step than the one that the
            // earlier trials closed in on. A Hopf point that the defining system reaches
            // from the trial it left is one more point of this step. It is not sought where
            // the search found an H and one pair of eigenvalues crossed the axis, or two zero
            // eigenvalues.
            let unstable = |pt: &Point| pt.eigenvalues.iter().filter(|e| e.0 > 0.0).count();
            // What the located point is; both places below ask.
            let name = match &located {
                Some((_, pt, _)) => label_at(p, t, pt, &[pk, pk1], without, k + 1, warnings)?,
                None => Zero::Nameless,
            };
            if t == H
                && let Some(from) = left
                && match name {
                    Zero::TwoZeros => false,
                    Zero::Named("H") => unstable(pk).abs_diff(unstable(pk1)) != 2,
                    _ => true,
                }
                && let Some(x) = p
                    .hopf_from(&from, sitting, opts, cancel)
                    .map_err(classify)?
                && let Some(s) =
                    place_on(&st, &x, located.as_ref().map(|(_, pt, _)| pt), opts.tol_x)
            {
                found.push((s, special("H", k + 1, from)));
            }
            match located {
                Some((s, pt, unfinished)) => match name {
                    Zero::Named(l) => {
                        // A codim-2 point is polished unless that changes what it is.
                        let polished = if t >= 3 {
                            refine_zero(p, &st, t, how, &pt, opts, cancel, scratch)?
                                .filter(|r| label(&*p, t, &r.eigenvalues, without) == Some(l))
                        } else {
                            None
                        };
                        let (pt, refined) = match polished {
                            Some(r) => (r, true),
                            None => (pt, false),
                        };
                        if unfinished && !refined {
                            warnings.push(format!(
                                "the search for {l} between points {k} and {} did not converge",
                                k + 1
                            ));
                        }
                        let mut sp = special(l, k + 1, pt);
                        sp.extras.refined = refined;
                        found.push((s, sp));
                    }
                    // A codim-2 zero that its problem drops is no bifurcation, and the
                    // search did not fail.
                    Zero::Nameless if t >= 3 => {}
                    Zero::Nameless => {
                        flags |= OTHER_FAILURE;
                        warn(warnings, &*p, t, &pt.eigenvalues, k, without);
                    }
                    // The warning is given.
                    Zero::TwoZeros => flags |= OTHER_FAILURE,
                },
                // A step that lands on a zero, or starts on one, leaves a value at rounding
                // level there, and no trial can pass the pole guard against it. That end of
                // the step is the point. The values beside it show that it is small, and not
                // only small beside a pole.
                None if t >= 3 && matches!(how, Score::Stored) && at_rounding(b, a, before()) => {
                    if let Some(l) = label(&*p, t, &pk1.eigenvalues, without) {
                        found.push((1.0, special(l, k + 1, pk1.clone())));
                    }
                }
                None if t >= 3
                    && matches!(how, Score::Stored)
                    && before().is_finite()
                    && at_rounding(a, b, before()) =>
                {
                    if let Some(l) = label(&*p, t, &pk.eigenvalues, without)
                        && !specials.iter().any(|s| s.index == k && s.label == l)
                    {
                        found.push((0.0, special(l, k, pk.clone())));
                    }
                }
                // A codim-2 value at the start of at most `POLE_TOL` times the value at the
                // second point is a zero at the start by the same measure the pole guard
                // uses. The failed search is no warning then, and the start point gets the
                // label, as it does for an exact zero. Rounding decides which side of zero
                // such a value falls on, and only a sign change reaches this arm.
                None if k == 0 && only == u64::MAX && t >= 3 && a.abs() <= POLE_TOL * b.abs() => {
                    if let Some(l) = label(&*p, t, &pk.eigenvalues, without) {
                        found.push((0.0, special(l, 0, pk.clone())));
                    }
                }
                // No point was located, so the end of the step is the nearest guide to
                // which kind of zero (H or NSA) was being looked for.
                None => {
                    if !pole {
                        flags |= OTHER_FAILURE;
                    }
                    warn(warnings, &*p, t, &pk1.eigenvalues, k, without);
                }
            }
        }
    }
    found.sort_by(|x, y| x.0.total_cmp(&y.0));
    specials.extend(found.into_iter().map(|(_, sp)| sp));
    Ok(flags)
}

/// Two points of a step within this of each other, relative to `1 + |x|`, are one zero.
const SAME_ZERO: f64 = 1e-6;

/// Where on the step `x` lies, from 0 at its start to 1 at its end; `None` outside the step
/// (`on_step`) and for the point `other`.
fn place_on(st: &Step, x: &[f64], other: Option<&Point>, tol_x: f64) -> Option<f64> {
    let along: f64 = x
        .iter()
        .zip(st.xk.iter().zip(st.v))
        .map(|(x, (x0, v))| (x - x0) * v)
        .sum();
    let s = along / st.h;
    let same = other.is_some_and(|pt| {
        let near = SAME_ZERO * (1.0 + x.iter().fold(0.0_f64, |m, x| m.max(x.abs())));
        x.iter()
            .zip(unknown(pt))
            .all(|(a, b)| (a - b).abs() <= near)
    });
    (!same && (0.0..=1.0).contains(&s) && on_step(x, st.xk, st.v, st.reach, tol_x)).then_some(s)
}

/// Name of test slot `t` in a warning: `LP`, `BP`, `H`, or the problem's own codim-2 name.
/// It does not look at eigenvalues, so it is safe at a point whose values overflowed.
fn slot_name(p: &dyn Problem, t: usize) -> &'static str {
    match t {
        LP => "LP",
        BP => p.bp_label().unwrap_or("BP"),
        H => "H",
        _ => p.codim2_labels().get(t - 3).copied().unwrap_or("codim-2"),
    }
}

fn test_name(p: &dyn Problem, t: usize, eigs: &[(f64, f64)], left: Without) -> &'static str {
    if t >= 3 {
        slot_name(p, t)
    } else {
        label(p, t, eigs, left).unwrap_or_else(|| slot_name(p, t))
    }
}

fn warn(
    warnings: &mut Vec<String>,
    p: &dyn Problem,
    t: usize,
    eigs: &[(f64, f64)],
    k: usize,
    left: Without,
) {
    let name = test_name(p, t, eigs, left);
    warnings.push(format!(
        "could not locate {name} between points {k} and {}",
        k + 1
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Two unknowns, one equation x0 = 0, or an equation that never evaluates.
    struct Dummy {
        broken: bool,
    }
    impl Problem for Dummy {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            if self.broken {
                return Err(EngineError::NotFinite("residual".into()));
            }
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
    }

    fn pt(alpha: f64, tests: [f64; 3]) -> Point {
        Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests,
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    fn run(broken: bool, pts: &[Point]) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut Dummy { broken },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            pts,
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn exact_zero_at_the_end_is_reported_once() {
        let n = f64::NAN;
        let pts = [
            pt(0.0, [n, 1.0, n]),
            pt(0.1, [n, 0.0, n]),
            pt(0.2, [n, -1.0, n]),
        ];
        let (w, sp) = run(false, &pts[..2]);
        assert!(w.is_empty());
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("BP", 1));
        assert_eq!(sp[0].point.alpha, pts[1].alpha);
        assert_eq!(sp[0].point.tests[1], 0.0);
        // The next step, with the whole run so far, starts from zero and reports nothing.
        let (_, sp) = run(false, &pts);
        assert!(sp.is_empty());
        // Where a run starts on that zero, the start point is labeled instead.
        let (_, sp) = run(false, &pts[1..]);
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("BP", 0));
    }

    #[test]
    fn nan_on_either_side_skips_the_test() {
        let n = f64::NAN;
        let (w, sp) = run(false, &[pt(0.0, [1.0, n, n]), pt(0.1, [-1.0, 1.0, n])]);
        assert!(w.is_empty());
        // Only LP is defined on both sides, and its zero is found at s = 0.5.
        assert_eq!(sp.len(), 1);
        assert_eq!(sp[0].label, "LP");
        let (_, sp) = run(false, &[pt(0.0, [n, n, n]), pt(0.1, [n, n, n])]);
        assert!(sp.is_empty());
    }

    #[test]
    fn failed_corrector_gives_a_warning_and_no_special() {
        let n = f64::NAN;
        let (w, sp) = run(true, &[pt(0.0, [1.0, n, n]), pt(0.1, [-1.0, n, n])]);
        assert!(sp.is_empty());
        assert_eq!(
            w,
            vec!["could not locate LP between points 0 and 1".to_string()]
        );
    }
}

#[cfg(test)]
mod codim2_tests {
    use super::*;

    /// Two unknowns, the equation x0 = 0, and one codim-2 test named "ZZ": `x1 - 0.05`, or
    /// `1 / (x1 - 0.05)` with `pole`. With `drop` the label hook rejects every zero. With
    /// `nan_from = Some(n)` the test is NaN from its n-th evaluation on (counting from 1).
    /// With `at_start` the test is `x1 + 3e-14`, which stays above zero on the step and so
    /// models a test that is zero at the start up to rounding. The `crossing_ok` hook
    /// accepts a bracket whose larger end value is at least `floor`, and records its calls
    /// in `seen`.
    struct Curve {
        pole: bool,
        /// With `pole`, the test is `sign(d) / sqrt(|d|)` instead of `1 / d`.
        weak: bool,
        /// A zero with a decaying numerator: `d / (d^2 + 1e-6)`, whose end values look like a
        /// pole's.
        lorentz: bool,
        /// Multiplies the test and the noise.
        scale: f64,
        /// Amplitude of a deterministic noise of `x1`, relative to `scale`.
        noise: f64,
        drop: bool,
        at_start: bool,
        nan_from: Option<usize>,
        calls: usize,
        floor: f64,
        seen: std::cell::RefCell<Vec<(usize, f64, f64)>>,
    }
    impl Default for Curve {
        fn default() -> Self {
            Curve {
                pole: false,
                weak: false,
                lorentz: false,
                scale: 1.0,
                noise: 0.0,
                drop: false,
                at_start: false,
                nan_from: None,
                calls: 0,
                floor: 0.0,
                seen: Default::default(),
            }
        }
    }
    fn zero() -> Curve {
        Curve::default()
    }
    impl Problem for Curve {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn ep_tests(&self) -> bool {
            false
        }
        fn codim2_labels(&self) -> &'static [&'static str] {
            &["ZZ"]
        }
        fn codim2_tests(
            &mut self,
            x: &[f64],
            _tangent: &[f64],
            _eigs: &[(f64, f64)],
        ) -> Result<Vec<f64>, EngineError> {
            self.calls += 1;
            if self.nan_from.is_some_and(|n| self.calls >= n) {
                return Ok(vec![f64::NAN]);
            }
            let d = if self.at_start {
                x[1] + 3e-14
            } else {
                x[1] - 0.05
            };
            let v = match (self.pole, self.weak, self.lorentz) {
                (true, true, _) => d.signum() / d.abs().sqrt(),
                (true, false, _) => 1.0 / d,
                (false, _, true) => d / (d * d + 1e-6),
                _ => d,
            };
            // Noise that is a fixed function of the position, as rounding is.
            let n = self.noise * (x[1] * 1.234_567e13).sin();
            Ok(vec![self.scale * (v + n)])
        }
        fn codim2_label(&self, i: usize, _eigs: &[(f64, f64)]) -> Option<&'static str> {
            if self.drop {
                None
            } else {
                self.codim2_labels().get(i).copied()
            }
        }
        fn crossing_ok(&self, i: usize, a: f64, b: f64) -> bool {
            self.seen.borrow_mut().push((i, a, b));
            a.abs().max(b.abs()) >= self.floor
        }
    }

    fn pt(alpha: f64) -> Point {
        pt_with(alpha, alpha - 0.05)
    }

    fn one_step(p: &mut Curve, a: Point, b: Point) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            p,
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[a, b],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_crossing_below_the_floor_gets_no_label_and_no_warning() {
        let mut p = Curve {
            floor: 0.06,
            ..Curve::default()
        };
        let (w, sp) = one_step(&mut p, pt(0.0), pt(0.1));
        assert!(w.is_empty(), "{w:?}");
        assert!(
            sp.is_empty(),
            "{:?}",
            sp.iter().map(|s| &s.label).collect::<Vec<_>>()
        );
        assert_eq!(p.seen.borrow().len(), 1);
    }

    #[test]
    fn a_crossing_at_the_floor_is_located_as_before() {
        let mut p = Curve {
            floor: 0.05,
            ..Curve::default()
        };
        let (w, sp) = one_step(&mut p, pt(0.0), pt(0.1));
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!(sp[0].label, "ZZ");
        assert!((sp[0].point.alpha - 0.05).abs() < 1e-10);
    }

    #[test]
    fn the_hook_gets_the_codim2_index_and_both_end_values() {
        let mut p = zero();
        one_step(&mut p, pt(0.0), pt(0.1));
        let seen = p.seen.borrow();
        assert_eq!(seen.len(), 1);
        let (i, a, b) = seen[0];
        assert_eq!(i, 0);
        assert!(
            (a + 0.05).abs() < 1e-15 && (b - 0.05).abs() < 1e-15,
            "{a} {b}"
        );
    }

    #[test]
    fn an_end_at_exactly_zero_goes_through_the_hook_too() {
        // The values are the same at both starts, so only the floor decides.
        for (floor, count) in [(10.0, 0), (0.0, 1)] {
            let mut p = Curve {
                floor,
                ..Curve::default()
            };
            let (w, sp) = one_step(&mut p, pt_with(0.0, 0.2), pt_with(0.1, 0.0));
            assert!(w.is_empty(), "{w:?}");
            assert_eq!(sp.len(), count, "floor {floor}");
            assert_eq!(p.seen.borrow().len(), 1);
        }
    }

    #[test]
    fn the_hook_is_not_called_without_a_sign_change() {
        let mut p = zero();
        let (w, sp) = one_step(&mut p, pt_with(0.0, 0.1), pt_with(0.1, 0.3));
        assert!(w.is_empty() && sp.is_empty());
        assert!(p.seen.borrow().is_empty());
    }

    fn pt_with(alpha: f64, value: f64) -> Point {
        Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN; 3],
            codim2: vec![value],
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    #[test]
    fn a_codim2_zero_is_located_and_labeled() {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut zero(),
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt(0.0), pt(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("ZZ", 1));
        assert!((sp[0].point.alpha - 0.05).abs() < 1e-10);
        assert!((sp[0].point.codim2[0]).abs() < 1e-10);
        assert!(sp[0].extras.refined);
    }

    /// Runs one step with end values that mislead the search, so one trial stops at about
    /// alpha = 0.0545 and the true zero is at 0.05.
    fn run_capped(p: Curve) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        let opts = Options {
            max_locate: 1,
            ..Options::default()
        };
        detect_step(
            &mut { p },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt_with(0.0, -1.2), pt_with(0.1, 1.0)],
            &opts,
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn newton_polishes_a_zero_the_search_stopped_short_of() {
        let (w, sp) = run_capped(zero());
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert!(sp[0].extras.refined);
        assert!(
            (sp[0].point.alpha - 0.05).abs() < 1e-10,
            "{}",
            sp[0].point.alpha
        );
        assert!(sp[0].point.codim2[0].abs() < 1e-10);
        // The refined point stays inside the step it was found on.
        assert!(sp[0].point.h > 0.0 && sp[0].point.h < 0.1);
    }

    #[test]
    fn an_undefined_test_next_to_the_point_leaves_the_search_result() {
        // The second evaluation is the difference quotient of the refinement.
        let nan = Curve {
            nan_from: Some(2),
            ..zero()
        };
        let (w, sp) = run_capped(nan);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert!(!sp[0].extras.refined);
        assert!((sp[0].point.alpha - 0.05).abs() > 1e-4);
    }

    fn run(mut p: Curve, a: Point, b: Point) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut p,
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[a, b],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_sign_change_through_a_pole_is_not_a_zero() {
        let pole = Curve {
            pole: true,
            ..zero()
        };
        let (w, sp) = run(pole, pt_with(0.0, -20.0), pt_with(0.1, 20.0));
        assert!(sp.is_empty());
        assert_eq!(
            w,
            vec!["could not locate ZZ between points 0 and 1".to_string()]
        );
    }

    #[test]
    fn a_pole_is_dropped_at_any_scale_and_under_noise() {
        // The guard compares values on the step with each other, so a pole at the scale of
        // 1e-6 or 1e6, with or without noise on the test, still ends at a large value. A
        // weak pole (exponent 1/2) has smaller end values and is dropped as well.
        for scale in [1e-6, 1.0, 1e6] {
            for noise in [0.0, 1e-6] {
                for weak in [false, true] {
                    let end = scale * if weak { 0.05f64.powf(-0.5) } else { 20.0 };
                    let p = Curve {
                        pole: true,
                        weak,
                        scale,
                        noise,
                        ..zero()
                    };
                    let (w, sp) = run(p, pt_with(0.0, -end), pt_with(0.1, end));
                    let case = format!("scale {scale}, noise {noise}, weak {weak}");
                    assert!(sp.is_empty(), "{case}: {sp:?}");
                    assert_eq!(
                        w,
                        vec!["could not locate ZZ between points 0 and 1".to_string()],
                        "{case}"
                    );
                }
            }
        }
    }

    #[test]
    fn a_zero_with_a_decaying_numerator_is_not_taken_for_a_pole() {
        // d / (d^2 + 1e-6) has end values that fall off like a pole's, 1 / d, but it crosses
        // zero at d = 0, between the extremes at d = +-1e-3. The step runs from x1 = -0.02 to
        // 0.08, so the zero is at s = 0.7 and the first regula falsi trial is far from it.
        let f = |x: f64| {
            let d = x - 0.05;
            d / (d * d + 1e-6)
        };
        let (a, b) = (-0.02, 0.08);
        let pts = [pt_with(a, f(a)), pt_with(b, f(b))];
        let (w, sp) = run_from(
            Curve {
                lorentz: true,
                ..zero()
            },
            &[0.0, a],
            &pts,
        );
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("ZZ", 1));
        assert!(
            (sp[0].point.alpha - 0.05).abs() < 1e-8,
            "{}",
            sp[0].point.alpha
        );
    }

    #[test]
    fn a_zero_is_found_under_noise_at_any_scale() {
        // Noise of 1e-10 of the scale on the test, a zero at the middle of the step.
        for scale in [1e-6, 1.0, 1e6] {
            let p = Curve {
                scale,
                noise: 1e-10,
                ..zero()
            };
            let (w, sp) = run(p, pt_with(0.0, -0.05 * scale), pt_with(0.1, 0.05 * scale));
            let case = format!("scale {scale}");
            assert!(w.is_empty(), "{case}: {w:?}");
            assert_eq!(sp.len(), 1, "{case}");
            assert!((sp[0].point.alpha - 0.05).abs() < 1e-7, "{case}");
        }
    }

    #[test]
    fn an_infinite_test_value_is_skipped_with_a_warning() {
        // An overflowed test has no sign change to locate. NaN stays the quiet case.
        for (a, b) in [
            (f64::INFINITY, -1.0),
            (-1.0, f64::NEG_INFINITY),
            (f64::INFINITY, f64::NEG_INFINITY),
        ] {
            let (w, sp) = run(zero(), pt_with(0.0, a), pt_with(0.1, b));
            assert!(sp.is_empty(), "{a} {b}: {sp:?}");
            assert_eq!(
                w,
                vec![
                    "ZZ is not finite between points 0 and 1; the test was skipped there"
                        .to_string()
                ],
                "{a} {b}"
            );
        }
    }

    #[test]
    fn an_infinite_test_value_is_named_by_slot_when_the_label_hook_rejects() {
        // `drop` makes `codim2_label` return None, as the NS slot does for a real pair that
        // is not complex. The warning still names the slot.
        let (w, sp) = run(
            Curve {
                drop: true,
                ..zero()
            },
            pt_with(0.0, f64::INFINITY),
            pt_with(0.1, -1.0),
        );
        assert!(sp.is_empty(), "{sp:?}");
        assert_eq!(
            w,
            vec!["ZZ is not finite between points 0 and 1; the test was skipped there".to_string()]
        );
    }

    fn run_from(mut p: Curve, xk: &[f64], points: &[Point]) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut p,
            xk,
            &[0.0, 1.0],
            0.1,
            points,
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_zero_at_the_first_point_is_labeled_at_point_zero_without_a_warning() {
        // Exactly zero at the start.
        let (w, sp) = run(zero(), pt_with(0.0, 0.0), pt_with(0.1, 0.1));
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("ZZ", 0));
        assert_eq!(sp[0].point.alpha, 0.0);
        // Zero up to rounding at the start, with a sign change to the second point that no
        // search can place: the same label, at the start point.
        let at_start = || Curve {
            at_start: true,
            ..zero()
        };
        let (w, sp) = run(at_start(), pt_with(0.0, -3e-14), pt_with(0.1, 0.1));
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("ZZ", 0));
        assert_eq!(sp[0].point.alpha, 0.0);
        // Rounding that leaves the start on the same side as the second point has no sign
        // change, so nothing is reported in that direction.
        let (w, sp) = run(at_start(), pt_with(0.0, 3e-14), pt_with(0.1, 0.1));
        assert!(w.is_empty() && sp.is_empty(), "{w:?}");
    }

    #[test]
    fn a_dropped_zero_at_the_first_point_gives_no_label() {
        let drop = || Curve {
            drop: true,
            ..zero()
        };
        let (w, sp) = run(drop(), pt_with(0.0, 0.0), pt_with(0.1, 0.1));
        assert!(w.is_empty() && sp.is_empty(), "{w:?}");
        let at_start = Curve {
            at_start: true,
            ..drop()
        };
        let (w, sp) = run(at_start, pt_with(0.0, -3e-14), pt_with(0.1, 0.1));
        assert!(w.is_empty() && sp.is_empty(), "{w:?}");
    }

    #[test]
    fn a_test_that_stays_zero_or_is_undefined_after_the_start_gives_no_start_label() {
        for next in [0.0, f64::NAN] {
            let (w, sp) = run(zero(), pt_with(0.0, 0.0), pt_with(0.1, next));
            assert!(w.is_empty() && sp.is_empty(), "{next}: {w:?}");
        }
    }

    #[test]
    fn a_zero_after_the_first_step_is_not_labeled_twice() {
        // Point 1 has the zero. The step 1 to 2 starts from it and adds nothing.
        let pts = [pt_with(-0.1, -0.1), pt_with(0.0, 0.0), pt_with(0.1, 0.1)];
        let (w, sp) = run_from(zero(), &[0.0, 0.0], &pts);
        assert!(w.is_empty() && sp.is_empty(), "{w:?}");
    }

    #[test]
    fn a_noise_level_value_after_the_first_step_still_warns() {
        let at_start = Curve {
            at_start: true,
            ..zero()
        };
        let pts = [
            pt_with(-0.1, f64::NAN),
            pt_with(0.0, -3e-14),
            pt_with(0.1, 0.1),
        ];
        let (w, sp) = run_from(at_start, &[0.0, 0.0], &pts);
        assert!(sp.is_empty());
        assert_eq!(
            w,
            vec!["could not locate ZZ between points 1 and 2".to_string()]
        );
    }

    #[test]
    fn a_zero_near_the_first_point_that_the_search_places_is_reported() {
        // The zero at alpha = 0.05 lies 1e-3 of a step after the start, which has the value
        // -1e-4 against 0.05 at the second point, inside the `POLE_TOL` ratio. The search
        // places it, so it is a label and not a skipped start.
        let pts = [pt(0.0499), pt(0.1499)];
        let (w, sp) = run_from(zero(), &[0.0, 0.0499], &pts);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!((sp[0].label.as_str(), sp[0].index), ("ZZ", 1));
        assert!((sp[0].point.alpha - 0.05).abs() < 1e-10);
    }

    #[test]
    fn a_dropped_codim2_zero_gives_no_special_and_no_warning() {
        let drop = Curve {
            drop: true,
            ..zero()
        };
        let (w, sp) = run(drop, pt(0.0), pt(0.1));
        assert!(w.is_empty() && sp.is_empty(), "{w:?}");
    }

    #[test]
    fn points_without_codim2_values_skip_those_tests() {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        let mut a = pt(0.0);
        a.codim2.clear();
        detect_step(
            &mut zero(),
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[a, pt(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        assert!(w.is_empty() && sp.is_empty());
    }
}

#[cfg(test)]
mod failure_tests {
    use super::*;

    struct Failing {
        fail_above: f64,
    }
    impl Problem for Failing {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            if x[1] > self.fail_above {
                return Err(EngineError::BadProblem("model error".into()));
            }
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
    }

    fn pt(tests: [f64; 3]) -> Point {
        Point {
            u: vec![0.0],
            alpha: 0.0,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests,
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    fn run(fail_above: f64) -> (Vec<String>, Vec<SpecialPoint>) {
        let n = f64::NAN;
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut Failing { fail_above },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt([1.0, n, n]), pt([-1.0, n, n])],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_model_error_at_a_trial_does_not_stop_the_run() {
        // Every trial hits the error: warning, no special, and an Ok result.
        let (w, sp) = run(-1.0);
        assert!(sp.is_empty());
        assert_eq!(
            w,
            vec!["could not locate LP between points 0 and 1".to_string()]
        );
    }

    #[test]
    fn the_best_trial_is_kept_when_a_later_one_fails() {
        // The first trial (s = 0.5, alpha = 0.05) works, the second (alpha = 0.075) fails.
        let (w, sp) = run(0.06);
        assert!(w.is_empty());
        assert_eq!(sp.len(), 1);
        assert!(!sp[0].extras.refined);
        assert!((sp[0].point.alpha - 0.05).abs() < 1e-12);
    }
}

#[cfg(test)]
mod two_zero_tests {
    use super::*;

    /// Two unknowns and the equation x0 = 0. The tangent solve (right-hand side e_2)
    /// returns (1, a - 0.07) with determinant a - 0.03, where a is the alpha of the last
    /// residual call, so psi_BP vanishes at alpha = 0.03 and psi_LP at alpha = 0.07. Other
    /// solves are the identity.
    struct TwoZeros {
        alpha: f64,
    }
    impl Problem for TwoZeros {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn bordered_solve(
            &mut self,
            _jac: &[f64],
            _border: &[f64],
            rhs: &[f64],
            sol: &mut [f64],
        ) -> Result<f64, EngineError> {
            if rhs == [0.0, 1.0] {
                sol.copy_from_slice(&[1.0, self.alpha - 0.07]);
                Ok(self.alpha - 0.03)
            } else {
                sol.copy_from_slice(rhs);
                Ok(1.0)
            }
        }
    }

    fn pt(alpha: f64) -> Point {
        Point {
            u: vec![0.0],
            alpha,
            tangent: vec![1.0, 0.0],
            eigenvalues: Vec::new(),
            tests: [alpha - 0.07, alpha - 0.03, f64::NAN],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    #[test]
    fn two_tests_on_one_step_are_both_located_in_order() {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut TwoZeros { alpha: 0.0 },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt(0.0), pt(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        assert!(w.is_empty(), "{w:?}");
        let names: Vec<&str> = sp.iter().map(|s| s.label.as_str()).collect();
        assert_eq!(names, ["BP", "LP"]);
        assert!(sp.iter().all(|s| s.index == 1 && !s.extras.refined));
        // Tests are ordered LP, BP, H in the loop; the specials are ordered by s.
        assert!(
            (sp[0].point.alpha - 0.03).abs() < 1e-10,
            "{}",
            sp[0].point.alpha
        );
        assert!(
            (sp[1].point.alpha - 0.07).abs() < 1e-10,
            "{}",
            sp[1].point.alpha
        );
        assert!(sp[0].point.h < sp[1].point.h);
    }
}

#[cfg(test)]
mod curved_tests {
    use super::*;

    /// Like the two-zero problem, with det = exp(40 (alpha - 0.01)) - 1, so psi_BP is
    /// convex in alpha with its zero at 0.01. Plain regula falsi crawls on it.
    struct Curved {
        alpha: f64,
    }
    impl Problem for Curved {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn bordered_solve(
            &mut self,
            _jac: &[f64],
            _border: &[f64],
            rhs: &[f64],
            sol: &mut [f64],
        ) -> Result<f64, EngineError> {
            sol.copy_from_slice(rhs);
            Ok(psi(self.alpha))
        }
    }

    fn psi(alpha: f64) -> f64 {
        (40.0 * (alpha - 0.01)).exp() - 1.0
    }

    fn pt(alpha: f64) -> Point {
        Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN, psi(alpha), f64::NAN],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    fn run(max_locate: usize) -> (Vec<String>, Vec<SpecialPoint>) {
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        let opts = Options {
            max_locate,
            ..Options::default()
        };
        detect_step(
            &mut Curved { alpha: 0.0 },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt(0.0), pt(0.1)],
            &opts,
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn max_locate_caps_the_trials_and_keeps_the_best() {
        let (w, sp) = run(2);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert!(
            sp[0].point.tests[1].abs() > 1e-3,
            "{}",
            sp[0].point.tests[1]
        );
        // No trials at all is a failed search.
        let (w, sp) = run(0);
        assert!(sp.is_empty());
        assert_eq!(
            w,
            vec!["could not locate BP between points 0 and 1".to_string()]
        );
    }

    #[test]
    fn illinois_halving_converges_on_a_convex_test() {
        // Plain regula falsi keeps one end fixed on a convex function and gains only a
        // fixed factor per trial; with halving 12 trials reach 1e-10.
        let (w, sp) = run(12);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert!(
            (sp[0].point.alpha - 0.01).abs() < 1e-10,
            "{}",
            sp[0].point.alpha
        );
    }
}

#[cfg(test)]
mod tiny_value_tests {
    use super::*;

    /// Like the curved problem below, with a determinant of size 1e-200: the product of two
    /// such values underflows to a signed zero.
    struct Tiny {
        alpha: f64,
    }
    impl Problem for Tiny {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn bordered_solve(
            &mut self,
            _jac: &[f64],
            _border: &[f64],
            rhs: &[f64],
            sol: &mut [f64],
        ) -> Result<f64, EngineError> {
            sol.copy_from_slice(rhs);
            Ok(tiny_psi(self.alpha))
        }
    }

    fn tiny_psi(alpha: f64) -> f64 {
        1e-200 * ((40.0 * (alpha - 0.01)).exp() - 1.0)
    }

    #[test]
    fn a_sign_change_of_tiny_values_is_located() {
        // Every product of two of these values is a signed zero.
        let pt = |alpha: f64| Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN, tiny_psi(alpha), f64::NAN],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut Tiny { alpha: 0.0 },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt(0.0), pt(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        assert_eq!(sp[0].label, "BP");
        assert!(
            (sp[0].point.alpha - 0.01).abs() < 1e-10,
            "{}",
            sp[0].point.alpha
        );
    }
}

#[cfg(test)]
mod skewed_tests {
    use super::*;

    /// psi_BP is -1 below alpha = `ZERO` and 1e-10 above it, so regula falsi starts at the
    /// flat side and creeps. The equation cannot be evaluated below `fail_below`.
    struct Skewed {
        alpha: f64,
        fail_below: f64,
    }
    const ZERO: f64 = 0.0217;
    impl Problem for Skewed {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            if x[1] < self.fail_below {
                return Err(EngineError::BadProblem("model error".into()));
            }
            self.alpha = x[1];
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn bordered_solve(
            &mut self,
            _jac: &[f64],
            _border: &[f64],
            rhs: &[f64],
            sol: &mut [f64],
        ) -> Result<f64, EngineError> {
            sol.copy_from_slice(rhs);
            Ok(skewed(self.alpha))
        }
    }

    fn skewed(alpha: f64) -> f64 {
        if alpha < ZERO { -1.0 } else { 1e-10 }
    }

    fn run(fail_below: f64) -> (Vec<String>, Vec<SpecialPoint>) {
        let pt = |alpha: f64| Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN, skewed(alpha), f64::NAN],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        // The second point is far enough up that the first trials all lie above fail_below.
        detect_step(
            &mut Skewed {
                alpha: 0.0,
                fail_below,
            },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[pt(0.0), pt(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_search_that_creeps_is_finished_by_bisection() {
        let (w, sp) = run(-1.0);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(sp.len(), 1);
        let a = sp[0].point.alpha;
        assert!((a - ZERO).abs() < 1e-8, "{a}");
    }

    #[test]
    fn a_search_that_ends_on_a_wide_bracket_says_so() {
        // Every trial of regula falsi stays above 0.04; the first bisection step goes below
        // and fails, so the point stays far from the zero.
        let (w, sp) = run(0.04);
        assert_eq!(sp.len(), 1);
        assert!(sp[0].point.alpha > 0.04);
        assert_eq!(
            w,
            vec!["the search for BP between points 0 and 1 did not converge".to_string()]
        );
    }
}

#[cfg(test)]
mod rounding_end_tests {
    use super::*;

    /// Two unknowns, the equation x0 = 0, and one codim-2 test `x1 - at + off`, where `off`
    /// is the rounding error of the trials, of the other sign than the stored value.
    struct Line {
        at: f64,
        off: f64,
        /// What `noise_bracket` answers.
        noisy: bool,
    }
    impl Problem for Line {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn ep_tests(&self) -> bool {
            false
        }
        fn codim2_labels(&self) -> &'static [&'static str] {
            &["ZZ"]
        }
        fn codim2_tests(
            &mut self,
            x: &[f64],
            _tangent: &[f64],
            _eigs: &[(f64, f64)],
        ) -> Result<Vec<f64>, EngineError> {
            // Rounding keeps the value next to `at` off zero.
            Ok(vec![(x[1] - self.at) + self.off])
        }
        fn noise_bracket(&self, _i: usize, _a: &[(f64, f64)], _b: &[(f64, f64)]) -> bool {
            self.noisy
        }
        fn codim2_label(&self, _i: usize, _eigs: &[(f64, f64)]) -> Option<&'static str> {
            Some("ZZ")
        }
    }

    fn pt(alpha: f64, value: f64) -> Point {
        Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN; 3],
            codim2: vec![value],
            h: 0.05,
            newton_iters: 1,
            mesh: Vec::new(),
        }
    }

    /// Looks at the step from the second last of `points` to the last.
    fn step(
        (at, off): (f64, f64),
        points: &[Point],
        specials: &mut Vec<SpecialPoint>,
    ) -> Vec<String> {
        let mut w = Vec::new();
        let xk = [0.0, points[points.len() - 2].alpha];
        detect_step(
            &mut Line {
                at,
                off,
                noisy: false,
            },
            &xk,
            &[0.0, 1.0],
            0.05,
            points,
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            specials,
        )
        .unwrap();
        w
    }

    /// Trials that stay below zero at 0, and trials that stay above it.
    const B_END: (f64, f64) = (0.0, -3e-17);
    const A_END: (f64, f64) = (0.0, 3e-17);

    fn found(sp: &[SpecialPoint]) -> Vec<(usize, f64)> {
        sp.iter().map(|s| (s.index, s.point.alpha)).collect()
    }

    #[test]
    fn an_end_value_of_rounding_size_is_the_point() {
        // The step lands on the zero from below and rounds to the other side of it.
        let pts = [pt(-0.1, -0.1), pt(-0.05, -0.05), pt(0.0, 7.5e-18)];
        let mut sp = Vec::new();
        let w = step(B_END, &pts, &mut sp);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(found(&sp), [(2, 0.0)]);
        // The step that leaves it starts on the other sign and finds nothing more.
        let pts = [pts[1].clone(), pts[2].clone(), pt(0.05, 0.05)];
        let w = step(B_END, &pts, &mut sp);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(found(&sp), [(2, 0.0)]);
    }

    #[test]
    fn a_start_of_a_step_of_rounding_size_is_the_point() {
        // The point before kept the sign of the one before it, so the next step has the
        // sign change and the zero is its first point.
        let pts = [pt(-0.05, -0.05), pt(0.0, -1.5e-17), pt(0.05, 0.05)];
        let mut sp = Vec::new();
        let w = step(A_END, &pts, &mut sp);
        assert!(w.is_empty(), "{w:?}");
        assert_eq!(found(&sp), [(1, 0.0)]);
    }

    #[test]
    fn a_test_of_rounding_size_all_along_gives_no_point() {
        // Every value is noise, and one is far below the others.
        let pts = [pt(-0.05, -1e-18), pt(0.0, -2e-18), pt(0.05, 1e-35)];
        let mut sp = Vec::new();
        step(B_END, &pts, &mut sp);
        assert!(sp.is_empty(), "{:?}", found(&sp));
    }

    #[test]
    fn a_step_that_lands_next_to_a_pole_is_no_zero() {
        // The value after is huge, which makes the value before look small. The point
        // before that shows that it is not.
        let pts = [pt(-0.05, -0.9), pt(0.0, -1.0), pt(0.05, 1e11)];
        let mut sp = Vec::new();
        // The trials have no zero on the step, so the search fails.
        let w = step((0.1, 0.0), &pts, &mut sp);
        assert!(sp.is_empty(), "{:?}", found(&sp));
        assert_eq!(w, ["could not locate ZZ between points 1 and 2"]);
    }

    #[test]
    fn a_bracket_that_the_problem_calls_noise_is_dropped_without_a_warning() {
        let pts = [pt(-0.05, -0.05), pt(0.05, 0.05)];
        for (noisy, n) in [(false, 1), (true, 0)] {
            let (mut w, mut sp) = (Vec::new(), Vec::new());
            detect_step(
                &mut Line {
                    at: 0.0,
                    off: 0.0,
                    noisy,
                },
                &[0.0, -0.05],
                &[0.0, 1.0],
                0.1,
                &pts,
                &Options::default(),
                &AtomicBool::new(false),
                &mut w,
                &mut sp,
            )
            .unwrap();
            assert!(
                sp.len() == n && w.is_empty(),
                "{noisy}: {:?} {w:?}",
                found(&sp)
            );
        }
    }
}

#[cfg(test)]
mod off_step_tests {
    use super::*;

    /// Two unknowns and the equation x0 = 0, except near alpha = `window.0`, within
    /// `window.1`, where the corrector reaches x0 = 100: another part of the curve on the
    /// same hyperplanes. One codim-2 test "ZZ", with the value 1e-12 on the far part, which
    /// reads as a zero.
    struct Sheets {
        window: (f64, f64),
        pole: bool,
    }
    impl Problem for Sheets {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            let far = (x[1] - self.window.0).abs() < self.window.1;
            out[0] = x[0] - if far { 100.0 } else { 0.0 };
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn ep_tests(&self) -> bool {
            false
        }
        fn codim2_labels(&self) -> &'static [&'static str] {
            &["ZZ"]
        }
        fn codim2_tests(
            &mut self,
            x: &[f64],
            _tangent: &[f64],
            _eigs: &[(f64, f64)],
        ) -> Result<Vec<f64>, EngineError> {
            Ok(vec![if x[0] > 50.0 {
                1e-12
            } else if self.pole {
                1.0 / (x[1] - 0.05)
            } else {
                (x[1] - 0.07).powi(3)
            }])
        }
    }

    /// The step of length 0.1 in alpha from alpha = 0.
    fn run(mut p: Sheets) -> (Vec<String>, Vec<SpecialPoint>) {
        let point = |alpha: f64, value: f64| Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN; 3],
            codim2: vec![value],
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let ends = if p.pole {
            (-20.0, 20.0)
        } else {
            (-3.43e-4, 2.7e-5)
        };
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut p,
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[point(0.0, ends.0), point(0.1, ends.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    #[test]
    fn a_trial_on_another_part_of_the_curve_is_no_zero() {
        let (w, sp) = run(Sheets {
            window: (0.05, 0.02),
            pole: true,
        });
        assert!(sp.is_empty(), "{:?}", sp[0].point.u);
        assert_eq!(w, ["could not locate ZZ between points 0 and 1"]);
    }

    #[test]
    fn the_zero_is_still_found_after_a_trial_that_left_the_step() {
        // The first trial, at alpha = 0.0927, reaches the far part.
        let (w, sp) = run(Sheets {
            window: (0.0927, 0.003),
            pole: false,
        });
        assert_eq!(sp.len(), 1, "{w:?}");
        assert_eq!(sp[0].point.u, [0.0]);
        assert!(
            (sp[0].point.alpha - 0.07).abs() < 1e-3,
            "{}",
            sp[0].point.alpha
        );
    }

    #[test]
    fn on_step_allows_the_reach_of_the_step_across_the_tangent() {
        let (xk, v) = ([1.0, 2.0], [0.0, 1.0]);
        assert!(on_step(&[1.0, 2.05], &xk, &v, 0.1, 1e-10));
        assert!(on_step(&[1.1, 2.05], &xk, &v, 0.1, 1e-10));
        assert!(!on_step(&[1.2, 2.05], &xk, &v, 0.1, 1e-10));
        assert!(!on_step(&[-4.0, 2.05], &xk, &v, 0.1, 1e-10));
        // The same in other units.
        let big = [1e6, 2.05e6];
        assert!(!on_step(&[1.2e6, 2.05e6], &[1e6, 2e6], &v, 1e5, 1e-10));
        assert!(on_step(&big, &[1e6, 2e6], &v, 1e5, 1e-10));
    }
}

#[cfg(test)]
mod pole_rule_tests {
    use super::*;

    /// Two unknowns, the equation x0 = 0, and psi_BP = `psi(alpha)`: the border solve returns
    /// it as its determinant.
    struct Shape {
        alpha: f64,
        psi: fn(f64) -> f64,
    }
    impl Problem for Shape {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            self.alpha = x[1];
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn bordered_solve(
            &mut self,
            _jac: &[f64],
            _border: &[f64],
            rhs: &[f64],
            sol: &mut [f64],
        ) -> Result<f64, EngineError> {
            sol.copy_from_slice(rhs);
            Ok((self.psi)(self.alpha))
        }
    }

    /// The step of length 0.1 in alpha from alpha = 0.
    fn run(psi: fn(f64) -> f64) -> (Vec<String>, Vec<SpecialPoint>) {
        let point = |alpha: f64| Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: Vec::new(),
            tests: [f64::NAN, psi(alpha), f64::NAN],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let (mut w, mut sp) = (Vec::new(), Vec::new());
        detect_step(
            &mut Shape { alpha: 0.0, psi },
            &[0.0, 0.0],
            &[0.0, 1.0],
            0.1,
            &[point(0.0), point(0.1)],
            &Options::default(),
            &AtomicBool::new(false),
            &mut w,
            &mut sp,
        )
        .unwrap();
        (w, sp)
    }

    /// A zero where the other factors of the determinant change by many powers of ten: the
    /// values beside it stay far above an end value, and fall as the search closes in.
    #[test]
    fn a_zero_beside_values_far_above_an_end_is_kept() {
        let shapes: [fn(f64) -> f64; 6] = [
            |a| (a - 0.05) * (1000.0 * a).exp(),
            |a| (a - 0.05) * (-1000.0 * a).exp(),
            |a| (a - 0.03) * (1000.0 * a).exp(),
            |a| (a - 0.03) * (-1000.0 * a).exp(),
            |a| (a - 0.07) * (1000.0 * a).exp(),
            |a| (a - 0.07) * (-1000.0 * a).exp(),
        ];
        for (i, psi) in shapes.into_iter().enumerate() {
            let (w, sp) = run(psi);
            assert_eq!(sp.len(), 1, "shape {i}: {w:?}");
            assert_eq!(sp[0].label, "BP", "shape {i}");
        }
    }

    /// A jump between two finite values, which rise a little towards it, keeps its point.
    #[test]
    fn a_jump_between_finite_values_is_kept() {
        let (w, sp) = run(|a| {
            if a < 0.05 {
                -(1.0 + 10.0 * a)
            } else {
                1.0 + 10.0 * (0.1 - a)
            }
        });
        assert_eq!(sp.len(), 1, "{w:?}");
    }

    #[test]
    fn a_pole_gives_no_point() {
        let shapes: [fn(f64) -> f64; 3] = [
            |a| 1.0 / (a - 0.05),
            |a| 1.0 / (0.0123 - a),
            |a| (1.0 + 30.0 * a) / (a - 0.0871),
        ];
        for (i, psi) in shapes.into_iter().enumerate() {
            let (w, sp) = run(psi);
            assert!(sp.is_empty(), "shape {i}: {}", sp[0].point.alpha);
            assert_eq!(
                w,
                ["could not locate BP between points 0 and 1"],
                "shape {i}"
            );
        }
    }
}
