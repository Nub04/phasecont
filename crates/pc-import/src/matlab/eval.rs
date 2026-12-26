//! The evaluator: runs a parsed function on symbolic values and builds the `.ode` model.
//!
//! Every value is a scalar expression, a vector of them (a row or a column) or one of a few
//! special values (the state vector, the parameter vector, a closure). A scalar carries its
//! value when the value is known at translation time, so `if`, `for`, indices and sizes can be
//! decided then. Statements run once, in order, on the current set of variables. An `if` whose
//! condition is not known runs both branches on copies and merges the variables; a `for` loop
//! with known bounds runs its body once per trip. The right-hand sides are never simplified:
//! `x*0` stays `x*0`.

use std::cell::Cell;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

use super::parse::{Anon, Bi, Ek, Ex, Func, Lhs, Parsed, Sk, St, Un, parse};
use super::{CaptureMeta, CapturedAsParams, FunctionInput, SourceKind};
use crate::emit::{Fixed, OdeFunction};
use crate::error::{ImportError, Kind, Result, line_col};
use crate::expr::{Expr, Node, Op};
use crate::names::{TIME, formal, is_reserved};

/// Most trips of one unrolled loop.
pub const MAX_LOOP_TRIPS: usize = 10_000;
/// One budget over statements, loop trips and calls.
pub const MAX_STEPS: u64 = 100_000;
/// Deepest chain of inlined calls.
pub const MAX_INLINE_DEPTH: usize = 24;
/// Most supplied functions.
pub const MAX_USER_FUNCTIONS: usize = 32;
/// Most fixed quantities.
pub const MAX_FIXED: usize = 50_000;
/// Longest chain of fixed quantities that read each other, counted in expression depth. The
/// engine reads such a chain as one formula and refuses one deeper than 1000 (`MAX_DEPTH` in
/// `pc-ir`). The count here is the engine's: 1.0.0 loaded 500 links of `a = a + y(1)` and
/// refused 501, 999 links of `a = b` and 333 links of `a = (b + y(1))*2`, which are 1000
/// levels each. Any lower value would refuse a function that 1.0.0 loaded.
pub const MAX_CHAIN: u32 = 1000;
/// Total bytes of supplied function text.
pub const MAX_FUNCTION_TEXT: usize = 4 << 20;
/// Deepest nesting of unknown `if` statements the merge walks.
const MAX_DYN_NEST: usize = 24;
/// Name of the variable that tells a `break` from a `continue` in the body of a loop function.
const BRK: &str = "$brk";
/// Most functions the loops of one model may be written as.
pub const MAX_LOOP_FUNCTIONS: usize = 64;
/// Most `eval` and `exec` calls nested on the stack at once, over every construct together.
pub const MAX_EVAL_DEPTH: u32 = 600;
/// Most vector elements one import holds at once, over the variables, their copies and the values
/// being computed: four vectors of the longest length. An element takes about 370 bytes for a sum
/// of two numbers and more for a longer expression (measured 2026-12-24, release build).
pub const MAX_LIVE_ELEMS: u64 = 1 << 22;
/// Most elements a join of vectors may have.
pub const MAX_JOINED_ELEMS: usize = 1 << 20;

// ---- values --------------------------------------------------------------------------------

/// The captured parameters a value comes from: one bit per entry of `cparams`, none for a
/// value that no captured parameter reaches.
#[derive(Clone, Debug, Default)]
pub struct Taint(Option<Rc<[u64]>>);

impl Taint {
    fn one(i: usize) -> Taint {
        let mut words = vec![0u64; i / 64 + 1];
        words[i / 64] = 1 << (i & 63);
        Taint(Some(words.into()))
    }

    pub fn is_none(&self) -> bool {
        self.0.is_none()
    }

    /// The parameters of both values.
    pub fn or(&self, other: &Taint) -> Taint {
        let (Some(a), Some(b)) = (&self.0, &other.0) else {
            return if self.is_none() {
                other.clone()
            } else {
                self.clone()
            };
        };
        let (long, short) = if a.len() >= b.len() { (a, b) } else { (b, a) };
        if short.iter().zip(long.iter()).all(|(s, l)| s & !l == 0) {
            return Taint(Some(long.clone()));
        }
        let mut words = long.to_vec();
        words
            .iter_mut()
            .zip(short.iter())
            .for_each(|(l, s)| *l |= s);
        Taint(Some(words.into()))
    }

    /// The indices of the set bits, lowest first.
    fn indices(&self) -> impl Iterator<Item = usize> + '_ {
        self.0
            .iter()
            .flat_map(|words| words.iter().enumerate())
            .flat_map(|(k, &word)| {
                std::iter::successors((word != 0).then_some(word), |w| {
                    let rest = w & (w - 1);
                    (rest != 0).then_some(rest)
                })
                .map(move |w| 64 * k + w.trailing_zeros() as usize)
            })
    }
}

/// A scalar: its expression, its value when known, and what is known about it.
#[derive(Clone, Debug)]
pub struct Sc {
    pub e: Expr,
    /// The value, when it is known when the function is translated.
    pub k: Option<f64>,
    /// The captured parameters the value comes from. A value with a taint is a constant only for
    /// the structure of the code (loop bounds, indices); a condition on it stays a run-time `if`.
    pub tn: Taint,
    /// The result of a comparison or a logical operator.
    pub lg: bool,
    /// An element of `zeros(n,1)` that nothing assigned yet.
    pub un: bool,
}

impl Sc {
    pub fn num(v: f64) -> Result<Sc> {
        Ok(Sc {
            e: Expr::num(v)?,
            k: Some(v),
            tn: Taint::default(),
            lg: false,
            un: false,
        })
    }

    pub fn logical(v: bool) -> Result<Sc> {
        let mut s = Sc::num(if v { 1.0 } else { 0.0 })?;
        s.lg = true;
        Ok(s)
    }

    pub fn sym(e: Expr) -> Sc {
        Sc {
            e,
            k: None,
            tn: Taint::default(),
            lg: false,
            un: false,
        }
    }

    pub fn unset() -> Result<Sc> {
        let mut s = Sc::num(0.0)?;
        s.un = true;
        Ok(s)
    }
}

/// Whether one of the two values sets an element of a `zeros` vector that the other leaves.
fn one_way_element(a: &V, b: &V) -> bool {
    match (a, b) {
        (V::S(x), V::S(y)) => x.un != y.un,
        (V::Vec(x, rx), V::Vec(y, ry)) => {
            x.len() == y.len() && rx == ry && x.iter().zip(y).any(|(p, q)| p.un != q.un)
        }
        _ => false,
    }
}

/// The refusal for such an element of `name`; `at_if` is where the ways part, when known.
fn one_way_text(name: &str, at_if: Option<(u32, u32)>) -> String {
    let what = if name == "the output" {
        name.to_string()
    } else {
        format!("`{name}`")
    };
    let of = at_if.map_or_else(String::new, |(line, col)| {
        format!(" (the `if` at line {line}, column {col})")
    });
    format!(
        "an element of {what} is assigned on one path only{of}; before each `return`, give the \
         full value, for two elements for example `[0;0]`"
    )
}

/// Why a variable has no value on some way and, for an output, the value it has on the ways
/// that set it.
#[derive(Debug)]
pub struct Dead {
    name: String,
    why: Why,
    /// `None` when that value is not one the model can give (an element left unset, a loop
    /// whose trip count is not known), and for every variable that is not an output.
    part: Option<Rc<Part>>,
    /// That value was dropped because its tree grew past `MAX_PART_DEPTH` or `MAX_PART_CELLS`.
    cut: bool,
}

#[derive(Debug, Clone)]
pub enum Why {
    OneBranch {
        line: u32,
        col: u32,
    },
    /// An element of a `zeros` vector is set in one branch only. MATLAB reads 0 on the other.
    OneElement {
        line: u32,
        col: u32,
    },
    EmptyLoop,
    /// Set inside a loop whose trip count depends on the state, `t` or a parameter.
    DynLoop {
        line: u32,
        col: u32,
    },
    /// The variable of a `for` loop whose body assigns it, and the loop has no input left for its
    /// value after the loop.
    LoopVarFull {
        line: u32,
        col: u32,
    },
    /// The variable of a `for` loop whose body makes it something other than one number.
    LoopVarShape {
        line: u32,
        col: u32,
    },
}

impl Why {
    fn at(&self) -> Option<(u32, u32)> {
        match *self {
            Why::OneBranch { line, col }
            | Why::OneElement { line, col }
            | Why::DynLoop { line, col }
            | Why::LoopVarFull { line, col }
            | Why::LoopVarShape { line, col } => Some((line, col)),
            Why::EmptyLoop => None,
        }
    }
}

/// Why `d` has no value, with what to write instead.
fn why_text(d: &Dead) -> (Kind, String) {
    let name = &d.name;
    let msg = match &d.why {
        Why::OneBranch { line, col } => format!(
            "`{name}` is set in only one branch of the `if` at line {line}, column {col}; \
             give it a value before the `if` or in every branch"
        ),
        Why::OneElement { line, col } => format!(
            "an element of `{name}` is set in only one branch of the `if` at line {line}, column \
             {col}; give every element a value before the `if` or in every branch"
        ),
        Why::EmptyLoop => format!("`{name}` is empty because the loop ran zero times"),
        Why::DynLoop { line, col } => format!(
            "`{name}` is first set inside the loop at line {line}, column {col}, whose trip \
             count depends on the state, `t` or a parameter, and its value after that loop \
             is not translated; give it a value before the loop to carry it out"
        ),
        Why::LoopVarShape { line, col } => format!(
            "`{name}` is the variable of the `for` loop at line {line}, column {col}, whose trip \
             count depends on the state, `t` or a parameter; its body makes it a vector or \
             a value that is not set, and its value after the loop is not translated"
        ),
        Why::LoopVarFull { line, col } => format!(
            "`{name}` is the variable of the `for` loop at line {line}, column {col}, whose trip \
             count depends on the state, `t` or a parameter; its body assigns it, so its value \
             after the loop is one more value to carry, and the loop already has 9 inputs, \
             the most an `.ode` function takes; carry fewer values or do not read it after \
             the loop"
        ),
    };
    let kind = if matches!(d.why, Why::LoopVarFull { .. } | Why::LoopVarShape { .. }) {
        Kind::Unsupported
    } else {
        Kind::Undeclared
    };
    (kind, msg)
}

/// The error for the output `name` that the model cannot give, for the reason in `d`.
fn lost_text(d: &Dead, name: &str) -> (Kind, String) {
    if !d.cut {
        return (Kind::Mismatch, why_text(d).1);
    }
    let msg = format!(
        "`{name}` is set by too many `if` statements and early returns in a row to combine \
         (at most {MAX_PART_DEPTH}, fewer for long vectors); use fewer `if` statements"
    );
    (Kind::TooLarge, msg)
}

/// Deepest tree of partial values, and the most elements such a tree may hold along one path.
const MAX_PART_DEPTH: u32 = 1000;
const MAX_PART_CELLS: usize = 1 << 20;

/// The value of an output on the ways that set it. A `Sel` is made into an expression only at
/// the end, and only for an output that is asked for, so keeping it makes no quantity, name,
/// warning or error while the statements run.
#[derive(Debug)]
struct Part {
    node: PNode,
    depth: u32,
    /// Elements of the longest value in the tree.
    width: usize,
    /// The variable has this value outright: no `if` that sets it on one side only hides it.
    plain: bool,
}

#[derive(Debug)]
enum PNode {
    Is(V),
    /// The first value where the condition holds, the second where it does not.
    Sel(Expr, Rc<Part>, Rc<Part>),
}

impl Part {
    fn is(v: V) -> Rc<Part> {
        Part::leaf(v, true)
    }

    fn leaf(v: V, plain: bool) -> Rc<Part> {
        let width = match &v {
            V::Vec(e, _) => e.len(),
            _ => 1,
        };
        Rc::new(Part {
            node: PNode::Is(v),
            depth: 1,
            width,
            plain,
        })
    }

    /// `None` when the tree would be too large to build. `merged` for the two sides of an `if`,
    /// one of which can be without a value.
    fn sel(c: &Expr, a: &Rc<Part>, b: &Rc<Part>, merged: bool) -> Option<Rc<Part>> {
        if Rc::ptr_eq(a, b) {
            return Some(a.clone());
        }
        let depth = 1 + a.depth.max(b.depth);
        let width = a.width.max(b.width);
        if depth > MAX_PART_DEPTH || width.saturating_mul(depth as usize) > MAX_PART_CELLS {
            return None;
        }
        Some(Rc::new(Part {
            node: PNode::Sel(c.clone(), a.clone(), b.clone()),
            depth,
            width,
            plain: !merged && (a.plain || b.plain),
        }))
    }
}

/// The value of `v` on the ways that set it, when the model can give it.
fn part_of(v: &V) -> Option<Rc<Part>> {
    match v {
        V::Poison(d) => d.part.clone(),
        v => Some(Part::is(v.clone())),
    }
}

impl V {
    /// A variable with no value, for the reason `why`.
    fn poison(name: &str, why: Why) -> V {
        V::Poison(Rc::new(Dead {
            name: name.to_string(),
            why,
            part: None,
            cut: false,
        }))
    }
}

/// What one output has at the end of the ways through a function.
#[derive(Clone)]
enum Out {
    /// No way sets it: MATLAB stops there.
    Unset,
    /// Some way sets it to something the model cannot give.
    Lost(Option<Rc<Dead>>),
    Set {
        part: Rc<Part>,
        /// Some way has the variable set with nothing left out. Without one the function is
        /// refused, as it was before partial values were kept.
        full: bool,
        /// The `if` that leaves a way on which it is not set.
        gap: Option<(u32, u32)>,
        /// Why the value is only partial.
        dead: Option<Rc<Dead>>,
    },
}

#[derive(Clone, Debug)]
pub struct Closure {
    target: Target,
    env: HashMap<String, V>,
    src: usize,
    caps: Rc<Caps>,
}

#[derive(Clone, Debug)]
enum Target {
    Anon(Rc<Anon>),
    /// `@name`: the call arguments go to the function of that name.
    Named(Rc<str>),
    /// A captured handle to a built-in function, whatever the source defines under that name.
    Builtin(Rc<str>),
}

thread_local! {
    /// Vector elements that are alive on this thread (`MAX_LIVE_ELEMS`).
    static LIVE_ELEMS: Cell<u64> = const { Cell::new(0) };
}

/// The elements of a vector value, counted in `LIVE_ELEMS` from where they are built or copied to
/// where they are dropped. Their number does not change while they are held.
#[derive(Debug)]
pub struct Elems(Vec<Sc>);

impl Elems {
    pub fn into_vec(mut self) -> Vec<Sc> {
        let v = std::mem::take(&mut self.0);
        LIVE_ELEMS.set(LIVE_ELEMS.get().saturating_sub(v.len() as u64));
        v
    }
}

impl From<Vec<Sc>> for Elems {
    fn from(v: Vec<Sc>) -> Elems {
        LIVE_ELEMS.set(LIVE_ELEMS.get().saturating_add(v.len() as u64));
        Elems(v)
    }
}

impl Clone for Elems {
    fn clone(&self) -> Elems {
        Elems::from(self.0.clone())
    }
}

impl Drop for Elems {
    fn drop(&mut self) {
        LIVE_ELEMS.set(LIVE_ELEMS.get().saturating_sub(self.0.len() as u64));
    }
}

impl std::ops::Deref for Elems {
    type Target = [Sc];
    fn deref(&self) -> &[Sc] {
        &self.0
    }
}

impl std::ops::DerefMut for Elems {
    fn deref_mut(&mut self) -> &mut [Sc] {
        &mut self.0
    }
}

impl IntoIterator for Elems {
    type Item = Sc;
    type IntoIter = std::vec::IntoIter<Sc>;
    fn into_iter(self) -> Self::IntoIter {
        self.into_vec().into_iter()
    }
}

impl<'e> IntoIterator for &'e Elems {
    type Item = &'e Sc;
    type IntoIter = std::slice::Iter<'e, Sc>;
    fn into_iter(self) -> Self::IntoIter {
        self.0.iter()
    }
}

#[derive(Clone, Debug)]
pub enum V {
    S(Sc),
    /// A vector with `elems.len() != 1` elements. `row` is its orientation.
    Vec(Elems, bool),
    /// `[]`.
    Empty,
    State,
    Param,
    Clo(Rc<Closure>),
    /// A variable that has no value on some path.
    Poison(Rc<Dead>),
}

/// The workspace variables a handle captured.
#[derive(Debug, Default)]
pub struct Caps {
    pub vars: Vec<CapVar>,
    /// Prefix of the parameter names made from these variables (`g` gives `g_k`).
    pub ns: Option<String>,
}

#[derive(Debug, Clone)]
pub struct CapVar {
    pub name: String,
    pub vals: Vec<f64>,
    pub row: bool,
    pub logical: bool,
}

pub fn caps_from(caps: &[(String, Vec<f64>)], meta: &[CaptureMeta], ns: Option<String>) -> Caps {
    Caps {
        vars: caps
            .iter()
            .map(|(n, v)| {
                let m = meta.iter().find(|m| &m.name == n);
                CapVar {
                    name: n.clone(),
                    vals: v.clone(),
                    row: m.is_some_and(|m| m.row),
                    logical: m.is_some_and(|m| m.logical),
                }
            })
            .collect(),
        ns,
    }
}

// ---- sources and functions -----------------------------------------------------------------

