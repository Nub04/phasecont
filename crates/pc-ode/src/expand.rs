//! Pass 3: expands pseudo-arrays and array blocks.
//!
//! [`expand`] runs after the include pass and before [`check`](mod@crate::check).
//! A statement with one range `[i1..i2]` is replaced, in place, by one copy
//! per index from `i1` to `i2` (counting down when `i1 > i2`). An array block
//! `%[i1..i2] ... %` is replaced by its body copied once per index: the
//! whole body for `j = i1`, then the whole body for the next index. In a
//! copy, a name with an index becomes the name followed by the decimal
//! index (`x[j+1]` at `j = 2` is `x3`), and a bare index form such as
//! `[j*2]` becomes the integer it stands for. A constant index `f[3]`
//! needs no range and no copy: it is the name `f3` wherever it stands, in a
//! range line or a block too, except in the places listed at
//! [`refused_fixed`]. Every copy keeps the spans of
//! the template and records its index in [`Stmt::array_index`] and its
//! template in [`Stmt::array_template`], so that later passes can say which
//! copy a diagnostic comes from.
//!
//! A statement whose array form is wrong (two ranges, a range inside a
//! block, `[j]` with no range in scope, an index below 0 or above
//! [`MAX_INDEX`], `markov` in an array) is reported and makes no copies.
//! So is every array once one call would pass [`MAX_ARRAY_COPIES`] or
//! [`MAX_ARRAY_WORK`]. The names a dropped statement would have declared
//! are recorded in [`Model::suppressed`], so that `check` does not report
//! their uses as undefined.
//! See `docs/language.md`, "Arrays".

use crate::ast::{
    Expr, Ident, Index, IndexOp, MarkovLine, Model, Stmt, StmtKind, SuppressedName, Value,
};
use crate::diag::{Code, Diagnostic, Sink, with_summary};
use crate::parser::expr::UNSUPPORTED_INDEX;
use crate::span::{FileId, Span};

/// A statement with more than one range `[i1..i2]`.
pub const MULTIPLE_RANGES: Code = Code(65);
/// A range `[i1..i2]` inside an array block.
pub const RANGE_IN_BLOCK: Code = Code(66);
/// An index form `[j]`, `[j+n]`, `[j-n]` or `[j*n]` with no range in scope.
pub const INDEX_OUT_OF_SCOPE: Code = Code(67);
/// A negative array block bound, or an index form that goes below 0.
pub const NEGATIVE_INDEX: Code = Code(68);
/// An index larger than [`MAX_INDEX`].
pub const INDEX_TOO_LARGE: Code = Code(69);
/// `markov` inside an array block, or with a range in it.
pub const MARKOV_ARRAY: Code = Code(70);
/// Expansion that would make more than [`MAX_ARRAY_COPIES`] statements or
/// do more than [`MAX_ARRAY_WORK`] units of work.
pub const TOO_MANY_COPIES: Code = Code(71);

/// The most statements one [`expand`] call makes as copies.
pub const MAX_ARRAY_COPIES: usize = 100_000;

/// The most work one [`expand`] call does: each copy costs the weight of its
/// template, 1 for the statement plus 1 per name, value and expression node,
/// plus 1 per started 64 bytes of the template statement.
pub const MAX_ARRAY_WORK: usize = 2_000_000;

/// The bytes of template text that cost one unit of work, so that long
/// comments, names and unsupported text are charged too.
const LENGTH_UNIT: u128 = 64;

/// The work one copy of `stmt` costs: `nodes` (from [`occurrences`]) plus
/// one unit per started [`LENGTH_UNIT`] bytes of its full span, trailing
/// comment included.
fn weight(stmt: &Stmt, nodes: u128) -> u128 {
    let end = stmt
        .comment
        .as_ref()
        .map_or(stmt.span.end(), |c| c.span.end().max(stmt.span.end()));
    let bytes = end.saturating_sub(stmt.span.start()) as u128;
    nodes + bytes.div_ceil(LENGTH_UNIT)
}

