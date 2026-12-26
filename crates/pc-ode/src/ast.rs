//! Syntax tree for `.ode` files.
//!
//! Every node carries the span of the text it came from. Parentheses are not
//! kept as nodes: `(2*x)` and `2*x` give the same tree, and the writer adds
//! parentheses only where the precedence rules need them. The span of a node
//! never includes parentheses written around it.
//!
//! A file is a [`Model`]: a list of [`Stmt`] in source order.

use crate::span::{FileId, Span};

/// The span that [`Expr::strip_spans`] puts on every node, so that trees
/// parsed from different text can be compared.
pub const DUMMY_SPAN: Span = Span::new(FileId(0), 0, 0);

/// A prefix operator.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnaryOp {
    /// Prefix `-`.
    Neg,
    /// Prefix `not`.
    Not,
}

/// A binary operator.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BinaryOp {
    Add,
    Sub,
    Mul,
    Div,
    /// `^`
    Pow,
    /// `**`, the same operation as `^`, kept apart so the writer can write it
    /// back as written.
    StarStar,
    Lt,
    Gt,
    Le,
    Ge,
    /// `==`
    Eq,
    /// `&`
    And,
    /// `|`
    Or,
}

impl BinaryOp {
    /// `<`, `>`, `<=`, `>=` and `==`.
    pub fn is_comparison(self) -> bool {
        matches!(self, Self::Lt | Self::Gt | Self::Le | Self::Ge | Self::Eq)
    }

    /// `+`, `-`, `*` (also implicit) and `/`.
    pub fn is_arithmetic(self) -> bool {
        matches!(self, Self::Add | Self::Sub | Self::Mul | Self::Div)
    }

    /// `&` and `|`.
    pub fn is_logical(self) -> bool {
        matches!(self, Self::And | Self::Or)
    }

    /// `^` and `**`.
    pub fn is_power(self) -> bool {
        matches!(self, Self::Pow | Self::StarStar)
    }

    /// The operator as written in `.ode` text.
    pub fn symbol(self) -> &'static str {
        match self {
            Self::Add => "+",
            Self::Sub => "-",
            Self::Mul => "*",
            Self::Div => "/",
            Self::Pow => "^",
            Self::StarStar => "**",
            Self::Lt => "<",
            Self::Gt => ">",
            Self::Le => "<=",
            Self::Ge => ">=",
            Self::Eq => "==",
            Self::And => "&",
            Self::Or => "|",
        }
    }
}

/// The operator of an index form `[j+n]`, `[j-n]` or `[j*n]`; `None` is `[j]`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IndexOp {
    None,
    Add,
    Sub,
    Mul,
}

/// An array index form in square brackets. The span covers the brackets.
#[derive(Debug, Clone, PartialEq)]
pub enum Index {
    /// `[start..end]`. `start` may be larger than `end`.
    Range { start: u32, end: u32, span: Span },
    /// `[j]` (with `op` `None` and `n` 0), `[j+n]`, `[j-n]` or `[j*n]`.
    Var { op: IndexOp, n: u32, span: Span },
    /// `[n]`, a constant. XPPAUT reads `f[3]` as the name `f3`; the expansion
    /// pass makes that name, so no later pass sees this form.
    Fixed { n: u32, span: Span },
}

impl Index {
    pub fn span(&self) -> Span {
        match self {
            Self::Range { span, .. } | Self::Var { span, .. } | Self::Fixed { span, .. } => *span,
        }
    }

    /// A copy with every span replaced by [`DUMMY_SPAN`].
    pub fn strip_spans(&self) -> Index {
        match self {
            Self::Range { start, end, .. } => Self::Range {
                start: *start,
                end: *end,
                span: DUMMY_SPAN,
            },
            Self::Var { op, n, .. } => Self::Var {
                op: *op,
                n: *n,
                span: DUMMY_SPAN,
            },
            Self::Fixed { n, .. } => Self::Fixed {
                n: *n,
                span: DUMMY_SPAN,
            },
        }
    }
}

