//! Translates a MATLAB function handle or a MATLAB function file into a [`crate::emit::OdeModel`].
//!
//! The handle is read as text and never called. The text is parsed into a tree and run on
//! symbolic values (see `eval`): arithmetic, indexing, vectors of known length, `if` and
//! `elseif`, `for` loops with known bounds (unrolled), calls to the user's own functions (inlined,
//! or written as `.ode` functions when they recurse) and anonymous functions. Everything else is
//! refused with its position, so a model never runs with a guessed meaning.

mod builtins;
mod eval;
mod lex;
mod parse;

use std::collections::HashSet;

use crate::emit::{OdeModel, State};
use crate::error::{ImportError, Kind, Result};
use crate::expr::Expr;

/// Largest input text the translator reads.
pub const MAX_INPUT: usize = 1 << 20;

/// How captured numbers become parameters.
#[derive(Debug, Default, Clone, PartialEq)]
pub enum CapturedAsParams {
    #[default]
    No,
    All,
    Names(Vec<String>),
}

/// What the request says about one captured variable besides its numbers.
#[derive(Debug, Default, Clone)]
pub struct CaptureMeta {
    pub name: String,
    /// A vector the workspace holds as a row. Without this entry a vector is a column.
    pub row: bool,
    /// The variable was `logical`; its value is 0 or 1.
    pub logical: bool,
}

/// The kind of a supplied function.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub enum SourceKind {
    /// The text of a function file; its first function has the name.
    #[default]
    File,
    /// The text of `func2str` of an anonymous handle, with the variables it captured.
    Anonymous,
    /// A handle to another named function (`target`).
    Alias,
}

/// The text of one of the user's own functions, read by the MATLAB side and never run.
#[derive(Debug, Default, Clone)]
pub struct FunctionSource {
    pub name: String,
    pub kind: SourceKind,
    /// The file name for error messages.
    pub file: String,
    pub text: String,
    pub captures: Vec<(String, Vec<f64>)>,
    pub capture_meta: Vec<CaptureMeta>,
    pub target: String,
}

/// What the caller supplies besides the text.
#[derive(Debug, Default)]
pub struct FunctionInput<'a> {
    /// The text of `func2str(h)`, or of a function file.
    pub text: &'a str,
    /// Variables the handle captured from its workspace, by name. A scalar has one value.
    pub captures: &'a [(String, Vec<f64>)],
    /// Names of the states. Without them state `i` is named after the state argument, as `x1`.
    pub state_names: Option<&'a [String]>,
    /// Parameters, in the order `p(1)`, `p(2)`, ... read them.
    pub params: &'a [(String, f64)],
    /// One initial value per state.
    pub init: &'a [f64],
    /// Written into a comment of the `.ode` text.
    pub title: Option<&'a str>,
    /// Orientation and class of the captured variables.
    pub capture_meta: &'a [CaptureMeta],
    /// The function of a file that is the entry; the first one when missing.
    pub entry: Option<&'a str>,
    /// The user's own functions the text calls.
    pub functions: &'a [FunctionSource],
    pub captured_as_params: CapturedAsParams,
}

pub fn translate(input: &FunctionInput<'_>) -> Result<(OdeModel, Vec<String>)> {
    if input.text.len() > MAX_INPUT {
        return Err(ImportError::new(
            Kind::TooLarge,
            format!("the function text is longer than {MAX_INPUT} bytes"),
        ));
    }
    check_names(input)?;
    let mut it = eval::Interp::new(input)?;
    let (rhs, state_arg) = it.run_entry()?;
    let n = rhs.len();
    let names: Vec<String> = match input.state_names {
        Some(s) => {
            if s.len() != n {
                return Err(ImportError::new(
                    Kind::Mismatch,
                    format!(
                        "{} state names were given, but the function has {n} equations",
                        s.len()
                    ),
                ));
            }
            s.to_vec()
        }
        None => {
            if it.max_state > n {
                return Err(ImportError::new(
                    Kind::Mismatch,
                    format!(
                        "`{state_arg}({})` is read, but the function has {n} equations",
                        it.max_state
                    ),
                ));
            }
            (1..=n).map(|i| format!("{state_arg}{i}")).collect()
        }
    };
    if input.init.is_empty() {
        return Err(ImportError::new(
            Kind::MissingValue,
            format!("initial values are required: give {n}, one per state"),
        ));
    }
    if input.init.len() != n {
        return Err(ImportError::new(
            Kind::Mismatch,
            format!(
                "{} initial values were given for {n} states",
                input.init.len()
            ),
        ));
    }
    let mut warnings = std::mem::take(&mut it.warnings);

    // Merge quantities that nothing reads are dropped (they would only mark the model as
    // non-smooth), and so are captured parameters that never reach the equations.
    let mut functions = std::mem::take(&mut it.functions);
    let all_fixed: Vec<(String, Expr)> = it
        .fixed
        .iter()
        .map(|q| (q.name.clone(), q.expr.clone()))
        .collect();
    drop_dead_loops(&mut functions, &it.loop_fns, &rhs, &all_fixed);
    let fixed = drop_dead_merges(&it.fixed, &rhs, &functions);
    drop_dead_loops(&mut functions, &it.loop_fns, &rhs, &fixed);
    name_kept_loops(&mut warnings, &it.loop_warnings, &functions);
    let mut used: HashSet<String> = HashSet::new();
    let mut collect = |e: &Expr| {
        e.visit_vars(&mut |v| {
            used.insert(v.to_string());
        })
    };
    rhs.iter().for_each(&mut collect);
    fixed.iter().for_each(|(_, e)| collect(e));
    functions.iter().for_each(|f| collect(&f.body));
    let mut params = input.params.to_vec();
    for (n, v) in &it.cparams {
        if used.contains(n) {
            params.push((n.clone(), *v));
        } else if it.structural.contains(n) {
            warnings.push(format!(
                "`{n}` is used only where its value must be known when the function is \
                 translated, so it stays the constant {}, not a parameter",
                pc_ode::format_number(*v)
            ));
        } else {
            warnings.push(format!(
                "`{n}` is read but does not reach the equations, so it is not a parameter"
            ));
        }
    }
    if let CapturedAsParams::Names(list) = &input.captured_as_params {
        for n in list {
            if !it
                .cparams
                .iter()
                .any(|(p, _)| p == n || p.starts_with(&format!("{n}_")))
            {
                warnings.push(format!(
                    "`{n}` is in `CapturedAsParams`, but the function never reads it"
                ));
            }
        }
    }
    if input.captured_as_params != CapturedAsParams::No {
        for (n, v) in input.captures {
            let wanted = match &input.captured_as_params {
                CapturedAsParams::Names(l) => l.contains(n),
                _ => true,
            };
            if wanted && v.iter().any(|x| !x.is_finite()) {
                warnings.push(format!(
                    "`{n}` is not a finite number, so it stays a constant (NaN and Inf have no `.ode` literal)"
                ));
            }
        }
    }
    let states = names
        .into_iter()
        .zip(rhs)
        .zip(input.init)
        .map(|((name, rhs), v)| State {
            name,
            rhs,
            init: Some(*v),
        })
        .collect();
    let model = OdeModel {
        title: input.title.unwrap_or("imported from MATLAB").to_string(),
        params,
        fixed,
        states,
        functions,
    };
    Ok((model, warnings))
}