pub struct Src {
    /// The file name for errors, empty for the text the user passed.
    pub label: String,
    pub text: String,
    pub funcs: Vec<Rc<Func>>,
    pub handle: Option<Rc<Anon>>,
    pub caps: Rc<Caps>,
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct FRef {
    pub src: usize,
    pub idx: usize,
}

enum Supplied {
    File(usize),
    Anon(usize),
    Alias(String),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Flow {
    Normal,
    Break,
    Continue,
    Return,
}

#[derive(Clone)]
pub(super) struct Ret {
    flag: Expr,
    outs: Vec<Out>,
    /// The `if` that holds the `return`, line and column.
    at: (u32, u32),
}

pub(super) struct Frame {
    pub(super) env: HashMap<String, V>,
    pub(super) src: usize,
    pub(super) caps: Rc<Caps>,
    /// Assignments become fixed quantities. False inside the body of an emitted function.
    pub(super) hoist: bool,
    pub(super) in_fn: bool,
    pub(super) dyn_depth: usize,
    pub(super) loops: Vec<usize>,
    /// Set in the body of a loop that is written as functions: the length of `loops` while the
    /// statements run directly in that body, where `break` and `continue` leave the trip.
    pub(super) dynloop: Option<usize>,
    pub(super) ends: Vec<usize>,
    pub(super) ret: Option<Ret>,
    /// A caller further up has a pending `return`, so a call here may not run.
    pub(super) ret_pending: bool,
    pub(super) outs: Vec<String>,
    pub(super) depth: usize,
}

pub struct Interp<'a> {
    pub input: &'a FunctionInput<'a>,
    pub srcs: Vec<Src>,
    sup: HashMap<String, Supplied>,
    pub fixed: Vec<Fixed>,
    pub functions: Vec<OdeFunction>,
    pub warnings: Vec<String>,
    pub cparams: Vec<(String, f64)>,
    used: HashSet<String>,
    idents: HashSet<String>,
    steps: u64,
    /// `LIVE_ELEMS` when this import began.
    live_base: u64,
    state_arg: String,
    pub max_state: usize,
    entry: Option<FRef>,
    rec_cache: HashMap<FRef, bool>,
    emitted: HashMap<FRef, String>,
    pending: Vec<FRef>,
    helpers: HashSet<&'static str>,
    /// Set when a `for` loop got a slot for its variable; the retry without the slot reads it.
    slot_tried: bool,
    warned: HashSet<String>,
    /// For a handle captured under the name of a built-in: whether two or more handle texts use
    /// the name. Filled on the first use.
    shared_names: HashMap<String, bool>,
    pub structural: HashSet<String>,
    /// Each warning about a loop written as `.ode` functions, with the names it lists.
    pub loop_warnings: Vec<(String, String)>,
    read_caps: HashSet<String>,
    /// The next suffix to try for a base name, so `fresh` stays fast over a long loop.
    suffix: HashMap<String, usize>,
    /// Depth of the formula each fixed quantity stands for, counted through the quantities it reads.
    fdepth: HashMap<String, u32>,
    /// Nesting of `eval` and `exec` calls now on the stack, so combined depths stay bounded.
    budget: u32,
    /// Fixed quantities made for the output variable of the entry function. One that only the
    /// equation reads is put back into the equation, so a scalar output prints as in 1.0.0.
    out_fixed: HashSet<String>,
    /// Set when a `break` or `continue` was refused under a condition that depends on the state,
    /// so the loop it belongs to can be translated as functions instead.
    retry_dynamic: bool,
    /// Loops written as functions so far; the `.ode` names count from it.
    loop_no: usize,
    /// The `.ode` names of the loop functions; the ones nothing reads are dropped at the end.
    pub loop_fns: HashSet<String>,
    /// Fixed quantities that are whole numbers (`n = round(y(1))`), so a range may end at one.
    integral: HashSet<String>,
}

fn is_cmp(op: Bi) -> bool {
    matches!(
        op,
        Bi::Lt | Bi::Le | Bi::Gt | Bi::Ge | Bi::Eq | Bi::Ne | Bi::And | Bi::Or
    )
}

fn atomic(e: &Expr) -> bool {
    matches!(e.node, Node::Num(_) | Node::Var(_))
}

fn idents_of(text: &str, into: &mut HashSet<String>) {
    let mut cur = String::new();
    for ch in text.chars().chain(std::iter::once(' ')) {
        if ch.is_ascii_alphanumeric() || ch == '_' {
            cur.push(ch.to_ascii_lowercase());
        } else if !cur.is_empty() {
            into.insert(std::mem::take(&mut cur));
        }
    }
}

/// `a^b` for whole `a`, `b >= 0` when the exact result is below 2^53.
fn exact_pow(a: f64, b: f64) -> Option<f64> {
    if a.fract() != 0.0 || b.fract() != 0.0 || !(0.0..=64.0).contains(&b) || a.abs() > 1e15 {
        return None;
    }
    let mut r: i128 = 1;
    for _ in 0..(b as u32) {
        r = r.checked_mul(a as i128)?;
        if r.abs() >= 1i128 << 53 {
            return None;
        }
    }
    Some(r as f64)
}

impl<'a> Interp<'a> {
    pub fn new(input: &'a FunctionInput<'a>) -> Result<Interp<'a>> {
        let mut it = Interp {
            input,
            srcs: Vec::new(),
            sup: HashMap::new(),
            fixed: Vec::new(),
            functions: Vec::new(),
            warnings: Vec::new(),
            cparams: Vec::new(),
            used: HashSet::new(),
            idents: HashSet::new(),
            steps: 0,
            live_base: LIVE_ELEMS.get(),
            state_arg: String::new(),
            max_state: 0,
            entry: None,
            rec_cache: HashMap::new(),
            emitted: HashMap::new(),
            pending: Vec::new(),
            helpers: HashSet::new(),
            slot_tried: false,
            warned: HashSet::new(),
            shared_names: HashMap::new(),
            structural: HashSet::new(),
            loop_warnings: Vec::new(),
            read_caps: HashSet::new(),
            suffix: HashMap::new(),
            fdepth: HashMap::new(),
            budget: 0,
            out_fixed: HashSet::new(),
            retry_dynamic: false,
            loop_no: 0,
            loop_fns: HashSet::new(),
            integral: HashSet::new(),
        };
        let main_caps = Rc::new(caps_from(input.captures, input.capture_meta, None));
        let main = it.add_src(String::new(), input.text.to_string(), main_caps)?;
        debug_assert_eq!(main, 0);
        if input.functions.len() > MAX_USER_FUNCTIONS {
            return Err(ImportError::new(
                Kind::TooLarge,
                format!("more than {MAX_USER_FUNCTIONS} functions of your own were supplied"),
            ));
        }
        let mut total = input.text.len();
        let mut seen: HashSet<&str> = HashSet::new();
        for f in input.functions {
            if !seen.insert(f.name.as_str()) {
                return Err(ImportError::new(
                    Kind::Mismatch,
                    format!("the function `{}` was supplied more than once", f.name),
                ));
            }
            total += f.text.len();
            if total > MAX_FUNCTION_TEXT {
                return Err(ImportError::new(
                    Kind::TooLarge,
                    format!("the function texts are longer than {MAX_FUNCTION_TEXT} bytes"),
                ));
            }
            match f.kind {
                SourceKind::File => {
                    let label = if f.file.is_empty() {
                        format!("{}.m", f.name)
                    } else {
                        f.file.clone()
                    };
                    let i = it.add_src(label, f.text.clone(), Rc::new(Caps::default()))?;
                    if it.srcs[i].funcs.is_empty() {
                        return Err(ImportError::new(
                            Kind::Syntax,
                            format!("`{}` has no function in it", f.name),
                        ));
                    }
                    it.sup.insert(f.name.clone(), Supplied::File(i));
                }
                SourceKind::Anonymous => {
                    let label = if f.file.is_empty() {
                        format!("(captured handle {})", f.name)
                    } else {
                        f.file.clone()
                    };
                    let caps = Rc::new(caps_from(
                        &f.captures,
                        &f.capture_meta,
                        Some(f.name.clone()),
                    ));
                    let i = it.add_src(label, f.text.clone(), caps)?;
                    if it.srcs[i].handle.is_none() {
                        return Err(ImportError::new(
                            Kind::Syntax,
                            format!(
                                "the captured handle `{}` is not an anonymous function",
                                f.name
                            ),
                        ));
                    }
                    it.sup.insert(f.name.clone(), Supplied::Anon(i));
                }
                SourceKind::Alias => {
                    it.sup
                        .insert(f.name.clone(), Supplied::Alias(f.target.clone()));
                }
            }
        }
        for (n, _) in input.params {
            it.claim(n);
        }
        if let Some(names) = input.state_names {
            for n in names {
                it.claim(n);
            }
        }
        Ok(it)
    }

    fn add_src(&mut self, label: String, text: String, caps: Rc<Caps>) -> Result<usize> {
        if text.len() > super::MAX_INPUT {
            return Err(ImportError::new(
                Kind::TooLarge,
                format!(
                    "the function text is longer than {} bytes",
                    super::MAX_INPUT
                ),
            ));
        }
        idents_of(&text, &mut self.idents);
        let parsed = parse(&text).map_err(|mut e| {
            if !label.is_empty() {
                e.file = Some(label.clone());
            }
            e
        })?;
        let (funcs, handle) = match parsed {
            Parsed::Handle(a) => (Vec::new(), Some(a)),
            Parsed::File(f) => (f, None),
        };
        self.srcs.push(Src {
            label,
            text,
            funcs,
            handle,
            caps,
        });
        Ok(self.srcs.len() - 1)
    }

    // ---- errors and bookkeeping ----------------------------------------------------------

    fn err(&self, src: usize, at: usize, kind: Kind, msg: impl Into<String>) -> ImportError {
        let s = &self.srcs[src];
        let (l, c) = line_col(&s.text, at);
        let mut e = ImportError::at(kind, msg, l, c);
        if !s.label.is_empty() {
            e.file = Some(s.label.clone());
        }
        e
    }

    fn e(&self, f: &Frame, at: usize, kind: Kind, msg: impl Into<String>) -> ImportError {
        self.err(f.src, at, kind, msg)
    }

    /// Gives an error without a position the position `at`.
    pub(super) fn locate(&self, f: &Frame, at: usize, e: ImportError) -> ImportError {
        if e.line.is_some() {
            return e;
        }
        self.err(f.src, at, e.kind, e.message)
    }

    pub(super) fn warn(&mut self, msg: String) {
        if self.warned.insert(msg.clone()) {
            self.warnings.push(msg);
        }
    }

