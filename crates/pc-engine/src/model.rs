//! Evaluating model entries in f64, with the JIT or the interpreter fallback.

use crate::aot::AotEval;
use crate::error::{EngineError, NESTING_LIMIT};
use crate::jumps;
use pc_ir::{DelaySlot, EntryKind, Fallback, Interp, IrError, IrModel, lower, lower_dde};
use pc_jit::{CompiledModel, EntryCache};
use pc_ode::{Expr, Model, ModelInfo, ModelKind, StmtKind, SymbolKind};
use std::borrow::Cow;
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::Arc;

/// Evaluates the entries of one model. Inputs and outputs follow the contract in
/// `pc_ir::entry`: `x` has `n` values, `p` has `n_p + 1` (time last), `v` is empty except
/// for `Dir` entries, and `out` has the entry's length.
pub trait ModelEval {
    fn n(&self) -> usize;
    fn n_p(&self) -> usize;
    /// Runs one entry. Returns `NotFinite` when any output is NaN or infinite.
    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError>;
    /// The columns `cols` of `JacP` at `x` and `p`, one request for the set at one `x`: column
    /// `cols[k]` goes to `out[k * n..(k + 1) * n]`, so `out` has `n * cols.len()` values. A
    /// column out of range, or an `out` of another length, is an error. The default evaluates
    /// the whole entry once into `scratch` through [`ModelEval::eval`] and copies the
    /// columns, so a non-finite value in any column is an error, as it was before the
    /// columns were asked for alone. An evaluator that can build the columns alone overrides
    /// it, and then a non-finite value, or a recursion-cap error, in a column that is not in
    /// `cols` is not seen.
    fn eval_jac_p_cols(
        &mut self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        scratch: &mut Vec<f64>,
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let (n, n_p) = (self.n(), self.n_p());
        check_cols(n, n_p, cols, out)?;
        if cols.is_empty() {
            return Ok(());
        }
        scratch.resize(n * n_p, 0.0);
        self.eval(&EntryKind::JacP, x, p, &[], scratch)?;
        copy_cols(n, cols, scratch, out);
        Ok(())
    }
    /// True when `F` is the residual `F - x` of a map (see `MapAsRoot`), so that a fixed
    /// point solver reads the multipliers from `JacU + I`.
    fn map_residual(&self) -> bool {
        false
    }
    /// The kinds of jumping operations, as bits (see the module `jumps`), in the parts of
    /// the right-hand side that can switch when the states or the parameters `free` move.
    /// 0 for an evaluator that does not know its model.
    fn jumps(&self, _free: &[usize]) -> u8 {
        0
    }

    /// Whether the right-hand side has a kink, as of `abs`, `min` or `max`, that a run which
    /// moves the parameters `free` can cross.
    fn kinks(&self, _free: &[usize]) -> bool {
        false
    }
}

/// The checks of [`ModelEval::eval_jac_p_cols`] on its arguments.
pub(crate) fn check_cols(
    n: usize,
    n_p: usize,
    cols: &[usize],
    out: &[f64],
) -> Result<(), EngineError> {
    if let Some(c) = cols.iter().find(|&&c| c >= n_p) {
        return Err(EngineError::Model(format!(
            "bad length: column {c} is out of range for {n_p} parameters"
        )));
    }
    if out.len() != n * cols.len() {
        return Err(EngineError::Model(format!(
            "bad length: out has {} values, expected {}",
            out.len(),
            n * cols.len()
        )));
    }
    Ok(())
}

/// Copies the columns `cols` of the whole `JacP` in `all` to `out`, one block of `n` each.
pub(crate) fn copy_cols(n: usize, cols: &[usize], all: &[f64], out: &mut [f64]) {
    for (k, &c) in cols.iter().enumerate() {
        out[k * n..(k + 1) * n].copy_from_slice(&all[c * n..(c + 1) * n]);
    }
}

