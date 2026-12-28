//! Generic tree-walking interpreter, dual numbers and the f64 fallback evaluator.
//!
//! [`Interp`] walks the expanded AST of a checked model without going through the DAG, so
//! it is an independent check on `lower` and `eval`. It is generic over [`Scalar`]: `f64`
//! gives values, nested [`Dual`] gives derivatives of any order. `impl Scalar for f64`
//! calls the shared `math` functions and the `^` rule of the lowering (a constant integer
//! exponent with `|n| <= 16` becomes `powi` in the order documented on `Op::PowI`), so
//! values match `eval.rs` bit for bit on ordinary points. [`Fallback`] serves every
//! [`EntryKind`] in `f64`; it is the evaluator used where no JIT is available.
//!
//! Where the DAG folds `x + 0`, `x * 0` or `x * 1`, `eval.rs` can differ from this literal
//! walk on signed zeros and on dead inf or NaN terms. Finite nonzero points agree.

use crate::delays::{self, DelaySlot, Names, SlotKey};
use crate::entry::{EntryKind, Slot};
use crate::lower::IrModel;
use crate::machine::{EvalError, MAX_ACTIVE_CALLS, poll_calls};
use crate::math;
use pc_ode::{BinaryOp, Expr, Model, ModelInfo, Stmt, StmtKind, UnaryOp, Value};
use std::borrow::Cow;
use std::collections::HashMap;
use std::ops::{Add, Div, Mul, Neg, Sub};
use std::sync::Arc;

/// Deepest expression or function nesting the walker follows, for a small scalar.
const MAX_DEPTH: usize = 1000;

/// Stack the recursive walk may use, in bytes. The Windows main thread has 1 MiB.
const STACK_BUDGET: usize = 768 * 1024;

/// Bytes of stack one nesting level costs: a fixed part plus a multiple of the scalar size
/// (each level holds several scalars in `ev`, `ev_inner`, `binary` and `call`). Measured
/// from stack addresses on a user-function chain: release 256 bytes for `f64` and 2344 for
/// `Dual^5`; debug 1110 and 7400. The constants round up.
#[cfg(debug_assertions)]
const LEVEL_FIXED: usize = 900;
#[cfg(debug_assertions)]
const LEVEL_PER_SCALAR: usize = 29;
#[cfg(not(debug_assertions))]
const LEVEL_FIXED: usize = 190;
#[cfg(not(debug_assertions))]
const LEVEL_PER_SCALAR: usize = 9;

thread_local! {
    /// The limit of the last walk on this thread that was cut at its nesting limit.
    static NESTING_CUT: std::cell::Cell<Option<usize>> = const { std::cell::Cell::new(None) };
}

/// The nesting limit at which an evaluation on this thread since the last call of this
/// function left its outputs NaN, or `None`. It tells that NaN apart from a NaN of the model.
pub fn take_nesting_cut() -> Option<usize> {
    NESTING_CUT.take()
}

/// Nesting limit for scalar type `S`: 1000 for `f64`, smaller for nested duals.
pub(crate) fn depth_limit<S>() -> usize {
    let per_level = LEVEL_FIXED + LEVEL_PER_SCALAR * std::mem::size_of::<S>();
    (STACK_BUDGET / per_level).clamp(1, MAX_DEPTH)
}

/// A number type the interpreter can compute with.
///
/// Every builtin is a method. Comparisons, logic and `if` use [`Scalar::value`], so a
/// dual number takes the branch its primal value takes.
pub trait Scalar:
    Copy
    + Add<Output = Self>
    + Sub<Output = Self>
    + Mul<Output = Self>
    + Div<Output = Self>
    + Neg<Output = Self>
{
    fn from_f64(v: f64) -> Self;
    /// NaN in the value and in every tangent.
    fn nan() -> Self;
    /// The primal value.
    fn value(self) -> f64;
    /// True when the value and every tangent are exactly zero.
    fn is_zero(self) -> bool;
    /// `self * p`, but `+0` in every part that a zero factor `self` multiplies, as
    /// [`crate::dag::Op::ZMul`] and its derivative rule give it.
    fn zmul(self, p: Self) -> Self {
        if self.value() == 0.0 {
            Self::from_f64(0.0)
        } else {
            self * p
        }
    }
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
    fn sqrt(self) -> Self;
    fn abs(self) -> Self;
    fn erf(self) -> Self;
    fn erfc(self) -> Self;
    fn lgamma(self) -> Self;
    fn floor(self) -> Self;
    fn ceil(self) -> Self;
    fn heav(self) -> Self;
    fn sign(self) -> Self;
    /// `atan2(self, x)`, with `self` the y argument.
    fn atan2(self, x: Self) -> Self;
    fn pow(self, y: Self) -> Self;
    /// XPPAUT `mod(self, y)`.
    fn modulo(self, y: Self) -> Self;
    /// `J_n(x)` with `self` the order `n`.
    fn besselj(self, x: Self) -> Self;
    /// `Y_n(x)` with `self` the order `n`.
    fn bessely(self, x: Self) -> Self;
    /// `I_n(x)` with `self` the order `n`.
    fn besseli(self, x: Self) -> Self;
    /// `exp(-|x|) I_n(x)` with `self` the order `n`.
    fn besselis(self, x: Self) -> Self;
    fn min(self, y: Self) -> Self;
    fn max(self, y: Self) -> Self;
    /// `psi^(m)(self)`.
    fn polygamma(self, m: u32) -> Self;
    /// Integer power in the multiplication order of `Op::PowI`.
    fn powi(self, n: i32) -> Self;
    /// Table lookup in a block laid out as in `math::table`.
    fn table(self, data: &[f64]) -> Self;
    /// Slope of the segment `table` uses.
    fn table_slope(self, data: &[f64]) -> Self;
}

impl Scalar for f64 {
    fn from_f64(v: f64) -> Self {
        v
    }
    fn nan() -> Self {
        f64::NAN
    }
    fn value(self) -> f64 {
        self
    }
    fn is_zero(self) -> bool {
        self == 0.0
    }
    fn sin(self) -> Self {
        math::sin(self)
    }
    fn cos(self) -> Self {
        math::cos(self)
    }
    fn tan(self) -> Self {
        math::tan(self)
    }
    fn asin(self) -> Self {
        math::asin(self)
    }
    fn acos(self) -> Self {
        math::acos(self)
    }
    fn atan(self) -> Self {
        math::atan(self)
    }
    fn sinh(self) -> Self {
        math::sinh(self)
    }
    fn cosh(self) -> Self {
        math::cosh(self)
    }
    fn tanh(self) -> Self {
        math::tanh(self)
    }
    fn exp(self) -> Self {
        math::exp(self)
    }
    fn ln(self) -> Self {
        math::ln(self)
    }
    fn log10(self) -> Self {
        math::log10(self)
    }
    fn sqrt(self) -> Self {
        math::sqrt(self)
    }
    fn abs(self) -> Self {
        f64::abs(self)
    }
    fn erf(self) -> Self {
        math::erf(self)
    }
    fn erfc(self) -> Self {
        math::erfc(self)
    }
    fn lgamma(self) -> Self {
        math::lgamma(self)
    }
    fn floor(self) -> Self {
        math::floor(self)
    }
    fn ceil(self) -> Self {
        math::ceil(self)
    }
    fn heav(self) -> Self {
        math::heav(self)
    }
    fn sign(self) -> Self {
        math::sign(self)
    }
    fn atan2(self, x: Self) -> Self {
        math::atan2(self, x)
    }
    fn pow(self, y: Self) -> Self {
        math::pow(self, y)
    }
    fn modulo(self, y: Self) -> Self {
        math::pc_mod(self, y)
    }
    fn besselj(self, x: Self) -> Self {
        math::besselj(self, x)
    }
    fn bessely(self, x: Self) -> Self {
        math::bessely(self, x)
    }
    fn besseli(self, x: Self) -> Self {
        math::besseli(self, x)
    }
    fn besselis(self, x: Self) -> Self {
        math::besselis(self, x)
    }
    fn min(self, y: Self) -> Self {
        if self < y { self } else { y }
    }
    fn max(self, y: Self) -> Self {
        if self > y { self } else { y }
    }
    fn polygamma(self, m: u32) -> Self {
        math::polygamma(f64::from(m), self)
    }
    fn powi(self, n: i32) -> Self {
        let mut m = n.unsigned_abs();
        if m == 0 {
            return 1.0;
        }
        let mut base = self;
        let mut acc: Option<f64> = None;
        loop {
            if m & 1 == 1 {
                acc = Some(match acc {
                    None => base,
                    Some(a) => a * base,
                });
            }
            m >>= 1;
            if m == 0 {
                break;
            }
            base *= base;
        }
        let r = acc.unwrap_or(1.0);
        if n < 0 { 1.0 / r } else { r }
    }
    fn table(self, data: &[f64]) -> Self {
        math::table(data, self)
    }
    fn table_slope(self, data: &[f64]) -> Self {
        math::table_slope(data, self)
    }
}

/// First-order dual number `re + eps * e` over any scalar. Nesting `Dual<Dual<f64>>` and
/// so on gives higher derivatives, because every rule is written in `T`'s own operations.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Dual<T> {
    pub re: T,
    pub eps: T,
}

impl<T: Scalar> Dual<T> {
    fn zero() -> T {
        T::from_f64(0.0)
    }

