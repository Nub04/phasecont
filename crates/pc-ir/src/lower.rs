//! Lowering of checked `.ode` models to the DAG.
//!
//! `lower` takes the expanded model and the checker's [`ModelInfo`] and builds one
//! [`Dag`] that holds the right sides of the states and of the `aux` quantities.
//! Numbers, derived parameters, fixed quantities and user functions are inlined as
//! subtrees, except functions in a recursive component of the call graph: each of those is
//! a callable unit of the DAG, whose body reads formal k as `Arg(k)` (SPEC section 8af-5). A fixed or derived quantity is lowered the first time something reads it,
//! so a quantity that nothing reaches adds no node and does not make a model
//! non-autonomous. The input must have no check errors; surprising input still
//! produces an [`IrError`], never a panic.

use crate::dag::{Cmp, Dag, Fn1, Fn2, MAX_NODES, NodeId, Op};
use crate::delays::{self, DelaySlot, Names, SlotKey};
use crate::error::{IrError, IrErrorKind};
use crate::eval::{eval, eval_op, live_set};
use pc_ode::builtins::{Status, builtin};
use pc_ode::parser::expr::clip;
use pc_ode::{
    BinaryOp, DUMMY_SPAN, Entry, Expr, Ident, Model, ModelInfo, ModelKind, Span, Stmt, StmtKind,
    UnaryOp, Unsupported, Value,
};
use std::cell::Cell;
use std::collections::{HashMap, HashSet};

/// Deepest expression or function nesting the lowering follows.
const MAX_DEPTH: usize = 1000;

/// Most tables a model may declare, after array expansion. This count only bounds the
/// per-table overhead. The cost of filling the tables is bounded by `MAX_TABLE_EVALS` (node
/// evaluations), `MAX_INLINE_WORK` (formula visits) and `MAX_TABLE_POINTS`; none of these
/// alone keeps lowering under a second. Not owner-confirmed. Measured in release with
/// `pc-cli ir`: the repository corpus has at most 2 tables and the largest benign generated
/// model has 200, so 10000 is 50 times that; a model of 16000 tables of 2 points lowers in
/// 0.02 s and 25 MB. Before this limit counted table work it was 64 and refused a benign
/// 65-table chemistry model.
pub const MAX_TABLES: usize = 10_000;

/// Most table points a model may declare in all, after array expansion.
pub const MAX_TABLE_POINTS: usize = 4_000_000;

/// Most steps of lowering work a model may need. A step is one expression visit made while
/// the body of a user function is being expanded at a call, or while a table formula is
/// being lowered. Expanding a function walks its whole body at every call, so the work grows
/// with calls times body size, and a chain of functions that each call the one below twice
/// doubles it at every level. Every table lowers its formula again in a scratch DAG,
/// including each fixed quantity and derived parameter the formula reaches, so many tables
/// that reach a large fixed tree cost tables times the size of that tree.
pub const MAX_INLINE_WORK: usize = 5_000_000;

/// Most node evaluations the tables may need to fill, in all: for each table, the nodes
/// reachable from its formula (fixed quantities and derived parameters included) times its
/// points. The work budget counts formula visits and not this product, so a small text with
/// a large fixed tree and a table of a million points was not bounded by it. Not
/// owner-confirmed. Measured in release with `pc-cli ir` under `ulimit -v 3000000`: the
/// largest benign generated model needs 72000000 (four tables of 1000000 points, 18 nodes
/// each, 0.3 s) and the repository corpus 202, so 750000000 is about 10 times the benign
/// maximum. A table filled to the cap takes 1.7 to 2.5 s for 128-leaf trees of `sin`,
/// `lgamma`, `erf` or `tanh` (about 512 nodes by 1000000 points), up to 6.2 s for a chain of
/// non-integer powers, and 0.3 s for `besselj` of order 9999 (weighted by order, see
/// `node_cost`), and a model over the cap is refused after at most about 4 s, with under
/// 40 MB. A text that needs 3000000000
/// evaluations took 33 s before this limit.
pub const MAX_TABLE_EVALS: usize = 750_000_000;

/// Most errors that the expansion of function calls and table formulas keeps, over a whole
/// lowering. A call that fails inside a function body fails again at every expansion, and an
/// expansion that failed is not reused, so a small model can repeat one failing call about a
/// million times inside the work budget. At this count lowering records one more error that
/// says so and stops, since the model is refused whatever is lowered next. The same number as
/// `pc_ode::MAX_DIAGNOSTICS`, the cap of the checker's diagnostic list. Not owner-confirmed.
/// The names in these errors are cut as the checker cuts them (`pc_ode::parser::expr::clip`),
/// so the errors of a lowering hold under 2 MB, whatever the length of a name.
pub const MAX_LOWER_ERRORS: usize = 10_000;

/// The limits `lower_impl` checks. The public entry points use the constants; the test
/// hooks pass small ones.
#[derive(Clone, Copy)]
struct Limits {
    tables: usize,
    points: usize,
    work: usize,
    evals: usize,
    errors: usize,
}

const DEFAULT_LIMITS: Limits = Limits {
    tables: MAX_TABLES,
    points: MAX_TABLE_POINTS,
    work: MAX_INLINE_WORK,
    evals: MAX_TABLE_EVALS,
    errors: MAX_LOWER_ERRORS,
};

/// What lowering counted in a model. The corpus test reads it to keep the limits at least
/// 10 times above the largest model in the repository.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LowerStats {
    /// Number of `table` declarations.
    pub tables: usize,
    /// Declared points over all tables.
    pub table_points: usize,
    /// Steps of lowering work: expression visits inside an inlined user-function frame and
    /// inside table formulas, over the main lowering, the function bodies and every table.
    pub inline_work: usize,
    /// The inlining work the lowering would have done without call reuse (SPEC 8aj-1): a
    /// reused expansion adds the expanded work it recorded. Equal to `inline_work` when
    /// nothing was reused. It saturates, and it does not enter the work budget. The f64
    /// interpreter walks the expanded tree, so it refuses a model whose value is over
    /// `MAX_INLINE_WORK`.
    pub expanded_work: usize,
    /// Node evaluations made to fill the tables: live nodes of each table formula times its
    /// points, over all tables.
    pub table_evals: usize,
}

/// A clone is a separate model: [`IrModel::entry`] and the derivatives add nodes to the
/// clone only, so a caller that keeps a lowered model to build evaluators from clones it
/// for each one.
#[derive(Clone)]
pub struct IrModel {
    /// Counts taken while lowering.
    pub stats: LowerStats,
    pub dag: Dag,
    pub kind: ModelKind,
    pub state_names: Vec<String>,
    pub param_names: Vec<String>,
    pub aux_names: Vec<String>,
    /// Right sides of the states, in state order.
    pub f: Vec<NodeId>,
    /// The `aux` quantities, in declaration order.
    pub aux: Vec<NodeId>,
    pub init: Vec<f64>,
    /// One value per parameter, hidden delay slots included (NaN there).
    pub par_values: Vec<f64>,
    /// Number of parameters the model declares. The hidden delay slots of `lower_dde`
    /// follow them in `param_names`, before the `t` slot.
    pub n_user_params: usize,
    /// The hidden delay slots; slot `j` is parameter `n_user_params + j`.
    pub delays: Vec<DelaySlot>,
    /// False when a formula reachable from `f` or `aux` reads `t`.
    pub autonomous: bool,
    pub smooth: bool,
    pub(crate) entries: std::collections::HashMap<crate::entry::EntryKind, crate::entry::Entry>,
    pub(crate) diff_memo: std::collections::HashMap<(NodeId, crate::diff::Wrt), NodeId>,
}

impl IrModel {
    pub fn n(&self) -> usize {
        self.state_names.len()
    }

