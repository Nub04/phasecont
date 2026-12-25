//! Expression parser.
//!
//! A hand-written precedence climber over the token slice from the lexer. It
//! implements the measured precedence table in `docs/language.md`, loosest
//! to tightest:
//!
//! 1. binary `+ -` and `|`
//! 2. `* /`, `&` and implicit multiplication
//! 3. prefix `-` and `not`, whose operand is parsed at level 4
//! 4. `< > <= >= ==`
//! 5. `^` and `**`
//!
//! All binary levels are left-associative. The parser never panics: every
//! mistake becomes a diagnostic, the tree gets an [`Expr::Error`] node where
//! an operand is missing, and parsing goes on so later mistakes are reported
//! too. Tokens the lexer already reported ([`TokenKind::Unknown`]) are used
//! as silent placeholders. Precedence warnings are left out for any part of
//! the tree that came from error recovery, since its reading is a guess.
//!
//! No tree nests deeper than `MAX_DEPTH` levels, and none is higher than
//! `MAX_CHAIN`, so the parser and every recursive pass over the tree stay
//! within a small stack.
//!
//! Parentheses are tracked while parsing, so that the precedence warnings
//! leave parenthesized operands alone, but they are not kept in the tree.

use crate::ast::{BinaryOp, Expr, Ident, Index, IndexOp, UnaryOp};
use crate::builtins::builtin;
use crate::diag::{Code, Diagnostic, FixIt};
use std::borrow::Cow;

use crate::lexer::{Token, TokenKind, lex, name_key, number_value};
use crate::span::{FileId, Span};

/// An operand is missing (`2*`, `*3`, `()`).
pub const EXPECTED_EXPRESSION: Code = Code(4);
/// Two operands with no operator between them (`2 (x)`, `(a)(b)`).
pub const MISSING_OPERATOR: Code = Code(5);
/// A token that has no place in an expression (`a'b`, `a % 2`).
pub const UNEXPECTED_TOKEN: Code = Code(6);
/// `!` or `!=`, which `.ode` files do not have.
pub const BANG_OPERATOR: Code = Code(7);
/// A single `=` used as a comparison inside an expression.
pub const EQUALS_IN_EXPRESSION: Code = Code(8);
/// A `(` or `[` with no matching closer on the line.
pub const UNCLOSED_DELIMITER: Code = Code(9);
/// `not` after an operator (`5*not 0`), or a sign right after `not`.
pub const MISPLACED_PREFIX: Code = Code(10);
/// Unary `+` that does not follow an operator (`+x`).
pub const UNARY_PLUS: Code = Code(11);
/// A blank that XPPAUT would delete, joining its neighbors into one token
/// (`2 x`, `x * * 2`, `3< =3`).
pub const BLANK_IN_TOKEN: Code = Code(12);
/// A construct XPPAUT 8.0 rejects. The parser uses it for implicit
/// multiplication; `check` uses it for `ceil` and long names.
pub const PORTABILITY: Code = Code(13);
/// An operator mix that XPPAUT reads differently from C (`2*x>1`).
pub const PRECEDENCE: Code = Code(14);
/// A power without parentheses on the right of a comparison, which XPPAUT
/// 8.5.2 reads another way than this reader.
pub const POWER_AFTER_COMPARISON: Code = Code(84);
/// An index form other than `[i1..i2]`, `[j]`, `[j+n]`, `[j-n]`, `[j*n]`
/// or `[n]`, a range `[i1..i2]` or a constant `[n]` that does not follow a
/// name, or a constant index where XPPAUT does not read it as part of the
/// name (the `expand` pass reports that one).
pub const UNSUPPORTED_INDEX: Code = Code(15);
/// An index such as `[J]` or `[ j]`, which XPPAUT 8.5.2 reads as 0.
pub const UPPER_CASE_INDEX: Code = Code(89);
/// An `if` that is not `if(c)then(a)else(b)`.
pub const MALFORMED_IF: Code = Code(16);
/// An expression past [`MAX_DEPTH`] or [`MAX_CHAIN`].
pub const EXPRESSION_TOO_DEEP: Code = Code(17);

/// The deepest nesting the parser accepts: brackets, calls, prefix
/// operators, powers, comparisons and `if` each add a level, and so does a
/// change between the two levels of arithmetic. A left chain of operators of
/// one level, such as `a+b-c+d` or `a*b/c`, adds none, however long it is.
/// 200 levels is far more than a hand-written model needs.
///
/// An expression that would go past this limit or past [`MAX_CHAIN`] gets one
/// [`EXPRESSION_TOO_DEEP`] error and the rest of it is skipped.
pub const MAX_DEPTH: usize = 200;

/// The highest tree the parser builds. A leaf has height 1 and every node adds
/// one level, so a chain of `n` terms is `n` levels high. XPPAUT 8.5.2 reads a
/// flat sum of 500 terms (measured 2026-12-24).
///
/// The parser, the check, the writer and the fallback evaluator walk such a
/// chain in a loop. What still recurses once for each level is the array
/// expansion, the derived `Clone`, `Drop`, `PartialEq` and `Debug` of the tree
/// and the lowering of `pc-ir`. In a release build `Clone` takes the most of
/// those that run, 204 bytes a level, and `Debug` 436 (measured 2026-12-24), so
/// 1 MB of stack holds more than four times this height.
const MAX_CHAIN: usize = 600;

/// The level of an operator whose left chain adds no nesting, or 0.
fn chain_level(op: BinaryOp) -> u8 {
    match op {
        BinaryOp::Add | BinaryOp::Sub | BinaryOp::Or => 1,
        BinaryOp::Mul | BinaryOp::Div | BinaryOp::And => 2,
        _ => 0,
    }
}

/// The longest piece of source text a message quotes, in bytes. Longer text
/// is cut in the middle, so that the size of a message does not grow with
/// the size of the expression.
pub(crate) const QUOTE_MAX: usize = 60;

/// `s` as it should appear in a message: unchanged when it is at most
/// [`QUOTE_MAX`] bytes, otherwise its start and end joined by `...`. A
/// control character (a line break inside a continued line, say) is
/// written as an escape, so a message never holds a line break. Public for
/// the lowering, which quotes names in its messages the same way.
#[doc(hidden)]
pub fn clip(s: &str) -> String {
    let cut = clip_len(s);
    if !cut.chars().any(char::is_control) {
        return cut;
    }
    let mut out = String::with_capacity(cut.len());
    for c in cut.chars() {
        if c.is_control() {
            out.extend(c.escape_default());
        } else {
            out.push(c);
        }
    }
    out
}

fn clip_len(s: &str) -> String {
    if s.len() <= QUOTE_MAX {
        return s.to_string();
    }
    let keep = (QUOTE_MAX - 3) / 2;
    let mut head = keep;
    while !s.is_char_boundary(head) {
        head -= 1;
    }
    let mut tail = s.len() - keep;
    while !s.is_char_boundary(tail) {
        tail += 1;
    }
    format!("{}...{}", &s[..head], &s[tail..])
}

