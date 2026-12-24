//! Entry kinds shared by DAG entries, the JIT, AOT C code and the f64 fallback.
//!
//! Inputs are `x` (length n), `p` (length n_p + 1, the last slot is `t`) and, for
//! [`EntryKind::Dir`] only, `v`, the slot directions packed in slot order. Outputs:
//! `F` gives n values, `Aux` gives n_aux values, `JacU` gives n*n values with
//! `out[i + n*j] = df_i/du_j`, `JacP` gives n*n_p values in the same layout, and
//! `Dir(slots)` gives n values of `D^k f[(dirs)]` with `k = slots.len()`.

use crate::dag::{Checkpoint, NoDerivative, NodeId, Op};
use crate::diff::{Wrt, d};
use crate::error::{IrError, IrErrorKind};
use crate::lower::IrModel;
use pc_ode::DUMMY_SPAN;

/// A Jacobian with more entries than this is built as a sparse one: a derivative is asked for
/// only where the equation reads the variable, and the compiled code clears `out` once and
/// stores only the entries that are not the constant 0. Up to 128 states stay below, so their
/// DAG and their code are as without this.
pub const SPARSE_ABOVE: usize = 1 << 14;

/// Which states, or which parameters, each equation reads: bit `j` of row `i`.
struct Reads {
    words: usize,
    bits: Vec<u64>,
}

impl Reads {
    fn get(&self, i: usize, j: usize) -> bool {
        self.bits[i * self.words + j / 64] >> (j % 64) & 1 != 0
    }
}

/// What a direction of a [`EntryKind::Dir`] entry covers.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Slot {
    /// The state `u` only (length n).
    U,
    /// The parameters without `t` (length n_p).
    P,
    /// `u` followed by the parameters (length n + n_p).
    Full,
}

