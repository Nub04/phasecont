//! The scalar type of an ensemble run: `f32` or `f64`.
//!
//! Every transcendental goes through the pure Rust `libm` crate (`libm::sinf` for `f32`, the
//! `pc_ir::math` wrappers for `f64`), so a CPU result does not depend on the platform's C
//! library. `sqrt`, `abs`, `floor` and `ceil` are exact in IEEE arithmetic and use the
//! standard library.

use crate::job::NativeRhs;
use core::fmt::Debug;
use core::ops::{Add, Div, Mul, Neg, Sub};

pub trait Real:
    Copy
    + Send
    + Sync
    + Debug
    + PartialEq
    + PartialOrd
    + Add<Output = Self>
    + Sub<Output = Self>
    + Mul<Output = Self>
    + Div<Output = Self>
    + Neg<Output = Self>
    + 'static
{
    const ZERO: Self;
    const ONE: Self;
    const NAN: Self;
    /// The largest finite value.
    const MAX: Self;
    /// Unit roundoff for the step-too-small test of the adaptive method: 2.3e-16 for `f64`
    /// as in `dopri5`, and 2^-23 for `f32`.
    const UROUND_F64: f64;
    /// Name used in labels and file names: `"single"` or `"double"`.
    const NAME: &'static str;

    /// Rounds to nearest (ties to even).
    fn from_f64(x: f64) -> Self;
    fn to_f64(self) -> f64;
    /// `to_f64` of every value. An `f64` vector comes back as the same buffer, so a double
    /// run does not hold its output twice.
    /// `None` when the memory for the copy cannot be reserved.
    fn try_into_f64_vec(v: Vec<Self>) -> Option<Vec<f64>>;
    /// [`Real::try_into_f64_vec`], aborting when the memory cannot be reserved.
    fn into_f64_vec(v: Vec<Self>) -> Vec<f64> {
        Self::try_into_f64_vec(v).expect("the f64 copy fits in memory")
    }
    fn from_u32(n: u32) -> Self;
    /// The function of `f` when it was compiled for `Self`, else `None`.
    fn native(f: NativeRhs) -> Option<unsafe extern "C" fn(*const Self, *const Self, *mut Self)>;

    fn abs(self) -> Self;
    fn sqrt(self) -> Self;
    fn floor(self) -> Self;
    fn ceil(self) -> Self;
    fn sin(self) -> Self;
    fn cos(self) -> Self;
    fn tan(self) -> Self;
    fn asin(self) -> Self;
    fn acos(self) -> Self;
    fn atan(self) -> Self;
    fn sinh(self) -> Self;
    fn cosh(self) -> Self;
    fn tanh(self) -> Self;
    fn exp(self) -> Self;
    fn ln(self) -> Self;
    fn log10(self) -> Self;
    fn atan2(self, x: Self) -> Self;
    fn powf(self, y: Self) -> Self;
    /// `(self.powf(a), self.powf(b))` with the same bits. The double version shares one
    /// logarithm between the two powers (`pc_ir::ctlpow`).
    fn powf_pair(self, a: Self, b: Self) -> (Self, Self);
    fn fmod(self, y: Self) -> Self;

    /// Smaller of the two; a NaN operand is ignored, as Rust's `min` does. The controller
    /// uses this. Model `min` and `max` are written out in the tape instead, because they
    /// follow `x < y ? x : y`.
    fn fmin(self, y: Self) -> Self;
    /// Larger of the two, ignoring a NaN operand.
    fn fmax(self, y: Self) -> Self;

    fn is_finite(self) -> bool;
    fn is_nan(self) -> bool;
}