    fn tick(&mut self, f: &Frame, at: usize) -> Result<()> {
        self.steps += 1;
        if self.steps > MAX_STEPS {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!("the translation needs more than {MAX_STEPS} steps (loop trips and calls)"),
            ));
        }
        Ok(())
    }

    /// Refuses when the vector elements alive now and `more` of them pass `MAX_LIVE_ELEMS`: without
    /// a bound a few lines of work on long vectors take all the memory and end the process.
    fn check_live(&self, f: &Frame, at: usize, more: usize) -> Result<()> {
        let live = LIVE_ELEMS.get().saturating_sub(self.live_base);
        if live.saturating_add(more as u64) > MAX_LIVE_ELEMS {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!(
                    "the function holds more than {MAX_LIVE_ELEMS} vector elements at once; use \
                     shorter vectors or keep fewer of them"
                ),
            ));
        }
        Ok(())
    }

    /// [`Interp::check_live`] before a copy of the variables `env`.
    fn check_copy(&self, f: &Frame, at: usize, env: &HashMap<String, V>) -> Result<()> {
        let n = env
            .values()
            .map(|v| if let V::Vec(e, _) = v { e.len() } else { 0 });
        self.check_live(f, at, n.sum())
    }

    /// Takes the name of a parameter, a state or a captured value. A reserved name is written
    /// with a trailing `_`, so that spelling is taken too.
    fn claim(&mut self, name: &str) {
        let lc = name.to_ascii_lowercase();
        if is_reserved(&lc) {
            self.used.insert(format!("{lc}_"));
        }
        self.used.insert(lc);
    }

    /// A name for a new quantity. A source name keeps its spelling the first time it is used.
    fn fresh(&mut self, base: &str, own: bool) -> String {
        let lc = base.to_ascii_lowercase();
        // A reserved name keeps its spelling here: the namer writes it with a trailing `_` and
        // warns, as 1.0.0 did, and the renamed spelling is taken too. A reserved name whose
        // renamed spelling is already a quantity (`arg1_` and then `arg1`) gets a suffix instead,
        // or the namer would find two names that are one in `.ode`.
        let renamed = format!("{lc}_");
        if own && !self.used.contains(&lc) && !(is_reserved(&lc) && self.used.contains(&renamed)) {
            if is_reserved(&lc) {
                self.used.insert(format!("{lc}_"));
            }
            self.used.insert(lc);
            return base.to_string();
        }
        let mut k = *self.suffix.get(&lc).unwrap_or(&2);
        loop {
            let cand = format!("{base}_{k}");
            let l = cand.to_ascii_lowercase();
            k += 1;
            if !self.used.contains(&l) && !self.idents.contains(&l) {
                self.used.insert(l);
                self.suffix.insert(lc, k);
                return cand;
            }
        }
    }

    /// Makes `e` a fixed quantity and returns a scalar that reads it.
    fn hoist(
        &mut self,
        f: &Frame,
        at: usize,
        base: &str,
        own: bool,
        merge: bool,
        sc: Sc,
    ) -> Result<Sc> {
        if !f.hoist || sc.un {
            return Ok(sc);
        }
        if own && matches!(&sc.e.node, Node::Var(v) if v == base) {
            return Ok(sc);
        }
        if !own && atomic(&sc.e) {
            return Ok(sc);
        }
        // Inside a loop, a value that is known when the function is translated (a counter, a
        // running total of constants) is that number and not a quantity that reads the last
        // one, so a long loop does not build a chain. A value from a captured parameter keeps
        // its name, since it can change.
        if !f.loops.is_empty()
            && sc.tn.is_none()
            && let Some(k) = sc.k
            && k.is_finite()
        {
            let e = Expr::num(k).map_err(|er| self.locate(f, at, er))?;
            return Ok(Sc { e, ..sc });
        }
        if (f.dyn_depth > 0 || f.ret.is_some() || f.ret_pending) && sc.e.has_call() {
            return Ok(sc);
        }
        if self.fixed.len() >= MAX_FIXED {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!("the function makes more than {MAX_FIXED} quantities"),
            ));
        }
        let d = self.chain_depth(&sc.e);
        if d > MAX_CHAIN {
            return Err(self.chain_error(f, at, base, d));
        }
        let name = self.fresh(base, own);
        if !merge && !f.in_fn && f.depth == 0 && f.outs.iter().any(|o| o == base) {
            self.out_fixed.insert(name.clone());
        }
        self.fdepth.insert(name.clone(), d);
        if self.is_integral(&sc.e) {
            self.integral.insert(name.clone());
        }
        self.fixed.push(Fixed {
            name: name.clone(),
            expr: sc.e.clone(),
            merge,
        });
        Ok(Sc {
            e: Expr::var(name),
            ..sc
        })
    }

    /// Puts back into the equations the quantities made for the output variable that nothing
    /// else reads. `d = expr` then prints as `y1'=expr`, as in 1.0.0, while a loop that adds
    /// to the output still builds its chain of quantities first.
    fn inline_outputs(&mut self, results: &mut [Expr]) {
        if self.out_fixed.is_empty() {
            return;
        }
        let mut reads: HashMap<String, usize> = HashMap::new();
        {
            let names = &self.out_fixed;
            let mut count = |e: &Expr| {
                e.visit_vars(&mut |v| {
                    if names.contains(v) {
                        *reads.entry(v.to_string()).or_default() += 1;
                    }
                })
            };
            results.iter().for_each(&mut count);
            self.fixed.iter().for_each(|q| count(&q.expr));
            self.functions.iter().for_each(|fun| count(&fun.body));
        }
        let mut removed: HashSet<String> = HashSet::new();
        for r in results.iter_mut() {
            while let Node::Var(n) = &r.node {
                if !self.out_fixed.contains(n) || reads.get(n) != Some(&1) || removed.contains(n) {
                    break;
                }
                let Some(q) = self.fixed.iter().find(|q| &q.name == n) else {
                    break;
                };
                let (name, expr) = (q.name.clone(), q.expr.clone());
                *r = expr;
                removed.insert(name);
            }
        }
        if !removed.is_empty() {
            self.fixed.retain(|q| !removed.contains(&q.name));
            for n in &removed {
                self.fdepth.remove(n);
            }
        }
    }

    /// Depth of `e` counted through the fixed quantities it reads.
    fn chain_depth(&self, e: &Expr) -> u32 {
        let mut deepest = 0;
        e.visit_vars(&mut |v| {
            if let Some(d) = self.fdepth.get(v) {
                deepest = deepest.max(*d);
            }
        });
        e.depth() + deepest
    }

    fn chain_error(&self, f: &Frame, at: usize, base: &str, d: u32) -> ImportError {
        self.e(
            f,
            at,
            Kind::TooLarge,
            format!(
                "`{base}` depends on a chain of earlier quantities {d} levels deep, past the limit \
                 of {MAX_CHAIN}; the engine reads such a chain as one formula (a loop that adds \
                 to one variable more than about 500 times is too long)"
            ),
        )
    }

    // ---- state and parameter names -------------------------------------------------------

    fn state_name(&mut self, f: &Frame, at: usize, i: usize) -> Result<String> {
        if let Some(names) = self.input.state_names {
            return match names.get(i - 1) {
                Some(n) => Ok(n.clone()),
                None => Err(self.e(
                    f,
                    at,
                    Kind::Mismatch,
                    format!(
                        "`{}({i})` is read, but only {} state names were given",
                        self.state_arg,
                        names.len()
                    ),
                )),
            };
        }
        self.max_state = self.max_state.max(i);
        let n = format!("{}{i}", self.state_arg);
        self.claim(&n);
        Ok(n)
    }

    /// Number of states, when the input says.
    fn n_states(&self) -> Option<usize> {
        match self.input.state_names {
            Some(s) => Some(s.len()),
            None if !self.input.init.is_empty() => Some(self.input.init.len()),
            None => None,
        }
    }

    fn state_vec(&mut self, f: &Frame, at: usize) -> Result<Vec<Sc>> {
        let Some(n) = self.n_states() else {
            return Err(self.e(
                f,
                at,
                Kind::MissingValue,
                format!(
                    "the size of `{}` is needed here; give `Init` or `StateNames`",
                    self.state_arg
                ),
            ));
        };
        let mut out = Vec::with_capacity(n);
        for i in 1..=n {
            let name = self.state_name(f, at, i)?;
            out.push(Sc::sym(Expr::var(name)));
        }
        Ok(out)
    }

    fn param_vec(&self) -> Vec<Sc> {
        self.input
            .params
            .iter()
            .map(|(n, _)| Sc::sym(Expr::var(n.clone())))
            .collect()
    }

    // ---- captured variables --------------------------------------------------------------

    fn converts(&self, caps: &Caps, name: &str) -> bool {
        match &self.input.captured_as_params {
            CapturedAsParams::No => false,
            CapturedAsParams::All => true,
            CapturedAsParams::Names(list) => {
                let full = match &caps.ns {
                    Some(ns) => format!("{ns}_{name}"),
                    None => name.to_string(),
                };
                list.iter()
                    .any(|n| n == &full || (caps.ns.is_none() && n == name))
            }
        }
    }

    /// A captured number as a scalar: a constant, or a parameter.
    fn cap_scalar(
        &mut self,
        f: &Frame,
        at: usize,
        caps: &Caps,
        name: &str,
        value: (String, f64, bool),
    ) -> Result<Sc> {
        let (pname, v, logical) = value;
        if !self.converts(caps, name) {
            let mut s = Sc::num(v).map_err(|e| self.locate(f, at, e))?;
            s.lg = logical;
            return Ok(s);
        }
        if !v.is_finite() {
            let m = format!(
                "`{pname}` is not a finite number, so it stays a constant (and a NaN or Inf has no `.ode` literal)"
            );
            self.warn(m);
            return Sc::num(v).map_err(|e| self.locate(f, at, e));
        }
        let lc = pname.to_ascii_lowercase();
        if !self.cparams.iter().any(|(n, _)| n == &pname) {
            if self.used.contains(&lc) {
                return Err(self.e(
                    f,
                    at,
                    Kind::NameCollision,
                    format!(
                        "the captured value `{pname}` would become a parameter, but the name is \
                         already a parameter, a state or a quantity of the function"
                    ),
                ));
            }
            self.claim(&pname);
            self.cparams.push((pname.clone(), v));
        }
        self.read_caps.insert(pname.clone());
        Ok(Sc {
            e: Expr::var(pname.clone()),
            k: Some(v),
            tn: self
                .cparams
                .iter()
                .position(|(n, _)| n == &pname)
                .map_or_else(Taint::default, Taint::one),
            lg: logical,
            un: false,
        })
    }

    /// The value of the captured variable `name`, when there is one.
    fn captured(&mut self, f: &Frame, at: usize, name: &str) -> Result<Option<V>> {
        let caps = f.caps.clone();
        let Some(c) = caps.vars.iter().find(|c| c.name == name) else {
            return Ok(None);
        };
        let pfx = |n: String| match &caps.ns {
            Some(ns) => format!("{ns}_{n}"),
            None => n,
        };
        if c.vals.len() == 1 {
            let s = self.cap_scalar(
                f,
                at,
                &caps,
                name,
                (pfx(name.to_string()), c.vals[0], c.logical),
            )?;
            return Ok(Some(V::S(s)));
        }
        if c.vals.is_empty() {
            return Ok(Some(V::Empty));
        }
        let mut elems = Vec::with_capacity(c.vals.len());
        for (i, v) in c.vals.iter().enumerate() {
            let pname = pfx(format!("{name}_{}", i + 1));
            // A vector element becomes a parameter only when it is read by index; reading the
            // whole vector makes constants unless every element is wanted.
            let s = self.cap_scalar(f, at, &caps, name, (pname, *v, c.logical))?;
            elems.push(s);
        }
        Ok(Some(V::Vec(elems.into(), c.row)))
    }

    /// The `i`th element (1-based) of the captured vector `name`, read by index.
    fn captured_elem(&mut self, f: &Frame, at: usize, name: &str, i: usize) -> Result<Option<Sc>> {
        let caps = f.caps.clone();
        let Some(c) = caps.vars.iter().find(|c| c.name == name) else {
            return Ok(None);
        };
        let Some(v) = c.vals.get(i - 1) else {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                format!("`{name}({i})` is past the {} values captured", c.vals.len()),
            ));
        };
        let pname = match (&caps.ns, c.vals.len()) {
            (Some(ns), 1) => format!("{ns}_{name}"),
            (Some(ns), _) => format!("{ns}_{name}_{i}"),
            (None, 1) => name.to_string(),
            (None, _) => format!("{name}_{i}"),
        };
        Ok(Some(self.cap_scalar(
            f,
            at,
            &caps,
            name,
            (pname, *v, c.logical),
        )?))
    }

    // ---- conversions ---------------------------------------------------------------------

    fn read_name(&mut self, f: &mut Frame, at: usize, name: &str) -> Result<V> {
        if let Some(v) = f.env.get(name) {
            if let V::Poison(p) = v {
                let (kind, msg) = why_text(p);
                return Err(self.e(f, at, kind, msg));
            }
            return Ok(v.clone());
        }
        if let Some(v) = self.captured(f, at, name)? {
            return Ok(v);
        }
        let captured = self.captured_over_builtin(name);
        let seen = captured && self.sees_capture(f, at, name)?;
        if seen && matches!(self.sup.get(name), Some(Supplied::Alias(_))) {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "`{name}` is a captured handle here, not a value; call it with parentheses \
                     or rename the variable `{name}`"
                ),
            ));
        }
        if (!captured || seen)
            && let Some(v) = self.supplied_value(name)
        {
            return Ok(v);
        }
        match name {
            "pi" => Ok(V::S(
                Sc::num(std::f64::consts::PI).map_err(|e| self.locate(f, at, e))?,
            )),
            "eps" => Ok(V::S(
                Sc::num(f64::EPSILON).map_err(|e| self.locate(f, at, e))?,
            )),
            "true" => Ok(V::S(Sc::logical(true)?)),
            "false" => Ok(V::S(Sc::logical(false)?)),
            "Inf" | "inf" | "NaN" | "nan" => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}` has no `.ode` literal"),
            )),
            "i" | "j" => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}` is not translated"),
            )),
            _ => {
                let hint = if self.find_func(f.src, name).is_some() || is_known_builtin(name) {
                    format!(" (if `{name}` is a function, call it with parentheses)")
                } else {
                    String::new()
                };
                Err(self.e(
                    f,
                    at,
                    Kind::Undeclared,
                    format!(
                        "`{name}` is not an argument, a captured variable or an earlier assignment{hint}"
                    ),
                ))
            }
        }
    }

    /// The supplied function `name` names, following aliases.
    fn sup_resolve(&self, name: &str) -> Option<&Supplied> {
        let mut cur = name;
        for _ in 0..8 {
            match self.sup.get(cur)? {
                // A handle to `sin` while the variable sin holds another one: the function.
                Supplied::Alias(t) if self.captured_over_builtin(t) => return None,
                Supplied::Alias(t) => cur = t,
                other => return Some(other),
            }
        }
        None
    }

    /// A handle captured under the name of a built-in, such as `sin = @cos`. `sin = @sin` is the
    /// built-in itself.
    fn captured_over_builtin(&self, name: &str) -> bool {
        // The table first: a model without functions of its own pays one lookup.
        match self.sup.get(name) {
            Some(Supplied::Anon(_)) => is_known_builtin(name),
            Some(Supplied::Alias(t)) => t != name && is_known_builtin(name),
            _ => false,
        }
    }

    /// Whether `name` in the source of `f` means the handle captured under it, and not the
    /// built-in. A function file has a workspace of its own and sees no captured variable.
    fn sees_capture(&mut self, f: &Frame, at: usize, name: &str) -> Result<bool> {
        if self.srcs[f.src].handle.is_none() {
            return Ok(false);
        }
        // The text of an anonymous handle was written before the variable held it.
        let own = match self.sup.get(name) {
            Some(Supplied::Anon(i)) => Some(*i),
            _ => None,
        };
        if own == Some(f.src) {
            return Ok(false);
        }
        // The request does not say which handle captured a handle. One user of the name is it.
        let shared = match self.shared_names.get(name) {
            Some(s) => *s,
            None => {
                let users = self.srcs.iter().enumerate().filter(|(i, s)| {
                    own != Some(*i)
                        && !s.caps.vars.iter().any(|c| c.name == name)
                        && s.handle.as_ref().is_some_and(|a| uses_name(a, name))
                });
                let s = users.take(2).count() > 1;
                self.shared_names.insert(name.to_string(), s);
                s
            }
        };
        if shared {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "`{name}` is a captured handle, and more than one of your anonymous functions \
                     uses the name `{name}`; which of them captured it cannot be told here. Rename \
                     the variable `{name}`"
                ),
            ));
        }
        Ok(true)
    }

    /// `name(args)` where `name` is a built-in and the source sees a handle captured under it.
    fn call_captured(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        name: &str,
        args: &[Ex],
        nargout: usize,
    ) -> Result<Vec<V>> {
        let Some(Supplied::Alias(target)) = self.sup.get(name) else {
            let v = self
                .supplied_value(name)
                .ok_or_else(|| self.e(f, ex.at, Kind::Unsupported, "handle"))?;
            return self.call_value(f, ex, v, args, nargout);
        };
        let target = target.clone();
        let vals = self.eval_args(f, args)?;
        // A target that is itself a captured name means the function, so nothing supplied.
        if !self.captured_over_builtin(&target)
            && let Some(fr) = self.find_func(f.src, &target)
        {
            return self.call_user(f, ex, name, fr, vals, nargout);
        }
        let builtin = if is_known_builtin(&target) {
            Some(Rc::from(target.as_str()))
        } else {
            self.builtin_alias(&target)
        };
        match builtin {
            Some(b) => super::builtins::call(self, f, ex, &b, vals, nargout),
            None => Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                format!(
                    "`{name}` is a captured handle to `{target}`, which is not translated and was \
                     not found as one of your own functions; rename the variable `{name}` or \
                     capture an anonymous function of translated functions"
                ),
            )),
        }
    }

    /// The built-in function a chain of aliases ends at, when nothing supplied has its name. A
    /// name that is a built-in itself is not followed here: see `sees_capture`.
    fn builtin_alias(&self, name: &str) -> Option<Rc<str>> {
        let mut cur = name;
        for _ in 0..8 {
            match self.sup.get(cur) {
                Some(Supplied::Alias(t)) => {
                    cur = t;
                    if self.captured_over_builtin(cur) {
                        break;
                    }
                }
                Some(_) => return None,
                None => break,
            }
        }
        let other = cur != name && !is_known_builtin(name);
        (other && is_known_builtin(cur)).then(|| Rc::from(cur))
    }

    fn supplied_value(&mut self, name: &str) -> Option<V> {
        match self.sup_resolve(name)? {
            Supplied::Anon(i) => {
                let i = *i;
                let src = &self.srcs[i];
                let anon = src.handle.clone()?;
                Some(V::Clo(Rc::new(Closure {
                    target: Target::Anon(anon),
                    env: HashMap::new(),
                    src: i,
                    caps: src.caps.clone(),
                })))
            }
            _ => None,
        }
    }

    /// The vector behind a value that is a vector: the states and parameters become theirs.
    pub(super) fn as_vec(&mut self, f: &Frame, at: usize, v: V) -> Result<V> {
        match v {
            V::State => {
                let s = self.state_vec(f, at)?;
                Ok(norm(s, false))
            }
            V::Param => Ok(norm(self.param_vec(), false)),
            other => Ok(other),
        }
    }

    pub(super) fn sc(&mut self, f: &Frame, at: usize, v: V) -> Result<Sc> {
        match self.as_vec(f, at, v)? {
            V::S(s) if s.un => Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "a vector element is read before it is assigned",
            )),
            V::S(s) => Ok(s),
            V::Vec(e, _) => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "a single value is needed here, not a vector of {} elements",
                    e.len()
                ),
            )),
            V::Empty => Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "a single value is needed here, not an empty one",
            )),
            V::Clo(_) => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "a function handle is not a value here",
            )),
            V::Poison(_) | V::State | V::Param => {
                Err(self.e(f, at, Kind::Unsupported, "a single value is needed here"))
            }
        }
    }

    /// A value that must be known when the function is translated.
    /// The names of the captured parameters in `t`.
    fn taint_names(&self, t: &Taint) -> Vec<String> {
        t.indices()
            .filter_map(|i| self.cparams.get(i).map(|(n, _)| n.clone()))
            .collect()
    }

    pub(super) fn structural(&mut self, f: &Frame, at: usize, s: &Sc, what: &str) -> Result<f64> {
        let Some(k) = s.k else {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "{what} must be known when the function is translated; it depends on the \
                     state, `t` or a parameter"
                ),
            ));
        };
        for p in self.taint_names(&s.tn) {
            self.structural.insert(p.clone());
            self.warn(format!(
                "`{p}` sets {what}: varying `{p}` does not change it, the value {} stays in the model",
                pc_ode::format_number(k)
            ));
        }
        if !k.is_finite() {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("{what} is infinite or not a number"),
            ));
        }
        Ok(k)
    }

    pub(super) fn whole(&mut self, f: &Frame, at: usize, s: &Sc, what: &str) -> Result<f64> {
        let k = self.structural(f, at, s, what)?;
        if k.fract() != 0.0 {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                format!(
                    "{what} must be a whole number, not {}",
                    pc_ode::format_number(k)
                ),
            ));
        }
        Ok(k)
    }

    // ---- scalar operations ---------------------------------------------------------------

    fn fold(&self, f: &Frame, at: usize, op: Bi, a: f64, b: f64) -> Result<Option<f64>> {
        let bit = |c: bool| Some(if c { 1.0 } else { 0.0 });
        Ok(match op {
            Bi::Add => Some(a + b),
            Bi::Sub => Some(a - b),
            Bi::Mul | Bi::EMul => Some(a * b),
            Bi::Div | Bi::EDiv => Some(a / b),
            Bi::LDiv => Some(b / a),
            Bi::Pow | Bi::EPow => exact_pow(a, b),
            Bi::Lt => bit(a < b),
            Bi::Le => bit(a <= b),
            Bi::Gt => bit(a > b),
            Bi::Ge => bit(a >= b),
            Bi::Eq => bit(a == b),
            Bi::Ne => bit(a != b),
            Bi::And | Bi::Or | Bi::AndAnd | Bi::OrOr => {
                if a.is_nan() || b.is_nan() {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        "a NaN cannot be converted to a logical value",
                    ));
                }
                if matches!(op, Bi::And | Bi::AndAnd) {
                    bit(a != 0.0 && b != 0.0)
                } else {
                    bit(a != 0.0 || b != 0.0)
                }
            }
        })
    }

    pub(super) fn scalar_bin(
        &mut self,
        f: &Frame,
        at: usize,
        op: Bi,
        a: &Sc,
        b: &Sc,
    ) -> Result<Sc> {
        let k = match (a.k, b.k) {
            (Some(x), Some(y)) => self.fold(f, at, op, x, y)?,
            _ => None,
        };
        let (cop, ne, flip) = match op {
            Bi::Add => (Op::Add, false, false),
            Bi::Sub => (Op::Sub, false, false),
            Bi::Mul | Bi::EMul => (Op::Mul, false, false),
            Bi::Div | Bi::EDiv => (Op::Div, false, false),
            Bi::LDiv => (Op::Div, false, true),
            Bi::Pow | Bi::EPow => (Op::Pow, false, false),
            Bi::Lt => (Op::Lt, false, false),
            Bi::Le => (Op::Le, false, false),
            Bi::Gt => (Op::Gt, false, false),
            Bi::Ge => (Op::Ge, false, false),
            Bi::Eq => (Op::Eq, false, false),
            Bi::Ne => (Op::Eq, true, false),
            Bi::And | Bi::AndAnd => (Op::And, false, false),
            Bi::Or | Bi::OrOr => (Op::Or, false, false),
        };
        let (l, r) = if flip { (b, a) } else { (a, b) };
        let mut e = Expr::bin(cop, l.e.clone(), r.e.clone()).map_err(|e| self.locate(f, at, e))?;
        if ne {
            e = Expr::logical_not(e).map_err(|e| self.locate(f, at, e))?;
        }
        Ok(Sc {
            e,
            k,
            tn: a.tn.or(&b.tn),
            lg: is_cmp(op),
            un: false,
        })
    }

    fn scalar_neg(&mut self, f: &Frame, at: usize, a: &Sc) -> Result<Sc> {
        let e = match a.e.node {
            Node::Num(v) => Expr::num(-v),
            _ => Expr::negate(a.e.clone()),
        }
        .map_err(|e| self.locate(f, at, e))?;
        Ok(Sc {
            e,
            k: a.k.map(|x| -x),
            tn: a.tn.clone(),
            lg: false,
            un: false,
        })
    }

    fn scalar_not(&mut self, f: &Frame, at: usize, a: &Sc) -> Result<Sc> {
        if a.k.is_some_and(f64::is_nan) {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "a NaN cannot be converted to a logical value",
            ));
        }
        let e = Expr::logical_not(a.e.clone()).map_err(|e| self.locate(f, at, e))?;
        Ok(Sc {
            e,
            k: a.k.map(|x| if x == 0.0 { 1.0 } else { 0.0 }),
            tn: a.tn.clone(),
            lg: true,
            un: false,
        })
    }

    /// An `.ode` call on scalars, folding the value when the function is exact.
    pub(super) fn call1(
        &mut self,
        f: &Frame,
        at: usize,
        name: &str,
        a: &Sc,
        fold: Option<fn(f64) -> f64>,
    ) -> Result<Sc> {
        let e = Expr::call(name, vec![a.e.clone()]).map_err(|e| self.locate(f, at, e))?;
        Ok(Sc {
            e,
            k: match (a.k, fold) {
                (Some(x), Some(g)) => Some(g(x)),
                _ => None,
            },
            tn: a.tn.clone(),
            lg: false,
            un: false,
        })
    }

    pub(super) fn call2(
        &mut self,
        f: &Frame,
        at: usize,
        name: &str,
        a: &Sc,
        b: &Sc,
        fold: Option<fn(f64, f64) -> f64>,
    ) -> Result<Sc> {
        let e =
            Expr::call(name, vec![a.e.clone(), b.e.clone()]).map_err(|e| self.locate(f, at, e))?;
        Ok(Sc {
            e,
            k: match (a.k, b.k, fold) {
                (Some(x), Some(y), Some(g)) if !x.is_nan() && !y.is_nan() => Some(g(x, y)),
                _ => None,
            },
            tn: a.tn.or(&b.tn),
            lg: false,
            un: false,
        })
    }

    // ---- vector operations ---------------------------------------------------------------

    pub(super) fn binop(&mut self, f: &Frame, at: usize, op: Bi, a: V, b: V) -> Result<V> {
        let a = self.as_vec(f, at, a)?;
        let b = self.as_vec(f, at, b)?;
        match (a, b) {
            (V::S(x), V::S(y)) => {
                if x.un || y.un {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        "a vector element is read before it is assigned",
                    ));
                }
                Ok(V::S(self.scalar_bin(f, at, op, &x, &y)?))
            }
            (V::Clo(_), _) | (_, V::Clo(_)) => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "a function handle cannot be used in arithmetic",
            )),
            (V::Poison(_), _) | (_, V::Poison(_)) => {
                Err(self.e(f, at, Kind::Undeclared, "a variable has no value here"))
            }
            (V::Empty, _) | (_, V::Empty) => Ok(V::Empty),
            (V::S(x), V::Vec(ys, row)) => {
                self.check_nonscalar_op(f, at, op, false, true)?;
                let mut out = Vec::with_capacity(ys.len());
                for y in &ys {
                    out.push(self.checked(f, at, op, &x, y)?);
                }
                Ok(V::Vec(out.into(), row))
            }
            (V::Vec(xs, row), V::S(y)) => {
                self.check_nonscalar_op(f, at, op, true, false)?;
                let mut out = Vec::with_capacity(xs.len());
                for x in &xs {
                    out.push(self.checked(f, at, op, x, &y)?);
                }
                Ok(V::Vec(out.into(), row))
            }
            (V::Vec(xs, rx), V::Vec(ys, ry)) => {
                self.check_nonscalar_op(f, at, op, true, true)?;
                if rx != ry && xs.len() > 1 && ys.len() > 1 {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Unsupported,
                        "a row vector and a column vector combine into a matrix; make them the \
                         same orientation",
                    ));
                }
                if xs.len() != ys.len() {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        format!("the vectors have {} and {} elements", xs.len(), ys.len()),
                    ));
                }
                let mut out = Vec::with_capacity(xs.len());
                for (x, y) in xs.iter().zip(&ys) {
                    out.push(self.checked(f, at, op, x, y)?);
                }
                Ok(V::Vec(out.into(), rx))
            }
            _ => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "this combination of values is not translated",
            )),
        }
    }

    fn checked(&mut self, f: &Frame, at: usize, op: Bi, x: &Sc, y: &Sc) -> Result<Sc> {
        if x.un || y.un {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "a vector element is read before it is assigned",
            ));
        }
        self.scalar_bin(f, at, op, x, y)
    }

    /// Refuses the operators that mean a matrix operation when a side is not a scalar.
    fn check_nonscalar_op(
        &self,
        f: &Frame,
        at: usize,
        op: Bi,
        lhs_vec: bool,
        rhs_vec: bool,
    ) -> Result<()> {
        match op {
            Bi::Mul if lhs_vec && rhs_vec => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "`a*b` of two vectors is a matrix product; a matrix value is not translated \
                 (write `a.*b`, or `dot(a,b)` for the sum of products)",
            )),
            Bi::Div if rhs_vec => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "`a/b` with a non-scalar divisor solves a linear system; use `./`",
            )),
            Bi::LDiv => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "`a\\b` with a vector solves a linear system; use `./`",
            )),
            Bi::Pow => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "`a^b` with a vector is a matrix power; use `.^`",
            )),
            _ => Ok(()),
        }
    }

    // ---- truth ---------------------------------------------------------------------------

    /// A condition as one scalar: a vector is true when every element is nonzero, an empty one
    /// is false.
    fn truth(&mut self, f: &Frame, at: usize, v: V) -> Result<Sc> {
        match self.as_vec(f, at, v)? {
            V::S(s) => {
                if s.k.is_some_and(f64::is_nan) {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        "a NaN cannot be converted to a logical value",
                    ));
                }
                Ok(s)
            }
            V::Empty => Sc::logical(false),
            V::Vec(e, _) if e.is_empty() => Sc::logical(false),
            V::Vec(e, _) => {
                let mut acc = e[0].clone();
                acc = self.truth_one(f, at, &acc)?;
                for x in &e[1..] {
                    let x = self.truth_one(f, at, x)?;
                    acc = self.scalar_bin(f, at, Bi::And, &acc, &x)?;
                }
                Ok(acc)
            }
            _ => Err(self.e(f, at, Kind::Unsupported, "this value cannot be a condition")),
        }
    }

    fn truth_one(&mut self, f: &Frame, at: usize, s: &Sc) -> Result<Sc> {
        if s.k.is_some_and(f64::is_nan) {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "a NaN cannot be converted to a logical value",
            ));
        }
        Ok(s.clone())
    }

    pub(super) fn n_states_req(&mut self, f: &Frame, at: usize) -> Result<usize> {
        self.n_states().ok_or_else(|| {
            self.e(
                f,
                at,
                Kind::MissingValue,
                format!(
                    "the size of `{}` is needed here; give `Init` or `StateNames`",
                    self.state_arg
                ),
            )
        })
    }

    /// Applies `g` to a scalar, or to every element of a vector.
    pub(super) fn map1(
        &mut self,
        f: &Frame,
        at: usize,
        v: V,
        g: &mut dyn FnMut(&mut Interp<'a>, &Frame, &Sc) -> Result<Sc>,
    ) -> Result<V> {
        match self.as_vec(f, at, v)? {
            V::S(s) => {
                if s.un {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        "a vector element is read before it is assigned",
                    ));
                }
                Ok(V::S(g(self, f, &s)?))
            }
            V::Vec(e, row) => {
                let mut out = Vec::with_capacity(e.len());
                for s in &e {
                    if s.un {
                        return Err(self.e(
                            f,
                            at,
                            Kind::Mismatch,
                            "a vector element is read before it is assigned",
                        ));
                    }
                    out.push(g(self, f, s)?);
                }
                Ok(V::Vec(out.into(), row))
            }
            V::Empty => Ok(V::Empty),
            _ => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "this value is not a number or a vector of numbers",
            )),
        }
    }

    /// The elements of a value and its orientation.
    pub(super) fn elems(&mut self, f: &Frame, at: usize, v: V) -> Result<(Vec<Sc>, bool)> {
        match self.as_vec(f, at, v)? {
            V::S(s) if !s.un => Ok((vec![s], true)),
            V::Vec(e, row) => {
                if e.iter().any(|s| s.un) {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        "a vector element is read before it is assigned",
                    ));
                }
                Ok((e.into_vec(), row))
            }
            V::Empty => Ok((Vec::new(), true)),
            _ => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                "this value is not a number or a vector of numbers",
            )),
        }
    }

    /// Adds one of the small `.ode` functions the importer writes (`pc_fix`, `pc_round`).
    pub(super) fn ensure_helper(&mut self, f: &Frame, at: usize, name: &'static str) -> Result<()> {
        if !self.helpers.insert(name) {
            return Ok(());
        }
        if self.used.contains(name) {
            return Err(self.e(
                f,
                at,
                Kind::NameCollision,
                format!("`{name}` is a name the importer needs for a helper function"),
            ));
        }
        self.used.insert(name.to_string());
        let a = || Expr::var(formal(1));
        let flr = |x: Expr| Expr::call("flr", vec![x]);
        let r = (|| -> Result<Expr> {
            Ok(match name {
                "pc_fix" => Expr::cond(
                    Expr::bin(Op::Lt, a(), Expr::num(0.0)?)?,
                    Expr::negate(flr(Expr::negate(a())?)?)?,
                    flr(a())?,
                )?,
                "pc_rnd" => Expr::cond(
                    Expr::bin(Op::Ge, Expr::bin(Op::Sub, a(), flr(a())?)?, Expr::num(0.5)?)?,
                    Expr::bin(Op::Add, flr(a())?, Expr::num(1.0)?)?,
                    flr(a())?,
                )?,
                _ => Expr::cond(
                    Expr::bin(Op::Lt, a(), Expr::num(0.0)?)?,
                    Expr::negate(Expr::user_call("pc_rnd", vec![Expr::negate(a())?], false)?)?,
                    Expr::user_call("pc_rnd", vec![a()], false)?,
                )?,
            })
        })();
        let body = r.map_err(|e| self.locate(f, at, e))?;
        if name == "pc_round" {
            self.ensure_helper(f, at, "pc_rnd")?;
        }
        self.push_function(name, 1, body);
        Ok(())
    }

    // ---- expressions ---------------------------------------------------------------------

    fn eval(&mut self, f: &mut Frame, ex: &Ex) -> Result<V> {
        self.enter(f, ex.at)?;
        let r = self.eval_in(f, ex);
        self.budget -= 1;
        if r.is_ok() {
            self.check_live(f, ex.at, 0)?;
        }
        r
    }

    /// Counts one more level of nested evaluation, and refuses past `MAX_EVAL_DEPTH`.
    fn enter(&mut self, f: &Frame, at: usize) -> Result<()> {
        if self.budget >= MAX_EVAL_DEPTH {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!(
                    "the function nests expressions, statements and calls more than \
                     {MAX_EVAL_DEPTH} levels deep together"
                ),
            ));
        }
        self.budget += 1;
        Ok(())
    }

    fn eval_in(&mut self, f: &mut Frame, ex: &Ex) -> Result<V> {
        match &ex.k {
            Ek::Num(v) => Ok(V::S(Sc::num(*v).map_err(|e| self.locate(f, ex.at, e))?)),
            Ek::Name(n) => self.read_name(f, ex.at, n),
            Ek::Colon => Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                "a bare `:` is an index and not a value",
            )),
            Ek::End => match f.ends.last() {
                Some(n) => Ok(V::S(Sc::num(*n as f64)?)),
                None => Err(self.e(
                    f,
                    ex.at,
                    Kind::Unsupported,
                    "`end` is a value only inside an index",
                )),
            },
            Ek::Un(op, a) => {
                let v = self.eval(f, a)?;
                self.unary(f, ex.at, *op, v)
            }
            Ek::Bin(op, a, b) => self.binary(f, ex, *op, a, b),
            Ek::Post(a) => {
                let v = self.eval(f, a)?;
                match self.as_vec(f, ex.at, v)? {
                    V::Vec(e, row) => Ok(V::Vec(e, !row)),
                    other => Ok(other),
                }
            }
            Ek::Range(a, s, b) => self.range_value(f, ex, a, s.as_deref(), b),
            Ek::Matrix(rows) => self.matrix(f, ex, rows),
            Ek::Index(base, args) => {
                let mut outs = self.index_or_call(f, ex, base, args, 1)?;
                Ok(outs.remove(0))
            }
            Ek::Anon(a) => {
                self.check_copy(f, ex.at, &f.env)?;
                Ok(V::Clo(Rc::new(Closure {
                    target: Target::Anon(a.clone()),
                    env: f.env.clone(),
                    src: f.src,
                    caps: f.caps.clone(),
                })))
            }
            Ek::FuncRef(n) => self.func_value(f, ex.at, n),
        }
    }

    fn func_value(&mut self, f: &Frame, at: usize, name: &str) -> Result<V> {
        if self.captured_over_builtin(name) {
            // `@sin` names the function sin, whatever the variable sin holds.
            if self.srcs[f.src].handle.is_some() {
                return Ok(V::Clo(Rc::new(Closure {
                    target: Target::Builtin(name.into()),
                    env: HashMap::new(),
                    src: f.src,
                    caps: f.caps.clone(),
                })));
            }
        } else if let Some(v) = self.supplied_value(name) {
            return Ok(v);
        }
        let alias = self
            .find_func(f.src, name)
            .is_none()
            .then(|| self.builtin_alias(name))
            .flatten();
        let known =
            alias.is_some() || self.find_func(f.src, name).is_some() || is_known_builtin(name);
        if !known {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("the function `{name}` is not translated and was not found as one of your own functions"),
            ));
        }
        Ok(V::Clo(Rc::new(Closure {
            target: match alias {
                Some(t) => Target::Builtin(t),
                None => Target::Named(name.into()),
            },
            env: HashMap::new(),
            src: f.src,
            caps: f.caps.clone(),
        })))
    }

    fn unary(&mut self, f: &Frame, at: usize, op: Un, v: V) -> Result<V> {
        let v = self.as_vec(f, at, v)?;
        let one = |it: &mut Interp<'a>, s: &Sc| -> Result<Sc> {
            if s.un {
                return Err(it.e(
                    f,
                    at,
                    Kind::Mismatch,
                    "a vector element is read before it is assigned",
                ));
            }
            match op {
                Un::Neg => it.scalar_neg(f, at, s),
                Un::Pos => Ok(s.clone()),
                Un::Not => it.scalar_not(f, at, s),
            }
        };
        match v {
            V::S(s) => Ok(V::S(one(self, &s)?)),
            V::Vec(e, row) => {
                let mut out = Vec::with_capacity(e.len());
                for s in &e {
                    out.push(one(self, s)?);
                }
                Ok(V::Vec(out.into(), row))
            }
            V::Empty => Ok(V::Empty),
            _ => Err(self.e(f, at, Kind::Unsupported, "this value cannot be negated")),
        }
    }

    fn binary(&mut self, f: &mut Frame, ex: &Ex, op: Bi, a: &Ex, b: &Ex) -> Result<V> {
        if matches!(op, Bi::AndAnd | Bi::OrOr) {
            return self.short_circuit(f, ex, op, a, b);
        }
        let x = self.eval(f, a)?;
        let y = self.eval(f, b)?;
        self.binop(f, ex.at, op, x, y)
    }

    fn short_circuit(&mut self, f: &mut Frame, ex: &Ex, op: Bi, a: &Ex, b: &Ex) -> Result<V> {
        let av = self.eval(f, a)?;
        let x = self.scalar_operand(f, a.at, av, op)?;
        let and = op == Bi::AndAnd;
        if let Some(k) = x.k
            && x.tn.is_none()
        {
            if k.is_nan() {
                return Err(self.e(
                    f,
                    ex.at,
                    Kind::Mismatch,
                    "a NaN cannot be converted to a logical value",
                ));
            }
            // `0 && b` and `1 || b` do not read `b`.
            if and && k == 0.0 || !and && k != 0.0 {
                return Ok(V::S(Sc::logical(!and)?));
            }
            let bv = self.eval(f, b)?;
            let y = self.scalar_operand(f, b.at, bv, op)?;
            let r = self.scalar_bin(f, ex.at, Bi::And, &y, &Sc::num(1.0)?)?;
            return Ok(V::S(Sc { lg: true, ..r }));
        }
        let bv = self.eval(f, b)?;
        let y = self.scalar_operand(f, b.at, bv, op)?;
        let y1 = self.scalar_bin(f, ex.at, Bi::And, &y, &Sc::num(1.0)?)?;
        let lazy = y1.e.has_call();
        let out = if lazy {
            let (t, e) = if and {
                (y1.e.clone(), Expr::num(0.0)?)
            } else {
                (Expr::num(1.0)?, y1.e.clone())
            };
            let c = Expr::cond(x.e.clone(), t, e).map_err(|e| self.locate(f, ex.at, e))?;
            Sc {
                e: c,
                k: None,
                tn: x.tn.or(&y.tn),
                lg: true,
                un: false,
            }
        } else {
            let r = self.scalar_bin(f, ex.at, if and { Bi::And } else { Bi::Or }, &x, &y)?;
            Sc { lg: true, ..r }
        };
        Ok(V::S(out))
    }

    fn scalar_operand(&mut self, f: &Frame, at: usize, v: V, op: Bi) -> Result<Sc> {
        match self.as_vec(f, at, v)? {
            V::S(s) => Ok(s),
            _ => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "`{}` needs scalar operands; use `{}` for vectors",
                    if op == Bi::AndAnd { "&&" } else { "||" },
                    if op == Bi::AndAnd { "&" } else { "|" }
                ),
            )),
        }
    }

    fn range_value(&mut self, f: &mut Frame, ex: &Ex, a: &Ex, s: Option<&Ex>, b: &Ex) -> Result<V> {
        let (lo, step, hi) = self.range_parts(f, ex, a, s, b)?;
        let n = range_count(lo, step, hi);
        if n > MAX_LOOP_TRIPS as u64 {
            return Err(self.e(
                f,
                ex.at,
                Kind::TooLarge,
                format!("a range of more than {MAX_LOOP_TRIPS} elements"),
            ));
        }
        let mut out = Vec::with_capacity(n as usize);
        for i in 0..n {
            out.push(Sc::num(lo + step * i as f64)?);
        }
        Ok(norm(out, true))
    }

    /// Known whole-number ends and step of a range.
    fn range_parts(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        a: &Ex,
        s: Option<&Ex>,
        b: &Ex,
    ) -> Result<(f64, f64, f64)> {
        let scs = self.range_scs(f, ex, a, s, b)?;
        self.known_parts(f, ex, &scs)
    }

    /// The start, step and end of a range as scalars, known or not. A missing step is 1.
    fn range_scs(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        a: &Ex,
        s: Option<&Ex>,
        b: &Ex,
    ) -> Result<[Sc; 3]> {
        let av = self.eval(f, a)?;
        let sv = match s {
            Some(s) => Some(self.eval(f, s)?),
            None => None,
        };
        let bv = self.eval(f, b)?;
        let lo = self.sc(f, ex.at, av)?;
        let step = match sv {
            Some(v) => self.sc(f, ex.at, v)?,
            None => Sc::num(1.0)?,
        };
        let hi = self.sc(f, ex.at, bv)?;
        Ok([lo, step, hi])
    }

    /// The parts of a range that must all be known whole numbers.
    fn known_parts(&mut self, f: &Frame, ex: &Ex, scs: &[Sc; 3]) -> Result<(f64, f64, f64)> {
        let mut parts = [0.0; 3];
        let whats = [
            "the start of a range",
            "the step of a range",
            "the end of a range",
        ];
        for (i, sc) in scs.iter().enumerate() {
            let k = self.structural(f, ex.at, sc, whats[i])?;
            if k.fract() != 0.0 {
                return Err(self.e(
                    f,
                    ex.at,
                    Kind::Unsupported,
                    "a range with a non-integer endpoint or step is not translated: its element \
                     count depends on MATLAB's rounding rule",
                ));
            }
            parts[i] = k;
        }
        Ok((parts[0], parts[1], parts[2]))
    }

    fn matrix(&mut self, f: &mut Frame, ex: &Ex, rows: &[Vec<Ex>]) -> Result<V> {
        // Each row is the horizontal join of its elements.
        let mut row_vals: Vec<V> = Vec::with_capacity(rows.len());
        for r in rows {
            let mut parts = Vec::with_capacity(r.len());
            for e in r {
                let v = self.eval(f, e)?;
                parts.push((self.as_vec(f, e.at, v)?, e.at));
            }
            row_vals.push(self.join(f, ex.at, parts, true)?);
        }
        match row_vals.len() {
            0 => Ok(V::Empty),
            1 => Ok(row_vals.remove(0)),
            _ => {
                let parts = row_vals.into_iter().map(|v| (v, ex.at)).collect();
                self.join(f, ex.at, parts, false)
            }
        }
    }

    /// Joins values side by side (`horizontal`) or one under the other.
    fn join(
        &mut self,
        f: &Frame,
        at: usize,
        parts: Vec<(V, usize)>,
        horizontal: bool,
    ) -> Result<V> {
        // One vector alone in a row keeps its orientation: `[u; v]` with columns stacks them.
        let alone = parts.iter().filter(|(v, _)| !matches!(v, V::Empty)).count() == 1;
        if let (true, true, Some(i)) = (
            horizontal,
            alone,
            parts.iter().position(|(v, _)| matches!(v, V::Vec(..))),
        ) {
            let mut parts = parts;
            return Ok(parts.swap_remove(i).0);
        }
        let mut out: Vec<Sc> = Vec::new();
        let mut nonscalar_rows = 0;
        let mut orient_row = horizontal;
        for (v, pos) in parts {
            // Checked before the vector grows: one that doubles in a loop would otherwise take
            // all the memory before any other limit is reached.
            let more = match &v {
                V::S(_) => 1,
                V::Vec(e, _) => e.len(),
                _ => 0,
            };
            if more > MAX_JOINED_ELEMS.saturating_sub(out.len()) {
                return Err(self.e(
                    f,
                    pos,
                    Kind::TooLarge,
                    format!(
                        "a vector of more than {MAX_JOINED_ELEMS} elements; join fewer or \
                         shorter vectors"
                    ),
                ));
            }
            match v {
                V::Empty => {}
                V::S(s) => {
                    if s.un {
                        return Err(self.e(
                            f,
                            pos,
                            Kind::Mismatch,
                            "a vector element is read before it is assigned",
                        ));
                    }
                    out.push(s)
                }
                V::Vec(e, row) => {
                    if e.len() > 1 {
                        nonscalar_rows += 1;
                        if horizontal && !row {
                            return Err(self.e(
                                f,
                                pos,
                                Kind::Unsupported,
                                "joining column vectors side by side makes a matrix; a matrix value is not translated",
                            ));
                        }
                        if !horizontal && row {
                            return Err(self.e(
                                f,
                                pos,
                                Kind::Unsupported,
                                "stacking row vectors makes a matrix; a matrix value is not translated",
                            ));
                        }
                    }
                    out.extend(e);
                }
                V::Clo(_) => {
                    return Err(self.e(
                        f,
                        pos,
                        Kind::Unsupported,
                        "a function handle cannot be an element of a vector",
                    ));
                }
                _ => {
                    return Err(self.e(
                        f,
                        pos,
                        Kind::Unsupported,
                        "this value cannot be an element of a vector",
                    ));
                }
            }
        }
        let _ = nonscalar_rows;
        if !horizontal {
            orient_row = false;
        }
        if out.is_empty() {
            return Ok(V::Empty);
        }
        let _ = at;
        Ok(norm(out, orient_row))
    }

    // ---- indexing and calls --------------------------------------------------------------

    fn index_or_call(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        base: &Ex,
        args: &[Ex],
        nargout: usize,
    ) -> Result<Vec<V>> {
        let Ek::Name(name) = &base.k else {
            // `g(1)(2)` and `(expr)(1)`.
            return Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                "an index or call applied to the result of another call is not translated",
            ));
        };
        // A variable first.
        let var = if f.env.contains_key(name) {
            Some(self.read_name(f, base.at, name)?)
        } else {
            None
        };
        if let Some(v) = var {
            return Ok(vec![self.index_value(f, ex, name, v, args)?]);
        }
        if f.caps.vars.iter().any(|c| &c.name == name) {
            return Ok(vec![self.index_captured(f, ex, name, args)?]);
        }
        // A built-in name with a handle captured under it: the handle texts that see it call the
        // handle, a function file keeps the built-in.
        let captured = self.captured_over_builtin(name);
        if captured && self.sees_capture(f, base.at, name)? {
            return self.call_captured(f, ex, name, args, nargout);
        }
        if !captured && let Some(Supplied::Anon(_)) = self.sup_resolve(name) {
            let v = self
                .supplied_value(name)
                .ok_or_else(|| self.e(f, ex.at, Kind::Unsupported, "handle"))?;
            return self.call_value(f, ex, v, args, nargout);
        }
        if f.src == 0
            && matches!(&self.entry, Some(e) if e.src == 0 && self.srcs[0].funcs.get(e.idx).is_some_and(|fu| &fu.name == name))
        {
            return Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                format!("the entry function `{name}` calls itself; recursion goes through a separate function"),
            ));
        }
        if let Some(fr) = self.find_func(f.src, name) {
            if Some(fr) == self.entry {
                return Err(self.e(
                    f,
                    ex.at,
                    Kind::Unsupported,
                    format!("the entry function `{name}` calls itself; recursion goes through a separate function"),
                ));
            }
            let vals = self.eval_args(f, args)?;
            return self.call_user(f, ex, name, fr, vals, nargout);
        }
        if let Some(target) = self.builtin_alias(name) {
            let vals = self.eval_args(f, args)?;
            return super::builtins::call(self, f, ex, &target, vals, nargout);
        }
        if is_known_builtin(name) {
            let vals = self.eval_args(f, args)?;
            return super::builtins::call(self, f, ex, name, vals, nargout);
        }
        Err(self.e(
            f,
            ex.at,
            Kind::Unsupported,
            format!(
                "the function `{name}` is not translated and was not found as one of your own \
                 functions (translated: {})",
                super::builtins::SUPPORTED
            ),
        ))
    }

    fn eval_args(&mut self, f: &mut Frame, args: &[Ex]) -> Result<Vec<V>> {
        let mut out = Vec::with_capacity(args.len());
        for a in args {
            if matches!(a.k, Ek::Colon) {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::Unsupported,
                    "a bare `:` is not an argument of a call",
                ));
            }
            out.push(self.eval(f, a)?);
        }
        Ok(out)
    }

    pub(super) fn frame_err(
        &self,
        f: &Frame,
        at: usize,
        kind: Kind,
        msg: impl Into<String>,
    ) -> ImportError {
        self.e(f, at, kind, msg)
    }

    /// `name(args)` for a variable `name`.
    fn index_value(&mut self, f: &mut Frame, ex: &Ex, name: &str, v: V, args: &[Ex]) -> Result<V> {
        match v {
            V::Clo(c) => {
                let outs = self.call_value(f, ex, V::Clo(c), args, 1)?;
                Ok(outs.into_iter().next().unwrap_or(V::Empty))
            }
            V::State | V::Param | V::S(_) | V::Vec(..) | V::Empty => {
                let len = match &v {
                    V::State => match self.n_states() {
                        Some(n) => n,
                        None => usize::MAX,
                    },
                    V::Param => self.input.params.len(),
                    V::S(_) => 1,
                    V::Vec(e, _) => e.len(),
                    _ => 0,
                };
                let column = match &v {
                    V::Vec(_, row) => !row,
                    V::Empty => false,
                    _ => true,
                };
                let idx = self.eval_indices(f, args, len, name, column)?;
                self.select(f, ex.at, name, v, idx)
                    .map(|v| as_column(v, args))
            }
            V::Poison(_) => self.read_name(f, ex.at, name),
        }
    }

    fn index_captured(&mut self, f: &mut Frame, ex: &Ex, name: &str, args: &[Ex]) -> Result<V> {
        let len = f
            .caps
            .vars
            .iter()
            .find(|c| c.name == name)
            .map_or(0, |c| c.vals.len());
        let row = f
            .caps
            .vars
            .iter()
            .find(|c| c.name == name)
            .is_some_and(|c| c.row);
        let idx = self.eval_indices(f, args, len, name, len == 1 || !row)?;
        let mut out = Vec::new();
        for i in &idx.0 {
            if let Some(s) = self.captured_elem(f, ex.at, name, *i)? {
                out.push(s);
            }
        }
        let v = if idx.1 {
            norm(out, if len == 1 { true } else { row })
        } else {
            V::S(out.remove(0))
        };
        Ok(as_column(v, args))
    }

    /// True when `b` in `v(a,b)` is the number 1, so that `v(a,1)` of a column `v` is `v(a)`.
    fn second_index_is_one(&mut self, f: &mut Frame, b: &Ex, name: &str) -> Result<bool> {
        if matches!(b.k, Ek::Colon) {
            return Ok(false);
        }
        f.ends.push(1);
        let v = self.eval(f, b);
        f.ends.pop();
        match v? {
            V::S(s) if s.k == Some(1.0) && !s.lg => {
                self.whole(f, b.at, &s, &format!("an index of `{name}`"))?;
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    /// The indices of `name(args)`: (1-based positions, true when the result is a vector).
    fn eval_indices(
        &mut self,
        f: &mut Frame,
        args: &[Ex],
        len: usize,
        name: &str,
        column: bool,
    ) -> Result<(Vec<usize>, bool)> {
        let args = match args {
            [_, b] if column && self.second_index_is_one(f, b, name)? => &args[..1],
            _ => args,
        };
        if args.len() != 1 {
            let at = args.first().map_or(0, |a| a.at);
            if args.is_empty() {
                return Ok(((1..=len.min(MAX_LOOP_TRIPS)).collect(), true));
            }
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}(i,j)` indexes a matrix; use `{name}(k)`"),
            ));
        }
        let a = &args[0];
        if matches!(a.k, Ek::Colon) {
            if len == usize::MAX {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::MissingValue,
                    format!("the size of `{name}` is needed here; give `Init` or `StateNames`"),
                ));
            }
            return Ok(((1..=len).collect(), true));
        }
        if len != usize::MAX {
            f.ends.push(len);
        } else {
            f.ends.push(0);
        }
        let v = self.eval(f, a);
        f.ends.pop();
        let v = v?;
        let v = self.as_vec(f, a.at, v)?;
        let (elems, vector) = match v {
            V::S(s) => (vec![s], false),
            V::Vec(e, _) => (e.into_vec(), true),
            V::Empty => (Vec::new(), true),
            _ => {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::Unsupported,
                    format!("an index of `{name}` must be numbers"),
                ));
            }
        };
        let mut out = Vec::with_capacity(elems.len());
        for s in &elems {
            if s.lg {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::Unsupported,
                    "logical indexing is not translated; write the indices as numbers",
                ));
            }
            let k = self.whole(f, a.at, s, &format!("an index of `{name}`"))?;
            if k < 1.0 {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::Mismatch,
                    format!("`{name}({})`: indices start at 1", pc_ode::format_number(k)),
                ));
            }
            let i = k as usize;
            if len != usize::MAX && i > len {
                return Err(self.e(
                    f,
                    a.at,
                    Kind::Mismatch,
                    format!("`{name}({i})` is past the {len} elements"),
                ));
            }
            out.push(i);
        }
        Ok((out, vector))
    }

    fn select(
        &mut self,
        f: &mut Frame,
        at: usize,
        name: &str,
        v: V,
        idx: (Vec<usize>, bool),
    ) -> Result<V> {
        let (ids, vector) = idx;
        let mut out = Vec::with_capacity(ids.len());
        let mut row = true;
        match &v {
            V::State => {
                for i in &ids {
                    let n = self.state_name(f, at, *i)?;
                    out.push(Sc::sym(Expr::var(n)));
                }
                row = false;
            }
            V::Param => {
                for i in &ids {
                    match self.input.params.get(i - 1) {
                        Some((n, _)) => out.push(Sc::sym(Expr::var(n.clone()))),
                        None => {
                            return Err(self.e(
                                f,
                                at,
                                Kind::MissingValue,
                                format!(
                                    "`{name}({i})` is read, but only {} parameter values were given",
                                    self.input.params.len()
                                ),
                            ));
                        }
                    }
                }
                row = false;
            }
            V::S(s) => {
                for _ in &ids {
                    out.push(s.clone());
                }
            }
            V::Vec(e, r) => {
                row = *r;
                for i in &ids {
                    let s = &e[i - 1];
                    if s.un {
                        return Err(self.e(
                            f,
                            at,
                            Kind::Mismatch,
                            format!("`{name}({i})` is read before it is assigned"),
                        ));
                    }
                    out.push(s.clone());
                }
            }
            _ => {}
        }
        if vector {
            Ok(norm(out, row))
        } else {
            match out.pop() {
                Some(s) => Ok(V::S(s)),
                None => Ok(V::Empty),
            }
        }
    }

    /// Calls a closure (or a handle value) with argument expressions.
    fn call_value(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        v: V,
        args: &[Ex],
        nargout: usize,
    ) -> Result<Vec<V>> {
        let V::Clo(c) = v else {
            return Err(self.e(f, ex.at, Kind::Unsupported, "this value cannot be called"));
        };
        let vals = self.eval_args(f, args)?;
        self.call_closure(f, ex, &c, vals, nargout)
    }

    pub(super) fn call_closure(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        c: &Closure,
        vals: Vec<V>,
        _nargout: usize,
    ) -> Result<Vec<V>> {
        if let Target::Anon(a) = &c.target
            && vals.len() > a.params.len()
        {
            return Err(self.e(
                f,
                ex.at,
                Kind::Mismatch,
                format!(
                    "the handle takes {} input(s), not {}",
                    a.params.len(),
                    vals.len()
                ),
            ));
        }
        if f.depth >= MAX_INLINE_DEPTH {
            return Err(self.e(
                f,
                ex.at,
                Kind::TooLarge,
                format!("calls are nested more than {MAX_INLINE_DEPTH} levels deep"),
            ));
        }
        self.tick(f, ex.at)?;
        self.check_copy(f, ex.at, &c.env)?;
        let mut env = c.env.clone();
        let mut vals = vals;
        let src = match &c.target {
            Target::Anon(a) => {
                for (p, v) in a.params.iter().zip(std::mem::take(&mut vals)) {
                    if let Some(p) = p {
                        env.insert(p.clone(), v);
                    }
                }
                c.src
            }
            // A named handle has no text of its own: errors belong to the call.
            Target::Named(_) | Target::Builtin(_) => f.src,
        };
        let mut g = Frame {
            env,
            src,
            caps: c.caps.clone(),
            hoist: f.hoist,
            in_fn: f.in_fn,
            dyn_depth: f.dyn_depth,
            loops: Vec::new(),
            dynloop: None,
            ends: Vec::new(),
            ret: None,
            ret_pending: f.ret.is_some() || f.ret_pending,
            outs: Vec::new(),
            depth: f.depth + 1,
        };
        match &c.target {
            Target::Anon(a) => Ok(vec![self.eval(&mut g, &a.body)?]),
            Target::Named(name) => self.call_named(&mut g, ex, c.src, name, vals),
            Target::Builtin(name) => super::builtins::call(self, &mut g, ex, name, vals, 1),
        }
    }

    /// The call of a named handle: the function as source `src` sees it, one output.
    fn call_named(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        src: usize,
        name: &str,
        vals: Vec<V>,
    ) -> Result<Vec<V>> {
        let Some(fr) = self.find_func(src, name) else {
            return super::builtins::call(self, f, ex, name, vals, 1);
        };
        if Some(fr) == self.entry {
            return Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                format!("the entry function `{name}` calls itself; recursion goes through a separate function"),
            ));
        }
        self.call_user(f, ex, name, fr, vals, 1)
    }

    // ---- user functions ------------------------------------------------------------------

    /// The function `name` as seen from source `src`: a local function, then a supplied one.
    fn find_func(&self, src: usize, name: &str) -> Option<FRef> {
        let s = &self.srcs[src];
        if let Some(i) = s.funcs.iter().position(|f| f.name == name) {
            return Some(FRef { src, idx: i });
        }
        // A function file sees no captured handle.
        if s.handle.is_none() && self.captured_over_builtin(name) {
            return None;
        }
        let mut cur = name.to_string();
        for _ in 0..8 {
            match self.sup.get(&cur)? {
                Supplied::File(i) => return Some(FRef { src: *i, idx: 0 }),
                Supplied::Alias(t) if self.captured_over_builtin(t) => return None,
                Supplied::Alias(t) => cur = t.clone(),
                Supplied::Anon(_) => return None,
            }
        }
        None
    }

    fn func(&self, r: FRef) -> Rc<Func> {
        self.srcs[r.src].funcs[r.idx].clone()
    }

    /// True when the function can reach itself through calls to functions of its own.
    fn is_recursive(&mut self, r: FRef) -> bool {
        if let Some(b) = self.rec_cache.get(&r) {
            return *b;
        }
        let mut seen = HashSet::new();
        let mut stack = vec![r];
        let mut rec = false;
        while let Some(cur) = stack.pop() {
            let func = self.func(cur);
            let mut names = Vec::new();
            collect_calls(&func.body, &mut names);
            for n in names {
                if let Some(t) = self.find_func(cur.src, &n) {
                    if t == r {
                        rec = true;
                    }
                    if seen.insert(t) {
                        stack.push(t);
                    }
                }
            }
            if rec {
                break;
            }
        }
        self.rec_cache.insert(r, rec);
        rec
    }

    fn call_user(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        name: &str,
        r: FRef,
        vals: Vec<V>,
        nargout: usize,
    ) -> Result<Vec<V>> {
        let func = self.func(r);
        if vals.len() > func.params.len() {
            return Err(self.e(
                f,
                ex.at,
                Kind::Mismatch,
                format!(
                    "`{name}` takes {} input(s), not {}",
                    func.params.len(),
                    vals.len()
                ),
            ));
        }
        if nargout > func.outs.len().max(1) || (func.outs.is_empty() && nargout >= 1) {
            return Err(self.e(
                f,
                ex.at,
                Kind::Mismatch,
                format!(
                    "`{name}` has {} output(s), but {nargout} are asked for",
                    func.outs.len()
                ),
            ));
        }
        if is_known_builtin(name) {
            let label = self.srcs[r.src].label.clone();
            self.warn(format!(
                "`{name}` is your own function{}, not MATLAB's `{name}`",
                if label.is_empty() {
                    String::new()
                } else {
                    format!(" `{label}`")
                }
            ));
        }
        if self.is_recursive(r) {
            return self.call_recursive(f, ex, name, r, &func, vals);
        }
        if f.depth >= MAX_INLINE_DEPTH {
            return Err(self.e(
                f,
                ex.at,
                Kind::TooLarge,
                format!("calls are nested more than {MAX_INLINE_DEPTH} levels deep"),
            ));
        }
        self.tick(f, ex.at)?;
        let mut env: HashMap<String, V> = HashMap::new();
        let nin = vals.len();
        for (p, v) in func.params.iter().zip(vals) {
            if let Some(p) = p {
                let v = self.bind_formal(f, ex.at, p, v)?;
                env.insert(p.clone(), v);
            }
        }
        env.insert("nargin".into(), V::S(Sc::num(nin as f64)?));
        env.insert("nargout".into(), V::S(Sc::num(nargout as f64)?));
        let mut g = Frame {
            env,
            src: r.src,
            caps: self.srcs[r.src].caps.clone(),
            hoist: f.hoist,
            in_fn: f.in_fn,
            dyn_depth: f.dyn_depth,
            loops: Vec::new(),
            dynloop: None,
            ends: Vec::new(),
            ret: None,
            ret_pending: f.ret.is_some() || f.ret_pending,
            outs: func.outs.clone(),
            depth: f.depth + 1,
        };
        self.exec_block(&mut g, &func.body)?;
        let label = &self.srcs[r.src].label;
        let who = if label.is_empty() {
            format!("`{name}`")
        } else {
            format!("`{name}` (`{label}`)")
        };
        let finals = self.final_outs(&mut g, func.at, nargout.max(1), Some(&who), None)?;
        let mut out = Vec::new();
        for (i, v) in finals.into_iter().enumerate().take(nargout.max(1)) {
            match v {
                Ok(v) => out.push(v),
                Err(_) if nargout == 0 => out.push(V::Empty),
                Err(Some(d)) => {
                    let (kind, msg) = lost_text(&d, &func.outs[i]);
                    return Err(self.e(f, ex.at, kind, msg));
                }
                Err(None) => {
                    return Err(self.e(
                        f,
                        ex.at,
                        Kind::Mismatch,
                        format!("the output `{}` of `{name}` is never set", func.outs[i]),
                    ));
                }
            }
        }
        Ok(out)
    }

    /// A formal bound to a non-atomic argument reads a quantity, so the argument is not
    /// repeated at every use.
    fn bind_formal(&mut self, f: &Frame, at: usize, name: &str, v: V) -> Result<V> {
        match v {
            V::S(s) if !s.un => Ok(V::S(self.hoist(f, at, name, true, false, s)?)),
            other => Ok(other),
        }
    }

    fn call_recursive(
        &mut self,
        f: &mut Frame,
        ex: &Ex,
        name: &str,
        r: FRef,
        func: &Func,
        vals: Vec<V>,
    ) -> Result<Vec<V>> {
        if func.outs.len() != 1 {
            return Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                format!("the recursive function `{name}` must have exactly one output"),
            ));
        }
        if vals.len() != func.params.len() || func.params.len() > 9 {
            return Err(self.e(
                f,
                ex.at,
                Kind::Unsupported,
                format!(
                    "the recursive function `{name}` must be called with all of its (at most 9) \
                     inputs, and `.ode` functions take them all"
                ),
            ));
        }
        let mut args = Vec::with_capacity(vals.len());
        let mut tn = Taint::default();
        for v in vals {
            let s = match self.as_vec(f, ex.at, v)? {
                V::S(s) if !s.un => s,
                _ => {
                    return Err(self.e(
                        f,
                        ex.at,
                        Kind::Unsupported,
                        format!(
                            "the recursive function `{name}` takes scalars, and a vector was passed"
                        ),
                    ));
                }
            };
            tn = tn.or(&s.tn);
            args.push(s.e);
        }
        let oname = self.emit_name(f, ex.at, name, r)?;
        let e = Expr::user_call(oname, args, true).map_err(|e| self.locate(f, ex.at, e))?;
        Ok(vec![V::S(Sc {
            e,
            k: None,
            tn,
            lg: false,
            un: false,
        })])
    }

    /// The `.ode` name of an emitted function; the body is built later, from `pending`.
    fn emit_name(&mut self, f: &Frame, at: usize, name: &str, r: FRef) -> Result<String> {
        if let Some(n) = self.emitted.get(&r) {
            return Ok(n.clone());
        }
        let lc = name.to_ascii_lowercase();
        let ode = if is_reserved(&lc) || self.used.contains(&lc) {
            let n = self.fresh(&format!("{name}_f"), true);
            self.warn(format!(
                "`{name}` is your own function, and `.ode` reserves that name or a quantity has it; \
                 it is written as `{n}` in the `.ode` text"
            ));
            n
        } else {
            self.used.insert(lc);
            name.to_string()
        };
        if self.emitted.len() >= MAX_USER_FUNCTIONS {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!("more than {MAX_USER_FUNCTIONS} recursive functions"),
            ));
        }
        self.emitted.insert(r, ode.clone());
        self.pending.push(r);
        Ok(ode)
    }

    /// Builds the `.ode` function of every recursive function that was called.
    pub fn emit_pending(&mut self) -> Result<()> {
        while let Some(r) = self.pending.pop() {
            let func = self.func(r);
            let ode = self.emitted[&r].clone();
            let mut env: HashMap<String, V> = HashMap::new();
            for (i, p) in func.params.iter().enumerate() {
                if let Some(p) = p {
                    env.insert(p.clone(), V::S(Sc::sym(Expr::var(formal(i + 1)))));
                }
            }
            env.insert("nargin".into(), V::S(Sc::num(func.params.len() as f64)?));
            env.insert("nargout".into(), V::S(Sc::num(1.0)?));
            let mut g = Frame {
                env,
                src: r.src,
                caps: self.srcs[r.src].caps.clone(),
                hoist: false,
                in_fn: true,
                dyn_depth: 0,
                loops: Vec::new(),
                dynloop: None,
                ends: Vec::new(),
                ret: None,
                ret_pending: false,
                outs: func.outs.clone(),
                depth: 0,
            };
            self.exec_block(&mut g, &func.body)?;
            let who = format!("`{}`", func.name);
            let finals = self.final_outs(&mut g, func.at, 1, Some(&who), None)?;
            let v = match finals.into_iter().next() {
                Some(Ok(v)) => v,
                Some(Err(Some(d))) => {
                    let (kind, msg) = lost_text(&d, &func.outs[0]);
                    return Err(self.err(r.src, func.at, kind, msg));
                }
                _ => {
                    return Err(self.err(
                        r.src,
                        func.at,
                        Kind::Mismatch,
                        format!("the output of `{}` is never set", func.name),
                    ));
                }
            };
            let sc = match v {
                V::S(s) if !s.un => s,
                _ => {
                    return Err(self.err(
                        r.src,
                        func.at,
                        Kind::Unsupported,
                        format!(
                            "the recursive function `{}` must return one scalar",
                            func.name
                        ),
                    ));
                }
            };
            self.functions.push(OdeFunction {
                name: ode,
                nparams: func.params.len(),
                body: sc.e,
                globals: false,
            });
        }
        Ok(())
    }

    // ---- statements ----------------------------------------------------------------------

    fn exec_block(&mut self, f: &mut Frame, body: &[St]) -> Result<Flow> {
        for st in body {
            match self.exec(f, st)? {
                Flow::Normal => {}
                other => return Ok(other),
            }
        }
        Ok(Flow::Normal)
    }

    fn exec(&mut self, f: &mut Frame, st: &St) -> Result<Flow> {
        self.enter(f, st.at)?;
        let r = self.exec_in(f, st);
        self.budget -= 1;
        r
    }

    fn exec_in(&mut self, f: &mut Frame, st: &St) -> Result<Flow> {
        self.tick(f, st.at)?;
        match &st.k {
            Sk::Assign { lhs, rhs } => {
                self.assign(f, st, lhs, rhs)?;
                Ok(Flow::Normal)
            }
            Sk::Expr(ex) => {
                self.expr_stmt(f, ex)?;
                Ok(Flow::Normal)
            }
            Sk::If { arms, els } => self.exec_if(f, st, arms, els.as_deref()),
            Sk::For { var, range, body } => self.exec_for(f, st, var, range, body),
            Sk::While { cond, body } => self.exec_while(f, st, cond, body),
            Sk::Break | Sk::Continue => {
                let word = if matches!(st.k, Sk::Break) {
                    "break"
                } else {
                    "continue"
                };
                let Some(&base) = f.loops.last() else {
                    return Err(self.e(f, st.at, Kind::Syntax, format!("`{word}` outside a loop")));
                };
                if f.dynloop == Some(f.loops.len()) {
                    // In the body of a loop that is written as functions, `break` and `continue`
                    // leave the trip like a `return` leaves a function: the pending exits carry the
                    // values of the carried variables, and `$brk` tells the two apart.
                    if word == "break" {
                        f.env.insert(BRK.to_string(), V::S(Sc::num(1.0)?));
                    }
                    return Ok(Flow::Return);
                }
                if f.dyn_depth > base {
                    self.retry_dynamic = true;
                    return Err(self.e(
                        f,
                        st.at,
                        Kind::Unsupported,
                        format!(
                            "`{word}` under a condition that depends on the state, time or a \
                             parameter is not translated; a `{word}` whose condition is known when \
                             the function is translated is"
                        ),
                    ));
                }
                Ok(if word == "break" {
                    Flow::Break
                } else {
                    Flow::Continue
                })
            }
            Sk::Return => {
                if f.dynloop.is_some() {
                    return Err(self.e(
                        f,
                        st.at,
                        Kind::Unsupported,
                        "`return` inside a loop whose trip count depends on the state, `t` or a \
                         parameter is not translated; set the result in the loop and leave it with \
                         `break`",
                    ));
                }
                if let Some(&first) = f.loops.first()
                    && f.dyn_depth > first
                {
                    return Err(self.e(
                        f,
                        st.at,
                        Kind::Unsupported,
                        "`return` inside a loop under a condition that depends on the state, time \
                         or a parameter is not translated",
                    ));
                }
                Ok(Flow::Return)
            }
        }
    }

    fn expr_stmt(&mut self, f: &mut Frame, ex: &Ex) -> Result<()> {
        // A call as a statement has no result to use: display, plot and the like.
        let head = match &ex.k {
            Ek::Index(b, _) => match &b.k {
                Ek::Name(n) => Some(n.as_str()),
                _ => None,
            },
            Ek::Name(n) => Some(n.as_str()),
            _ => None,
        };
        if let Some(n) = head
            && !f.env.contains_key(n)
            && !f.caps.vars.iter().any(|c| c.name == n)
        {
            let msg = if super::builtins::SIDE_EFFECTS.contains(&n) {
                format!("`{n}` prints, plots or stops the function; it is not translated")
            } else {
                format!(
                    "`{n}` is called as a statement, and its result is not used; assign the result to a variable"
                )
            };
            return Err(self.e(f, ex.at, Kind::Unsupported, msg));
        }
        self.eval(f, ex)?;
        Ok(())
    }

    fn assign(&mut self, f: &mut Frame, st: &St, lhs: &[Lhs], rhs: &Ex) -> Result<()> {
        if lhs.is_empty() {
            return Err(self.e(
                f,
                st.at,
                Kind::Syntax,
                "`[]` cannot be the target of a value; name a variable",
            ));
        }
        if lhs.len() > 1 {
            let vals = self.eval_multi(f, rhs, lhs.len())?;
            for (l, v) in lhs.iter().zip(vals) {
                if let Some(n) = &l.name {
                    self.set_var(f, l.at, n, v)?;
                }
            }
            return Ok(());
        }
        let l = &lhs[0];
        let Some(name) = &l.name else {
            return Err(self.e(
                f,
                st.at,
                Kind::Syntax,
                "`~` cannot be the target of one value",
            ));
        };
        let v = self.eval(f, rhs)?;
        match &l.idx {
            None => self.set_var(f, l.at, name, v),
            Some(args) => self.set_index(f, l.at, name, args, v),
        }
    }

    fn eval_multi(&mut self, f: &mut Frame, ex: &Ex, nargout: usize) -> Result<Vec<V>> {
        if let Ek::Index(b, args) = &ex.k
            && let Ek::Name(n) = &b.k
            && !f.env.contains_key(n)
            && !f.caps.vars.iter().any(|c| &c.name == n)
        {
            let outs = self.index_or_call(f, ex, b, args, nargout)?;
            if outs.len() < nargout {
                return Err(self.e(
                    f,
                    ex.at,
                    Kind::Mismatch,
                    format!(
                        "the call gives {} output(s), but {nargout} are asked for",
                        outs.len()
                    ),
                ));
            }
            return Ok(outs);
        }
        Err(self.e(
            f,
            ex.at,
            Kind::Unsupported,
            "several outputs on the left need a call to a function (your own, or `size`)",
        ))
    }

    /// `name = v`.
    fn set_var(&mut self, f: &mut Frame, at: usize, name: &str, v: V) -> Result<()> {
        let v = match v {
            V::S(s) if !s.un => V::S(self.hoist(f, at, name, true, false, s)?),
            V::Vec(e, row) => {
                let mut out = Vec::with_capacity(e.len());
                for s in e {
                    out.push(self.deep_hoist(f, at, name, s)?);
                }
                V::Vec(out.into(), row)
            }
            other => other,
        };
        f.env.insert(name.to_string(), v);
        Ok(())
    }

    /// Elements that grow past a depth become quantities, so a long accumulation stays shallow.
    fn deep_hoist(&mut self, f: &Frame, at: usize, name: &str, s: Sc) -> Result<Sc> {
        if s.e.depth() > 24 {
            self.hoist(f, at, name, false, false, s)
        } else {
            Ok(s)
        }
    }

    fn set_index(&mut self, f: &mut Frame, at: usize, name: &str, args: &[Ex], v: V) -> Result<()> {
        if matches!(f.env.get(name), Some(V::Poison(_))) {
            // Raises the error that says why the variable has no value.
            self.read_name(f, at, name)?;
        }
        let cur = match f.env.get(name) {
            Some(V::Poison(_)) | None => V::Empty,
            Some(v) => v.clone(),
        };
        let absent = matches!(cur, V::Empty);
        // A copy of the state or parameter vector is an ordinary vector once it changes.
        let cur = self.as_vec(f, at, cur)?;
        let (mut elems, mut row) = match cur {
            V::Empty => (Vec::new(), true),
            V::S(s) => (vec![s], true),
            V::Vec(e, r) => (e.into_vec(), r),
            _ => {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    format!("`{name}` cannot be indexed on the left"),
                ));
            }
        };
        let two = args.len() == 2;
        let args = match args {
            [_, b] if (!row || elems.len() < 2) && self.second_index_is_one(f, b, name)? => {
                row = false;
                &args[..1]
            }
            _ => args,
        };
        if args.len() != 1 {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}(i,j) = ...` indexes a matrix; use `{name}(k)`"),
            ));
        }
        // `x(:) = ...` and `x(:,1) = ...` name every element there is; no index is read.
        let all = matches!(args[0].k, Ek::Colon);
        let ids: Vec<Sc> = if all {
            Vec::new()
        } else {
            // Indices may grow the vector by one: they are checked against length + 1.
            f.ends.push(elems.len());
            let iv = self.eval(f, &args[0]);
            f.ends.pop();
            match self.as_vec(f, at, iv?)? {
                V::S(s) => vec![s],
                V::Vec(e, _) => e.into_vec(),
                _ => {
                    return Err(self.e(
                        f,
                        args[0].at,
                        Kind::Unsupported,
                        "an index must be numbers",
                    ));
                }
            }
        };
        let v = self.as_vec(f, at, v)?;
        // The places of a colon are the elements `x` has; `x(:,1)` of a variable without a
        // value becomes the column that is assigned.
        let places = match (all, elems.len(), &v) {
            (false, ..) => ids.len(),
            (true, 0, V::S(_)) if two && absent => 1,
            (true, 0, V::Vec(e, _)) if two && absent && !e.is_empty() => e.len(),
            (true, 0, _) => {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    format!(
                        "`{name}(:) = ...` is translated when `{name}` already has its elements; \
                         create it first, for example `{name} = zeros(n,1)`, or write \
                         `{name} = ...` for the whole vector"
                    ),
                ));
            }
            (true, n, _) => n,
        };
        let vals: Vec<Sc> = match v {
            V::S(s) => vec![s; places],
            V::Vec(e, _) => e.into_vec(),
            V::Empty => {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "deleting elements with `= []` is not translated",
                ));
            }
            _ => {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "this value cannot be stored in a vector",
                ));
            }
        };
        if vals.len() != places {
            return Err(self.e(
                f,
                at,
                Kind::Mismatch,
                format!("{} values are assigned to {places} places", vals.len()),
            ));
        }
        let ids = if all {
            (1..=places)
                .map(|i| Sc::num(i as f64))
                .collect::<Result<Vec<_>>>()?
        } else {
            ids
        };
        for (s, val) in ids.iter().zip(vals) {
            if s.lg {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "logical indexing is not translated",
                ));
            }
            let k = self.whole(f, at, s, &format!("an index of `{name}`"))?;
            if k < 1.0 {
                return Err(self.e(
                    f,
                    at,
                    Kind::Mismatch,
                    format!("`{name}({})`: indices start at 1", pc_ode::format_number(k)),
                ));
            }
            let i = k as usize;
            if !val.un && !val.lg && !elems.is_empty() && elems.iter().all(|e| e.lg && !e.un) {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    format!(
                        "assigning a number that is not logical into the logical vector `{name}` \
                         changes its class in a way the importer has not checked; start from a \
                         numeric vector (`double(...)`)"
                    ),
                ));
            }
            let val = if val.un {
                val
            } else {
                self.deep_hoist(f, at, name, val)?
            };
            if i <= elems.len() {
                elems[i - 1] = val;
            } else if i == elems.len() + 1 {
                if elems.len() >= MAX_LOOP_TRIPS {
                    return Err(self.e(
                        f,
                        at,
                        Kind::TooLarge,
                        "a vector with more than 10000 elements",
                    ));
                }
                elems.push(val);
            } else {
                return Err(self.e(
                    f,
                    at,
                    Kind::Mismatch,
                    format!("`{name}({i})` would leave a gap after element {}; MATLAB fills it with zeros and the importer does not", elems.len()),
                ));
            }
        }
        f.env.insert(name.to_string(), norm_keep(elems, row));
        Ok(())
    }

    fn exec_if(
        &mut self,
        f: &mut Frame,
        st: &St,
        arms: &[(Ex, Vec<St>)],
        els: Option<&[St]>,
    ) -> Result<Flow> {
        // `elseif` is an `if` in the else branch. A condition known now is decided in a loop,
        // so a long `elseif` chain does not recurse.
        let mut arms = arms;
        let (c, body) = loop {
            let (cond, body) = &arms[0];
            let cv = self.eval(f, cond)?;
            let c = self.truth(f, cond.at, cv)?;
            let rest_arms = &arms[1..];
            let Some(k) = c.k else {
                break (c, body);
            };
            let tainted = !c.tn.is_none();
            let ctl = tainted
                && (has_ctl(body)
                    || rest_arms.iter().any(|(_, b)| has_ctl(b))
                    || els.is_some_and(has_ctl));
            if tainted && !ctl {
                break (c, body);
            }
            for p in self.taint_names(&c.tn) {
                self.structural.insert(p.clone());
                self.warn(format!(
                    "the condition at line {} depends on the captured parameter `{p}`, and its \
                     branches hold `break`, `continue`, `return` or a loop, so it is decided \
                     now with the value {}; varying `{p}` does not change the branch",
                    line_col(&self.srcs[f.src].text, cond.at).0,
                    pc_ode::format_number(k)
                ));
            }
            if k != 0.0 {
                return self.exec_block(f, body);
            }
            if rest_arms.is_empty() {
                return match els {
                    Some(e) => self.exec_block(f, e),
                    None => Ok(Flow::Normal),
                };
            }
            arms = rest_arms;
        };
        let rest_arms = &arms[1..];
        let run_else = |it: &mut Interp<'a>, f: &mut Frame| -> Result<Flow> {
            if !rest_arms.is_empty() {
                it.exec_if(f, st, rest_arms, els)
            } else if let Some(e) = els {
                it.exec_block(f, e)
            } else {
                Ok(Flow::Normal)
            }
        };
        // An unknown condition: both branches run on copies, then the variables merge.
        if f.dyn_depth >= MAX_DYN_NEST {
            return Err(self.e(f, st.at, Kind::TooLarge, format!("`if` statements with a run-time condition are nested more than {MAX_DYN_NEST} levels deep")));
        }
        self.check_copy(f, st.at, &f.env)?;
        let before = f.env.clone();
        let saved_ret = f.ret.take();
        f.dyn_depth += 1;
        let ft = self.exec_block(f, body);
        let (env_t, ret_t) = (std::mem::replace(&mut f.env, before), f.ret.take());
        let ft = ft?;
        let (pos_l, pos_c) = line_col(&self.srcs[f.src].text, st.at);
        let arm_t = self.arm_return(f, &env_t, ft, ret_t, (pos_l, pos_c))?;
        let fe = run_else(self, f);
        let (env_e, ret_e) = (std::mem::take(&mut f.env), f.ret.take());
        f.dyn_depth -= 1;
        let fe = fe?;
        let arm_e = self.arm_return(f, &env_e, fe, ret_e, (pos_l, pos_c))?;
        let ce = c.e.clone();
        let ret_t_flag = arm_t.as_ref().map(|r| r.flag.clone());
        let ret_e_flag = arm_e.as_ref().map(|r| r.flag.clone());
        // Variables merge from the arms that fall through.
        let t_falls = ft != Flow::Return && !matches!(&ret_t_flag, Some(e) if is_one(e));
        let e_falls = fe != Flow::Return && !matches!(&ret_e_flag, Some(e) if is_one(e));
        f.env = match (t_falls, e_falls) {
            (true, true) => self.merge_env(f, st.at, &ce, c.lg, env_t, env_e, (pos_l, pos_c))?,
            (true, false) => env_t,
            (false, true) => env_e,
            (false, false) => env_e,
        };
        // The returns of the arms join the returns before the `if`.
        let new = self.combine_arm_returns(f, st.at, &ce, arm_t, arm_e, (pos_l, pos_c))?;
        f.ret = self.chain_returns(f, st.at, saved_ret, new)?;
        Ok(if !t_falls && !e_falls {
            Flow::Return
        } else {
            Flow::Normal
        })
    }

    /// What an arm returns: its pending returns, plus a certain return when it ended in `return`.
    fn arm_return(
        &mut self,
        f: &Frame,
        env: &HashMap<String, V>,
        flow: Flow,
        ret: Option<Ret>,
        pos: (u32, u32),
    ) -> Result<Option<Ret>> {
        if flow != Flow::Return {
            return Ok(ret);
        }
        let now = Ret {
            flag: Expr::num(1.0)?,
            outs: out_values(env, &f.outs),
            at: pos,
        };
        Ok(Some(match ret {
            None => now,
            Some(r) => self.sequence_ret(f, 0, r, now)?,
        }))
    }

    /// `first` returns when its flag holds, else `second` is what the code returns.
    fn sequence_ret(&mut self, f: &Frame, at: usize, first: Ret, second: Ret) -> Result<Ret> {
        let flag = if is_one(&first.flag) && is_one(&second.flag) {
            first.flag.clone()
        } else {
            Expr::bin(Op::Or, first.flag.clone(), second.flag.clone())
                .map_err(|e| self.locate(f, at, e))?
        };
        let mut outs = Vec::new();
        for (a, b) in first.outs.iter().zip(&second.outs) {
            let pos = if matches!(a, Out::Unset) {
                first.at
            } else {
                second.at
            };
            let name = &f.outs[outs.len()];
            outs.push(self.combine(f, at, &first.flag, pos, name, a, b)?);
        }
        Ok(Ret {
            flag,
            outs,
            at: first.at,
        })
    }

    fn chain_returns(
        &mut self,
        f: &Frame,
        at: usize,
        before: Option<Ret>,
        new: Option<Ret>,
    ) -> Result<Option<Ret>> {
        Ok(match (before, new) {
            (None, n) => n,
            (b, None) => b,
            (Some(b), Some(n)) => Some(self.sequence_ret(f, at, b, n)?),
        })
    }

    fn combine_arm_returns(
        &mut self,
        f: &Frame,
        at: usize,
        c: &Expr,
        t: Option<Ret>,
        e: Option<Ret>,
        pos: (u32, u32),
    ) -> Result<Option<Ret>> {
        Ok(match (t, e) {
            (None, None) => None,
            (Some(t), None) => {
                let flag = Expr::bin(Op::And, c.clone(), t.flag.clone())
                    .map_err(|er| self.locate(f, at, er))?;
                Some(Ret {
                    flag,
                    outs: t.outs,
                    at: pos,
                })
            }
            (None, Some(e)) => {
                let nc = Expr::logical_not(c.clone()).map_err(|er| self.locate(f, at, er))?;
                let flag =
                    Expr::bin(Op::And, nc, e.flag.clone()).map_err(|er| self.locate(f, at, er))?;
                Some(Ret {
                    flag,
                    outs: e.outs,
                    at: pos,
                })
            }
            (Some(t), Some(e)) => {
                let flag = Expr::cond(c.clone(), t.flag.clone(), e.flag.clone())
                    .map_err(|er| self.locate(f, at, er))?;
                let mut outs = Vec::new();
                for (a, b) in t.outs.iter().zip(&e.outs) {
                    let name = &f.outs[outs.len()];
                    outs.push(self.combine(f, at, c, pos, name, a, b)?);
                }
                Some(Ret {
                    flag,
                    outs,
                    at: pos,
                })
            }
        })
    }

    /// One output where `c` holds (`a`) and where it does not (`b`). `pos` is the `if` behind a
    /// way on which the output is not set.
    #[allow(clippy::too_many_arguments)]
    fn combine(
        &mut self,
        f: &Frame,
        at: usize,
        c: &Expr,
        pos: (u32, u32),
        name: &str,
        a: &Out,
        b: &Out,
    ) -> Result<Out> {
        Ok(match (a, b) {
            (Out::Lost(d), _) | (_, Out::Lost(d)) => Out::Lost(d.clone()),
            (Out::Unset, Out::Unset) => Out::Unset,
            (
                Out::Set {
                    part,
                    full,
                    gap,
                    dead,
                },
                Out::Unset,
            )
            | (
                Out::Unset,
                Out::Set {
                    part,
                    full,
                    gap,
                    dead,
                },
            ) => Out::Set {
                part: part.clone(),
                full: *full,
                gap: gap.or(Some(pos)),
                dead: dead.clone(),
            },
            (
                Out::Set {
                    part: x,
                    full: fx,
                    gap: gx,
                    dead: dx,
                },
                Out::Set {
                    part: y,
                    full: fy,
                    gap: gy,
                    dead: dy,
                },
            ) => {
                let part = match (&x.node, &y.node) {
                    // Two plain values are selected at once, as before.
                    (PNode::Is(p), PNode::Is(q)) if *fx && *fy => {
                        if one_way_element(p, q) {
                            let msg = one_way_text(name, Some(pos));
                            return Err(self.e(f, at, Kind::Mismatch, msg));
                        }
                        // Nothing reads the output of the entry function again: a row on
                        // one way and a column on the other are the same equations, as in
                        // `materialize`.
                        Some(Part::is(match (p, q) {
                            (V::Vec(a, ra), V::Vec(b, rb))
                                if f.depth == 0 && !f.in_fn && ra != rb =>
                            {
                                let a = V::Vec(a.clone(), false);
                                let b = V::Vec(b.clone(), false);
                                self.select_value(f, at, c, &a, &b)?
                            }
                            _ => self.select_value(f, at, c, p, q)?,
                        }))
                    }
                    _ => Part::sel(c, x, y, false),
                };
                let dead = dx.as_ref().or(dy.as_ref()).cloned();
                match part {
                    Some(part) => Out::Set {
                        part,
                        full: *fx || *fy,
                        gap: gx.or(*gy),
                        dead,
                    },
                    None => {
                        let mut d = match dead {
                            Some(d) => Dead {
                                name: d.name.clone(),
                                why: d.why.clone(),
                                part: None,
                                cut: false,
                            },
                            None => Dead {
                                name: String::new(),
                                why: Why::OneBranch {
                                    line: pos.0,
                                    col: pos.1,
                                },
                                part: None,
                                cut: false,
                            },
                        };
                        d.cut = true;
                        Out::Lost(Some(Rc::new(d)))
                    }
                }
            }
        })
    }

    /// The final values of the first `wanted` output variables, with the pending returns applied.
    /// An output the model cannot give is an error value, with the reason when there is one.
    /// `who` names the function in the warning about a way that sets no value; the pass over
    /// the body of a loop gives `None`.
    fn final_outs(
        &mut self,
        f: &mut Frame,
        at: usize,
        wanted: usize,
        who: Option<&str>,
        states: Option<usize>,
    ) -> Result<Vec<std::result::Result<V, Option<Rc<Dead>>>>> {
        let mut outs = out_values(&f.env, &f.outs);
        if let Some(r) = f.ret.take() {
            for ((now, early), name) in outs.iter_mut().zip(&r.outs).zip(&f.outs) {
                *now = self.combine(f, at, &r.flag, r.at, name, early, now)?;
            }
        }
        let mut done = Vec::with_capacity(outs.len());
        let mut memo = HashMap::new();
        for (i, o) in outs.iter().enumerate() {
            done.push(match o {
                Out::Set {
                    part,
                    full: true,
                    gap,
                    ..
                } if i < wanted => {
                    let name = f.outs[i].clone();
                    if let (Some(who), Some((line, col))) = (who, gap) {
                        self.warn(format!(
                            "the output `{name}` may be unset on some way through {who}: the `if` \
                             at line {line}, column {col} can leave it without a value. MATLAB \
                             stops with an error where that happens, and the model gives the value \
                             of another way there; add an `else`, or give `{name}` a value before \
                             the first `if`"
                        ));
                    }
                    // Only the derivative has one length that MATLAB accepts.
                    let len = states.filter(|_| i == 0);
                    let mut other = false;
                    let v = self.materialize(f, at, &name, part, len, &mut other, &mut memo)?;
                    if let (true, Some(n)) = (other, len) {
                        self.warn(format!(
                            "the output `{name}` does not have {n} elements, one per state, on some \
                             way through the function. MATLAB's solvers stop with an error where \
                             that happens, and the model gives the value of another way there; give \
                             `{name}` all its elements before the first `if`"
                        ));
                    }
                    Ok(v)
                }
                Out::Set { dead, .. } | Out::Lost(dead) => Err(dead.clone()),
                Out::Unset => Err(None),
            });
        }
        Ok(done)
    }

    /// Makes the expression of a partial value. With `len`, a way whose value does not have
    /// that many elements is one on which MATLAB's solvers stop: the other side is taken and `other` is
    /// set.
    #[allow(clippy::too_many_arguments)]
    fn materialize(
        &mut self,
        f: &Frame,
        at: usize,
        name: &str,
        p: &Rc<Part>,
        len: Option<usize>,
        other: &mut bool,
        memo: &mut HashMap<*const Part, V>,
    ) -> Result<V> {
        let (c, a, b) = match &p.node {
            PNode::Is(v) => return Ok(v.clone()),
            PNode::Sel(c, a, b) => (c, a, b),
        };
        let key = Rc::as_ptr(p);
        if let Some(v) = memo.get(&key) {
            return Ok(v.clone());
        }
        let mut x = self.materialize(f, at, name, a, len, other, memo)?;
        let mut y = self.materialize(f, at, name, b, len, other, memo)?;
        if let Some(n) = len
            && let (Some(k), Some(m)) = (elements(&x, n), elements(&y, n))
        {
            if k != m {
                // A wrong length that the variable has outright is not dropped: the select below
                // refuses it.
                let wrong = if m == n { a } else { b };
                if !(p.plain && wrong.plain) {
                    *other = true;
                    let v = if m == n { y } else { x };
                    memo.insert(key, v.clone());
                    return Ok(v);
                }
            }
            // A row and a column hold the same equations.
            for v in [&mut x, &mut y] {
                if let V::Vec(_, row) = v {
                    *row = false;
                }
            }
        }
        if one_way_element(&x, &y) {
            return Err(self.e(f, at, Kind::Mismatch, one_way_text(name, None)));
        }
        let v = match self.select_value(f, at, c, &x, &y)? {
            V::S(s) => V::S(self.shorten(f, at, name, s)?),
            V::Vec(e, row) => {
                let mut out = Vec::with_capacity(e.len());
                for s in e {
                    out.push(self.shorten(f, at, name, s)?);
                }
                V::Vec(out.into(), row)
            }
            rest => rest,
        };
        memo.insert(key, v.clone());
        Ok(v)
    }

    /// A long value becomes a quantity, so that what reads it stays short.
    fn shorten(&mut self, f: &Frame, at: usize, name: &str, s: Sc) -> Result<Sc> {
        if s.e.depth() > 24 || s.e.size() > 64 {
            self.hoist(f, at, name, false, false, s)
        } else {
            Ok(s)
        }
    }

    /// `(if(c)then(a)else(b))` on values, elementwise for vectors.
    fn select_value(&mut self, f: &Frame, at: usize, c: &Expr, a: &V, b: &V) -> Result<V> {
        match (a, b) {
            (V::State | V::Param, _) | (_, V::State | V::Param) => {
                let a = self.as_vec(f, at, a.clone())?;
                let b = self.as_vec(f, at, b.clone())?;
                self.select_value(f, at, c, &a, &b)
            }
            (V::S(x), V::S(y)) => Ok(V::S(self.select_sc(f, at, "", c, x, y)?)),
            (V::Vec(x, rx), V::Vec(y, ry)) if x.len() == y.len() && rx == ry => {
                let mut out = Vec::with_capacity(x.len());
                for (p, q) in x.iter().zip(y) {
                    out.push(self.select_sc(f, at, "", c, p, q)?);
                }
                Ok(V::Vec(out.into(), *rx))
            }
            (V::Empty, V::Empty) => Ok(V::Empty),
            _ => Err(self.e(
                f,
                at,
                Kind::Mismatch,
                "the outputs differ in size or kind between the paths of the function; give the \
                 output the same size and orientation on every way: before each `return`, give \
                 the full value, for two elements for example `[0;0]`",
            )),
        }
    }

    fn select_sc(
        &mut self,
        f: &Frame,
        at: usize,
        base: &str,
        c: &Expr,
        x: &Sc,
        y: &Sc,
    ) -> Result<Sc> {
        if x.un != y.un {
            return Err(self.e(f, at, Kind::Mismatch, one_way_text("the output", None)));
        }
        if x.e == y.e {
            return Ok(Sc {
                lg: x.lg && y.lg,
                ..x.clone()
            });
        }
        let e =
            Expr::cond(c.clone(), x.e.clone(), y.e.clone()).map_err(|er| self.locate(f, at, er))?;
        let k = match (x.k, y.k) {
            (Some(a), Some(b)) if a == b && x.tn.is_none() && y.tn.is_none() => Some(a),
            _ => None,
        };
        let sc = Sc {
            e,
            k,
            tn: x.tn.or(&y.tn),
            lg: x.lg && y.lg,
            un: false,
        };
        if base.is_empty() {
            Ok(sc)
        } else {
            self.hoist(f, at, base, false, true, sc)
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn merge_env(
        &mut self,
        f: &Frame,
        at: usize,
        c: &Expr,
        _clg: bool,
        mut t: HashMap<String, V>,
        mut e: HashMap<String, V>,
        pos: (u32, u32),
    ) -> Result<HashMap<String, V>> {
        let mut names: Vec<String> = t.keys().chain(e.keys()).cloned().collect();
        names.sort();
        names.dedup();
        let mut out = HashMap::with_capacity(names.len());
        for n in names {
            // Only an output keeps the value it has on the ways that set it.
            let keep = f.outs.contains(&n);
            let merged = match (t.remove(&n), e.remove(&n)) {
                (Some(a), Some(b)) => {
                    let was_cut = [&a, &b].iter().any(|v| matches!(v, V::Poison(d) if d.cut));
                    let partial = keep && (matches!(a, V::Poison(_)) || matches!(b, V::Poison(_)));
                    let parts = partial.then(|| (part_of(&a), part_of(&b)));
                    // The reason reported is that of the side whose value cannot be given.
                    let lost = match (&parts, &a, &b) {
                        (Some((None, _)), V::Poison(d), _) | (Some((_, None)), _, V::Poison(d)) => {
                            Some(d.why.clone())
                        }
                        _ => None,
                    };
                    match (self.merge_value(f, at, &n, c, a, b, pos)?, parts) {
                        (V::Poison(d), Some((x, y))) => {
                            let sel = x.zip(y).map(|(x, y)| Part::sel(c, &x, &y, true));
                            V::Poison(Rc::new(Dead {
                                name: n.clone(),
                                why: lost.unwrap_or_else(|| d.why.clone()),
                                cut: was_cut || matches!(sel, Some(None)),
                                part: sel.flatten(),
                            }))
                        }
                        (m, _) => m,
                    }
                }
                (Some(a), None) | (None, Some(a)) => V::Poison(Rc::new(Dead {
                    name: n.clone(),
                    why: Why::OneBranch {
                        line: pos.0,
                        col: pos.1,
                    },
                    cut: matches!(&a, V::Poison(d) if d.cut),
                    part: match a {
                        _ if !keep => None,
                        V::Poison(d) => d.part.clone(),
                        v => Some(Part::leaf(v, false)),
                    },
                })),
                (None, None) => continue,
            };
            out.insert(n, merged);
        }
        Ok(out)
    }

    #[allow(clippy::too_many_arguments)]
    fn merge_value(
        &mut self,
        f: &Frame,
        at: usize,
        name: &str,
        c: &Expr,
        a: V,
        b: V,
        pos: (u32, u32),
    ) -> Result<V> {
        // A `zeros` element set on one side only.
        let poison = || {
            V::Poison(Rc::new(Dead {
                name: name.to_string(),
                why: Why::OneElement {
                    line: pos.0,
                    col: pos.1,
                },
                part: None,
                cut: false,
            }))
        };
        match (a, b) {
            (V::Poison(p), _) | (_, V::Poison(p)) => Ok(V::Poison(p)),
            (V::S(x), V::S(y)) => {
                if x.un != y.un {
                    return Ok(poison());
                }
                Ok(V::S(self.select_sc(f, at, name, c, &x, &y)?))
            }
            (V::Vec(x, rx), V::Vec(y, ry)) => {
                if x.len() == y.len() && rx != ry {
                    let shape = |row| if row { "row" } else { "column" };
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        format!(
                            "`{name}` is a {} vector in the then-branch and a {} vector in the \
                             else-branch; give both the same orientation, for example with `(:)`",
                            shape(rx),
                            shape(ry)
                        ),
                    ));
                }
                if x.len() != y.len() {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Mismatch,
                        format!(
                            "`{name}` has {} elements in the then-branch and {} in the else-branch",
                            x.len(),
                            y.len()
                        ),
                    ));
                }
                let mut out = Vec::with_capacity(x.len());
                for (p, q) in x.iter().zip(&y) {
                    if p.un != q.un {
                        return Ok(poison());
                    }
                    out.push(self.select_sc(f, at, name, c, p, q)?);
                }
                Ok(V::Vec(out.into(), rx))
            }
            (V::Empty, V::Empty) => Ok(V::Empty),
            (V::State, V::State) => Ok(V::State),
            (V::Param, V::Param) => Ok(V::Param),
            // The argument vector on one side and computed elements on the other: element by
            // element, like any two vectors.
            (a @ (V::State | V::Param), b @ (V::S(_) | V::Vec(..) | V::State | V::Param))
            | (a @ (V::S(_) | V::Vec(..)), b @ (V::State | V::Param)) => {
                let a = self.as_vec(f, at, a)?;
                let b = self.as_vec(f, at, b)?;
                self.merge_value(f, at, name, c, a, b, pos)
            }
            (V::Clo(x), V::Clo(y)) if Rc::ptr_eq(&x, &y) => Ok(V::Clo(x)),
            (V::Clo(_), _) | (_, V::Clo(_)) => Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!("`{name}` is a different function handle in the two branches of an `if`"),
            )),
            _ => Err(self.e(
                f,
                at,
                Kind::Mismatch,
                format!("`{name}` is a different kind of value in the two branches of an `if`"),
            )),
        }
    }

    // ---- loops ---------------------------------------------------------------------------

    /// What a loop that may be restarted as functions must put back: the variables, the pending
    /// returns, the nesting and the fixed quantities made so far.
    fn snapshot(&self, f: &Frame, body: &[St]) -> Option<Snap> {
        if f.in_fn || !has_break_or_continue(body) {
            return None;
        }
        Some(Snap {
            env: f.env.clone(),
            ret: f.ret.clone(),
            dyn_depth: f.dyn_depth,
            loops: f.loops.len(),
            ends: f.ends.len(),
            fixed: self.fixed.len(),
        })
    }

    fn rollback(&mut self, f: &mut Frame, s: Snap) {
        f.env = s.env;
        f.ret = s.ret;
        f.dyn_depth = s.dyn_depth;
        f.loops.truncate(s.loops);
        f.ends.truncate(s.ends);
        for q in self.fixed.drain(s.fixed..) {
            self.fdepth.remove(&q.name);
            self.out_fixed.remove(&q.name);
            self.integral.remove(&q.name);
        }
    }

    fn exec_for(
        &mut self,
        f: &mut Frame,
        st: &St,
        var: &str,
        range: &Ex,
        body: &[St],
    ) -> Result<Flow> {
        let snap = self.snapshot(f, body);
        if snap.is_some() {
            self.check_live(f, st.at, 0)?;
        }
        // The values of the loop are read once, before the first trip.
        let mut parts: Option<[Sc; 3]> = None;
        let values: Vec<Sc> = if let Ek::Range(a, s, b) = &range.k {
            let scs = self.range_scs(f, range, a, s.as_deref(), b)?;
            if scs.iter().any(|s| s.k.is_none()) {
                return self.exec_dynamic(
                    f,
                    st,
                    Loop::For {
                        var,
                        scs: Box::new(scs),
                    },
                    body,
                );
            }
            let (lo, step, hi) = self.known_parts(f, range, &scs)?;
            let n = range_count(lo, step, hi);
            if n > MAX_LOOP_TRIPS as u64 {
                // `range_count` saturates, and no count below 2^64 rounds to u64::MAX.
                let times = if n == u64::MAX {
                    "at least 2^64 - 1".to_string()
                } else {
                    n.to_string()
                };
                return Err(self.e(
                    f,
                    range.at,
                    Kind::TooLarge,
                    format!("the loop runs {times} times, more than the limit of {MAX_LOOP_TRIPS}"),
                ));
            }
            parts = Some([Sc::num(lo)?, Sc::num(step)?, Sc::num(hi)?]);
            let mut v = Vec::with_capacity(n as usize);
            for i in 0..n {
                v.push(Sc::num(lo + step * i as f64)?);
            }
            v
        } else {
            let v = self.eval(f, range)?;
            match self.as_vec(f, range.at, v)? {
                V::S(s) => vec![s],
                V::Empty => Vec::new(),
                V::Vec(e, true) => e.into_vec(),
                V::Vec(e, false) if e.len() == 1 => e.into_vec(),
                V::Vec(e, false) => {
                    return Err(self.e(
                        f,
                        range.at,
                        Kind::Unsupported,
                        format!(
                            "`for` over a column vector or a matrix runs once per column ({} elements \
                             here); write `for v = x.'` to loop over the elements",
                            e.len()
                        ),
                    ));
                }
                _ => {
                    return Err(self.e(
                        f,
                        range.at,
                        Kind::Unsupported,
                        "this value cannot be looped over",
                    ));
                }
            }
        };
        let depth0 = f.loops.len();
        f.loops.push(f.dyn_depth);
        let mut result = Flow::Normal;
        let mut ran = false;
        for v in values {
            ran = true;
            self.tick(f, st.at)?;
            f.env.insert(var.to_string(), V::S(v));
            match self.exec_block(f, body) {
                Ok(Flow::Break) => break,
                Ok(Flow::Return) => {
                    result = Flow::Return;
                    break;
                }
                Ok(_) => {}
                Err(e) => {
                    let retry = std::mem::take(&mut self.retry_dynamic);
                    f.loops.truncate(depth0);
                    if retry && let (Some(s), Some(scs)) = (snap, parts) {
                        // A `break` or `continue` under a condition that is not known now: the
                        // loop runs again from its start, as functions.
                        self.rollback(f, s);
                        return self.exec_dynamic(
                            f,
                            st,
                            Loop::For {
                                var,
                                scs: Box::new(scs),
                            },
                            body,
                        );
                    }
                    return Err(e);
                }
            }
        }
        f.loops.truncate(depth0);
        if !ran {
            f.env
                .insert(var.to_string(), V::poison(var, Why::EmptyLoop));
        }
        Ok(result)
    }

    fn exec_while(&mut self, f: &mut Frame, st: &St, cond: &Ex, body: &[St]) -> Result<Flow> {
        let snap = self.snapshot(f, body);
        if snap.is_some() {
            self.check_live(f, st.at, 0)?;
        }
        let depth0 = f.loops.len();
        f.loops.push(f.dyn_depth);
        let mut trips = 0usize;
        enum End {
            Done(Result<Flow>),
            Dynamic,
            Retry,
        }
        let end = loop {
            self.tick(f, st.at)?;
            let cv = self.eval(f, cond)?;
            let c = self.truth(f, cond.at, cv)?;
            // A condition that is not known now, or that reads a captured parameter, makes the
            // rest of the loop a set of functions.
            let Some(k) = c.k.filter(|_| c.tn.is_none()) else {
                break End::Dynamic;
            };
            if k == 0.0 {
                break End::Done(Ok(Flow::Normal));
            }
            trips += 1;
            if trips > MAX_LOOP_TRIPS {
                break End::Done(Err(self.e(
                    f,
                    st.at,
                    Kind::TooLarge,
                    format!("the loop runs more than {MAX_LOOP_TRIPS} times"),
                )));
            }
            match self.exec_block(f, body) {
                Ok(Flow::Break) => break End::Done(Ok(Flow::Normal)),
                Ok(Flow::Return) => break End::Done(Ok(Flow::Return)),
                Ok(_) => {}
                Err(e) => {
                    let retry = std::mem::take(&mut self.retry_dynamic);
                    if retry && snap.is_some() {
                        break End::Retry;
                    }
                    break End::Done(Err(e));
                }
            }
        };
        f.loops.truncate(depth0);
        match end {
            End::Done(r) => r,
            End::Dynamic => self.exec_dynamic(f, st, Loop::While(cond), body),
            End::Retry => {
                if let Some(s) = snap {
                    self.rollback(f, s);
                }
                self.exec_dynamic(f, st, Loop::While(cond), body)
            }
        }
    }

    /// True when `e` is a whole number for every state, time and parameter.
    fn is_integral(&self, e: &Expr) -> bool {
        match &e.node {
            Node::Num(v) => v.fract() == 0.0,
            Node::Var(n) => self.integral.contains(n),
            Node::Neg(a) => self.is_integral(a),
            Node::Bin(Op::Add | Op::Sub | Op::Mul, a, b) => {
                self.is_integral(a) && self.is_integral(b)
            }
            Node::Call(n, args) => {
                matches!(n.as_str(), "flr" | "ceil" | "sign")
                    || (matches!(n.as_str(), "abs" | "min" | "max")
                        && args.iter().all(|a| self.is_integral(a)))
            }
            Node::UserCall(n, _, _) => matches!(n.as_str(), "pc_fix" | "pc_round" | "pc_rnd"),
            Node::If(_, a, b) => self.is_integral(a) && self.is_integral(b),
            _ => false,
        }
    }

    /// A loop whose trip count is not known when the function is translated, written as `.ode`
    /// functions. One trip is one call: for each variable the loop changes, a function
    /// `lpNvI(args)` takes the values of all the carried variables and returns the value of
    /// variable I once the loop ends, `if(cond)then(lpNvI(next values))else(own value)`. The body
    /// runs once on symbolic values, with the carried variables bound to the formals.
    fn exec_dynamic(&mut self, f: &mut Frame, st: &St, lp: Loop<'_>, body: &[St]) -> Result<Flow> {
        self.slot_tried = false;
        match self.exec_dynamic_go(f, st, &lp, body, true) {
            // A body that makes the loop variable a vector on some paths and a number on others
            // cannot give it a slot. Without the slot the loop is as it was before the slot, and
            // the variable has no value after it.
            Err(e) if e.kind == Kind::Mismatch && self.slot_tried => {
                self.exec_dynamic_go(f, st, &lp, body, false)
            }
            r => r,
        }
    }

    /// The work of [`Interp::exec_dynamic`]. `slot` is false when the loop variable has no slot.
    fn exec_dynamic_go(
        &mut self,
        f: &mut Frame,
        st: &St,
        lp: &Loop<'_>,
        body: &[St],
        slot: bool,
    ) -> Result<Flow> {
        let at = st.at;
        let (line, col) = line_col(&self.srcs[f.src].text, at);
        let what = if matches!(lp, Loop::While(_)) {
            "`while` loop"
        } else {
            "`for` loop"
        };
        if f.in_fn {
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "a {what} whose trip count depends on the state, `t` or a parameter is not \
                     translated inside a recursive function or inside another such loop"
                ),
            ));
        }
        // The parts of a `for` range: a known whole step, and a start and end that are whole.
        let mut counter: Option<Counter> = None;
        if let Loop::For { var, scs } = lp {
            let [lo, step, hi] = &**scs;
            let Some(sk) = step.k else {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "the step of a range must be known when the function is translated; it \
                     depends on the state, `t` or a parameter",
                ));
            };
            if !sk.is_finite() || sk.fract() != 0.0 {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "a range with a non-integer endpoint or step is not translated: its element \
                     count depends on MATLAB's rounding rule",
                ));
            }
            if sk == 0.0 {
                return Err(self.e(
                    f,
                    at,
                    Kind::Unsupported,
                    "a range with the step 0 is not translated",
                ));
            }
            let mut ends = Vec::with_capacity(2);
            for (sc, name) in [(lo, "start"), (hi, "end")] {
                if sc.k.is_some() {
                    let k = self.whole(f, at, sc, &format!("the {name} of a range"))?;
                    ends.push((Sc::num(k)?, false));
                } else if self.is_integral(&sc.e) {
                    ends.push((sc.clone(), true));
                } else {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Unsupported,
                        format!(
                            "the {name} of this range depends on the state, `t` or a parameter, and \
                             the number of trips is translated only when it is a whole number: \
                             write it with `floor`, `ceil`, `round` or `fix`"
                        ),
                    ));
                }
            }
            let (hi, hi_unknown) = ends.pop().unwrap_or((Sc::num(0.0)?, false));
            let (lo, lo_unknown) = ends.pop().unwrap_or((Sc::num(0.0)?, false));
            counter = Some(Counter {
                var: var.to_string(),
                lo,
                step: sk,
                hi,
                guard: lo_unknown || hi_unknown,
            });
        }
        // The variables the loop changes and that exist before it are carried.
        let mut assigned: Vec<String> = Vec::new();
        assigned_names(body, &mut assigned);
        let loop_var = counter.as_ref().map(|c| c.var.clone());
        // The variable of a `for` loop with known ends and at least one trip keeps its last value
        // after the loop, so it is a result too.
        let counter_out = counter.as_ref().is_some_and(|c| match (c.lo.k, c.hi.k) {
            (Some(lo), Some(hi)) => range_count(lo, c.step, hi) > 0,
            _ => false,
        });
        let mut carry: Vec<Carry> = Vec::new();
        let mut init: Vec<Sc> = Vec::new();
        for n in assigned.iter() {
            if Some(n) == loop_var.as_ref() || n == BRK {
                continue;
            }
            let v = match f.env.get(n) {
                Some(V::Poison(_)) => continue,
                Some(v) => Some(v.clone()),
                // A captured variable the loop updates starts as the captured value.
                None => self.captured(f, at, n)?,
            };
            let Some(v) = v else { continue };
            match v {
                V::S(s) if !s.un => {
                    carry.push(Carry {
                        name: n.clone(),
                        row: None,
                        first: init.len(),
                        len: 1,
                        loop_var: false,
                    });
                    init.push(s);
                }
                V::Vec(e, row) if e.iter().all(|s| !s.un) => {
                    carry.push(Carry {
                        name: n.clone(),
                        row: Some(row),
                        first: init.len(),
                        len: e.len(),
                        loop_var: false,
                    });
                    init.extend(e);
                }
                V::State | V::Param => {
                    let which = if matches!(v, V::State) {
                        "the state vector"
                    } else {
                        "the parameter vector"
                    };
                    return Err(self.e(
                        f,
                        at,
                        Kind::Unsupported,
                        format!(
                            "`{n}` is {which} (or an element of it), and it is assigned inside a \
                             {what} whose trip count depends on the state, `t` or a parameter; the importer does not translate \
                             a write into {which} inside such a loop"
                        ),
                    ));
                }
                _ => {
                    return Err(self.e(
                        f,
                        at,
                        Kind::Unsupported,
                        format!(
                            "`{n}` is changed inside a {what} whose trip count depends on the \
                             state, `t` or a parameter, and it is not a number or a vector of \
                             numbers that all have a value"
                        ),
                    ));
                }
            }
        }
        // The body of a `for` loop that assigns the loop variable leaves that value in it, and
        // MATLAB keeps it after the loop. Each trip starts with the counter again, so the value
        // is carried in a slot of its own that only the exits of the loop read. When the loop has
        // no input left for the slot, the variable cannot be read after the loop.
        let mut loop_var_why: Option<Why> = None;
        if counter_out
            && let (Some(v), Some(c)) = (&loop_var, &counter)
            && assigned.contains(v)
        {
            if !slot {
                loop_var_why = Some(Why::LoopVarShape { line, col });
            } else if init.len() + 2 <= 9 {
                self.slot_tried = true;
                carry.push(Carry {
                    name: v.clone(),
                    row: None,
                    first: init.len(),
                    len: 1,
                    loop_var: true,
                });
                // The first trip never reads it: the range has at least one trip.
                init.push(c.lo.clone());
            } else {
                loop_var_why = Some(Why::LoopVarFull { line, col });
            }
        }
        let shadow = carry.iter().any(|c| c.loop_var);
        let nslots = init.len();
        let nformals = nslots + usize::from(counter.is_some());
        if nformals > 9 {
            let names: Vec<&str> = carry.iter().map(|c| c.name.as_str()).collect();
            return Err(self.e(
                f,
                at,
                Kind::Unsupported,
                format!(
                    "this {what} carries {nformals} values ({}{}), and an `.ode` function takes at \
                     most 9",
                    names.join(", "),
                    if counter.is_some() {
                        " and the loop counter"
                    } else {
                        ""
                    }
                ),
            ));
        }
        if self.loop_fns.len() + nslots > MAX_LOOP_FUNCTIONS {
            return Err(self.e(
                f,
                at,
                Kind::TooLarge,
                format!("the loops need more than {MAX_LOOP_FUNCTIONS} functions"),
            ));
        }
        // The body runs once on the formals. A pass can lower the class flag of a variable
        // (`done = 0` that later holds a comparison), and then it runs again.
        let mask = |v: &[Sc]| {
            v.iter()
                .enumerate()
                .fold(0u16, |m, (i, s)| m | (u16::from(s.lg) << i))
        };
        let mut lgs: u16 = mask(&init);
        let pass = loop {
            let pass = self.dyn_pass(f, st, lp, counter.as_ref(), body, &carry, lgs)?;
            let next = mask(&pass.next) & lgs;
            if next == lgs {
                break pass;
            }
            lgs = next;
        };
        let always = match pass.cond.k {
            Some(k) if pass.cond.tn.is_none() => Some(k != 0.0),
            _ => None,
        };
        let counter_fn = counter_out && !shadow;
        let nfuns = nslots + usize::from(counter_fn);
        if nfuns > 0 && always != Some(false) {
            let mut no = self.loop_no;
            let names = loop {
                no += 1;
                let names: Vec<String> = (1..=nfuns).map(|i| format!("lp{no}v{i}")).collect();
                if names.iter().all(|n| {
                    let l = n.to_ascii_lowercase();
                    !self.used.contains(&l) && !self.idents.contains(&l)
                }) {
                    break names;
                }
            };
            self.loop_no = no;
            for n in &names {
                self.used.insert(n.to_ascii_lowercase());
                self.loop_fns.insert(n.clone());
            }
            let loc = |it: &Interp<'a>, e: ImportError| it.locate(f, at, e);
            let nan = |it: &Interp<'a>| -> Result<Expr> {
                Expr::bin(Op::Div, Expr::num(0.0)?, Expr::num(0.0)?)
                    .map_err(|e| it.locate(f, at, e))
            };
            // The arguments of the next trip, and of the first one.
            let mut next_args: Vec<Expr> = pass.next.iter().map(|s| s.e.clone()).collect();
            let mut init_args: Vec<Expr> = init.iter().map(|s| s.e.clone()).collect();
            if let Some(c) = &counter {
                let k = Expr::var(formal(nformals));
                let step = Expr::num(c.step).map_err(|e| loc(self, e))?;
                next_args.push(Expr::bin(Op::Add, k, step).map_err(|e| loc(self, e))?);
                init_args.push(c.lo.e.clone());
            }
            // A condition that is a plain number, not a comparison, is NaN-checked: MATLAB raises
            // an error for a NaN there. The same goes for a range end that can be NaN.
            let cond_guard: Option<Expr> = match (&pass.cond, always) {
                (c, None) if !c.lg => {
                    Some(Expr::bin(Op::Eq, c.e.clone(), c.e.clone()).map_err(|e| loc(self, e))?)
                }
                _ => None,
            };
            let range_guard: Option<Expr> = match &counter {
                Some(c) if c.guard => {
                    let mut g: Option<Expr> = None;
                    for sc in [&c.lo, &c.hi] {
                        if sc.k.is_none() {
                            let one = Expr::bin(Op::Eq, sc.e.clone(), sc.e.clone())
                                .map_err(|e| loc(self, e))?;
                            g = Some(match g {
                                None => one,
                                Some(p) => Expr::bin(Op::And, p, one).map_err(|e| loc(self, e))?,
                            });
                        }
                    }
                    g
                }
                _ => None,
            };
            for (i, name) in names.iter().enumerate() {
                let call = Expr::user_call(name.clone(), next_args.clone(), true)
                    .map_err(|e| loc(self, e))?;
                // What the function returns when the loop leaves by `break`, and when the
                // condition fails. The counter is the loop variable of the last trip.
                let (at_break, at_end) = if i < nslots {
                    (pass.next[i].e.clone(), Expr::var(formal(i + 1)))
                } else {
                    let step = Expr::num(counter.as_ref().map_or(1.0, |c| c.step))
                        .map_err(|e| loc(self, e))?;
                    let k = Expr::var(formal(nformals));
                    (
                        k.clone(),
                        Expr::bin(Op::Sub, k, step).map_err(|e| loc(self, e))?,
                    )
                };
                let after = match &pass.brk {
                    Some(b) => Expr::cond(b.clone(), at_break, call).map_err(|e| loc(self, e))?,
                    None => call,
                };
                let inner = if always == Some(true) {
                    after
                } else {
                    Expr::cond(pass.cond.e.clone(), after, at_end).map_err(|e| loc(self, e))?
                };
                let body_e = match &cond_guard {
                    Some(g) => {
                        Expr::cond(g.clone(), inner, nan(self)?).map_err(|e| loc(self, e))?
                    }
                    None => inner,
                };
                self.functions.push(OdeFunction {
                    name: name.clone(),
                    nparams: nformals,
                    body: body_e,
                    globals: true,
                });
            }
            let listed = names.join(", ");
            let warning = format!(
                "the {what} at line {line}, column {col} has a trip count that depends on the \
                 state, `t` or a parameter, so it is written as the `.ode` functions {listed} (one \
                 for each variable it changes; each runs the whole loop, so it costs one run per \
                 variable that is used afterwards). The model has no AOT C route, since that refuses \
                 recursion, and the GPU stack holds 4096 trips. A loop that does not end stops with \
                 an engine error after 1000000 trips, and a NaN in its condition or range is an \
                 engine error where MATLAB raises its own"
            );
            self.loop_warnings.push((warning.clone(), listed));
            self.warn(warning);
            // After the loop each carried variable is the call, kept as a quantity so the loop
            // runs once however often the variable is read.
            let mut results: Vec<Sc> = Vec::with_capacity(nfuns);
            for (i, name) in names.iter().enumerate() {
                let call = Expr::user_call(name.clone(), init_args.clone(), true)
                    .map_err(|e| loc(self, e))?;
                let e = match &range_guard {
                    Some(g) => Expr::cond(g.clone(), call, nan(self)?).map_err(|e| loc(self, e))?,
                    None => call,
                };
                results.push(Sc {
                    e,
                    k: None,
                    tn: Taint::default(),
                    lg: i < nslots && (lgs >> i) & 1 != 0,
                    un: false,
                });
            }
            if counter_fn && let Some(v) = &loop_var {
                let sc = results[nslots].clone();
                let sc = self.hoist(f, at, v, true, true, sc)?;
                f.env.insert(v.clone(), V::S(sc));
            }
            for c in &carry {
                if c.loop_var && pass.loop_var_bad {
                    let why = Why::LoopVarShape { line, col };
                    f.env.insert(c.name.clone(), V::poison(&c.name, why));
                    continue;
                }
                let mut vals: Vec<Sc> = Vec::with_capacity(c.len);
                for sc in &results[c.first..c.first + c.len] {
                    vals.push(self.hoist(f, at, &c.name, c.row.is_none(), true, sc.clone())?);
                }
                let v = match c.row {
                    None => V::S(vals.remove(0)),
                    Some(row) => V::Vec(vals.into(), row),
                };
                f.env.insert(c.name.clone(), v);
            }
        }
        // A variable first set in the loop, and the loop variable, have no value after it.
        let poison = |n: &str| V::poison(n, Why::DynLoop { line, col });
        for n in &assigned {
            if n == BRK {
                continue;
            }
            match f.env.get(n) {
                None => {
                    f.env.insert(n.clone(), poison(n));
                }
                // The value it had on some ways before the loop is out of date after it.
                Some(V::Poison(d)) if d.part.is_some() => {
                    let v = V::poison(n, d.why.clone());
                    f.env.insert(n.clone(), v);
                }
                Some(_) => {}
            }
        }
        if let Some(v) = loop_var {
            if let Some(why) = loop_var_why {
                f.env.insert(v.clone(), V::poison(v.as_str(), why));
            } else if !(counter_out && always != Some(false)) {
                f.env.insert(v.clone(), poison(&v));
            }
        }
        Ok(Flow::Normal)
    }

    /// Runs the condition and the body of a loop once, with the carried variables bound to the
    /// formals `arg1`, `arg2`, ... of the loop functions.
    #[allow(clippy::too_many_arguments)]
    fn dyn_pass(
        &mut self,
        f: &Frame,
        st: &St,
        lp: &Loop<'_>,
        counter: Option<&Counter>,
        body: &[St],
        carry: &[Carry],
        lgs: u16,
    ) -> Result<Pass> {
        let at = st.at;
        let slot = |i: usize, lg: bool| Sc {
            e: Expr::var(formal(i + 1)),
            k: None,
            tn: Taint::default(),
            lg,
            un: false,
        };
        self.check_copy(f, at, &f.env)?;
        let mut env = f.env.clone();
        let mut outs: Vec<String> = Vec::with_capacity(carry.len() + 1);
        for c in carry {
            if c.loop_var {
                // The body starts with the loop variable bound to the counter, and this slot
                // only takes the value it has at the end of the trip.
                outs.push(c.name.clone());
                continue;
            }
            let mut scs: Vec<Sc> = (c.first..c.first + c.len)
                .map(|i| slot(i, (lgs >> i) & 1 != 0))
                .collect();
            env.insert(
                c.name.clone(),
                match c.row {
                    None => V::S(scs.remove(0)),
                    Some(row) => V::Vec(scs.into(), row),
                },
            );
            outs.push(c.name.clone());
        }
        let nslots: usize = carry.iter().map(|c| c.len).sum();
        let counter_sc = slot(nslots, false);
        if let Some(c) = counter {
            env.insert(c.var.clone(), V::S(counter_sc.clone()));
        }
        env.insert(BRK.to_string(), V::S(Sc::num(0.0)?));
        outs.push(BRK.to_string());
        let mut g = Frame {
            env,
            src: f.src,
            caps: f.caps.clone(),
            hoist: false,
            in_fn: true,
            dyn_depth: 0,
            loops: vec![0],
            dynloop: Some(1),
            ends: Vec::new(),
            ret: None,
            ret_pending: false,
            outs,
            depth: f.depth,
        };
        let cond = match (lp, counter) {
            (Loop::While(c), _) => {
                let cv = self.eval(&mut g, c)?;
                self.truth(&g, c.at, cv)?
            }
            (Loop::For { .. }, Some(c)) => {
                let op = if c.step > 0.0 { Op::Le } else { Op::Ge };
                let e = Expr::bin(op, counter_sc.e.clone(), c.hi.e.clone())
                    .map_err(|e| self.locate(f, at, e))?;
                let mut s = Sc::sym(e);
                s.lg = true;
                s
            }
            _ => return Err(self.e(f, at, Kind::Unsupported, "a loop without a range")),
        };
        self.exec_block(&mut g, body)?;
        let mut finals = self.final_outs(&mut g, at, usize::MAX, None, None)?;
        let brk = match finals.pop() {
            Some(Ok(V::S(s))) if s.k == Some(0.0) => None,
            Some(Ok(V::S(s))) => Some(s.e),
            _ => None,
        };
        let mut next: Vec<Sc> = Vec::with_capacity(nslots);
        let mut loop_var_bad = false;
        for (c, v) in carry.iter().zip(finals) {
            let v = v.ok();
            if c.loop_var {
                match v {
                    Some(V::S(s)) if !s.un => next.push(s),
                    _ => {
                        next.push(counter_sc.clone());
                        loop_var_bad = true;
                    }
                }
                continue;
            }
            let bad = |it: &Interp<'a>, why: &str| {
                it.e(
                    f,
                    at,
                    Kind::Mismatch,
                    format!("`{}` {why} in the body of this loop", c.name),
                )
            };
            match (c.row, v) {
                (None, Some(V::S(s))) if !s.un => next.push(s),
                (Some(row), Some(V::Vec(e, r)))
                    if r == row && e.len() == c.len && e.iter().all(|s| !s.un) =>
                {
                    next.extend(e)
                }
                (_, None) => return Err(bad(self, "has no value at the end of a trip")),
                (Some(row), Some(V::Vec(e, r))) if r != row && e.len() == c.len => {
                    let why = if row {
                        "turns from a row vector into a column vector"
                    } else {
                        "turns from a column vector into a row vector"
                    };
                    return Err(bad(self, why));
                }
                _ => return Err(bad(self, "changes its length or its kind")),
            }
        }
        Ok(Pass {
            cond,
            brk,
            next,
            loop_var_bad,
        })
    }

    // ---- the entry -----------------------------------------------------------------------

    /// Runs the entry function or handle and returns the right-hand sides.
    pub fn run_entry(&mut self) -> Result<(Vec<Expr>, String)> {
        let main = &self.srcs[0];
        let params: Vec<Option<String>>;
        let body_fn: Option<Rc<Func>>;
        let out_names: Vec<String>;
        let src_at: usize;
        let mut handle: Option<Rc<Anon>> = None;
        if let Some(h) = &main.handle {
            params = h.params.clone();
            body_fn = None;
            out_names = Vec::new();
            src_at = h.at;
            handle = Some(h.clone());
        } else {
            let idx = match self.input.entry {
                Some(n) => main.funcs.iter().position(|f| f.name == n).ok_or_else(|| {
                    ImportError::new(
                        Kind::Undeclared,
                        format!("the entry function `{n}` is not in the text"),
                    )
                })?,
                None => 0,
            };
            let fu = main.funcs[idx].clone();
            params = fu.params.clone();
            out_names = fu.outs.clone();
            src_at = fu.at;
            self.entry = Some(FRef { src: 0, idx });
            body_fn = Some(fu);
        }
        if !(2..=3).contains(&params.len()) {
            return Err(self.err(
                0,
                src_at,
                Kind::Unsupported,
                format!(
                    "the function has {} arguments; the translated form is (t, y) or (t, y, p)",
                    params.len()
                ),
            ));
        }
        let Some(y) = params[1].clone() else {
            return Err(self.err(0, src_at, Kind::Syntax, "the state argument cannot be `~`"));
        };
        let mut seen = HashSet::new();
        for n in params.iter().flatten() {
            if !seen.insert(n.clone()) {
                return Err(self.err(
                    0,
                    src_at,
                    Kind::Syntax,
                    format!("the argument `{n}` appears twice"),
                ));
            }
        }
        self.state_arg = y.clone();
        // No other quantity takes a state's name, also before the state is first read.
        if self.input.state_names.is_none() {
            for i in 1..=self.input.init.len() {
                self.claim(&format!("{y}{i}"));
            }
        }
        let mut env: HashMap<String, V> = HashMap::new();
        if let Some(t) = &params[0] {
            env.insert(t.clone(), V::S(Sc::sym(Expr::var(TIME))));
        }
        env.insert(y.clone(), V::State);
        if let Some(Some(p)) = params.get(2) {
            env.insert(p.clone(), V::Param);
        }
        if let Some(Some(_)) = params.get(2) {
            // Parameter names are read by index; nothing else to bind.
        }
        let mut f = Frame {
            env,
            src: 0,
            caps: self.srcs[0].caps.clone(),
            hoist: true,
            in_fn: false,
            dyn_depth: 0,
            loops: Vec::new(),
            dynloop: None,
            ends: Vec::new(),
            ret: None,
            ret_pending: false,
            outs: out_names.clone(),
            depth: 0,
        };
        let results: Vec<Expr> = if let Some(h) = handle {
            let v = self.eval(&mut f, &h.body)?;
            self.finish_vec(&f, h.body.at, v)?
        } else {
            let fu = body_fn.ok_or_else(|| ImportError::new(Kind::Unsupported, "no entry"))?;
            if out_names.len() != 1 {
                return Err(self.err(
                    0,
                    fu.at,
                    Kind::Mismatch,
                    "the function must have exactly one output (`function dydt = f(t,y)`)",
                ));
            }
            if params.iter().flatten().any(|a| *a == out_names[0]) {
                return Err(self.err(
                    0,
                    fu.at,
                    Kind::Syntax,
                    "the output has the name of an argument",
                ));
            }
            self.exec_block(&mut f, &fu.body)?;
            let states = self.n_states();
            let outs = self.final_outs(&mut f, fu.at, 1, Some("the function"), states)?;
            match outs.into_iter().next() {
                Some(Ok(v)) => self.finish_vec(&f, fu.at, v).map_err(|e| {
                    if e.kind == Kind::Mismatch && e.message.contains("never assigned") {
                        ImportError::new(
                            e.kind,
                            e.message.replace("`$out", &format!("`{}", out_names[0])),
                        )
                    } else {
                        e
                    }
                })?,
                Some(Err(Some(d))) => {
                    let (kind, msg) = lost_text(&d, &out_names[0]);
                    return Err(ImportError::new(kind, msg));
                }
                _ => {
                    return Err(ImportError::new(
                        Kind::Mismatch,
                        format!("the function never assigns its output `{}`", out_names[0]),
                    ));
                }
            }
        };
        let mut results = results;
        self.inline_outputs(&mut results);
        for (i, e) in results.iter().enumerate() {
            let d = self.chain_depth(e);
            if d > MAX_CHAIN {
                return Err(ImportError::new(
                    Kind::TooLarge,
                    format!(
                        "the equation {} depends on a chain of quantities {d} levels deep, past the \
                         limit of {MAX_CHAIN}",
                        i + 1
                    ),
                ));
            }
        }
        self.emit_pending()?;
        Ok((results, y))
    }

    /// The right sides: one expression per element of the result.
    fn finish_vec(&mut self, f: &Frame, at: usize, v: V) -> Result<Vec<Expr>> {
        match self.as_vec(f, at, v)? {
            V::S(s) if !s.un => Ok(vec![s.e]),
            V::Vec(e, _) => {
                let mut out = Vec::with_capacity(e.len());
                for (i, s) in e.into_iter().enumerate() {
                    if s.un {
                        return Err(ImportError::new(
                            Kind::Mismatch,
                            format!("`$out({})` is never assigned", i + 1),
                        ));
                    }
                    out.push(s.e);
                }
                Ok(out)
            }
            V::Empty => Err(ImportError::new(
                Kind::Mismatch,
                "the function returns an empty value",
            )),
            _ => Err(ImportError::new(
                Kind::Unsupported,
                "the function does not return numbers",
            )),
        }
    }

    pub(super) fn push_function(&mut self, name: &str, nparams: usize, body: Expr) {
        self.functions.push(OdeFunction {
            name: name.to_string(),
            nparams,
            body,
            globals: false,
        });
    }
}