    fn one() -> T {
        T::from_f64(1.0)
    }

    /// `tangent * d()`, or `None` when the tangent is zero (so a zero tangent never meets
    /// an infinite or NaN partial).
    fn term(tangent: T, d: impl FnOnce() -> T) -> Option<T> {
        if tangent.is_zero() {
            None
        } else {
            Some(tangent * d())
        }
    }

    fn sum(a: Option<T>, b: Option<T>) -> T {
        match (a, b) {
            (Some(a), Some(b)) => a + b,
            (Some(a), None) | (None, Some(a)) => a,
            (None, None) => Self::zero(),
        }
    }

    /// Result with value `re` and tangent `self.eps * d()`.
    fn chain(self, re: T, d: impl FnOnce() -> T) -> Self {
        Dual {
            re,
            eps: Self::sum(Self::term(self.eps, d), None),
        }
    }

    /// Result with value `re` and tangent zero.
    fn flat(re: T) -> Self {
        Dual {
            re,
            eps: Self::zero(),
        }
    }
}

impl<T: Scalar> Add for Dual<T> {
    type Output = Self;
    fn add(self, o: Self) -> Self {
        Dual {
            re: self.re + o.re,
            eps: self.eps + o.eps,
        }
    }
}

impl<T: Scalar> Sub for Dual<T> {
    type Output = Self;
    fn sub(self, o: Self) -> Self {
        Dual {
            re: self.re - o.re,
            eps: self.eps - o.eps,
        }
    }
}

impl<T: Scalar> Mul for Dual<T> {
    type Output = Self;
    fn mul(self, o: Self) -> Self {
        Dual {
            re: self.re * o.re,
            eps: Self::sum(Self::term(self.eps, || o.re), Self::term(o.eps, || self.re)),
        }
    }
}

impl<T: Scalar> Div for Dual<T> {
    type Output = Self;
    fn div(self, o: Self) -> Self {
        let q = self.re / o.re;
        let ta = if self.eps.is_zero() {
            None
        } else {
            Some(self.eps / o.re)
        };
        Dual {
            re: q,
            eps: Self::sum(ta, Self::term(o.eps, || -(q / o.re))),
        }
    }
}

impl<T: Scalar> Neg for Dual<T> {
    type Output = Self;
    fn neg(self) -> Self {
        Dual {
            re: -self.re,
            eps: -self.eps,
        }
    }
}

impl<T: Scalar> Scalar for Dual<T> {
    fn from_f64(v: f64) -> Self {
        Self::flat(T::from_f64(v))
    }
    fn zmul(self, p: Self) -> Self {
        Dual {
            re: self.re.zmul(p.re),
            eps: Self::sum(
                Self::term(self.eps, || p.re),
                (!p.eps.is_zero()).then(|| self.re.zmul(p.eps)),
            ),
        }
    }
    fn nan() -> Self {
        Dual {
            re: T::nan(),
            eps: T::nan(),
        }
    }
    fn value(self) -> f64 {
        self.re.value()
    }
    fn is_zero(self) -> bool {
        self.re.is_zero() && self.eps.is_zero()
    }
    fn sin(self) -> Self {
        self.chain(self.re.sin(), || self.re.cos())
    }
    fn cos(self) -> Self {
        self.chain(self.re.cos(), || -self.re.sin())
    }
    fn tan(self) -> Self {
        let t = self.re.tan();
        self.chain(t, || Self::one() + t * t)
    }
    fn asin(self) -> Self {
        self.chain(self.re.asin(), || {
            Self::one() / (Self::one() - self.re * self.re).sqrt()
        })
    }
    fn acos(self) -> Self {
        self.chain(self.re.acos(), || {
            -(Self::one() / (Self::one() - self.re * self.re).sqrt())
        })
    }
    fn atan(self) -> Self {
        self.chain(self.re.atan(), || {
            Self::one() / (Self::one() + self.re * self.re)
        })
    }
    fn sinh(self) -> Self {
        self.chain(self.re.sinh(), || self.re.cosh())
    }
    fn cosh(self) -> Self {
        self.chain(self.re.cosh(), || self.re.sinh())
    }
    fn tanh(self) -> Self {
        let t = self.re.tanh();
        self.chain(t, || Self::one() - t * t)
    }
    fn exp(self) -> Self {
        let e = self.re.exp();
        self.chain(e, || self.re.exp())
    }
    fn ln(self) -> Self {
        self.chain(self.re.ln(), || Self::one() / self.re)
    }
    fn log10(self) -> Self {
        self.chain(self.re.log10(), || {
            Self::one() / (self.re * T::from_f64(std::f64::consts::LN_10))
        })
    }
    fn sqrt(self) -> Self {
        self.chain(self.re.sqrt(), || {
            Self::one() / (T::from_f64(2.0) * self.re.sqrt())
        })
    }
    fn abs(self) -> Self {
        self.chain(self.re.abs(), || self.re.sign())
    }
    fn erf(self) -> Self {
        self.chain(self.re.erf(), || erf_slope(self.re))
    }
    fn erfc(self) -> Self {
        self.chain(self.re.erfc(), || -erf_slope(self.re))
    }
    fn lgamma(self) -> Self {
        self.chain(self.re.lgamma(), || self.re.polygamma(0))
    }
    fn floor(self) -> Self {
        Self::flat(self.re.floor())
    }
    fn ceil(self) -> Self {
        Self::flat(self.re.ceil())
    }
    fn heav(self) -> Self {
        Self::flat(self.re.heav())
    }
    fn sign(self) -> Self {
        Self::flat(self.re.sign())
    }
    fn atan2(self, x: Self) -> Self {
        let (y, x) = (self, x);
        let d = || y.re * y.re + x.re * x.re;
        Dual {
            re: y.re.atan2(x.re),
            eps: Self::sum(
                Self::term(y.eps, || x.re / d()),
                Self::term(x.eps, || -(y.re / d())),
            ),
        }
    }
    fn pow(self, y: Self) -> Self {
        let x = self;
        let r = x.re.pow(y.re);
        Dual {
            re: r,
            eps: Self::sum(
                Self::term(x.eps, || {
                    let p = x.re.pow(y.re - Self::one());
                    let d = y.re * p;
                    // The rule of `diff`: 0 * inf is 0 here, every other value is `d`.
                    if d.value().is_nan() { y.re.zmul(p) } else { d }
                }),
                if r.value() == 0.0 {
                    None
                } else {
                    Self::term(y.eps, || r * x.re.ln())
                },
            ),
        }
    }
    fn modulo(self, y: Self) -> Self {
        let m = self.re.modulo(y.re);
        let tx = if self.eps.is_zero() {
            None
        } else {
            Some(self.eps)
        };
        // The quotient is constant between two jumps, so it has no derivative of its own:
        // differentiating `(a - m) / b` again gives rounding noise times 1/b, which is inf
        // for a tiny divisor. So is one that overflows; its value stays inf. Where it is
        // NaN (a divisor of 0) it stays as it is, derivatives and all.
        let quotient = || {
            let q = (self.re - m) / y.re;
            if q.value().is_nan() {
                q
            } else {
                T::from_f64(q.value())
            }
        };
        Dual {
            re: m,
            eps: Self::sum(tx, Self::term(y.eps, || -quotient())),
        }
    }
    fn besselj(self, x: Self) -> Self {
        let n = self.re;
        Dual {
            re: n.besselj(x.re),
            eps: Self::sum(
                Self::term(x.eps, || {
                    (n_minus(n).besselj(x.re) - n_plus(n).besselj(x.re)) * T::from_f64(0.5)
                }),
                None,
            ),
        }
    }
    fn bessely(self, x: Self) -> Self {
        let n = self.re;
        Dual {
            re: n.bessely(x.re),
            eps: Self::sum(
                Self::term(x.eps, || {
                    (n_minus(n).bessely(x.re) - n_plus(n).bessely(x.re)) * T::from_f64(0.5)
                }),
                None,
            ),
        }
    }
    fn besseli(self, x: Self) -> Self {
        let n = self.re;
        let (lo, hi) = i_orders(n);
        Dual {
            re: n.besseli(x.re),
            eps: Self::sum(
                Self::term(x.eps, || {
                    let (a, b) = (lo.besseli(x.re), hi.besseli(x.re));
                    let (sum, half) = (a + b, T::from_f64(0.5));
                    // As the rule in `diff`: halve first only where the sum is too large.
                    if sum.value().abs() <= f64::MAX {
                        sum * half
                    } else {
                        a * half + b * half
                    }
                }),
                None,
            ),
        }
    }
    fn besselis(self, x: Self) -> Self {
        let n = self.re;
        let (lo, hi) = i_orders(n);
        let re = n.besselis(x.re);
        Dual {
            re,
            eps: Self::sum(
                Self::term(x.eps, || {
                    (lo.besselis(x.re) + hi.besselis(x.re)) * T::from_f64(0.5) - x.re.sign() * re
                }),
                None,
            ),
        }
    }
    fn min(self, y: Self) -> Self {
        if self.value() < y.value() { self } else { y }
    }
    fn max(self, y: Self) -> Self {
        if self.value() > y.value() { self } else { y }
    }
    fn polygamma(self, m: u32) -> Self {
        self.chain(self.re.polygamma(m), || self.re.polygamma(m + 1))
    }
    fn powi(self, n: i32) -> Self {
        if n == 0 {
            return Self::from_f64(1.0);
        }
        self.chain(self.re.powi(n), || {
            T::from_f64(f64::from(n)) * self.re.powi(n - 1)
        })
    }
    fn table(self, data: &[f64]) -> Self {
        self.chain(self.re.table(data), || self.re.table_slope(data))
    }
    fn table_slope(self, data: &[f64]) -> Self {
        Self::flat(self.re.table_slope(data))
    }
}

