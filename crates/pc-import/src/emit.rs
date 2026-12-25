//! Turns an imported model into `.ode` text.
//!
//! The emitter checks the model first: every name an expression reads is declared, every state
//! has an initial value, and every number is finite. Nothing defaults to 0. The text lists
//! `par`, `init`, the fixed quantities, the derivatives and `done`, and every expression is fully
//! parenthesized.

use std::collections::HashSet;

use pc_ode::parser::expr::{EXPRESSION_TOO_DEEP, MAX_DEPTH};

use crate::error::{ImportError, Kind, Result};
use crate::expr::Expr;
use crate::names::{Namer, TIME, formal_index};

/// Largest `.ode` text the emitter returns. The engine reads up to 16 MiB.
pub const MAX_OUTPUT: usize = 8 << 20;
/// Entries on one `par` or `init` line.
const PER_LINE: usize = 8;

#[derive(Debug, Clone)]
pub struct State {
    /// The name as the source wrote it.
    pub name: String,
    /// The right side of `name' = ...`.
    pub rhs: Expr,
    /// The initial value. The emitter refuses a state without one.
    pub init: Option<f64>,
}

/// A fixed quantity the MATLAB evaluator makes. `merge` marks the quantity of an `if` merge,
/// which is dropped when nothing reads it.
#[derive(Debug, Clone)]
pub struct Fixed {
    pub name: String,
    pub expr: Expr,
    pub merge: bool,
}

/// A function of the `.ode` text: `name(arg1,...,argK)=body`. The body reads the formals as
/// `arg1` to `argK`, constants, parameters and other functions. The body names the formals with
/// [`crate::names::formal`], which prints as `argK` and is never a model name.
#[derive(Debug, Clone)]
pub struct OdeFunction {
    pub name: String,
    pub nparams: usize,
    pub body: Expr,
    /// The body may also read the states, `t` and the fixed quantities. True for the functions
    /// that stand for a loop (`lp1v1`): the loop reads what is around it, and the engine reads
    /// those names inside a function body.
    pub globals: bool,
}

#[derive(Debug, Clone)]
pub struct OdeModel {
    pub title: String,
    /// Parameters with their values, in the order the source gave them.
    pub params: Vec<(String, f64)>,
    /// Fixed quantities in evaluation order. One may read parameters, states, `t` and the
    /// quantities before it.
    pub fixed: Vec<(String, Expr)>,
    pub states: Vec<State>,
    /// Functions the fixed quantities and the right sides call.
    pub functions: Vec<OdeFunction>,
}

/// The result of an import.
#[derive(Debug, Clone, PartialEq)]
pub struct Imported {
    /// The `.ode` text.
    pub ode: String,
    /// Changes the importer made that the user should know about.
    pub warnings: Vec<String>,
}

