//! Where a name of a model stands, for the editor's find references and rename.
//!
//! [`target`] takes a place in a file and gives the name that is meant there,
//! with every place it stands. It works on the expanded and checked model, so
//! the places lie in the model's file and in the files it includes. The text
//! of those files is not searched: a name is found where the syntax tree has
//! it, and in the `set` and `@` values that name a variable.

use std::collections::HashSet;

use crate::Expanded;
use crate::ast::{Expr, Ident, MarkovLine, Model, RawAssign, StmtKind, Unsupported, Value};
use crate::builtins::{builtin, xppaut_keeps, yields_to_model};
use crate::check::{ModelInfo, SymbolKind, arg_number, reserved_reason};
use crate::diag::{Diagnostic, Severity};
use crate::lexer::{TokenKind, lex, lex_file};
use crate::options::is_known_option;
use crate::span::{FileId, SourceMap, Span};

/// What a name is in the place where it stands. A set of roles is the bits
/// `1 << role`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Role {
    /// The line that declares it.
    Declaration,
    /// The line that declares it as an `aux` quantity, which no formula reads.
    AuxDeclaration,
    /// A formula that reads or calls it.
    Read,
    /// `init x=`, `x(0)=`, a `global` target or an entry of a `set` block.
    Write,
    /// A word of `only`, or the value of an option that names a variable.
    Output,
    /// A parameter of a function, or its use in the body.
    Argument,
    /// Surely something else: an option name, the name of a set, a builtin.
    Other,
    /// It cannot be said what it is.
    Unsure,
}

const fn bit(role: Role) -> u16 {
    1 << role as u16
}

/// The roles of a name that one line declares.
const ALL: u16 = bit(Role::Declaration)
    | bit(Role::AuxDeclaration)
    | bit(Role::Read)
    | bit(Role::Write)
    | bit(Role::Output);
/// Of a name that an `aux` quantity shares with a parameter or a fixed
/// quantity, the roles of the `aux` quantity. Formulas read the other one.
const OF_AUX: u16 = bit(Role::AuxDeclaration) | bit(Role::Output);
const DECLARATIONS: u16 = bit(Role::Declaration) | bit(Role::AuxDeclaration);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Occurrence {
    span: Span,
    role: Role,
    /// The statement it is in.
    stmt: usize,
}

/// The options whose value is the name of a variable or a parameter.
fn names_a_variable(option: &str) -> bool {
    matches!(
        option,
        "xp" | "yp" | "zp" | "rangeover" | "poivar" | "autovar" | "fold" | "s1" | "s2" | "s3"
    ) || matches!(option.as_bytes(), [b'x' | b'y' | b'z', b'p', b'2'..=b'8'])
}

struct Walk<'a> {
    key: &'a str,
    /// Whether a formula that reads a builtin of this name means the model's.
    own: bool,
    stmt: usize,
    out: Vec<Occurrence>,
}