/// `2/sqrt(pi) * exp(-x^2)`, the derivative of `erf` (DLMF 7.10).
fn erf_slope<T: Scalar>(x: T) -> T {
    T::from_f64(std::f64::consts::FRAC_2_SQRT_PI) * (-(x * x)).exp()
}

/// `trunc(n) - 1` as a constant: DLMF 10.6.1 shifts the order `k = trunc(n)` that
/// `besselj` and `bessely` use. The order has no tangent.
fn n_minus<T: Scalar>(n: T) -> T {
    T::from_f64(n.value().trunc() - 1.0)
}

/// `trunc(n) + 1` as a constant, see [`n_minus`].
fn n_plus<T: Scalar>(n: T) -> T {
    T::from_f64(n.value().trunc() + 1.0)
}

/// The orders that DLMF 10.29.1 reads for `I_k'`, `k = trunc(n)`, as constants: `k - 1` and
/// `k + 1`, with 1 for the lower one at `k = 0` (`I_{-1} = I_1`, DLMF 10.27.1) and -1 for the
/// upper one at `k = -1`, where the function is the constant 0.
fn i_orders<T: Scalar>(n: T) -> (T, T) {
    let k = n.value().trunc();
    let lo = if k == 0.0 { 1.0 } else { k - 1.0 };
    let hi = if k == -1.0 { -1.0 } else { k + 1.0 };
    (T::from_f64(lo), T::from_f64(hi))
}

/// A scalar built from nested duals by seeding directions, for directional derivatives.
trait Nest: Scalar {
    /// Value `u` whose tangent at nesting level `s` is `dirs[s]` (missing entries are 0).
    fn seed(u: f64, dirs: &[f64]) -> Self;
    /// The coefficient of `eps_0 eps_1 ... eps_{k-1}`.
    fn top(self) -> f64;
}

impl Nest for f64 {
    fn seed(u: f64, _dirs: &[f64]) -> Self {
        u
    }
    fn top(self) -> f64 {
        self
    }
}

impl<T: Nest> Nest for Dual<T> {
    fn seed(u: f64, dirs: &[f64]) -> Self {
        Dual {
            re: T::seed(u, dirs.get(1..).unwrap_or(&[])),
            eps: T::seed(dirs.first().copied().unwrap_or(0.0), &[]),
        }
    }
    fn top(self) -> f64 {
        self.eps.top()
    }
}

// ---------------------------------------------------------------------------

/// One node of a formula with its names resolved, once, when the interpreter is built. The
/// walkers follow the same tree as the formula, one level for one level, so that the limit
/// on nesting cuts at the same place. Children are indices into [`Interp::nodes`].
#[derive(Clone, Copy)]
enum Node {
    /// A literal, `pi` or a `number` of the model: these count as constants.
    Num(f64),
    /// The state at this index of `x`.
    State(u32),
    /// The slot at this index of `p`: a parameter, `t`, or the hidden slot of a delay.
    Param(u32),
    /// A formal of the function whose body holds the node, by position.
    Formal(u32),
    /// A fixed quantity or derived parameter.
    Named(u32),
    /// An unknown name, an index form, or a call that cannot be made.
    Nan,
    Unary(UnaryOp, u32),
    Binary(BinaryOp, u32, u32),
    /// Condition, then, else.
    If(u32, u32, u32),
    /// A user function and the place in [`Interp::args`] of its first argument; there are
    /// as many arguments as it has formals.
    Call(u32, u32),
    /// A table and its argument.
    Table(u32, u32),
    Builtin1(Builtin1, u32),
    Builtin2(Builtin2, u32, u32),
}

/// The builtin functions of one argument. `Unknown` evaluates its argument and gives NaN.
#[derive(Clone, Copy)]
enum Builtin1 {
    Sin,
    Cos,
    Tan,
    Asin,
    Acos,
    Atan,
    Sinh,
    Cosh,
    Tanh,
    Exp,
    Ln,
    Log10,
    Sqrt,
    Abs,
    Erf,
    Erfc,
    Lgamma,
    Floor,
    Ceil,
    Heav,
    Sign,
    Unknown,
}

impl Builtin1 {
    fn of(key: &str) -> Self {
        match key {
            "sin" => Self::Sin,
            "cos" => Self::Cos,
            "tan" => Self::Tan,
            "asin" => Self::Asin,
            "acos" => Self::Acos,
            "atan" => Self::Atan,
            "sinh" => Self::Sinh,
            "cosh" => Self::Cosh,
            "tanh" => Self::Tanh,
            "exp" => Self::Exp,
            "ln" | "log" => Self::Ln,
            "log10" => Self::Log10,
            "sqrt" => Self::Sqrt,
            "abs" => Self::Abs,
            "erf" => Self::Erf,
            "erfc" => Self::Erfc,
            "lgamma" => Self::Lgamma,
            "flr" => Self::Floor,
            "ceil" => Self::Ceil,
            "heav" => Self::Heav,
            "sign" => Self::Sign,
            _ => Self::Unknown,
        }
    }
}

/// The builtin functions of two arguments. `Unknown` evaluates both and gives NaN.
#[derive(Clone, Copy)]
enum Builtin2 {
    Atan2,
    Mod,
    Min,
    Max,
    BesselJ,
    BesselY,
    BesselI,
    BesselIs,
    Unknown,
}

impl Builtin2 {
    fn of(key: &str) -> Self {
        match key {
            "atan2" => Self::Atan2,
            "mod" => Self::Mod,
            "min" => Self::Min,
            "max" => Self::Max,
            "besselj" => Self::BesselJ,
            "bessely" => Self::BesselY,
            "besseli" => Self::BesselI,
            "besselis" => Self::BesselIs,
            _ => Self::Unknown,
        }
    }
}

/// A user function: its number of formals, its body and whether it is in a recursive
/// component.
struct FuncDef {
    name: String,
    arity: usize,
    body: u32,
    recursive: bool,
}

/// What the calls of a formula can reach, while the interpreter is built.
struct Callees {
    funcs: HashMap<String, u32>,
    named: HashMap<String, u32>,
    tables: HashMap<String, u32>,
}

/// Owns everything the walker reads, built from the formulas of the parsed model, so it
/// outlives that model. Evaluation takes `&self`, so one interpreter can serve several
/// evaluators at once through an `Arc` ([`Fallback::shared`]).
pub struct Interp {
    n: usize,
    n_p: usize,
    states: HashMap<String, usize>,
    params: HashMap<String, usize>,
    numbers: HashMap<String, f64>,
    /// Every node of every formula.
    nodes: Vec<Node>,
    /// The argument nodes of the calls of user functions, one call after another.
    args: Vec<u32>,
    /// The formulas of the derived parameters and fixed quantities.
    named: Vec<u32>,
    funcs: Vec<FuncDef>,
    /// True when some function is recursive: then every evaluation runs on the heap
    /// machine ([`Machine`]), so a deep recursion never touches the native stack.
    has_recursive: bool,
    tables: Vec<Vec<f64>>,
    f: Vec<u32>,
    aux: Vec<u32>,
    /// Parameter index of the hidden slot of each delayed state and delay time. Empty
    /// unless the model was lowered with `lower_dde`.
    delay_slots: HashMap<SlotKey, usize>,
}

impl std::fmt::Debug for Interp {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Interp")
            .field("n", &self.n)
            .field("n_p", &self.n_p)
            .field("n_aux", &self.aux.len())
            .field("functions", &self.funcs.len())
            .field("tables", &self.tables.len())
            .finish_non_exhaustive()
    }
}

impl Names for Interp {
    fn state(&self, key: &str) -> Option<usize> {
        self.states.get(key).copied()
    }

    fn param(&self, key: &str) -> Option<usize> {
        self.params.get(key).copied()
    }

    fn number(&self, key: &str) -> Option<f64> {
        self.numbers.get(key).copied()
    }
}

fn flatten<'a>(stmts: &'a [Stmt], out: &mut Vec<&'a Stmt>) {
    for s in stmts {
        match &s.kind {
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => flatten(body, out),
            _ => out.push(s),
        }
    }
}

fn flatten_owned(stmts: Vec<Stmt>, out: &mut Vec<StmtKind>) {
    for s in stmts {
        match s.kind {
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => flatten_owned(body, out),
            kind => out.push(kind),
        }
    }
}