/// The largest index: `u32::MAX` = 4294967295, the same limit as the integers of a range line.
pub const MAX_INDEX: i64 = u32::MAX as i64;

/// Expands every range line and array block of `model`. Statements without
/// an array form are kept as they are; a bad array block (`BadBlock`) is
/// kept too, since the parser already reported it.
pub fn expand(model: &Model) -> (Model, Vec<Diagnostic>) {
    let (expanded, diags, dropped) = expand_counted(model);
    let file = model.statements.first().map_or(FileId(0), |s| s.span.file);
    (expanded, with_summary(diags, dropped, file))
}

/// [`expand()`] without the summary error; also returns the number of
/// diagnostics that were not stored.
pub(crate) fn expand_counted(model: &Model) -> (Model, Vec<Diagnostic>, usize) {
    expand_fed(
        model.suppressed.clone(),
        model.statements.len(),
        |emit: &mut dyn FnMut(&Stmt)| {
            for stmt in &model.statements {
                emit(stmt);
            }
        },
    )
}

/// [`expand_counted`] for statements that `feed` hands over one at a time, in
/// order, starting from the names `suppressed`. `capacity` is the number of
/// statements expected out. The result is the same as expanding the list of
/// those statements.
pub(crate) fn expand_fed(
    suppressed: Vec<SuppressedName>,
    capacity: usize,
    feed: impl FnOnce(&mut dyn FnMut(&Stmt)),
) -> (Model, Vec<Diagnostic>, usize) {
    let mut x = Expander {
        out: Vec::with_capacity(capacity),
        suppressed,
        ..Expander::default()
    };
    feed(&mut |stmt| x.statement(stmt));
    let (diags, dropped) = x.diags.finish();
    (
        Model {
            statements: x.out,
            suppressed: x.suppressed,
        },
        diags,
        dropped,
    )
}