// ---- helpers -------------------------------------------------------------------------------

/// What each output variable has in `env`.
fn out_values(env: &HashMap<String, V>, outs: &[String]) -> Vec<Out> {
    outs.iter()
        .map(|o| match env.get(o) {
            None => Out::Unset,
            Some(V::Poison(d)) => match &d.part {
                Some(part) => Out::Set {
                    part: part.clone(),
                    full: false,
                    gap: d.why.at(),
                    dead: Some(d.clone()),
                },
                None => Out::Lost(Some(d.clone())),
            },
            Some(v) => Out::Set {
                part: Part::is(v.clone()),
                full: true,
                gap: None,
                dead: None,
            },
        })
        .collect()
}

/// How many numbers `v` holds, for a model of `states` states.
fn elements(v: &V, states: usize) -> Option<usize> {
    match v {
        V::S(_) => Some(1),
        V::Vec(e, _) => Some(e.len()),
        V::Empty => Some(0),
        V::State => Some(states),
        _ => None,
    }
}

/// A vector value, with a one-element vector turned into a scalar.
pub fn norm(mut e: Vec<Sc>, row: bool) -> V {
    if e.len() == 1 {
        V::S(e.remove(0))
    } else {
        V::Vec(e.into(), row)
    }
}

/// `x(:)` is a column, whatever shape `x` has.
fn as_column(v: V, args: &[Ex]) -> V {
    match (v, args) {
        (V::Vec(e, _), [a]) if matches!(a.k, Ek::Colon) => V::Vec(e, false),
        (v, _) => v,
    }
}

