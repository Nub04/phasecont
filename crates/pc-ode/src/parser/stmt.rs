//! Statement parser.
//!
//! Splits the token stream into lines and turns each line into one
//! [`Stmt`], following the rules in `docs/language.md` (Lines, Statement
//! classification, Statement forms, Arrays, Includes). The first word of a
//! line decides what it is: a keyword when a blank or the end of the line
//! follows it and the next token is not `=`, otherwise a formula told apart
//! by its left side. Expressions are parsed by `parse_expr`.
//!
//! The parser never panics. A line it cannot read gives a diagnostic and is
//! skipped, so later lines are still parsed. Statements are not recursive:
//! the only statement that holds others is an array block, and blocks do not
//! nest, so the stack stays bounded.

use crate::ast::{
    Assign, Comment, Entry, Expr, Ident, Index, MarkovLine, MarkovRow, Model, OdeForm, RawAssign,
    Stmt, StmtKind, UnaryOp, Unsupported, Value,
};
use crate::builtins::{Status, builtin};
use crate::check::WRONG_ARITY;
use crate::diag::{Code, Diagnostic, FixIt, Severity, keep_first};
use std::borrow::Cow;

use crate::lexer::{
    MAX_TOKENS, Token, TokenKind, Unwanted, counts_toward_budget, is_cap_error, lex_bounded,
    name_key, number_value,
};
use crate::options::is_known_option;
use crate::parser::expr::{UNSUPPORTED_INDEX, UPPER_CASE_INDEX, clip};
use crate::parser::{ExprCursor, parse_expr, parse_index, parse_name};
use crate::span::{FileId, Span};

/// The file starts with a digit, the old XPPAUT format.
pub const OLD_STYLE_FILE: Code = Code(18);
/// A line that is not any statement form.
pub const UNRECOGNIZED_STATEMENT: Code = Code(19);
/// A statement whose form is known but whose parts are wrong (a missing
/// `=`, name or brace).
pub const MALFORMED_STATEMENT: Code = Code(20);
/// Tokens left over after a complete statement.
pub const TRAILING_TEXT: Code = Code(21);
/// A `#` comment that XPPAUT 8.5.2 does not drop: after an `#include` name,
/// or after the initial values of an array line.
pub const TRAILING_COMMENT: Code = Code(22);
/// A `#` comment after a statement that XPPAUT 8.5.2 and this reader drop
/// (`x'=1 # note`), with the text kept on the statement.
pub const DROPPED_COMMENT: Code = Code(85);
/// A list value or `x(0)` value that is not a number literal.
pub const BAD_VALUE: Code = Code(23);
/// An `@` option name that XPPAUT does not document.
pub const UNKNOWN_OPTION: Code = Code(24);
/// An `@` option with blanks around `=`, which XPPAUT 8.0 ignores.
pub const SPACED_OPTION: Code = Code(25);
/// A `markov` row with the wrong number of entries, or missing rows.
pub const MARKOV_ROWS: Code = Code(26);
/// A nested, unclosed or stray array block line.
pub const BAD_BLOCK: Code = Code(27);
/// Volterra equations.
pub const UNSUPPORTED_VOLTERRA: Code = Code(28);
/// Boundary value problems (`bndry`).
pub const UNSUPPORTED_BOUNDARY: Code = Code(29);
/// Algebraic constraints (`0=`, `solv`).
pub const UNSUPPORTED_DAE: Code = Code(30);
pub const UNSUPPORTED_SPECIAL: Code = Code(31);
pub const UNSUPPORTED_EXPORT: Code = Code(32);
pub const UNSUPPORTED_OPTIONS_FILE: Code = Code(34);
pub const UNSUPPORTED_HOM_BCS: Code = Code(35);
/// `table name file`.
pub const UNSUPPORTED_FILE_TABLE: Code = Code(36);
/// `sum(..)of(..)`.
pub const UNSUPPORTED_SUM_OF: Code = Code(37);
/// A line that starts with `"`.
pub const UNSUPPORTED_ACTIVE_COMMENT: Code = Code(38);
/// A line read as `done` that holds `=`: a formula whose blank made its
/// first word the keyword.
pub const DONE_WITH_EQUALS: Code = Code(81);
/// A line or an `@` option that XPPAUT 8.5.2 does not read and PhaseCont
/// does (measured 2026-12-23): a tab or form feed glued to a keyword and what
/// follows it, a space before `(0)=`, an indented `@` line, or an option with
/// `@` or a tab right before it.
pub const XPPAUT_DROPS: Code = Code(82);
/// An entry of an `@` line that is not `name=value`, dropped as XPPAUT 8.5.2
/// drops it (measured 2026-12-24).
pub const DROPPED_ENTRY: Code = Code(86);
/// A comment on an `@` line that holds `name=value` with the name of an
/// option: XPPAUT 8.5.2 cuts the whole line at blanks and commas, the comment
/// too, and sets the option (measured 2026-12-24). This reader does not.
pub const COMMENT_OPTION: Code = Code(88);

/// The code and message for an unsupported statement family.
fn unsupported_info(family: Unsupported) -> (Code, &'static str) {
    use Unsupported::*;
    match family {
        Volterra => (
            UNSUPPORTED_VOLTERRA,
            "Volterra integral equations are not supported; the line is kept as written",
        ),
        Boundary => (
            UNSUPPORTED_BOUNDARY,
            "boundary conditions are not supported; the line is kept as written",
        ),
        Dae => (
            UNSUPPORTED_DAE,
            "algebraic constraints are not supported; the line is kept as written",
        ),
        Special => (
            UNSUPPORTED_SPECIAL,
            "`special` is not supported; the line is kept as written",
        ),
        Export => (
            UNSUPPORTED_EXPORT,
            "`export` is not supported; the line is kept as written",
        ),
        OptionsFile => (
            UNSUPPORTED_OPTIONS_FILE,
            "`options` files are not supported; the line is kept as written",
        ),
        HomBcs => (
            UNSUPPORTED_HOM_BCS,
            "`hom_bcs` is not supported; the line is kept as written",
        ),
        FileTable => (
            UNSUPPORTED_FILE_TABLE,
            "tables read from a file are not supported; the line is kept as written",
        ),
        SumOf => (
            UNSUPPORTED_SUM_OF,
            "`sum(..)of(..)` is not supported; the line is kept as written",
        ),
        ActiveComment => (
            UNSUPPORTED_ACTIVE_COMMENT,
            "active comments are not supported; the line is kept as written",
        ),
    }
}

/// What the first word of a line declares, when it is a keyword.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Keyword {
    Markov,
    Par,
    Wiener,
    Only,
    Table,
    Aux,
    Init,
    Global,
    Done,
    Number,
    Set,
    Unsupported(Unsupported),
}

/// The keyword for a lower-case first word. The words in the first group
/// need the full spelling. `solv` takes its first two letters (`solve` and
/// `sozz` are `solv`). For the ten declarations (`number` among them) only
/// the first letter counts (`pzz` is `par`, `numx` is `number`).
fn keyword_of(key: &str) -> Option<Keyword> {
    use Unsupported as U;
    let full = match key {
        "set" => Some(Keyword::Set),
        "options" => Some(Keyword::Unsupported(U::OptionsFile)),
        "only" => Some(Keyword::Only),
        "special" => Some(Keyword::Unsupported(U::Special)),
        "export" => Some(Keyword::Unsupported(U::Export)),
        "volt" => Some(Keyword::Unsupported(U::Volterra)),
        "hom_bcs" => Some(Keyword::Unsupported(U::HomBcs)),
        _ => None,
    };
    if full.is_some() {
        return full;
    }
    if key.starts_with("so") {
        return Some(Keyword::Unsupported(U::Dae));
    }
    match key.as_bytes().first()? {
        b'm' => Some(Keyword::Markov),
        b'n' => Some(Keyword::Number),
        b'p' => Some(Keyword::Par),
        b'w' => Some(Keyword::Wiener),
        b't' => Some(Keyword::Table),
        b'a' => Some(Keyword::Aux),
        b'i' => Some(Keyword::Init),
        b'b' => Some(Keyword::Unsupported(U::Boundary)),
        b'g' => Some(Keyword::Global),
        b'd' => Some(Keyword::Done),
        _ => None,
    }
}

/// Parses one `.ode` file into a [`Model`]. The diagnostics hold the
/// lexer's and the parser's, sorted by where they start.
///
/// Lexer diagnostics inside text kept raw (an `@` or `set` value, an active
/// comment, an unsupported statement) or after `done` are dropped, since
/// that text is not read as tokens. The two backslash warnings
/// ([`BACKSLASH_TEXT`], [`BACKSLASH_COMMENT`]) and the errors of the lexer
/// caps (`TOO_MANY_LINES`, `TOO_MANY_TOKENS`) are the exception: they stay
/// inside raw text, because XPPAUT drops the text there too or because the
/// model is refused, and go only after `done` and in an old-style file,
/// where nothing is read. An old-style file gives one error and an empty
/// model.
///
/// A text that a lexer cap stopped, with no `done` before the stop, is
/// refused: its model is empty, and its diagnostics are the lexer's and the
/// parser's as for any other text.
///
/// The text is taken as a main file, so a comment on its first line keeps a
/// backslash as text (see [`crate::lexer::lex_file`]).
pub fn parse(src: &str, file: FileId) -> (Model, Vec<Diagnostic>) {
    parse_file(src, file, true)
}

/// [`parse`] for the text of a main file (`main` true) or of an included
/// file (`main` false).
pub(crate) fn parse_file(src: &str, file: FileId, main: bool) -> (Model, Vec<Diagnostic>) {
    let (model, diags, _, _) = parse_bounded(src, file, main, usize::MAX, MAX_TOKENS);
    (model, diags)
}

/// [`parse_file`] that holds a bounded number of diagnostics: the lexer and
/// the statement parser each keep the `cap` that come first by start offset
/// and count the others. It returns the diagnostics of both, sorted by start
/// offset (at most `2 * cap`), and the number of diagnostics that it counted
/// instead of returning. Cutting the returned list at `cap` gives what the
/// unbounded path gives, and the count plus the cut is its total less `cap`.
/// With a `cap` of `usize::MAX` nothing is dropped. A cap error of the lexer
/// is kept in place of the last diagnostic (see [`crate::diag::cut`]).
///
/// The lexer reads at most `budget` tokens (see [`MAX_TOKENS`]). The last
/// number returned is how many of them come before the text that `done`
/// ends, which is what this file takes from the budget of its load.
///
/// A main file that the lexer stopped at a cap, with no `done` before the
/// stop, is refused, so no statement of it is built: the model returned is
/// empty and the diagnostics are those of a full parse. An included file
/// keeps its statements, since the main file has already been expanded in
/// part when the include pass reads it.
pub(crate) fn parse_bounded(
    src: &str,
    file: FileId,
    main: bool,
    cap: usize,
    budget: usize,
) -> (Model, Vec<Diagnostic>, usize, usize) {
    parse_bounded_with(src, file, main, cap, budget, Build::UnlessRefused)
}

/// Whether [`parse_bounded_with`] builds the statements of a refused main
/// file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Build {
    /// Build every statement, as for a file that loads.
    #[cfg_attr(not(test), allow(dead_code))]
    Always,
    /// Build nothing when the file is a main file that the lexer stopped at
    /// a cap with no `done` before the stop.
    UnlessRefused,
}

/// [`parse_bounded`] with the choice of [`Build`].
pub(crate) fn parse_bounded_with(
    src: &str,
    file: FileId,
    main: bool,
    cap: usize,
    budget: usize,
    build: Build,
) -> (Model, Vec<Diagnostic>, usize, usize) {
    let (tokens, lex_diags, lex_dropped) = lex_bounded(file, src, main, cap, budget, None, true);
    let stopped = main && lex_diags.iter().any(is_cap_error);
    let parser = |keep: bool| StmtParser {
        file,
        text: src,
        tokens: &tokens,
        pos: 0,
        diags: Vec::new(),
        cap,
        dropped: 0,
        raw: Vec::new(),
        dead: Vec::new(),
        keep,
        done: false,
        in_block: false,
        unmatched: Vec::new(),
    };
    let mut p = parser(!(stopped && build == Build::UnlessRefused));
    let mut model = p.run();
    if !p.keep && p.done {
        // `done` comes before the stop, so the cap error is dropped and the
        // file is read: parse it again, keeping the statements. The second
        // pass gives the same diagnostics and ranges as the first.
        p = parser(true);
        model = p.run();
    }
    let raw = merge_ranges(std::mem::take(&mut p.raw));
    let dead = merge_ranges(std::mem::take(&mut p.dead));
    let unwanted = Unwanted {
        raw: &raw,
        dead: &dead,
    };
    // The ranges are known only now. If the lexer dropped anything, its held
    // list may hold diagnostics that the ranges remove while a dropped one
    // stays, so lex again with the ranges applied before the cap. The tokens
    // are the same both times.
    let (lex_diags, mut dropped) = if lex_dropped > 0 {
        let (_, diags, dropped) = lex_bounded(file, src, main, cap, budget, Some(&unwanted), true);
        (diags, dropped)
    } else {
        (lex_diags, 0)
    };
    let mut diags: Vec<Diagnostic> = lex_diags
        .into_iter()
        .filter(|d| !unwanted.contains(d))
        .collect();
    let mut p_diags = std::mem::take(&mut p.diags);
    if cap != usize::MAX {
        keep_first(&mut p_diags, cap, &mut p.dropped);
    }
    dropped += p.dropped;
    diags.extend(p_diags);
    diags.sort_by_key(|d| d.span.start());
    // The text after `done` (or the whole of an old-style file) is a dead
    // range that runs past the end of the text.
    let tail = dead
        .last()
        .filter(|&&(_, end)| end > src.len())
        .map_or(src.len() + 1, |&(start, _)| start);
    let used = tokens
        .iter()
        .take_while(|t| t.span.start() < tail)
        .filter(|t| counts_toward_budget(&t.kind))
        .count();
    (model, diags, dropped, used)
}