pub(crate) fn check_finite(kind: &EntryKind, out: &[f64]) -> Result<(), EngineError> {
    if out.iter().all(|v| v.is_finite()) {
        Ok(())
    } else {
        Err(EngineError::NotFinite(format!("{kind:?}")))
    }
}

/// Fills `out` with the aux values of one run row: the aux entry at state `x` and the
/// parameters `p` with the row's time as the last entry. A non-finite value is not an error
/// here. `eval` has written every output when it reports `NotFinite`, so a row keeps the
/// value as computed, and any other failure is returned (SPEC 10, aux columns).
pub(crate) fn aux_row(
    model: &mut dyn ModelEval,
    x: &[f64],
    p: &[f64],
    out: &mut [f64],
) -> Result<(), EngineError> {
    match model.eval(&EntryKind::Aux, x, p, &[], out) {
        Err(EngineError::NotFinite(_)) => Ok(()),
        other => other,
    }
}

/// Expected length of `out` and `v` for an entry.
pub(crate) fn lengths(kind: &EntryKind, n: usize, n_p: usize, n_aux: usize) -> (usize, usize) {
    match kind {
        EntryKind::F => (n, 0),
        EntryKind::Aux => (n_aux, 0),
        EntryKind::JacU => (n * n, 0),
        EntryKind::JacP => (n * n_p, 0),
        EntryKind::Dir(slots) => (n, slots.iter().map(|s| s.len(n, n_p)).sum()),
    }
}

impl ModelEval for CompiledModel {
    fn n(&self) -> usize {
        self.ir().n()
    }

    fn n_p(&self) -> usize {
        self.ir().n_p()
    }

    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        // `call` checks every length and returns `BadLength` on a mismatch.
        self.call(kind, x, p, v, out)?;
        check_finite(kind, out)
    }

    fn eval_jac_p_cols(
        &mut self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        scratch: &mut Vec<f64>,
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        self.call_jac_p_cols(cols, x, p, scratch, out)?;
        check_finite(&EntryKind::JacP, out)
    }

    fn jumps(&self, free: &[usize]) -> u8 {
        jumps::scan(self.ir(), free)
    }

    fn kinks(&self, free: &[usize]) -> bool {
        jumps::kinks(self.ir(), free)
    }
}

/// [`Fallback`] with the sizes it was built for, so that lengths can be checked here
/// (the fallback itself fills the output with NaN on a wrong length).
struct FallbackEval {
    fb: Fallback,
    /// The lowered model, shared with the front end that holds it, or owned when the build
    /// came from a model alone. A copy of it is made, once, only when the interpreter fails
    /// on columns that the DAG can still give (see `eval_jac_p_cols`).
    ir: Arc<IrModel>,
    rescue: Option<IrModel>,
    n: usize,
    n_p: usize,
    n_aux: usize,
}

impl ModelEval for FallbackEval {
    fn n(&self) -> usize {
        self.n
    }

    fn jumps(&self, free: &[usize]) -> u8 {
        jumps::scan(&self.ir, free)
    }

    fn kinks(&self, free: &[usize]) -> bool {
        jumps::kinks(&self.ir, free)
    }