/// The formula of an ODE, map, derived, fixed, aux or function statement: moved out of an
/// owned statement, borrowed from a borrowed one. `None` for any other statement.
fn formula(kind: Cow<'_, StmtKind>) -> Option<Cow<'_, Expr>> {
    match kind {
        Cow::Borrowed(
            StmtKind::Ode { rhs, .. }
            | StmtKind::Map { rhs, .. }
            | StmtKind::Derived { rhs, .. }
            | StmtKind::Fixed { rhs, .. }
            | StmtKind::Aux { rhs, .. }
            | StmtKind::Function { rhs, .. },
        ) => Some(Cow::Borrowed(&**rhs)),
        Cow::Owned(
            StmtKind::Ode { rhs, .. }
            | StmtKind::Map { rhs, .. }
            | StmtKind::Derived { rhs, .. }
            | StmtKind::Fixed { rhs, .. }
            | StmtKind::Aux { rhs, .. }
            | StmtKind::Function { rhs, .. },
        ) => Some(Cow::Owned(*rhs)),
        _ => None,
    }
}

fn num(v: &Option<Value>) -> f64 {
    match v {
        Some(Value::Num { value, .. }) => *value,
        _ => 0.0,
    }
}

impl Interp {
    /// `model` and `info` are `Loaded::expanded` and `Loaded::info`; `ir` is the lowering
    /// of the same model. The tables come from `ir.dag.tables` (they were baked from the
    /// parameter defaults and initial values at lowering), and `ir` also fixes `n` and
    /// `n_p`. The interpreter keeps nothing of the tree.
    pub fn new(model: &Model, info: &ModelInfo, ir: &IrModel) -> Self {
        let mut stmts = Vec::new();
        flatten(&model.statements, &mut stmts);
        Self::build(stmts.into_iter().map(|s| Cow::Borrowed(&s.kind)), info, ir)
    }

    /// [`Interp::new`] for an owned tree: each formula is dropped as soon as the
    /// interpreter has built its own nodes of it, and the rest of the tree with it.
    pub fn from_tree(model: Model, info: &ModelInfo, ir: &IrModel) -> Self {
        let mut stmts = Vec::new();
        flatten_owned(model.statements, &mut stmts);
        Self::build(stmts.into_iter().map(Cow::Owned), info, ir)
    }

    fn build<'a>(
        stmts: impl Iterator<Item = Cow<'a, StmtKind>>,
        info: &ModelInfo,
        ir: &IrModel,
    ) -> Self {
        let mut it = Interp {
            n: ir.n(),
            n_p: ir.n_p(),
            states: HashMap::new(),
            params: HashMap::new(),
            numbers: HashMap::new(),
            nodes: Vec::new(),
            args: Vec::new(),
            named: Vec::new(),
            funcs: Vec::new(),
            has_recursive: !info.recursive.is_empty(),
            tables: ir.dag.tables.clone(),
            f: Vec::new(),
            aux: Vec::new(),
            delay_slots: ir
                .delays
                .iter()
                .enumerate()
                .map(|(j, d)| (d.key(), ir.n_user_params + j))
                .collect(),
        };
        // Every name is read before any formula is resolved, since a formula may name what
        // a later statement declares, and a later definition of a name wins.
        let mut f = Vec::new();
        let mut aux = Vec::new();
        let mut named: Vec<Cow<'a, Expr>> = Vec::new();
        let mut funcs: Vec<(String, Vec<String>, bool, Cow<'a, Expr>)> = Vec::new();
        let mut callees = Callees {
            funcs: HashMap::new(),
            named: HashMap::new(),
            tables: HashMap::new(),
        };
        let mut n_tables = 0u32;
        for kind in stmts {
            match &*kind {
                StmtKind::Ode { name, .. } | StmtKind::Map { name, .. } => {
                    let key = name.key().to_string();
                    if let Some(rhs) = formula(kind) {
                        it.states.insert(key, f.len());
                        f.push(rhs);
                    }
                }
                StmtKind::Par { entries } => {
                    for e in entries {
                        let j = it.params.len();
                        it.params.insert(e.name.key().to_string(), j);
                    }
                }
                StmtKind::Number { entries } => {
                    for e in entries {
                        it.numbers.insert(e.name.key().to_string(), num(&e.value));
                    }
                }
                StmtKind::Derived { name, .. } | StmtKind::Fixed { name, .. } => {
                    let key = name.key().to_string();
                    if let Some(rhs) = formula(kind) {
                        let next = named.len() as u32;
                        let id = *callees.named.entry(key).or_insert(next);
                        match named.get_mut(id as usize) {
                            Some(old) => *old = rhs,
                            None => named.push(rhs),
                        }
                    }
                }
                StmtKind::Aux { .. } => aux.extend(formula(kind)),
                StmtKind::Function { name, params, .. } => {
                    let key = name.key().to_string();
                    let name_text = name.text.to_string();
                    let params = params.iter().map(|p| p.key().to_string()).collect();
                    let recursive = info.recursive.contains(&key);
                    if let Some(body) = formula(kind) {
                        let def = (name_text, params, recursive, body);
                        let next = funcs.len() as u32;
                        let id = *callees.funcs.entry(key).or_insert(next);
                        match funcs.get_mut(id as usize) {
                            Some(old) => *old = def,
                            None => funcs.push(def),
                        }
                    }
                }
                StmtKind::Table { name, .. } => {
                    callees.tables.insert(name.key().to_string(), n_tables);
                    n_tables += 1;
                }
                _ => {}
            }
        }
        // The calls read the arity of a function before its body is resolved.
        it.funcs = funcs
            .iter()
            .map(|(name, params, recursive, _)| FuncDef {
                name: name.clone(),
                arity: params.len(),
                body: 0,
                recursive: *recursive,
            })
            .collect();
        it.f = f
            .into_iter()
            .map(|e| it.resolve(&e, &[], &callees))
            .collect();
        it.aux = aux
            .into_iter()
            .map(|e| it.resolve(&e, &[], &callees))
            .collect();
        it.named = named
            .into_iter()
            .map(|e| it.resolve(&e, &[], &callees))
            .collect();
        for (id, (_, params, _, body)) in funcs.into_iter().enumerate() {
            let body = it.resolve(&body, &params, &callees);
            if let Some(def) = it.funcs.get_mut(id) {
                def.body = body;
            }
        }
        it.nodes.shrink_to_fit();
        it.args.shrink_to_fit();
        it
    }

    /// Adds the nodes of `root` and returns the index of its own. `formals` are those of
    /// the function whose body `root` is, empty elsewhere. It walks on a list of its own,
    /// so the depth of a formula costs no stack.
    fn resolve(&mut self, root: &Expr, formals: &[String], callees: &Callees) -> u32 {
        /// A place for a node that the walk fills later.
        fn place<'e>(nodes: &mut Vec<Node>, work: &mut Vec<(&'e Expr, u32)>, e: &'e Expr) -> u32 {
            let at = nodes.len() as u32;
            nodes.push(Node::Nan);
            work.push((e, at));
            at
        }
        let mut work = Vec::new();
        let top = place(&mut self.nodes, &mut work, root);
        while let Some((e, at)) = work.pop() {
            let nodes = &mut self.nodes;
            let node = match e {
                Expr::Num { value, .. } => Node::Num(*value),
                Expr::Name(id) => self.named_place(id.key(), formals, callees),
                Expr::Index(_) | Expr::Error { .. } => Node::Nan,
                Expr::Unary { op, operand, .. } => {
                    Node::Unary(*op, place(nodes, &mut work, operand))
                }
                Expr::Binary { op, lhs, rhs, .. } => {
                    let l = place(nodes, &mut work, lhs);
                    Node::Binary(*op, l, place(nodes, &mut work, rhs))
                }
                Expr::If {
                    cond, then, else_, ..
                } => {
                    let c = place(nodes, &mut work, cond);
                    let t = place(nodes, &mut work, then);
                    Node::If(c, t, place(nodes, &mut work, else_))
                }
                Expr::Call { name, args, .. } => {
                    let key = name.key();
                    if let Some(&id) = callees.funcs.get(key) {
                        let arity = self.funcs.get(id as usize).map(|d| d.arity);
                        if arity != Some(args.len()) {
                            Node::Nan
                        } else {
                            let first = self.args.len() as u32;
                            for a in args {
                                let a = place(nodes, &mut work, a);
                                self.args.push(a);
                            }
                            Node::Call(id, first)
                        }
                    } else if let Some(&id) = callees.tables.get(key) {
                        match &args[..] {
                            [a] => Node::Table(id, place(nodes, &mut work, a)),
                            _ => Node::Nan,
                        }
                    } else if key == "delay" {
                        self.delay_place(args, formals)
                    } else {
                        match &args[..] {
                            [a] => Node::Builtin1(Builtin1::of(key), place(nodes, &mut work, a)),
                            [a, b] => {
                                let x = place(nodes, &mut work, a);
                                Node::Builtin2(Builtin2::of(key), x, place(nodes, &mut work, b))
                            }
                            _ => Node::Nan,
                        }
                    }
                }
            };
            if let Some(slot) = self.nodes.get_mut(at as usize) {
                *slot = node;
            }
        }
        top
    }

    /// What a name in a formula with the formals `formals` reads.
    fn named_place(&self, key: &str, formals: &[String], callees: &Callees) -> Node {
        // The same order as `lower`: a declared formal wins, even one named `argK`.
        if let Some(pos) = formals.iter().position(|p| p == key) {
            return Node::Formal(pos as u32);
        }
        if let Some(k) = key.strip_prefix("arg")
            && let Ok(k @ 1..=9) = k.parse::<usize>()
            && k <= formals.len()
        {
            return Node::Formal(k as u32 - 1);
        }
        if key == "t" {
            return Node::Param(self.n_p as u32);
        }
        if key == "pi" {
            return Node::Num(std::f64::consts::PI);
        }
        if let Some(&i) = self.states.get(key) {
            return Node::State(i as u32);
        }
        if let Some(&j) = self.params.get(key) {
            return Node::Param(j as u32);
        }
        if let Some(&v) = self.numbers.get(key) {
            return Node::Num(v);
        }
        match callees.named.get(key) {
            Some(&id) => Node::Named(id),
            None => Node::Nan,
        }
    }

    /// A `delay` call is a read of its hidden parameter slot, by the rule `lower_dde` uses.
    fn delay_place(&self, args: &[Expr], formals: &[String]) -> Node {
        let slot = delays::classify(args, formals, self)
            .ok()
            .and_then(|(state, time)| self.delay_slots.get(&DelaySlot { state, time }.key()));
        match slot {
            Some(&j) => Node::Param(j as u32),
            None => Node::Nan,
        }
    }

    /// The node at `i`. A child index is always one that [`Interp::resolve`] made.
    fn node(&self, i: u32) -> Node {
        self.nodes.get(i as usize).copied().unwrap_or(Node::Nan)
    }

    /// The argument nodes of a call of `def` whose first is at `first`.
    fn call_args(&self, first: u32, def: &FuncDef) -> &[u32] {
        self.args
            .get(first as usize..first as usize + def.arity)
            .unwrap_or(&[])
    }

    pub fn n(&self) -> usize {
        self.n
    }

    pub fn n_p(&self) -> usize {
        self.n_p
    }

    pub fn n_aux(&self) -> usize {
        self.aux.len()
    }

    /// Evaluates the state right sides into `out_f` and the `aux` quantities into
    /// `out_aux`. `x` has length n and `p` has length n_p + 1 (the last slot is `t`). A
    /// short input, a model nested past the depth limit, an unknown name or an error of
    /// [`Interp::try_eval`] gives NaN in the affected outputs; extra output slots are NaN.
    pub fn eval<S: Scalar>(&self, x: &[S], p: &[S], out_f: &mut [S], out_aux: &mut [S]) {
        // The error has already filled the outputs with NaN.
        let _ = self.try_eval(x, p, out_f, out_aux);
    }

    /// [`Interp::eval`], but a call of a recursive function that would make more than
    /// [`MAX_ACTIVE_CALLS`] of them active at once is an error ([`EvalError::Depth`]), as
    /// is a stack of the heap machine that cannot grow ([`EvalError::OutOfMemory`]). On
    /// an error every output is NaN.
    pub fn try_eval<S: Scalar>(
        &self,
        x: &[S],
        p: &[S],
        out_f: &mut [S],
        out_aux: &mut [S],
    ) -> Result<(), EvalError> {
        self.try_eval_capped(x, p, out_f, out_aux, MAX_ACTIVE_CALLS)
    }

    fn try_eval_capped<S: Scalar>(
        &self,
        x: &[S],
        p: &[S],
        out_f: &mut [S],
        out_aux: &mut [S],
        cap: usize,
    ) -> Result<(), EvalError> {
        let nan = S::nan();
        if x.len() < self.n || p.len() <= self.n_p {
            out_f.fill(nan);
            out_aux.fill(nan);
            return Ok(());
        }
        if self.has_recursive {
            let r = Machine::new(self, x, p, cap).run_all(out_f, out_aux);
            if r.is_err() {
                out_f.fill(nan);
                out_aux.fill(nan);
            }
            return r;
        }
        let mut cx = Ctx {
            it: self,
            x,
            p,
            frames: Vec::new(),
            spine: Vec::new(),
            cache: Vec::new(),
            visiting: Vec::new(),
            depth: 0,
            max_depth: depth_limit::<S>(),
            failed: false,
        };
        for (i, o) in out_f.iter_mut().enumerate() {
            *o = match self.f.get(i) {
                Some(&e) => cx.ev(e).0,
                None => nan,
            };
        }
        for (i, o) in out_aux.iter_mut().enumerate() {
            *o = match self.aux.get(i) {
                Some(&e) => cx.ev(e).0,
                None => nan,
            };
        }
        if cx.failed {
            NESTING_CUT.set(Some(cx.max_depth));
            out_f.fill(nan);
            out_aux.fill(nan);
        }
        Ok(())
    }
}

