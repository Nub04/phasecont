//! Coefficients of a zero-Hopf or Hopf-Hopf point that are made of rounding (SPEC sections 8i
//! and 8j-2).
//!
//! A coefficient is `g = scale p (w_0 t_0 + w_1 t_1 + ...)`, a left null vector `p` times a
//! sum of forms `t_k`. Two tests look at its real part.
//!
//! - **Cancelled.** It is at most `CANCELLED` times `scale sum_i |p_i| sum_k |w_k t_k,i|`, the
//!   sizes of the terms that were added up. It then counts as 0.
//! - **Noisy.** It is zero to rounding (`normal::zero_to_rounding`) for the size of what made
//!   the terms, built as for `l1` in `lyap::coefficient_sized`: the forms on the moduli of the
//!   vectors, a component that is zero to rounding standing for the length of its vector,
//!   how far the rounding of `x` moves `B`, and a component of `p` that is zero to rounding
//!   standing for the length of `p`. This one only warns.

use super::lyap::{C, delta, norm2, solve};
use super::lyap2::{Ctx, add};
use super::roots::LinearDde;
use crate::error::EngineError;
use crate::normal::zero_to_rounding;

/// A coefficient of at most this fraction of the sum of the sizes of the terms that were
/// added up to it counts as 0.
const CANCELLED: f64 = 1e-10;

/// A sum of forms and, component by component, the sum of the moduli of what was added.
pub(super) struct Sum {
    pub(super) value: Vec<C>,
    size: Vec<f64>,
}

impl Sum {
    /// The one term of a coefficient.
    pub(super) fn of(term: &[C]) -> Sum {
        Sum {
            value: term.to_vec(),
            size: term.iter().map(|z| z.abs()).collect(),
        }
    }

    pub(super) fn new(n: usize) -> Sum {
        Sum {
            value: vec![C::ZERO; n],
            size: vec![0.0; n],
        }
    }

    pub(super) fn add(&mut self, w: f64, term: &[C]) {
        add(&mut self.value, w, term);
        for (s, t) in self.size.iter_mut().zip(term) {
            *s += w.abs() * t.abs();
        }
    }

    /// Whether the real part `g` of `scale p value` has cancelled out. False for `g = 0`,
    /// which needs no rule.
    pub(super) fn cancels(&self, g: f64, p: &[C], scale: f64) -> bool {
        let size: f64 = p.iter().zip(&self.size).map(|(p, s)| p.abs() * s).sum();
        let size = scale.abs() * size;
        g != 0.0 && size.is_finite() && g.abs() <= CANCELLED * size
    }
}

/// The sizes of the components of a vector: `a` their moduli, and `e` the same with every
/// component that is zero to rounding standing for the length of the vector.
pub(super) struct Mods {
    a: Vec<f64>,
    e: Vec<f64>,
}

impl Mods {
    pub(super) fn of(v: &[C]) -> Mods {
        let a: Vec<f64> = v.iter().map(|z| z.abs()).collect();
        let len = norm2(v);
        let e = a
            .iter()
            .map(|&x| if zero_to_rounding(x, len) { len } else { x })
            .collect();
        Mods { a, e }
    }
}

/// `v` as a direction without lags.
fn flat(cx: &Ctx, v: &[f64]) -> Vec<C> {
    let h: Vec<C> = v.iter().map(|&x| C::new(x, 0.0)).collect();
    cx.dir(&h, 0.0)
}

/// Adds to `out` the moduli of the form of `args`, two or three directions.
fn add_form(cx: &mut Ctx, args: &[&[C]], out: &mut [f64]) -> Result<(), EngineError> {
    let value = match args {
        [a, b] => cx.b(a, b)?,
        [a, b, c] => cx.c(a, b, c)?,
        _ => unreachable!("a form of two or three vectors"),
    };
    out.iter_mut().zip(&value).for_each(|(o, z)| *o += z.abs());
    Ok(())
}