/// A position in a token slice, for the statement parser.
///
/// `tokens` should end with [`TokenKind::Eof`], as [`lex`] returns them; the
/// parser treats the end of the slice as the end of the text in any case.
/// `text` is the source text that the token spans point into.
pub(crate) struct ExprCursor<'a> {
    pub(crate) tokens: &'a [Token],
    pub(crate) pos: usize,
    pub(crate) text: &'a str,
    pub(crate) diags: &'a mut Vec<Diagnostic>,
    /// Token indices, in increasing order, of `[` tokens that a look-ahead
    /// for a `]` has shown to have none on their line. It belongs to the
    /// owner of `tokens` and outlives the cursor, so that a list of unclosed
    /// `[` on one line is searched once and not once per entry.
    pub(crate) unmatched: &'a mut Vec<usize>,
}

/// Parses one expression starting at `c.pos` and leaves `c.pos` on the token
/// that ended it, which is always a stop token: `Newline`, `Eof`, `Comment`,
/// `;`, or at nesting depth 0 `Comma`, `RParen`, `RBracket`, `RBrace` or
/// `LBrace`. The stop token is not consumed. Other stray tokens are reported
/// and skipped up to the next stop token.
///
/// The first token counts as the start of an expression, so a prefix `-` or
/// `not` is allowed there. The diagnostics this call adds are sorted by
/// where they start.
pub(crate) fn parse_expr(c: &mut ExprCursor) -> Expr {
    if c.tokens.is_empty() {
        let span = Span::new(FileId(0), 0, 0);
        c.diags.push(Diagnostic {
            code: EXPECTED_EXPRESSION,
            severity: EXPECTED_EXPRESSION.severity(),
            span,
            message: "expected an expression, found end of the text".to_string(),
            fix_it: None,
            fixes: Vec::new(),
            notes: Vec::new(),
        });
        return Expr::Error { span };
    }
    if c.pos >= c.tokens.len() {
        c.pos = c.tokens.len() - 1;
    }
    let before = c.diags.len();
    let expr = *Parser::new(c).full().expr;
    c.diags[before..].sort_by_key(|d| d.span.start());
    expr
}

/// Lexes `text` and parses it as one expression, for tests and tools. Line
/// ends after the expression are allowed; any other token left over before
/// the end of the text is reported as unexpected. The diagnostics come
/// sorted by where they start.
#[doc(hidden)]
pub fn parse_expr_text(file: FileId, text: &str) -> (Expr, Vec<Diagnostic>) {
    let (tokens, mut diags) = lex(file, text);
    let mut unmatched = Vec::new();
    let mut c = ExprCursor {
        tokens: &tokens,
        pos: 0,
        text,
        diags: &mut diags,
        unmatched: &mut unmatched,
    };
    let e = parse_expr(&mut c);
    let mut p = Parser::new(&mut c);
    while *p.kind(0) == TokenKind::Newline {
        p.advance();
    }
    if *p.kind(0) != TokenKind::Eof {
        let span = p.span_at(0);
        let message = format!("unexpected {} after the expression", p.describe(0));
        p.report(UNEXPECTED_TOKEN, span, message, None);
    }
    diags.sort_by_key(|d| d.span.start());
    (e, diags)
}

/// Parses the name at `c.pos` with an optional index form after it, for
/// the left sides of statements. Returns `None`, consuming nothing, when
/// the current token is not a name. The flag is true when a bad index form
/// was reported and skipped; the name is still returned without it.
pub(crate) fn parse_name(c: &mut ExprCursor) -> Option<(Ident, bool)> {
    if !matches!(c.tokens.get(c.pos).map(|t| &t.kind), Some(TokenKind::Name)) {
        return None;
    }
    let (ident, recovered) = Parser::new(c).name();
    Some((*ident, recovered))
}

/// Parses the index form that starts at the `[` at `c.pos`. Returns `None`
/// after reporting an unsupported or unclosed form, which is skipped.
pub(crate) fn parse_index(c: &mut ExprCursor) -> Option<Index> {
    Parser::new(c).index()
}

/// A parsed operand plus what the precedence warnings and the depth limit
/// need to know about it.
struct Parsed {
    expr: Box<Expr>,
    /// The operand was written in parentheses.
    parens: bool,
    /// The span including those parentheses.
    outer: Span,
    /// The height of `expr`: 1 for a leaf, plus 1 per level of nodes.
    height: usize,
    /// The nesting of `expr`, checked against [`MAX_DEPTH`]: its height
    /// without the steps down a left chain.
    nest: usize,
    /// `expr`, or something inside it, came from error recovery.
    recovered: bool,
}

impl Parsed {
    fn new(expr: Expr, height: usize, nest: usize, recovered: bool) -> Parsed {
        let outer = expr.span();
        Parsed {
            expr: Box::new(expr),
            parens: false,
            outer,
            height,
            nest,
            recovered,
        }
    }

    fn leaf(expr: Expr) -> Parsed {
        let recovered = expr.is_error();
        Parsed::new(expr, 1, 1, recovered)
    }

    fn error(span: Span) -> Parsed {
        Parsed::new(Expr::Error { span }, 1, 1, true)
    }
}

struct Parser<'p, 'a> {
    c: &'p mut ExprCursor<'a>,
    /// Token index where the expression began, a prefix position.
    start: usize,
    /// Current nesting of atoms, checked against [`MAX_DEPTH`] so that the
    /// parser's own recursion stays bounded.
    depth: usize,
    /// [`EXPRESSION_TOO_DEEP`] has been reported for this expression.
    too_deep_reported: bool,
}

static EOF: TokenKind = TokenKind::Eof;

/// Tokens that end an expression at nesting depth 0.
fn is_stop(kind: &TokenKind) -> bool {
    use TokenKind::*;
    ends_at_any_depth(kind) || matches!(kind, Comma | RParen | RBracket | RBrace | LBrace)
}

/// Tokens that end an expression at any depth, so that a missing `)` cannot
/// swallow the next line or the next assignment in a `global` block.
fn ends_at_any_depth(kind: &TokenKind) -> bool {
    use TokenKind::*;
    matches!(kind, Newline | Eof | Comment | Semicolon)
}

/// Tokens that can start an operand, for the juxtaposition rules.
fn starts_operand(kind: &TokenKind) -> bool {
    use TokenKind::*;
    matches!(kind, Num | Name | LParen | LBracket | Unknown)
}

/// Tokens that can come right after a complete operand: a binary operator
/// (including the ones that are reported but still parsed) or a stop token.
fn can_follow_operand(kind: &TokenKind) -> bool {
    use TokenKind::*;
    is_stop(kind)
        || matches!(
            kind,
            Plus | Minus
                | Star
                | Slash
                | Amp
                | Pipe
                | Caret
                | StarStar
                | Lt
                | Gt
                | Le
                | Ge
                | EqEq
                | Eq
                | Bang
        )
}

impl<'p, 'a> Parser<'p, 'a> {
    fn new(c: &'p mut ExprCursor<'a>) -> Self {
        Parser {
            start: c.pos,
            c,
            depth: 0,
            too_deep_reported: false,
        }
    }
}