    fn n_p(&self) -> usize {
        self.n_p
    }

    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let (out_len, v_len) = lengths(kind, self.n, self.n_p, self.n_aux);
        for (name, got, want) in [
            ("x", x.len(), self.n),
            ("p", p.len(), self.n_p + 1),
            ("v", v.len(), v_len),
            ("out", out.len(), out_len),
        ] {
            if got != want {
                return Err(EngineError::Model(format!(
                    "bad length: {name} has {got} values, expected {want}"
                )));
            }
        }
        // A cut left by an earlier evaluation is not this one's.
        pc_ir::take_nesting_cut();
        self.fb.try_eval(kind, x, p, v, out)?;
        check_finite(kind, out).map_err(|e| match (e, pc_ir::take_nesting_cut()) {
            (EngineError::NotFinite(k), Some(limit)) => EngineError::NotFinite(format!(
                "{k}, where an expression nests deeper than the {limit} {NESTING_LIMIT}"
            )),
            (e, _) => e,
        })
    }

    /// The interpreter differentiates one column per pass, so it evaluates the columns of
    /// `cols` alone and a non-finite value in another column is not seen. It still evaluates
    /// `F` in every pass, so a call of a recursive function that passes the cap there fails
    /// every column. When that happens and no requested column reaches a call in its
    /// derivative (as in the JIT, whose entry for the columns then holds no call), the
    /// columns come from the DAG of the model, as the JIT's entry does. A run that worked
    /// before never takes that path, so its bits are those of the interpreter.
    fn eval_jac_p_cols(
        &mut self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        _scratch: &mut Vec<f64>,
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        check_cols(self.n, self.n_p, cols, out)?;
        if cols.is_empty() {
            return Ok(());
        }
        for (name, got, want) in [("x", x.len(), self.n), ("p", p.len(), self.n_p + 1)] {
            if got != want {
                return Err(EngineError::Model(format!(
                    "bad length: {name} has {got} values, expected {want}"
                )));
            }
        }
        match self.fb.try_jac_p_cols(cols, x, p, out) {
            Err(e) if !self.rescue_cols(cols, x, p, out) => return Err(e.into()),
            _ => {}
        }
        check_finite(&EntryKind::JacP, out)
    }
}

impl FallbackEval {
    /// The columns `cols` from the DAG when none of them reaches a call; false (and `out`
    /// all NaN from the failed interpreter pass) otherwise.
    fn rescue_cols(&mut self, cols: &[usize], x: &[f64], p: &[f64], out: &mut [f64]) -> bool {
        let n = self.n;
        let ir = self.rescue.get_or_insert_with(|| (*self.ir).clone());
        let Ok(e) = ir.entry(&EntryKind::JacP) else {
            return false;
        };
        let outputs: Vec<_> = cols
            .iter()
            .flat_map(|&c| e.outputs[c * n..(c + 1) * n].iter().copied())
            .collect();
        if outputs.iter().any(|&o| ir.dag.has_call(o)) {
            return false;
        }
        let sub = pc_ir::Entry {
            kind: EntryKind::JacP,
            outputs,
        };
        pc_ir::eval::try_eval_entry(&ir.dag, &sub, x, p, &[], out).is_ok()
    }
}

/// Which evaluator [`build`] makes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Evaluator {
    /// Cranelift-compiled native code.
    Jit,
    /// The f64 interpreter in `pc_ir`.
    Fallback,
    /// A C library from `pc_codegen::emit_c`, built by the host, at this path. The entries
    /// are named by [`crate::entry_symbol`]. `tag` and `digest` are the
    /// `pc_codegen::EmittedC::tag` and `digest` of the text the library was built from;
    /// [`build`] refuses a library that returns another value from `pc_aot_tag` or
    /// `pc_aot_digest`, and one whose `pc_aot_shape` is not the sizes of the model. A delay
    /// model never reaches the tag, since [`build_dde`] refuses an AOT library first.
    Aot {
        lib: PathBuf,
        tag: u64,
        digest: [u8; 32],
    },
}

/// Lowers `model` and returns an evaluator for it.
///
/// Refuses with `NonAutonomous` a model that reads `t`, and with `BadProblem` a model
/// with a formula table whose formula reads a parameter: `lower` tabulates a table once
/// from the declared parameter values, so it would not follow the continuation parameter
/// or an override. The result is not `Send` for `Evaluator::Jit`; build it on the thread
/// that uses it.
pub fn build(
    model: &Model,
    info: &ModelInfo,
    which: Evaluator,
) -> Result<Box<dyn ModelEval>, EngineError> {
    build_checked(model, info, which, true)
}