/// The sizes of what made one form of `args`, where `u` holds the moduli of the point. First
/// the form of the moduli and, for `B`, how far the rounding of the point moves it. Second,
/// for each argument with a component that is zero to rounding, the form with that one off:
/// its error and that of `p` meet in the second order only, so only an accurate `p`
/// multiplies the second.
fn made(cx: &mut Ctx, args: &[&Mods], u: &[f64]) -> Result<[Vec<f64>; 2], EngineError> {
    let mut out = vec![0.0; u.len()];
    let mut beside = vec![0.0; u.len()];
    let plain: Vec<Vec<C>> = args.iter().map(|m| flat(cx, &m.a)).collect();
    let off: Vec<Option<Vec<C>>> = args
        .iter()
        .map(|m| (m.a != m.e).then(|| flat(cx, &m.e)))
        .collect();
    let mut of: Vec<&[C]> = plain.iter().map(Vec::as_slice).collect();
    add_form(cx, &of, &mut out)?;
    if let [a, b] = of[..] {
        let u = flat(cx, u);
        add_form(cx, &[a, b, &u], &mut out)?;
    }
    for (j, off) in off.iter().enumerate() {
        if let Some(off) = off {
            let kept = std::mem::replace(&mut of[j], off);
            add_form(cx, &of, &mut beside)?;
            of[j] = kept;
        }
    }
    Ok([out, beside])
}

/// The sizes of a solved vector `h = Delta(i sigma)^-1 B(y, z)`: its moduli, and those of what
/// the rounding of the right side leaves in it.
pub(super) fn solved(
    cx: &mut Ctx,
    lin: &LinearDde,
    sigma: f64,
    h: &[C],
    [y, z]: [&Mods; 2],
    u: &[f64],
) -> Result<Mods, EngineError> {
    let [clean, off] = made(cx, &[y, z], u)?;
    let rhs: Vec<C> = clean
        .iter()
        .zip(&off)
        .map(|(a, b)| C::new(a + b, 0.0))
        .collect();
    let left = solve(&delta(lin, sigma, 0), lin.dim, &rhs)?;
    let size: Vec<C> = h
        .iter()
        .zip(&left)
        .map(|(h, l)| C::new(h.abs() + l.abs(), 0.0))
        .collect();
    Ok(Mods::of(&size))
}

/// Whether the real part `g` of `scale p (w_0 t_0 + ...)` is zero to rounding, where `terms`
/// holds for each `t_k` its weight and the sizes of its arguments. False for `g = 0`.
pub(super) fn noisy(
    cx: &mut Ctx,
    u: &[f64],
    g: f64,
    p: &[C],
    scale: f64,
    terms: &[(f64, &[&Mods])],
) -> Result<bool, EngineError> {
    if g == 0.0 {
        return Ok(false);
    }
    let (mut clean, mut off) = (vec![0.0; p.len()], vec![0.0; p.len()]);
    for (w, args) in terms {
        let [a, b] = made(cx, args, u)?;
        clean.iter_mut().zip(a).for_each(|(s, m)| *s += w.abs() * m);
        off.iter_mut().zip(b).for_each(|(s, m)| *s += w.abs() * m);
    }
    let len = norm2(p);
    let size: f64 = p
        .iter()
        .zip(clean.iter().zip(&off))
        .map(|(p, (clean, off))| {
            let p = p.abs();
            let rounded = if zero_to_rounding(p, len) { len } else { p };
            clean * rounded + off * p
        })
        .sum();
    Ok(zero_to_rounding(g, scale.abs() * size))
}

/// The names of `bits`, from `names` by bit, as `a`, `a and b` or `a, b and c`, and whether
/// there are several.
fn list(bits: u8, names: &[&str]) -> Option<(String, bool)> {
    let named: Vec<&str> = names
        .iter()
        .enumerate()
        .filter(|(i, _)| bits >> i & 1 == 1)
        .map(|(_, n)| *n)
        .collect();
    let (last, rest) = named.split_last()?;
    Some(if rest.is_empty() {
        ((*last).to_string(), false)
    } else {
        (format!("{} and {last}", rest.join(", ")), true)
    })
}

/// The warnings for the coefficients that count as 0 (`cancelled`) and for those that are
/// only doubted (`doubted`), each a set of bits into `names`.
pub(super) fn words(cancelled: u8, doubted: u8, names: &[&str]) -> Vec<String> {
    let zero = list(cancelled, names).map(|(what, several)| {
        let (count, own) = if several {
            ("count", "their own values are")
        } else {
            ("counts", "its own value is")
        };
        format!(
            "{what} {count} as 0, being below 1e-10 of the terms added up: there is no value \
             that divides by 0 and no case; {own} what rounding leaves"
        )
    });
    let doubt = list(doubted, names).map(|(what, several)| {
        let (it, is) = if several {
            ("them", "they are")
        } else {
            ("it", "it is")
        };
        format!(
            "{what} may be nothing but rounding of the point and of the eigenvectors: what \
             follows from {it} is computed as usual, so rely on that only if {is} known not to \
             be 0"
        )
    });
    zero.into_iter().chain(doubt).collect()
}