macro_rules! impl_real {
    (
        $t:ident, $name:literal, $uround:expr, widen $widen:path, native $native:ident,
        sin $sin:path, cos $cos:path, tan $tan:path, asin $asin:path, acos $acos:path,
        atan $atan:path, sinh $sinh:path, cosh $cosh:path, tanh $tanh:path, exp $exp:path,
        ln $ln:path, log10 $log10:path, atan2 $atan2:path, pow $pow:path, fmod $fmod:path,
        pow_pair $pow_pair:path
    ) => {
        impl Real for $t {
            const ZERO: Self = 0.0;
            const ONE: Self = 1.0;
            const NAN: Self = <$t>::NAN;
            const MAX: Self = <$t>::MAX;
            const UROUND_F64: f64 = $uround;
            const NAME: &'static str = $name;

            fn from_f64(x: f64) -> Self {
                x as $t
            }
            fn try_into_f64_vec(v: Vec<Self>) -> Option<Vec<f64>> {
                $widen(v)
            }
            fn to_f64(self) -> f64 {
                f64::from(self)
            }
            fn from_u32(n: u32) -> Self {
                n as $t
            }
            fn native(
                f: NativeRhs,
            ) -> Option<unsafe extern "C" fn(*const Self, *const Self, *mut Self)> {
                f.$native()
            }
            fn abs(self) -> Self {
                <$t>::abs(self)
            }
            fn sqrt(self) -> Self {
                <$t>::sqrt(self)
            }
            fn floor(self) -> Self {
                <$t>::floor(self)
            }
            fn ceil(self) -> Self {
                <$t>::ceil(self)
            }
            fn sin(self) -> Self {
                $sin(self)
            }
            fn cos(self) -> Self {
                $cos(self)
            }
            fn tan(self) -> Self {
                $tan(self)
            }
            fn asin(self) -> Self {
                $asin(self)
            }
            fn acos(self) -> Self {
                $acos(self)
            }
            fn atan(self) -> Self {
                $atan(self)
            }
            fn sinh(self) -> Self {
                $sinh(self)
            }
            fn cosh(self) -> Self {
                $cosh(self)
            }
            fn tanh(self) -> Self {
                $tanh(self)
            }
            fn exp(self) -> Self {
                $exp(self)
            }
            fn ln(self) -> Self {
                $ln(self)
            }
            fn log10(self) -> Self {
                $log10(self)
            }
            fn atan2(self, x: Self) -> Self {
                $atan2(self, x)
            }
            fn powf(self, y: Self) -> Self {
                $pow(self, y)
            }
            fn powf_pair(self, a: Self, b: Self) -> (Self, Self) {
                $pow_pair(self, a, b)
            }
            fn fmod(self, y: Self) -> Self {
                $fmod(self, y)
            }
            fn fmin(self, y: Self) -> Self {
                <$t>::min(self, y)
            }
            fn fmax(self, y: Self) -> Self {
                <$t>::max(self, y)
            }
            fn is_finite(self) -> bool {
                <$t>::is_finite(self)
            }
            fn is_nan(self) -> bool {
                <$t>::is_nan(self)
            }
        }
    };
}

fn widen_f32(v: Vec<f32>) -> Option<Vec<f64>> {
    let mut wide = Vec::new();
    wide.try_reserve_exact(v.len()).ok()?;
    wide.extend(v.into_iter().map(f64::from));
    Some(wide)
}

fn widen_f64(v: Vec<f64>) -> Option<Vec<f64>> {
    Some(v)
}

fn pow_pair_f32(x: f32, a: f32, b: f32) -> (f32, f32) {
    (libm::powf(x, a), libm::powf(x, b))
}

impl_real!(
    f32, "single", 1.192_092_9e-7, widen widen_f32, native single,
    sin libm::sinf, cos libm::cosf, tan libm::tanf, asin libm::asinf, acos libm::acosf,
    atan libm::atanf, sinh libm::sinhf, cosh libm::coshf, tanh libm::tanhf, exp libm::expf,
    ln libm::logf, log10 libm::log10f, atan2 libm::atan2f, pow libm::powf, fmod libm::fmodf,
    pow_pair pow_pair_f32
);

impl_real!(
    f64, "double", 2.3e-16, widen widen_f64, native double,
    sin pc_ir::math::sin, cos pc_ir::math::cos, tan pc_ir::math::tan, asin pc_ir::math::asin,
    acos pc_ir::math::acos, atan pc_ir::math::atan, sinh pc_ir::math::sinh,
    cosh pc_ir::math::cosh, tanh pc_ir::math::tanh, exp pc_ir::math::exp,
    ln pc_ir::math::ln, log10 pc_ir::math::log10, atan2 pc_ir::math::atan2,
    pow pc_ir::math::pow, fmod pc_ir::math::fmod,
    pow_pair pc_ir::ctlpow::pow_pair
);

#[cfg(test)]
mod tests {
    use super::Real;

    #[test]
    fn widening_a_double_vector_keeps_its_buffer() {
        let v = vec![1.0f64, -0.0, f64::NAN, 1e300];
        let (ptr, bits): (_, Vec<u64>) = (v.as_ptr(), v.iter().map(|x| x.to_bits()).collect());
        let w = f64::into_f64_vec(v);
        assert_eq!(w.as_ptr(), ptr);
        assert_eq!(w.iter().map(|x| x.to_bits()).collect::<Vec<_>>(), bits);
    }

    #[test]
    fn widening_a_single_vector_converts_each_value() {
        let v = vec![1.5f32, -0.0, f32::INFINITY, f32::MIN_POSITIVE];
        let want: Vec<u64> = v.iter().map(|x| x.to_f64().to_bits()).collect();
        let got: Vec<u64> = f32::into_f64_vec(v).iter().map(|x| x.to_bits()).collect();
        assert_eq!(got, want);
    }
}