impl<'a> Parser<'_, 'a> {
    fn tok(&self, k: usize) -> Option<&Token> {
        self.c.tokens.get(self.c.pos + k)
    }

    fn kind(&self, k: usize) -> &TokenKind {
        self.tok(k).map_or(&EOF, |t| &t.kind)
    }

    fn prev(&self) -> Option<&Token> {
        self.c.pos.checked_sub(1).and_then(|i| self.c.tokens.get(i))
    }

    /// The span of token `k`, or an empty span at the end of the last token
    /// when the slice has run out.
    fn span_at(&self, k: usize) -> Span {
        match self.tok(k) {
            Some(t) => t.span,
            None => {
                let last = self.c.tokens[self.c.tokens.len() - 1].span;
                Span::new(last.file, last.end(), last.end())
            }
        }
    }

    fn blank_at(&self, k: usize) -> bool {
        self.tok(k).is_some_and(|t| t.preceded_by_blank)
    }

    /// An empty span at the start of token `k`.
    fn point_at(&self, k: usize) -> Span {
        let s = self.span_at(k);
        Span::new(s.file, s.start(), s.start())
    }

    /// The end of the last consumed token, as an empty span.
    fn prev_end(&self) -> Span {
        match self.prev() {
            Some(t) if self.c.pos > self.start => {
                Span::new(t.span.file, t.span.end(), t.span.end())
            }
            _ => self.point_at(0),
        }
    }

    /// The blank between token `k` and the token before it (which may be the
    /// last consumed token when `k` is 0).
    fn gap_before(&self, k: usize) -> Span {
        let right = self.span_at(k);
        let left_end = (self.c.pos + k)
            .checked_sub(1)
            .and_then(|i| self.c.tokens.get(i))
            .map_or(right.start(), |t| t.span.end().min(right.start()));
        Span::new(right.file, left_end, right.start())
    }

    fn advance(&mut self) {
        if self.c.pos < self.c.tokens.len() {
            self.c.pos += 1;
        }
    }

    fn src(&self, span: Span) -> &'a str {
        self.c.text.get(span.start()..span.end()).unwrap_or("")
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

    /// The text of `span`, shortened for a message with [`clip`].
    fn quote(&self, span: Span) -> String {
        clip(self.src(span))
    }

    /// The text from byte `start` to byte `end`, shortened with [`clip`].
    fn quote_range(&self, start: usize, end: usize) -> String {
        clip(self.c.text.get(start..end).unwrap_or(""))
    }

    fn describe(&self, k: usize) -> String {
        match self.kind(k) {
            TokenKind::Newline => "line break".to_string(),
            TokenKind::Eof => "end of the text".to_string(),
            TokenKind::Comment => "comment".to_string(),
            _ => format!("`{}`", self.quote(self.span_at(k))),
        }
    }

    fn report(&mut self, code: Code, span: Span, message: String, fix_it: Option<FixIt>) {
        self.c.diags.push(Diagnostic {
            code,
            severity: code.severity(),
            span,
            message,
            fix_it,
            fixes: Vec::new(),
            notes: Vec::new(),
        });
    }

    /// Reports [`EXPRESSION_TOO_DEEP`] at `span`, once per expression, and
    /// skips the rest of the expression up to the next stop token.
    fn too_deep(&mut self, span: Span, limit: usize) {
        if !self.too_deep_reported {
            self.too_deep_reported = true;
            let message = format!(
                "this expression is more than {limit} levels deep; split it into \
                 smaller parts"
            );
            self.report(EXPRESSION_TOO_DEEP, span, message, None);
        }
        self.skip_to_stop();
    }

    /// A fix-it that replaces `span` with its own text in parentheses.
    fn wrap_fix(&self, span: Span) -> Option<FixIt> {
        if self.src(span).len() > 4096 {
            return None;
        }
        Some(FixIt {
            span,
            replacement: format!("({})", self.src(span)),
        })
    }

    /// A fix-it that deletes `span`.
    fn delete_fix(span: Span) -> FixIt {
        FixIt {
            span,
            replacement: String::new(),
        }
    }

    /// True when a prefix operator at the current token is allowed: at the
    /// start of the expression, right after `(` or right after `,`.
    fn prefix_position(&self) -> bool {
        self.c.pos == self.start
            || self
                .prev()
                .is_some_and(|t| matches!(t.kind, TokenKind::LParen | TokenKind::Comma))
    }

    /// True when the token before the current one is an operator, so that a
    /// sign here follows an operator. `=` counts: the error for it is
    /// enough.
    fn after_operator(&self) -> bool {
        // The `=` of a statement is before the start, not an operator here.
        if self.c.pos == self.start {
            return false;
        }
        self.prev().is_some_and(|t| {
            matches!(
                t.kind,
                TokenKind::Plus
                    | TokenKind::Minus
                    | TokenKind::Star
                    | TokenKind::Slash
                    | TokenKind::Caret
                    | TokenKind::StarStar
                    | TokenKind::Pipe
                    | TokenKind::Amp
                    | TokenKind::Lt
                    | TokenKind::Gt
                    | TokenKind::Le
                    | TokenKind::Ge
                    | TokenKind::EqEq
                    | TokenKind::Eq
            )
        })
    }

    /// True when the current sign, past any signs before it, follows `^` or
    /// `**`.
    fn in_exponent(&self) -> bool {
        self.c.tokens[..self.c.pos.min(self.c.tokens.len())]
            .iter()
            .rev()
            .find(|t| t.kind != TokenKind::Plus)
            .is_some_and(|t| matches!(t.kind, TokenKind::Caret | TokenKind::StarStar))
    }

    /// Skips tokens up to the next stop token at nesting depth 0, without
    /// consuming it. Parentheses and brackets in between are balanced.
    fn skip_to_stop(&mut self) {
        let mut depth = 0usize;
        loop {
            let kind = self.kind(0);
            if ends_at_any_depth(kind) || (depth == 0 && is_stop(kind)) {
                return;
            }
            match kind {
                TokenKind::LParen | TokenKind::LBracket => depth += 1,
                TokenKind::RParen | TokenKind::RBracket => depth -= 1,
                _ => {}
            }
            self.advance();
        }
    }
}

impl Parser<'_, '_> {
    /// One whole expression, then any stray tokens up to a stop token.
    fn full(&mut self) -> Parsed {
        let mut parsed = self.level1();
        let kind = self.kind(0);
        if !is_stop(kind) {
            let span = self.span_at(0);
            if *kind == TokenKind::Bang {
                let message = "`!` is not an operator; use `not(...)` for negation".to_string();
                self.report(BANG_OPERATOR, span, message, None);
            } else {
                let message = format!("unexpected {} in an expression", self.describe(0));
                self.report(UNEXPECTED_TOKEN, span, message, None);
            }
            self.skip_to_stop();
            parsed.recovered = true;
        }
        parsed
    }