impl Walk<'_> {
    fn add(&mut self, span: Span, role: Role) {
        self.out.push(Occurrence {
            span,
            role,
            stmt: self.stmt,
        });
    }

    fn name(&mut self, id: &Ident, role: Role) {
        if id.key() == self.key {
            self.add(id.span, role);
        }
    }

    /// A name that a formula reads or calls; `params` are the parameters of
    /// the function it is in.
    fn read(&mut self, id: &Ident, params: &[Ident]) {
        if id.key() != self.key {
            return;
        }
        let argument = params.iter().any(|p| p.key() == self.key)
            || arg_number(self.key).is_some_and(|k| k <= params.len());
        let role = if argument {
            Role::Argument
        } else if builtin(self.key).is_some() && !self.own {
            Role::Other
        } else {
            Role::Read
        };
        self.add(id.span, role);
    }

    fn expr(&mut self, expr: &Expr, params: &[Ident]) {
        match expr {
            Expr::Num { .. } | Expr::Index(_) | Expr::Error { .. } => {}
            Expr::Name(id) => self.read(id, params),
            Expr::Unary { operand, .. } => self.expr(operand, params),
            Expr::Binary { .. } => {
                // A long sum is a deep tree down its left side, so that side
                // is walked in a loop.
                let mut left = expr;
                while let Expr::Binary { lhs, rhs, .. } = left {
                    self.expr(rhs, params);
                    left = lhs;
                }
                self.expr(left, params);
            }
            Expr::Call { name, args, .. } => {
                self.read(name, params);
                for a in args {
                    self.expr(a, params);
                }
            }
            Expr::If {
                cond, then, else_, ..
            } => {
                self.expr(cond, params);
                self.expr(then, params);
                self.expr(else_, params);
            }
        }
    }

    fn value(&mut self, option: &RawAssign) {
        if option.value.eq_ignore_ascii_case(self.key) {
            let role = if names_a_variable(option.name.key()) {
                Role::Output
            } else {
                Role::Unsure
            };
            self.add(option.value_span, role);
        }
    }

    fn statement(&mut self, kind: &StmtKind) {
        match kind {
            StmtKind::Ode { name, rhs, .. }
            | StmtKind::Map { name, rhs }
            | StmtKind::Derived { name, rhs }
            | StmtKind::Fixed { name, rhs }
            | StmtKind::Table { name, rhs, .. } => {
                self.name(name, Role::Declaration);
                self.expr(rhs, &[]);
            }
            StmtKind::Aux { name, rhs } => {
                self.name(name, Role::AuxDeclaration);
                self.expr(rhs, &[]);
            }
            StmtKind::InitValue { name, value } => {
                self.name(name, Role::Write);
                if let Value::Formula(expr) = &**value {
                    self.expr(expr, &[]);
                }
            }
            StmtKind::Init { entries } => {
                for e in entries {
                    self.name(&e.name, Role::Write);
                }
            }
            StmtKind::Par { entries } | StmtKind::Number { entries } => {
                for e in entries {
                    self.name(&e.name, Role::Declaration);
                }
            }
            StmtKind::Function { name, params, rhs } => {
                self.name(name, Role::Declaration);
                for p in params {
                    self.name(p, Role::Argument);
                }
                self.expr(rhs, params);
            }
            StmtKind::Options { entries } => {
                for e in entries {
                    // XPPAUT reads the text before `=` as an option, not as a
                    // name of the model.
                    let role = if is_known_option(self.key) {
                        Role::Other
                    } else {
                        Role::Unsure
                    };
                    self.name(&e.name, role);
                    self.value(e);
                }
            }
            StmtKind::Set { name, entries } => {
                self.name(name, Role::Other);
                for e in entries {
                    // An entry of a set is a name of the model or an option.
                    let role = if is_known_option(self.key) {
                        Role::Unsure
                    } else {
                        Role::Write
                    };
                    self.name(&e.name, role);
                    self.value(e);
                }
            }
            StmtKind::Global { cond, assigns, .. } => {
                self.expr(cond, &[]);
                for a in assigns {
                    self.name(&a.name, Role::Write);
                    self.expr(&a.rhs, &[]);
                }
            }
            StmtKind::Markov { name, lines, .. } => {
                self.name(name, Role::Declaration);
                for line in lines {
                    if let MarkovLine::Row(row) = line {
                        for e in &row.entries {
                            self.expr(e, &[]);
                        }
                    }
                }
            }
            StmtKind::Wiener { names } => {
                for n in names {
                    self.name(n, Role::Declaration);
                }
            }
            StmtKind::Only { names } => {
                for n in names {
                    self.name(n, Role::Output);
                }
            }
            StmtKind::Include { .. }
            | StmtKind::Block { .. }
            | StmtKind::BadBlock { .. }
            | StmtKind::Comment(_)
            | StmtKind::Unsupported { .. }
            | StmtKind::Done => {}
        }
    }
}

/// Every place where `key` stands in `model`, each once, in the order of the
/// files and of their text. The copies that an array makes of a line stand in
/// one place.
fn occurrences(model: &Model, info: &ModelInfo, key: &str) -> Vec<Occurrence> {
    let own = yields_to_model(key) && info.symbol(key).is_some_and(|s| s.kind != SymbolKind::Aux);
    let mut walk = Walk {
        key,
        own,
        stmt: 0,
        out: Vec::new(),
    };
    for (i, stmt) in model.statements.iter().enumerate() {
        walk.stmt = i;
        walk.statement(&stmt.kind);
    }
    let mut out = walk.out;
    let at = |o: &Occurrence| (o.span.file.0, o.span.start(), o.span.end(), o.role);
    out.sort_by_key(at);
    out.dedup_by_key(|o| at(o));
    out
}

/// One place of the name that was asked for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Place {
    pub span: Span,
    /// True where the name is declared.
    pub declaration: bool,
}