/// Sorts half-open byte ranges and merges the ones that overlap or touch.
fn merge_ranges(mut ranges: Vec<(usize, usize)>) -> Vec<(usize, usize)> {
    ranges.sort_unstable();
    let mut merged: Vec<(usize, usize)> = Vec::with_capacity(ranges.len());
    for (s, e) in ranges {
        match merged.last_mut() {
            Some(last) if s <= last.1 => last.1 = last.1.max(e),
            _ => merged.push((s, e)),
        }
    }
    merged
}

/// True when `offset` is inside one of the sorted, disjoint `ranges`.
/// The byte ranges of the words in the text of an `only` line: pieces
/// separated by commas and blanks (space, tab, line break). A backslash ends
/// the words of its line and the next line goes on, as the lexer reads it
/// (XPPAUT drops the text after a backslash, with the line end, and joins the
/// next line). Every separator is ASCII, so a range never cuts a character.
fn only_words(text: &str) -> Vec<(usize, usize)> {
    let bytes = text.as_bytes();
    let mut words = Vec::new();
    let mut start = None;
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b'\\' || matches!(b, b',' | b' ' | b'\t' | b'\r' | b'\n') {
            if let Some(from) = start.take() {
                words.push((from, i));
            }
            if b == b'\\' {
                while i < bytes.len() && bytes[i] != b'\n' {
                    i += 1;
                }
            }
        } else if start.is_none() {
            start = Some(i);
        }
        i += 1;
    }
    if let Some(from) = start {
        words.push((from, bytes.len()));
    }
    words
}

/// An array block that has been opened and not yet closed.
struct OpenBlock {
    /// The bounds and the span of `[i1..i2]`, or `None` for a block whose
    /// opener line was malformed and reported.
    range: Option<(i64, i64, Span)>,
    /// The `%` of the opener line.
    open: Span,
    /// The whole opener line, comments excluded.
    head: Span,
    body: Vec<Stmt>,
    /// Nested openers that were reported and ignored, so that their
    /// closers are ignored too.
    ignored: usize,
}

struct StmtParser<'a> {
    file: FileId,
    text: &'a str,
    tokens: &'a [Token],
    /// Index of the current token.
    pos: usize,
    diags: Vec<Diagnostic>,
    /// The most diagnostics to keep in `diags` between two statements.
    cap: usize,
    /// Diagnostics dropped from `diags` so far.
    dropped: usize,
    /// Byte ranges kept as raw text, where lexer diagnostics are dropped,
    /// except the backslash warnings.
    raw: Vec<(usize, usize)>,
    /// Byte ranges that are not read at all (after `done`, an old-style
    /// file), where every lexer diagnostic is dropped.
    dead: Vec<(usize, usize)>,
    /// False when the file is refused and no statement is kept: each one is
    /// dropped once it is parsed, so its diagnostics are still given.
    keep: bool,
    /// True while the statement being read stands inside a `%[..]` block.
    in_block: bool,
    /// True once a `done` statement has been read.
    done: bool,
    /// The `[` tokens that the expression parser has found to have no `]` on
    /// their line, kept between its calls (see `ExprCursor::unmatched`).
    unmatched: Vec<usize>,
}

static EOF: TokenKind = TokenKind::Eof;

fn is_line_end(kind: &TokenKind) -> bool {
    matches!(kind, TokenKind::Newline | TokenKind::Eof)
}

/// The text after `#include` when a comment line is an include line.
fn include_rest(text: &str) -> Option<&str> {
    text.strip_prefix("#include")
        .filter(|rest| rest.is_empty() || rest.starts_with([' ', '\t']))
}

/// A token that ends the useful part of a line.
fn ends_line(kind: &TokenKind) -> bool {
    is_line_end(kind) || *kind == TokenKind::Comment
}

/// Helpers for moving over tokens and reporting.
impl<'a> StmtParser<'a> {
    fn tok(&self, k: usize) -> Option<&Token> {
        self.tokens.get(self.pos + k)
    }

    fn kind(&self, k: usize) -> &TokenKind {
        self.tok(k).map_or(&EOF, |t| &t.kind)
    }

    fn span_at(&self, k: usize) -> Span {
        match self.tok(k) {
            Some(t) => t.span,
            None => {
                let end = self.text.len();
                Span::new(self.file, end, end)
            }
        }
    }

    fn blank_at(&self, k: usize) -> bool {
        self.tok(k).is_some_and(|t| t.preceded_by_blank)
    }

    /// True when the blank before token `k` ends a raw value. A form feed or
    /// a vertical tab alone does not: the value keeps the meaning it had when
    /// those bytes were not blanks.
    fn ends_value(&self, k: usize) -> bool {
        self.blank_at(k)
            && self.text[self.prev_end(0)..self.span_at(k).start()]
                .bytes()
                .any(|b| !matches!(b, 0x0b | 0x0c))
    }

    fn advance(&mut self) {
        if self.pos < self.tokens.len() {
            self.pos += 1;
        }
    }

    fn span(&self, start: usize, end: usize) -> Span {
        Span::new(self.file, start, end)
    }

    /// The end of the last consumed token, or `floor` when nothing past
    /// `floor` has been consumed.
    fn prev_end(&self, floor: usize) -> usize {
        self.pos
            .checked_sub(1)
            .and_then(|i| self.tokens.get(i))
            .map_or(floor, |t| t.span.end().max(floor))
    }

    fn src(&self, span: Span) -> &'a str {
        self.text.get(span.start()..span.end()).unwrap_or("")
    }

    /// The key of the name at token `k`, or `None` when it is not a name.
    fn key_at(&self, k: usize) -> Option<Cow<'a, str>> {
        matches!(self.kind(k), TokenKind::Name).then(|| name_key(self.src(self.span_at(k))))
    }

    /// True when token `k` is the name `word`, which is in lower case.
    fn name_is(&self, k: usize, word: &str) -> bool {
        debug_assert!(!word.bytes().any(|b| b.is_ascii_uppercase()));
        matches!(self.kind(k), TokenKind::Name)
            && self.src(self.span_at(k)).eq_ignore_ascii_case(word)
    }

    fn quote(&self, span: Span) -> String {
        clip(self.src(span))
    }

    fn describe(&self, k: usize) -> String {
        match self.kind(k) {
            TokenKind::Newline | TokenKind::Eof => "the end of the line".to_string(),
            TokenKind::Comment => "a comment".to_string(),
            _ => format!("`{}`", self.quote(self.span_at(k))),
        }
    }

    fn report(&mut self, code: Code, span: Span, message: String, fix_it: Option<FixIt>) {
        self.diags.push(Diagnostic {
            code,
            severity: code.severity(),
            span,
            message,
            fix_it,
            fixes: Vec::new(),
            notes: Vec::new(),
        });
    }

    /// Index of the `Newline` or `Eof` token that ends the line holding
    /// token `from`.
    fn line_end(&self, from: usize) -> usize {
        let mut i = from;
        while i < self.tokens.len() && !is_line_end(&self.tokens[i].kind) {
            i += 1;
        }
        i.min(self.tokens.len().saturating_sub(1))
    }

    /// The span from the current token to the last token before the line
    /// end, comments included.
    fn rest_of_line(&self) -> Span {
        let start = self.span_at(0).start();
        let end_idx = self.line_end(self.pos);
        let end = if end_idx > self.pos {
            self.tokens[end_idx - 1].span.end()
        } else {
            start
        };
        self.span(start, end)
    }

    /// Moves to the line end token.
    fn skip_line(&mut self) {
        self.pos = self.line_end(self.pos);
    }

    /// Moves past unknown tokens, which the lexer has reported.
    fn skip_unknown(&mut self) {
        while *self.kind(0) == TokenKind::Unknown {
            self.advance();
        }
    }

    /// Moves to the next comment or line end on this line.
    fn skip_to_comment(&mut self) {
        while !ends_line(self.kind(0)) {
            self.advance();
        }
    }

    /// Runs the expression parser at the current token.
    fn expr(&mut self) -> crate::ast::Expr {
        let mut c = ExprCursor {
            tokens: self.tokens,
            pos: self.pos,
            text: self.text,
            diags: &mut self.diags,
            unmatched: &mut self.unmatched,
        };
        let e = parse_expr(&mut c);
        self.pos = c.pos;
        e
    }

    /// A name with an optional index form at the current token.
    fn name(&mut self) -> Option<Ident> {
        let mut c = ExprCursor {
            tokens: self.tokens,
            pos: self.pos,
            text: self.text,
            diags: &mut self.diags,
            unmatched: &mut self.unmatched,
        };
        let parsed = parse_name(&mut c);
        self.pos = c.pos;
        parsed.map(|(ident, _)| ident)
    }

    /// An index form at the current `[`.
    fn index(&mut self) -> Option<Index> {
        let mut c = ExprCursor {
            tokens: self.tokens,
            pos: self.pos,
            text: self.text,
            diags: &mut self.diags,
            unmatched: &mut self.unmatched,
        };
        let parsed = parse_index(&mut c);
        self.pos = c.pos;
        parsed
    }

    /// A plain name at the current token, without an index.
    fn plain_name(&mut self) -> Option<Ident> {
        let key = self.key_at(0)?;
        let span = self.span_at(0);
        let ident = Ident::new(self.src(span), &key, None, span);
        self.advance();
        Some(ident)
    }

    /// A formal name of a function: a name, or `u[j]` or `u[2]` with no blank before the
    /// `[`, which XPPAUT 8.5.2 numbers like every other name. It refuses a range there.
    fn formal_name(&mut self) -> Option<Ident> {
        if self.key_at(0).is_none() || *self.kind(1) != TokenKind::LBracket || self.blank_at(1) {
            return self.plain_name();
        }
        let mut name = self.name()?;
        if let Some(range @ Index::Range { .. }) = name.index.as_deref() {
            let span = range.span();
            let message = "a parameter name cannot have a range; write one name, as in \
                           `f(u,v)`, or `u[j]` in an array block"
                .to_string();
            self.report(MALFORMED_STATEMENT, span, message, None);
            name.index = None;
        }
        Some(name)
    }

    /// The span of token `k`, or a zero-width span at its start when it is
    /// a line end or a comment, so that LF, CRLF, the file end and a
    /// trailing comment give the same kind of span for a missing item.
    fn point_at(&self, k: usize) -> Span {
        let span = self.span_at(k);
        if is_line_end(self.kind(k)) || *self.kind(k) == TokenKind::Comment {
            self.span(span.start(), span.start())
        } else {
            span
        }
    }

    /// Reports a malformed statement at token `k` and skips to the next
    /// comment or line end. An unknown token is skipped without a report,
    /// since the lexer has reported it.
    fn malformed(&mut self, k: usize, what: &str) {
        if *self.kind(k) == TokenKind::Unknown {
            self.skip_to_comment();
            return;
        }
        let span = self.point_at(k);
        let message = format!("{what}, found {}", self.describe(k));
        self.report(MALFORMED_STATEMENT, span, message, None);
        self.skip_to_comment();
    }

    /// Consumes `=` or reports a malformed statement.
    fn expect_eq(&mut self, after: &str) -> bool {
        if *self.kind(0) == TokenKind::Eq {
            self.advance();
            true
        } else {
            self.malformed(0, &format!("expected `=` after `{after}`"));
            false
        }
    }

    /// Finishes a statement that began at byte `start`: reports leftover
    /// tokens, takes a trailing comment (an error unless `comment_ok`) and
    /// stops at the line end.
    fn end_statement(&mut self, start: usize, kind: StmtKind, comment_ok: bool) -> Stmt {
        self.skip_unknown();
        if !ends_line(self.kind(0)) {
            let first = self.span_at(0);
            let first_text = self.describe(0);
            self.skip_to_comment();
            let span = self.span(first.start(), self.prev_end(first.end()));
            let message = format!(
                "unexpected {first_text} after the statement; `{}` is not part of it",
                self.quote(span)
            );
            self.report(TRAILING_TEXT, span, message, None);
        }
        let mut comment = None;
        if *self.kind(0) == TokenKind::Comment {
            let span = self.span_at(0);
            if !comment_ok {
                self.trailing_comment(start, span, &kind);
            }
            comment = Some(Comment {
                text: self.src(span).to_string(),
                span,
            });
            self.advance();
        }
        let end = self.prev_end(start);
        self.skip_line();
        Stmt {
            kind,
            comment,
            span: self.span(start, end),
            array_index: None,
            array_template: None,
        }
    }

    /// The diagnostic of a comment at `span`, after the statement `kind`
    /// that began at byte `start`. XPPAUT 8.5.2 drops such a comment and so
    /// does this reader, except after the initial values of an array line,
    /// which 8.5.2 then reads as 0 (measured 2026-12-24).
    fn trailing_comment(&mut self, start: usize, span: Span, kind: &StmtKind) {
        let range = match kind {
            StmtKind::InitValue { name, .. } => {
                matches!(name.index.as_deref(), Some(Index::Range { .. }))
            }
            _ => false,
        };
        if !range {
            self.dropped_comment(self.prev_end(start), span);
            return;
        }
        let message = "XPPAUT 8.5.2 reads each initial value of this array line as 0 when a \
                       comment follows it; put the comment on a line of its own"
            .to_string();
        let fix = FixIt {
            span: self.span(self.prev_end(start), span.end()),
            replacement: String::new(),
        };
        self.report(TRAILING_COMMENT, span, message, Some(fix));
    }

    /// [`DROPPED_COMMENT`] for the comment at `span`. The fix-it deletes it
    /// and the text from byte `from` before it.
    fn dropped_comment(&mut self, from: usize, span: Span) {
        let message = format!(
            "XPPAUT 8.5.2 drops the comment `{}` and so does PhaseCont; to run the file in \
             older XPPAUT, put it on a line of its own",
            self.quote(span)
        );
        let fix = FixIt {
            span: self.span(from, span.end()),
            replacement: String::new(),
        };
        self.report(DROPPED_COMMENT, span, message, Some(fix));
    }

    /// Keeps the rest of the line, from the current token, as an
    /// unsupported statement and gives the family's warning.
    fn unsupported(&mut self, family: Unsupported) -> Stmt {
        let span = self.rest_of_line();
        let (code, message) = unsupported_info(family);
        self.report(code, span, message.to_string(), None);
        self.raw.push((span.start(), span.end()));
        self.skip_line();
        Stmt {
            kind: StmtKind::Unsupported {
                family,
                text: self.src(span).to_string(),
            },
            comment: None,
            span,
            array_index: None,
            array_template: None,
        }
    }
}