    /// Refuses a model that the f64 interpreter cannot run in reasonable time: the
    /// interpreter walks the expanded tree, and call reuse (SPEC 8aj-1) lets a small DAG
    /// stand for a tree of any size. The model is refused when its expanded work is over
    /// [`MAX_INLINE_WORK`], the budget the tree had before reuse. The JIT, the C emitters and
    /// the ensemble kernels cost the DAG and do not call this. The owner
    /// approved the refusal with this limit on 2026-12-11.
    pub fn check_interpretable(&self) -> Result<(), String> {
        if self.stats.expanded_work <= MAX_INLINE_WORK {
            return Ok(());
        }
        Err(format!(
            "the f64 interpreter would walk an expanded expression tree of more than {MAX_INLINE_WORK} steps of inlining work (the limit); the JIT can run this model"
        ))
    }

    /// Number of parameters, hidden delay slots included. `p` has one more entry, `t`.
    pub fn n_p(&self) -> usize {
        self.param_names.len()
    }

    /// The node limit of the DAG: [`MAX_NODES`] unless [`IrModel::set_node_limit`] changed it.
    pub fn node_limit(&self) -> usize {
        self.dag.cap()
    }

    /// Sets the node limit for the entries built after this call; entries already built
    /// stay. An entry that needs more nodes than the limit allows is then refused with
    /// `TooLarge`, and `check_model` reports it as a skipped row. A limit at or below
    /// `dag.len()` refuses every entry that needs a new node. The default is `MAX_NODES`;
    /// the hook is for tests of the `TooLarge` path.
    pub fn set_node_limit(&mut self, limit: usize) {
        self.dag.set_cap(limit);
    }
}

/// Lowers a checked model. `model` is `Loaded::expanded` and `info` is `Loaded::info`.
/// A `delay(...)` call is refused; `lower_dde` accepts it.
pub fn lower(model: &Model, info: &ModelInfo) -> Result<IrModel, Vec<IrError>> {
    lower_impl(model, info, MAX_NODES, false, DEFAULT_LIMITS)
}

/// Lowers a model with `delay(x, tau)` calls. Each distinct pair of a state and a delay
/// time becomes one hidden parameter slot after the user parameters (see `delays`). A
/// model without a delay call is an error, so a caller that wants a delay equation does
/// not get an ODE by accident.
pub fn lower_dde(model: &Model, info: &ModelInfo) -> Result<IrModel, Vec<IrError>> {
    lower_impl(model, info, MAX_NODES, true, DEFAULT_LIMITS)
}

/// Everything the lowering reads from the statements.
struct Env<'a> {
    /// Index of the `t` slot: the user parameters plus the hidden delay slots.
    n_p: u32,
    allow_delays: bool,
    /// Parameter index of each hidden delay slot.
    delay_slots: HashMap<SlotKey, u32>,
    states: HashMap<&'a str, u32>,
    params: HashMap<&'a str, u32>,
    numbers: HashMap<&'a str, f64>,
    /// Derived parameters and fixed quantities: key to formula.
    named: HashMap<&'a str, &'a Expr>,
    funcs: HashMap<&'a str, (Vec<&'a str>, &'a Expr)>,
    /// The functions of the recursive components (`ModelInfo::recursive`): key to the
    /// declared name.
    recursive: HashMap<&'a str, &'a str>,
    table_ids: HashMap<&'a str, u32>,
    par_values: Vec<f64>,
    init: Vec<f64>,
    cap: usize,
    /// Inlining work so far. One counter serves the main lowering, the function bodies and
    /// every table's scratch lowering, so the tables do not each get a fresh budget.
    work: Cell<usize>,
    /// The work the lowering would have counted without call reuse. Saturating; the budget
    /// never reads it.
    expanded: Cell<usize>,
    work_limit: usize,
    /// Set once the limit error is recorded, so it is recorded once.
    work_over: Cell<bool>,
    /// Table node evaluations so far, against `evals_limit`.
    evals: Cell<usize>,
    evals_limit: usize,
    /// Errors recorded by `Lw::fail` so far, over the main lowering and every table's scratch
    /// lowering, against `errors_limit` (at least 1).
    errors: Cell<usize>,
    errors_limit: usize,
}

/// The formals and argument nodes of the user function being expanded. The names are
/// borrowed from the environment, so a call copies none of them.
struct Frame<'e, 'a> {
    params: &'e [&'a str],
    args: Vec<NodeId>,
}

/// Most expansions the call memo of one `Lw` keeps. A miss is always correct, so the cap
/// only bounds memory. Owner-confirmed 2026-12-05.
const MAX_CALL_MEMO: usize = 100_000;

/// [`MAX_CALL_MEMO`], or the lower test value of `CALL_MEMO_CAP` in tests.
fn call_memo_cap() -> usize {
    #[cfg(test)]
    return CALL_MEMO_CAP.with(Cell::get).min(MAX_CALL_MEMO);
    #[cfg(not(test))]
    MAX_CALL_MEMO
}

/// A stored expansion of a user function: the node it gave and how far it went above the
/// depth and the frame count it started at, so a reuse can refuse to go past `MAX_DEPTH`.
#[derive(Clone, Copy)]
struct Reuse {
    node: NodeId,
    /// Most `self.depth` seen at an expression visit inside the expansion, above the depth
    /// at the call.
    height: usize,
    /// Most `frames.len()` seen at a call check inside the expansion, above the frame count
    /// before the call's own frame.
    frame_height: usize,
    /// Expanded work of the expansion: what it counted, nested reuses at their own expanded
    /// work.
    expanded: usize,
}

struct Lw<'e, 'a> {
    env: &'e Env<'a>,
    dag: Dag,
    /// Lowered fixed and derived quantities.
    memo: HashMap<&'a str, NodeId>,
    visiting: HashSet<&'a str>,
    errors: Vec<IrError>,
    /// Inside a table formula `t` is `Var(0)` and state `i` is `Var(i + 1)`.
    table_mode: bool,
    /// Table ids at or above this are not built yet.
    table_limit: u32,
    uses_t: bool,
    frames: Vec<Frame<'e, 'a>>,
    depth: usize,
    /// The unit of each recursive function that a call reached.
    units: HashMap<&'a str, u32>,
    /// Units whose body is not lowered yet.
    pending: Vec<&'a str>,
    /// Expansions of non-recursive user functions, by function key and argument nodes. The
    /// node ids belong to `dag`, so the memo lives here and not in `Env`: a table's scratch
    /// lowering has its own DAG and its own memo.
    ///
    /// Exact because every node comes from `Dag::intern` and the op constructors read only
    /// the op and immutable node data: expanding the same body with the same argument nodes
    /// again would find every node it makes already interned and return the same id. An
    /// expansion is stored only when it pushed no error, did not trip the work budget and
    /// left the DAG under its node cap, so a reuse never hides an error, and when it lowered
    /// no fixed quantity or derived parameter for the first time: that lowering counts work
    /// once, and a second expansion would find it done, so the recorded expanded work would
    /// be too large.
    call_memo: HashMap<&'a str, HashMap<Vec<NodeId>, Reuse>>,
    call_memo_len: usize,
    /// Most `depth` and `frames.len()` seen since the innermost open expansion began.
    peak_depth: usize,
    peak_frames: usize,
}

fn small_int(v: f64) -> Option<i32> {
    (v.fract() == 0.0 && v.abs() <= 16.0).then_some(v as i32)
}

fn num(v: &Option<Value>) -> f64 {
    match v {
        Some(Value::Num { value, .. }) => *value,
        _ => 0.0,
    }
}

impl<'e, 'a> Lw<'e, 'a> {
    fn new(env: &'e Env<'a>, table_mode: bool, table_limit: u32) -> Self {
        Lw {
            env,
            dag: Dag::new(env.cap),
            memo: HashMap::new(),
            visiting: HashSet::new(),
            errors: Vec::new(),
            table_mode,
            table_limit,
            uses_t: false,
            frames: Vec::new(),
            depth: 0,
            units: HashMap::new(),
            pending: Vec::new(),
            call_memo: HashMap::new(),
            call_memo_len: 0,
            peak_depth: 0,
            peak_frames: 0,
        }
    }