impl Slot {
    /// Number of entries this slot takes in `v`.
    pub fn len(self, n: usize, n_p: usize) -> usize {
        match self {
            Slot::U => n,
            Slot::P => n_p,
            Slot::Full => n + n_p,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum EntryKind {
    F,
    Aux,
    JacU,
    JacP,
    /// 1 to 5 slots.
    Dir(Vec<Slot>),
}

impl EntryKind {
    /// True for `JacU`, `JacP` and `Dir`, the entries whose outputs are derivatives. Every
    /// evaluator stores a derivative as `out + 0.0`, so that a zero derivative is +0.
    pub fn is_derivative(&self) -> bool {
        matches!(self, EntryKind::JacU | EntryKind::JacP | EntryKind::Dir(_))
    }
}

/// A DAG entry: one output node per entry value, in the layout of the contract above.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub kind: EntryKind,
    pub outputs: Vec<NodeId>,
}

impl IrModel {
    /// Builds (or returns the cached) DAG entry for `kind`. `F` and `Aux` reuse the
    /// lowered right sides; `JacU` and `JacP` differentiate them symbolically, column by
    /// column. `Dir` builds the multilinear form (see `multi`) and refuses a slot count
    /// outside 1..=5 with an `Unsupported` error. The error is `TooLarge` when the DAG
    /// passes its node limit, and `Unsupported` when the derivative is refused (see
    /// [`NoDerivative`]): it reaches a function whose body is not set, goes through a
    /// function with more than one output, or meets a formal outside its body. A refused
    /// derivative would be NaN; the error leaves the model as it was.
    pub fn entry(&mut self, kind: &EntryKind) -> Result<Entry, IrError> {
        if let Some(e) = self.entries.get(kind) {
            return Ok(e.clone());
        }
        let cp = self.dag.checkpoint();
        let hits0 = self.dag.refusal_hits();
        let outputs = match kind {
            EntryKind::F => self.f.clone(),
            EntryKind::Aux => self.aux.clone(),
            EntryKind::JacU => self.jacobian(self.n(), true),
            EntryKind::JacP => self.jacobian(self.n_p(), false),
            EntryKind::Dir(slots) => {
                if slots.is_empty() || slots.len() > 5 {
                    return Err(IrError::new(
                        IrErrorKind::Unsupported,
                        DUMMY_SPAN,
                        "a directional entry takes 1 to 5 slots",
                    ));
                }
                let (n, n_p) = (self.n(), self.n_p());
                crate::multi::build(&mut self.dag, &mut self.diff_memo, &self.f, n, n_p, slots)
            }
        };
        if self.dag.exceeded() {
            // Put the model back as it was before this request: drop the nodes it added,
            // the flag, and the memo entries that point past them. Later requests then
            // see the same DAG as on a model that never got this one.
            self.rollback(&cp);
            return Err(IrError::new(
                IrErrorKind::TooLarge,
                DUMMY_SPAN,
                "the derivative needs more nodes than the limit",
            ));
        }
        if self.dag.refusal_hits() != hits0 {
            let why = self.dag.refusal().unwrap_or(NoDerivative::NoRule);
            let name = |u: u32| {
                self.dag
                    .unit(u)
                    .map_or("?", |x| x.name.as_str())
                    .to_string()
            };
            let msg = match why {
                NoDerivative::MissingBody(u) => format!(
                    "the derivative calls function `{}`, whose body is not set; every \
                     function body must be set before a derivative is built",
                    name(u)
                ),
                NoDerivative::SeveralOutputs(u) => format!(
                    "the derivative goes through function `{}`, which has more than one \
                     output; derivatives through such a function are not supported yet",
                    name(u)
                ),
                NoDerivative::NoRule => "the derivative meets a node that has no derivative \
                     rule (a function argument outside its function, or an internal error)"
                    .to_string(),
            };
            self.rollback(&cp);
            return Err(IrError::new(IrErrorKind::Unsupported, DUMMY_SPAN, msg));
        }
        let e = Entry {
            kind: kind.clone(),
            outputs,
        };
        self.entries.insert(kind.clone(), e.clone());
        Ok(e)
    }

    /// Puts the model back to `cp`: drops the nodes added since, the exceeded flag, and the
    /// memo and cached entries that point past them. Hash-consing is canonical, so a later
    /// request gets the same values as on a model that never saw the dropped nodes.
    pub(crate) fn rollback(&mut self, cp: &Checkpoint) {
        self.dag.restore(cp);
        let keep = cp.len();
        self.diff_memo
            .retain(|&(k, _), v| (k.0 as usize) < keep && (v.0 as usize) < keep);
        self.entries
            .retain(|_, e| e.outputs.iter().all(|o| (o.0 as usize) < keep));
    }

    /// The variables that each equation reaches. A row that reaches a call of a function, or a
    /// formal, has every bit set, so that its derivative is walked, and refused, as it is in a
    /// small model. Elsewhere a variable that the equation does not reach has the derivative 0
    /// in every evaluator, since each rule skips a zero tangent.
    fn reads(&self, cols: usize, wrt_u: bool) -> Reads {
        let words = cols.div_ceil(64);
        let mut bits = vec![0u64; self.n() * words];
        // The row plus 1 that visited the node last.
        let mut seen = vec![0usize; self.dag.len()];
        let mut stack = Vec::new();
        for (i, (&f, row)) in self.f.iter().zip(bits.chunks_mut(words.max(1))).enumerate() {
            if self.dag.has_call(f) || self.dag.arg_dep(f) {
                row.fill(u64::MAX);
                continue;
            }
            stack.push(f);
            while let Some(id) = stack.pop() {
                if std::mem::replace(&mut seen[id.0 as usize], i + 1) == i + 1 {
                    continue;
                }
                let j = match *self.dag.op(id) {
                    Op::Var(j) if wrt_u => j as usize,
                    // The time slot is `n_p`, past the last column.
                    Op::Param(j) if !wrt_u => j as usize,
                    ref op => {
                        crate::eval::children(op, &mut |c| stack.push(c));
                        continue;
                    }
                };
                if j < cols {
                    row[j / 64] |= 1 << (j % 64);
                }
            }
        }
        Reads { words, bits }
    }

    /// `n` rows by `cols` columns, column major: `out[i + n*j] = df_i/dw_j`.
    fn jacobian(&mut self, cols: usize, wrt_u: bool) -> Vec<NodeId> {
        let n = self.n();
        let mut out = Vec::with_capacity(n * cols);
        let reads = (n.saturating_mul(cols) > SPARSE_ABOVE).then(|| self.reads(cols, wrt_u));
        for j in 0..cols {
            let w = if wrt_u {
                Wrt::U(j as u32)
            } else {
                Wrt::P(j as u32)
            };
            for i in 0..n {
                let fi = self.f.get(i).copied();
                let di = match fi {
                    Some(fi) if reads.as_ref().is_none_or(|r| r.get(i, j)) => {
                        d(&mut self.dag, &mut self.diff_memo, fi, w)
                    }
                    Some(_) => self.dag.konst(0.0),
                    None => {
                        self.dag.note_refusal(NoDerivative::NoRule);
                        self.dag.konst(f64::NAN)
                    }
                };
                out.push(di);
            }
        }
        out
    }
}