/// The file, lines and array blocks.
impl StmtParser<'_> {
    fn run(&mut self) -> Model {
        if self.old_style() {
            return Model::default();
        }
        let mut top: Vec<Stmt> = Vec::new();
        let mut block: Option<OpenBlock> = None;
        loop {
            // No statement is open here, so no index into `diags` is live.
            if self.diags.len() >= self.cap.saturating_mul(2) {
                keep_first(&mut self.diags, self.cap, &mut self.dropped);
            }
            while *self.kind(0) == TokenKind::Newline {
                self.advance();
            }
            if *self.kind(0) == TokenKind::Eof {
                break;
            }
            if *self.kind(0) == TokenKind::Percent {
                self.block_line(&mut block, &mut top);
                continue;
            }
            self.in_block = block.is_some();
            let Some(stmt) = self.statement() else {
                continue;
            };
            let done = stmt.kind == StmtKind::Done;
            if done {
                // `done` ends the file, and any open block with it.
                self.done = true;
                self.close_unclosed(&mut block, &mut top);
                self.keep_stmt(&mut top, stmt);
                break;
            }
            let target = match block.as_mut() {
                Some(b) => &mut b.body,
                None => &mut top,
            };
            if self.keep {
                target.push(stmt);
            }
        }
        self.close_unclosed(&mut block, &mut top);
        Model {
            statements: top,
            suppressed: Vec::new(),
        }
    }

    /// Reports an old-style file (first line starts with a digit) and keeps
    /// every other diagnostic out.
    fn old_style(&mut self) -> bool {
        let bom = if self.text.starts_with('\u{feff}') {
            '\u{feff}'.len_utf8()
        } else {
            0
        };
        let rest = &self.text[bom..];
        let line = rest.split(['\n', '\r']).next().unwrap_or("");
        let lead = line.len() - line.trim_start_matches([' ', '\t']).len();
        if !line[lead..].starts_with(|c: char| c.is_ascii_digit()) {
            return false;
        }
        let span = self.span(bom + lead, bom + line.len());
        let message = "this file starts with a number, so it is in the old XPPAUT format, \
                       which is not read; convert it to the current format"
            .to_string();
        self.report(OLD_STYLE_FILE, span, message, None);
        self.raw.push((0, self.text.len() + 1));
        self.dead.push((0, self.text.len() + 1));
        true
    }

    /// The statement for a block that ends at byte `end`.
    fn block_stmt(&self, b: OpenBlock, end: usize) -> Stmt {
        let kind = match b.range {
            Some((start, end, range_span)) => StmtKind::Block {
                start,
                end,
                range_span,
                body: b.body,
            },
            None => StmtKind::BadBlock { body: b.body },
        };
        Stmt {
            span: self.span(b.open.start(), end),
            array_index: None,
            array_template: None,
            kind,
            comment: None,
        }
    }

    /// Reports a block that is still open and adds it to `top`.
    fn close_unclosed(&mut self, block: &mut Option<OpenBlock>, top: &mut Vec<Stmt>) {
        let Some(b) = block.take() else {
            return;
        };
        let message =
            "this array block is not closed; end it with `%` on a line of its own".to_string();
        // A malformed `%[` line was reported when it was read; it is not
        // reported a second time for being unclosed.
        if let Some(range) = b.range {
            self.report(BAD_BLOCK, range.2, message, None);
        }
        let end = b.body.last().map_or(b.head.end(), |s| s.span.end());
        let stmt = self.block_stmt(b, end);
        self.keep_stmt(top, stmt);
    }

    /// Adds `stmt` to `list`, unless the file is refused and builds nothing.
    fn keep_stmt(&self, list: &mut Vec<Stmt>, stmt: Stmt) {
        if self.keep {
            list.push(stmt);
        }
    }

    /// A line that starts with `%`: `%[i1..i2]` opens a block, `%` alone
    /// closes it. A malformed `%[` line is reported and still opens a block,
    /// kept as [`StmtKind::BadBlock`], so that its `%` closes it quietly.
    fn block_line(&mut self, block: &mut Option<OpenBlock>, top: &mut Vec<Stmt>) {
        let percent = self.span_at(0);
        self.advance();
        if *self.kind(0) != TokenKind::LBracket {
            if *self.kind(0) == TokenKind::Unknown {
                // The lexer has reported the character.
                self.skip_line();
                return;
            }
            if !ends_line(self.kind(0)) {
                self.malformed_block(percent);
                // `%` starts a comment in MATLAB.
                if let Some(d) = self.diags.last_mut() {
                    d.message.push_str("; start a comment with `#`");
                }
                return;
            }
            self.block_tail(percent.start());
            match block {
                Some(b) if b.ignored > 0 => b.ignored -= 1,
                Some(_) => {
                    if let Some(b) = block.take() {
                        let stmt = self.block_stmt(b, percent.end());
                        self.keep_stmt(top, stmt);
                    }
                }
                None => {
                    let message = "this `%` closes no array block".to_string();
                    self.report(BAD_BLOCK, percent, message, None);
                }
            }
            return;
        }
        let range = self.block_range().filter(|_| ends_line(self.kind(0)));
        let head = if range.is_some() {
            let head = self.span(percent.start(), self.prev_end(percent.end()));
            self.block_tail(percent.start());
            head
        } else {
            self.malformed_block(percent)
        };
        match block {
            Some(b) => {
                if let Some((_, _, range_span)) = range {
                    let message =
                        "array blocks cannot be nested; close the open block first".to_string();
                    self.report(BAD_BLOCK, percent.to(range_span), message, None);
                }
                b.ignored += 1;
            }
            None => {
                *block = Some(OpenBlock {
                    range,
                    open: percent,
                    head,
                    body: Vec::new(),
                    ignored: 0,
                });
            }
        }
    }

    /// `[i1..i2]` with optionally negative integers, at the current `[`.
    fn block_range(&mut self) -> Option<(i64, i64, Span)> {
        let open = self.span_at(0);
        self.advance();
        let start = self.block_bound()?;
        if *self.kind(0) != TokenKind::DotDot {
            return None;
        }
        self.advance();
        let end = self.block_bound()?;
        if *self.kind(0) != TokenKind::RBracket {
            return None;
        }
        let close = self.span_at(0);
        self.advance();
        Some((start, end, open.to(close)))
    }

    fn block_bound(&mut self) -> Option<i64> {
        let negative = *self.kind(0) == TokenKind::Minus;
        if negative {
            self.advance();
        }
        let TokenKind::Num = self.kind(0) else {
            return None;
        };
        let text = self.src(self.span_at(0));
        if !text.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let value: i64 = text.parse().ok()?;
        self.advance();
        Some(if negative { -value } else { value })
    }

    /// Reports a malformed block line from `percent` to the line end and
    /// returns the span it reported.
    fn malformed_block(&mut self, percent: Span) -> Span {
        let span = self.span(
            percent.start(),
            self.rest_of_line().end().max(percent.end()),
        );
        let message = format!(
            "expected `%[i1..i2]` or `%` alone on a line, found `{}`",
            self.quote(span)
        );
        self.report(BAD_BLOCK, span, message, None);
        self.skip_line();
        span
    }

    /// The end of a block line: a trailing comment is dropped, as XPPAUT
    /// 8.5.2 drops it.
    fn block_tail(&mut self, start: usize) {
        if *self.kind(0) == TokenKind::Comment {
            let span = self.span_at(0);
            self.dropped_comment(self.prev_end(start), span);
        }
        self.skip_line();
    }
}