/// A value and whether it is a compile-time constant. The lowering folds constant
/// subtrees, and its `^` rule looks at the folded exponent, so the walker tracks the same.
type V<S> = (S, bool);

struct Ctx<'a, S: Scalar> {
    it: &'a Interp,
    x: &'a [S],
    p: &'a [S],
    /// The arguments of the calls that are open, the innermost last.
    frames: Vec<Vec<V<S>>>,
    /// The operators and right operands of the chains being walked.
    spine: Vec<(BinaryOp, u32)>,
    /// Fixed and derived quantities, evaluated once per call in the global scope. Empty
    /// until the first of them is read, as `visiting`, one bit for each.
    cache: Vec<Option<V<S>>>,
    visiting: Vec<u64>,
    depth: usize,
    max_depth: usize,
    failed: bool,
}

/// The cached value of the fixed quantity `id`, or whether its formula is being walked: the
/// first time `Ok(None)`, and `Err` when it reads itself.
fn open_named<V: Copy>(
    cache: &mut Vec<Option<V>>,
    visiting: &mut Vec<u64>,
    count: usize,
    id: usize,
) -> Result<Option<V>, ()> {
    if cache.is_empty() {
        cache.resize(count, None);
        visiting.resize(count.div_ceil(64), 0);
    }
    if let Some(v) = cache.get(id).copied().flatten() {
        return Ok(Some(v));
    }
    let bit = 1u64 << (id % 64);
    match visiting.get_mut(id / 64) {
        Some(w) if *w & bit == 0 => {
            *w |= bit;
            Ok(None)
        }
        _ => Err(()),
    }
}

/// Keeps the value of the fixed quantity `id`, whose formula is done.
fn close_named<V>(cache: &mut [Option<V>], visiting: &mut [u64], id: usize, v: V) {
    if let Some(w) = visiting.get_mut(id / 64) {
        *w &= !(1u64 << (id % 64));
    }
    if let Some(c) = cache.get_mut(id) {
        *c = Some(v);
    }
}

fn b2f(b: bool) -> f64 {
    if b { 1.0 } else { 0.0 }
}

fn small_int(v: f64) -> Option<i32> {
    (v.fract() == 0.0 && v.abs() <= 16.0).then_some(v as i32)
}

impl<'a, S: Scalar> Ctx<'a, S> {
    fn nan() -> V<S> {
        (S::nan(), true)
    }

    fn ev(&mut self, e: u32) -> V<S> {
        if self.depth >= self.max_depth {
            self.failed = true;
            return Self::nan();
        }
        self.depth += 1;
        let r = self.ev_inner(e);
        self.depth -= 1;
        r
    }

    fn ev_inner(&mut self, e: u32) -> V<S> {
        let it = self.it;
        match it.node(e) {
            Node::Num(value) => (S::from_f64(value), true),
            Node::State(i) => (self.x.get(i as usize).copied().unwrap_or(S::nan()), false),
            Node::Param(j) => (self.p.get(j as usize).copied().unwrap_or(S::nan()), false),
            Node::Formal(k) => self
                .frames
                .last()
                .and_then(|args| args.get(k as usize))
                .copied()
                .unwrap_or_else(Self::nan),
            Node::Named(id) => self.named(id),
            Node::Nan => Self::nan(),
            Node::Unary(op, operand) => self.unary(op, operand),
            Node::Binary(op, lhs, rhs) => match it.node(lhs) {
                Node::Binary(..) => self.chain(e),
                _ => self.binary(op, lhs, rhs),
            },
            Node::If(cond, then, else_) => {
                let (c, cc) = self.ev(cond);
                let (v, vc) = if c.value() != 0.0 {
                    self.ev(then)
                } else {
                    self.ev(else_)
                };
                (v, cc && vc)
            }
            Node::Call(func, first) => self.call(func, first),
            Node::Table(id, a) => {
                let (x, c) = self.ev(a);
                let data = it.tables.get(id as usize).map(Vec::as_slice);
                (x.table(data.unwrap_or(&[])), c)
            }
            Node::Builtin1(f, a) => {
                let (x, c) = self.ev(a);
                match call1(f, x) {
                    Some(r) => (r, c),
                    None => Self::nan(),
                }
            }
            Node::Builtin2(f, a, b) => {
                let (x, ca) = self.ev(a);
                let (y, cb) = self.ev(b);
                match call2(f, x, y) {
                    Some(r) => (r, ca && cb),
                    None => Self::nan(),
                }
            }
        }
    }

    #[inline(never)]
    fn unary(&mut self, op: UnaryOp, operand: u32) -> V<S> {
        let (a, c) = self.ev(operand);
        match op {
            UnaryOp::Neg => (-a, c),
            UnaryOp::Not => (S::from_f64(b2f(a.value() == 0.0)), c),
        }
    }

    #[inline(never)]
    fn binary(&mut self, op: BinaryOp, l: u32, r: u32) -> V<S> {
        let (a, ca) = self.ev(l);
        let (b, cb) = self.ev(r);
        (binary_value(op, a, b, cb), ca && cb)
    }