/// A name in `CapturedAsParams` must be a captured variable.
fn check_names(input: &FunctionInput<'_>) -> Result<()> {
    let CapturedAsParams::Names(list) = &input.captured_as_params else {
        return Ok(());
    };
    for n in list {
        let direct = input.captures.iter().any(|(c, _)| c == n);
        let handle = input.functions.iter().any(|f| {
            f.kind == SourceKind::Anonymous
                && f.captures
                    .iter()
                    .any(|(c, _)| format!("{}_{c}", f.name) == *n)
        });
        if !direct && !handle {
            return Err(ImportError::new(
                Kind::Mismatch,
                format!("`{n}` in `CapturedAsParams` is not a variable the handle captured"),
            ));
        }
    }
    Ok(())
}

/// Drops the functions a loop was written as that nothing reads: a carried variable that is not
/// used after the loop, or a loop whose result a dropped quantity held.
fn drop_dead_loops(
    functions: &mut Vec<crate::emit::OdeFunction>,
    loop_fns: &HashSet<String>,
    rhs: &[Expr],
    fixed: &[(String, Expr)],
) {
    if loop_fns.is_empty() {
        return;
    }
    let mut called: HashSet<String> = HashSet::new();
    let mut work: Vec<String> = Vec::new();
    let add = |e: &Expr, called: &mut HashSet<String>, work: &mut Vec<String>| {
        e.visit_user_calls(&mut |n| {
            if called.insert(n.to_string()) {
                work.push(n.to_string());
            }
        })
    };
    rhs.iter().for_each(|e| add(e, &mut called, &mut work));
    fixed
        .iter()
        .for_each(|(_, e)| add(e, &mut called, &mut work));
    // Functions that are not loops are kept, so their calls count too.
    for fun in functions.iter().filter(|f| !loop_fns.contains(&f.name)) {
        add(&fun.body, &mut called, &mut work);
    }
    while let Some(n) = work.pop() {
        if let Some(fun) = functions.iter().find(|f| f.name == n) {
            add(&fun.body, &mut called, &mut work);
        }
    }
    functions.retain(|f| !loop_fns.contains(&f.name) || called.contains(&f.name));
}

/// A loop warning lists the functions that are in the text, and goes when none of them is.
fn name_kept_loops(
    warnings: &mut Vec<String>,
    loops: &[(String, String)],
    functions: &[crate::emit::OdeFunction],
) {
    for (warning, listed) in loops {
        let kept: Vec<&str> = listed
            .split(", ")
            .filter(|n| functions.iter().any(|f| f.name == *n))
            .collect();
        if kept.is_empty() {
            warnings.retain(|w| w != warning);
        } else if let Some(w) = warnings.iter_mut().find(|w| *w == warning) {
            *w = w.replacen(listed.as_str(), &kept.join(", "), 1);
        }
    }
}

fn drop_dead_merges(
    fixed: &[crate::emit::Fixed],
    rhs: &[Expr],
    functions: &[crate::emit::OdeFunction],
) -> Vec<(String, Expr)> {
    let mut read: HashSet<String> = HashSet::new();
    let add = |e: &Expr, read: &mut HashSet<String>| {
        e.visit_vars(&mut |v| {
            read.insert(v.to_string());
        })
    };
    rhs.iter().for_each(|e| add(e, &mut read));
    functions.iter().for_each(|f| add(&f.body, &mut read));
    fixed
        .iter()
        .filter(|q| !q.merge)
        .for_each(|q| add(&q.expr, &mut read));
    let mut keep = vec![true; fixed.len()];
    for (i, q) in fixed.iter().enumerate().rev() {
        if q.merge {
            if read.contains(&q.name) {
                add(&q.expr, &mut read);
            } else {
                keep[i] = false;
            }
        }
    }
    fixed
        .iter()
        .zip(keep)
        .filter(|(_, k)| *k)
        .map(|(q, _)| (q.name.clone(), q.expr.clone()))
        .collect()
}