fn norm_keep(e: Vec<Sc>, row: bool) -> V {
    norm(e, row)
}

fn is_one(e: &Expr) -> bool {
    matches!(e.node, Node::Num(v) if v == 1.0)
}

pub fn range_count(lo: f64, step: f64, hi: f64) -> u64 {
    if step == 0.0 {
        return 0;
    }
    let n = ((hi - lo) / step).floor();
    if n < 0.0 {
        0
    } else {
        (n as u64).saturating_add(1)
    }
}

fn is_known_builtin(name: &str) -> bool {
    super::builtins::is_builtin(name)
}

/// Whether the body of an anonymous function reads or calls the variable `name`. `@name` names a
/// function, and an input of the same name hides the variable.
fn uses_name(a: &Anon, name: &str) -> bool {
    let hides = |a: &Anon| a.params.iter().any(|p| p.as_deref() == Some(name));
    if hides(a) {
        return false;
    }
    // A stack of its own: a long sum is a deep tree.
    let mut todo = vec![&a.body];
    while let Some(e) = todo.pop() {
        match &e.k {
            Ek::Name(n) if n == name => return true,
            Ek::Un(_, a) | Ek::Post(a) => todo.push(a),
            Ek::Bin(_, a, b) => todo.extend([&**a, &**b]),
            Ek::Range(a, s, b) => {
                todo.extend([&**a, &**b]);
                todo.extend(s.as_deref());
            }
            Ek::Index(b, args) => {
                todo.push(b);
                todo.extend(args);
            }
            Ek::Matrix(rows) => todo.extend(rows.iter().flatten()),
            Ek::Anon(inner) if !hides(inner) => todo.push(&inner.body),
            _ => {}
        }
    }
    false
}