    /// A left chain such as `a+b-c`, in a loop, so that its length costs no depth. The
    /// operands are evaluated from the left, in the order of the recursion.
    #[inline(never)]
    fn chain(&mut self, e: u32) -> V<S> {
        let it = self.it;
        let base = self.spine.len();
        let mut left = e;
        while let Node::Binary(op, lhs, rhs) = it.node(left) {
            self.spine.push((op, rhs));
            left = lhs;
        }
        let (mut a, mut ca) = self.ev(left);
        while self.spine.len() > base
            && let Some((op, rhs)) = self.spine.pop()
        {
            let (b, cb) = self.ev(rhs);
            a = binary_value(op, a, b, cb);
            ca &= cb;
        }
        (a, ca)
    }

    /// A fixed quantity or derived parameter, evaluated in the global scope.
    #[inline(never)]
    fn named(&mut self, id: u32) -> V<S> {
        let it = self.it;
        let id = id as usize;
        match open_named(&mut self.cache, &mut self.visiting, it.named.len(), id) {
            Ok(Some(v)) => return v,
            Ok(None) => {}
            Err(()) => return Self::nan(),
        }
        let Some(&rhs) = it.named.get(id) else {
            return Self::nan();
        };
        let saved = std::mem::take(&mut self.frames);
        let v = self.ev(rhs);
        self.frames = saved;
        close_named(&mut self.cache, &mut self.visiting, id, v);
        v
    }

    #[inline(never)]
    fn call(&mut self, func: u32, first: u32) -> V<S> {
        let it = self.it;
        let Some(def) = it.funcs.get(func as usize) else {
            return Self::nan();
        };
        let vals: Vec<V<S>> = it
            .call_args(first, def)
            .iter()
            .map(|&a| self.ev(a))
            .collect();
        if self.frames.len() >= self.max_depth {
            self.failed = true;
            return Self::nan();
        }
        self.frames.push(vals);
        let v = self.ev(def.body);
        self.frames.pop();
        v
    }
}

// ---------------------------------------------------------------------------

/// A pending step of the heap machine. Each one runs on the values that the steps pushed
/// after it left on the value stack.
#[derive(Clone, Copy)]
enum Task {
    /// Push the value of a node.
    Eval(u32),
    Unary(UnaryOp),
    Binary(BinaryOp),
    /// The condition is on top: evaluate one arm, then join.
    Pick(u32, u32),
    /// The arm is on top; the flag is the constness of the condition.
    Join(bool),
    /// The arguments are the top values, as many as the formals: open a frame over them.
    Enter(u32),
    /// The body is on top: close the frame and drop its arguments.
    Leave,
    Table(u32),
    Builtin1(Builtin1),
    Builtin2(Builtin2),
    /// A fixed quantity or derived parameter is on top: close its scope and cache it.
    Named(u32),
}

/// A frame of a user function over the value stack, or (with `def` empty) the global
/// scope of a fixed quantity.
#[derive(Clone, Copy)]
struct MFrame<'a> {
    def: Option<&'a FuncDef>,
    /// Index of the first argument on the value stack.
    base: usize,
}

#[cfg(test)]
thread_local! {
    /// Test hook: the next growth of a machine stack fails as if memory ran out.
    static FAIL_GROW: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

#[cfg(test)]
pub(crate) fn fail_next_grow() {
    FAIL_GROW.with(|f| f.set(true));
}

/// Pushes onto a machine stack; growth goes through `try_reserve`, so running out of
/// memory is an error and never an abort.
fn push<T>(v: &mut Vec<T>, x: T) -> Result<(), EvalError> {
    if v.len() == v.capacity() {
        #[cfg(test)]
        if FAIL_GROW.with(|f| f.replace(false)) {
            return Err(EvalError::OutOfMemory);
        }
        v.try_reserve(1).map_err(|_| EvalError::OutOfMemory)?;
    }
    v.push(x);
    Ok(())
}

/// The walker of [`Ctx`] with its recursion moved onto heap stacks: a task stack, a value
/// stack and a frame stack. It computes the same values and constness in the same order,
/// for models with a recursive function. Only frames of recursive functions count toward
/// the cap; a non-recursive call chain is bounded by the number of functions.
struct Machine<'a, S: Scalar> {
    it: &'a Interp,
    x: &'a [S],
    p: &'a [S],
    tasks: Vec<Task>,
    vals: Vec<V<S>>,
    frames: Vec<MFrame<'a>>,
    cache: Vec<Option<V<S>>>,
    visiting: Vec<u64>,
    /// Frames of recursive functions open now.
    active: usize,
    cap: usize,
    /// Calls of recursive functions made, which says when to read the cancel flag.
    polled: u64,
}

impl<'a, S: Scalar> Machine<'a, S> {
    fn new(it: &'a Interp, x: &'a [S], p: &'a [S], cap: usize) -> Self {
        Machine {
            it,
            x,
            p,
            tasks: Vec::new(),
            vals: Vec::new(),
            frames: Vec::new(),
            cache: Vec::new(),
            visiting: Vec::new(),
            active: 0,
            cap,
            polled: 0,
        }
    }

    fn run_all(&mut self, out_f: &mut [S], out_aux: &mut [S]) -> Result<(), EvalError> {
        let it = self.it;
        for (i, o) in out_f.iter_mut().enumerate() {
            *o = match it.f.get(i) {
                Some(&e) => self.value(e)?,
                None => S::nan(),
            };
        }
        for (i, o) in out_aux.iter_mut().enumerate() {
            *o = match it.aux.get(i) {
                Some(&e) => self.value(e)?,
                None => S::nan(),
            };
        }
        Ok(())
    }

    /// The value of one top-level formula.
    fn value(&mut self, e: u32) -> Result<S, EvalError> {
        push(&mut self.tasks, Task::Eval(e))?;
        while let Some(t) = self.tasks.pop() {
            self.step(t)?;
        }
        let v = self.vals.pop().map_or(S::nan(), |v| v.0);
        self.vals.clear();
        Ok(v)
    }

    fn pop(&mut self) -> V<S> {
        self.vals.pop().unwrap_or((S::nan(), true))
    }

    fn put(&mut self, v: V<S>) -> Result<(), EvalError> {
        push(&mut self.vals, v)
    }

    fn task(&mut self, t: Task) -> Result<(), EvalError> {
        push(&mut self.tasks, t)
    }

    fn nan(&mut self) -> Result<(), EvalError> {
        self.put((S::nan(), true))
    }

    fn step(&mut self, t: Task) -> Result<(), EvalError> {
        match t {
            Task::Eval(e) => self.eval(e),
            Task::Unary(op) => {
                let (a, c) = self.pop();
                self.put(match op {
                    UnaryOp::Neg => (-a, c),
                    UnaryOp::Not => (S::from_f64(b2f(a.value() == 0.0)), c),
                })
            }
            Task::Binary(op) => {
                let (b, cb) = self.pop();
                let (a, ca) = self.pop();
                self.put((binary_value(op, a, b, cb), ca && cb))
            }
            Task::Pick(then, else_) => {
                let (c, cc) = self.pop();
                self.task(Task::Join(cc))?;
                self.task(Task::Eval(if c.value() != 0.0 { then } else { else_ }))
            }
            Task::Join(cc) => {
                let (v, vc) = self.pop();
                self.put((v, cc && vc))
            }
            Task::Enter(func) => {
                let Some(def) = self.it.funcs.get(func as usize) else {
                    return self.nan();
                };
                if def.recursive {
                    if self.active >= self.cap {
                        return Err(EvalError::Depth {
                            func: def.name.clone(),
                            cap: self.cap,
                        });
                    }
                    self.active += 1;
                    poll_calls(&mut self.polled, &def.name)?;
                }
                let base = self.vals.len().saturating_sub(def.arity);
                if def.recursive {
                    // The DAG reads a formal of a recursive body as the leaf `Arg(k)`,
                    // which is never a constant, so `x^e` there is `pow` even when the
                    // caller passes 7. Clearing the flag keeps the bits of the DAG.
                    for a in self.vals.get_mut(base..).into_iter().flatten() {
                        a.1 = false;
                    }
                }
                push(
                    &mut self.frames,
                    MFrame {
                        def: Some(def),
                        base,
                    },
                )?;
                self.task(Task::Leave)?;
                self.task(Task::Eval(def.body))
            }
            Task::Leave => {
                let mut v = self.pop();
                if let Some(fr) = self.frames.pop() {
                    if fr.def.is_some_and(|d| d.recursive) {
                        self.active -= 1;
                        // A call node of the DAG is never folded, so its value is not a
                        // constant even when every argument is.
                        v.1 = false;
                    }
                    self.vals.truncate(fr.base);
                }
                self.put(v)
            }
            Task::Table(id) => {
                let (x, c) = self.pop();
                let data = self.it.tables.get(id as usize).map(Vec::as_slice);
                self.put((x.table(data.unwrap_or(&[])), c))
            }
            Task::Builtin1(f) => {
                let (x, c) = self.pop();
                match call1(f, x) {
                    Some(r) => self.put((r, c)),
                    None => self.nan(),
                }
            }
            Task::Builtin2(f) => {
                let (y, cb) = self.pop();
                let (x, ca) = self.pop();
                match call2(f, x, y) {
                    Some(r) => self.put((r, ca && cb)),
                    None => self.nan(),
                }
            }
            Task::Named(id) => {
                let v = self.pop();
                self.frames.pop();
                close_named(&mut self.cache, &mut self.visiting, id as usize, v);
                self.put(v)
            }
        }
    }

