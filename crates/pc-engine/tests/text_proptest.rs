//! Item 8 of the model-file safety list, end to end (advisor ruling of 2026-12-05, not owner
//! approval): random statement lines go through loading, lowering and both evaluators. A text
//! that loads without errors builds or is refused without a panic, and when the JIT and the
//! f64 interpreter both build, their `F`, `JacU` and `JacP` agree at one point. The models
//! are plain, call a formula table (at a node, between nodes and outside its range, so
//! `JacU` checks the slope rule of both evaluators), or hold an array block.

mod common;

use common::ulp_dist;
use pc_engine::{EngineError, Evaluator, build_allowing_t};
use pc_ir::{EntryKind, Interp, Scalar};
use pc_ode::{MapLoader, Model, ModelInfo, Severity, SourceMap, load_expanded};
use proptest::prelude::*;
use std::cell::Cell;
use std::ops::{Add, Div, Mul, Neg, Sub};

thread_local! {
    /// Set when a value of [`Seen`] that is not finite is made.
    static SAW_NONFINITE: Cell<bool> = const { Cell::new(false) };
}

/// An `f64` for the interpreter that notes every value it makes that is not finite, so the
/// test can tell whether the literal walk met a NaN or an infinity on the way to its
/// outputs. Every operation is the `f64` one of `pc_ir::Scalar`, so the values are the
/// values of the f64 fallback.
#[derive(Clone, Copy, Debug)]
struct Seen(f64);

fn seen(v: f64) -> Seen {
    if !v.is_finite() {
        SAW_NONFINITE.with(|c| c.set(true));
    }
    Seen(v)
}

impl Add for Seen {
    type Output = Seen;
    fn add(self, o: Seen) -> Seen {
        seen(self.0 + o.0)
    }
}

impl Sub for Seen {
    type Output = Seen;
    fn sub(self, o: Seen) -> Seen {
        seen(self.0 - o.0)
    }
}

impl Mul for Seen {
    type Output = Seen;
    fn mul(self, o: Seen) -> Seen {
        seen(self.0 * o.0)
    }
}

impl Div for Seen {
    type Output = Seen;
    fn div(self, o: Seen) -> Seen {
        seen(self.0 / o.0)
    }
}

impl Neg for Seen {
    type Output = Seen;
    fn neg(self) -> Seen {
        seen(-self.0)
    }
}

/// Forwards unary methods of `Scalar` to the `f64` implementation.
macro_rules! unary {
    ($($f:ident),*) => {
        $(fn $f(self) -> Self { seen(<f64 as Scalar>::$f(self.0)) })*
    };
}

/// Forwards binary methods of `Scalar` to the `f64` implementation.
macro_rules! binary {
    ($($f:ident),*) => {
        $(fn $f(self, o: Self) -> Self { seen(<f64 as Scalar>::$f(self.0, o.0)) })*
    };
}

impl Scalar for Seen {
    fn from_f64(v: f64) -> Self {
        seen(v)
    }
    // Not noted: the walk calls `nan()` for the default of every `unwrap_or`, which Rust
    // evaluates even when the value is there. A NaN that reaches an operation is noted
    // there.
    fn nan() -> Self {
        Seen(f64::NAN)
    }
    fn value(self) -> f64 {
        self.0
    }
    fn is_zero(self) -> bool {
        <f64 as Scalar>::is_zero(self.0)
    }
    unary!(
        sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, exp, ln, log10, sqrt, abs, erf, erfc,
        lgamma, floor, ceil, heav, sign
    );
    binary!(
        atan2, pow, modulo, besselj, bessely, besseli, besselis, min, max
    );
    fn polygamma(self, m: u32) -> Self {
        seen(<f64 as Scalar>::polygamma(self.0, m))
    }
    fn powi(self, n: i32) -> Self {
        seen(<f64 as Scalar>::powi(self.0, n))
    }
    fn table(self, data: &[f64]) -> Self {
        seen(<f64 as Scalar>::table(self.0, data))
    }
    fn table_slope(self, data: &[f64]) -> Self {
        seen(<f64 as Scalar>::table_slope(self.0, data))
    }
}