    /// Records an error, up to `MAX_LOWER_ERRORS` of them in all. The error that reaches the
    /// limit is followed by one that says lowering stopped (`expr` and `call` return at once
    /// from then on), so an expansion that reaches the limit still grows `self.errors` and is
    /// not stored in the call memo. Later errors are dropped.
    fn fail(&mut self, kind: IrErrorKind, span: Span, msg: impl Into<String>) -> NodeId {
        let env = self.env;
        let n = env.errors.get();
        if n < env.errors_limit {
            env.errors.set(n + 1);
            self.errors.push(IrError::new(kind, span, msg));
            if n + 1 == env.errors_limit {
                let note = format!(
                    "lowering stopped after {} errors; later errors are not listed",
                    env.errors_limit
                );
                self.errors
                    .push(IrError::new(IrErrorKind::TooLarge, span, note));
            }
        }
        self.dag.konst(f64::NAN)
    }

    /// True once `fail` has recorded `MAX_LOWER_ERRORS` errors.
    fn errors_full(&self) -> bool {
        self.env.errors.get() >= self.env.errors_limit
    }

    fn expr(&mut self, e: &'a Expr) -> NodeId {
        // Past the node cap or the error cap the model is refused whatever is lowered next,
        // so stop now.
        if self.dag.exceeded() || self.errors_full() {
            return self.dag.konst(f64::NAN);
        }
        if (!self.frames.is_empty() || self.table_mode) && !self.count_work(e) {
            return self.dag.konst(f64::NAN);
        }
        self.peak_depth = self.peak_depth.max(self.depth);
        if self.depth >= MAX_DEPTH {
            return self.fail(IrErrorKind::TooLarge, e.span(), TOO_DEEP);
        }
        self.depth += 1;
        let r = self.expr_inner(e);
        self.depth -= 1;
        r
    }

    /// Counts one step of lowering work against the model's budget: an expression visit
    /// inside an inlined user-function frame or inside a table formula. Returns false once the
    /// budget is spent; the first step past it records the error.
    fn count_work(&mut self, expr: &Expr) -> bool {
        // Name lookups hash bytes, not just nodes. Include this cost in memoized
        // expanded work as well, since the fallback interpreter repeats it.
        let cost = match expr {
            Expr::Name(id) => 1 + id.key().len() / 256,
            Expr::Call { name: id, .. } => 1 + id.key().len() / 256,
            _ => 1,
        };
        let env = self.env;
        let n = env.work.get().saturating_add(cost);
        env.work.set(n);
        env.expanded.set(env.expanded.get().saturating_add(cost));
        if n <= env.work_limit {
            return true;
        }
        if !env.work_over.replace(true) {
            let msg = format!(
                "user functions and table formulas expand to more than {} steps of inlining work; lowering stopped there",
                env.work_limit
            );
            self.errors
                .push(IrError::new(IrErrorKind::TooLarge, expr.span(), msg));
        }
        false
    }

    fn expr_inner(&mut self, e: &'a Expr) -> NodeId {
        match e {
            Expr::Num { value, .. } => self.dag.konst(*value),
            Expr::Name(id) => self.name(id),
            Expr::Index(ix) => self.fail(
                IrErrorKind::Unsupported,
                ix.span(),
                "an index form outside an array block",
            ),
            Expr::Error { span } => {
                self.fail(IrErrorKind::Unsupported, *span, "a formula with an error")
            }
            Expr::Unary { op, operand, .. } => {
                let a = self.expr(operand);
                match op {
                    UnaryOp::Neg => self.dag.neg(a),
                    UnaryOp::Not => self.dag.not(a),
                }
            }
            Expr::Binary { op, lhs, rhs, .. } => {
                let a = self.expr(lhs);
                let b = self.expr(rhs);
                self.binary(*op, a, b)
            }
            Expr::If {
                cond, then, else_, ..
            } => {
                let c = self.expr(cond);
                let a = self.expr(then);
                let b = self.expr(else_);
                self.dag.select(c, a, b)
            }
            Expr::Call { name, args, span } => self.call(name, args, *span),
        }
    }

    fn binary(&mut self, op: BinaryOp, a: NodeId, b: NodeId) -> NodeId {
        let d = &mut self.dag;
        match op {
            BinaryOp::Add => d.add(a, b),
            BinaryOp::Sub => d.sub(a, b),
            BinaryOp::Mul => d.mul(a, b),
            BinaryOp::Div => d.div(a, b),
            BinaryOp::Pow | BinaryOp::StarStar => {
                if let Op::Const(bits) = *d.op(b)
                    && let Some(n) = small_int(f64::from_bits(bits))
                {
                    return d.powi(a, n);
                }
                d.call2(Fn2::Pow, a, b)
            }
            BinaryOp::Lt => d.cmp(Cmp::Lt, a, b),
            BinaryOp::Gt => d.cmp(Cmp::Gt, a, b),
            BinaryOp::Le => d.cmp(Cmp::Le, a, b),
            BinaryOp::Ge => d.cmp(Cmp::Ge, a, b),
            BinaryOp::Eq => d.cmp(Cmp::Eq, a, b),
            BinaryOp::And => d.and(a, b),
            BinaryOp::Or => d.or(a, b),
        }
    }

    fn time(&mut self) -> NodeId {
        if self.table_mode {
            self.dag.var(0)
        } else {
            self.uses_t = true;
            self.dag.param(self.env.n_p)
        }
    }

    fn name(&mut self, id: &'a Ident) -> NodeId {
        let key = id.key();
        if let Some(fr) = self.frames.last() {
            // A declared formal wins, even one named `argK`: in `f(arg2,arg1)` the name
            // `arg1` is the second argument. Only an undeclared `argK` reads position K.
            if let Some(pos) = fr.params.iter().position(|p| *p == key)
                && let Some(&n) = fr.args.get(pos)
            {
                return n;
            }
            if let Some(k) = key.strip_prefix("arg")
                && let Ok(k @ 1..=9) = k.parse::<usize>()
                && let Some(&n) = fr.args.get(k - 1)
            {
                return n;
            }
        }
        let env = self.env;
        if key == "t" {
            return self.time();
        }
        if key == "pi" {
            return self.dag.konst(std::f64::consts::PI);
        }
        if let Some(&i) = env.states.get(key) {
            return self.dag.var(i + u32::from(self.table_mode));
        }
        if let Some(&j) = env.params.get(key) {
            return self.dag.param(j);
        }
        if let Some(&v) = env.numbers.get(key) {
            return self.dag.konst(v);
        }
        if let Some((&k, &rhs)) = env.named.get_key_value(key) {
            return self.named(k, rhs, id.span);
        }
        self.fail(
            IrErrorKind::Unsupported,
            id.span,
            format!("`{}` cannot be read in a formula", clip(&id.text)),
        )
    }

    /// A fixed quantity or derived parameter, lowered once in the global scope.
    fn named(&mut self, key: &'a str, rhs: &'a Expr, span: Span) -> NodeId {
        if let Some(&n) = self.memo.get(key) {
            return n;
        }
        if !self.visiting.insert(key) {
            return self.fail(
                IrErrorKind::Unsupported,
                span,
                format!("`{}` is defined in terms of itself", clip(key)),
            );
        }
        let saved = std::mem::take(&mut self.frames);
        let n = self.expr(rhs);
        self.frames = saved;
        self.visiting.remove(key);
        self.memo.insert(key, n);
        n
    }

    /// A `delay` call under `lower_dde`: a read of its hidden parameter slot. The scan
    /// classified every call already, so a call that fails here sits where the scan does
    /// not look, which is a table formula reading a fixed quantity that holds a delay.
    fn delay(&mut self, args: &'a [Expr], span: Span) -> NodeId {
        let env = self.env;
        if self.table_mode {
            return self.fail(
                IrErrorKind::Delay,
                span,
                "a table cannot read a delayed value",
            );
        }
        let formals: Vec<String> = self
            .frames
            .last()
            .map(|f| f.params.iter().map(|p| (*p).to_string()).collect())
            .unwrap_or_default();
        let slot = delays::classify(args, &formals, env).and_then(|(state, time)| {
            let key = DelaySlot { state, time }.key();
            env.delay_slots
                .get(&key)
                .copied()
                .ok_or_else(|| "this delay has no slot".to_string())
        });
        match slot {
            Ok(idx) => self.dag.param(idx),
            Err(msg) => self.fail(IrErrorKind::Delay, span, msg),
        }
    }