/// A name as written, with its lower-case lookup key ([`Ident::key`]) and an
/// optional index form. The span covers the name and its index.
#[derive(Debug, Clone, PartialEq)]
pub struct Ident {
    /// The name as written. Change it with [`Ident::set_name`], which keeps the key in step.
    pub text: Box<str>,
    /// The key when it differs from `text`, and `None` when it is equal, so that a name
    /// written in lower case holds one string. [`Ident::new`] and [`Ident::set_name`] keep
    /// it so, which makes the derived equality compare the keys.
    key: Option<Box<str>>,
    /// Boxed, since few names carry an index form and every name is an [`Expr`] node.
    pub index: Option<Box<Index>>,
    pub span: Span,
}

impl Ident {
    /// A name with its text as written and its lower-case lookup key. The key is stored
    /// only when it differs from the text.
    pub fn new(text: &str, key: &str, index: Option<Box<Index>>, span: Span) -> Ident {
        Ident {
            text: text.into(),
            key: (key != text).then(|| key.into()),
            index,
            span,
        }
    }

    /// The lower-case lookup key.
    pub fn key(&self) -> &str {
        self.key.as_deref().unwrap_or(&self.text)
    }

    /// Replaces the text and the key of the name.
    pub fn set_name(&mut self, text: &str, key: &str) {
        self.key = (key != text).then(|| key.into());
        self.text = text.into();
    }

    /// A copy with every span replaced by [`DUMMY_SPAN`].
    pub fn strip_spans(&self) -> Ident {
        Ident {
            text: self.text.clone(),
            key: self.key.clone(),
            index: self.index.as_ref().map(|i| Box::new(i.strip_spans())),
            span: DUMMY_SPAN,
        }
    }
}

/// An expression.
#[derive(Debug, Clone, PartialEq)]
pub enum Expr {
    /// A number literal with its value and its text as written. The lexer
    /// reads no sign, so `value` is never negative in a parsed model (`-2`
    /// is `Unary` `Neg` of `2`). A hand-built negative `value` is written as
    /// `-2`, or `(-2)` where a prefix needs parentheses, and reparses as
    /// `Neg` of `2`, so it does not round-trip.
    Num {
        value: f64,
        text: Box<str>,
        span: Span,
    },
    /// A name, possibly with an index form (`x`, `x[j+1]`).
    Name(Ident),
    /// A bare index form used as a value (`[j]`, `[j+1]`).
    Index(Index),
    Unary {
        op: UnaryOp,
        operand: Box<Expr>,
        span: Span,
    },
    /// `implicit` is true only for a `Mul` written without `*` (`2x`).
    Binary {
        op: BinaryOp,
        lhs: Box<Expr>,
        rhs: Box<Expr>,
        implicit: bool,
        span: Span,
    },
    /// A call of any arity; builtin arity is checked later. The name is boxed so that
    /// a call does not make every node larger.
    Call {
        name: Box<Ident>,
        args: Vec<Expr>,
        span: Span,
    },
    /// `if(cond)then(then)else(else_)`.
    If {
        cond: Box<Expr>,
        then: Box<Expr>,
        else_: Box<Expr>,
        span: Span,
    },
    /// A missing or unusable operand, already reported.
    Error { span: Span },
}

impl Expr {
    pub fn span(&self) -> Span {
        match self {
            Self::Num { span, .. }
            | Self::Unary { span, .. }
            | Self::Binary { span, .. }
            | Self::Call { span, .. }
            | Self::If { span, .. }
            | Self::Error { span } => *span,
            Self::Name(ident) => ident.span,
            Self::Index(index) => index.span(),
        }
    }

    /// True for [`Expr::Error`].
    pub fn is_error(&self) -> bool {
        matches!(self, Self::Error { .. })
    }