/// Statement dispatch and keyword statements.
impl StmtParser<'_> {
    /// One statement from the current line, or `None` after reporting a
    /// line that cannot be read. Leaves the position at the line end of the
    /// last line used.
    fn statement(&mut self) -> Option<Stmt> {
        match self.kind(0) {
            TokenKind::Comment => return self.comment_line(),
            TokenKind::At => return Some(self.options_line()),
            TokenKind::Unknown if self.text[self.span_at(0).start()..].starts_with('"') => {
                return Some(self.unsupported(Unsupported::ActiveComment));
            }
            TokenKind::Name if self.keyword_position() => {
                if let Some(keyword) = self.key_at(0).and_then(|key| keyword_of(&key)) {
                    self.tab_after_keyword(keyword);
                    let blank = self.stray_blank(keyword);
                    let reported = self.diags.len();
                    let stmt = self.keyword_statement(keyword);
                    if let (Some(word), Some(d)) = (blank, self.diags.get_mut(reported))
                        && d.code != DONE_WITH_EQUALS
                    {
                        d.message.push_str(&format!(
                            "; if this line is a formula, delete the blank after `{word}`"
                        ));
                    }
                    return stmt;
                }
            }
            _ => {}
        }
        self.formula()
    }

    /// True when the first word is in keyword position: a blank or the end
    /// of the line follows it, and the next token is not `=`.
    fn keyword_position(&self) -> bool {
        let next = self.kind(1);
        (self.blank_at(1) || is_line_end(next)) && !matches!(next, TokenKind::Eq)
    }

    /// [`XPPAUT_DROPS`] for a tab, form feed or vertical tab right after the
    /// keyword at the current token. XPPAUT 8.5.2 ends the word at a space
    /// only, so what stands up to the next space is lost there.
    fn tab_after_keyword(&mut self, keyword: Keyword) {
        match keyword {
            Keyword::Init
            | Keyword::Aux
            | Keyword::Par
            | Keyword::Number
            | Keyword::Wiener
            | Keyword::Markov
            | Keyword::Global => {}
            // `only` is left silent: a tab after it changes only the columns
            // XPPAUT writes. The others were not measured.
            Keyword::Only
            | Keyword::Table
            | Keyword::Done
            | Keyword::Set
            | Keyword::Unsupported(_) => return,
        }
        let word = self.span_at(0);
        let rest = &self.text[word.end()..];
        let after = rest.trim_start_matches(['\t', '\x0b', '\x0c']);
        let glued = rest.len() - after.len();
        // With a space or nothing behind them, XPPAUT loses nothing.
        if glued == 0 || after.is_empty() || after.starts_with([' ', '\r', '\n']) {
            return;
        }
        let what = match rest.as_bytes()[0] {
            b'\t' => "a tab",
            0x0b => "a vertical tab",
            _ => "a form feed",
        };
        let name = self.quote(word);
        let message = format!(
            "XPPAUT 8.5.2 does not read this line as written, because {what} follows \
             `{name}`; PhaseCont reads it. Write a blank after `{name}`"
        );
        let gap = self.span(word.end(), word.end() + glued);
        let fix = FixIt {
            span: gap,
            replacement: " ".to_string(),
        };
        self.report(XPPAUT_DROPS, gap, message, Some(fix));
    }

    /// The first word of the line, when a `(` or `'` follows the blank after
    /// it, so that the line was likely meant as a formula such as `b(0)=5`.
    fn stray_blank(&self, keyword: Keyword) -> Option<String> {
        if !matches!(self.kind(1), TokenKind::LParen | TokenKind::Quote) || !self.blank_at(1) {
            return None;
        }
        let key = self.key_at(0)?;
        // A boundary condition may start with a parenthesis, but holds no
        // `=`, and a `global` sign may be written in parentheses.
        let usual = match keyword {
            Keyword::Unsupported(Unsupported::Boundary) => !self.rest_holds_equals(),
            Keyword::Global => key == "global",
            _ => false,
        };
        (!usual).then(|| self.quote(self.span_at(0)))
    }

    /// True when a token after the first word of the line holds `=`. A
    /// comment does not count.
    fn rest_holds_equals(&self) -> bool {
        let mut k = 1;
        while !ends_line(self.kind(k)) {
            if matches!(
                self.kind(k),
                TokenKind::Eq | TokenKind::EqEq | TokenKind::Le | TokenKind::Ge
            ) {
                return true;
            }
            k += 1;
        }
        false
    }

    /// [`DONE_WITH_EQUALS`] for a `done` line that holds `=`, which `end` is
    /// the last byte of: a formula such as `dv /dt = -v` reads as `done`, and
    /// with it goes the rest of the file.
    fn done_with_equals(&mut self) {
        if !self.rest_holds_equals() {
            return;
        }
        let word = self.quote(self.span_at(0));
        let mut k = 1;
        while !ends_line(self.kind(k)) {
            k += 1;
        }
        let line = self.span(self.span_at(0).start(), self.span_at(k - 1).end());
        let message = format!(
            "`{}` is read as `done`, because its first word starts with `d` and a blank \
             follows it, so nothing after this line is read; to write a formula, delete \
             the blank after `{word}`",
            self.quote(line)
        );
        self.report(DONE_WITH_EQUALS, line, message, None);
    }

    fn keyword_statement(&mut self, keyword: Keyword) -> Option<Stmt> {
        let start = self.span_at(0).start();
        match keyword {
            Keyword::Unsupported(family) => Some(self.unsupported(family)),
            Keyword::Done => {
                self.done_with_equals();
                let word = self.span_at(0);
                let mut span = word;
                let mut comment = None;
                if *self.kind(1) == TokenKind::Comment {
                    // R12 m: a comment after `done` is reported like any
                    // other trailing comment; the rest of the file is not.
                    let at = self.span_at(1);
                    self.dropped_comment(word.end(), at);
                    comment = Some(Comment {
                        text: self.src(at).to_string(),
                        span: at,
                    });
                    span = word.to(at);
                }
                self.raw.push((span.end(), self.text.len() + 1));
                self.dead.push((span.end(), self.text.len() + 1));
                self.pos = self.tokens.len().saturating_sub(1);
                Some(Stmt {
                    kind: StmtKind::Done,
                    comment,
                    span,
                    array_index: None,
                    array_template: None,
                })
            }
            Keyword::Par | Keyword::Number | Keyword::Init => {
                let word = self.quote(self.span_at(0));
                self.advance();
                let entries = self.entry_list(&word, keyword == Keyword::Par);
                let (kind, comment_ok) = match keyword {
                    Keyword::Par => (StmtKind::Par { entries }, true),
                    Keyword::Number => (StmtKind::Number { entries }, true),
                    _ => (StmtKind::Init { entries }, false),
                };
                Some(self.end_statement(start, kind, comment_ok))
            }
            Keyword::Aux => {
                if let Some(family) = self.formula_family() {
                    return Some(self.unsupported(family));
                }
                self.advance();
                let Some(name) = self.name() else {
                    self.malformed(0, "expected a name after `aux`");
                    self.skip_line();
                    return None;
                };
                if !self.expect_eq(&name.text) {
                    self.skip_line();
                    return None;
                }
                let rhs = self.expr();
                Some(self.end_statement(
                    start,
                    StmtKind::Aux {
                        name,
                        rhs: Box::new(rhs),
                    },
                    false,
                ))
            }
            Keyword::Wiener => {
                self.advance();
                let names = self.wiener_names();
                Some(self.end_statement(start, StmtKind::Wiener { names }, false))
            }
            Keyword::Only => {
                self.advance();
                Some(self.only_statement(start))
            }
            Keyword::Table => self.table(start),
            Keyword::Global => self.global(start),
            Keyword::Set => self.set(start),
            Keyword::Markov => self.markov(start),
        }
    }

    /// A full-line comment, or `#include path`.
    fn comment_line(&mut self) -> Option<Stmt> {
        let span = self.span_at(0);
        let text = self.src(span).to_string();
        self.advance();
        self.skip_line();
        let Some(rest) = include_rest(&text) else {
            let kind = StmtKind::Comment(Comment { text, span });
            return Some(Stmt {
                kind,
                comment: None,
                array_index: None,
                array_template: None,
                span,
            });
        };
        let rest_start = span.start() + "#include".len();
        // A blank followed by `#` starts a trailing comment.
        let hash = rest.char_indices().find_map(|(i, c)| {
            let after = &rest[i..];
            let tail = after.trim_start_matches([' ', '\t']);
            (matches!(c, ' ' | '\t') && tail.starts_with('#')).then(|| i + after.len() - tail.len())
        });
        let path_part = &rest[..hash.unwrap_or(rest.len())];
        let path = path_part.trim_matches([' ', '\t']);
        if path.is_empty() {
            let message = "`#include` needs a file name, as in `#include other.ode`".to_string();
            self.report(MALFORMED_STATEMENT, span, message, None);
            return None;
        }
        let offset =
            rest_start + (path_part.len() - path_part.trim_start_matches([' ', '\t']).len());
        let path_span = self.span(offset, offset + path.len());
        let comment = hash.map(|h| {
            let at = self.span(rest_start + h, span.end());
            let message = "XPPAUT 8.5.2 does not load the file when a comment follows the name; \
                           put the comment on a line of its own"
                .to_string();
            let fix = FixIt {
                span: self.span(path_span.end(), at.end()),
                replacement: String::new(),
            };
            self.report(TRAILING_COMMENT, at, message, Some(fix));
            Comment {
                text: self.src(at).to_string(),
                span: at,
            }
        });
        Some(Stmt {
            kind: StmtKind::Include {
                path: path.to_string(),
                path_span,
            },
            comment,
            span,
            array_index: None,
            array_template: None,
        })
    }

    /// The entries of a `par`, `number` or `init` list, separated by commas
    /// or blanks. A bare name is allowed only when `bare_ok`.
    fn entry_list(&mut self, word: &str, bare_ok: bool) -> Vec<Entry> {
        let keyword_end = self.prev_end(0);
        // Set when the list was reported or holds an unknown token, so that
        // an empty list is not reported a second time.
        let mut bad = false;
        let mut entries = Vec::new();
        loop {
            if ends_line(self.kind(0)) {
                break;
            }
            if *self.kind(0) == TokenKind::Comma && !entries.is_empty() {
                self.advance();
                continue;
            }
            let Some(name) = self.name() else {
                self.malformed(0, &format!("expected a name in the `{word}` list"));
                bad = true;
                break;
            };
            let value = if *self.kind(0) == TokenKind::Eq {
                self.advance();
                Some(self.list_value(false, true, None))
            } else if bare_ok {
                None
            } else {
                let point = self.span(name.span.end(), name.span.end());
                let message = format!(
                    "expected `=` and a value after `{}` in the `{word}` list",
                    name.text
                );
                self.report(MALFORMED_STATEMENT, name.span, message, None);
                Some(Value::Error { span: point })
            };
            let span = self.span(name.span.start(), self.prev_end(name.span.end()));
            entries.push(Entry { name, value, span });
            let next_is_entry = matches!(self.kind(0), TokenKind::Name) && self.blank_at(0);
            if !(ends_line(self.kind(0)) || *self.kind(0) == TokenKind::Comma || next_is_entry) {
                self.malformed(0, "expected `,` or another entry");
                break;
            }
        }
        if entries.is_empty() && !bad {
            let span = self.span(keyword_end, keyword_end);
            let message = format!("`{word}` needs at least one entry");
            self.report(MALFORMED_STATEMENT, span, message, None);
        }
        entries
    }

    /// A value: an optionally negative number literal or a bare index form.
    /// With `plus` one `+` attached to either is read and dropped, as
    /// XPPAUT 8.5.2 does in every value place but `x(0)=`.
    /// In a list (`to_line_end` false) the value ends at a comma, a blank,
    /// a comment or the line end; after `x(0)=` it runs to the comment or
    /// line end. `field` names a table field in the bad-value message.
    fn list_value(&mut self, to_line_end: bool, plus: bool, field: Option<&str>) -> Value {
        if ends_line(self.kind(0)) || *self.kind(0) == TokenKind::Comma {
            let point = self.span(self.prev_end(0), self.prev_end(0));
            let message = format!("expected a value after `=`, found {}", self.describe(0));
            self.report(BAD_VALUE, point, message, None);
            return Value::Error { span: point };
        }
        let first = self.pos;
        let start = self.span_at(0).start();
        let mut value = None;
        // XPPAUT 8.5.2 reads `+[j]` as `[j]` where it reads `+3` as 3.
        if plus
            && *self.kind(0) == TokenKind::Plus
            && *self.kind(1) == TokenKind::LBracket
            && !self.blank_at(1)
        {
            self.advance();
        }
        if *self.kind(0) == TokenKind::LBracket {
            let before = self.diags.len();
            match self.index() {
                Some(index @ Index::Var { .. }) => value = Some(Value::Index(index)),
                Some(index @ Index::Fixed { .. }) => {
                    // XPPAUT 8.2.2 reads a bare `[3]` as 3; only a name takes
                    // a constant index here.
                    let message =
                        "a constant index can only follow a name; write the number".to_string();
                    self.report(UNSUPPORTED_INDEX, index.span(), message, None);
                    value = Some(Value::Error { span: index.span() });
                }
                Some(index) => {
                    let message = "a range cannot be a value; use `[j]` or a number".to_string();
                    self.report(BAD_VALUE, index.span(), message, None);
                    value = Some(Value::Error { span: index.span() });
                }
                None => {
                    let span = self.span(start, self.prev_end(start));
                    if self.diags.len() == before {
                        self.report(BAD_VALUE, span, "malformed index value".to_string(), None);
                    }
                    value = Some(Value::Error { span });
                }
            }
        } else {
            let negative = *self.kind(0) == TokenKind::Minus;
            let signed = negative || (plus && *self.kind(0) == TokenKind::Plus);
            let num_at = usize::from(signed);
            if *self.kind(num_at) == TokenKind::Num {
                let num_span = self.span_at(num_at);
                // The lexer made the token of text that parses, so the NaN never shows.
                let v = number_value(self.src(num_span)).unwrap_or(f64::NAN);
                let attached = !signed || !self.blank_at(1);
                if attached {
                    let digits = self.src(num_span);
                    let text = if negative {
                        format!("-{digits}")
                    } else {
                        digits.to_string()
                    };
                    value = Some(Value::Num {
                        value: if negative { -v } else { v },
                        text: text.into(),
                        span: self.span(start, num_span.end()),
                    });
                    self.pos += num_at + 1;
                } else {
                    // `- 1`: the sign and the number make one bad value.
                    self.pos += 2;
                }
            }
        }
        // Anything else up to the end of the value makes the value bad.
        let more = |p: &Self| {
            let kind = p.kind(0);
            !(ends_line(kind)
                || *kind == TokenKind::Comma
                || (!to_line_end && p.blank_at(0) && p.pos > first))
        };
        if value.is_some() && !more(self) {
            return value.unwrap_or(Value::Error {
                span: self.span(start, start),
            });
        }
        let mut silent = matches!(value, Some(Value::Error { .. }));
        while more(self) {
            silent |= *self.kind(0) == TokenKind::Unknown;
            self.advance();
        }
        let span = self.span(start, self.prev_end(start));
        if !silent {
            let what = field.map_or_else(|| "the value".to_string(), |f| format!("the {f}"));
            let message = format!(
                "`{}` is not a number literal; XPPAUT 8.5.2 reads only a leading number here, so \
                 write {what} as a number such as `1.5` or `-2`",
                self.quote(span)
            );
            self.report(BAD_VALUE, span, message, None);
        }
        Value::Error { span }
    }

    /// True when the value at the current token is read as it stands: a number or an index
    /// form with at most one sign of its own, or no value. A line that holds an unknown
    /// token counts too, since the lexer has reported it.
    fn single_value_ahead(&self) -> bool {
        let end = self.line_end(self.pos);
        let line = self.tokens.get(self.pos..end).unwrap_or(&[]);
        if ends_line(self.kind(0))
            || *self.kind(0) == TokenKind::Comma
            || line.iter().any(|t| t.kind == TokenKind::Unknown)
        {
            return true;
        }
        let signed = match self.kind(0) {
            TokenKind::Plus => !self.blank_at(1),
            TokenKind::Minus => !self.blank_at(1) && *self.kind(1) == TokenKind::Num,
            _ => false,
        };
        let mut k = usize::from(signed);
        match self.kind(k) {
            TokenKind::Num => ends_line(self.kind(k + 1)),
            TokenKind::LBracket => {
                while !ends_line(self.kind(k)) && *self.kind(k) != TokenKind::RBracket {
                    k += 1;
                }
                ends_line(self.kind(k)) || ends_line(self.kind(k + 1))
            }
            _ => false,
        }
    }

    /// The first place on this line where XPPAUT 8.5.2 reads one number across two parts of
    /// a start value: it puts the number of an index into the text, so `2[j]` is 21 at
    /// j = 1, and reads an `e` after a number as a power of ten, so `2e` is 2.
    fn joined_number(&self) -> Option<Span> {
        let line = self.tokens.get(self.pos..self.line_end(self.pos))?;
        let exponent = |t: &Token| {
            let mut text = self.src(t.span).bytes();
            t.kind == TokenKind::Name
                && matches!(text.next(), Some(b'e' | b'E'))
                && text.all(|b| b.is_ascii_digit())
        };
        let mut open = None;
        for (i, pair) in line.windows(2).enumerate() {
            let [a, b] = pair else { continue };
            if a.kind == TokenKind::LBracket {
                open = Some(a.span.start());
            }
            let joined = match a.kind {
                TokenKind::Num => b.kind == TokenKind::LBracket || exponent(b),
                TokenKind::RBracket => {
                    matches!(b.kind, TokenKind::LBracket | TokenKind::Num) || exponent(b)
                }
                _ => false,
            };
            if !joined {
                continue;
            }
            // The index form that follows, also after an `e` as in `2e[j]`.
            let index = [i + 1, i + 2]
                .into_iter()
                .find(|&k| line.get(k).is_some_and(|t| t.kind == TokenKind::LBracket));
            let last = index
                .and_then(|k| line[k..].iter().find(|t| t.kind == TokenKind::RBracket))
                .unwrap_or(b);
            let start = match a.kind {
                TokenKind::RBracket => open.unwrap_or(a.span.start()),
                _ => a.span.start(),
            };
            return Some(self.span(start, last.span.end()));
        }
        None
    }

    /// The value of an array line that is not one number: a formula of numbers and `[j]`,
    /// which XPPAUT 8.5.2 works out for each element. A formula that is one signed number
    /// or index form, such as `- 2`, is kept as that.
    fn array_formula(&mut self) -> Value {
        let start = self.span_at(0).start();
        if let Some(at) = self.joined_number() {
            while !ends_line(self.kind(0)) {
                self.advance();
            }
            let message = format!(
                "XPPAUT 8.5.2 puts the number of `[j]` into the text and reads `e` after a \
                 number as a power of ten, so it reads `{}` as one number and not as a \
                 product (`2[j]` is 21 at j = 1, `2e` is 2); write the number, or put an \
                 operator between the parts",
                self.quote(at)
            );
            let span = self.span(start, self.prev_end(start));
            self.report(BAD_VALUE, at, message, None);
            return Value::Error { span };
        }
        let before = self.diags.len();
        let expr = self.expr();
        let whole = ends_line(self.kind(0));
        while !ends_line(self.kind(0)) {
            self.advance();
        }
        let span = self.span(start, self.prev_end(start));
        if self.diags[before..]
            .iter()
            .any(|d| d.severity == Severity::Error)
        {
            return Value::Error { span };
        }
        if !whole {
            let message = format!(
                "`{}` is not one formula; write a number such as `1.5` or a formula of \
                 numbers and `[j]` such as `0.1*[j]`",
                self.quote(span)
            );
            self.report(BAD_VALUE, span, message, None);
            return Value::Error { span };
        }
        if let Some((code, at, message)) = self.start_formula_fault(&expr) {
            self.report(code, at, message, None);
            return Value::Error { span };
        }
        match expr {
            Expr::Num { value, text, .. } => Value::Num { value, text, span },
            Expr::Index(index) => Value::Index(index),
            Expr::Unary {
                op: UnaryOp::Neg,
                operand,
                span: at,
            } => match *operand {
                Expr::Num { value, text, .. } => Value::Num {
                    value: -value,
                    text: format!("-{text}").into(),
                    span,
                },
                operand => Value::Formula(Box::new(Expr::Unary {
                    op: UnaryOp::Neg,
                    operand: Box::new(operand),
                    span: at,
                })),
            },
            expr => Value::Formula(Box::new(expr)),
        }
    }

    /// The first part of the start value `expr` of an array line that PhaseCont cannot work
    /// out while it reads the file, or that XPPAUT 8.5.2 does not work out either.
    fn start_formula_fault(&self, expr: &Expr) -> Option<(Code, Span, String)> {
        let name_fault = |name: &Ident| {
            let message = format!(
                "`{}` is a name; in the start values of an array line PhaseCont reads numbers, \
                 `[j]`, `pi` and built-in functions, so write the number",
                self.quote(name.span)
            );
            (BAD_VALUE, name.span, message)
        };
        let mut rest = vec![expr];
        while let Some(e) = rest.pop() {
            match e {
                Expr::Num { .. } | Expr::Error { .. } => {}
                Expr::Index(index) => {
                    // `[J]` is read as `[j]` elsewhere; XPPAUT 8.5.2 reads it as 0.
                    let form = self.quote(index.span());
                    if form.contains('J') {
                        let message = format!(
                            "XPPAUT 8.5.2 reads `{form}` as 0 in a formula; write `j` in lower \
                             case"
                        );
                        return Some((BAD_VALUE, index.span(), message));
                    }
                }
                Expr::Name(id) => {
                    if id.index.is_some() || *id.key() != *"pi" {
                        return Some(name_fault(id));
                    }
                }
                Expr::Unary { operand, .. } => rest.push(operand),
                Expr::Binary {
                    lhs,
                    rhs,
                    implicit,
                    span,
                    ..
                } => {
                    if *implicit {
                        let message = format!(
                            "XPPAUT 8.5.2 starts each element at 0 for the product without `*` \
                             in `{}`; write `*`",
                            self.quote(*span)
                        );
                        return Some((BAD_VALUE, *span, message));
                    }
                    rest.push(rhs);
                    rest.push(lhs);
                }
                Expr::If {
                    cond, then, else_, ..
                } => rest.extend([&**else_, &**then, &**cond]),
                Expr::Call { name, args, span } => {
                    let Some(called) = builtin(name.key()) else {
                        return Some(name_fault(name));
                    };
                    let quoted = self.quote(name.span);
                    let fault = if called.name == "ceil" {
                        Some(format!(
                            "XPPAUT 8.5.2 does not know `{quoted}` and starts each element at 0; \
                             write `-flr(-x)` for `ceil(x)`"
                        ))
                    } else if called.simulation_only {
                        Some(format!(
                            "`{quoted}` draws a random number, so it gives no fixed start value; \
                             write a number"
                        ))
                    } else if !matches!(called.status, Status::Full) {
                        Some(format!(
                            "`{quoted}` cannot be used in a start value; write a number"
                        ))
                    } else {
                        None
                    };
                    if let Some(message) = fault {
                        return Some((BAD_VALUE, *span, message));
                    }
                    if let Some(want) = called.arity
                        && want != args.len()
                    {
                        let plural = if want == 1 { "" } else { "s" };
                        let message = format!(
                            "`{quoted}` takes {want} argument{plural}, not {}",
                            args.len()
                        );
                        return Some((WRONG_ARITY, *span, message));
                    }
                    rest.extend(args.iter().rev());
                }
            }
        }
        None
    }

    /// `x(0)=+1`: XPPAUT 8.5.2 does not take the number as the start value.
    fn plus_start_value(&mut self, name: &str) -> Value {
        let plus = self.span_at(0);
        let number = self.span_at(1);
        let span = plus.to(number);
        let message = format!(
            "XPPAUT 8.5.2 starts `{}` at 0 when a `+` follows `(0)=`; delete the `+` to \
             start at {}",
            clip(name),
            self.quote(number)
        );
        self.report(
            BAD_VALUE,
            span,
            message,
            Some(FixIt {
                span: plus,
                replacement: String::new(),
            }),
        );
        self.pos += 2;
        Value::Error { span }
    }

    /// An `only` line, after its keyword. XPPAUT splits the rest of the line at
    /// blanks and commas and reads every piece as a name, a `#` comment
    /// included (measured with XPPAUT 8.2.2), so the words are cut from the
    /// source text and not read as tokens. The text is raw, which drops the
    /// lexer diagnostics inside it except the backslash warnings; the check
    /// decides which words name a state, an `aux` quantity or `t`.
    fn only_statement(&mut self, start: usize) -> Stmt {
        let rest = self.rest_of_line();
        let text = self.src(rest);
        let names = only_words(text)
            .into_iter()
            .map(|(from, to)| {
                let word = &text[from..to];
                let span = self.span(rest.start() + from, rest.start() + to);
                Ident::new(word, &word.to_ascii_lowercase(), None, span)
            })
            .collect();
        if rest.end() > rest.start() {
            self.raw.push((rest.start(), rest.end()));
        }
        self.skip_line();
        let end = self.prev_end(start);
        Stmt {
            kind: StmtKind::Only { names },
            comment: None,
            span: self.span(start, end),
            array_index: None,
            array_template: None,
        }
    }

    /// The names of a `wiener` line, separated by commas or blanks.
    fn wiener_names(&mut self) -> Vec<Ident> {
        let mut bad = false;
        let keyword_end = self.prev_end(0);
        let mut names = Vec::new();
        loop {
            if ends_line(self.kind(0)) {
                break;
            }
            if *self.kind(0) == TokenKind::Comma && !names.is_empty() {
                self.advance();
                continue;
            }
            match self.name() {
                Some(name) => names.push(name),
                None => {
                    self.malformed(0, "expected a name in the `wiener` list");
                    bad = true;
                    break;
                }
            }
        }
        if names.is_empty() && !bad {
            let span = self.span(keyword_end, keyword_end);
            let message = "`wiener` needs at least one name".to_string();
            self.report(MALFORMED_STATEMENT, span, message, None);
        }
        names
    }
}