/// Like [`build`] but accepts a model that reads `t`. The result evaluates `F`, `JacU` and
/// the other entries with time as the last entry of `p` (`p` has `n_p + 1` values). The
/// table check still applies.
pub fn build_allowing_t(
    model: &Model,
    info: &ModelInfo,
    which: Evaluator,
) -> Result<Box<dyn ModelEval>, EngineError> {
    build_checked(model, info, which, false)
}

fn model_error(errs: Vec<IrError>) -> EngineError {
    EngineError::Model(pc_ir::join_messages(&errs))
}

fn build_checked(
    model: &Model,
    info: &ModelInfo,
    which: Evaluator,
    require_autonomous: bool,
) -> Result<Box<dyn ModelEval>, EngineError> {
    let ir: IrModel = lower(model, info).map_err(model_error)?;
    finish(model, info, which, ir, require_autonomous)
}

/// Refuses with `BadProblem` a model with a formula table whose formula reads a
/// parameter, the check that [`build`] makes. A caller that writes C without building an
/// evaluator calls it first, so that such a model fails before the C file exists.
pub fn check_tables(model: &Model, info: &ModelInfo) -> Result<(), EngineError> {
    match table_reading_a_parameter(model, info) {
        Some(name) => Err(table_error(&name)),
        None => Ok(()),
    }
}

/// The refusal of [`check_tables`] for the table `name`.
fn table_error(name: &str) -> EngineError {
    EngineError::BadProblem(format!(
        "table {name} reads a parameter; tables are tabulated once from the declared values"
    ))
}

/// The refusal that `build`, `build_allowing_t` and `build_dde` give for the model itself,
/// whatever the evaluator, or `None`: with `require_autonomous` (`build` and `build_dde`),
/// a model whose lowered form `ir` reads `t` (`NonAutonomous`), then a formula table that
/// reads a parameter (`BadProblem`, see [`check_tables`]). The builds make this check, so a
/// front end that holds the lowered model can report the refusal before it builds one.
pub fn model_refusal(
    model: &Model,
    info: &ModelInfo,
    ir: &IrModel,
    require_autonomous: bool,
) -> Option<EngineError> {
    if require_autonomous && !ir.autonomous {
        return Some(EngineError::NonAutonomous);
    }
    check_tables(model, info).err()
}

/// The checks and the evaluator that `build` and `build_dde` share.
fn finish(
    model: &Model,
    info: &ModelInfo,
    which: Evaluator,
    ir: IrModel,
    require_autonomous: bool,
) -> Result<Box<dyn ModelEval>, EngineError> {
    let refusal = model_refusal(model, info, &ir, require_autonomous);
    finish_ir(which, Cow::Owned(ir), None, refusal, None, |ir| {
        Ok(Fallback::new(model, info, ir))
    })
}

/// [`finish`] for a lowered model: `refusal` is the refusal of the model itself, checked
/// first, `jit_cache` is where a JIT build keeps its compiled entries and finds those of an
/// earlier build, and `fallback` builds the interpreter for `Evaluator::Fallback`. Only the JIT
/// extends the lowered model (each entry adds its nodes to the DAG), so only the JIT takes
/// an owned copy of a borrowed `ir`; the AOT library and the interpreter read it.
fn finish_ir(
    which: Evaluator,
    ir: Cow<'_, IrModel>,
    shared_ir: Option<&Arc<IrModel>>,
    refusal: Option<EngineError>,
    jit_cache: Option<&Arc<EntryCache>>,
    fallback: impl FnOnce(&IrModel) -> Result<Fallback, EngineError>,
) -> Result<Box<dyn ModelEval>, EngineError> {
    if let Some(e) = refusal {
        return Err(e);
    }
    if matches!(which, Evaluator::Aot { .. }) {
        refuse_calls(&ir)?;
    }
    Ok(match which {
        Evaluator::Jit => match jit_cache {
            Some(cache) => Box::new(CompiledModel::with_cache(
                ir.into_owned(),
                Arc::clone(cache),
            )),
            None => Box::new(CompiledModel::new(ir.into_owned())),
        },
        Evaluator::Aot { lib, tag, digest } => {
            let mut aot = AotEval::open(&lib, ir.n(), ir.n_p(), ir.aux.len(), tag, &digest)?;
            aot.ir = Some(match shared_ir {
                Some(a) => Arc::clone(a),
                None => Arc::new(ir.into_owned()),
            });
            Box::new(aot)
        }
        Evaluator::Fallback => {
            ir.check_interpretable().map_err(EngineError::Model)?;
            let fb = fallback(&ir)?;
            let (n, n_p, n_aux) = (ir.n(), ir.n_p(), ir.aux.len());
            let ir = match shared_ir {
                Some(a) => Arc::clone(a),
                None => Arc::new(ir.into_owned()),
            };
            Box::new(FallbackEval {
                fb,
                ir,
                rescue: None,
                n,
                n_p,
                n_aux,
            })
        }
    })
}