    /// A copy with every span replaced by [`DUMMY_SPAN`], so that two trees
    /// compare equal when they differ only in where they came from.
    pub fn strip_spans(&self) -> Expr {
        let b = |e: &Expr| Box::new(e.strip_spans());
        match self {
            Self::Num { value, text, .. } => Self::Num {
                value: *value,
                text: text.clone(),
                span: DUMMY_SPAN,
            },
            Self::Name(ident) => Self::Name(ident.strip_spans()),
            Self::Index(index) => Self::Index(index.strip_spans()),
            Self::Unary { op, operand, .. } => Self::Unary {
                op: *op,
                operand: b(operand),
                span: DUMMY_SPAN,
            },
            Self::Binary {
                op,
                lhs,
                rhs,
                implicit,
                ..
            } => Self::Binary {
                op: *op,
                lhs: b(lhs),
                rhs: b(rhs),
                implicit: *implicit,
                span: DUMMY_SPAN,
            },
            Self::Call { name, args, .. } => Self::Call {
                name: Box::new(name.strip_spans()),
                args: args.iter().map(Expr::strip_spans).collect(),
                span: DUMMY_SPAN,
            },
            Self::If {
                cond, then, else_, ..
            } => Self::If {
                cond: b(cond),
                then: b(then),
                else_: b(else_),
                span: DUMMY_SPAN,
            },
            Self::Error { .. } => Self::Error { span: DUMMY_SPAN },
        }
    }
}

/// A whole `.ode` file: its statements in source order.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Model {
    pub statements: Vec<Stmt>,
    /// The names that statements dropped by [`expand`](crate::expand())
    /// would have declared, so that [`check`](crate::check()) does not
    /// report their uses as undefined. Empty for every model the parser
    /// and the include pass make.
    pub suppressed: Vec<SuppressedName>,
}

/// A name that a statement dropped by array expansion would have declared.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct SuppressedName {
    /// The lower-case key: the whole name, or its root when `indexed`.
    pub key: String,
    /// True when the name had an index, so that it stands for the root
    /// followed by any index.
    pub indexed: bool,
}

impl Model {
    /// A copy with every span replaced by [`DUMMY_SPAN`].
    pub fn strip_spans(&self) -> Model {
        Model {
            statements: self.statements.iter().map(Stmt::strip_spans).collect(),
            suppressed: self.suppressed.clone(),
        }
    }
}

/// One statement. `span` covers its full text: every continuation line, a
/// trailing comment and, for `markov` and array blocks, the lines that
/// belong to it.
#[derive(Debug, Clone, PartialEq)]
pub struct Stmt {
    pub kind: StmtKind,
    /// A `#` comment after the statement on the same line. It is allowed
    /// after `par`, `number` and `@` lines; anywhere else the parser reports
    /// it but keeps it here.
    pub comment: Option<Comment>,
    pub span: Span,
    /// The index `j` when array expansion made this statement as one copy
    /// of a range line or of a block body statement; `None` for every
    /// statement the parser makes. Copies keep the template's spans, so
    /// this is what tells the copies of one line apart.
    pub array_index: Option<i64>,
    /// For an array copy, the template it was copied from: one id per
    /// range line, or per body statement of an array block, numbered
    /// within one [`expand`](crate::expand()) call. A file included twice
    /// gives two templates. `None` for every statement the parser makes.
    pub array_template: Option<u32>,
}

impl Stmt {
    /// A copy with every span replaced by [`DUMMY_SPAN`]. The array index
    /// and template id are not spans and are kept.
    pub fn strip_spans(&self) -> Stmt {
        Stmt {
            kind: self.kind.strip_spans(),
            comment: self.comment.as_ref().map(Comment::strip_spans),
            span: DUMMY_SPAN,
            array_index: self.array_index,
            array_template: self.array_template,
        }
    }
}

/// A `#` comment. `text` starts with the `#` and has no line terminator.
#[derive(Debug, Clone, PartialEq)]
pub struct Comment {
    pub text: String,
    pub span: Span,
}

impl Comment {
    pub fn strip_spans(&self) -> Comment {
        Comment {
            text: self.text.clone(),
            span: DUMMY_SPAN,
        }
    }
}