/// `table`, `global`, `set`, `markov` and `@` lines.
impl StmtParser<'_> {
    /// `table name % npts lo hi expr`, or `table name file` (unsupported).
    fn table(&mut self, start: usize) -> Option<Stmt> {
        let line = self.pos;
        self.advance();
        let Some(name) = self.name() else {
            self.malformed(0, "expected a name after `table`");
            self.skip_line();
            return None;
        };
        if ends_line(self.kind(0)) {
            self.malformed(
                0,
                &format!("expected `%` or a file name after `{}`", name.text),
            );
            self.skip_line();
            return None;
        }
        if *self.kind(0) != TokenKind::Percent {
            self.pos = line;
            return Some(self.unsupported(Unsupported::FileTable));
        }
        self.advance();
        // Stop at the first missing or bad field, so that one mistake gives
        // one diagnostic.
        let mut fields = Vec::with_capacity(3);
        for field in ["number of points", "lower bound", "upper bound"] {
            let value = self.table_field(field, &name.text);
            let bad = matches!(value, Value::Error { .. });
            fields.push(value);
            if bad {
                break;
            }
        }
        let rhs = if fields.len() == 3 && !matches!(fields[2], Value::Error { .. }) {
            if ends_line(self.kind(0)) {
                self.malformed(0, &format!("expected the formula of table `{}`", name.text));
                None
            } else {
                Some(self.expr())
            }
        } else {
            None
        };
        let point = self.point_at(0);
        if rhs.is_none() {
            self.skip_to_comment();
        }
        let mut fields = fields.into_iter();
        let mut next = || fields.next().unwrap_or(Value::Error { span: point });
        let (npts, lo, hi) = (next(), next(), next());
        let kind = StmtKind::Table {
            name,
            npts: Box::new(npts),
            lo: Box::new(lo),
            hi: Box::new(hi),
            rhs: Box::new(rhs.unwrap_or(Expr::Error { span: point })),
        };
        Some(self.end_statement(start, kind, false))
    }

    /// One number field of a `table` line. A missing or bad field is
    /// reported and gives [`Value::Error`].
    fn table_field(&mut self, field: &str, table: &str) -> Value {
        // A comma is a missing field too: `table h % 3, 0, 1 t`.
        if ends_line(self.kind(0)) || *self.kind(0) == TokenKind::Comma {
            let point = self.point_at(0);
            self.malformed(0, &format!("expected the {field} of table `{table}`"));
            return Value::Error { span: point };
        }
        let value = self.list_value(false, true, Some(field));
        if let Value::Num { text, span, .. } = &value
            && field == "number of points"
            && !(text.bytes().all(|b| b.is_ascii_digit()) && text.bytes().any(|b| b != b'0'))
        {
            let span = *span;
            let message = format!(
                "the number of points must be a positive integer, not `{}`",
                self.quote(span)
            );
            self.report(BAD_VALUE, span, message, None);
            return Value::Error { span };
        }
        value
    }

    /// `global sign cond {name=expr; ...}`.
    fn global(&mut self, start: usize) -> Option<Stmt> {
        self.advance();
        let negative = *self.kind(0) == TokenKind::Minus;
        let signed = negative || *self.kind(0) == TokenKind::Plus;
        let at = usize::from(signed);
        let sign = match self.kind(at) {
            TokenKind::Num if !(signed && self.blank_at(1)) => {
                match (negative, self.src(self.span_at(at))) {
                    (false, "0") => Some(0),
                    (false, "1") => Some(1),
                    (true, "1") => Some(-1),
                    _ => None,
                }
            }
            _ => None,
        };
        let Some(sign) = sign else {
            self.malformed(
                0,
                "expected the crossing direction -1, 0 or 1 after `global`",
            );
            self.skip_line();
            return None;
        };
        self.pos += at + 1;
        // Measured (probe global-braces): XPPAUT 8.0 accepts braces around the
        // condition and reads `global 1 {c} {x=5}` as `global 1 c {x=5}`.
        let braced = *self.kind(0) == TokenKind::LBrace;
        if braced {
            self.advance();
        }
        let cond = self.expr();
        let mut assigns = Vec::new();
        let closed = if braced && *self.kind(0) != TokenKind::RBrace {
            self.malformed(0, "expected `}` after the condition of `global`");
            false
        } else {
            if braced {
                self.advance();
            }
            true
        };
        if !closed {
            // The line was skipped by `malformed`.
        } else if *self.kind(0) != TokenKind::LBrace {
            self.malformed(0, "expected `{` and the assignments of the event");
        } else {
            let open = self.span_at(0);
            self.advance();
            self.global_assigns(open, &mut assigns);
        }
        let kind = StmtKind::Global {
            sign,
            cond: Box::new(cond),
            assigns,
        };
        Some(self.end_statement(start, kind, false))
    }

    /// The `name=expr` assignments of a `global` block, after its `{`.
    fn global_assigns(&mut self, open: Span, assigns: &mut Vec<Assign>) {
        loop {
            if *self.kind(0) == TokenKind::RBrace {
                if assigns.is_empty() {
                    // Measured: XPPAUT 8.0 rejects `{}` ("Bad global").
                    let span = open.to(self.span_at(0));
                    let message = "`global` needs at least one assignment, as in \
                                   `global 1 x {x=0}`"
                        .to_string();
                    self.report(MALFORMED_STATEMENT, span, message, None);
                }
                self.advance();
                return;
            }
            if ends_line(self.kind(0)) {
                let message = "this `{` is not closed".to_string();
                self.report(MALFORMED_STATEMENT, open, message, None);
                return;
            }
            let Some(name) = self.name() else {
                self.malformed(0, "expected a name to assign in the `global` block");
                return;
            };
            if !self.expect_eq(&name.text) {
                return;
            }
            let rhs = self.expr();
            let span = self.span(name.span.start(), self.prev_end(name.span.end()));
            assigns.push(Assign { name, rhs, span });
            match self.kind(0) {
                TokenKind::Semicolon => self.advance(),
                TokenKind::RBrace => {}
                kind if ends_line(kind) => {
                    let message = "this `{` is not closed".to_string();
                    self.report(MALFORMED_STATEMENT, open, message, None);
                    return;
                }
                _ => {
                    self.malformed(0, "expected `;` or `}` after the assignment");
                    return;
                }
            }
        }
    }

    /// `set name {a=1,b=2}`.
    fn set(&mut self, start: usize) -> Option<Stmt> {
        self.advance();
        let Some(name) = self.name() else {
            self.malformed(0, "expected a name after `set`");
            self.skip_line();
            return None;
        };
        let mut entries = Vec::new();
        if *self.kind(0) != TokenKind::LBrace {
            self.malformed(0, &format!("expected `{{` after `set {}`", name.text));
        } else {
            let open = self.span_at(0);
            self.advance();
            self.set_entries(open, &mut entries);
        }
        Some(self.end_statement(start, StmtKind::Set { name, entries }, false))
    }

    /// The entries of a `set` block, after its `{`. XPPAUT separates them at
    /// blanks, commas and semicolons, one or many, also before the first one.
    /// An entry it does not read is marked `spaced`: one with a blank next to
    /// `=`, and one that only a tab separates from the entry before.
    fn set_entries(&mut self, open: Span, entries: &mut Vec<RawAssign>) {
        loop {
            match self.kind(0) {
                TokenKind::RBrace => {
                    // XPPAUT reads nothing after the `}`; separators there
                    // hide nothing.
                    self.advance();
                    while matches!(self.kind(0), TokenKind::Comma | TokenKind::Semicolon) {
                        self.advance();
                    }
                    return;
                }
                TokenKind::Comma | TokenKind::Semicolon => {
                    self.advance();
                    continue;
                }
                kind if ends_line(kind) => {
                    let message = "this `{` is not closed".to_string();
                    self.report(MALFORMED_STATEMENT, open, message, None);
                    return;
                }
                _ => {}
            }
            let Some(name) = self.name() else {
                self.malformed(0, "expected a name in the `set` block");
                return;
            };
            if !self.expect_eq(&name.text) {
                return;
            }
            let Some((value, value_span)) = self.raw_value(true) else {
                self.malformed(0, &format!("expected a value after `{}=`", name.text));
                return;
            };
            let span = name.span.to(value_span);
            let blank_eq = self
                .src(self.span(name.span.end(), value_span.start()))
                .contains(' ');
            let tab_only = entries.last().is_some_and(|before| {
                !before.value.ends_with(';')
                    && !self
                        .src(self.span(before.value_span.end(), name.span.start()))
                        .contains([' ', ',', ';'])
            });
            entries.push(RawAssign {
                name,
                value,
                value_span,
                span,
                spaced: blank_eq || tab_only,
            });
        }
    }

    /// A value kept as text: the tokens from here up to a comma, a blank, a
    /// comment, the line end or (when `in_braces`) a `}` or a `;` that the
    /// next `name=` follows. The first token may follow a blank. Returns
    /// `None` when there is no value.
    fn raw_value(&mut self, in_braces: bool) -> Option<(String, Span)> {
        let stops = |kind: &TokenKind| {
            ends_line(kind)
                || *kind == TokenKind::Comma
                || (in_braces && *kind == TokenKind::RBrace)
        };
        if stops(self.kind(0)) {
            return None;
        }
        let start = self.span_at(0).start();
        self.advance();
        while !stops(self.kind(0)) && !self.ends_value(0) {
            if !(in_braces && *self.kind(0) == TokenKind::Semicolon) {
                self.advance();
                continue;
            }
            // A run of `;` with no blank in it, taken as one step, so that a
            // long run is read once.
            let mut run = 1;
            while *self.kind(run) == TokenKind::Semicolon && !self.blank_at(run) {
                run += 1;
            }
            if !self.blank_at(run)
                && *self.kind(run) == TokenKind::Name
                && *self.kind(run + 1) == TokenKind::Eq
            {
                break;
            }
            self.pos += run;
        }
        let span = self.span(start, self.prev_end(start));
        self.raw.push((span.start(), span.end()));
        Some((self.src(span).to_string(), span))
    }

    /// `markov name n`, then `n` rows of `n` `{expr}` entries on the next
    /// lines. Blank lines and comment lines between the rows are allowed;
    /// the comments are kept in the statement.
    fn markov(&mut self, start: usize) -> Option<Stmt> {
        self.advance();
        let Some(name) = self.name() else {
            self.malformed(0, "expected a name after `markov`");
            self.skip_line();
            return None;
        };
        let states = match self.kind(0) {
            TokenKind::Num => {
                let text = self.src(self.span_at(0));
                if text.bytes().all(|b| b.is_ascii_digit()) {
                    text.parse::<u32>().ok().filter(|&n| n > 0)
                } else {
                    None
                }
            }
            _ => None,
        };
        let Some(states) = states else {
            self.malformed(
                0,
                &format!("expected the number of states of `{}`", name.text),
            );
            self.skip_line();
            return None;
        };
        let header_end = self.span_at(0).end();
        self.advance();
        self.skip_unknown();
        if !ends_line(self.kind(0)) {
            let first = self.span_at(0).start();
            self.skip_to_comment();
            let span = self.span(first, self.prev_end(first));
            let message = format!(
                "XPPAUT 8.5.2 ignores `{}` after the number of states; delete it",
                self.quote(span)
            );
            let fix = FixIt {
                span: self.span(header_end, span.end()),
                replacement: String::new(),
            };
            self.report(MALFORMED_STATEMENT, span, message, Some(fix));
        }
        let name_span = name.span;
        let mut stmt = self.end_statement(
            start,
            StmtKind::Markov {
                name,
                states,
                lines: Vec::new(),
            },
            false,
        );
        let lines = self.markov_lines(states, name_span);
        let end = lines.iter().map(|line| match line {
            MarkovLine::Row(r) => r.comment.as_ref().map_or(r.span.end(), |c| c.span.end()),
            MarkovLine::Comment(c) => c.span.end(),
        });
        if let Some(end) = end.max() {
            stmt.span = self.span(stmt.span.start(), end.max(stmt.span.end()));
        }
        if let StmtKind::Markov { lines: slot, .. } = &mut stmt.kind {
            *slot = lines;
        }
        Some(stmt)
    }

    /// The rows of a `markov` statement and the comment lines between them.
    /// A line that is neither ends the rows; when rows are missing, it is
    /// reported and comments after the last row are left for the caller.
    fn markov_lines(&mut self, states: u32, name_span: Span) -> Vec<MarkovLine> {
        let mut lines = Vec::new();
        let mut rows = 0;
        // Where the last row ends, in tokens and in `lines`.
        let mut after_row = (self.pos, 0);
        while rows < states as usize {
            while *self.kind(0) == TokenKind::Newline {
                self.advance();
            }
            match self.kind(0) {
                TokenKind::LBrace => {
                    lines.push(MarkovLine::Row(self.markov_row(states)));
                    rows += 1;
                    after_row = (self.pos, lines.len());
                }
                TokenKind::Comment if include_rest(self.src(self.span_at(0))).is_none() => {
                    let span = self.span_at(0);
                    let text = self.src(span).to_string();
                    lines.push(MarkovLine::Comment(Comment { text, span }));
                    self.advance();
                    self.skip_line();
                }
                _ => {
                    let message = format!(
                        "`{}` has {states} states, so it needs {states} rows of {states} \
                         `{{...}}` entries, but it has {rows}",
                        self.src(name_span),
                    );
                    self.report(MARKOV_ROWS, name_span, message, None);
                    (self.pos, _) = after_row;
                    lines.truncate(after_row.1);
                    break;
                }
            }
        }
        lines
    }

    /// One row of `{expr}` groups, at the current `{`.
    fn markov_row(&mut self, states: u32) -> MarkovRow {
        let start = self.span_at(0).start();
        let mut entries = Vec::new();
        while *self.kind(0) == TokenKind::LBrace {
            let open = self.span_at(0);
            self.advance();
            entries.push(self.expr());
            if *self.kind(0) == TokenKind::RBrace {
                self.advance();
            } else {
                let message = "this `{` is not closed".to_string();
                self.report(MARKOV_ROWS, open, message, None);
                self.skip_to_comment();
            }
        }
        let span = self.span(start, self.prev_end(start));
        // Ends the row line: text or a comment after the row is reported,
        // and the comment is kept on the row.
        let comment = self.end_statement(start, StmtKind::Done, false).comment;
        if entries.len() != states as usize {
            let message = format!(
                "this row has {} entries, but the chain has {states} states",
                entries.len()
            );
            self.report(MARKOV_ROWS, span, message, None);
        }
        MarkovRow {
            entries,
            comment,
            span,
        }
    }

    /// `@ name=value ...`, entries split by commas or blanks. An entry that
    /// cannot be read is dropped with [`DROPPED_ENTRY`] and the others stay.
    fn options_line(&mut self) -> Stmt {
        let start = self.span_at(0).start();
        let at_end = self.span_at(0).end();
        let indented = self.indented_at(start);
        let mut dropped = false;
        self.advance();
        let mut entries = Vec::new();
        loop {
            match self.kind(0) {
                kind if ends_line(kind) => break,
                TokenKind::Comma => {
                    self.advance();
                    continue;
                }
                _ => {}
            }
            if self.refused_option() {
                self.refuse_option();
                dropped = true;
                continue;
            }
            if !self.at_option() {
                self.drop_entries();
                dropped = true;
                continue;
            }
            // `at_option` has seen the name, the `=` and a value.
            let Some(name) = self.plain_name() else {
                break;
            };
            let eq = self.span_at(0);
            self.advance();
            let Some((value, value_span)) = self.raw_value(false) else {
                break;
            };
            // Only real blanks count: a backslash-newline continuation also
            // sets `preceded_by_blank`, and XPPAUT 8.0 applies `dt=\<newline>.5`
            // (measured).
            let blank = |s: usize, e: usize| self.src(self.span(s, e)).contains([' ', '\t']);
            let spaced = blank(name.span.end(), eq.start()) || blank(eq.end(), value_span.start());
            // XPPAUT also ignores an option that `@` or a tab is right before, so a spaced
            // one there has both faults and gets one warning, not ODE0082 too.
            let before = self.text.as_bytes()[..name.span.start()].last().copied();
            let glued = !indented && matches!(before, Some(b'@' | b'\t'));
            if spaced {
                let gap = self.span(name.span.end(), value_span.start());
                let (name_text, value_text) = (clip(&name.text), clip(&value));
                // XPPAUT 8.5.2 cuts the line at blanks and not at tabs, so with
                // tabs alone it reads the whole entry as one word (measured).
                let blanks = self.src(gap).contains(' ');
                let message = if glued {
                    let what = if before == Some(b'@') { "`@`" } else { "a tab" };
                    let next = if blanks {
                        "blanks around `=`"
                    } else {
                        "a tab next to `=`"
                    };
                    format!(
                        "XPPAUT 8.5.2 and PhaseCont both ignore option `{name_text}`, which has \
                         {what} right before it and {next}; write `{name_text}={value_text}` with \
                         a blank before it"
                    )
                } else if blanks {
                    format!(
                        "XPPAUT 8.5.2 ignores option `{name_text}` because of the blanks around \
                         `=`; write `{name_text}={value_text}`"
                    )
                } else {
                    format!(
                        "PhaseCont ignores option `{name_text}` because of the tab next to `=`, \
                         and XPPAUT 8.5.2 can still read it; write `{name_text}={value_text}`"
                    )
                };
                let fix = if glued {
                    // The fix writes the blank before the name as well, over a tab there.
                    let from = name.span.start() - usize::from(before == Some(b'\t'));
                    FixIt {
                        span: self.span(from, value_span.start()),
                        replacement: format!(" {}=", self.src(name.span)),
                    }
                } else {
                    FixIt {
                        span: gap,
                        replacement: "=".to_string(),
                    }
                };
                self.report(SPACED_OPTION, gap, message, Some(fix));
            }
            if !is_known_option(name.key()) {
                let message = format!(
                    "unknown option `{}`; XPPAUT 8.5.2 ignores it",
                    self.quote(name.span)
                );
                self.report(UNKNOWN_OPTION, name.span, message, None);
            }
            if !indented && !(spaced && glued) {
                self.dropped_option(&name, &value);
            }
            let span = name.span.to(value_span);
            entries.push(RawAssign {
                name,
                value,
                value_span,
                span,
                spaced,
            });
        }
        if entries.is_empty() && !dropped {
            let span = self.span(at_end, at_end);
            let message = "this `@` line sets no option; write each option as `name=value`, \
                           as in `@ total=100`"
                .to_string();
            self.report(DROPPED_ENTRY, span, message, None);
        }
        if !indented && *self.kind(0) == TokenKind::Comment {
            self.options_in_comment(self.span_at(0));
        }
        self.end_statement(start, StmtKind::Options { entries }, true)
    }

    /// [`COMMENT_OPTION`] for the first word of the comment at `span` that
    /// XPPAUT 8.5.2 reads as an option. Only the first line of the comment is
    /// searched: a backslash at its end has a warning of its own.
    fn options_in_comment(&mut self, span: Span) {
        let text = &self.text[span.start()..span.end()];
        let line = text.split(['\n', '\r']).next().unwrap_or_default();
        let mut at = span.start();
        for word in line.split([' ', ',']) {
            let is_option = word.split_once('=').is_some_and(|(key, value)| {
                !value.is_empty() && is_known_option(&key.to_ascii_lowercase())
            });
            if is_option {
                let found = self.span(at, at + word.len());
                let message = format!(
                    "XPPAUT 8.5.2 reads `{}` in this comment as an option and PhaseCont does \
                     not; to set it in both, write it in front of the `#`; if it is only a \
                     note, put the comment on a line of its own",
                    self.quote(found)
                );
                self.report(COMMENT_OPTION, found, message, None);
                return;
            }
            at += word.len() + 1;
        }
    }

    /// True when the current token starts an entry that XPPAUT reads and this
    /// reader does not, so it is not dropped: `total:=2` sets `total` there.
    /// XPPAUT reads `name[1]` as `name1`.
    fn refused_option(&self) -> bool {
        matches!(self.kind(0), TokenKind::Name)
            && !self.at_option()
            && (*self.kind(1) == TokenKind::LBracket || self.sets_option(0))
    }

    /// True when the word at token `k` sets an option in XPPAUT 8.5.2, which
    /// cuts an `@` line at blanks and commas and not at tabs: a key that
    /// starts with an option's name is that option, and what follows the
    /// first `=` is its value.
    fn sets_option(&self, k: usize) -> bool {
        let rest = &self.text[self.span_at(k).start()..];
        let word = rest.split([' ', ',', '\n', '\r']).next();
        self.key_at(k).is_some_and(|key| is_known_option(&key))
            && word
                .and_then(|w| w.split_once('='))
                .is_some_and(|(_, value)| !value.is_empty())
    }

    /// ODE0020 for a [`refused_option`](Self::refused_option), and skips to
    /// the next blank or comma.
    fn refuse_option(&mut self) {
        // The lexer has reported a stray character.
        if *self.kind(1) != TokenKind::Unknown {
            let name = self.quote(self.span_at(0));
            let message = if *self.kind(1) == TokenKind::Eq {
                format!(
                    "XPPAUT 8.5.2 reads a value for `{name}` here that PhaseCont cannot; write \
                     it as `{name}=value` with no tab"
                )
            } else {
                format!(
                    "expected `=` after option `{name}`, found {}",
                    self.describe(1)
                )
            };
            self.report(MALFORMED_STATEMENT, self.point_at(1), message, None);
        }
        let mut end = self.span_at(0).end();
        while !ends_line(self.kind(0))
            && *self.kind(0) != TokenKind::Comma
            && self.span_at(0).start() <= end
        {
            end = self.span_at(0).end();
            self.advance();
        }
    }

    /// True when a `name=value` option starts at the current token. A name
    /// whose value would be the next option, as in `total= dt=.5`, is not
    /// one: XPPAUT 8.5.2 cuts the line at blanks, so it reads `dt=.5` as an
    /// option of its own.
    fn at_option(&self) -> bool {
        let named = |k: usize| {
            matches!(self.kind(k), TokenKind::Name) && *self.kind(k + 1) == TokenKind::Eq
        };
        named(0)
            && !ends_line(self.kind(2))
            && *self.kind(2) != TokenKind::Comma
            && !(self.text.as_bytes()[..self.span_at(2).start()].ends_with(b" ")
                && (named(2) || self.sets_option(2)))
    }

    /// Drops the text of an `@` line from the current token to the next
    /// option that a blank or comma is before, or to the line end. A stray
    /// character in it is reported with it, except one outside ASCII, which
    /// stays the error it is everywhere.
    fn drop_entries(&mut self) {
        let start = self.span_at(0).start();
        let mut end = start;
        let mut foreign = false;
        while !ends_line(self.kind(0)) {
            let span = self.span_at(0);
            foreign |= *self.kind(0) == TokenKind::Unknown && !self.src(span).is_ascii();
            let split = matches!(
                self.text.as_bytes()[..span.start()].last(),
                Some(b' ' | b'\t' | b',' | b'\n' | b'\r')
            );
            if span.start() > start && split && (self.at_option() || self.refused_option()) {
                break;
            }
            if *self.kind(0) != TokenKind::Comma {
                end = span.end();
            }
            self.advance();
        }
        let span = self.span(start, end);
        if foreign {
            return; // The lexer reports it.
        }
        self.raw.push((span.start(), span.end()));
        let message = format!(
            "`{}` is not an option, so it is dropped; write each option as `name=value`, as \
             in `total=100`",
            self.quote(span)
        );
        self.report(DROPPED_ENTRY, span, message, None);
    }

    /// [`XPPAUT_DROPS`] for an `@` at byte `at` with blanks before it on its
    /// line. Returns whether it reported, so that its options are not
    /// reported one by one too.
    fn indented_at(&mut self, at: usize) -> bool {
        let before = &self.text[..at];
        let line = before.rfind(['\n', '\r']).map_or(0, |i| i + 1);
        let lead = before[line..].trim_start_matches('\u{feff}');
        if lead.is_empty()
            || !lead
                .bytes()
                .all(|b| matches!(b, b' ' | b'\t' | 0x0b | 0x0c))
        {
            return false;
        }
        // An `@` with its first option glued to it needs the blank behind it
        // too, or that option is still dropped.
        let glued =
            self.text[at + 1..].starts_with(|c: char| !matches!(c, ' ' | '\t' | '\r' | '\n' | '#'));
        let mut message = "XPPAUT 8.5.2 ignores an `@` line that does not start in the first \
                           column; PhaseCont reads it. Delete the blanks before `@`"
            .to_string();
        if glued {
            message.push_str(" and write a blank after it");
        }
        let fix = if glued {
            FixIt {
                span: self.span(at - lead.len(), at + 1),
                replacement: "@ ".to_string(),
            }
        } else {
            FixIt {
                span: self.span(at - lead.len(), at),
                replacement: String::new(),
            }
        };
        self.report(XPPAUT_DROPS, self.span(at, at + 1), message, Some(fix));
        true
    }

    /// [`XPPAUT_DROPS`] for an option that `@` or a tab is right before.
    /// XPPAUT 8.5.2 splits the line at blanks and commas only.
    fn dropped_option(&mut self, name: &Ident, value: &str) {
        let start = name.span.start();
        let before = self.text.as_bytes()[..start].last().copied();
        let (what, span) = match before {
            Some(b'@') => ("`@`", self.span(start, start)),
            Some(b'\t') => ("a tab", self.span(start - 1, start)),
            _ => return,
        };
        let message = format!(
            "XPPAUT 8.5.2 ignores option `{}` because {what} is right before it; PhaseCont \
             reads it as `{}={}`. Write a blank there",
            clip(&name.text),
            clip(&name.text),
            clip(value)
        );
        let fix = FixIt {
            span,
            replacement: " ".to_string(),
        };
        self.report(XPPAUT_DROPS, name.span, message, Some(fix));
    }
}