/// Whether the literal walk of the interpreter makes a value that is not finite when it
/// evaluates the right sides and aux quantities at `x` and `p` (`p` ends with `t`). The
/// DAG folds a zero factor and `a - a` to +0 and so drops such a value (SPEC section 2;
/// `pc_ir::interp` says the two may then differ "on dead inf or NaN terms"). Behind a
/// comparison, `if`, `heav` or `max` the dropped NaN can turn into two finite values that
/// differ: in `if(f(1)*ln(w))then(x)else(y)` with `f(u)=u*u-1` and `w < 0` the DAG takes
/// the else branch and the interpreter the then branch. An error of the walk counts as
/// not seen, so the comparison stays strict.
fn walk_meets_nonfinite(model: &Model, info: &ModelInfo, x: &[f64], p: &[f64]) -> bool {
    let Ok(ir) = pc_ir::lower(model, info) else {
        return false;
    };
    let interp = Interp::new(model, info, &ir);
    let xs: Vec<Seen> = x.iter().map(|&v| Seen(v)).collect();
    let ps: Vec<Seen> = p.iter().map(|&v| Seen(v)).collect();
    let mut f = vec![Seen(0.0); interp.n()];
    let mut aux = vec![Seen(0.0); interp.n_aux()];
    SAW_NONFINITE.with(|c| c.set(false));
    let ok = interp.try_eval(&xs, &ps, &mut f, &mut aux).is_ok();
    ok && SAW_NONFINITE.with(Cell::get)
}

/// Heads of statements, as in the line generator of `pc-ode/tests/robust.rs`.
const HEADS: &[&str] = &[
    "x'=",
    "y'=",
    "par p=",
    "par p=1, q=",
    "aux a=",
    "init x=",
    "f(u)=",
    "g(u,v)=",
    "w=",
    "x[1..3]'=",
    "z[j]=",
    "number n=",
    "x(t+1)=",
    "@ total=",
    "table tb % 3 0 1 ",
    "global 1 x-1 {x=0}",
    "#include inc.ode",
    "wiener ",
    "set s {p=2}",
    "#",
];

/// Pieces of formulas, as in `pc-ode/tests/robust.rs`.
const BODY: &[&str] = &[
    "x", "y", "p", "q", "u", "v", "t", "j", "a", "n", "tb(", "f(", "g(", "1", "0.5", "1e309", "+",
    "-", "*", "/", "^", "(", ")", ",", "sin(", "besselj(", "delay(", "heav(", "[j]", "[j-1]",
    "if(", ")then(", ")else(", "<", "&", " ",
];

/// A line of the generator of `pc-ode/tests/robust.rs`: a head and up to 11 pieces.
fn line() -> impl Strategy<Value = String> {
    (
        prop::sample::select(HEADS),
        prop::collection::vec(prop::sample::select(BODY), 0..12),
    )
        .prop_map(|(head, body)| format!("{head}{}", body.concat()))
}

/// A well-formed formula over `leaves`, so that most texts load clean and reach the
/// evaluators, which the pieces alone rarely do.
fn formula(leaves: &'static [&'static str]) -> impl Strategy<Value = String> {
    let leaf = prop::sample::select(leaves).prop_map(str::to_owned);
    leaf.prop_recursive(4, 24, 3, |inner| {
        prop_oneof![
            (
                inner.clone(),
                prop::sample::select(&["+", "-", "*", "/", "^", "<"][..]),
                inner.clone()
            )
                .prop_map(|(a, op, b)| format!("({a}{op}{b})")),
            (
                prop::sample::select(&["sin", "exp", "ln", "sqrt", "abs", "heav", "atan"][..]),
                inner.clone()
            )
                .prop_map(|(f, a)| format!("{f}({a})")),
            (inner.clone(), inner.clone(), inner.clone())
                .prop_map(|(c, a, b)| format!("if({c})then({a})else({b})")),
            inner.clone().prop_map(|a| format!("f({a})")),
            (inner.clone(), inner.clone()).prop_map(|(a, b)| format!("max({a},{b})")),
        ]
    })
}

/// The names a formula of `w` reads, and those an equation reads.
const W_LEAVES: &[&str] = &["x", "y", "p", "q", "t", "1", "0.5", "2"];
const LEAVES: &[&str] = &["x", "y", "p", "q", "t", "1", "0.5", "2", "w"];