    /// A call of the recursive function `key`: a `Call` of its unit, which is registered
    /// here on the first call and gets its body in [`Lw::lower_bodies`].
    fn recursive_call(
        &mut self,
        key: &'a str,
        text: &str,
        arity: usize,
        args: &[NodeId],
        span: Span,
    ) -> NodeId {
        if self.table_mode {
            // A table formula renumbers the states, and its scratch DAG is evaluated
            // once per table node by the eager evaluator.
            return self.fail(
                IrErrorKind::BadTable,
                span,
                format!(
                    "a table formula cannot call the recursive function `{}`",
                    clip(text)
                ),
            );
        }
        let u = match self.units.get(key) {
            Some(&u) => u,
            None => {
                let u = self.dag.add_unit(text, arity as u32, 1);
                self.units.insert(key, u);
                self.pending.push(key);
                u
            }
        };
        self.dag.call(u, args)
    }

    /// Lowers the body of every unit that a call reached, including units that only other
    /// bodies call. A body reads formal k as `Arg(k)`, and the formals of the caller do not
    /// leak in. Every body is set before any derivative is built.
    fn lower_bodies(&mut self) {
        let env = self.env;
        while let Some(key) = self.pending.pop() {
            let (Some(&u), Some((params, body))) = (self.units.get(key), env.funcs.get(key)) else {
                continue;
            };
            let args = (0..params.len() as u32).map(|k| self.dag.arg(k)).collect();
            let saved = std::mem::take(&mut self.frames);
            self.frames.push(Frame { params, args });
            let n = self.expr(body);
            self.frames = saved;
            if !self.dag.set_body(u, &[n]) {
                let name = env.recursive.get(key).copied().unwrap_or(key);
                self.fail(
                    IrErrorKind::TooLarge,
                    body.span(),
                    format!("the body of `{}` cannot be built", clip(name)),
                );
            }
        }
    }

    fn call(&mut self, name: &'a Ident, args: &'a [Expr], span: Span) -> NodeId {
        if self.dag.exceeded() || self.errors_full() {
            return self.dag.konst(f64::NAN);
        }
        let key = name.key();
        let env = self.env;
        if let Some((params, body)) = env.funcs.get(key) {
            if params.len() != args.len() {
                return self.fail(
                    IrErrorKind::Unsupported,
                    span,
                    format!("`{}` takes {} arguments", clip(&name.text), params.len()),
                );
            }
            let nodes: Vec<NodeId> = args.iter().map(|a| self.expr(a)).collect();
            if let Some(&text) = env.recursive.get(key) {
                return self.recursive_call(key, text, params.len(), &nodes, span);
            }
            self.peak_frames = self.peak_frames.max(self.frames.len());
            if self.frames.len() >= MAX_DEPTH {
                return self.fail(
                    IrErrorKind::TooLarge,
                    span,
                    "user functions are nested too deeply",
                );
            }
            #[cfg(test)]
            let reuse = !CALL_MEMO_OFF.with(Cell::get);
            #[cfg(not(test))]
            let reuse = true;
            if reuse
                && let Some(r) = self
                    .call_memo
                    .get(key)
                    .and_then(|m| m.get(nodes.as_slice()))
                && self.depth + r.height < MAX_DEPTH
                && self.frames.len() + r.frame_height < MAX_DEPTH
            {
                let r = *r;
                // The expansion this stands for would have gone as deep as it did before.
                self.peak_depth = self.peak_depth.max(self.depth + r.height);
                self.peak_frames = self.peak_frames.max(self.frames.len() + r.frame_height);
                env.expanded
                    .set(env.expanded.get().saturating_add(r.expanded));
                #[cfg(test)]
                CALL_MEMO_HITS.with(|c| c.set(c.get() + 1));
                return r.node;
            }
            let base_depth = self.depth;
            let base_frames = self.frames.len();
            let errors_before = self.errors.len();
            let named_before = self.memo.len();
            let expanded_before = env.expanded.get();
            let (outer_depth, outer_frames) = (self.peak_depth, self.peak_frames);
            self.peak_depth = base_depth;
            self.peak_frames = base_frames;
            self.frames.push(Frame {
                params,
                args: nodes.clone(),
            });
            let n = self.expr(body);
            self.frames.pop();
            let height = self.peak_depth - base_depth;
            let frame_height = self.peak_frames - base_frames;
            self.peak_depth = self.peak_depth.max(outer_depth);
            self.peak_frames = self.peak_frames.max(outer_frames);
            if reuse
                && self.errors.len() == errors_before
                && self.memo.len() == named_before
                && !env.work_over.get()
                && !self.dag.exceeded()
                && self.call_memo_len < call_memo_cap()
            {
                let entry = Reuse {
                    node: n,
                    height,
                    frame_height,
                    expanded: env.expanded.get().saturating_sub(expanded_before),
                };
                if self
                    .call_memo
                    .entry(key)
                    .or_default()
                    .insert(nodes, entry)
                    .is_none()
                {
                    self.call_memo_len += 1;
                }
            }
            return n;
        }
        if let Some(&id) = env.table_ids.get(key) {
            let (Some(a), 1) = (args.first(), args.len()) else {
                return self.fail(
                    IrErrorKind::Unsupported,
                    span,
                    format!("table `{}` takes one argument", clip(&name.text)),
                );
            };
            let x = self.expr(a);
            if id >= self.table_limit {
                return self.fail(
                    IrErrorKind::BadTable,
                    span,
                    format!("table `{}` is used before it is built", clip(&name.text)),
                );
            }
            return self.dag.table(id, x);
        }
        let Some(b) = builtin(key) else {
            return self.fail(
                IrErrorKind::Unsupported,
                span,
                format!("`{}` is not a function", clip(&name.text)),
            );
        };
        if key == "delay" {
            if !env.allow_delays {
                // The pre-scan reported every delay call already.
                return self.dag.konst(f64::NAN);
            }
            return self.delay(args, span);
        }
        if matches!(b.status, Status::Shift | Status::DelShft) {
            // ODE0055/ODE0056 warned already; name the function here too.
            return self.fail(
                IrErrorKind::Unsupported,
                span,
                format!("`{}` is not supported", clip(&name.text)),
            );
        }
        if b.arity != Some(args.len()) {
            return self.fail(
                IrErrorKind::Unsupported,
                span,
                format!("wrong number of arguments for `{}`", clip(&name.text)),
            );
        }
        let nodes: Vec<NodeId> = args.iter().map(|a| self.expr(a)).collect();
        let (Some(&a), second) = (nodes.first(), nodes.get(1)) else {
            return self.fail(IrErrorKind::Unsupported, span, "a call without arguments");
        };
        if let Some(&c) = second {
            let f = match key {
                "atan2" => Fn2::Atan2,
                "mod" => Fn2::Mod,
                "min" => Fn2::Min,
                "max" => Fn2::Max,
                "besselj" => Fn2::BesselJ,
                "bessely" => Fn2::BesselY,
                "besseli" => Fn2::BesselI,
                "besselis" => Fn2::BesselIs,
                _ => {
                    return self.fail(
                        IrErrorKind::Unsupported,
                        span,
                        format!("`{}` is not supported", clip(&name.text)),
                    );
                }
            };
            return self.dag.call2(f, a, c);
        }
        let f = match key {
            "sin" => Fn1::Sin,
            "cos" => Fn1::Cos,
            "tan" => Fn1::Tan,
            "asin" => Fn1::Asin,
            "acos" => Fn1::Acos,
            "atan" => Fn1::Atan,
            "sinh" => Fn1::Sinh,
            "cosh" => Fn1::Cosh,
            "tanh" => Fn1::Tanh,
            "exp" => Fn1::Exp,
            "ln" | "log" => Fn1::Ln,
            "log10" => Fn1::Log10,
            "sqrt" => Fn1::Sqrt,
            "abs" => Fn1::Abs,
            "erf" => Fn1::Erf,
            "erfc" => Fn1::Erfc,
            "lgamma" => Fn1::Lgamma,
            "flr" => Fn1::Floor,
            "ceil" => Fn1::Ceil,
            "heav" => Fn1::Heav,
            "sign" => Fn1::Sign,
            _ => {
                return self.fail(
                    IrErrorKind::Unsupported,
                    span,
                    format!("`{}` is not supported", clip(&name.text)),
                );
            }
        };
        self.dag.call1(f, a)
    }
}