/// Names a block calls or indexes, for the recursion check.
fn collect_calls(body: &[St], out: &mut Vec<String>) {
    fn ex(e: &Ex, out: &mut Vec<String>) {
        match &e.k {
            Ek::Name(n) | Ek::FuncRef(n) => out.push(n.clone()),
            Ek::Un(_, a) | Ek::Post(a) => ex(a, out),
            Ek::Bin(_, a, b) => {
                ex(a, out);
                ex(b, out);
            }
            Ek::Range(a, s, b) => {
                ex(a, out);
                if let Some(s) = s {
                    ex(s, out);
                }
                ex(b, out);
            }
            Ek::Index(b, args) => {
                ex(b, out);
                args.iter().for_each(|a| ex(a, out));
            }
            Ek::Matrix(rows) => rows.iter().flatten().for_each(|a| ex(a, out)),
            Ek::Anon(a) => ex(&a.body, out),
            _ => {}
        }
    }
    for st in body {
        match &st.k {
            Sk::Assign { lhs, rhs } => {
                ex(rhs, out);
                for l in lhs {
                    if let Some(i) = &l.idx {
                        i.iter().for_each(|a| ex(a, out));
                    }
                }
            }
            Sk::Expr(e) => ex(e, out),
            Sk::If { arms, els } => {
                for (c, b) in arms {
                    ex(c, out);
                    collect_calls(b, out);
                }
                if let Some(b) = els {
                    collect_calls(b, out);
                }
            }
            Sk::For { range, body, .. } => {
                ex(range, out);
                collect_calls(body, out);
            }
            Sk::While { cond, body } => {
                ex(cond, out);
                collect_calls(body, out);
            }
            _ => {}
        }
    }
}