    /// Level 1: binary `+`, `-` and `|`.
    fn level1(&mut self) -> Parsed {
        let mut lhs = self.level2();
        loop {
            let op = match self.kind(0) {
                TokenKind::Plus => BinaryOp::Add,
                TokenKind::Minus => BinaryOp::Sub,
                TokenKind::Pipe => BinaryOp::Or,
                _ => return lhs,
            };
            let op_span = self.span_at(0);
            self.advance();
            let rhs = self.level2();
            lhs = self.binary(op, op_span, lhs, rhs, false, false);
        }
    }

    /// Level 2: `*`, `/`, `&` and every kind of juxtaposition.
    fn level2(&mut self) -> Parsed {
        let mut lhs = self.unary();
        // The operator just before the current operand was `/`.
        let mut after_div = false;
        loop {
            let op = match self.kind(0) {
                TokenKind::Star => BinaryOp::Mul,
                TokenKind::Slash => BinaryOp::Div,
                TokenKind::Amp => BinaryOp::And,
                kind if starts_operand(kind) => {
                    lhs = self.juxtaposition(lhs, after_div);
                    after_div = false;
                    continue;
                }
                _ => return lhs,
            };
            let op_span = self.span_at(0);
            self.advance();
            let rhs = self.unary();
            lhs = self.binary(op, op_span, lhs, rhs, false, false);
            after_div = op == BinaryOp::Div;
        }
    }

    /// An operand directly after another operand. Valid only as implicit
    /// multiplication (a number followed directly by a name or `(`); the
    /// other cases are errors that recover as a multiplication.
    fn juxtaposition(&mut self, lhs: Parsed, after_div: bool) -> Parsed {
        // The recursive path keeps only token positions on the stack; the
        // diagnostics are worked out afterwards in `report_juxtaposition`.
        let right = self.c.pos;
        let right_point = self.point_at(0);
        let rhs = self.unary();
        let recovered = self.report_juxtaposition(right, &lhs, &rhs, after_div);
        self.binary(BinaryOp::Mul, right_point, lhs, rhs, true, recovered)
    }

    /// Reports the juxtaposition whose right operand starts at token index
    /// `right_at` and returns true unless it is valid implicit
    /// multiplication.
    fn report_juxtaposition(
        &mut self,
        right_at: usize,
        lhs: &Parsed,
        rhs: &Parsed,
        after_div: bool,
    ) -> bool {
        let tokens = self.c.tokens;
        let Some(right_tok) = tokens.get(right_at) else {
            return true;
        };
        let left_tok = right_at.checked_sub(1).and_then(|i| tokens.get(i));
        let left_kind = left_tok.map(|t| &t.kind);
        let right = &right_tok.kind;
        let right_span = right_tok.span;
        let right_point = Span::new(right_span.file, right_span.start(), right_span.start());
        let blank = right_tok.preceded_by_blank;
        let gap = Span::new(
            right_span.file,
            left_tok.map_or(right_span.start(), |t| t.span.end().min(right_span.start())),
            right_span.start(),
        );
        let silent = lhs.expr.is_error()
            || rhs.expr.is_error()
            || matches!(left_kind, Some(TokenKind::Unknown))
            || *right == TokenKind::Unknown;
        if silent {
            return true;
        }
        let numeric_left = matches!(left_kind, Some(TokenKind::Num));
        let word_left = match left_kind {
            Some(TokenKind::Num) => true,
            Some(TokenKind::Name) => {
                let word = left_tok.map_or("", |t| self.src(t.span));
                !["not", "if", "then", "else"]
                    .iter()
                    .any(|w| word.eq_ignore_ascii_case(w))
            }
            _ => false,
        };
        let word_right = matches!(right, TokenKind::Num | TokenKind::Name);
        let insert_star = FixIt {
            span: right_point,
            replacement: "*".to_string(),
        };
        let left_span = left_tok.map_or(gap, |t| t.span);
        if numeric_left && !blank && matches!(right, TokenKind::Name | TokenKind::LParen) {
            let l = self.quote(left_span);
            let r = self.quote(rhs.outer);
            let mut message =
                format!("XPPAUT 8.0 rejects implicit multiplication; write `{l}*{r}`");
            if after_div {
                let quotient = self.quote(lhs.outer);
                message.push_str(&format!("; note that this reads as `({quotient})*{r}`"));
            }
            let span = left_span.to(rhs.outer);
            self.report(PORTABILITY, span, message, Some(insert_star));
            return false;
        }
        if word_left && word_right && blank {
            let mut message = format!(
                "XPPAUT deletes this blank and joins `{}` and `{}` into one word; \
                 delete the blank or add an operator",
                self.quote(left_span),
                self.quote(right_span)
            );
            // Deleting the blank makes no good formula after a function name
            // (`sinx`), and across a line continuation it joins two lines.
            let function = matches!(left_kind, Some(TokenKind::Name))
                && builtin(&name_key(self.src(left_span))).is_some();
            if function {
                let name = self.quote(left_span);
                message.push_str(&format!("; `{name}` is a function, so write `{name}(...)`"));
            }
            let lines = self.src(gap).contains(['\\', '\n', '\r']);
            let fix = (!function && !lines).then(|| Self::delete_fix(gap));
            self.report(BLANK_IN_TOKEN, gap, message, fix);
        } else {
            let message = format!(
                "missing operator before `{}`; write `*` to multiply",
                self.quote(right_span)
            );
            self.report(MISSING_OPERATOR, right_span, message, Some(insert_star));
        }
        true
    }

    /// Level 3: prefix `-` and `not`, after dropping any leading `+`.
    ///
    /// A sign may stand at the start, after `(` or `,`, and after an
    /// operator, as XPPAUT 8.5.2 reads it (measured 2026-12-24). `not` may
    /// not follow an operator.
    fn unary(&mut self) -> Parsed {
        let start = self.prefix_position();
        self.skip_unary_plus();
        match self.kind(0) {
            TokenKind::Minus => {
                let allowed = start || self.after_operator();
                self.prefix(UnaryOp::Neg, allowed)
            }
            TokenKind::Name if self.name_is(0, "not") => self.prefix(UnaryOp::Not, start),
            _ => self.level4(),
        }
    }

    /// Skips a run of unary `+` at the current token. XPPAUT 8.5.2 drops a
    /// `+` wherever an operand may start (measured 2026-12-24), except right
    /// after `not`, which it refuses.
    fn skip_unary_plus(&mut self) {
        if *self.kind(0) != TokenKind::Plus {
            return;
        }
        let after_not = self.c.pos > self.start
            && self.prev().is_some_and(|t| {
                t.kind == TokenKind::Name && self.src(t.span).eq_ignore_ascii_case("not")
            });
        while *self.kind(0) == TokenKind::Plus {
            if after_not {
                let span = self.span_at(0);
                let message =
                    "XPPAUT 8.5.2 does not read a `+` right after `not`; delete it".to_string();
                self.report(UNARY_PLUS, span, message, Some(Self::delete_fix(span)));
            }
            self.advance();
        }
    }

