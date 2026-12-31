//! The MATLAB functions the evaluator knows, and the ones it refuses by name.
//!
//! A function is translated only when `.ode` has an exact equivalent (the same value for the
//! same input, up to the rounding of the function itself). The others are refused with the
//! `.ode` form to write by hand.

use super::eval::{Frame, Interp, Sc, V, norm};
use super::parse::{Bi, Ex};
use crate::error::{ImportError, Kind, Result};
use crate::expr::{Expr, Op};

/// The translated names, for the message of an unknown function.
pub const SUPPORTED: &str = "sin cos tan asin acos atan atan2 sinh cosh tanh exp log log10 sqrt abs \
    sign floor ceil fix round min max power besselj bessely erf erfc gammaln double logical isnan \
    true false numel length size isempty zeros ones sum prod mean dot diff cumsum";

/// Calls that print, plot or stop the function.
pub const SIDE_EFFECTS: &[&str] = &[
    "disp", "display", "fprintf", "printf", "error", "warning", "assert", "tic", "toc", "plot",
    "figure", "drawnow", "input", "pause", "rand", "randn", "randi",
];

const UNARY: &[(&str, &str)] = &[
    ("sin", "sin"),
    ("cos", "cos"),
    ("tan", "tan"),
    ("asin", "asin"),
    ("acos", "acos"),
    ("atan", "atan"),
    ("sinh", "sinh"),
    ("cosh", "cosh"),
    ("tanh", "tanh"),
    ("exp", "exp"),
    ("sqrt", "sqrt"),
    ("abs", "abs"),
    ("sign", "sign"),
    ("erf", "erf"),
    ("erfc", "erfc"),
    ("log", "ln"),
    ("log10", "log10"),
    ("floor", "flr"),
    ("ceil", "ceil"),
    ("gammaln", "lgamma"),
];

const OTHERS: &[&str] = &[
    "atan2",
    "min",
    "max",
    "power",
    "besselj",
    "bessely",
    "fix",
    "round",
    "double",
    "logical",
    "isnan",
    "true",
    "false",
    "numel",
    "length",
    "size",
    "isempty",
    "ndims",
    "zeros",
    "ones",
    "sum",
    "prod",
    "mean",
    "dot",
    "diff",
    "cumsum",
    "mod",
    "rem",
    "hypot",
    "norm",
    "log1p",
    "expm1",
    "log2",
    "gamma",
    "linspace",
    "sec",
    "csc",
    "cot",
    "nthroot",
    "cbrt",
    "heaviside",
    "any",
    "all",
    "xor",
    "arrayfun",
    "cellfun",
    "feval",
    "fzero",
    "integral",
    "ode45",
    "pi",
    "eps",
];

pub fn is_builtin(name: &str) -> bool {
    UNARY.iter().any(|(m, _)| *m == name) || OTHERS.contains(&name) || SIDE_EFFECTS.contains(&name)
}

fn fold1(name: &str) -> Option<fn(f64) -> f64> {
    Some(match name {
        "abs" => f64::abs,
        "sqrt" => f64::sqrt,
        "floor" => f64::floor,
        "ceil" => f64::ceil,
        "sign" => |x| {
            if x > 0.0 {
                1.0
            } else if x < 0.0 {
                -1.0
            } else {
                x
            }
        },
        _ => return None,
    })
}

fn pick_min(x: f64, y: f64) -> f64 {
    if x < y { x } else { y }
}

fn pick_max(x: f64, y: f64) -> f64 {
    if x > y { x } else { y }
}