/// A value in a `par`, `number`, `init` or `table` header, or on the right
/// of `x(0)=`.
#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    /// An optionally negative number literal. `text` is the literal as
    /// written, with a leading `-` when there is one (`-1.5e3`).
    Num {
        value: f64,
        text: Box<str>,
        span: Span,
    },
    /// A bare index form (`[j]`, `[j+1]`), expanded with the arrays.
    Index(Index),
    /// The value of an array line such as `x[1..3](0)=0.1*[j]` when it is not one of the
    /// forms above: a formula of numbers and `[j]`, as XPPAUT 8.5.2 reads there. It is
    /// worked out for each element when the model is lowered.
    Formula(Box<Expr>),
    /// A value that is not a literal, already reported.
    Error { span: Span },
}

impl Value {
    pub fn span(&self) -> Span {
        match self {
            Self::Num { span, .. } | Self::Error { span } => *span,
            Self::Index(index) => index.span(),
            Self::Formula(expr) => expr.span(),
        }
    }

    pub fn strip_spans(&self) -> Value {
        match self {
            Self::Num { value, text, .. } => Self::Num {
                value: *value,
                text: text.clone(),
                span: DUMMY_SPAN,
            },
            Self::Index(index) => Self::Index(index.strip_spans()),
            Self::Formula(expr) => Self::Formula(Box::new(expr.strip_spans())),
            Self::Error { .. } => Self::Error { span: DUMMY_SPAN },
        }
    }
}

/// One `name=value` entry of a `par`, `number` or `init` list. `value` is
/// `None` only for a bare name in a `par` list, which means 0.
#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub name: Ident,
    pub value: Option<Value>,
    pub span: Span,
}

impl Entry {
    pub fn strip_spans(&self) -> Entry {
        Entry {
            name: self.name.strip_spans(),
            value: self.value.as_ref().map(Value::strip_spans),
            span: DUMMY_SPAN,
        }
    }
}

/// One `name=value` entry of an `@` line or a `set` block. The value is
/// kept as source text (it may be a number, a name, a file name or a
/// button definition such as `Fit:wf`).
#[derive(Debug, Clone, PartialEq)]
pub struct RawAssign {
    pub name: Ident,
    pub value: String,
    pub value_span: Span,
    pub span: Span,
    /// True for an `@` entry with a blank or tab around `=`. XPPAUT 8.0
    /// ignores such an entry, and the parser warns about it (ODE0025).
    /// In a `set` block: true for an entry XPPAUT does not read (see
    /// `set_entries` in the parser).
    pub spaced: bool,
}

impl RawAssign {
    pub fn strip_spans(&self) -> RawAssign {
        RawAssign {
            name: self.name.strip_spans(),
            value: self.value.clone(),
            value_span: DUMMY_SPAN,
            span: DUMMY_SPAN,
            spaced: self.spaced,
        }
    }
}

/// One `name=expr` assignment in a `global` block.
#[derive(Debug, Clone, PartialEq)]
pub struct Assign {
    pub name: Ident,
    pub rhs: Expr,
    pub span: Span,
}

impl Assign {
    pub fn strip_spans(&self) -> Assign {
        Assign {
            name: self.name.strip_spans(),
            rhs: self.rhs.strip_spans(),
            span: DUMMY_SPAN,
        }
    }
}

/// One row of a `markov` statement: one `{expr}` per state. A trailing
/// comment is reported and kept.
#[derive(Debug, Clone, PartialEq)]
pub struct MarkovRow {
    pub entries: Vec<Expr>,
    pub comment: Option<Comment>,
    /// The row text, without the trailing comment.
    pub span: Span,
}

impl MarkovRow {
    pub fn strip_spans(&self) -> MarkovRow {
        MarkovRow {
            entries: self.entries.iter().map(Expr::strip_spans).collect(),
            comment: self.comment.as_ref().map(Comment::strip_spans),
            span: DUMMY_SPAN,
        }
    }
}

/// A line that belongs to a `markov` statement: a row, or a full-line
/// comment between rows. Blank lines are not stored.
#[derive(Debug, Clone, PartialEq)]
pub enum MarkovLine {
    Row(MarkovRow),
    Comment(Comment),
}

impl MarkovLine {
    pub fn strip_spans(&self) -> MarkovLine {
        match self {
            Self::Row(r) => Self::Row(r.strip_spans()),
            Self::Comment(c) => Self::Comment(c.strip_spans()),
        }
    }
}