/// The name that is meant at a place of a file.
#[derive(Debug, Clone, PartialEq)]
pub struct Target {
    /// The lower-case name.
    pub key: String,
    /// Where it stands. An array line writes its names with an index, so a
    /// place may read `x[j]` for the name `x1`.
    pub places: Vec<Place>,
    /// True when an array line declares it.
    pub array: bool,
    /// For a parameter of a function, the statement of the function.
    pub function: Option<usize>,
    /// The places where the same spelling is surely something else.
    pub others: Vec<Span>,
}

/// Why no name of the model is meant at a place.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NoTarget {
    /// A builtin function, `t`, `pi`, a keyword or `argK`.
    Builtin,
    /// The name of an option or of a set, or a word that nothing declares.
    Nothing,
    /// A value or a `set` entry of this spelling that may or may not be the
    /// name of the model.
    Unsure,
}

/// The name that stands at byte `offset` of `file`, where the lexer reads
/// `word`.
pub fn target(
    model: &Expanded,
    file: FileId,
    offset: usize,
    word: &str,
) -> Result<Target, NoTarget> {
    let mut key = word.to_ascii_lowercase();
    let holds = |o: &Occurrence, at: usize| {
        o.span.file == file && o.span.start() <= at && at <= o.span.end()
    };
    let mut all = occurrences(&model.expanded, &model.info, &key);
    let mut here = all.iter().find(|o| holds(o, offset)).copied();
    // `dx/dt=` declares `x`, and the lexer reads the word `dx`.
    if here.is_none() && key.len() > 1 && key.starts_with('d') {
        let rest = key[1..].to_string();
        let found = occurrences(&model.expanded, &model.info, &rest);
        let at = found.iter().find(|o| {
            holds(o, offset.max(o.span.start()))
                && o.span.start() <= offset + 1
                && o.role == Role::Declaration
        });
        if let Some(&o) = at {
            here = Some(o);
            key = rest;
            all = found;
        }
    }
    let reserved = matches!(key.as_str(), "t" | "pi" | "not" | "if" | "then" | "else")
        || arg_number(&key).is_some();
    let declared = model.info.symbol(&key).is_some();
    let Some(here) = here else {
        return Err(if reserved || (builtin(&key).is_some() && !declared) {
            NoTarget::Builtin
        } else {
            NoTarget::Nothing
        });
    };
    let symbols: Vec<_> = model
        .info
        .symbols
        .iter()
        .filter(|s| s.name.key() == key)
        .collect();
    let (roles, function) = match here.role {
        Role::Argument if arg_number(&key).is_none() => (bit(Role::Argument), Some(here.stmt)),
        Role::Argument => return Err(NoTarget::Builtin),
        Role::Unsure => return Err(NoTarget::Unsure),
        Role::Other if builtin(&key).is_some() => return Err(NoTarget::Builtin),
        Role::Other => return Err(NoTarget::Nothing),
        _ if symbols.is_empty() => {
            return Err(if reserved || builtin(&key).is_some() {
                NoTarget::Builtin
            } else {
                NoTarget::Nothing
            });
        }
        _ if symbols.len() == 1 => (ALL, None),
        role if bit(role) & OF_AUX != 0 => (OF_AUX, None),
        _ => (ALL & !OF_AUX, None),
    };
    let wanted =
        |o: &Occurrence| bit(o.role) & roles != 0 && function.is_none_or(|stmt| o.stmt == stmt);
    let params: &[Ident] = match function.map(|i| &model.expanded.statements[i].kind) {
        Some(StmtKind::Function { params, .. }) => params,
        _ => &[],
    };
    let places = all
        .iter()
        .filter(|o| wanted(o))
        .map(|o| Place {
            span: o.span,
            declaration: bit(o.role) & DECLARATIONS != 0 || params.iter().any(|p| p.span == o.span),
        })
        .collect();
    // The symbol that is meant: the `aux` quantity or the other one.
    let symbol = symbols
        .iter()
        .find(|s| (s.kind == SymbolKind::Aux) == (roles == OF_AUX))
        .or(symbols.first());
    let array = function.is_none()
        && symbol.is_some_and(|s| {
            model
                .expanded
                .statements
                .get(s.stmt)
                .is_some_and(|s| s.array_template.is_some())
        });
    let others = all
        .iter()
        .filter(|o| !wanted(o) && o.role != Role::Unsure)
        .map(|o| o.span)
        .collect();
    Ok(Target {
        key,
        places,
        array,
        function,
        others,
    })
}

/// `line 3`, or `line 3 of params.inc` for a file other than the model's own.
fn line_of(map: &SourceMap, span: Span) -> String {
    let (line, _) = map.line_col(span);
    if span.file.0 == 0 {
        format!("line {line}")
    } else {
        let name = map.name(span.file);
        let short = name.rsplit(['/', '\\']).next().unwrap_or(name);
        format!("line {line} of {short}")
    }
}