    /// A prefix operator at the current token with its level-4 operand.
    fn prefix(&mut self, op: UnaryOp, allowed: bool) -> Parsed {
        let op_span = self.span_at(0);
        let exponent = self.in_exponent();
        self.advance();
        let mut operand = self.level4();
        if operand.nest >= MAX_DEPTH || operand.height >= MAX_CHAIN {
            let limit = if operand.nest >= MAX_DEPTH {
                MAX_DEPTH
            } else {
                MAX_CHAIN
            };
            self.too_deep(op_span, limit);
            operand.recovered = true;
            return operand;
        }
        let span = op_span.to(operand.outer);
        if !allowed {
            self.report_misplaced_prefix(op, span);
        } else if op == UnaryOp::Neg && !operand.recovered {
            self.warn_precedence(span, |o| o.is_comparison(), &operand);
            if exponent {
                self.warn_powers_in_exponent(span, &operand);
            }
        }
        let height = operand.height + 1;
        let nest = operand.nest + 1;
        let recovered = operand.recovered || !allowed;
        let expr = Expr::Unary {
            op,
            operand: operand.expr,
            span,
        };
        Parsed::new(expr, height, nest, recovered)
    }

    /// Reports `not` after an operator, or a sign right after `not`, both of
    /// which XPPAUT 8.5.2 computes wrongly or refuses. `span` is the prefix
    /// operator with its operand.
    fn report_misplaced_prefix(&mut self, op: UnaryOp, span: Span) {
        let message = if op == UnaryOp::Neg {
            format!(
                "XPPAUT 8.5.2 does not read a sign right after `not`; write `({})`",
                self.quote(span)
            )
        } else {
            format!(
                "prefix `not` is allowed only at the start of an expression or after \
                 `(` or `,`; write `({})`",
                self.quote(span)
            )
        };
        let fix = self.wrap_fix(span);
        self.report(MISPLACED_PREFIX, span, message, fix);
    }

    /// Warns when a sign after `^` or `**` takes a power, as in `a^-b^c`:
    /// it reads as `a^(-(b^c))`, although powers group to the left
    /// everywhere else.
    fn warn_powers_in_exponent(&mut self, span: Span, operand: &Parsed) {
        let Expr::Binary { op, .. } = &*operand.expr else {
            return;
        };
        if operand.parens || !op.is_power() {
            return;
        }
        let message = format!(
            "the sign takes the whole power, so the exponent is `{}`; add parentheses to \
             say so",
            self.quote(span)
        );
        let fix = self.wrap_fix(span);
        self.report(PRECEDENCE, span, message, fix);
    }

    /// Level 4: comparisons, with recovery for `!=`, `=` and split tokens.
    fn level4(&mut self) -> Parsed {
        let mut lhs = self.level5();
        loop {
            let span = self.span_at(0);
            let split = matches!(self.kind(1), TokenKind::Eq) && self.blank_at(1);
            let (op, count, recovered) = match self.kind(0) {
                TokenKind::Lt if split => (BinaryOp::Le, 2, true),
                TokenKind::Gt if split => (BinaryOp::Ge, 2, true),
                TokenKind::Eq if split => (BinaryOp::Eq, 2, true),
                TokenKind::Lt => (BinaryOp::Lt, 1, false),
                TokenKind::Gt => (BinaryOp::Gt, 1, false),
                TokenKind::Le => (BinaryOp::Le, 1, false),
                TokenKind::Ge => (BinaryOp::Ge, 1, false),
                TokenKind::EqEq => (BinaryOp::Eq, 1, false),
                TokenKind::Eq => {
                    let message = "`=` cannot compare values; write `==`".to_string();
                    let fix = FixIt {
                        span,
                        replacement: "==".to_string(),
                    };
                    self.report(EQUALS_IN_EXPRESSION, span, message, Some(fix));
                    (BinaryOp::Eq, 1, true)
                }
                TokenKind::Bang if *self.kind(1) == TokenKind::Eq && !self.blank_at(1) => {
                    self.report_bang_equals();
                    (BinaryOp::Eq, 2, true)
                }
                _ => return lhs,
            };
            if count == 2 && split {
                self.report_split(1);
            }
            for _ in 0..count {
                self.advance();
            }
            let rhs = self.level5();
            let power = match &*rhs.expr {
                Expr::Binary { op, .. } if op.is_power() => {
                    !(rhs.parens || rhs.recovered || lhs.recovered || recovered)
                }
                _ => false,
            };
            let right = rhs.outer;
            lhs = self.binary(op, span, lhs, rhs, false, recovered);
            if power && !lhs.recovered {
                self.warn_power_after_comparison(lhs.outer, right);
            }
        }
    }

    /// Warns that a power on the right of a comparison, such as `a<b^c`, is
    /// read by XPPAUT 8.5.2 as `(a<b)^c`: it takes comparisons and powers at
    /// one level, from left to right (measured 2026-12-23). The fix-it keeps
    /// the reading here. `whole` is the comparison and `power` its right
    /// operand.
    fn warn_power_after_comparison(&mut self, whole: Span, power: Span) {
        let message = format!(
            "this reads as `{}({})`, but XPPAUT 8.5.2 takes comparisons and powers from left \
             to right and raises the result of the comparison to the power; add parentheses to \
             say which you mean",
            self.quote_range(whole.start(), power.start()),
            self.quote(power)
        );
        let fix = self.wrap_fix(power);
        self.report(POWER_AFTER_COMPARISON, whole, message, fix);
    }

    fn report_bang_equals(&mut self) {
        let span = self.span_at(0).to(self.span_at(1));
        let message = "`!=` is not an operator; write not(a==b) instead of a!=b".to_string();
        self.report(BANG_OPERATOR, span, message, None);
    }

    /// Reports the blank between token `k - 1` and token `k`, which XPPAUT
    /// would delete to form one operator.
    fn report_split(&mut self, k: usize) {
        let gap = self.gap_before(k);
        let joined = format!(
            "{}{}",
            self.quote(self.span_at(k - 1)),
            self.quote(self.span_at(k))
        );
        let message = format!("XPPAUT 8.5.2 deletes this blank and reads `{joined}`; delete it");
        self.report(BLANK_IN_TOKEN, gap, message, Some(Self::delete_fix(gap)));
    }

    /// Level 5: `^` and `**`, with recovery for `* *`. A chain of three or
    /// more operands gets one precedence warning for the whole chain.
    fn level5(&mut self) -> Parsed {
        let mut lhs = self.atom();
        // The outer spans of the chain's operands, once there are two.
        let mut operands: Vec<Span> = Vec::new();
        loop {
            let op_span = self.span_at(0);
            let (op, recovered) = match self.kind(0) {
                TokenKind::Caret => (BinaryOp::Pow, false),
                TokenKind::StarStar => (BinaryOp::StarStar, false),
                TokenKind::Star if *self.kind(1) == TokenKind::Star && self.blank_at(1) => {
                    self.report_split(1);
                    self.advance();
                    (BinaryOp::StarStar, true)
                }
                _ => break,
            };
            self.advance();
            let rhs = self.atom();
            if operands.is_empty() {
                operands.push(lhs.outer);
            }
            operands.push(rhs.outer);
            lhs = self.binary(op, op_span, lhs, rhs, false, recovered);
        }
        if operands.len() >= 3 && !lhs.recovered {
            self.warn_power_chain(&operands);
        }
        lhs
    }