    fn eval(&mut self, e: u32) -> Result<(), EvalError> {
        let it = self.it;
        match it.node(e) {
            Node::Num(value) => self.put((S::from_f64(value), true)),
            Node::State(i) => {
                let x = self.x.get(i as usize).copied().unwrap_or(S::nan());
                self.put((x, false))
            }
            Node::Param(j) => {
                let p = self.p.get(j as usize).copied().unwrap_or(S::nan());
                self.put((p, false))
            }
            Node::Formal(k) => {
                let v = self
                    .frames
                    .last()
                    .and_then(|fr| self.vals.get(fr.base + k as usize))
                    .copied()
                    .unwrap_or((S::nan(), true));
                self.put(v)
            }
            Node::Named(id) => self.named(id),
            Node::Nan => self.nan(),
            Node::Unary(op, operand) => {
                self.task(Task::Unary(op))?;
                self.task(Task::Eval(operand))
            }
            Node::Binary(op, lhs, rhs) => {
                self.task(Task::Binary(op))?;
                self.task(Task::Eval(rhs))?;
                self.task(Task::Eval(lhs))
            }
            Node::If(cond, then, else_) => {
                self.task(Task::Pick(then, else_))?;
                self.task(Task::Eval(cond))
            }
            Node::Call(func, first) => {
                let Some(def) = it.funcs.get(func as usize) else {
                    return self.nan();
                };
                self.task(Task::Enter(func))?;
                for &a in it.call_args(first, def).iter().rev() {
                    self.task(Task::Eval(a))?;
                }
                Ok(())
            }
            Node::Table(id, a) => {
                self.task(Task::Table(id))?;
                self.task(Task::Eval(a))
            }
            Node::Builtin1(f, a) => {
                self.task(Task::Builtin1(f))?;
                self.task(Task::Eval(a))
            }
            Node::Builtin2(f, a, b) => {
                self.task(Task::Builtin2(f))?;
                self.task(Task::Eval(b))?;
                self.task(Task::Eval(a))
            }
        }
    }

    fn named(&mut self, id: u32) -> Result<(), EvalError> {
        let it = self.it;
        match open_named(
            &mut self.cache,
            &mut self.visiting,
            it.named.len(),
            id as usize,
        ) {
            Ok(Some(v)) => return self.put(v),
            Ok(None) => {}
            Err(()) => return self.nan(),
        }
        let Some(&rhs) = it.named.get(id as usize) else {
            return self.nan();
        };
        // A scope frame with no formals: the quantity sees only global names.
        let base = self.vals.len();
        push(&mut self.frames, MFrame { def: None, base })?;
        self.task(Task::Named(id))?;
        self.task(Task::Eval(rhs))
    }
}

/// The value of a binary operator, shared by the walker and the machine.
fn binary_value<S: Scalar>(op: BinaryOp, a: S, b: S, cb: bool) -> S {
    let (x, y) = (a.value(), b.value());
    let flag = |t: bool| S::from_f64(b2f(t));
    match op {
        BinaryOp::Add => a + b,
        BinaryOp::Sub => a - b,
        BinaryOp::Mul => a * b,
        BinaryOp::Div => a / b,
        BinaryOp::Pow | BinaryOp::StarStar => match small_int(y) {
            Some(n) if cb => a.powi(n),
            _ => a.pow(b),
        },
        BinaryOp::Lt => flag(x < y),
        BinaryOp::Gt => flag(x > y),
        BinaryOp::Le => flag(x <= y),
        BinaryOp::Ge => flag(x >= y),
        BinaryOp::Eq => flag(x == y),
        BinaryOp::And => flag(x != 0.0 && y != 0.0),
        BinaryOp::Or => flag(x != 0.0 || y != 0.0),
    }
}

fn call1<S: Scalar>(f: Builtin1, x: S) -> Option<S> {
    Some(match f {
        Builtin1::Sin => x.sin(),
        Builtin1::Cos => x.cos(),
        Builtin1::Tan => x.tan(),
        Builtin1::Asin => x.asin(),
        Builtin1::Acos => x.acos(),
        Builtin1::Atan => x.atan(),
        Builtin1::Sinh => x.sinh(),
        Builtin1::Cosh => x.cosh(),
        Builtin1::Tanh => x.tanh(),
        Builtin1::Exp => x.exp(),
        Builtin1::Ln => x.ln(),
        Builtin1::Log10 => x.log10(),
        Builtin1::Sqrt => x.sqrt(),
        Builtin1::Abs => x.abs(),
        Builtin1::Erf => x.erf(),
        Builtin1::Erfc => x.erfc(),
        Builtin1::Lgamma => x.lgamma(),
        Builtin1::Floor => x.floor(),
        Builtin1::Ceil => x.ceil(),
        Builtin1::Heav => x.heav(),
        Builtin1::Sign => x.sign(),
        Builtin1::Unknown => return None,
    })
}

fn call2<S: Scalar>(f: Builtin2, x: S, y: S) -> Option<S> {
    Some(match f {
        Builtin2::Atan2 => x.atan2(y),
        Builtin2::Mod => x.modulo(y),
        Builtin2::Min => x.min(y),
        Builtin2::Max => x.max(y),
        Builtin2::BesselJ => x.besselj(y),
        Builtin2::BesselY => x.bessely(y),
        Builtin2::BesselI => x.besseli(y),
        Builtin2::BesselIs => x.besselis(y),
        Builtin2::Unknown => return None,
    })
}

// ---------------------------------------------------------------------------

/// The f64 evaluator for every [`EntryKind`]: values from `Interp` over `f64`, Jacobian
/// columns from `Dual<f64>` and directional derivatives from nested duals (up to five
/// slots). It is the evaluator for hosts without a JIT.
///
/// It walks the expanded tree, so its cost follows the tree size, not the DAG. Lowering
/// reuses the expansion of a user function called with the same argument nodes (SPEC
/// 8aj-1), so a model whose tree has 2^40 leaves can lower to a few hundred nodes; the JIT
/// and the C emitter cost the DAG, this evaluator costs the tree. The callers that build it
/// for a user model refuse the model first when `IrModel::check_interpretable` fails, that
/// is when its expanded work is over `MAX_INLINE_WORK` (owner-approved 2026-12-11); `Fallback::new`
/// itself does not check.
pub struct Fallback {
    interp: Arc<Interp>,
    n: usize,
    n_p: usize,
    n_aux: usize,
}

impl Fallback {
    pub fn new(model: &Model, info: &ModelInfo, ir: &IrModel) -> Self {
        Self::from_interp(Interp::new(model, info, ir))
    }

    pub fn from_interp(interp: Interp) -> Self {
        Self::shared(Arc::new(interp))
    }

    /// A fallback that walks `interp` and shares it with every other holder of the `Arc`,
    /// so that several evaluators of one model keep one copy of its formulas.
    pub fn shared(interp: Arc<Interp>) -> Self {
        Fallback {
            n: interp.n(),
            n_p: interp.n_p(),
            n_aux: interp.n_aux(),
            interp,
        }
    }

    /// Evaluates one entry. Inputs and outputs follow the contract in [`crate::entry`].
    /// A wrong input length, a bad slot count or an error of [`Fallback::try_eval`] fills
    /// the outputs with NaN.
    pub fn eval(&self, kind: &EntryKind, x: &[f64], p: &[f64], v: &[f64], out: &mut [f64]) {
        // The error has already filled the outputs with NaN.
        let _ = self.try_eval(kind, x, p, v, out);
    }