/// Kinds of the clean model: plain, one that calls a table, and one with an array block of
/// three more states.
#[derive(Clone, Copy, Debug)]
enum Kind {
    Plain,
    Table,
    Array,
}

/// Arguments of the table call. The table has nodes at 0, 0.25, 0.5, 0.75 and 1, and the
/// point of the test has x = 0.5 (a node) and y = 0.6 (between nodes), so these land on a
/// node, between nodes, at an end and outside the range; a formula lands anywhere.
const TABLE_ARGS: &[&str] = &[
    "x", "y", "x+0.25", "y-0.6", "2*y", "x-1", "0.5", "1", "-0.3",
];

/// A clean model of two equations, a fixed variable, a function and two parameters, in one of
/// the kinds above, with up to two lines of the `robust.rs` generator put in at random places.
fn text() -> impl Strategy<Value = String> {
    (
        prop::sample::select(&[Kind::Plain, Kind::Table, Kind::Array][..]),
        formula(W_LEAVES),
        formula(LEAVES),
        formula(LEAVES),
        prop_oneof![
            prop::sample::select(TABLE_ARGS).prop_map(str::to_owned),
            formula(LEAVES),
        ],
        prop::collection::vec((line(), any::<prop::sample::Index>()), 0..3),
    )
        .prop_map(|(kind, w, fx, fy, arg, extra)| {
            let mut lines = vec![
                "par p=1.5, q=-0.25".to_owned(),
                "f(u)=u*u-1".to_owned(),
                format!("w={w}"),
            ];
            match kind {
                Kind::Plain => {
                    lines.push(format!("x'={fx}"));
                    lines.push(format!("y'={fy}"));
                }
                Kind::Table => {
                    lines.push("table tb % 5 0 1 sin(3*t)+t*t".to_owned());
                    lines.push(format!("x'={fx}+tb({arg})"));
                    lines.push(format!("y'={fy}-tb(y)"));
                }
                Kind::Array => {
                    lines.push(format!("x'={fx}"));
                    lines.push(format!("y'={fy}"));
                    lines.push("z[1..3]'=-z[j]*x+w".to_owned());
                }
            }
            for (l, at) in extra {
                let k = at.index(lines.len() + 1);
                lines.insert(k, l);
            }
            lines.join("\n") + "\ndone\n"
        })
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(512))]
    #[test]
    fn a_clean_text_builds_or_is_refused_and_both_evaluators_agree(
        top in text(),
    ) {
        let mut map = SourceMap::new();
        let id = map.add("main.ode", top.clone());
        let loaded = load_expanded(id, &mut map, &mut MapLoader::new());
        if loaded.diagnostics.iter().any(|d| d.severity == Severity::Error) {
            return Ok(());
        }
        // A panic in lowering or in either evaluator fails the case.
        let jit = build_allowing_t(&loaded.expanded, &loaded.info, Evaluator::Jit);
        let fb = build_allowing_t(&loaded.expanded, &loaded.info, Evaluator::Fallback);
        let (Ok(mut jit), Ok(mut fb)) = (jit, fb) else {
            return Ok(());
        };
        let (n, n_p) = (jit.n(), jit.n_p());
        prop_assert_eq!((fb.n(), fb.n_p()), (n, n_p), "{}", top);
        let x: Vec<f64> = (0..n).map(|i| 0.5 + 0.1 * i as f64).collect();
        let mut p: Vec<f64> = (0..n_p).map(|i| 0.7 + 0.1 * i as f64).collect();
        p.push(0.3);
        // A dead NaN or infinity on the walk lets finite outputs differ (see
        // `walk_meets_nonfinite`); without one they must agree to 4 ulp.
        let dead = walk_meets_nonfinite(&loaded.expanded, &loaded.info, &x, &p);
        for (kind, len) in [
            (EntryKind::F, n),
            (EntryKind::JacU, n * n),
            (EntryKind::JacP, n * n_p),
        ] {
            let (mut a, mut b) = (vec![0.0; len], vec![0.0; len]);
            let ra = jit.eval(&kind, &x, &p, &[], &mut a);
            let rb = fb.eval(&kind, &x, &p, &[], &mut b);
            match (ra, rb) {
                (Ok(()), Ok(())) => {}
                // Both found a NaN or an infinity: `out` need not hold the same values.
                (Err(EngineError::NotFinite(_)), Err(EngineError::NotFinite(_))) => continue,
                // The DAG folds a zero factor to +0 and drops the NaN or infinity it
                // multiplied (SPEC section 2), which the interpreter keeps: in `f(1)*f(ln(w))`
                // with `f(u)=u*u-1`, the JIT gives 0 and the interpreter NaN. So an output
                // that is not finite in the interpreter may hold any value in the JIT, and
                // every output that is finite there is compared below. Folding never makes
                // a value non-finite, so a JIT that is not finite where the interpreter is
                // still fails.
                (Ok(()), Err(EngineError::NotFinite(_))) => {
                    for (i, (u, w)) in a.iter().zip(&b).enumerate() {
                        prop_assert!(
                            !w.is_finite() || u == w || ulp_dist(*u, *w) <= 4,
                            "{:?}[{}]: jit {:e}, fallback {:e}, for {:?}",
                            kind,
                            i,
                            u,
                            w,
                            top
                        );
                    }
                    continue;
                }
                (Err(EngineError::NotFinite(_)), Ok(())) => {
                    prop_assert!(false, "{:?}: one evaluator is finite: jit {:?}, fallback {:?}, for {:?}", kind, a, b, top);
                }
                // The interpreter may refuse work that the JIT runs.
                _ => return Ok(()),
            }
            for (i, (u, w)) in a.iter().zip(&b).enumerate() {
                prop_assert!(
                    u == w || ulp_dist(*u, *w) <= 4 || dead,
                    "{:?}[{}]: jit {:e}, fallback {:e}, for {:?}",
                    kind,
                    i,
                    u,
                    w,
                    top
                );
            }
        }
    }
}

