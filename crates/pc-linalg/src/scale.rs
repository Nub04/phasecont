//! Scaling by powers of two, for a matrix whose entries differ so much that the plain
//! relative pivot test reads it as singular (SPEC section 5, "Scaled retry").
//!
//! A scaling by powers of two changes no digit of an entry unless the entry leaves the
//! range of `f64`, so the factorization of the scaled matrix solves the same system.

/// Smallest largest entry of a row for which the row is scaled up, 2^-40. A row below it
/// may be rounding noise of an exact zero row, as at a branch point, and is left as it is.
const ROW_FLOOR: f64 = f64::from_bits((1023 - 40) << 52);

/// The scaled factorization is taken only when the smallest pivot is above this part,
/// 2^-32, of the size of the scaled matrix. A matrix that is singular up to rounding
/// stays below it.
pub(crate) const MARGIN: f64 = f64::from_bits((1023 - 32) << 52);

/// `x * 2^e`, in two factors so that an exponent beyond the range of one power of two
/// still works. Exact unless the result leaves the normal range.
pub(crate) fn times_pow2(x: f64, e: i32) -> f64 {
    let pow = |k: i32| f64::from_bits(((k.clamp(-1022, 1023) + 1023) as u64) << 52);
    let half = e / 2;
    x * pow(half) * pow(e - half)
}

/// The exponent e with `m * 2^-e` in [0.5, 1), for a normal `m > 0`.
pub(crate) fn exponent(m: f64) -> i32 {
    ((m.to_bits() >> 52) & 0x7ff) as i32 - 1022
}

/// The exponent that brings a column with the largest entry `m` to [0.5, 1), or 0 when the
/// column is not to be scaled. Columns are only scaled down: scaling a small column up
/// would also raise any rounding noise in it above the floor of its row.
pub(crate) fn column_exponent(m: f64) -> i32 {
    if m >= 1.0 && m.is_finite() {
        exponent(m)
    } else {
        0
    }
}

/// The same for a row, which is scaled down or up, but not from below [`ROW_FLOOR`].
pub(crate) fn row_exponent(m: f64) -> i32 {
    if m >= ROW_FLOOR && m.is_finite() {
        exponent(m)
    } else {
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exponents_and_powers() {
        assert_eq!(times_pow2(3.0, 4), 48.0);
        assert_eq!(times_pow2(2f64.powi(-1000), 1500), 2f64.powi(500));
        assert_eq!(times_pow2(2f64.powi(1000), -1500), 2f64.powi(-500));
        for m in [0.5, 0.75, 1.0, 3.0, 1e300, 1e-11] {
            let s = times_pow2(m, -exponent(m));
            assert!((0.5..1.0).contains(&s), "{m} -> {s}");
        }
        // A column is only scaled down, a row down or up but not from below the floor.
        assert_eq!(column_exponent(0.25), 0);
        assert_eq!(column_exponent(8.0), 4);
        assert_eq!(row_exponent(0.25), -1);
        assert_eq!(row_exponent(2f64.powi(-41)), 0);
        assert_eq!(row_exponent(2f64.powi(-40)), -39);
        assert_eq!(row_exponent(0.0), 0);
        assert_eq!(column_exponent(f64::INFINITY), 0);
    }
}