/// A lowered model that builds evaluators without its expanded tree: what the tree adds
/// to the lowered model for a build is kept here. A JIT build starts from a clone of the
/// lowered model, which [`IrModel::entry`] then extends; an AOT or fallback build reads
/// the shared one and copies nothing. The tree is needed only for
/// the f64 interpreter, which walks its formulas, so a fallback build takes that
/// interpreter ([`Interp::from_tree`] of the same text, lowered as here) as an argument and
/// shares it. A front end that keeps a model loaded holds this instead of the tree (SPEC
/// 8aj-1).
pub struct Lowered {
    /// The lowered model as `lower` (or `lower_dde` for a delay model) returned it. No
    /// build extends it: the JIT extends a clone.
    ir: Arc<IrModel>,
    kind: ModelKind,
    /// The name of the formula table that reads a parameter, for the refusal of
    /// [`check_tables`].
    table: Option<String>,
    /// The compiled entries of every JIT build of this model, which a run finds in place of
    /// compiling them again. The model never changes after `new`, so the code stays valid for as
    /// long as the model lives.
    jit: Arc<EntryCache>,
}

impl std::fmt::Debug for Lowered {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Lowered")
            .field("n", &self.ir.n())
            .field("kind", &self.kind)
            .field("table", &self.table)
            .finish_non_exhaustive()
    }
}

impl Lowered {
    /// `ir` is `lower(model, info)`, or `lower_dde(model, info)` for a delay model.
    pub fn new(model: &Model, info: &ModelInfo, ir: IrModel) -> Lowered {
        Lowered {
            ir: Arc::new(ir),
            kind: info.kind,
            table: table_reading_a_parameter(model, info),
            jit: Arc::new(EntryCache::new()),
        }
    }

    /// The entries that JIT builds of this model have compiled, shared by all of them.
    pub fn jit_cache(&self) -> &Arc<EntryCache> {
        &self.jit
    }

    /// The lowered model, shared. Do not build a JIT evaluator from it: clone it first.
    pub fn ir(&self) -> &Arc<IrModel> {
        &self.ir
    }

    pub fn kind(&self) -> ModelKind {
        self.kind
    }

    /// [`check_tables`] of the model.
    pub fn check_tables(&self) -> Result<(), EngineError> {
        match &self.table {
            Some(name) => Err(table_error(name)),
            None => Ok(()),
        }
    }

    /// [`model_refusal`] of the model.
    pub fn refusal(&self, require_autonomous: bool) -> Option<EngineError> {
        if require_autonomous && !self.ir.autonomous {
            return Some(EngineError::NonAutonomous);
        }
        self.check_tables().err()
    }

    /// True when a fallback build passes the refusals and the interpreter's work limit,
    /// which read the lowered model alone, so that a front end parses the tree only for a
    /// build that walks it. `require_autonomous` is that of the build: true for
    /// [`Lowered::build_dde`].
    pub fn fallback_reaches_tree(&self, require_autonomous: bool) -> bool {
        self.refusal(require_autonomous).is_none() && self.ir.check_interpretable().is_ok()
    }