/// Loads `text` as `main.ode`, which must load without errors.
fn load_clean(text: &str) -> (Model, ModelInfo) {
    let mut map = SourceMap::new();
    let id = map.add("main.ode", text.to_owned());
    let loaded = load_expanded(id, &mut map, &mut MapLoader::new());
    assert!(
        !loaded
            .diagnostics
            .iter()
            .any(|d| d.severity == Severity::Error),
        "{text:?} has errors"
    );
    (loaded.expanded, loaded.info)
}

/// The case the proptest can draw: `f(1)` folds to 0 in the DAG, so the condition
/// `f(1)*ln(w)` is 0 there and the else branch gives y, while the interpreter computes
/// `0 * NaN` (w = ln(0.5) < 0), a NaN that is not 0, and takes the then branch. Both
/// outputs are finite and differ, and the walk check reports the NaN that explains it.
#[test]
fn a_nan_folded_away_under_an_if_is_seen_by_the_walk() {
    let text = "par p=1.5, q=-0.25\nf(u)=u*u-1\nw=ln(x)\nx'=x\n\
                y'=if(f(1)*ln(w))then(x)else(y)\ndone\n";
    let (model, info) = load_clean(text);
    let x = [0.5, 0.6];
    let p = [0.7, 0.8, 0.3];
    let mut jit = build_allowing_t(&model, &info, Evaluator::Jit).unwrap();
    let mut fb = build_allowing_t(&model, &info, Evaluator::Fallback).unwrap();
    let (mut a, mut b) = ([0.0; 2], [0.0; 2]);
    jit.eval(&EntryKind::F, &x, &p, &[], &mut a).unwrap();
    fb.eval(&EntryKind::F, &x, &p, &[], &mut b).unwrap();
    assert_eq!(a[1], 0.6, "the DAG takes the else branch");
    assert_eq!(b[1], 0.5, "the interpreter takes the then branch");
    assert!(walk_meets_nonfinite(&model, &info, &x, &p));
}

/// A model with no NaN or infinity on its walk is not excused: the check is false, so the
/// proptest still compares its outputs to 4 ulp.
#[test]
fn a_model_with_finite_values_only_is_compared_strictly() {
    let text = "par p=1.5, q=-0.25\nf(u)=u*u-1\nw=ln(x)\nx'=x*y-f(w)\n\
                y'=if(x<y)then(sin(x)-p)else(q)\ndone\n";
    let (model, info) = load_clean(text);
    assert!(!walk_meets_nonfinite(
        &model,
        &info,
        &[0.5, 0.6],
        &[0.7, 0.8, 0.3]
    ));
}