pub(super) fn call(
    it: &mut Interp<'_>,
    f: &mut Frame,
    ex: &Ex,
    name: &str,
    vals: Vec<V>,
    nargout: usize,
) -> Result<Vec<V>> {
    let at = ex.at;
    let argc = vals.len();
    let want = |n: usize, it: &Interp<'_>, f: &Frame| -> Result<()> {
        if argc == n {
            Ok(())
        } else {
            Err(it.frame_err(
                f,
                at,
                Kind::Mismatch,
                format!("`{name}` takes {n} argument(s) here, not {argc}"),
            ))
        }
    };
    if let Some((_, ode)) = UNARY.iter().find(|(m, _)| *m == name) {
        want(1, it, f)?;
        if name == "ceil" {
            it.warn("`ceil` is not accepted by XPPAUT 8.0 (PhaseCont accepts it)".to_string());
        }
        let v = vals.into_iter().next().unwrap_or(V::Empty);
        let fold = fold1(name);
        return Ok(vec![
            it.map1(f, at, v, &mut |it, f, s| it.call1(f, at, ode, s, fold))?,
        ]);
    }
    match name {
        "fix" | "round" => {
            want(1, it, f)?;
            let helper = if name == "fix" { "pc_fix" } else { "pc_round" };
            it.ensure_helper(f, at, helper)?;
            let v = vals.into_iter().next().unwrap_or(V::Empty);
            let fold: fn(f64) -> f64 = if name == "fix" { f64::trunc } else { f64::round };
            Ok(vec![it.map1(f, at, v, &mut |it, f, s| {
                let e = Expr::user_call(helper, vec![s.e.clone()], false).map_err(|e| it.locate(f, at, e))?;
                Ok(Sc {
                    e,
                    k: s.k.filter(|x| x.is_finite()).map(fold),
                    tn: s.tn.clone(),
                    lg: false,
                    un: false,
                })
            })?])
        }
        "double" => {
            want(1, it, f)?;
            let v = vals.into_iter().next().unwrap_or(V::Empty);
            Ok(vec![it.map1(f, at, v, &mut |_, _, s| Ok(Sc { lg: false, ..s.clone() }))?])
        }
        "logical" => {
            want(1, it, f)?;
            let v = vals.into_iter().next().unwrap_or(V::Empty);
            Ok(vec![it.map1(f, at, v, &mut |it, f, s| {
                let one = Sc::num(1.0)?;
                let r = it.scalar_bin(f, at, Bi::And, s, &one)?;
                Ok(Sc { lg: true, ..r })
            })?])
        }
        "isnan" => {
            want(1, it, f)?;
            let v = vals.into_iter().next().unwrap_or(V::Empty);
            Ok(vec![it.map1(f, at, v, &mut |it, f, s| {
                let eq = Expr::bin(Op::Eq, s.e.clone(), s.e.clone()).map_err(|e| it.locate(f, at, e))?;
                let e = Expr::logical_not(eq).map_err(|e| it.locate(f, at, e))?;
                Ok(Sc {
                    e,
                    k: s.k.map(|x| if x.is_nan() { 1.0 } else { 0.0 }),
                    tn: s.tn.clone(),
                    lg: true,
                    un: false,
                })
            })?])
        }
        "true" | "false" => {
            if argc != 0 {
                return Err(it.frame_err(f, at, Kind::Unsupported, format!("`{name}(n)` makes an array; only `{name}` is translated")));
            }
            Ok(vec![V::S(Sc::logical(name == "true")?)])
        }
        "pi" | "eps" => {
            if argc != 0 {
                return Err(it.frame_err(f, at, Kind::Unsupported, format!("`{name}(...)` is not translated")));
            }
            let v = if name == "pi" { std::f64::consts::PI } else { f64::EPSILON };
            Ok(vec![V::S(Sc::num(v)?)])
        }
        "atan2" => {
            want(2, it, f)?;
            two(it, f, at, vals, &mut |it, f, a, b| it.call2(f, at, "atan2", a, b, None))
        }
        "power" => {
            want(2, it, f)?;
            let mut v = vals.into_iter();
            let (a, b) = (v.next().unwrap_or(V::Empty), v.next().unwrap_or(V::Empty));
            Ok(vec![it.binop(f, at, Bi::EPow, a, b)?])
        }
        "min" | "max" => {
            let ode = name;
            let fold: fn(f64, f64) -> f64 = if name == "min" { pick_min } else { pick_max };
            match argc {
                1 => {
                    let (elems, _) = it.elems(f, at, vals.into_iter().next().unwrap_or(V::Empty))?;
                    let mut it_e = elems.into_iter();
                    let Some(mut acc) = it_e.next() else {
                        return Err(it.frame_err(f, at, Kind::Unsupported, format!("`{name}` of an empty vector is empty, which is not translated")));
                    };
                    for x in it_e {
                        acc = it.call2(f, at, ode, &acc, &x, Some(fold))?;
                    }
                    Ok(vec![V::S(acc)])
                }
                2 => two(it, f, at, vals, &mut |it, f, a, b| it.call2(f, at, ode, a, b, Some(fold))),
                _ => Err(it.frame_err(
                    f,
                    at,
                    Kind::Unsupported,
                    format!("`{name}` with {argc} arguments (a dimension or an option) is not translated; `{name}(a,b)` and `{name}(v)` are"),
                )),
            }
        }
        "besselj" | "bessely" => {
            want(2, it, f)?;
            let mut v = vals.into_iter();
            let (n, x) = (v.next().unwrap_or(V::Empty), v.next().unwrap_or(V::Empty));
            let nsc = it.sc(f, at, n)?;
            let order = it.whole(f, at, &nsc, &format!("the order of `{name}`"))?;
            let osc = Sc::num(order)?;
            Ok(vec![it.map1(f, at, x, &mut |it, f, s| it.call2(f, at, name, &osc, s, None))?])
        }
        "mod" | "rem" => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!(
                "`{name}` is not translated: the `.ode` `mod` differs from MATLAB's for a \
                 negative divisor"
            ),
        )),
        "numel" | "length" | "ndims" | "isempty" | "size" => size_like(it, f, at, name, vals, nargout),
        "zeros" | "ones" => zeros_ones(it, f, at, name, vals),
        "sum" | "prod" | "mean" => {
            want(1, it, f)?;
            let (e, _) = it.elems(f, at, vals.into_iter().next().unwrap_or(V::Empty))?;
            if name == "mean" && e.is_empty() {
                return Err(it.frame_err(
                    f,
                    at,
                    Kind::Unsupported,
                    "`mean` of an empty vector is NaN, which is not translated",
                ));
            }
            Ok(vec![V::S(reduce(it, f, at, name, e)?)])
        }
        "dot" => {
            want(2, it, f)?;
            let mut v = vals.into_iter();
            let (a, b) = (v.next().unwrap_or(V::Empty), v.next().unwrap_or(V::Empty));
            let (x, _) = it.elems(f, at, a)?;
            let (y, _) = it.elems(f, at, b)?;
            if x.len() != y.len() {
                return Err(it.frame_err(f, at, Kind::Mismatch, "`dot` needs two vectors of the same size"));
            }
            let mut terms = Vec::with_capacity(x.len());
            for (p, q) in x.iter().zip(&y) {
                terms.push(it.scalar_bin(f, at, Bi::Mul, p, q)?);
            }
            Ok(vec![V::S(reduce(it, f, at, "dot", terms)?)])
        }
        "diff" | "cumsum" => {
            want(1, it, f)?;
            let (e, row) = it.elems(f, at, vals.into_iter().next().unwrap_or(V::Empty))?;
            let mut out = Vec::new();
            if name == "diff" {
                for w in e.windows(2) {
                    out.push(it.scalar_bin(f, at, Bi::Sub, &w[1], &w[0])?);
                }
            } else {
                let mut acc: Option<Sc> = None;
                for x in e {
                    let n = match acc {
                        None => x,
                        Some(a) => it.scalar_bin(f, at, Bi::Add, &a, &x)?,
                    };
                    out.push(n.clone());
                    acc = Some(n);
                }
            }
            if out.is_empty() {
                return Ok(vec![V::Empty]);
            }
            Ok(vec![norm(out, row)])
        }
        "hypot" => Err(advice(it, f, at, name, "write `sqrt(a^2+b^2)` (the rounding differs from MATLAB's `hypot`)")),
        "norm" => Err(advice(it, f, at, name, "write `sqrt(sum(v.^2))` for the 2-norm (the rounding differs)")),
        "log1p" => Err(advice(it, f, at, name, "write `log(1+x)` (it loses accuracy for small x)")),
        "expm1" => Err(advice(it, f, at, name, "write `exp(x)-1` (it loses accuracy for small x)")),
        "log2" => Err(advice(it, f, at, name, "write `log(x)/log(2)` (the rounding differs)")),
        "gamma" => Err(advice(it, f, at, name, "write `exp(gammaln(x))` for positive x")),
        "linspace" | "sec" | "csc" | "cot" | "nthroot" | "cbrt" | "heaviside" => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!("`{name}` has no exact `.ode` form and is not translated"),
        )),
        "any" | "all" | "xor" => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!("`{name}` is not translated: how it treats NaN has not been checked against MATLAB; write the comparisons with `&` and `|`"),
        )),
        "arrayfun" | "cellfun" => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!("`{name}` calls a function handle per element; write a loop"),
        )),
        "feval" | "fzero" | "integral" | "ode45" => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!("`{name}` calls a function by handle or name at run time and is not translated"),
        )),
        n if SIDE_EFFECTS.contains(&n) => Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            side_effect_message(n),
        )),
        _ => Err(it.frame_err(f, at, Kind::Unsupported, format!("the function `{name}` is not translated"))),
    }
}