/// True when a block holds `break`, `continue`, `return` or a loop.
fn has_ctl(body: &[St]) -> bool {
    body.iter().any(|st| match &st.k {
        Sk::Break | Sk::Continue | Sk::Return | Sk::For { .. } | Sk::While { .. } => true,
        Sk::If { arms, els } => {
            arms.iter().any(|(_, b)| has_ctl(b)) || els.as_deref().is_some_and(has_ctl)
        }
        _ => false,
    })
}

/// Names a block assigns, in the order of their first assignment (`x`, `x(i)`, `[a, b]`, the
/// variable of a nested `for`).
fn assigned_names(body: &[St], out: &mut Vec<String>) {
    let add = |n: &str, out: &mut Vec<String>| {
        if !out.iter().any(|o| o == n) {
            out.push(n.to_string());
        }
    };
    for st in body {
        match &st.k {
            Sk::Assign { lhs, .. } => {
                for l in lhs {
                    if let Some(n) = &l.name {
                        add(n, out);
                    }
                }
            }
            Sk::If { arms, els } => {
                for (_, b) in arms {
                    assigned_names(b, out);
                }
                if let Some(b) = els {
                    assigned_names(b, out);
                }
            }
            Sk::For { var, body, .. } => {
                add(var, out);
                assigned_names(body, out);
            }
            Sk::While { body, .. } => assigned_names(body, out),
            _ => {}
        }
    }
}