    /// Warns that a chain of `^` and `**` groups to the left. The fix-it
    /// puts parentheses around every left part but the whole chain, so
    /// `a^b^c^d` becomes `((a^b)^c)^d`.
    fn warn_power_chain(&mut self, operands: &[Span]) {
        let n = operands.len();
        let whole = operands[0].to(operands[n - 1]);
        if self.src(whole).len() > 4096 {
            self.report(
                PRECEDENCE,
                whole,
                "powers group to the left; add parentheses to say so".into(),
                None,
            );
            return;
        }
        let text = |a: usize, b: usize| self.c.text.get(a..b).unwrap_or("");
        let mut inner = "(".repeat(n - 2);
        inner.push_str(self.src(operands[0]));
        for i in 1..n - 1 {
            inner.push_str(text(operands[i - 1].end(), operands[i].end()));
            inner.push(')');
        }
        let rewritten = format!(
            "{inner}{}",
            text(operands[n - 2].end(), operands[n - 1].end())
        );
        let message = format!(
            "`^` and `**` group to the left, so this reads as `{}`; add parentheses to \
             say so",
            clip(&rewritten)
        );
        let fix = FixIt {
            span: operands[0].to(operands[n - 2]),
            replacement: inner,
        };
        self.report(PRECEDENCE, whole, message, Some(fix));
    }

    /// Builds a binary node and gives the precedence warnings for it. A node
    /// past [`MAX_DEPTH`] or [`MAX_CHAIN`] is not built: the depth error
    /// is reported at `op_span`, the rest of the expression is skipped and
    /// `lhs` is returned. `recovered` marks a node built by error recovery.
    fn binary(
        &mut self,
        op: BinaryOp,
        op_span: Span,
        lhs: Parsed,
        rhs: Parsed,
        implicit: bool,
        recovered: bool,
    ) -> Parsed {
        let height = 1 + lhs.height.max(rhs.height);
        let level = chain_level(op);
        let continues = level != 0
            && matches!(&*lhs.expr, Expr::Binary { op, .. } if chain_level(*op) == level);
        let nest = if continues {
            lhs.nest.max(rhs.nest + 1)
        } else {
            lhs.nest.max(rhs.nest) + 1
        };
        if nest > MAX_DEPTH || height > MAX_CHAIN {
            let limit = if nest > MAX_DEPTH {
                MAX_DEPTH
            } else {
                MAX_CHAIN
            };
            self.too_deep(op_span, limit);
            let mut lhs = lhs;
            lhs.recovered = true;
            return lhs;
        }
        let span = lhs.outer.to(rhs.outer);
        let recovered = recovered || lhs.recovered || rhs.recovered;
        if !recovered {
            let child_warns = |child: BinaryOp| {
                (op.is_arithmetic() && (child.is_comparison() || child.is_logical()))
                    || (op.is_logical() && child.is_arithmetic())
            };
            self.warn_precedence(span, child_warns, &lhs);
            self.warn_precedence(span, child_warns, &rhs);
        }
        let expr = Expr::Binary {
            op,
            lhs: lhs.expr,
            rhs: rhs.expr,
            implicit,
            span,
        };
        Parsed::new(expr, height, nest, recovered)
    }

    /// Warns when `child` is an unparenthesized binary node whose operator
    /// `applies` accepts. `whole` is the span of the parent node. The
    /// message quotes only the parent's operator and operands.
    fn warn_precedence(&mut self, whole: Span, applies: impl Fn(BinaryOp) -> bool, child: &Parsed) {
        let Expr::Binary { op, .. } = &*child.expr else {
            return;
        };
        if child.parens || child.recovered || !applies(*op) {
            return;
        }
        let inner = child.outer;
        let message = format!(
            "this reads as `{}({}){}`, unlike C; add parentheses to say so",
            self.quote_range(whole.start(), inner.start()),
            self.quote(inner),
            self.quote_range(inner.end(), whole.end())
        );
        let fix = self.wrap_fix(inner);
        self.report(PRECEDENCE, whole, message, fix);
    }
}

impl Parser<'_, '_> {
    /// Level 6: number, name, call, `( e )`, `if`, bare index form. Also
    /// recovers from prefix operators, unary `+` and `!` in this position.
    fn atom(&mut self) -> Parsed {
        if self.depth >= MAX_DEPTH {
            let span = self.span_at(0);
            let point = self.point_at(0);
            self.too_deep(span, MAX_DEPTH);
            return Parsed::error(point);
        }
        self.depth += 1;
        let parsed = self.atom_inner();
        self.depth -= 1;
        parsed
    }

    /// Dispatches on the current token. The functions on the recursive path
    /// (this one, `parens`, `call` and the levels) keep their frames small,
    /// with the diagnostics in separate functions, so that [`MAX_DEPTH`]
    /// levels of nesting fit in a 2 MB stack in a debug build.
    fn atom_inner(&mut self) -> Parsed {
        match self.kind(0) {
            TokenKind::Num => self.number(),
            TokenKind::Name if self.name_is(0, "not") => self.prefix(UnaryOp::Not, false),
            TokenKind::Name if self.name_is(0, "if") => self.if_form(),
            TokenKind::Name => self.name_or_call(),
            TokenKind::LParen => self.parens(),
            TokenKind::LBracket => self.bracket_atom(),
            TokenKind::Minus => {
                let allowed = self.after_operator();
                self.prefix(UnaryOp::Neg, allowed)
            }
            TokenKind::Plus => {
                self.skip_unary_plus();
                self.atom()
            }
            TokenKind::Bang => {
                self.report_bang_atom();
                let mut parsed = self.atom();
                parsed.recovered = true;
                parsed
            }
            _ => self.no_operand(),
        }
    }

    fn number(&mut self) -> Parsed {
        let span = self.span_at(0);
        self.advance();
        let text = self.src(span);
        // The lexer made the token of text that parses, so the NaN never shows.
        let value = number_value(text).unwrap_or(f64::NAN);
        let text = text.into();
        Parsed::leaf(Expr::Num { value, text, span })
    }

    /// An index form in operand position. Only the `[j]` forms are values;
    /// a range must follow a name.
    fn bracket_atom(&mut self) -> Parsed {
        let span = self.span_at(0);
        match self.index() {
            Some(index @ Index::Range { .. }) => {
                let range = index.span();
                let message = format!(
                    "a range can only follow a name, as in `x{}`",
                    self.quote(range)
                );
                self.report(UNSUPPORTED_INDEX, range, message, None);
                Parsed::error(range)
            }
            Some(index @ Index::Fixed { .. }) => {
                // XPPAUT 8.2.2 reads a bare `[3]` as the number 3. PhaseCont
                // does not, since only a name takes a constant index.
                let fixed = index.span();
                let message = format!(
                    "a constant index can only follow a name, as in `x{}`",
                    self.quote(fixed)
                );
                self.report(UNSUPPORTED_INDEX, fixed, message, None);
                Parsed::error(fixed)
            }
            Some(index) => Parsed::leaf(Expr::Index(index)),
            None => Parsed::error(span.to(self.prev_end())),
        }
    }