/// How an ODE left side was written.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OdeForm {
    /// `x'=`
    Prime,
    /// `dx/dt=`
    Ddt,
}

/// The family of a statement PhaseCont keeps but does not support.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Unsupported {
    /// `volt`, `x(t)=...`, or `int{` / `int[` in a formula.
    Volterra,
    /// `bndry`, `bdry` (any first word starting with `b`).
    Boundary,
    /// `0=...` or `solv`.
    Dae,
    Special,
    Export,
    /// `options file`.
    OptionsFile,
    HomBcs,
    /// `table name file`.
    FileTable,
    /// `sum(..)of(..)` in a formula.
    SumOf,
    /// A line that starts with `"`.
    ActiveComment,
}

/// What a statement is.
#[derive(Debug, Clone, PartialEq)]
pub enum StmtKind {
    /// `x'=rhs` or `dx/dt=rhs`.
    Ode {
        name: Ident,
        form: OdeForm,
        rhs: Box<Expr>,
    },
    /// `x(t+1)=rhs`.
    Map { name: Ident, rhs: Box<Expr> },
    /// `x(0)=value`.
    InitValue { name: Ident, value: Box<Value> },
    /// `init x=1,y=2`.
    Init { entries: Vec<Entry> },
    /// `par a=1,b=2`.
    Par { entries: Vec<Entry> },
    /// `number c=3`.
    Number { entries: Vec<Entry> },
    /// `!name=rhs`.
    Derived { name: Ident, rhs: Box<Expr> },
    /// `name=rhs`.
    Fixed { name: Ident, rhs: Box<Expr> },
    /// `aux name=rhs`.
    Aux { name: Ident, rhs: Box<Expr> },
    /// `f(u,v)=rhs`. The name and the parameters have no index.
    Function {
        name: Ident,
        params: Vec<Ident>,
        rhs: Box<Expr>,
    },
    /// `table name % npts lo hi rhs`.
    Table {
        name: Ident,
        npts: Box<Value>,
        lo: Box<Value>,
        hi: Box<Value>,
        rhs: Box<Expr>,
    },
    /// `@ name=value ...`.
    Options { entries: Vec<RawAssign> },
    /// `#include path`. `path` is the text after the keyword, trimmed.
    Include { path: String, path_span: Span },
    /// `set name {a=1,b=2}`.
    Set {
        name: Ident,
        entries: Vec<RawAssign>,
    },
    /// `global sign cond {name=expr; ...}`, with `sign` -1, 0 or 1.
    Global {
        sign: i8,
        cond: Box<Expr>,
        assigns: Vec<Assign>,
    },
    /// `markov name n`, then `n` rows of `n` entries each. `lines` holds the
    /// rows and the comment lines between them, in source order.
    Markov {
        name: Ident,
        states: u32,
        lines: Vec<MarkovLine>,
    },
    /// `wiener w1,w2`.
    Wiener { names: Vec<Ident> },
    /// `only y,x,w`: the words of the line, split at commas and blanks, as
    /// written. Each [`Ident`] is a raw word (`Ident::text` is the word and
    /// `Ident::key` its lower case, with no index form); the check decides
    /// which words name a state, an `aux` quantity or `t`.
    Only { names: Vec<Ident> },
    /// `%[start..end]`, the statements, `%`. Blocks do not nest, so `body`
    /// holds no `Block`. Bounds are as written; Task 8 rejects negative ones.
    Block {
        start: i64,
        end: i64,
        range_span: Span,
        body: Vec<Stmt>,
    },
    /// An array block whose `%[..]` line is malformed and was reported.
    /// It holds the statements up to the matching `%`, so they do not leak
    /// to the top level. The array pass neither expands nor checks it.
    BadBlock { body: Vec<Stmt> },
    /// A full-line `#` comment.
    Comment(Comment),
    /// A statement kept as raw source text (the statement's span).
    Unsupported { family: Unsupported, text: String },
    /// `done`. Nothing after it is parsed.
    Done,
}

