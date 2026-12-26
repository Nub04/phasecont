//! Lexer, parser, AST, diagnostics and `.ode` writer for XPP/XPPAUT model files.
//!
//! See `docs/SPEC.md`, section 2. So far the crate holds source spans and
//! the source map ([`span`]), diagnostics with their stable codes
//! ([`diag`]), the tokenizer ([`lexer`]), the syntax tree ([`ast`]), the
//! known `@` option names ([`options`]), the parser ([`parser`]), the
//! builtin table ([`builtins`]), the name checks ([`mod@check`]), the include
//! pass ([`mod@include`]), the array pass ([`mod@expand`]) and the writer
//! ([`writer`]). [`parse`] turns one file into a [`Model`],
//! [`resolve_includes`] replaces its `#include` lines with the files they
//! name, [`expand()`] copies its range lines and array blocks once per
//! index, and [`check()`] resolves names and reports model errors. [`load`]
//! runs all four, and [`load_expanded`] does the same without keeping the
//! parsed top file. [`write()`] turns a [`Model`] back into `.ode` text that
//! parses to the same model.

pub mod ast;
pub mod builtins;
pub mod check;
pub mod diag;
pub mod expand;
pub mod include;
pub mod lexer;
pub mod options;
pub mod parser;
pub mod refs;
pub mod span;
pub mod writer;

pub use ast::{
    Assign, BinaryOp, Comment, DUMMY_SPAN, Entry, Expr, Ident, Index, IndexOp, MarkovLine,
    MarkovRow, Model, OdeForm, RawAssign, Stmt, StmtKind, SuppressedName, UnaryOp, Unsupported,
    Value,
};
pub use check::{ModelInfo, ModelKind, StateKind, Symbol, SymbolKind, check};
pub use diag::{
    CODES, Code, Diagnostic, FixIt, MAX_DIAGNOSTICS, QuickFix, Severity, TOO_MANY_DIAGNOSTICS,
};
pub use expand::{MAX_ARRAY_COPIES, MAX_ARRAY_WORK, MAX_INDEX, expand};
pub use include::{
    FsLoader, MAX_FILE_BYTES, MAX_INCLUDE_DEPTH, MAX_INCLUDED_BYTES, MAX_INCLUDED_STATEMENTS,
    MAX_INCLUDES, MAX_LOADED_BYTES, MapLoader, SourceLoader, resolve_includes,
};
pub use lexer::{MAX_LINES, MAX_TOKENS, Token, TokenKind, lex};
pub use parser::parse;
#[doc(hidden)]
pub use parser::parse_expr_text;
pub use span::{FileId, SourceMap, Span};
pub use writer::{format_number, write, write_expanded};

/// What [`load`] gives for one model file.
#[derive(Debug, Clone, PartialEq)]
pub struct Loaded {
    /// The top file as parsed, with its `#include` lines and array
    /// templates kept, for the writer.
    pub template: Model,
    /// The model after includes are resolved and arrays are expanded; this
    /// is what [`check()`] saw.
    pub expanded: Model,
    /// What [`check()`] learned about `expanded`.
    pub info: ModelInfo,
    /// The diagnostics of every pass, sorted by file and then by start
    /// offset. The sort is stable, so diagnostics that start at the same
    /// place keep the order of the passes. There are at most
    /// [`MAX_DIAGNOSTICS`] of them, followed by one error
    /// ([`TOO_MANY_DIAGNOSTICS`]) that counts the rest when there were
    /// more. The error of a lexer cap ([`lexer::TOO_MANY_LINES`],
    /// [`lexer::TOO_MANY_TOKENS`]) is always kept, in place of the last
    /// diagnostic before it.
    pub diagnostics: Vec<Diagnostic>,
}

/// What [`load_expanded`] gives for one model file: [`Loaded`] without the
/// template.
#[derive(Debug, Clone, PartialEq)]
pub struct Expanded {
    /// The model after includes are resolved and arrays are expanded; this
    /// is what [`check()`] saw.
    pub expanded: Model,
    /// What [`check()`] learned about `expanded`.
    pub info: ModelInfo,
    /// The diagnostics of every pass, as in [`Loaded::diagnostics`].
    pub diagnostics: Vec<Diagnostic>,
}

/// Loads the file `file` of `map`: parses it, resolves its includes through
/// `loader` (adding each included file to `map`), expands its arrays and
/// checks the result. The file and its includes share one budget of
/// [`MAX_TOKENS`] tokens; each file takes the tokens before its `done`.
pub fn load(file: FileId, map: &mut SourceMap, loader: &mut dyn SourceLoader) -> Loaded {
    let (template, rest) = load_with(file, map, loader, true);
    Loaded {
        template: template.expect("the template is kept"),
        expanded: rest.expanded,
        info: rest.info,
        diagnostics: rest.diagnostics,
    }
}

/// [`load`] without the template, for callers that never read it. Each
/// statement of the top file is dropped once the include and array passes
/// have taken it, so the template and the expanded model are not both held
/// whole. The result equals what [`load`] gives, less the template.
pub fn load_expanded(file: FileId, map: &mut SourceMap, loader: &mut dyn SourceLoader) -> Expanded {
    load_with(file, map, loader, false).1
}

/// [`load`] that keeps the template only with `keep`.
fn load_with(
    file: FileId,
    map: &mut SourceMap,
    loader: &mut dyn SourceLoader,
    keep: bool,
) -> (Option<Model>, Expanded) {
    let (template, mut diagnostics, mut dropped, used) =
        parser::stmt::parse_bounded(map.text(file), file, true, MAX_DIAGNOSTICS, MAX_TOKENS);
    let tokens_left = if diagnostics.iter().any(|d| d.code == lexer::TOO_MANY_TOKENS) {
        None
    } else {
        Some(MAX_TOKENS - used)
    };
    // The include pass hands each statement straight to the expand pass, so
    // the resolved list is never held whole, and without `keep` neither is
    // the template.
    let mut included = (Vec::new(), 0);
    let mut kept = None;
    let capacity = template.statements.len();
    let (expanded, expand_diags, n) =
        expand::expand_fed(Vec::new(), capacity, |emit: &mut dyn FnMut(&Stmt)| {
            included = if keep {
                let resolved =
                    include::resolve_into(&template, file, map, loader, tokens_left, emit);
                kept = Some(template);
                resolved
            } else {
                include::resolve_into_owned(template, file, map, loader, tokens_left, emit)
            };
        });
    let (include_diags, n_included) = included;
    diagnostics.extend(include_diags);
    diagnostics.extend(expand_diags);
    dropped += n_included + n;
    let (info, check_diags, n) = check::check_counted(&expanded);
    diagnostics.extend(check_diags);
    dropped += n;
    diagnostics.sort_by_key(|d| (d.span.file.0, d.span.start()));
    diag::cut(&mut diagnostics, MAX_DIAGNOSTICS, &mut dropped);
    let diagnostics = diag::with_summary(diagnostics, dropped, file);
    (
        kept,
        Expanded {
            expanded,
            info,
            diagnostics,
        },
    )
}