/// True when a block holds a `break` or a `continue` anywhere.
fn has_break_or_continue(body: &[St]) -> bool {
    body.iter().any(|st| match &st.k {
        Sk::Break | Sk::Continue => true,
        Sk::If { arms, els } => {
            arms.iter().any(|(_, b)| has_break_or_continue(b))
                || els.as_deref().is_some_and(has_break_or_continue)
        }
        Sk::For { body, .. } | Sk::While { body, .. } => has_break_or_continue(body),
        _ => false,
    })
}

/// What a loop restarted as functions must put back.
struct Snap {
    env: HashMap<String, V>,
    ret: Option<Ret>,
    dyn_depth: usize,
    loops: usize,
    ends: usize,
    fixed: usize,
}

/// The kind of loop that is written as functions.
enum Loop<'x> {
    While(&'x Ex),
    For { var: &'x str, scs: Box<[Sc; 3]> },
}

/// The counter of a `for` loop that is written as functions: whole, known step, and ends that
/// are known or whole numbers of the state, `t` or a parameter.
struct Counter {
    var: String,
    lo: Sc,
    step: f64,
    hi: Sc,
    /// An end can be NaN, so the call is checked.
    guard: bool,
}

/// A variable the loop carries from one trip to the next: a scalar, or a vector whose elements
/// take `len` slots from `first`.
struct Carry {
    name: String,
    row: Option<bool>,
    first: usize,
    len: usize,
    /// The variable of the `for` loop itself, carried for the value its body gave it. Every
    /// trip starts with it bound to the counter, so the slot is only read after the last trip.
    loop_var: bool,
}

/// One run of a loop body on the formals.
struct Pass {
    cond: Sc,
    /// The exit flag of the trip: 1 when a `break` ran. `None` when the body has none.
    brk: Option<Expr>,
    /// The value of every carried slot at the end of the trip, or at the `break`.
    next: Vec<Sc>,
    /// The body made the loop variable something other than one number at the end of a trip, so
    /// its slot holds the counter and the variable has no value after the loop.
    loop_var_bad: bool,
}