/// Calls `f` on every call expression inside `e`.
fn each_call<'a>(e: &'a Expr, f: &mut dyn FnMut(&'a Ident, Span)) {
    match e {
        Expr::Unary { operand, .. } => each_call(operand, f),
        Expr::Binary { lhs, rhs, .. } => {
            each_call(lhs, f);
            each_call(rhs, f);
        }
        Expr::If {
            cond, then, else_, ..
        } => {
            each_call(cond, f);
            each_call(then, f);
            each_call(else_, f);
        }
        Expr::Call { name, args, span } => {
            f(name, *span);
            for a in args {
                each_call(a, f);
            }
        }
        Expr::Num { .. } | Expr::Name(_) | Expr::Index(_) | Expr::Error { .. } => {}
    }
}

/// Flattens array blocks that the expansion pass left in place (it leaves none for a
/// valid model; this keeps odd input from being silently skipped).
fn each_stmt<'a>(stmts: &'a [Stmt], f: &mut dyn FnMut(&'a Stmt)) {
    for s in stmts {
        match &s.kind {
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => each_stmt(body, f),
            _ => f(s),
        }
    }
}

pub(crate) fn formulas(kind: &StmtKind) -> Vec<&Expr> {
    match kind {
        StmtKind::Ode { rhs, .. }
        | StmtKind::Map { rhs, .. }
        | StmtKind::Derived { rhs, .. }
        | StmtKind::Fixed { rhs, .. }
        | StmtKind::Aux { rhs, .. }
        | StmtKind::Function { rhs, .. }
        | StmtKind::Table { rhs, .. } => vec![rhs],
        _ => Vec::new(),
    }
}

impl Names for Env<'_> {
    fn state(&self, key: &str) -> Option<usize> {
        self.states.get(key).map(|&i| i as usize)
    }

    fn param(&self, key: &str) -> Option<usize> {
        self.params.get(key).map(|&j| j as usize)
    }

    fn number(&self, key: &str) -> Option<f64> {
        self.numbers.get(key).copied()
    }
}

/// Refusals that need no lowering: simulation-only, delay, unsupported statements. With
/// `allow_delays` the delay calls are left to `delays::scan`.
fn prescan(model: &Model, info: &ModelInfo, errors: &mut Vec<IrError>, allow_delays: bool) {
    let mut sim_span = None;
    let mut global_span = None;
    each_stmt(&model.statements, &mut |s| {
        match &s.kind {
            StmtKind::Global { .. } => {
                global_span.get_or_insert(s.span);
            }
            StmtKind::Markov { .. } | StmtKind::Wiener { .. } => {
                sim_span.get_or_insert(s.span);
            }
            // A boundary condition, an `options` file line and a `hom_bcs` line add no term
            // to the equations: the reader has warned, and the model is built without them.
            StmtKind::Unsupported { family, text }
                if !matches!(
                    family,
                    Unsupported::ActiveComment
                        | Unsupported::Boundary
                        | Unsupported::OptionsFile
                        | Unsupported::HomBcs
                ) =>
            {
                let msg = format!("unsupported statement `{}`", text.trim());
                errors.push(IrError::new(IrErrorKind::Unsupported, s.span, msg));
            }
            _ => {}
        }
        for e in formulas(&s.kind) {
            each_call(e, &mut |name, span| match name.key() {
                "delay" if !allow_delays => {
                    let msg = if info.kind == ModelKind::Map {
                        "delay(...) is not supported in a map; for a lag of one step add a state, \
                         such as y(t+1)=x"
                    } else {
                        "delay(...) is not supported"
                    };
                    errors.push(IrError::new(IrErrorKind::Delay, span, msg));
                }
                "ran" | "normal" | "poisson" => {
                    let msg = format!("`{}` is for simulation only", name.text);
                    errors.push(IrError::new(IrErrorKind::SimulationOnly, span, msg));
                }
                _ => {}
            });
        }
    });
    let reported = errors.iter().any(|e| e.kind == IrErrorKind::SimulationOnly);
    if info.simulation_only && !reported {
        let span = global_span.or(sim_span).unwrap_or(DUMMY_SPAN);
        // A front end adds its sentence about noise terms where the message
        // says that the model has noise (a `wiener` or `markov` line).
        let msg = match (global_span, sim_span) {
            (Some(_), Some(_)) => {
                "the model is for simulation only and has noise; PhaseCont does not run global events yet \
                 (XPPAUT does)"
            }
            (Some(_), None) => {
                "the model is for simulation only; PhaseCont does not run global events yet \
                 (XPPAUT does)"
            }
            (None, _) => "the model is for simulation only",
        };
        errors.push(IrError::new(IrErrorKind::SimulationOnly, span, msg));
    }
}

fn table_header(
    npts: &Value,
    lo: &Value,
    hi: &Value,
    span: Span,
) -> Result<(usize, f64, f64), IrError> {
    let bad = |m: &str| IrError::new(IrErrorKind::BadTable, span, m);
    let (Value::Num { value: n, .. }, Value::Num { value: lo, .. }, Value::Num { value: hi, .. }) =
        (npts, lo, hi)
    else {
        return Err(bad("a table header field is not a number"));
    };
    if !(n.fract() == 0.0 && (2.0..=1_000_000.0).contains(n)) {
        return Err(bad("the table size must be an integer from 2 to 1000000"));
    }
    if !(lo.is_finite() && hi.is_finite() && lo < hi) {
        return Err(bad("the table range must be finite with lo < hi"));
    }
    Ok((*n as usize, *lo, *hi))
}

/// Test hook: lowers with small table and work limits together.
#[cfg(test)]
pub(crate) fn lower_with_limits(
    model: &Model,
    info: &ModelInfo,
    max_tables: usize,
    max_points: usize,
    work: usize,
) -> Result<IrModel, Vec<IrError>> {
    let limits = Limits {
        tables: max_tables,
        points: max_points,
        work,
        evals: MAX_TABLE_EVALS,
        errors: MAX_LOWER_ERRORS,
    };
    lower_impl(model, info, MAX_NODES, false, limits)
}

#[cfg(test)]
pub(crate) fn lower_with_cap(
    model: &Model,
    info: &ModelInfo,
    cap: usize,
) -> Result<IrModel, Vec<IrError>> {
    lower_impl(model, info, cap, false, DEFAULT_LIMITS)
}

/// Test hook: lowers with small table limits so a test reaches the `TooLarge` path without
/// building a large model.
#[cfg(test)]
pub(crate) fn lower_with_table_limits(
    model: &Model,
    info: &ModelInfo,
    max_tables: usize,
    max_points: usize,
) -> Result<IrModel, Vec<IrError>> {
    let limits = Limits {
        tables: max_tables,
        points: max_points,
        work: MAX_INLINE_WORK,
        evals: MAX_TABLE_EVALS,
        errors: MAX_LOWER_ERRORS,
    };
    lower_impl(model, info, MAX_NODES, false, limits)
}

/// Test hook: lowers with a small table evaluation limit.
#[cfg(test)]
pub(crate) fn lower_with_evals_limit(
    model: &Model,
    info: &ModelInfo,
    evals: usize,
) -> Result<IrModel, Vec<IrError>> {
    let limits = Limits {
        evals,
        ..DEFAULT_LIMITS
    };
    lower_impl(model, info, MAX_NODES, false, limits)
}