    /// [`Fallback::eval`], but the errors of [`Interp::try_eval`] (the cap on active
    /// calls of recursive functions, and memory) are returned. On an error every output
    /// is NaN.
    pub fn try_eval(
        &self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EvalError> {
        let r = self.try_eval_inner(kind, x, p, v, out);
        if r.is_err() {
            out.fill(f64::NAN);
        }
        r
    }

    fn try_eval_inner(
        &self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EvalError> {
        if x.len() < self.n || p.len() <= self.n_p {
            out.fill(f64::NAN);
            return Ok(());
        }
        match kind {
            EntryKind::F => {
                let mut aux = vec![0.0; self.n_aux];
                let mut f = vec![0.0; self.n];
                self.interp.try_eval(x, p, &mut f, &mut aux)?;
                copy_out(out, &f);
                Ok(())
            }
            EntryKind::Aux => {
                let mut aux = vec![0.0; self.n_aux];
                let mut f = vec![0.0; self.n];
                self.interp.try_eval(x, p, &mut f, &mut aux)?;
                copy_out(out, &aux);
                Ok(())
            }
            EntryKind::JacU => self.jac(x, p, out, 0..self.n, true),
            EntryKind::JacP => self.jac(x, p, out, 0..self.n_p, false),
            EntryKind::Dir(slots) => match slots.len() {
                1 => self.dir::<Dual<f64>>(slots, x, p, v, out),
                2 => self.dir::<Dual<Dual<f64>>>(slots, x, p, v, out),
                3 => self.dir::<Dual<Dual<Dual<f64>>>>(slots, x, p, v, out),
                4 => self.dir::<Dual<Dual<Dual<Dual<f64>>>>>(slots, x, p, v, out),
                5 => self.dir::<Dual<Dual<Dual<Dual<Dual<f64>>>>>>(slots, x, p, v, out),
                _ => {
                    out.fill(f64::NAN);
                    Ok(())
                }
            },
        }
    }

    /// The columns `cols` of the Jacobian with respect to the parameters, `n` values each in
    /// the order of `cols`, from one pass per column, so the bits of a column are those of
    /// the same column of the `JacP` entry. A column out of range, or a wrong input length,
    /// fills `out` with NaN. On an error every output is NaN.
    pub fn try_jac_p_cols(
        &self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        out: &mut [f64],
    ) -> Result<(), EvalError> {
        if x.len() < self.n
            || p.len() <= self.n_p
            || out.len() != self.n * cols.len()
            || cols.iter().any(|&c| c >= self.n_p)
        {
            out.fill(f64::NAN);
            return Ok(());
        }
        let r = self.jac(x, p, out, cols.iter().copied(), false);
        if r.is_err() {
            out.fill(f64::NAN);
        }
        r
    }

    /// Columns of the Jacobian with respect to the states (`wrt_u`) or the parameters:
    /// column `cols[k]` goes to the k-th block of `n` values of `out`.
    fn jac(
        &self,
        x: &[f64],
        p: &[f64],
        out: &mut [f64],
        cols: impl Iterator<Item = usize>,
        wrt_u: bool,
    ) -> Result<(), EvalError> {
        out.fill(0.0);
        let c = |v: f64| Dual { re: v, eps: 0.0 };
        let mut xs: Vec<Dual<f64>> = x.iter().take(self.n).map(|&v| c(v)).collect();
        let mut ps: Vec<Dual<f64>> = p.iter().take(self.n_p + 1).map(|&v| c(v)).collect();
        let mut f = vec![c(0.0); self.n];
        let mut aux = vec![c(0.0); self.n_aux];
        for (k, j) in cols.enumerate() {
            let slot = if wrt_u { xs.get_mut(j) } else { ps.get_mut(j) };
            if let Some(s) = slot {
                s.eps = 1.0;
            }
            self.interp.try_eval(&xs, &ps, &mut f, &mut aux)?;
            let slot = if wrt_u { xs.get_mut(j) } else { ps.get_mut(j) };
            if let Some(s) = slot {
                s.eps = 0.0;
            }
            for (i, fi) in f.iter().enumerate() {
                if let Some(o) = out.get_mut(i + self.n * k) {
                    // `+ 0.0`: a zero derivative is +0, as in `eval::eval_entry`.
                    *o = fi.eps + 0.0;
                }
            }
        }
        Ok(())
    }

    fn dir<S: Nest>(
        &self,
        slots: &[Slot],
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EvalError> {
        let (n, n_p) = (self.n, self.n_p);
        let total: usize = slots.iter().map(|s| s.len(n, n_p)).sum();
        if v.len() < total {
            out.fill(f64::NAN);
            return Ok(());
        }
        // dirs[i][s]: component of slot s's direction along variable i (u, then p).
        let mut dirs = vec![[0.0f64; 5]; n + n_p];
        let mut off = 0;
        for (s, slot) in slots.iter().enumerate() {
            let (u_len, p_len) = match slot {
                Slot::U => (n, 0),
                Slot::P => (0, n_p),
                Slot::Full => (n, n_p),
            };
            for (i, d) in dirs.iter_mut().enumerate() {
                let pos = if i < n {
                    (u_len > 0).then_some(off + i)
                } else {
                    (p_len > 0).then_some(off + u_len + (i - n))
                };
                if let Some(q) = pos {
                    d[s] = v.get(q).copied().unwrap_or(f64::NAN);
                }
            }
            off += u_len + p_len;
        }
        let k = slots.len();
        let seed = |u: f64, i: usize| S::seed(u, dirs.get(i).map_or(&[][..], |d| &d[..k]));
        let xs: Vec<S> = x
            .iter()
            .take(n)
            .enumerate()
            .map(|(i, &u)| seed(u, i))
            .collect();
        let mut ps: Vec<S> = p
            .iter()
            .take(n_p)
            .enumerate()
            .map(|(j, &u)| seed(u, n + j))
            .collect();
        ps.push(S::seed(p.get(n_p).copied().unwrap_or(f64::NAN), &[]));
        let mut f = vec![S::from_f64(0.0); n];
        let mut aux = vec![S::from_f64(0.0); self.n_aux];
        self.interp.try_eval(&xs, &ps, &mut f, &mut aux)?;
        // `+ 0.0`: a zero derivative is +0, as in `eval::eval_entry`.
        let vals: Vec<f64> = f.iter().map(|fi| fi.top() + 0.0).collect();
        copy_out(out, &vals);
        Ok(())
    }
}

/// Copies `src` into `out`; extra `out` slots become NaN.
fn copy_out(out: &mut [f64], src: &[f64]) {
    for (i, o) in out.iter_mut().enumerate() {
        *o = src.get(i).copied().unwrap_or(f64::NAN);
    }
}

#[cfg(test)]
#[path = "interp_tests.rs"]
mod tests;

#[cfg(test)]
mod place_tests {
    use super::*;
    use crate::eval::eval_entry;
    use crate::lower::lower;
    use pc_ode::{Loaded, MapLoader, SourceMap, load};

    fn loaded(src: &str) -> Loaded {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        load(top, &mut map, &mut MapLoader::new())
    }

    fn bits(v: &[f64]) -> Vec<u64> {
        v.iter().map(|a| a.to_bits()).collect()
    }

    /// Every way a name can be read gives the bits of the lowered model: formals that hide a
    /// state, a parameter, `t` and `pi`, `argK`, numbers, fixed quantities that read each
    /// other and are read twice, tables, chains, and recursive calls on the heap machine.
    #[test]
    fn resolved_names_read_what_the_lowered_model_reads() {
        // One node for each node of a formula, so a large model stays small.
        assert!(std::mem::size_of::<Node>() <= 16);
        let common = "par a=1.5, b=-0.75, q=3\nnumber w=0.3\n\
             table tb % 5 0 4 t*t+a\n\
             !d=a*b+pi\nk=d*x+t\nm=k-d+k\n";
        let plain = "f(x,a,t,pi)=x*a-t+pi+arg2\ng(y)=f(y,y+1,b,w)*arg1+m\n\
             x'=g(y)+tb(x+2)-w+a-b+y*x/m+x^2+x^q+if(x>y)then(k)else(-m)+max(x,y)^3\n\
             y'=f(x,y,w,a)+besselj(2,x)+atan2(x,y)+mod(x,b)+sin(flr(y))+heav(x)*sign(y)+t\n\
             aux e=m+d+k\n";
        let recursive = "r(n,s)=if(n<=0)then(s+m)else(r(n-1,s*a+arg1))\n\
             x'=r(3,y)+r(0,x)+tb(x)+k\ny'=r(q,m)^2-x\naux e=r(2,d)\n";
        for body in [plain, recursive] {
            let l = loaded(&format!("{common}{body}done\n"));
            let mut ir = lower(&l.expanded, &l.info).unwrap_or_else(|e| panic!("{e:?}"));
            let it = Interp::new(&l.expanded, &l.info, &ir);
            let (f, aux) = (
                ir.entry(&EntryKind::F).unwrap(),
                ir.entry(&EntryKind::Aux).unwrap(),
            );
            for x in [[0.7, -0.2], [-1.25, 2.5], [-0.0, 0.0], [3.0, f64::NAN]] {
                let p = [1.5, -0.75, 3.0, 0.25];
                let (mut got_f, mut got_aux) = ([0.0; 2], [0.0; 1]);
                it.eval(&x, &p, &mut got_f, &mut got_aux);
                let (mut want_f, mut want_aux) = ([0.0; 2], [0.0; 1]);
                eval_entry(&ir.dag, &f, &x, &p, &[], &mut want_f);
                eval_entry(&ir.dag, &aux, &x, &p, &[], &mut want_aux);
                assert_eq!(bits(&got_f), bits(&want_f), "{body}{x:?}");
                assert_eq!(bits(&got_aux), bits(&want_aux), "{body}{x:?}");
            }
        }
    }

    /// Calls and names that no checked model has give NaN, on both walkers, and do not
    /// stop the other formulas. The formulas come from a tree with errors, the sizes from a
    /// good model of the same shape.
    #[test]
    fn what_cannot_be_read_is_nan() {
        let good = loaded("par a=1\nx'=a\ny'=a\nz'=a\nu'=a\nv'=a\ndone\n");
        let ir = lower(&good.expanded, &good.info).unwrap();
        for recursive in ["", "r(n)=if(n<=0)then(0)else(r(n-1))\n"] {
            let zero = if recursive.is_empty() { "0" } else { "r(2)" };
            let l = loaded(&format!(
                "par a=1\n{recursive}f(s)=s\ng=g+1\n\
                 x'=nothing+{zero}\ny'=f(a,a)\nz'=unknown(a)+unknown(a,a)\nu'=g\nv'=a+{zero}\n\
                 done\n"
            ));
            let it = Interp::new(&l.expanded, &l.info, &ir);
            let mut out = [0.0; 5];
            it.eval(&[1.0; 5], &[2.0, 0.0], &mut out, &mut []);
            assert!(out[..4].iter().all(|v| v.is_nan()), "{out:?}");
            assert_eq!(out[4], 2.0);
        }
    }
}