    /// Reports `!` or `!=` in operand position and consumes it.
    fn report_bang_atom(&mut self) {
        if *self.kind(1) == TokenKind::Eq && !self.blank_at(1) {
            self.report_bang_equals();
            self.advance();
        } else {
            let span = self.span_at(0);
            let message = "`!` is not an operator; use `not(...)` for negation".to_string();
            self.report(BANG_OPERATOR, span, message, None);
        }
        self.advance();
    }

    /// A token that cannot start an operand. A token the lexer already
    /// reported is used silently; anything else is reported.
    fn no_operand(&mut self) -> Parsed {
        let span = self.span_at(0);
        // Known limitation (P6): the lexer already reported this token, and the text
        // after it is not parsed further, so later errors on the line are missed.
        if *self.kind(0) == TokenKind::Unknown {
            self.advance();
            return Parsed::error(span);
        }
        let message = format!("expected an expression, found {}", self.describe(0));
        self.report(EXPECTED_EXPRESSION, span, message, None);
        let consumable = matches!(
            self.kind(0),
            TokenKind::Quote | TokenKind::Percent | TokenKind::DotDot | TokenKind::At
        );
        if consumable {
            self.advance();
            Parsed::error(span)
        } else {
            Parsed::error(self.point_at(0))
        }
    }

    /// A name with an optional index form, and a call when `(` follows.
    fn name_or_call(&mut self) -> Parsed {
        let (ident, recovered) = self.name();
        if *self.kind(0) != TokenKind::LParen {
            return Parsed::new(Expr::Name(*ident), 1, 1, recovered);
        }
        self.call(ident, recovered)
    }

    /// The name at the current token with an optional index form, and
    /// whether a bad index form was skipped after it.
    fn name(&mut self) -> (Box<Ident>, bool) {
        let span = self.span_at(0);
        let key = self.key_at(0).unwrap_or(Cow::Borrowed(""));
        let mut ident = Box::new(Ident::new(self.src(span), &key, None, span));
        self.advance();
        let mut recovered = false;
        if *self.kind(0) == TokenKind::LBracket {
            match self.index() {
                Some(index) => {
                    ident.span = span.to(index.span());
                    ident.index = Some(Box::new(index));
                }
                None => recovered = true,
            }
        }
        (ident, recovered)
    }

    /// The arguments of a call to `ident`, starting at `(`.
    fn call(&mut self, ident: Box<Ident>, mut recovered: bool) -> Parsed {
        let open = self.span_at(0);
        self.advance();
        let mut args = Vec::new();
        let mut height = 0;
        let mut nest = 0;
        if *self.kind(0) == TokenKind::RParen {
            self.advance();
        } else {
            loop {
                let arg = self.full();
                height = height.max(arg.height);
                nest = nest.max(arg.nest);
                recovered |= arg.recovered;
                args.push(arg.expr);
                match self.kind(0) {
                    TokenKind::Comma => self.advance(),
                    TokenKind::RParen => {
                        self.advance();
                        break;
                    }
                    _ => {
                        self.report_unclosed(open, "(");
                        recovered = true;
                        break;
                    }
                }
            }
        }
        self.finish_call(ident, open, args, (height, nest), recovered)
    }