/// The refusal of a call to a name in [`SIDE_EFFECTS`].
pub(super) fn side_effect_message(n: &str) -> String {
    format!("`{n}` prints, plots, draws random numbers or stops the function; it is not translated")
}

fn advice(
    it: &Interp<'_>,
    f: &Frame,
    at: usize,
    name: &str,
    hint: &str,
) -> crate::error::ImportError {
    it.frame_err(
        f,
        at,
        Kind::Unsupported,
        format!("`{name}` has no exact `.ode` form; {hint}"),
    )
}

/// A function of two scalars applied to scalars or vectors element by element.
fn two(
    it: &mut Interp<'_>,
    f: &mut Frame,
    at: usize,
    vals: Vec<V>,
    g: &mut dyn FnMut(&mut Interp<'_>, &Frame, &Sc, &Sc) -> Result<Sc>,
) -> Result<Vec<V>> {
    let mut v = vals.into_iter();
    let a = v.next().unwrap_or(V::Empty);
    let b = v.next().unwrap_or(V::Empty);
    let a = it.as_vec(f, at, a)?;
    let b = it.as_vec(f, at, b)?;
    Ok(vec![match (a, b) {
        (V::S(x), V::S(y)) => V::S(g(it, f, &x, &y)?),
        (V::S(x), V::Vec(ys, r)) => V::Vec(
            map_all(it, f, &ys, &mut |it, f, y| g(it, f, &x, y))?.into(),
            r,
        ),
        (V::Vec(xs, r), V::S(y)) => V::Vec(
            map_all(it, f, &xs, &mut |it, f, x| g(it, f, x, &y))?.into(),
            r,
        ),
        (V::Vec(xs, rx), V::Vec(ys, ry)) => {
            if xs.len() != ys.len() || (rx != ry && xs.len() > 1) {
                return Err(it.frame_err(
                    f,
                    at,
                    Kind::Mismatch,
                    "the two vectors differ in size or orientation",
                ));
            }
            let mut out = Vec::with_capacity(xs.len());
            for (x, y) in xs.iter().zip(&ys) {
                out.push(g(it, f, x, y)?);
            }
            V::Vec(out.into(), rx)
        }
        (V::Empty, _) | (_, V::Empty) => V::Empty,
        _ => {
            return Err(it.frame_err(
                f,
                at,
                Kind::Unsupported,
                "this combination of values is not translated",
            ));
        }
    }])
}

fn map_all(
    it: &mut Interp<'_>,
    f: &Frame,
    xs: &[Sc],
    g: &mut dyn FnMut(&mut Interp<'_>, &Frame, &Sc) -> Result<Sc>,
) -> Result<Vec<Sc>> {
    let mut out = Vec::with_capacity(xs.len());
    for x in xs {
        out.push(g(it, f, x)?);
    }
    Ok(out)
}

fn reduce(it: &mut Interp<'_>, f: &Frame, at: usize, name: &str, e: Vec<Sc>) -> Result<Sc> {
    let n = e.len();
    let mut iter = e.into_iter();
    let first = match iter.next() {
        Some(x) => x,
        None => return Sc::num(if name == "prod" { 1.0 } else { 0.0 }),
    };
    let op = if name == "prod" { Bi::Mul } else { Bi::Add };
    let mut acc = first;
    for x in iter {
        acc = it
            .scalar_bin(f, at, op, &acc, &x)
            .map_err(|e| too_deep(e, name, n))?;
    }
    if name == "mean" {
        acc = it
            .scalar_bin(f, at, Bi::Div, &acc, &Sc::num(n as f64)?)
            .map_err(|e| too_deep(e, name, n))?;
    }
    Ok(acc)
}

/// Says which function built the formula that is too deep, and what to write instead: parts.
/// A `for` loop over one variable is no way out, since it stops at about 500 turns.
fn too_deep(mut e: ImportError, name: &str, n: usize) -> ImportError {
    if e.kind == Kind::TooLarge && e.message.contains("nested too deeply") {
        let verb = if name == "prod" { "multiplies" } else { "adds" };
        let parts = match name {
            "prod" => "prod(x(1:100)) * prod(x(101:200))",
            "dot" => "dot(x(1:100), y(1:100)) + dot(x(101:200), y(101:200))",
            "mean" => "(sum(x(1:100)) + sum(x(101:200))) / 200",
            _ => "sum(x(1:100)) + sum(x(101:200))",
        };
        e.message.push_str(&format!(
            ": `{name}` {verb} its {n} terms in one formula; write it in parts, for example `{parts}`"
        ));
    }
    e
}

fn size_like(
    it: &mut Interp<'_>,
    f: &mut Frame,
    at: usize,
    name: &str,
    vals: Vec<V>,
    nargout: usize,
) -> Result<Vec<V>> {
    let argc = vals.len();
    let mut v = vals.into_iter();
    let a = v.next().unwrap_or(V::Empty);
    let dim = v.next();
    let (r, c): (f64, f64) = match &a {
        V::State => {
            let n = it.n_states_req(f, at)?;
            (n as f64, 1.0)
        }
        V::Param => (it.input.params.len() as f64, 1.0),
        V::S(_) => (1.0, 1.0),
        V::Vec(e, true) => (1.0, e.len() as f64),
        V::Vec(e, false) => (e.len() as f64, 1.0),
        V::Empty => (0.0, 0.0),
        _ => {
            return Err(it.frame_err(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}` of a function handle is not translated"),
            ));
        }
    };
    let num = |x: f64| -> Result<V> { Ok(V::S(Sc::num(x)?)) };
    match name {
        "numel" => {
            if argc != 1 {
                return Err(it.frame_err(
                    f,
                    at,
                    Kind::Unsupported,
                    "`numel` with index arguments is not translated",
                ));
            }
            Ok(vec![num(r * c)?])
        }
        "length" => Ok(vec![num(if r == 0.0 || c == 0.0 {
            0.0
        } else {
            r.max(c)
        })?]),
        "ndims" => Ok(vec![num(2.0)?]),
        "isempty" => Ok(vec![V::S(Sc::logical(r == 0.0 || c == 0.0)?)]),
        _ => {
            if let Some(d) = dim {
                let dsc = it.sc(f, at, d)?;
                let k = it.whole(f, at, &dsc, "the dimension of `size`")?;
                return Ok(vec![num(match k as i64 {
                    1 => r,
                    2 => c,
                    _ => 1.0,
                })?]);
            }
            if nargout >= 2 {
                return Ok(vec![num(r)?, num(c)?]);
            }
            Ok(vec![V::Vec(vec![Sc::num(r)?, Sc::num(c)?].into(), true)])
        }
    }
}

fn zeros_ones(
    it: &mut Interp<'_>,
    f: &mut Frame,
    at: usize,
    name: &str,
    vals: Vec<V>,
) -> Result<Vec<V>> {
    // `zeros(size(x))`: one vector holds the sizes.
    let vals = match vals.as_slice() {
        [V::Vec(e, _)] if !e.is_empty() => e.iter().cloned().map(V::S).collect(),
        _ => vals,
    };
    let mut dims = Vec::new();
    for v in vals {
        let s = it.sc(f, at, v)?;
        let k = it.whole(f, at, &s, &format!("a size of `{name}`"))?;
        if k < 0.0 {
            return Err(it.frame_err(
                f,
                at,
                Kind::Mismatch,
                format!("a size of `{name}` is negative"),
            ));
        }
        dims.push(k as usize);
    }
    let (r, c) = match dims.as_slice() {
        [] => (1, 1),
        [n] => (*n, *n),
        [r, c] => (*r, *c),
        _ => {
            return Err(it.frame_err(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}` with three or more sizes makes an array that is not translated"),
            ));
        }
    };
    if r > 1 && c > 1 {
        return Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!("`{name}({r},{c})` is a {r} by {c} matrix; a matrix value is not translated (use a column `{name}(n,1)`)"),
        ));
    }
    let n = r * c;
    if n > 10_000 {
        return Err(it.frame_err(
            f,
            at,
            Kind::TooLarge,
            "a vector of more than 10000 elements",
        ));
    }
    if n == 0 && r == 0 && c > 0 {
        return Err(it.frame_err(
            f,
            at,
            Kind::Unsupported,
            format!(
                "`{name}({r},{c})` is an empty array with {c} column{}; a `for` loop runs once per \
                 column over it, and that is not translated",
                if c == 1 { "" } else { "s" }
            ),
        ));
    }
    if n == 0 {
        return Ok(vec![if r == 0 && c == 0 {
            V::Empty
        } else {
            V::Vec(Vec::new().into(), r == 0 && c != 0 || r == 1)
        }]);
    }
    let row = r == 1;
    let one = name == "ones";
    let mut e = Vec::with_capacity(n);
    for _ in 0..n {
        e.push(if one { Sc::num(1.0)? } else { Sc::unset()? });
    }
    Ok(vec![norm(e, row)])
}