/// Test hook: lowers with a small inlining work limit and a node cap.
#[cfg(test)]
pub(crate) fn lower_with_work_limit(
    model: &Model,
    info: &ModelInfo,
    cap: usize,
    work: usize,
) -> Result<IrModel, Vec<IrError>> {
    let limits = Limits {
        work,
        ..DEFAULT_LIMITS
    };
    lower_impl(model, info, cap, false, limits)
}

#[cfg(test)]
thread_local! {
    /// The work count of the last `lower_impl` on this thread, kept for tests that need it
    /// when lowering fails.
    pub(crate) static LAST_WORK: Cell<usize> = const { Cell::new(0) };
    /// Table values copied into a scratch DAG by `tabulate` since the last `lower_impl`
    /// on this thread.
    pub(crate) static TABLE_COPIES: Cell<usize> = const { Cell::new(0) };
    /// Test switch: when set, `tabulate` copies the earlier tables into its scratch DAG
    /// (the old path) instead of moving them.
    pub(crate) static CLONE_TABLES: Cell<bool> = const { Cell::new(false) };
    /// Test switch: when set, user-function calls are expanded at every call (no reuse).
    pub(crate) static CALL_MEMO_OFF: Cell<bool> = const { Cell::new(false) };
    /// Calls answered from the call memo since the last `lower_impl` on this thread.
    pub(crate) static CALL_MEMO_HITS: Cell<usize> = const { Cell::new(0) };
    /// Test switch: the call memo keeps at most this many expansions (below
    /// `MAX_CALL_MEMO`), so a test can reach the cap with a small model.
    pub(crate) static CALL_MEMO_CAP: Cell<usize> = const { Cell::new(usize::MAX) };
}

/// Why an expression at [`MAX_DEPTH`] is refused.
const TOO_DEEP: &str = "the formula is nested too deeply";

/// [`lower_pass`], and a second pass for a model that nests too deeply on the
/// first: it lowers the fixed quantities and derived parameters in the order of
/// the file, so a long chain of them, each using the one before, costs no depth.
/// A model that lowers on the first pass keeps its nodes, and one that the
/// second pass cannot lower either keeps the errors of the first.
fn lower_impl(
    model: &Model,
    info: &ModelInfo,
    cap: usize,
    allow_delays: bool,
    limits: Limits,
) -> Result<IrModel, Vec<IrError>> {
    lower_pass(model, info, cap, allow_delays, limits, false).or_else(|errors| {
        if errors.iter().any(|e| e.message == TOO_DEEP) {
            lower_pass(model, info, cap, allow_delays, limits, true).map_err(|_| errors)
        } else {
            Err(errors)
        }
    })
}

/// One lowering of the model. `in_file_order` lowers every fixed quantity and
/// derived parameter before the right sides, in the order of the file.
fn lower_pass(
    model: &Model,
    info: &ModelInfo,
    cap: usize,
    allow_delays: bool,
    limits: Limits,
    in_file_order: bool,
) -> Result<IrModel, Vec<IrError>> {
    #[cfg(test)]
    LAST_WORK.with(|c| c.set(0));
    #[cfg(test)]
    TABLE_COPIES.with(|c| c.set(0));
    #[cfg(test)]
    CALL_MEMO_HITS.with(|c| c.set(0));
    let mut errors = Vec::new();
    if info.kind == ModelKind::None {
        let msg = "the model has no ODE and no map";
        errors.push(IrError::new(IrErrorKind::NoEquations, DUMMY_SPAN, msg));
    }
    prescan(model, info, &mut errors, allow_delays);
    if !errors.is_empty() {
        return Err(errors);
    }

    // Collect the declarations.
    let mut stmts: Vec<&Stmt> = Vec::new();
    each_stmt(&model.statements, &mut |s| stmts.push(s));
    let mut env = Env {
        n_p: 0,
        allow_delays,
        delay_slots: HashMap::new(),
        states: HashMap::new(),
        params: HashMap::new(),
        numbers: HashMap::new(),
        named: HashMap::new(),
        funcs: HashMap::new(),
        recursive: HashMap::new(),
        table_ids: HashMap::new(),
        par_values: Vec::new(),
        init: Vec::new(),
        cap,
        work: Cell::new(0),
        expanded: Cell::new(0),
        work_limit: limits.work,
        work_over: Cell::new(false),
        evals: Cell::new(0),
        evals_limit: limits.evals,
        errors: Cell::new(0),
        errors_limit: limits.errors.max(1),
    };
    let mut state_names = Vec::new();
    let mut param_names = Vec::new();
    let mut rhs_of_state: Vec<&Expr> = Vec::new();
    let mut aux_decl: Vec<(&Ident, &Expr)> = Vec::new();
    let mut tables: Vec<(&Stmt, &Ident, &Expr)> = Vec::new();
    let mut inits: Vec<(&Ident, &Value, Span)> = Vec::new();
    let mut number_values: Vec<(&Entry, bool)> = Vec::new();
    for s in &stmts {
        match &s.kind {
            StmtKind::Ode { name, rhs, .. } | StmtKind::Map { name, rhs } => {
                env.states.insert(name.key(), state_names.len() as u32);
                state_names.push(name.text.to_string());
                rhs_of_state.push(rhs);
            }
            StmtKind::Par { entries } => {
                for e in entries {
                    env.params.insert(e.name.key(), param_names.len() as u32);
                    param_names.push(e.name.text.to_string());
                    env.par_values.push(num(&e.value));
                    if matches!(
                        e.value,
                        Some(Value::Index(_) | Value::Formula(_) | Value::Error { .. })
                    ) {
                        number_values.push((e, false));
                    }
                }
            }
            StmtKind::Number { entries } => {
                for e in entries {
                    env.numbers.insert(e.name.key(), num(&e.value));
                    if matches!(
                        e.value,
                        Some(Value::Index(_) | Value::Formula(_) | Value::Error { .. })
                    ) {
                        number_values.push((e, true));
                    }
                }
            }
            StmtKind::Derived { name, rhs } | StmtKind::Fixed { name, rhs } => {
                env.named.insert(name.key(), rhs);
            }
            StmtKind::Aux { name, rhs } => aux_decl.push((name, rhs)),
            StmtKind::Function { name, params, rhs } => {
                let keys = params.iter().map(|p| p.key()).collect();
                env.funcs.insert(name.key(), (keys, rhs));
                if info.recursive.contains(name.key()) {
                    env.recursive.insert(name.key(), &*name.text);
                }
            }
            StmtKind::Table { name, rhs, .. } => {
                env.table_ids.insert(name.key(), tables.len() as u32);
                tables.push((s, name, rhs));
            }
            StmtKind::InitValue { name, value } => inits.push((name, value, s.span)),
            StmtKind::Init { entries } => {
                for e in entries {
                    if let Some(v) = &e.value {
                        inits.push((&e.name, v, e.span));
                    }
                }
            }
            _ => {}
        }
    }
    let n_user_params = param_names.len();
    let mut delay_slots = Vec::new();
    if allow_delays {
        let found = delays::scan(&stmts, &env, info.kind == ModelKind::Map);
        if found.calls == 0 {
            let msg = "the model has no delay(...) call";
            errors.push(IrError::new(IrErrorKind::Delay, DUMMY_SPAN, msg));
        }
        errors.extend(found.errors);
        if !errors.is_empty() {
            return Err(errors);
        }
        for (j, slot) in found.slots.iter().enumerate() {
            let name = delays::hidden_name(slot, &state_names, &param_names[..n_user_params]);
            param_names.push(name);
            env.par_values.push(f64::NAN);
            env.delay_slots
                .insert(slot.key(), (n_user_params + j) as u32);
        }
        delay_slots = found.slots;
    }
    env.n_p = param_names.len() as u32;
    for (e, _) in &number_values {
        let msg = format!("the value of `{}` is not a number", e.name.text);
        errors.push(IrError::new(IrErrorKind::Unsupported, e.span, msg));
    }
    env.init = vec![0.0; state_names.len()];
    let mut formulas = Vec::new();
    for (name, value, span) in inits {
        match (value, env.states.get(name.key())) {
            (Value::Num { value, .. }, Some(&i)) => {
                if let Some(slot) = env.init.get_mut(i as usize) {
                    *slot = *value;
                }
            }
            (Value::Formula(expr), Some(&i)) => formulas.push((name, &**expr, span, i)),
            _ => {
                let msg = format!("cannot read the initial value of `{}`", name.text);
                errors.push(IrError::new(IrErrorKind::Unsupported, span, msg));
            }
        }
    }

    for (i, x) in start_formulas(&env, &formulas, &mut errors) {
        if let Some(slot) = env.init.get_mut(i as usize) {
            *slot = x;
        }
    }

    // Read every header before any table is built. A model over a limit builds no table
    // data; a header that fails keeps its own error, reported by the loop below.
    let mut table_points = 0usize;
    for (s, _, _) in &tables {
        if let StmtKind::Table { npts, lo, hi, .. } = &s.kind
            && let Ok((n, _, _)) = table_header(npts, lo, hi, s.span)
        {
            table_points = table_points.saturating_add(n);
        }
    }
    if tables.len() > limits.tables || table_points > limits.points {
        let msg = format!(
            "the model declares {} tables with {} points in all; the limits are {} tables and {} points",
            tables.len(),
            table_points,
            limits.tables,
            limits.points
        );
        let span = tables.first().map_or(DUMMY_SPAN, |t| t.0.span);
        errors.push(IrError::new(IrErrorKind::TooLarge, span, msg));
        return Err(errors);
    }

    let mut lw = Lw::new(&env, false, u32::MAX);

    // Tables first, in declaration order, so ids match the order of the file.
    for (id, (s, _, rhs)) in tables.iter().enumerate() {
        let StmtKind::Table { npts, lo, hi, .. } = &s.kind else {
            continue;
        };
        let block = match table_header(npts, lo, hi, s.span) {
            Ok((n, lo, hi)) => {
                tabulate(&env, &mut lw.dag.tables, id as u32, rhs, n, lo, hi, s.span)
                    .unwrap_or_else(|mut e| {
                        errors.append(&mut e);
                        Vec::new()
                    })
            }
            Err(e) => {
                errors.push(e);
                Vec::new()
            }
        };
        lw.dag.add_table(block);
    }

    if in_file_order {
        for s in &stmts {
            if let StmtKind::Derived { name, rhs } | StmtKind::Fixed { name, rhs } = &s.kind {
                lw.named(name.key(), rhs, s.span);
            }
        }
    }
    let f: Vec<NodeId> = rhs_of_state.iter().map(|e| lw.expr(e)).collect();
    let aux: Vec<NodeId> = aux_decl.iter().map(|(_, e)| lw.expr(e)).collect();
    lw.lower_bodies();
    #[cfg(test)]
    LAST_WORK.with(|c| c.set(env.work.get()));
    errors.append(&mut lw.errors);
    if lw.dag.exceeded() {
        let msg = "the model needs more nodes than the limit";
        errors.push(IrError::new(IrErrorKind::TooLarge, DUMMY_SPAN, msg));
    }
    if !errors.is_empty() {
        return Err(errors);
    }
    let autonomous = !lw.uses_t;
    let dag = lw.dag;
    Ok(IrModel {
        stats: LowerStats {
            tables: tables.len(),
            table_points,
            inline_work: env.work.get(),
            expanded_work: env.expanded.get(),
            table_evals: env.evals.get(),
        },
        dag,
        kind: info.kind,
        state_names,
        param_names,
        aux_names: aux_decl.iter().map(|(n, _)| n.text.to_string()).collect(),
        f,
        aux,
        init: env.init.clone(),
        par_values: env.par_values.clone(),
        n_user_params,
        delays: delay_slots,
        autonomous,
        smooth: info.smooth,
        entries: HashMap::new(),
        diff_memo: HashMap::new(),
    })
}