    /// Builds the call node, or reports that it would be too deep.
    #[expect(
        clippy::vec_box,
        reason = "the boxes keep the recursive frames small: 200 nested \
                  calls need about 800 KB of stack boxed and 1 MB unboxed"
    )]
    fn finish_call(
        &mut self,
        ident: Box<Ident>,
        open: Span,
        args: Vec<Box<Expr>>,
        (height, nest): (usize, usize),
        recovered: bool,
    ) -> Parsed {
        let span = ident.span.to(self.prev_end());
        if nest >= MAX_DEPTH || height >= MAX_CHAIN {
            let limit = if nest >= MAX_DEPTH {
                MAX_DEPTH
            } else {
                MAX_CHAIN
            };
            self.too_deep(open, limit);
            return Parsed::error(span);
        }
        let expr = Expr::Call {
            name: ident,
            args: args.into_iter().map(|a| *a).collect(),
            span,
        };
        Parsed::new(expr, height + 1, nest + 1, recovered)
    }

    fn report_unclosed(&mut self, open: Span, what: &str) {
        let message = format!("this `{what}` is not closed");
        self.report(UNCLOSED_DELIMITER, open, message, None);
    }

    /// `( e )`. A comma inside is reported once and skipped with the rest.
    fn parens(&mut self) -> Parsed {
        let open = self.span_at(0);
        self.advance();
        let inner = self.full();
        let mut recovered = inner.recovered;
        let mut reported = false;
        while *self.kind(0) == TokenKind::Comma {
            if !reported {
                let span = self.span_at(0);
                let message = "unexpected `,`: parentheses hold one expression".to_string();
                self.report(UNEXPECTED_TOKEN, span, message, None);
                reported = true;
                recovered = true;
            }
            self.advance();
            self.skip_to_stop();
        }
        if *self.kind(0) == TokenKind::RParen {
            self.advance();
        } else {
            self.report_unclosed(open, "(");
            recovered = true;
        }
        Parsed {
            expr: inner.expr,
            parens: true,
            outer: open.to(self.prev_end()),
            height: inner.height,
            nest: inner.nest,
            recovered,
        }
    }

    /// `if(c)then(a)else(b)`, with blanks allowed around the words.
    fn if_form(&mut self) -> Parsed {
        let start = self.span_at(0);
        self.advance();
        let mut parts: Vec<Parsed> = Vec::new();
        for word in ["if", "then", "else"] {
            if word != "if" {
                if self.name_is(0, word) {
                    self.advance();
                } else {
                    return self.bad_if(start, parts, &format!("expected `{word}(...)`"));
                }
            }
            if *self.kind(0) != TokenKind::LParen {
                return self.bad_if(start, parts, &format!("expected `(` after `{word}`"));
            }
            parts.push(self.parens());
        }
        self.make_if(start, parts, false)
    }

    /// Builds the `if` node from the `if` keyword span and its three parts.
    fn make_if(&mut self, start: Span, parts: Vec<Parsed>, recovered: bool) -> Parsed {
        let span = start.to(self.prev_end());
        let height = parts.iter().map(|p| p.height).max().unwrap_or(0);
        let nest = parts.iter().map(|p| p.nest).max().unwrap_or(0);
        let recovered = recovered || parts.iter().any(|p| p.recovered);
        if nest >= MAX_DEPTH || height >= MAX_CHAIN {
            let limit = if nest >= MAX_DEPTH {
                MAX_DEPTH
            } else {
                MAX_CHAIN
            };
            self.too_deep(start, limit);
            return Parsed::error(span);
        }
        let mut parts = parts.into_iter().map(|p| p.expr);
        let (Some(cond), Some(then), Some(else_)) = (parts.next(), parts.next(), parts.next())
        else {
            return Parsed::error(span);
        };
        let expr = Expr::If {
            cond,
            then,
            else_,
            span,
        };
        Parsed::new(expr, height + 1, nest + 1, recovered)
    }

    /// Reports a malformed `if` at the current token and fills the missing
    /// parts with error nodes. When the current token can follow an operand
    /// (an operator or a stop token), parsing goes on from it; otherwise the
    /// rest of the expression is skipped.
    fn bad_if(&mut self, start: Span, mut parts: Vec<Parsed>, what: &str) -> Parsed {
        let span = self.span_at(0);
        let message = format!(
            "{what}, found {}: write if(condition)then(value)else(value)",
            self.describe(0)
        );
        self.report(MALFORMED_IF, span, message, None);
        let missing = self.point_at(0);
        if !can_follow_operand(self.kind(0)) {
            self.skip_to_stop();
        }
        while parts.len() < 3 {
            parts.push(Parsed::error(missing));
        }
        self.make_if(start, parts, true)
    }

    /// An index form starting at `[`. Returns `None` after reporting an
    /// unsupported or unclosed form, with the tokens up to the matching `]`
    /// (or the next stop token) skipped.
    fn index(&mut self) -> Option<Index> {
        let open = self.span_at(0);
        if let Some((index, count)) = self.match_index(open) {
            if matches!(index, Index::Var { .. }) {
                self.warn_index_read_as_zero(index.span());
            }
            for _ in 0..count {
                self.advance();
            }
            return Some(index);
        }
        // Look for the matching `]` on this line, unless an earlier look-ahead
        // has shown that this `[` has none.
        let known = self.c.unmatched.binary_search(&self.c.pos).is_ok();
        let close = if known {
            None
        } else {
            let mut depth = 0usize;
            let mut k = 1;
            let close = loop {
                match self.kind(k) {
                    kind if ends_at_any_depth(kind) => break None,
                    TokenKind::LBracket => depth += 1,
                    TokenKind::RBracket if depth == 0 => break Some(k),
                    TokenKind::RBracket => depth -= 1,
                    _ => {}
                }
                k += 1;
            };
            if close.is_none() {
                self.remember_unmatched(k);
            }
            close
        };
        match close {
            Some(k) => {
                let span = open.to(self.span_at(k));
                let message = format!(
                    "unsupported index form `{}`: use [i1..i2], [j], [j+n], [j-n], [j*n] or [n] \
                     with non-negative integers",
                    self.quote(span)
                );
                self.report(UNSUPPORTED_INDEX, span, message, None);
                for _ in 0..=k {
                    self.advance();
                }
            }
            None => {
                self.report_unclosed(open, "[");
                self.advance();
                self.skip_to_stop();
            }
        }
        None
    }

    /// [`UPPER_CASE_INDEX`] for the `[j]` form at `form` that XPPAUT 8.5.2 reads as 0: it
    /// takes only `j` for the index, and only right after the `[`.
    fn warn_index_read_as_zero(&mut self, form: Span) {
        let j = self.span_at(1);
        let upper = self.src(j) == "J";
        // Blanks and nothing else: XPPAUT crashes on a line that goes on there.
        let gap = self.src(Span::new(form.file, form.start() + 1, j.start()));
        let blank = !gap.is_empty() && gap.bytes().all(|b| matches!(b, b' ' | b'\t' | 0x0b | 0x0c));
        let cause = match (upper, blank) {
            (false, false) => return,
            (true, false) => "the `J` is upper case",
            (false, true) => "a blank follows the `[`",
            (true, true) => "a blank follows the `[` and the `J` is upper case",
        };
        let advice = match (upper, blank) {
            (false, _) => "Remove the blank",
            (true, false) => "Write a lower-case `j`",
            (true, true) => "Write a lower-case `j` right after the `[`",
        };
        let message = format!(
            "XPPAUT 8.5.2 reads `{}` as 0 because {cause}; PhaseCont reads it with the index \
             `j`, as in `[j]`. {advice}",
            self.quote(form)
        );
        let fix = FixIt {
            span: Span::new(form.file, form.start() + 1, j.end()),
            replacement: "j".to_string(),
        };
        self.report(UPPER_CASE_INDEX, form, message, Some(fix));
    }

    /// Called after the look-ahead from the current `[` ran to the line end
    /// at offset `end` without finding a `]` for it. Whether a `[` has a `]`
    /// depends only on the tokens after it, so the `[` that stay open at the
    /// line end here are exactly the ones whose own look-ahead would fail.
    /// They replace the contents of `unmatched`: an entry on this line is
    /// among them, and the other entries are on lines the parser has left,
    /// where they only save time and are found again by a new look-ahead.
    fn remember_unmatched(&mut self, end: usize) {
        let at = self.c.pos;
        let mut open = vec![at];
        for k in 1..end {
            match self.kind(k) {
                TokenKind::LBracket => open.push(at + k),
                // The look-ahead found no `]` at nesting depth 0, so this
                // one closes a `[` after `at`, never `at` itself.
                TokenKind::RBracket => {
                    open.pop();
                }
                _ => {}
            }
        }
        *self.c.unmatched = open;
    }

    /// Matches a supported index form at the current `[` and returns it with
    /// the number of tokens it covers.
    fn match_index(&self, open: Span) -> Option<(Index, usize)> {
        use TokenKind::*;
        let int = |k: usize| -> Option<u32> {
            match self.kind(k) {
                Num => {
                    let text = self.src(self.span_at(k));
                    if text.bytes().all(|b| b.is_ascii_digit()) {
                        text.parse().ok()
                    } else {
                        None
                    }
                }
                _ => None,
            }
        };
        let close = |k: usize| -> Option<Span> {
            (*self.kind(k) == RBracket).then(|| open.to(self.span_at(k)))
        };
        if let Some(start) = int(1) {
            // `[n]`: the integer is read, so `[03]` is 3.
            if let Some(span) = close(2) {
                return Some((Index::Fixed { n: start, span }, 3));
            }
            if *self.kind(2) != DotDot {
                return None;
            }
            let end = int(3)?;
            let span = close(4)?;
            return Some((Index::Range { start, end, span }, 5));
        }
        if !self.name_is(1, "j") {
            return None;
        }
        if let Some(span) = close(2) {
            let index = Index::Var {
                op: IndexOp::None,
                n: 0,
                span,
            };
            return Some((index, 3));
        }
        let op = match self.kind(2) {
            Plus => IndexOp::Add,
            Minus => IndexOp::Sub,
            Star => IndexOp::Mul,
            _ => return None,
        };
        let n = int(3)?;
        let span = close(4)?;
        Some((Index::Var { op, n, span }, 5))
    }
}

#[cfg(test)]
mod tests;