/// One place in a statement where an index form can appear.
pub(crate) enum Slot<'a> {
    /// A name, declared or used.
    Name(&'a mut Ident),
    /// An expression that may be a bare index form.
    Bare(&'a mut Expr),
    /// A list value that may be a bare index form.
    Value(&'a mut Value),
    /// Any other expression node. It holds no index form; it is visited
    /// so that the work budget can count it.
    Node,
}

/// Calls `f` on every name, value and expression node of `kind`, in source
/// order. The name of a function is skipped; the
/// caller handles it.
pub(crate) fn visit(kind: &mut StmtKind, f: &mut dyn FnMut(Slot)) {
    match kind {
        StmtKind::Ode { name, rhs, .. }
        | StmtKind::Map { name, rhs }
        | StmtKind::Derived { name, rhs }
        | StmtKind::Fixed { name, rhs }
        | StmtKind::Aux { name, rhs } => {
            f(Slot::Name(name));
            visit_expr(rhs, f);
        }
        StmtKind::InitValue { name, value } => {
            f(Slot::Name(name));
            match &mut **value {
                Value::Formula(expr) => visit_expr(expr, f),
                value => f(Slot::Value(value)),
            }
        }
        StmtKind::Init { entries } | StmtKind::Par { entries } | StmtKind::Number { entries } => {
            for e in entries {
                f(Slot::Name(&mut e.name));
                if let Some(v) = &mut e.value {
                    f(Slot::Value(v));
                }
            }
        }
        StmtKind::Function { params, rhs, .. } => {
            for p in params {
                f(Slot::Name(p));
            }
            visit_expr(rhs, f);
        }
        StmtKind::Table {
            name,
            npts,
            lo,
            hi,
            rhs,
        } => {
            f(Slot::Name(name));
            f(Slot::Value(npts));
            f(Slot::Value(lo));
            f(Slot::Value(hi));
            visit_expr(rhs, f);
        }
        StmtKind::Options { entries } => {
            for e in entries {
                f(Slot::Name(&mut e.name));
            }
        }
        StmtKind::Set { name, entries } => {
            f(Slot::Name(name));
            for e in entries {
                f(Slot::Name(&mut e.name));
            }
        }
        StmtKind::Global { cond, assigns, .. } => {
            visit_expr(cond, f);
            for a in assigns {
                f(Slot::Name(&mut a.name));
                visit_expr(&mut a.rhs, f);
            }
        }
        StmtKind::Markov { name, lines, .. } => {
            f(Slot::Name(name));
            for line in lines {
                if let MarkovLine::Row(row) = line {
                    for e in &mut row.entries {
                        visit_expr(e, f);
                    }
                }
            }
        }
        StmtKind::Wiener { names } => {
            for n in names {
                f(Slot::Name(n));
            }
        }
        StmtKind::Include { .. }
        | StmtKind::Block { .. }
        | StmtKind::BadBlock { .. }
        | StmtKind::Comment(_)
        | StmtKind::Only { .. }
        | StmtKind::Unsupported { .. }
        | StmtKind::Done => {}
    }
}

fn visit_expr(expr: &mut Expr, f: &mut dyn FnMut(Slot)) {
    if let Expr::Index(_) = expr {
        return f(Slot::Bare(expr));
    }
    if let Expr::Name(id) = expr {
        return f(Slot::Name(id));
    }
    f(Slot::Node);
    match expr {
        Expr::Num { .. } | Expr::Error { .. } | Expr::Index(_) | Expr::Name(_) => {}
        Expr::Unary { operand, .. } => visit_expr(operand, f),
        Expr::Binary { lhs, rhs, .. } => {
            visit_expr(lhs, f);
            visit_expr(rhs, f);
        }
        Expr::Call { name, args, .. } => {
            f(Slot::Name(name));
            for a in args {
                visit_expr(a, f);
            }
        }
        Expr::If {
            cond, then, else_, ..
        } => {
            visit_expr(cond, f);
            visit_expr(then, f);
            visit_expr(else_, f);
        }
    }
}

/// One index form found in a statement.
struct Occurrence {
    index: Index,
    /// The form as written for messages: the name and its index, or the
    /// bare index.
    text: String,
    /// Where to report a value that is out of bounds: the whole name, or
    /// the bare index.
    span: Span,
}

/// Every index form of `kind`, in source order, and the node part of the
/// weight of one copy: 1 for the statement plus 1 per name, value and
/// expression node. [`weight`] adds the length part.
fn occurrences(kind: &StmtKind) -> (Vec<Occurrence>, u128) {
    let mut kind = kind.clone();
    let mut found = Vec::new();
    let mut weight = 1;
    // `visit` leaves the name of a function alone; its range or `[j]` counts here.
    if let StmtKind::Function { name, .. } = &kind
        && let Some(index) = &name.index
        && !matches!(**index, Index::Fixed { .. })
    {
        found.push(Occurrence {
            index: (**index).clone(),
            text: format!("{}{}", name.text, index_text(index)),
            span: name.span,
        });
    }
    visit(&mut kind, &mut |slot| {
        weight += 1;
        match slot {
            Slot::Name(id) => {
                if let Some(index) = &id.index {
                    found.push(Occurrence {
                        index: (**index).clone(),
                        text: format!("{}{}", id.text, index_text(index)),
                        span: id.span,
                    });
                }
            }
            Slot::Bare(Expr::Index(index)) | Slot::Value(Value::Index(index)) => {
                found.push(Occurrence {
                    index: index.clone(),
                    text: index_text(index),
                    span: index.span(),
                });
            }
            Slot::Bare(_) | Slot::Value(_) | Slot::Node => {}
        }
    });
    (found, weight)
}

/// An index form as XPPAUT writes it.
fn index_text(index: &Index) -> String {
    match index {
        Index::Range { start, end, .. } => format!("[{start}..{end}]"),
        Index::Var { op, n, .. } => match op {
            IndexOp::None => "[j]".to_string(),
            IndexOp::Add => format!("[j+{n}]"),
            IndexOp::Sub => format!("[j-{n}]"),
            IndexOp::Mul => format!("[j*{n}]"),
        },
        Index::Fixed { n, .. } => format!("[{n}]"),
    }
}

/// The value of an index form at `j`, or `None` when it overflows. A range
/// stands for `j` itself.
fn index_value(index: &Index, j: i64) -> Option<i64> {
    match index {
        Index::Range { .. } => Some(j),
        Index::Fixed { n, .. } => Some(i64::from(*n)),
        Index::Var { op, n, .. } => {
            let n = i64::from(*n);
            match op {
                IndexOp::None => Some(j),
                IndexOp::Add => j.checked_add(n),
                IndexOp::Sub => j.checked_sub(n),
                IndexOp::Mul => j.checked_mul(n),
            }
        }
    }
}

/// The first name of `kind` with a constant index `[n]` in a place where
/// XPPAUT 8.2.2 was not measured to read it as part of the name: the left
/// side of `x(0)=` and `x(t+1)=`, and the names of `markov`, `wiener`,
/// `set`, `global` and `@` statements. The
/// measured ones are reads in a formula, a call name, a formal name of a
/// function, and the declared name
/// of an ODE, `dy/dt`, fixed, derived, `aux`, `par`, `init`, `number`,
/// `table` and function line; `x[1](0)=3` was measured not to set `x1`.
fn refused_fixed(kind: &StmtKind) -> Option<&Ident> {
    let names: Vec<&Ident> = match kind {
        StmtKind::InitValue { name, .. }
        | StmtKind::Map { name, .. }
        | StmtKind::Markov { name, .. } => vec![name],
        StmtKind::Set { name, entries } => std::iter::once(name)
            .chain(entries.iter().map(|e| &e.name))
            .collect(),
        StmtKind::Options { entries } => entries.iter().map(|e| &e.name).collect(),
        StmtKind::Global { assigns, .. } => assigns.iter().map(|a| &a.name).collect(),
        StmtKind::Wiener { names } => names.iter().collect(),
        _ => Vec::new(),
    };
    names
        .into_iter()
        .find(|id| matches!(id.index.as_deref(), Some(Index::Fixed { .. })))
}

/// True for a function whose name has a `[j]` form. Outside an array block the
/// parser reported it.
fn function_with_var_index(kind: &StmtKind) -> bool {
    matches!(
        kind,
        StmtKind::Function { name, .. }
            if matches!(name.index.as_deref(), Some(Index::Var { .. }))
    )
}

/// Appends the value of the index of `id` at `j` to its name and drops the
/// index.
fn number_name(id: &mut Ident, j: i64) {
    if let Some(index) = id.index.take() {
        // Invariant: `bounds_ok` ran on the statement and rejected every index
        // that is out of range or overflows, so each value here is in range.
        let v = index_value(&index, j).expect("index checked before copying");
        let text = format!("{}{v}", id.text);
        let key = format!("{}{v}", id.key());
        id.set_name(&text, &key);
    }
}

/// Numbers every name of `kind` at `j`, the name of a function too. The
/// name of a function has an index only when it is a constant one.
fn number_names(kind: &mut StmtKind, j: i64) {
    if let StmtKind::Function { name, .. } = kind {
        number_name(name, j);
    }
    visit(kind, &mut |slot| {
        if let Slot::Name(id) = slot {
            number_name(id, j);
        }
    });
}

/// The note that points at the first of several ranges.
fn first_range_note(span: Span) -> (Span, String) {
    (span, "the first range is here".to_string())
}

/// The names a statement of `kind` declares, with or without an index:
/// the target of an ODE, map or initial value, and the names of `aux`,
/// fixed, derived, `par`, `number`, `wiener`, `markov`, `table`, function
/// and `set` statements.
fn declared_names(kind: &StmtKind) -> Vec<&Ident> {
    match kind {
        StmtKind::Ode { name, .. }
        | StmtKind::Map { name, .. }
        | StmtKind::Derived { name, .. }
        | StmtKind::Fixed { name, .. }
        | StmtKind::Aux { name, .. }
        | StmtKind::InitValue { name, .. }
        | StmtKind::Function { name, .. }
        | StmtKind::Table { name, .. }
        | StmtKind::Set { name, .. }
        | StmtKind::Markov { name, .. } => vec![name],
        StmtKind::Init { entries } | StmtKind::Par { entries } | StmtKind::Number { entries } => {
            entries.iter().map(|e| &e.name).collect()
        }
        StmtKind::Wiener { names } => names.iter().collect(),
        _ => Vec::new(),
    }
}

#[derive(Default)]
struct Expander {
    out: Vec<Stmt>,
    diags: Sink,
    /// Copies made so far.
    produced: u128,
    /// Work done so far, in the units of [`MAX_ARRAY_WORK`].
    worked: u128,
    /// Set once an array would pass [`MAX_ARRAY_COPIES`] or
    /// [`MAX_ARRAY_WORK`]; from then on no statement makes copies.
    capped: bool,
    /// The id the next template gets.
    next_template: u32,
    /// The names that dropped statements would have declared, in the order
    /// they were dropped. A name may appear more than once.
    suppressed: Vec<SuppressedName>,
}

impl Expander {
    fn report(&mut self, code: Code, span: Span, message: String) {
        self.diags.push(Diagnostic::new(code, span, message));
    }

    /// Records the names that `stmt`, which is dropped, would have
    /// declared. A block counts every statement in its body.
    fn suppress(&mut self, stmt: &Stmt) {
        match &stmt.kind {
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => {
                for s in body {
                    self.suppress(s);
                }
            }
            kind => {
                for name in declared_names(kind) {
                    self.suppressed.push(SuppressedName {
                        key: name.key().to_string(),
                        indexed: name.index.is_some(),
                    });
                }
            }
        }
    }

    /// Reports a constant index where XPPAUT does not read it as part of
    /// the name (see [`refused_fixed`]). Returns true when it did.
    fn refuse_fixed(&mut self, stmt: &Stmt) -> bool {
        let Some(id) = refused_fixed(&stmt.kind) else {
            return false;
        };
        let Some(index @ Index::Fixed { n, .. }) = id.index.as_deref() else {
            return false;
        };
        let message = format!(
            "`{0}{1}`: a constant index is not read as part of the name on this left side; \
             write `{0}{n}`",
            id.text,
            index_text(index),
        );
        self.report(UNSUPPORTED_INDEX, index.span(), message);
        true
    }

    /// A new template id.
    fn template(&mut self) -> u32 {
        let id = self.next_template;
        // At most one id per copy, and copies are capped.
        self.next_template += 1;
        id
    }

    fn statement(&mut self, stmt: &Stmt) {
        match &stmt.kind {
            StmtKind::Block {
                start,
                end,
                range_span,
                body,
            } => self.block(*start, *end, *range_span, body),
            // The parser reported it; keep it as written.
            StmtKind::BadBlock { .. } => self.out.push(stmt.clone()),
            // The parser reported a `[j]` on a function name outside a block.
            kind if function_with_var_index(kind) => self.suppress(stmt),
            _ => {
                if !self.line(stmt) {
                    self.suppress(stmt);
                }
            }
        }
    }

    /// A statement outside an array block. Returns false when it is
    /// dropped.
    fn line(&mut self, stmt: &Stmt) -> bool {
        if self.refuse_fixed(stmt) {
            return false;
        }
        let (found, nodes) = occurrences(&stmt.kind);
        let weight = weight(stmt, nodes);
        let ranges: Vec<&Occurrence> = found
            .iter()
            .filter(|o| matches!(o.index, Index::Range { .. }))
            .collect();
        if let StmtKind::Markov { .. } = stmt.kind
            && let Some(first) = ranges.first()
        {
            let message = "a `markov` statement cannot be copied with a range; write one \
                           `markov` statement per state variable"
                .to_string();
            self.report(MARKOV_ARRAY, first.index.span(), message);
            return false;
        }
        match ranges.as_slice() {
            [] => {
                // A constant index needs no range; the first `[j]` form does.
                let var = found
                    .iter()
                    .find(|o| !matches!(o.index, Index::Fixed { .. }));
                if let Some(var) = var {
                    let message = format!(
                        "`{}` uses the index `j`, but this line has no range `[i1..i2]` and is \
                         not inside an array block",
                        var.text
                    );
                    self.report(INDEX_OUT_OF_SCOPE, var.index.span(), message);
                    return false;
                }
                let mut out = stmt.clone();
                number_names(&mut out.kind, 0);
                self.out.push(out);
                true
            }
            [range] => {
                let Index::Range { start, end, span } = range.index else {
                    // Invariant: `ranges` was filtered to entries whose index is
                    // `Index::Range`.
                    unreachable!("filtered to ranges");
                };
                let (start, end) = (i64::from(start), i64::from(end));
                if !self.bounds_ok(&found, start.min(end), start.max(end)) {
                    return false;
                }
                let count = u128::from(start.abs_diff(end)) + 1;
                if !self.take(count, count.saturating_mul(weight), span) {
                    return false;
                }
                let id = self.template();
                for j in indices(start, end) {
                    self.out.push(copy(stmt, j, id));
                }
                true
            }
            [first, second, ..] => {
                let message = format!(
                    "a statement can have only one range; `{}` is a second one",
                    second.text
                );
                let note = first_range_note(first.index.span());
                let mut d = Diagnostic::new(MULTIPLE_RANGES, second.index.span(), message);
                d.notes.push(note);
                self.diags.push(d);
                false
            }
        }
    }

    fn block(&mut self, start: i64, end: i64, range_span: Span, body: &[Stmt]) {
        for bound in [start, end] {
            let message = if bound < 0 {
                format!("array block bound {bound} is negative; array indices must be 0 or more")
            } else if bound > MAX_INDEX {
                format!("array block bound {bound} is larger than the largest index, {MAX_INDEX}")
            } else {
                continue;
            };
            let code = if bound < 0 {
                NEGATIVE_INDEX
            } else {
                INDEX_TOO_LARGE
            };
            self.report(code, range_span, message);
            for stmt in body {
                self.suppress(stmt);
            }
            return;
        }
        let (lo, hi) = (start.min(end), start.max(end));
        let mut valid = Vec::new();
        let mut weight: u128 = 0;
        for stmt in body {
            match &stmt.kind {
                // The include pass reported it.
                StmtKind::Include { .. } => continue,
                // The parser reported nested and bad blocks.
                StmtKind::Block { .. } | StmtKind::BadBlock { .. } => {
                    self.suppress(stmt);
                    continue;
                }
                StmtKind::Markov { name, .. } => {
                    let message = "a `markov` statement cannot be inside an array block; write \
                                   one `markov` statement per state variable"
                        .to_string();
                    self.report(MARKOV_ARRAY, name.span, message);
                    self.suppress(stmt);
                    continue;
                }
                _ => {}
            }
            if self.refuse_fixed(stmt) {
                self.suppress(stmt);
                continue;
            }
            let (found, w) = occurrences(&stmt.kind);
            if let Some(range) = found
                .iter()
                .find(|o| matches!(o.index, Index::Range { .. }))
            {
                let message = format!(
                    "`{}` has a range inside an array block; use the block index `j` instead",
                    range.text
                );
                self.report(RANGE_IN_BLOCK, range.index.span(), message);
                self.suppress(stmt);
                continue;
            }
            if self.bounds_ok(&found, lo, hi) {
                valid.push(stmt);
                weight += self::weight(stmt, w);
            } else {
                self.suppress(stmt);
            }
        }
        if valid.is_empty() {
            return;
        }
        let per_index = u128::from(start.abs_diff(end)) + 1;
        let count = per_index * valid.len() as u128;
        if !self.take(count, per_index.saturating_mul(weight), range_span) {
            for stmt in valid {
                self.suppress(stmt);
            }
            return;
        }
        let ids: Vec<u32> = valid.iter().map(|_| self.template()).collect();
        for j in indices(start, end) {
            for (stmt, &id) in valid.iter().zip(&ids) {
                self.out.push(copy(stmt, j, id));
            }
        }
    }

    /// Checks that every index form in `found` stays in `0..=MAX_INDEX` for
    /// `j` from `lo` to `hi`, and reports each one that does not. Every
    /// form is monotone in `j`, so checking the two ends is enough.
    fn bounds_ok(&mut self, found: &[Occurrence], lo: i64, hi: i64) -> bool {
        let mut ok = true;
        for o in found {
            if let Index::Var {
                op: IndexOp::Sub, ..
            } = o.index
                && let Some(v) = index_value(&o.index, lo)
                && v < 0
            {
                let message = format!(
                    "`{}` is {v} at j = {lo}; array indices must be 0 or more",
                    o.text
                );
                self.report(NEGATIVE_INDEX, o.span, message);
                ok = false;
                continue;
            }
            let message = match index_value(&o.index, hi) {
                Some(v) if v > MAX_INDEX => format!(
                    "`{}` is {v} at j = {hi}, larger than the largest index, {MAX_INDEX}",
                    o.text
                ),
                None => format!(
                    "`{}` overflows at j = {hi}; the largest index is {MAX_INDEX}",
                    o.text
                ),
                Some(_) => continue,
            };
            self.report(INDEX_TOO_LARGE, o.span, message);
            ok = false;
        }
        ok
    }

    /// Counts `statements` copies and `work` units against
    /// [`MAX_ARRAY_COPIES`] and [`MAX_ARRAY_WORK`]. Returns false, after
    /// reporting once at `span`, when they do not fit or an earlier array
    /// already passed a limit.
    fn take(&mut self, statements: u128, work: u128, span: Span) -> bool {
        if self.capped {
            return false;
        }
        const LATER: &str = "it and every later array are not expanded";
        let message = if statements > MAX_ARRAY_COPIES as u128 - self.produced {
            let noun = if statements == 1 {
                "statement"
            } else {
                "statements"
            };
            format!(
                "this array makes {statements} {noun}, and with the copies before it that is \
                 more than {MAX_ARRAY_COPIES} statements; {LATER}"
            )
        } else if work > MAX_ARRAY_WORK as u128 - self.worked {
            format!(
                "this array expands to {work} units of work, and with the arrays before it that \
                 is more than {MAX_ARRAY_WORK} units of work; {LATER}"
            )
        } else {
            self.produced += statements;
            self.worked += work;
            return true;
        };
        self.capped = true;
        self.report(TOO_MANY_COPIES, span, message);
        false
    }
}

/// The indices from `start` to `end`, counting down when `start > end`.
fn indices(start: i64, end: i64) -> Box<dyn Iterator<Item = i64>> {
    if start <= end {
        Box::new(start..=end)
    } else {
        Box::new((end..=start).rev())
    }
}

/// The copy of `stmt` for index `j`, from template `template`. The caller
/// checked every index form, so no value overflows here.
fn copy(stmt: &Stmt, j: i64, template: u32) -> Stmt {
    let mut out = stmt.clone();
    out.array_index = Some(j);
    out.array_template = Some(template);
    // Invariant: `bounds_ok` ran on this statement and rejected every index that
    // is out of range or overflows, so each value here is in range.
    let value = |index: &Index| index_value(index, j).expect("index checked before copying");
    // `visit` skips the name of a function; it has an index only when it is
    // a constant one.
    if let StmtKind::Function { name, .. } = &mut out.kind {
        number_name(name, j);
    }
    visit(&mut out.kind, &mut |slot| match slot {
        Slot::Name(id) => number_name(id, j),
        Slot::Bare(expr) => {
            if let Expr::Index(index) = expr {
                let v = value(index);
                *expr = Expr::Num {
                    value: v as f64,
                    text: v.to_string().into(),
                    span: index.span(),
                };
            }
        }
        Slot::Value(val) => {
            if let Value::Index(index) = val {
                let v = value(index);
                *val = Value::Num {
                    value: v as f64,
                    text: v.to_string().into(),
                    span: index.span(),
                };
            }
        }
        Slot::Node => {}
    });
    out
}

#[cfg(test)]
mod tests;