/// Formula lines, told apart by their left side.
impl StmtParser<'_> {
    /// `x'=`, `dx/dt=`, `x(t+1)=`, `x(0)=`, `f(a,b)=`, `!x=` or `x=`.
    fn formula(&mut self) -> Option<Stmt> {
        if let Some(family) = self.formula_family() {
            return Some(self.unsupported(family));
        }
        let start = self.span_at(0).start();
        match self.kind(0) {
            TokenKind::Unknown => {
                // The lexer has reported the character already.
                self.skip_line();
                return None;
            }
            TokenKind::Bang if matches!(self.kind(1), TokenKind::Name) => {
                self.advance();
                let name = self.name()?;
                if !self.expect_eq(&format!("!{}", name.text)) {
                    self.skip_line();
                    return None;
                }
                let rhs = self.expr();
                return Some(self.end_statement(
                    start,
                    StmtKind::Derived {
                        name,
                        rhs: Box::new(rhs),
                    },
                    false,
                ));
            }
            TokenKind::Name => {}
            _ => return self.unrecognized(),
        }
        if let Some(name) = self.ddt_name() {
            self.pos += 3;
            self.pos += self.time_note(0) + 1;
            let rhs = self.expr();
            let kind = StmtKind::Ode {
                name,
                form: OdeForm::Ddt,
                rhs: Box::new(rhs),
            };
            return Some(self.end_statement(start, kind, false));
        }
        let name = self.name()?;
        match self.kind(0) {
            TokenKind::Quote => {
                self.advance();
                self.pos += self.time_note(0);
                let hint = self.derivative_hint();
                if !self.expect_eq(&format!("{}'", name.text)) {
                    if let (Some(hint), Some(d)) = (hint, self.diags.last_mut()) {
                        d.message.push_str(hint);
                    }
                    self.skip_line();
                    return None;
                }
                let rhs = self.expr();
                let kind = StmtKind::Ode {
                    name,
                    form: OdeForm::Prime,
                    rhs: Box::new(rhs),
                };
                Some(self.end_statement(start, kind, false))
            }
            TokenKind::LParen => self.paren_left(start, name),
            TokenKind::Eq => {
                self.advance();
                let rhs = self.expr();
                Some(self.end_statement(
                    start,
                    StmtKind::Fixed {
                        name,
                        rhs: Box::new(rhs),
                    },
                    false,
                ))
            }
            // `dy[2]/dt=`: the name is `y[2]`.
            TokenKind::Slash if self.ddt_fixed_index(&name) => {
                self.pos += 2;
                self.pos += self.time_note(0) + 1;
                let rhs = self.expr();
                let name = self.without_leading_d(name);
                let kind = StmtKind::Ode {
                    name,
                    form: OdeForm::Ddt,
                    rhs: Box::new(rhs),
                };
                Some(self.end_statement(start, kind, false))
            }
            _ => {
                self.pos = self.line_start(self.pos);
                self.unrecognized()
            }
        }
    }

    /// What to write instead of `x'(t)` or `x''`, when the token after `x'`
    /// starts one of them.
    fn derivative_hint(&self) -> Option<&'static str> {
        if *self.kind(0) == TokenKind::Quote {
            Some(
                "; for a second derivative write two first-order equations, such as `x'=v` \
                 and `v'=...`",
            )
        } else if *self.kind(0) == TokenKind::LParen
            && self.name_is(1, "t")
            && *self.kind(2) == TokenKind::RParen
        {
            Some("; write the equation without `(t)`, as in `x'=...`")
        } else {
            None
        }
    }

    /// The number of tokens of a `(t)` at token `k` that stands between `x'` or `dx/dt`
    /// and its `=`, or 0 when there is none. A name or a number there is dropped, as
    /// XPPAUT 8.5.2 drops any text there (measured 2026-12-24). Other text, such as
    /// `t+1`, stays an error.
    fn time_note(&self, k: usize) -> usize {
        let note = *self.kind(k) == TokenKind::LParen
            && matches!(self.kind(k + 1), TokenKind::Name | TokenKind::Num)
            && *self.kind(k + 2) == TokenKind::RParen
            && *self.kind(k + 3) == TokenKind::Eq;
        if note { 3 } else { 0 }
    }

    /// True when the `=` of a derivative is at token `k`, with or without a `(t)` before it.
    fn eq_at(&self, k: usize) -> bool {
        *self.kind(k + self.time_note(k)) == TokenKind::Eq
    }

    /// Index of the first token of the line holding token `at`.
    fn line_start(&self, at: usize) -> usize {
        let mut i = at.min(self.tokens.len());
        while i > 0 && !is_line_end(&self.tokens[i - 1].kind) {
            i -= 1;
        }
        i
    }

    /// Reports the line from the current token as unrecognized.
    /// A line that holds an unknown token is skipped quietly, since the
    /// lexer has reported that token.
    fn unrecognized(&mut self) -> Option<Stmt> {
        let line_end = self.line_end(self.pos);
        let tokens = self.tokens.get(self.pos..line_end).unwrap_or(&[]);
        if tokens.iter().any(|t| t.kind == TokenKind::Unknown) {
            self.skip_line();
            return None;
        }
        let span = self.rest_of_line();
        let message = format!(
            "PhaseCont cannot read `{}` as a line of a model; write a formula such as \
             `x'=...` or `x=...`, or a keyword such as `par`, or put `#` in front to keep \
             the line as a note",
            self.quote(span)
        );
        self.report(UNRECOGNIZED_STATEMENT, span, message, None);
        self.skip_line();
        None
    }

    /// The name of a `dx/dt=` left side at the current token, if it is one.
    fn ddt_name(&self) -> Option<Ident> {
        let key = self.key_at(0)?;
        let mut chars = key.chars();
        if chars.next() != Some('d') || !chars.next().is_some_and(|c| c.is_ascii_alphabetic()) {
            return None;
        }
        let is_dt = self.name_is(2, "dt");
        if !(*self.kind(1) == TokenKind::Slash && is_dt && self.eq_at(3)) {
            return None;
        }
        let span = self.span_at(0);
        let name_span = self.span(span.start() + 1, span.end());
        Some(Ident::new(self.src(name_span), &key[1..], None, name_span))
    }

    /// True when `name`, just read, is `dy[2]` of a `dy[2]/dt=` left side,
    /// with the current token at the `/`. A constant index is read anywhere
    /// (XPPAUT 8.2.2, measured on `dy[2]/dt=`). A range `[i1..i2]` with no space before the
    /// `/` is read as on a primed line, and so are `[j]`, `[j+n]`, `[j-n]` and `[j*n]`
    /// inside a `%[..]` block, all as XPPAUT 8.5.2 reads them.
    fn ddt_fixed_index(&self, name: &Ident) -> bool {
        let mut chars = name.key().chars();
        let starts_d =
            chars.next() == Some('d') && chars.next().is_some_and(|c| c.is_ascii_alphabetic());
        let is_dt = self.name_is(1, "dt");
        starts_d
            && match name.index.as_deref() {
                Some(Index::Fixed { .. }) => true,
                Some(index @ (Index::Range { .. } | Index::Var { .. })) => {
                    // With a space before the `/`, XPPAUT reads the first word as `done` or
                    // refuses the file.
                    (matches!(index, Index::Range { .. }) || self.in_block)
                        && !self.text[self.prev_end(0)..self.span_at(0).start()].contains(' ')
                }
                _ => false,
            }
            && is_dt
            && self.eq_at(2)
    }

    /// `name` of `dy[2]` without the `d`: the name `y[2]`, with the span
    /// and the text moved past the `d`.
    fn without_leading_d(&self, mut name: Ident) -> Ident {
        let span = self.span(name.span.start() + 1, name.span.end());
        let base = name.text.len();
        let index = name.index.take();
        Ident::new(&name.text[1..base], &name.key()[1..], index, span)
    }

    /// A left side `name(...)`, at the `(`: `x(t+1)`, `x(0)`, `x(t)`
    /// (Volterra) or `f(a,b)`.
    fn paren_left(&mut self, start: usize, name: Ident) -> Option<Stmt> {
        let src_at = |p: &Self, k: usize| p.src(p.span_at(k)).to_string();
        let is_t = |p: &Self, k: usize| p.name_is(k, "t");
        let close = |p: &Self, k: usize| *p.kind(k) == TokenKind::RParen;
        // `x(t+1)`
        if is_t(self, 1)
            && *self.kind(2) == TokenKind::Plus
            && matches!(self.kind(3), TokenKind::Num)
            && src_at(self, 3) == "1"
            && close(self, 4)
        {
            self.pos += 5;
            let label = format!("{}(t+1)", name.text);
            if !self.expect_eq(&label) {
                self.skip_line();
                return None;
            }
            let rhs = self.expr();
            return Some(self.end_statement(
                start,
                StmtKind::Map {
                    name,
                    rhs: Box::new(rhs),
                },
                false,
            ));
        }
        // `x(0)`
        if matches!(self.kind(1), TokenKind::Num) && src_at(self, 1) == "0" && close(self, 2) {
            // XPPAUT 8.5.2 leaves every value of `y[3..1](0)=` at 0; an `init` line with
            // that range, and a block that counts down, set them there too.
            if let Some(
                range @ Index::Range {
                    start: from,
                    end: to,
                    ..
                },
            ) = name.index.as_deref()
                && from > to
                && !self.in_block
            {
                let span = range.span();
                let base = clip(&name.text);
                let message = format!(
                    "XPPAUT 8.5.2 ignores this initial value because the range counts down, so \
                     `{base}{to}` to `{base}{from}` start at 0 there; PhaseCont reads it. Write the \
                     range as `[{to}..{from}]`"
                );
                let fix = FixIt {
                    span,
                    replacement: format!("[{to}..{from}]"),
                };
                self.report(XPPAUT_DROPS, span, message, Some(fix));
            }
            let gap = self.span(name.span.end(), self.span_at(0).start());
            // XPPAUT reads the value when only a tab or form feed is there.
            if self.src(gap).contains(' ') {
                let message = format!(
                    "XPPAUT 8.5.2 ignores this initial value because of the blank before \
                     `(0)`, so `{}` starts at 0 there; PhaseCont reads it. Delete the blank",
                    clip(&name.text)
                );
                let fix = FixIt {
                    span: gap,
                    replacement: String::new(),
                };
                self.report(XPPAUT_DROPS, gap, message, Some(fix));
            }
            self.pos += 3;
            let label = format!("{}(0)", name.text);
            if !self.expect_eq(&label) {
                self.skip_line();
                return None;
            }
            // An array line such as `x[1..3](0)=+2` gives 2 in XPPAUT. A plain
            // `x(0)=+2` is read there as a formula and `x` starts at 0.
            let array = matches!(name.index.as_deref(), Some(Index::Range { .. }));
            let before = self.diags.len();
            let value = if array && !self.single_value_ahead() {
                self.array_formula()
            } else if !array
                && *self.kind(0) == TokenKind::Plus
                && *self.kind(1) == TokenKind::Num
                && !self.blank_at(1)
                && ends_line(self.kind(2))
            {
                self.plus_start_value(&name.text)
            } else {
                self.list_value(true, array, None)
            };
            // XPPAUT 8.5.2 skips the blanks of this value on a range line, so there `[ j]` is
            // the index, also in a formula; only an upper-case `J` still reads as 0.
            if array {
                for d in self.diags.split_off(before) {
                    if d.code != UPPER_CASE_INDEX || self.src(d.span).contains('J') {
                        self.diags.push(d);
                    }
                }
            }
            let kind = StmtKind::InitValue {
                name,
                value: Box::new(value),
            };
            return Some(self.end_statement(start, kind, false));
        }
        // `x(t)`: a Volterra equation.
        if is_t(self, 1) && close(self, 2) {
            // `dx(t)/dt` is how a textbook writes `x'`.
            let derivative = name.key().starts_with('d')
                && name.key().len() > 1
                && *self.kind(3) == TokenKind::Slash
                && self.name_is(4, "dt");
            self.pos = self.line_start(self.pos);
            let stmt = self.unsupported(Unsupported::Volterra);
            if derivative && let Some(d) = self.diags.last_mut() {
                d.message.push_str(
                    "; for a differential equation write it without `(t)`, as in `dx/dt=...`",
                );
            }
            return Some(stmt);
        }
        // `f(a,b)`
        let open = self.pos;
        self.advance();
        let mut params = Vec::new();
        loop {
            match self.formal_name() {
                Some(p) => params.push(p),
                None if *self.kind(0) == TokenKind::Unknown => {
                    self.skip_line();
                    return None;
                }
                None => {
                    self.pos = open;
                    self.malformed(
                        0,
                        &format!(
                            "expected `(t+1)`, `(0)` or a list of parameter names after `{}`",
                            name.text
                        ),
                    );
                    self.skip_line();
                    return None;
                }
            }
            match self.kind(0) {
                TokenKind::Comma => self.advance(),
                TokenKind::RParen => {
                    self.advance();
                    break;
                }
                _ => {
                    self.malformed(0, "expected `,` or `)` in the parameter list");
                    self.skip_line();
                    return None;
                }
            }
        }
        // `g[2](u)=...` declares `g2`, like the other constant indices. A range on the
        // line, or `[j]` inside a block, declares one function for each index.
        if let Some(index) = name.index.as_deref()
            && !matches!(index, Index::Fixed { .. })
        {
            let array = matches!(index, Index::Range { .. }) || self.in_block;
            let gap = self.span(name.span.end(), self.tokens[open].span.start());
            if !array {
                let message = format!(
                    "a function name cannot have an index; write one function without `{}` and \
                     pass the index as an argument, as in `f(u,j)=u*j` called as `f(u,[j])`",
                    self.quote(index.span())
                );
                self.report(MALFORMED_STATEMENT, index.span(), message, None);
            } else if gap.start() < gap.end() {
                // XPPAUT 8.5.2 refuses `f[1..2] (u)=`.
                let message = format!(
                    "XPPAUT 8.5.2 does not read a blank between `{}` and `(`; delete it",
                    self.quote(name.span)
                );
                let fix = FixIt {
                    span: gap,
                    replacement: String::new(),
                };
                self.report(MALFORMED_STATEMENT, gap, message, Some(fix));
            }
        }
        if !self.expect_eq(&format!("{}(..)", name.text)) {
            self.skip_line();
            return None;
        }
        let rhs = self.expr();
        let kind = StmtKind::Function {
            name,
            params,
            rhs: Box::new(rhs),
        };
        Some(self.end_statement(start, kind, false))
    }

    /// An unsupported formula family on the current line: `0=` (an
    /// algebraic constraint), `int{..}` or `int[..]` (Volterra) or
    /// `sum(..)of(..)`.
    fn formula_family(&self) -> Option<Unsupported> {
        let tokens = &self.tokens[self.pos.min(self.tokens.len())..];
        let line: Vec<&TokenKind> = tokens
            .iter()
            .map(|t| &t.kind)
            .take_while(|k| !ends_line(k))
            .collect();
        if let (Some(TokenKind::Num), Some(TokenKind::Eq)) = (line.first(), line.get(1))
            && self.src(self.span_at(0)) == "0"
        {
            return Some(Unsupported::Dae);
        }
        // `line[i]` is token `i` from the current one, and the token after the line is a
        // line end, never a name.
        let mut sum_open = false;
        for (i, kind) in line.iter().enumerate() {
            let next = line.get(i + 1).copied();
            if self.name_is(i, "int")
                && matches!(next, Some(TokenKind::LBrace | TokenKind::LBracket))
            {
                return Some(Unsupported::Volterra);
            }
            if self.name_is(i, "sum") && matches!(next, Some(TokenKind::LParen)) {
                sum_open = true;
            }
            if sum_open && **kind == TokenKind::RParen && self.name_is(i + 1, "of") {
                return Some(Unsupported::SumOf);
            }
        }
        None
    }
}

#[cfg(test)]
mod tests;