/// The start values that array lines give as formulas, such as `x[1..3](0)=0.1*[j]`, each
/// with its state. The formula of an element holds numbers only, so lowering it into a DAG
/// of its own folds it to one constant, with the arithmetic of every other constant.
fn start_formulas<'a>(
    env: &Env<'a>,
    formulas: &[(&Ident, &'a Expr, Span, u32)],
    errors: &mut Vec<IrError>,
) -> Vec<(u32, f64)> {
    let mut values = Vec::new();
    if formulas.is_empty() {
        return values;
    }
    let mut lw = Lw::new(env, false, u32::MAX);
    for &(name, expr, span, i) in formulas {
        let node = lw.expr(expr);
        if lw.dag.exceeded() {
            let msg = "the start values need more nodes than the limit";
            errors.push(IrError::new(IrErrorKind::TooLarge, span, msg));
            break;
        }
        let msg = match *lw.dag.op(node) {
            Op::Const(bits) if f64::from_bits(bits).is_finite() => {
                values.push((i, f64::from_bits(bits)));
                continue;
            }
            Op::Const(bits) => format!(
                "the start value of `{}` is not a finite number (it is {}); change the formula \
                 on its array line",
                name.text,
                f64::from_bits(bits)
            ),
            // A function of the model in place of `besseli` can read a parameter.
            _ => format!(
                "the start value of `{}` depends on a name of the model; write the number",
                name.text
            ),
        };
        // One error, not one for each element of a long array.
        errors.push(IrError::new(IrErrorKind::Unsupported, span, msg));
        break;
    }
    errors.append(&mut lw.errors);
    values
}

/// Builds the block for table number `id` by evaluating its formula at each node. The
/// formula is lowered into a scratch DAG where `t` is `Var(0)` and state `i` is
/// `Var(i + 1)`; parameters and states take their declared values.
#[allow(clippy::too_many_arguments)]
fn tabulate<'a>(
    env: &Env<'a>,
    built: &mut Vec<Vec<f64>>,
    id: u32,
    rhs: &'a Expr,
    npts: usize,
    lo: f64,
    hi: f64,
    span: Span,
) -> Result<Vec<f64>, Vec<IrError>> {
    debug_assert_eq!(built.len(), id as usize);
    let mut lw = Lw::new(env, true, id);
    #[cfg(test)]
    let clone = CLONE_TABLES.with(Cell::get);
    #[cfg(not(test))]
    let clone = false;
    if clone {
        #[cfg(test)]
        for t in built.iter() {
            TABLE_COPIES.with(|c| c.set(c.get() + t.len()));
            lw.dag.add_table(t.clone());
        }
    } else {
        // The scratch DAG takes the built tables for the call, so none is copied. They go
        // back below on every path.
        lw.dag.tables = std::mem::take(built);
    }
    let r = tabulate_in(&mut lw, env, id, rhs, npts, lo, hi, span);
    if !clone {
        *built = std::mem::take(&mut lw.dag.tables);
    }
    r
}

/// Order of a Bessel call as a step count: `|trunc(value)|`, and the cap for a value that
/// is not finite or is over the cap.
fn order_steps(value: f64) -> usize {
    const MAX_ORDER: usize = 10_000;
    let t = value.trunc();
    if t.is_finite() && t.abs() <= MAX_ORDER as f64 {
        t.abs() as usize
    } else {
        MAX_ORDER
    }
}

/// What a table fill holds fixed: the point `x` and the parameters `p` of the scratch DAG
/// the fill evaluates, and the nodes that change from point to point.
///
/// Values are memoized per node over the whole DAG, so the work for all the order nodes
/// together is one visit of each node they reach, not a DAG-sized pass per order node.
struct FixedOrders<'d> {
    dag: &'d Dag,
    x: &'d [f64],
    p: &'d [f64],
    /// Built the first time a Bessel call needs it.
    memo: Option<Memo>,
}