pub fn emit(m: &OdeModel) -> Result<Imported> {
    if m.states.is_empty() {
        return Err(ImportError::new(
            Kind::NoDynamics,
            "the model has no differential equation",
        ));
    }
    let mut namer = Namer::new();
    let mut seen: HashSet<&str> = HashSet::new();
    let all = m
        .params
        .iter()
        .map(|(n, _)| n.as_str())
        .chain(m.fixed.iter().map(|(n, _)| n.as_str()))
        .chain(m.functions.iter().map(|f| f.name.as_str()))
        .chain(m.states.iter().map(|s| s.name.as_str()));
    for n in all {
        if !seen.insert(n) {
            return Err(ImportError::new(
                Kind::NameCollision,
                format!(
                    "`{n}` is declared more than once (as a parameter, a fixed quantity or a state)"
                ),
            ));
        }
    }
    for (n, v) in &m.params {
        namer.declare(n)?;
        if !v.is_finite() {
            return Err(ImportError::new(
                Kind::Unsupported,
                format!("the parameter `{n}` is infinite or not a number"),
            ));
        }
    }
    for (n, _) in &m.fixed {
        namer.declare(n)?;
    }
    for fun in &m.functions {
        namer.declare(&fun.name)?;
        if fun.nparams == 0 || fun.nparams > 9 {
            return Err(ImportError::new(
                Kind::Unsupported,
                format!(
                    "the function `{}` has {} formals; `.ode` takes 1 to 9",
                    fun.name, fun.nparams
                ),
            ));
        }
    }
    for s in &m.states {
        namer.declare(&s.name)?;
    }
    let outside: HashSet<&str> = m
        .states
        .iter()
        .map(|s| s.name.as_str())
        .chain(m.fixed.iter().map(|(n, _)| n.as_str()))
        .chain(std::iter::once(TIME))
        .collect();
    for fun in &m.functions {
        check_function(fun, &m.params, &outside)?;
    }

    // Names an expression may read.
    let mut known: HashSet<&str> = HashSet::new();
    known.insert(TIME);
    known.extend(m.params.iter().map(|(n, _)| n.as_str()));
    known.extend(m.states.iter().map(|s| s.name.as_str()));
    let fixed_names: HashSet<&str> = m.fixed.iter().map(|(n, _)| n.as_str()).collect();
    let mut earlier: HashSet<&str> = HashSet::new();
    for (n, e) in &m.fixed {
        check_reads(e, n, &known, &earlier, &fixed_names)?;
        earlier.insert(n.as_str());
    }
    let all_fixed = fixed_names.clone();
    for s in &m.states {
        check_reads(&s.rhs, &s.name, &known, &all_fixed, &fixed_names)?;
    }

    let mut out = String::new();
    out.push_str("# ");
    out.push_str(&comment(&m.title));
    out.push('\n');

    for chunk in m.params.chunks(PER_LINE) {
        out.push_str("par ");
        let items: Vec<String> = chunk
            .iter()
            .map(|(n, v)| format!("{}={}", namer.print_name(n), pc_ode::format_number(*v)))
            .collect();
        out.push_str(&items.join(","));
        out.push('\n');
    }

    let mut inits = Vec::with_capacity(m.states.len());
    for s in &m.states {
        let Some(v) = s.init else {
            return Err(ImportError::new(
                Kind::MissingValue,
                format!("the state `{}` has no initial value", s.name),
            ));
        };
        if !v.is_finite() {
            return Err(ImportError::new(
                Kind::Unsupported,
                format!(
                    "the initial value of `{}` is infinite or not a number",
                    s.name
                ),
            ));
        }
        inits.push(format!(
            "{}={}",
            namer.print_name(&s.name),
            pc_ode::format_number(v)
        ));
    }
    for chunk in inits.chunks(PER_LINE) {
        out.push_str("init ");
        out.push_str(&chunk.join(","));
        out.push('\n');
    }

    let print = |n: &str| namer.print_name(n);
    for fun in &m.functions {
        out.push_str(&print(&fun.name));
        out.push('(');
        let formals: Vec<String> = (1..=fun.nparams).map(|k| format!("arg{k}")).collect();
        out.push_str(&formals.join(","));
        out.push_str(")=");
        out.push_str(&fun.body.to_ode(&print));
        out.push('\n');
        guard(&out)?;
    }
    for (n, e) in &m.fixed {
        out.push_str(&print(n));
        out.push('=');
        out.push_str(&e.to_ode(&print));
        out.push('\n');
        guard(&out)?;
    }
    for s in &m.states {
        out.push_str(&print(&s.name));
        out.push_str("'=");
        out.push_str(&s.rhs.to_ode(&print));
        out.push('\n');
        guard(&out)?;
    }
    out.push_str("done\n");
    readable(&out)?;

    let mut warnings = namer.take_warnings();
    warnings.extend(long_lines(&out));
    Ok(Imported { ode: out, warnings })
}

/// Refuses a formula that the reader would refuse as nested too deeply. Each level takes a
/// byte of its own that is in no name and no number (a bracket, an operator or the blank
/// after `not`), so only a line with more such bytes than the limit is parsed.
fn readable(ode: &str) -> Result<()> {
    let mark = |b: u8| !(b.is_ascii_alphanumeric() || b == b'_' || b == b'.');
    let may_nest =
        |l: &&str| l.len() > MAX_DEPTH && l.bytes().filter(|&b| mark(b)).count() > MAX_DEPTH;
    for line in ode.lines().filter(may_nest) {
        let (_, diagnostics) = pc_ode::parse(line, pc_ode::FileId(0));
        if diagnostics.iter().any(|d| d.code == EXPRESSION_TOO_DEEP) {
            let head = line.split(['=', '\'', '(']).next().unwrap_or(line);
            return Err(ImportError::new(
                Kind::TooLarge,
                format!(
                    "the formula of `{}` is nested more than {MAX_DEPTH} levels deep, more \
                     than PhaseCont reads in an `.ode` file; this comes from many `if` blocks \
                     with `return` in a row, or from brackets inside brackets; use fewer of them",
                    head.chars().take(40).collect::<String>()
                ),
            ));
        }
    }
    Ok(())
}