fn first_error(model: &Expanded) -> Option<&Diagnostic> {
    model
        .diagnostics
        .iter()
        .find(|d| d.severity == Severity::Error)
}

/// Why `new` cannot be the name of anything, or `None` when it can.
fn refused_name(new: &str) -> Option<String> {
    let (tokens, _) = lex(FileId(0), new);
    let whole = tokens.len() == 2
        && tokens[0].kind == TokenKind::Name
        && tokens[0].span.start() == 0
        && tokens[0].span.end() == new.len();
    if !whole {
        return Some(format!(
            "`{new}` is not a name: a name starts with a letter and holds letters, digits, \
             `_` and `.`"
        ));
    }
    let key = new.to_ascii_lowercase();
    if builtin(&key).is_some() {
        return Some(format!(
            "`{new}` is a builtin function; choose another name"
        ));
    }
    if let Some(why) = reserved_reason(&key) {
        return Some(format!("`{new}` {why}; choose another name"));
    }
    xppaut_keeps(&key).then(|| {
        format!(
            "XPPAUT 8.5.2 keeps the name `{new}` for itself and refuses a file that declares \
             it; choose another name"
        )
    })
}

/// The statement of `span`'s file that holds it.
fn within(outer: Span, inner: Span) -> bool {
    outer.file == inner.file && outer.start() <= inner.start() && inner.end() <= outer.end()
}

/// Every name token of the files of `map` whose lower-case spelling is `key`,
/// with the token before and after it. Comments are tokens of their own, so
/// their words are not among them.
fn tokens_of<'a>(map: &'a SourceMap, key: &'a str) -> impl Iterator<Item = Spelled> + 'a {
    (0..map.file_count() as u32)
        .map(FileId)
        .flat_map(move |file| {
            let text = map.text(file);
            let (tokens, _) = lex_file(file, text, file.0 == 0);
            let found: Vec<Spelled> = tokens
                .iter()
                .enumerate()
                .filter(|(_, t)| {
                    t.kind == TokenKind::Name
                        && text[t.span.start()..t.span.end()].eq_ignore_ascii_case(key)
                })
                .map(|(i, t)| Spelled {
                    span: t.span,
                    after_bracket: i > 0 && tokens[i - 1].kind == TokenKind::LBracket,
                    // A word, then a blank and a value, as after `par` or `aux`.
                    word_and_blank: tokens.get(i + 1).is_some_and(|next| {
                        next.preceded_by_blank
                            && !matches!(
                                next.kind,
                                TokenKind::Eq
                                    | TokenKind::Quote
                                    | TokenKind::LParen
                                    | TokenKind::LBracket
                                    | TokenKind::Slash
                            )
                    }),
                })
                .collect();
            found
        })
}

#[derive(Debug, Clone, Copy)]
struct Spelled {
    span: Span,
    /// The index of an array, as `j` in `x[j]`.
    after_bracket: bool,
    word_and_blank: bool,
}

/// The places to write `new` at, to rename `target`. The model must load
/// without errors. Every place must read as the old name, and every other
/// spelling of the old name in the files must surely mean something else;
/// otherwise the message says which line stands in the way. [`check_renamed`]
/// checks the edited model.
pub fn rename(
    model: &Expanded,
    map: &SourceMap,
    target: &Target,
    new: &str,
) -> Result<Vec<Span>, String> {
    can_rename(model, map, target)?;
    if let Some(why) = refused_name(new) {
        return Err(why);
    }
    // The statement of the function, for one of its parameters.
    let scope = target.function.map(|i| model.expanded.statements[i].span);
    let in_scope = |span: Span| scope.is_none_or(|s| within(s, span));
    let new_key = new.to_ascii_lowercase();
    if new_key != target.key {
        if let Some(symbol) = model.info.symbol(&new_key) {
            return Err(format!(
                "`{new}` is already a name of this model, declared on {}",
                line_of(map, symbol.name.span)
            ));
        }
        let used = tokens_of(map, &new_key).find(|t| !t.after_bracket && in_scope(t.span));
        if let Some(t) = used {
            return Err(format!(
                "`{new}` is used already on {}; choose another name",
                line_of(map, t.span)
            ));
        }
    }
    let mut spans: Vec<Span> = target.places.iter().map(|p| p.span).collect();
    spans.dedup();
    Ok(spans)
}