impl StmtKind {
    /// A copy with every span replaced by [`DUMMY_SPAN`].
    pub fn strip_spans(&self) -> StmtKind {
        let entries = |e: &[Entry]| e.iter().map(Entry::strip_spans).collect();
        let raw = |e: &[RawAssign]| e.iter().map(RawAssign::strip_spans).collect();
        match self {
            Self::Ode { name, form, rhs } => Self::Ode {
                name: name.strip_spans(),
                form: *form,
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Map { name, rhs } => Self::Map {
                name: name.strip_spans(),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::InitValue { name, value } => Self::InitValue {
                name: name.strip_spans(),
                value: Box::new(value.strip_spans()),
            },
            Self::Init { entries: e } => Self::Init {
                entries: entries(e),
            },
            Self::Par { entries: e } => Self::Par {
                entries: entries(e),
            },
            Self::Number { entries: e } => Self::Number {
                entries: entries(e),
            },
            Self::Derived { name, rhs } => Self::Derived {
                name: name.strip_spans(),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Fixed { name, rhs } => Self::Fixed {
                name: name.strip_spans(),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Aux { name, rhs } => Self::Aux {
                name: name.strip_spans(),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Function { name, params, rhs } => Self::Function {
                name: name.strip_spans(),
                params: params.iter().map(Ident::strip_spans).collect(),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Table {
                name,
                npts,
                lo,
                hi,
                rhs,
            } => Self::Table {
                name: name.strip_spans(),
                npts: Box::new(npts.strip_spans()),
                lo: Box::new(lo.strip_spans()),
                hi: Box::new(hi.strip_spans()),
                rhs: Box::new(rhs.strip_spans()),
            },
            Self::Options { entries } => Self::Options {
                entries: raw(entries),
            },
            Self::Include { path, .. } => Self::Include {
                path: path.clone(),
                path_span: DUMMY_SPAN,
            },
            Self::Set { name, entries } => Self::Set {
                name: name.strip_spans(),
                entries: raw(entries),
            },
            Self::Global {
                sign,
                cond,
                assigns,
            } => Self::Global {
                sign: *sign,
                cond: Box::new(cond.strip_spans()),
                assigns: assigns.iter().map(Assign::strip_spans).collect(),
            },
            Self::Markov {
                name,
                states,
                lines,
            } => Self::Markov {
                name: name.strip_spans(),
                states: *states,
                lines: lines.iter().map(MarkovLine::strip_spans).collect(),
            },
            Self::BadBlock { body } => Self::BadBlock {
                body: body.iter().map(Stmt::strip_spans).collect(),
            },
            Self::Wiener { names } => Self::Wiener {
                names: names.iter().map(Ident::strip_spans).collect(),
            },
            Self::Only { names } => Self::Only {
                names: names.iter().map(Ident::strip_spans).collect(),
            },
            Self::Block {
                start, end, body, ..
            } => Self::Block {
                start: *start,
                end: *end,
                range_span: DUMMY_SPAN,
                body: body.iter().map(Stmt::strip_spans).collect(),
            },
            Self::Comment(c) => Self::Comment(c.strip_spans()),
            Self::Unsupported { family, text } => Self::Unsupported {
                family: *family,
                text: text.clone(),
            },
            Self::Done => Self::Done,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_stores_its_key_only_when_it_differs_from_the_text() {
        let lower = Ident::new("x1", "x1", None, DUMMY_SPAN);
        assert_eq!((&*lower.text, lower.key()), ("x1", "x1"));
        assert!(lower.key.is_none());
        let mixed = Ident::new("Vm", "vm", None, DUMMY_SPAN);
        assert_eq!((&*mixed.text, mixed.key()), ("Vm", "vm"));
        assert!(mixed.key.is_some());
        // A name renamed to its own key compares equal to one built that way.
        let mut renamed = mixed.clone();
        renamed.set_name("vm", "vm");
        assert_eq!(renamed, Ident::new("vm", "vm", None, DUMMY_SPAN));
        assert!(renamed.key.is_none());
        renamed.set_name("Vm2", "vm2");
        assert_eq!(renamed.key(), "vm2");
        assert_ne!(renamed, Ident::new("Vm2", "Vm2", None, DUMMY_SPAN));
    }
}
