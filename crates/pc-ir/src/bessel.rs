//! The modified Bessel function `I_k(x)` of integer order `k >= 0`, and `exp(-|x|) I_k(x)`.
//! The formulas are those of chapter 10 of the NIST Digital Library of Mathematical
//! Functions (DLMF), which each function names. There are three ways, by the size of `|x|`:
//! the power series, the expansion for large arguments, and the backward recurrence between
//! them. No step depends on the host, so the bits are the same everywhere.

#![deny(
    clippy::indexing_slicing,
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::arithmetic_side_effects
)]

/// The expansion for large arguments is used from here up, when also `|x| >= k^2`.
const LARGE_X: f64 = 40.0;
/// The recurrence starts where its growing solution has grown by this much.
const GROWTH: f64 = 1e22;
/// The backward recurrence is scaled by `2^-SHIFT` when it passes `2^SHIFT`.
const SHIFT: i32 = 500;
const BIG: f64 = f64::from_bits((1023 + 500) << 52);
const SMALL: f64 = f64::from_bits((1023 - 500) << 52);
/// `ln 2` in two parts: the first has 33 bits, so a small multiple of it is exact.
const LN2_HI: f64 = f64::from_bits(0x3fe6_2e42_fee0_0000);
const LN2_LO: f64 = 1.908_214_929_270_587_7e-10;
const SQRT_TWO_PI: f64 = 2.506_628_274_631_000_2;

/// `I_k(x)`, or `exp(-|x|) I_k(x)` when `scaled`. NaN gives NaN. A negative `x` follows
/// `I_k(-x) = (-1)^k I_k(x)` (DLMF 10.34.1).
pub(crate) fn modified(k: u32, x: f64, scaled: bool) -> f64 {
    if x.is_nan() {
        return x;
    }
    let ax = x.abs();
    let n = f64::from(k);
    let v = if ax == f64::INFINITY {
        if scaled { 0.0 } else { f64::INFINITY }
    } else if ax * ax <= 4.0 * (n + 1.0) {
        let s = series(k, ax);
        if scaled { s * libm::exp(-ax) } else { s }
    } else if ax >= LARGE_X && ax >= n * n {
        let s = large_argument(n, ax);
        if scaled { s } else { times_exp(s, ax, 0) }
    } else {
        let (s, down) = recurrence(k, ax);
        if scaled {
            libm::scalbn(s, down.saturating_neg())
        } else {
            times_exp(s, ax, down)
        }
    };
    if x < 0.0 && k & 1 == 1 { -v } else { v }
}

/// From this `x` up every `I_k(x)` with `k <= 10000`, the orders that are accepted, is above
/// the largest number: one term of the series DLMF 10.25.2, all of whose terms are positive,
/// is above `exp(5300)` at `x = 1e4`, and `I_k(x)` grows with `x`.
const OVERFLOW_X: f64 = 1e4;

/// `v * exp(x) * 2^-down` for `x >= 0`, without overflow before the end: `exp(x)` alone is
/// infinite from 709.79 on. `exp(x)` is taken as `2^m exp(x - m ln 2)`.
fn times_exp(v: f64, x: f64, down: i32) -> f64 {
    // The return also keeps a huge `x` out of `rest` below, which is lost to rounding there:
    // from about 1e19 it can be so far below 0 that `exp(rest)` is 0, and so was the result.
    if x >= OVERFLOW_X {
        return f64::INFINITY;
    }
    let m = libm::floor(x * std::f64::consts::LOG2_E);
    let rest = (x - m * LN2_HI) - m * LN2_LO;
    libm::scalbn(v * libm::exp(rest), (m as i32).saturating_sub(down))
}

/// The power series DLMF 10.25.2, for `x^2 <= 4 (k + 1)`, where each term is at most the one
/// before. All terms are positive.
fn series(k: u32, x: f64) -> f64 {
    let half = 0.5 * x;
    let q = half * half;
    let n = f64::from(k);
    let (mut term, mut sum) = (1.0, 1.0);
    for j in 1..=40u32 {
        let j = f64::from(j);
        term *= q / (j * (n + j));
        sum += term;
        if term <= sum * 1e-17 {
            break;
        }
    }
    // (x/2)^k / k!, which is below the smallest number long before a large k is reached.
    let mut lead = 1.0;
    for j in 1..=k {
        lead *= half / f64::from(j);
        if lead == 0.0 {
            break;
        }
    }
    lead * sum
}

/// `exp(-x) I_n(x)` by the expansion for large arguments, DLMF 10.40.1 with the coefficients
/// of 10.17.1, for `x >= 40` and `x >= n^2`. The first term after 1 is then at most 1/2.
fn large_argument(n: f64, x: f64) -> f64 {
    let mu = 4.0 * n * n;
    let (mut term, mut sum) = (1.0, 1.0);
    for k in 1..=40u32 {
        let k = f64::from(k);
        let odd = 2.0 * k - 1.0;
        term *= (odd * odd - mu) / (8.0 * k * x);
        sum += term;
        if term.abs() <= sum.abs() * 1e-17 {
            break;
        }
    }
    sum / (SQRT_TWO_PI * libm::sqrt(x))
}

/// `(v, down)` with `exp(-x) I_k(x) = v * 2^-down`, for `x > 2`, by the backward recurrence
/// DLMF 10.29.1, `I_{j-1} = I_{j+1} + (2j/x) I_j`, normalised with
/// `exp(x) = I_0 + 2 I_1 + 2 I_2 + ...` (DLMF 10.35.5). All terms are positive. It runs about
/// `sqrt(k^2 + 100 x)` steps, at most about 2e5 for the orders that are accepted.
fn recurrence(k: u32, x: f64) -> (f64, i32) {
    // The same recurrence run upward from max(k, 1) has the growing solution; where it has
    // grown by `GROWTH`, the terms of I are that much smaller than at the start.
    let mut j = k.max(1);
    let (mut before, mut here) = (0.0, 1.0);
    while here <= GROWTH {
        let after = before + 2.0 * f64::from(j) / x * here;
        before = here;
        here = after;
        j = j.saturating_add(1);
    }
    // Downward: `f` is the term of order `j`, `above` the one of order `j + 1`.
    let (mut above, mut f) = (0.0, 1.0);
    let mut sum = 0.0;
    let (mut at_k, mut down) = (0.0, 0i32);
    while j > 0 {
        if j == k {
            at_k = f;
        }
        sum += 2.0 * f;
        let below = above + 2.0 * f64::from(j) / x * f;
        above = f;
        f = below;
        j = j.saturating_sub(1);
        if f > BIG {
            f *= SMALL;
            above *= SMALL;
            sum *= SMALL;
            // The value of order k is already kept: it is scaled down at the end instead.
            if j < k {
                down = down.saturating_add(SHIFT);
            }
        }
    }
    if k == 0 {
        at_k = f;
    }
    (at_k / (sum + f), down)
}