    /// [`build`] (`require_autonomous`) or [`build_allowing_t`] of the model. `interp` is
    /// the interpreter of the model, needed for `Evaluator::Fallback` only; the evaluator
    /// shares it.
    pub fn build(
        &self,
        interp: Option<&Arc<Interp>>,
        which: Evaluator,
        require_autonomous: bool,
    ) -> Result<Box<dyn ModelEval>, EngineError> {
        let refusal = self.refusal(require_autonomous);
        finish_ir(
            which,
            Cow::Borrowed(&*self.ir),
            Some(&self.ir),
            refusal,
            Some(&self.jit),
            |ir| fallback_of(interp, ir),
        )
    }

    /// [`build_dde`] of a delay model. `interp` is as for [`Lowered::build`].
    pub fn build_dde(
        &self,
        interp: Option<&Arc<Interp>>,
        which: Evaluator,
    ) -> Result<DdeModel, EngineError> {
        if matches!(which, Evaluator::Aot { .. }) {
            return Err(EngineError::BadProblem(
                "a delay model has no AOT path".into(),
            ));
        }
        let delays = self.ir.delays.clone();
        let n_user_params = self.ir.n_user_params;
        let refusal = self.refusal(true);
        let eval = finish_ir(
            which,
            Cow::Borrowed(&*self.ir),
            Some(&self.ir),
            refusal,
            Some(&self.jit),
            |ir| fallback_of(interp, ir),
        )?;
        Ok(DdeModel {
            eval,
            delays,
            n_user_params,
        })
    }
}

fn fallback_of(interp: Option<&Arc<Interp>>, ir: &IrModel) -> Result<Fallback, EngineError> {
    match interp {
        Some(interp) => {
            debug_assert_eq!((interp.n(), interp.n_p()), (ir.n(), ir.n_p()));
            Ok(Fallback::shared(Arc::clone(interp)))
        }
        None => Err(EngineError::Model(
            "the fallback evaluator needs the expanded model, which this build was not given"
                .into(),
        )),
    }
}

/// Refuses with `Model` an IR that calls a recursive function, for the AOT path, which does
/// not run calls (SPEC 8af-5, F-5). The JIT and the fallback run them, and the front end
/// picks the JIT for such a model. The text names the functions and those evaluators.
fn refuse_calls(ir: &IrModel) -> Result<(), EngineError> {
    let mut names: Vec<&str> = Vec::new();
    for u in ir.dag.units() {
        if !names.contains(&u.name.as_str()) {
            names.push(&u.name);
        }
    }
    if names.is_empty() {
        return Ok(());
    }
    Err(EngineError::Model(format!(
        "the model calls the recursive function{} {}, which the AOT path does not \
         run; the JIT and the fallback evaluator run it",
        if names.len() == 1 { "" } else { "s" },
        names.join(", ")
    )))
}

/// A model with `delay(x,tau)` calls, lowered with hidden parameters (SPEC section 8d).
pub struct DdeModel {
    /// Evaluates the entries of the lowered model. Its parameter vector is the declared
    /// parameters, then one slot per entry of `delays`, then `t`.
    pub eval: Box<dyn ModelEval>,
    /// The hidden slots in order; slot `j` is parameter `n_user_params + j`.
    pub delays: Vec<DelaySlot>,
    /// Number of declared parameters.
    pub n_user_params: usize,
}