/// Bit of `Memo::state`: the node reads `t` (`Var(0)`), a call frame or a direction, so its
/// value changes from point to point. This must stay conservative: a node that reads time
/// and is not marked would be evaluated at the first point and weighed too low. A new `Op`
/// that reads `t` other than through `Var(0)` or an operand must be added to the test in
/// `FixedOrders::value`.
const MEMO_DEP: u8 = 1;
/// Bit of `Memo::state`: `vals[i]` holds the node's value.
const MEMO_DONE: u8 = 2;

struct Memo {
    /// `MEMO_DEP` and `MEMO_DONE` of node `i`. A node past the end counts as both.
    state: Vec<u8>,
    /// Value of node `i`, valid where `state[i]` has `MEMO_DONE`.
    vals: Vec<f64>,
}

impl Memo {
    fn has(&self, i: usize, bit: u8) -> bool {
        self.state.get(i).is_none_or(|s| s & bit != 0)
    }
}

impl<'d> FixedOrders<'d> {
    fn new(dag: &'d Dag, x: &'d [f64], p: &'d [f64]) -> Self {
        FixedOrders {
            dag,
            x,
            p,
            memo: None,
        }
    }

    /// The value of node `n` when it does not depend on `t`, else `None`.
    fn value(&mut self, n: NodeId) -> Option<f64> {
        let dag = self.dag;
        let memo = self.memo.get_or_insert_with(|| {
            let mut state = vec![0u8; dag.len()];
            for i in 0..dag.len() {
                let id = NodeId(i as u32);
                let mut v =
                    matches!(dag.op(id), Op::Var(0) | Op::Arg(_) | Op::Dir(_)) || dag.has_call(id);
                dag.operands(dag.op(id), &mut |c| {
                    v |= state.get(c.0 as usize).is_none_or(|s| s & MEMO_DEP != 0);
                });
                if v {
                    state[i] |= MEMO_DEP;
                }
            }
            Memo {
                state,
                vals: vec![f64::NAN; dag.len()],
            }
        });
        if memo.has(n.0 as usize, MEMO_DEP) {
            return None;
        }
        // The operands of a node that does not read `t` do not read it either. Visit the
        // nodes not yet valued, operands first.
        let mut stack = vec![n];
        while let Some(&top) = stack.last() {
            let i = top.0 as usize;
            if memo.state[i] & MEMO_DONE != 0 {
                stack.pop();
                continue;
            }
            let before = stack.len();
            dag.operands(dag.op(top), &mut |c| {
                if !memo.has(c.0 as usize, MEMO_DONE) {
                    stack.push(c);
                }
            });
            if stack.len() == before {
                let r = {
                    let get =
                        |id: NodeId| memo.vals.get(id.0 as usize).copied().unwrap_or(f64::NAN);
                    eval_op(dag.op(top), &dag.tables, &get, self.x, self.p, &[])
                };
                memo.vals[i] = r;
                memo.state[i] |= MEMO_DONE;
                stack.pop();
            }
        }
        memo.vals.get(n.0 as usize).copied()
    }
}

/// Cost of one evaluation of a node, in units of one addition. `besselj` and `bessely` run
/// a recurrence of as many steps as the order, so a call weighs `1 + 4 * |order|`. `besseli`
/// and `besselis` run up to about 20 steps for each order and, at a low order, about 100, so a
/// call weighs `100 + 20 * |order|`; measured in release, a call took 0.27 us at order 0,
/// 3.6 us at order 100 and 0.4 ms at order 10000 with `x` near 1e8, at most 2.7 ns a unit. In a
/// table formula only `t` changes from point to point (parameters take their declared
/// values and states their initial values), so an order that does not read `t` is evaluated
/// once and weighs by `|trunc(value)|`, with a non-finite value or one over 10000 weighing
/// as 10000; an order that reads `t` weighs as the largest order (10000). Not
/// owner-confirmed. Measured in release with `pc-cli ir`: `besselj(9999, t)` over 1000000
/// points took 34.9 s before this weight; at the cap (5200 points, order 9999) it takes
/// 0.33 s, and 0.15 to 0.25 s for t in 9000 to 11000 or 20000 to 30000.
fn node_cost(dag: &Dag, id: NodeId, fixed: &mut FixedOrders<'_>) -> usize {
    match dag.op(id) {
        Op::Call2(f @ (Fn2::BesselJ | Fn2::BesselY | Fn2::BesselI | Fn2::BesselIs), n, _) => {
            let order = match dag.op(*n) {
                Op::Const(bits) => order_steps(f64::from_bits(*bits)),
                _ => fixed.value(*n).map_or(10_000, order_steps),
            };
            match f {
                Fn2::BesselI | Fn2::BesselIs => 100 + 20 * order,
                _ => 1 + 4 * order,
            }
        }
        _ => 1,
    }
}

#[allow(clippy::too_many_arguments)]
fn tabulate_in<'a>(
    lw: &mut Lw<'_, 'a>,
    env: &Env<'a>,
    id: u32,
    rhs: &'a Expr,
    npts: usize,
    lo: f64,
    hi: f64,
    span: Span,
) -> Result<Vec<f64>, Vec<IrError>> {
    if env.evals.get() > env.evals_limit {
        // An earlier table went over the budget and carries the one error that names it:
        // skip this formula without another.
        return Err(Vec::new());
    }
    if lw.errors_full() {
        // The error limit was reached and its error is recorded: skip this formula.
        return Err(Vec::new());
    }
    let root = lw.expr(rhs);
    let mut errors = std::mem::take(&mut lw.errors);
    if lw.dag.exceeded() {
        let msg = "the table formula needs more nodes than the limit";
        errors.push(IrError::new(IrErrorKind::TooLarge, span, msg));
    }
    if !errors.is_empty() {
        return Err(errors);
    }
    let live = live_set(&lw.dag, &[root]);
    let live_ids: Vec<usize> = (0..live.len()).filter(|&i| live[i]).collect();
    let mut x = vec![0.0; env.init.len() + 1];
    if let Some(dst) = x.get_mut(1..) {
        dst.copy_from_slice(&env.init);
    }
    if let Some(t) = x.first_mut() {
        *t = lo;
    }
    let mut p = env.par_values.clone();
    p.push(0.0);
    let mut fixed = FixedOrders::new(&lw.dag, &x, &p);
    let cost = live_ids.iter().fold(0usize, |acc, &k| {
        acc.saturating_add(node_cost(&lw.dag, NodeId(k as u32), &mut fixed))
    });
    let evals = cost.saturating_mul(npts);
    let total = env.evals.get().saturating_add(evals);
    env.evals.set(total);
    if total > env.evals_limit {
        let msg = format!(
            "the tables need more than {} node evaluations to fill; lowering stopped at table {id}",
            env.evals_limit
        );
        return Err(vec![IrError::new(IrErrorKind::TooLarge, span, msg)]);
    }
    let dx = (hi - lo) / (npts - 1) as f64;
    let mut data = Vec::with_capacity(npts + 3);
    data.extend([npts as f64, lo, hi]);
    let mut out = [0.0];
    // Without calls, the live nodes are evaluated in id order into one reused buffer, the
    // same values `eval` gives, at a cost of the live nodes per point rather than the whole
    // scratch DAG.
    let eager = !lw.dag.has_call(root);
    let mut vals = vec![f64::NAN; if eager { lw.dag.len() } else { 0 }];
    for i in 0..npts {
        if let Some(t) = x.first_mut() {
            *t = lo + i as f64 * dx;
        }
        if eager {
            for &k in &live_ids {
                let r = {
                    let get = |id: NodeId| vals.get(id.0 as usize).copied().unwrap_or(f64::NAN);
                    eval_op(
                        lw.dag.op(NodeId(k as u32)),
                        &lw.dag.tables,
                        &get,
                        &x,
                        &p,
                        &[],
                    )
                };
                vals[k] = r;
            }
            out[0] = vals.get(root.0 as usize).copied().unwrap_or(f64::NAN);
        } else {
            eval(&lw.dag, &[root], &x, &p, &[], &mut out);
        }
        data.push(out[0]);
    }
    Ok(data)
}

#[cfg(test)]
#[path = "lower_tests.rs"]
mod tests;