/// Fails when `target` cannot be renamed to any name.
pub fn can_rename(model: &Expanded, map: &SourceMap, target: &Target) -> Result<(), String> {
    let key = &target.key;
    if let Some(error) = first_error(model) {
        return Err(format!(
            "a rename needs a model that loads; fix the error on {} first",
            line_of(map, error.span)
        ));
    }
    if target.array {
        return Err(format!(
            "`{key}` is made by an array line, so it cannot be renamed; change that line by hand"
        ));
    }
    if let Some(p) = target
        .places
        .iter()
        .find(|p| !map.text(p.span.file)[p.span.start()..p.span.end()].eq_ignore_ascii_case(key))
    {
        let written = &map.text(p.span.file)[p.span.start()..p.span.end()];
        return Err(format!(
            "{} writes `{key}` as `{written}`, so it cannot be renamed; change the array line \
             by hand",
            line_of(map, p.span)
        ));
    }
    let statements: HashSet<(u32, usize)> = model
        .expanded
        .statements
        .iter()
        .map(|s| (s.span.file.0, s.span.start()))
        .collect();
    let mut comments = Vec::new();
    let mut done = Vec::new();
    for s in &model.expanded.statements {
        match s.kind {
            StmtKind::Unsupported {
                family: Unsupported::ActiveComment,
                ..
            } => comments.push(s.span),
            StmtKind::Done => done.push(s.span),
            _ => {}
        }
    }
    let known: HashSet<(u32, usize)> = target
        .places
        .iter()
        .map(|p| p.span)
        .chain(target.others.iter().copied())
        .map(|s| (s.file.0, s.start()))
        .collect();
    let scope = target.function.map(|i| model.expanded.statements[i].span);
    for t in tokens_of(map, key) {
        let (file, start) = (t.span.file, t.span.start());
        if scope.is_some_and(|s| !within(s, t.span)) || known.contains(&(file.0, start)) {
            continue;
        }
        if t.after_bracket || done.iter().any(|d| d.file == file && d.end() <= start) {
            continue;
        }
        if let Some(c) = comments.iter().find(|c| within(**c, t.span)) {
            // XPPAUT runs the text between braces of an active comment.
            let before = &map.text(file)[c.start()..start];
            if before.rfind('{') <= before.rfind('}') {
                continue;
            }
        } else if t.word_and_blank && statements.contains(&(file.0, start)) {
            // A keyword such as `par`, not the name.
            continue;
        }
        return Err(format!(
            "{} also holds `{key}`, in text where PhaseCont cannot say what it means; change \
             the name by hand",
            line_of(map, t.span)
        ));
    }
    Ok(())
}

/// `model` with every name `from` written as `to`, in lower case.
fn respelled(model: &Model, from: &[&str], to: &str) -> Model {
    let hit = |key: &str| from.contains(&key);
    let name = |id: &mut Ident| {
        if hit(id.key()) {
            id.set_name(to, to);
        }
    };
    let value = |option: &mut RawAssign| {
        if hit(&option.value.to_ascii_lowercase()) {
            option.value = to.to_string();
        }
    };
    let mut out = model.strip_spans();
    for stmt in &mut out.statements {
        crate::expand::visit(&mut stmt.kind, &mut |slot| {
            if let crate::expand::Slot::Name(id) = slot {
                name(id);
            }
        });
        // What the walk of the array pass leaves alone.
        match &mut stmt.kind {
            StmtKind::Function { name: id, .. } => name(id),
            StmtKind::Only { names } => names.iter_mut().for_each(name),
            StmtKind::Options { entries } | StmtKind::Set { entries, .. } => {
                entries.iter_mut().for_each(value)
            }
            _ => {}
        }
    }
    out
}

/// Checks the model `new`, loaded from the edited files, against `old`: it
/// must load without errors from the same files, and be `old` with the name
/// `key` written as `name` and nothing else changed.
pub fn check_renamed(
    old: &Expanded,
    new: &Expanded,
    new_map: &SourceMap,
    key: &str,
    name: &str,
) -> Result<(), String> {
    if let Some(error) = first_error(new) {
        return Err(format!(
            "the model would not load after this rename ({} on {}), so nothing is changed",
            error.message,
            line_of(new_map, error.span)
        ));
    }
    let new_key = name.to_ascii_lowercase();
    let before = respelled(&old.expanded, &[key], key);
    let after = respelled(&new.expanded, &[key, &new_key], key);
    if before != after {
        return Err(
            "the model would mean something else after this rename, so nothing is changed"
                .to_string(),
        );
    }
    Ok(())
}