/// The longest line, without its line break, that XPPAUT 8.5.2 reads (measured 2026-12-24).
const XPPAUT_LINE: usize = 1021;

/// One warning for all statements that are longer than XPPAUT reads; the text is not changed.
fn long_lines(ode: &str) -> Option<String> {
    let mut long = ode.lines().filter(|l| l.len() > XPPAUT_LINE);
    let first = long.next()?;
    let head = first.split(['=', '\'', '(']).next().unwrap_or(first);
    let more = match long.count() {
        0 => String::new(),
        n => format!(" (and {n} more)"),
    };
    Some(format!(
        "the line of `{}` is {} characters long{more}, and XPPAUT 8.5.2 does not read a line longer \
         than {XPPAUT_LINE}; PhaseCont reads the file",
        head.chars().take(40).collect::<String>(),
        first.len()
    ))
}

/// A function body reads its formals, the parameters and other functions, nothing else.
fn check_function(
    fun: &OdeFunction,
    params: &[(String, f64)],
    outside: &HashSet<&str>,
) -> Result<()> {
    let mut bad: Option<String> = None;
    fun.body.visit_vars(&mut |v| {
        let formal = formal_index(v).is_some_and(|k| (1..=fun.nparams).contains(&k));
        if bad.is_none()
            && !formal
            && !params.iter().any(|(n, _)| n == v)
            && !(fun.globals && outside.contains(v))
        {
            bad = Some(v.to_string());
        }
    });
    match bad {
        Some(v) => Err(ImportError::new(
            Kind::Undeclared,
            format!(
                "the function `{}` reads `{v}`, which is not one of its inputs or a parameter; \
                 pass it as an argument",
                fun.name
            ),
        )),
        None => Ok(()),
    }
}

fn guard(out: &str) -> Result<()> {
    if out.len() > MAX_OUTPUT {
        return Err(too_long());
    }
    Ok(())
}

pub(crate) fn too_long() -> ImportError {
    ImportError::new(
        Kind::TooLarge,
        format!("the `.ode` text would be longer than {MAX_OUTPUT} bytes"),
    )
}

/// Checks that `e` reads only declared names. A fixed quantity may read only the ones before it
/// (`earlier`); everything else sees all of them.
fn check_reads(
    e: &Expr,
    owner: &str,
    known: &HashSet<&str>,
    earlier: &HashSet<&str>,
    all_fixed: &HashSet<&str>,
) -> Result<()> {
    let mut bad: Option<ImportError> = None;
    e.visit_vars(&mut |v| {
        if bad.is_some() || known.contains(v) || earlier.contains(v) {
            return;
        }
        bad = Some(if all_fixed.contains(v) {
            ImportError::new(
                Kind::Undeclared,
                format!(
                    "`{owner}` reads the fixed quantity `{v}` before it is defined; \
                     `.ode` evaluates fixed quantities in file order"
                ),
            )
        } else {
            ImportError::new(
                Kind::Undeclared,
                format!("`{owner}` reads `{v}`, which nothing declares"),
            )
        });
    });
    match bad {
        Some(err) => Err(err),
        None => Ok(()),
    }
}

/// A title as a one-line `.ode` comment: ASCII only, no line break, and short enough for XPPAUT,
/// which breaks on a comment line that is too long as well.
fn comment(title: &str) -> String {
    let s: String = title
        .chars()
        .map(|c| {
            if c.is_ascii() && !c.is_ascii_control() {
                c
            } else {
                ' '
            }
        })
        .collect();
    let mut s = s.trim().to_string();
    // ASCII, so any byte is a character boundary; `# ` takes two of the line.
    s.truncate(XPPAUT_LINE - 2);
    s.truncate(s.trim_end().len());
    s
}