/// Like [`build`] for a model that calls `delay`, which `build` refuses. A model without a
/// delay call, a delay of the wrong form and a model that reads `t` are errors. The
/// result evaluates through the JIT or the interpreter; an AOT library is `BadProblem`,
/// since the code generators refuse delays. Use `dde_equilibrium` and `dde_stability` on
/// the result.
pub fn build_dde(
    model: &Model,
    info: &ModelInfo,
    which: Evaluator,
) -> Result<DdeModel, EngineError> {
    if matches!(which, Evaluator::Aot { .. }) {
        return Err(EngineError::BadProblem(
            "a delay model has no AOT path".into(),
        ));
    }
    let ir = lower_dde(model, info).map_err(model_error)?;
    let delays = ir.delays.clone();
    let n_user_params = ir.n_user_params;
    let eval = finish(model, info, which, ir, true)?;
    Ok(DdeModel {
        eval,
        delays,
        n_user_params,
    })
}

/// The name of the first formula table whose formula reads a declared parameter,
/// directly or through a derived parameter, a fixed quantity, a user function or another
/// table.
fn table_reading_a_parameter(model: &Model, info: &ModelInfo) -> Option<String> {
    // One `seen` for all tables: the walk stops at the first `true`, so every statement it
    // has seen once a table's walk ends reads no parameter, and a later table that reaches
    // it need not walk it again. The check is then linear in the model, not in the tables
    // times the model.
    let mut seen = HashSet::new();
    for stmt in &model.statements {
        if let StmtKind::Table { name, rhs, .. } = &stmt.kind
            && reads_parameter(rhs, &[], model, info, &mut seen)
        {
            return Some(name.text.to_string());
        }
    }
    None
}

/// True when `e` reads a parameter. `bound` holds the formal parameters of the user
/// function being walked, which shadow declared names. `seen` holds statement indices
/// already walked, which also stops a cycle.
fn reads_parameter(
    e: &Expr,
    bound: &[&str],
    model: &Model,
    info: &ModelInfo,
    seen: &mut HashSet<usize>,
) -> bool {
    match e {
        Expr::Num { .. } | Expr::Index(_) | Expr::Error { .. } => false,
        Expr::Name(id) => {
            if bound.contains(&id.key()) {
                return false;
            }
            let Some(sym) = info.symbol(id.key()) else {
                return false;
            };
            match sym.kind {
                SymbolKind::Parameter => true,
                SymbolKind::Derived | SymbolKind::Fixed => follow(sym.stmt, model, info, seen),
                _ => false,
            }
        }
        Expr::Unary { operand, .. } => reads_parameter(operand, bound, model, info, seen),
        Expr::Binary { lhs, rhs, .. } => {
            reads_parameter(lhs, bound, model, info, seen)
                || reads_parameter(rhs, bound, model, info, seen)
        }
        Expr::If {
            cond, then, else_, ..
        } => [cond, then, else_]
            .into_iter()
            .any(|x| reads_parameter(x, bound, model, info, seen)),
        Expr::Call { name, args, .. } => {
            if args
                .iter()
                .any(|a| reads_parameter(a, bound, model, info, seen))
            {
                return true;
            }
            match info.symbol(name.key()) {
                Some(sym)
                    if matches!(sym.kind, SymbolKind::Function { .. } | SymbolKind::Table) =>
                {
                    follow(sym.stmt, model, info, seen)
                }
                _ => false,
            }
        }
    }
}

/// Walks the right side of the defining statement `stmt`, once.
fn follow(stmt: usize, model: &Model, info: &ModelInfo, seen: &mut HashSet<usize>) -> bool {
    if !seen.insert(stmt) {
        return false;
    }
    match model.statements.get(stmt).map(|s| &s.kind) {
        Some(StmtKind::Derived { rhs, .. }) | Some(StmtKind::Fixed { rhs, .. }) => {
            reads_parameter(rhs, &[], model, info, seen)
        }
        Some(StmtKind::Table { rhs, .. }) => reads_parameter(rhs, &[], model, info, seen),
        Some(StmtKind::Function { params, rhs, .. }) => {
            let bound: Vec<&str> = params.iter().map(|p| p.key()).collect();
            reads_parameter(rhs, &bound, model, info, seen)
        }
        _ => false,
    }
}
