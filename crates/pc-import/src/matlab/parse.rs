//! The syntax tree of the MATLAB subset and its parser.
//!
//! The parser reads tokens and builds a tree with one byte offset per node. It does not know
//! what a name means: that is the evaluator's job. It refuses the statements it will never
//! translate (`switch`, `try`, `global`, nested functions) at their position.

use std::rc::Rc;

use super::lex::{T, Tok, lex};
use crate::error::{ImportError, Kind, Result, line_col};

/// Deepest nesting of brackets, calls and prefix operators. The index of a state or parameter
/// inside them (`y(1)`) is one level more and is allowed, as in 1.0.0, so 64 brackets around
/// `y(1)` and 64 nested calls with `y(1)` inside translate and 65 do not.
pub const MAX_NEST: u32 = 64;
/// Deepest nesting of `if`, `for` and `while` blocks.
pub const MAX_STMT_NEST: u32 = 32;
/// Deepest tree the evaluator walks by recursion. A longer chain of operators is refused.
pub const MAX_AST_DEPTH: u32 = 200;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Un {
    Neg,
    Pos,
    Not,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Bi {
    Add,
    Sub,
    Mul,
    Div,
    LDiv,
    EMul,
    EDiv,
    Pow,
    EPow,
    Lt,
    Le,
    Gt,
    Ge,
    Eq,
    Ne,
    And,
    Or,
    AndAnd,
    OrOr,
}

#[derive(Debug)]
pub struct Ex {
    pub k: Ek,
    /// Byte offset of the node in its text.
    pub at: usize,
    depth: u32,
}

#[derive(Debug)]
pub enum Ek {
    Num(f64),
    Name(String),
    /// A bare `:` in an index.
    Colon,
    /// `end` inside an index.
    End,
    Un(Un, Box<Ex>),
    Bin(Bi, Box<Ex>, Box<Ex>),
    /// A transpose.
    Post(Box<Ex>),
    Range(Box<Ex>, Option<Box<Ex>>, Box<Ex>),
    Index(Box<Ex>, Vec<Ex>),
    Matrix(Vec<Vec<Ex>>),
    Anon(Rc<Anon>),
    FuncRef(String),
}

#[derive(Debug)]
pub struct Anon {
    pub params: Vec<Option<String>>,
    pub body: Ex,
    pub at: usize,
}

#[derive(Debug)]
pub struct Lhs {
    /// `None` is `~`, an ignored output.
    pub name: Option<String>,
    pub idx: Option<Vec<Ex>>,
    pub at: usize,
}

#[derive(Debug)]
pub struct St {
    pub k: Sk,
    pub at: usize,
}

#[derive(Debug)]
pub enum Sk {
    Assign {
        lhs: Vec<Lhs>,
        rhs: Ex,
    },
    Expr(Ex),
    If {
        arms: Vec<(Ex, Vec<St>)>,
        els: Option<Vec<St>>,
    },
    For {
        var: String,
        range: Ex,
        body: Vec<St>,
    },
    While {
        cond: Ex,
        body: Vec<St>,
    },
    Break,
    Continue,
    Return,
}

#[derive(Debug)]
pub struct Func {
    pub name: String,
    pub params: Vec<Option<String>>,
    pub outs: Vec<String>,
    pub body: Vec<St>,
    pub at: usize,
}

#[derive(Debug)]
pub enum Parsed {
    Handle(Rc<Anon>),
    File(Vec<Rc<Func>>),
}

const OPENERS: [&str; 7] = ["if", "for", "parfor", "while", "switch", "try", "spmd"];

pub fn parse(src: &str) -> Result<Parsed> {
    let toks = lex(src)?;
    let mut p = P {
        src,
        toks,
        pos: 0,
        nest: 0,
        stmt_nest: 0,
        mat: false,
        idx: 0,
    };
    p.skip_seps();
    match p.peek().clone() {
        T::At => {
            let a = p.anon()?;
            p.skip_seps();
            if !matches!(p.peek(), T::Eof) {
                return Err(p.err(
                    p.pos,
                    Kind::Syntax,
                    "unexpected text after the end of the handle's expression",
                ));
            }
            Ok(Parsed::Handle(a))
        }
        T::Id(w) if w == "function" => Ok(Parsed::File(p.file()?)),
        _ => Err(p.err(
            p.pos,
            Kind::Syntax,
            "expected a function handle `@(t,x) ...` or a file that starts with `function`",
        )),
    }
}

struct P<'a> {
    src: &'a str,
    toks: Vec<Tok>,
    pos: usize,
    nest: u32,
    stmt_nest: u32,
    /// True right inside `[...]`, where a blank can separate two elements.
    mat: bool,
    /// Depth of enclosing `(...)` of an index or call, where `end` is a value.
    idx: u32,
}

impl P<'_> {
    fn err(&self, tok: usize, kind: Kind, msg: impl Into<String>) -> ImportError {
        let at = self.toks.get(tok).map_or(self.src.len(), |t| t.at);
        let (l, c) = line_col(self.src, at);
        ImportError::at(kind, msg, l, c)
    }

    fn peek(&self) -> &T {
        &self.toks[self.pos].t
    }

    fn peek_at(&self, n: usize) -> &T {
        &self.toks[(self.pos + n).min(self.toks.len() - 1)].t
    }

    fn here(&self) -> usize {
        self.toks[self.pos].at
    }

    fn bump(&mut self) -> usize {
        let i = self.pos;
        if self.pos + 1 < self.toks.len() {
            self.pos += 1;
        }
        i
    }

    fn eat(&mut self, t: &T) -> bool {
        if self.peek() == t {
            self.bump();
            true
        } else {
            false
        }
    }

    fn expect(&mut self, t: &T, what: &str) -> Result<()> {
        if self.eat(t) {
            Ok(())
        } else {
            Err(self.err(self.pos, Kind::Syntax, format!("expected {what}")))
        }
    }

    fn skip_seps(&mut self) {
        while matches!(self.peek(), T::Newline | T::Semi | T::Comma) {
            self.bump();
        }
    }

    fn enter(&mut self) -> Result<()> {
        self.nest += 1;
        if self.nest > MAX_NEST + 1 {
            return Err(self.err(
                self.pos,
                Kind::TooLarge,
                format!("nested more than {MAX_NEST} levels deep"),
            ));
        }
        Ok(())
    }

    fn leave(&mut self) {
        self.nest -= 1;
    }

    fn word(&self) -> Option<&str> {
        match self.peek() {
            T::Id(w) => Some(w.as_str()),
            _ => None,
        }
    }

    fn ex(&self, k: Ek, at: usize, kids: &[&Ex]) -> Result<Ex> {
        let depth = 1 + kids.iter().map(|e| e.depth).max().unwrap_or(0);
        if depth > MAX_AST_DEPTH {
            return Err(ImportError::at(
                Kind::TooLarge,
                "an expression is nested too deeply",
                line_col(self.src, at).0,
                line_col(self.src, at).1,
            ));
        }
        Ok(Ex { k, at, depth })
    }

    // ---- files ---------------------------------------------------------------------------

    /// The way a file closes its functions: with `end` each (true) or by the next `function`.
    fn end_style(&self) -> Result<bool> {
        let (mut ends, mut openers, mut funcs) = (0usize, 0usize, 0usize);
        let mut depth = 0i32;
        for t in &self.toks {
            match &t.t {
                T::LParen | T::LBrack => depth += 1,
                T::RParen | T::RBrack => depth -= 1,
                T::Id(w) if depth == 0 => {
                    if w == "end" {
                        ends += 1;
                    } else if w == "function" {
                        funcs += 1;
                    } else if OPENERS.contains(&w.as_str()) {
                        openers += 1;
                    }
                }
                _ => {}
            }
        }
        if ends == openers + funcs {
            Ok(true)
        } else if ends == openers {
            Ok(false)
        } else {
            Err(self.err(
                0,
                Kind::Syntax,
                "the `end` keywords do not match the blocks that open them",
            ))
        }
    }

    fn file(&mut self) -> Result<Vec<Rc<Func>>> {
        let end_style = self.end_style()?;
        let mut out = Vec::new();
        loop {
            self.skip_seps();
            if matches!(self.peek(), T::Eof) {
                break;
            }
            if self.word() != Some("function") {
                return Err(self.err(
                    self.pos,
                    Kind::Syntax,
                    "expected `function`: a script, or text after the last function, is not translated",
                ));
            }
            out.push(Rc::new(self.function(end_style)?));
        }
        Ok(out)
    }

    fn function(&mut self, end_style: bool) -> Result<Func> {
        let at = self.bump(); // function
        let mut outs = Vec::new();
        // `function name`, `function out = name` or `function [a, b] = name`.
        if self.eat(&T::LBrack) {
            loop {
                match self.peek().clone() {
                    T::Id(n) => {
                        self.bump();
                        outs.push(n);
                    }
                    T::Comma => {
                        self.bump();
                    }
                    T::RBrack => {
                        self.bump();
                        break;
                    }
                    _ => return Err(self.err(self.pos, Kind::Syntax, "expected an output name")),
                }
            }
            self.expect(&T::Assign, "`=` after the outputs")?;
        } else if let (T::Id(n), T::Assign) = (self.peek().clone(), self.peek_at(1).clone()) {
            self.bump();
            self.bump();
            outs.push(n);
        }
        let T::Id(name) = self.peek().clone() else {
            return Err(self.err(self.pos, Kind::Syntax, "expected the function name"));
        };
        self.bump();
        if matches!(self.peek(), T::Id(_))
            || (self.word().is_none()
                && !matches!(self.peek(), T::LParen | T::Newline | T::Semi | T::Eof))
        {
            return Err(self.err(
                self.pos,
                Kind::Syntax,
                "expected `(` or the end of the line",
            ));
        }
        let mut params = Vec::new();
        if self.eat(&T::LParen) && !self.eat(&T::RParen) {
            {
                loop {
                    match self.peek().clone() {
                        T::Id(n) => {
                            self.bump();
                            params.push(Some(n));
                        }
                        T::Not => {
                            self.bump();
                            params.push(None);
                        }
                        _ => {
                            return Err(self.err(
                                self.pos,
                                Kind::Syntax,
                                "expected an argument name",
                            ));
                        }
                    }
                    if self.eat(&T::RParen) {
                        break;
                    }
                    self.expect(&T::Comma, "`,` or `)`")?;
                }
            }
        }
        if outs.iter().any(|o| o == "varargout") {
            return Err(self.err(at, Kind::Unsupported, "`varargout` is not translated"));
        }
        let stops: &[&str] = if end_style { &["end"] } else { &["function"] };
        let first = self.pos;
        let body = self.block(stops)?;
        // 1.0.0 took a last argument `varargin` as the parameter vector and never read it. A
        // function that does not use it still translates; one that reads it is refused here,
        // because `varargin` is a cell array in MATLAB.
        if params
            .last()
            .is_some_and(|p| p.as_deref() == Some("varargin"))
            && let Some(k) =
                (first..self.pos).find(|&k| matches!(&self.toks[k].t, T::Id(w) if w == "varargin"))
        {
            return Err(self.err(
                k,
                Kind::Unsupported,
                "`varargin` is a cell array and is not translated; name the parameters \
                 instead (`function d = f(t, y, p)`)",
            ));
        }
        if end_style {
            if self.word() != Some("end") {
                return Err(self.err(self.pos, Kind::Syntax, "the function never ends with `end`"));
            }
            self.bump();
        }
        Ok(Func {
            name,
            params,
            outs,
            body,
            at,
        })
    }

    // ---- statements ----------------------------------------------------------------------

    /// Statements up to (not including) a word in `stops` or the end of the text.
    fn block(&mut self, stops: &[&str]) -> Result<Vec<St>> {
        self.stmt_nest += 1;
        if self.stmt_nest > MAX_STMT_NEST {
            return Err(self.err(
                self.pos,
                Kind::TooLarge,
                format!("blocks are nested more than {MAX_STMT_NEST} levels deep"),
            ));
        }
        let mut out = Vec::new();
        loop {
            self.skip_seps();
            if matches!(self.peek(), T::Eof) {
                break;
            }
            if let Some(w) = self.word()
                && stops.contains(&w)
            {
                break;
            }
            out.push(self.stmt()?);
        }
        self.stmt_nest -= 1;
        Ok(out)
    }

    fn end_block(&mut self, what: &str) -> Result<()> {
        if self.word() == Some("end") {
            self.bump();
            Ok(())
        } else {
            Err(self.err(
                self.pos,
                Kind::Syntax,
                format!("the `{what}` block never ends with `end`"),
            ))
        }
    }

    fn stmt(&mut self) -> Result<St> {
        let at = self.here();
        let w = self.word().map(str::to_string);
        let k = match w.as_deref() {
            Some("if") => {
                self.bump();
                let mut arms = Vec::new();
                let c = self.expr()?;
                arms.push((c, self.block(&["elseif", "else", "end"])?));
                let mut els = None;
                loop {
                    match self.word() {
                        Some("elseif") => {
                            self.bump();
                            let c = self.expr()?;
                            arms.push((c, self.block(&["elseif", "else", "end"])?));
                        }
                        Some("else") => {
                            self.bump();
                            els = Some(self.block(&["end"])?);
                        }
                        _ => break,
                    }
                }
                self.end_block("if")?;
                Sk::If { arms, els }
            }
            Some("for") => {
                self.bump();
                let paren = self.eat(&T::LParen);
                let T::Id(var) = self.peek().clone() else {
                    return Err(self.err(self.pos, Kind::Syntax, "expected the loop variable"));
                };
                self.bump();
                self.expect(&T::Assign, "`=` after the loop variable")?;
                let range = self.expr()?;
                if paren {
                    self.expect(&T::RParen, "`)`")?;
                }
                let body = self.block(&["end"])?;
                self.end_block("for")?;
                Sk::For { var, range, body }
            }
            Some("while") => {
                self.bump();
                let cond = self.expr()?;
                let body = self.block(&["end"])?;
                self.end_block("while")?;
                Sk::While { cond, body }
            }
            Some("break") => {
                self.bump();
                Sk::Break
            }
            Some("continue") => {
                self.bump();
                Sk::Continue
            }
            Some("return") => {
                self.bump();
                Sk::Return
            }
            Some(
                word @ ("switch" | "try" | "catch" | "parfor" | "spmd" | "global" | "persistent"
                | "classdef" | "arguments" | "case" | "otherwise"),
            ) => {
                return Err(self.err(
                    self.pos,
                    Kind::Unsupported,
                    format!("`{word}` is not translated"),
                ));
            }
            Some("function") => {
                return Err(self.err(
                    self.pos,
                    Kind::Unsupported,
                    "a nested function is not translated; write it as a local function after the \
                     main one",
                ));
            }
            Some("end" | "else" | "elseif") => {
                return Err(self.err(
                    self.pos,
                    Kind::Syntax,
                    format!("`{}` has no block to close", w.as_deref().unwrap_or("end")),
                ));
            }
            _ => self.simple()?,
        };
        if !matches!(self.peek(), T::Semi | T::Comma | T::Newline | T::Eof)
            && !matches!(self.word(), Some("end" | "else" | "elseif" | "function"))
            && !matches!(k, Sk::If { .. } | Sk::For { .. } | Sk::While { .. })
        {
            return Err(self.err(self.pos, Kind::Syntax, "expected the end of the statement"));
        }
        Ok(St { k, at })
    }

    /// An assignment or an expression.
    fn simple(&mut self) -> Result<Sk> {
        if matches!(self.peek(), T::LBrack)
            && let Some(close) = self.matching_bracket()
            && matches!(self.toks[close + 1].t, T::Assign)
        {
            self.bump(); // [
            let mut lhs = Vec::new();
            loop {
                let at = self.here();
                match self.peek().clone() {
                    T::Id(n) => {
                        self.bump();
                        lhs.push(Lhs {
                            name: Some(n),
                            idx: None,
                            at,
                        });
                    }
                    T::Not => {
                        self.bump();
                        lhs.push(Lhs {
                            name: None,
                            idx: None,
                            at,
                        });
                    }
                    T::Comma => {
                        self.bump();
                    }
                    T::RBrack => {
                        self.bump();
                        break;
                    }
                    _ => {
                        return Err(self.err(
                            self.pos,
                            Kind::Unsupported,
                            "only plain names and `~` can receive the outputs of a call",
                        ));
                    }
                }
            }
            self.expect(&T::Assign, "`=`")?;
            let rhs = self.expr()?;
            return Ok(Sk::Assign { lhs, rhs });
        }
        let e = self.expr()?;
        if matches!(self.peek(), T::Assign) {
            let at = e.at;
            let lhs = match e.k {
                Ek::Name(n) => Lhs {
                    name: Some(n),
                    idx: None,
                    at,
                },
                Ek::Index(base, args) => match base.k {
                    Ek::Name(n) => Lhs {
                        name: Some(n),
                        idx: Some(args),
                        at,
                    },
                    _ => {
                        return Err(self.err(
                            self.pos,
                            Kind::Unsupported,
                            "this assignment target is not translated",
                        ));
                    }
                },
                _ => {
                    return Err(self.err(self.pos, Kind::Syntax, "the left of `=` is not a name"));
                }
            };
            self.bump();
            let rhs = self.expr()?;
            return Ok(Sk::Assign {
                lhs: vec![lhs],
                rhs,
            });
        }
        Ok(Sk::Expr(e))
    }

    /// The index of the `]` that closes the `[` at the cursor.
    fn matching_bracket(&self) -> Option<usize> {
        let mut depth = 0i32;
        for (i, t) in self.toks.iter().enumerate().skip(self.pos) {
            match t.t {
                T::LBrack | T::LParen => depth += 1,
                T::RBrack | T::RParen => {
                    depth -= 1;
                    if depth == 0 {
                        return Some(i);
                    }
                }
                T::Eof => return None,
                _ => {}
            }
        }
        None
    }

    // ---- expressions ---------------------------------------------------------------------

    /// One expression. It does not count a nesting level itself: every construct that nests
    /// (a bracket, a call, a sign, a matrix, a handle) counts its own, so one level costs one,
    /// as in 1.0.0.
    pub fn expr(&mut self) -> Result<Ex> {
        self.oror()
    }

    fn binary(&self, op: Bi, a: Ex, b: Ex) -> Result<Ex> {
        let at = a.at;
        let depth = 1 + a.depth.max(b.depth);
        if depth > MAX_AST_DEPTH {
            return Err(self.err(
                self.pos,
                Kind::TooLarge,
                "an expression is nested too deeply",
            ));
        }
        Ok(Ex {
            k: Ek::Bin(op, Box::new(a), Box::new(b)),
            at,
            depth,
        })
    }

    fn oror(&mut self) -> Result<Ex> {
        let mut l = self.andand()?;
        while self.eat(&T::OrOr) {
            let r = self.andand()?;
            l = self.binary(Bi::OrOr, l, r)?;
        }
        Ok(l)
    }

    fn andand(&mut self) -> Result<Ex> {
        let mut l = self.or()?;
        while self.eat(&T::AndAnd) {
            let r = self.or()?;
            l = self.binary(Bi::AndAnd, l, r)?;
        }
        Ok(l)
    }

    fn or(&mut self) -> Result<Ex> {
        let mut l = self.and()?;
        while self.eat(&T::Or) {
            let r = self.and()?;
            l = self.binary(Bi::Or, l, r)?;
        }
        Ok(l)
    }

    fn and(&mut self) -> Result<Ex> {
        let mut l = self.compare()?;
        while self.eat(&T::And) {
            let r = self.compare()?;
            l = self.binary(Bi::And, l, r)?;
        }
        Ok(l)
    }

    fn compare(&mut self) -> Result<Ex> {
        let mut l = self.range()?;
        loop {
            let op = match self.peek() {
                T::Lt => Bi::Lt,
                T::Le => Bi::Le,
                T::Gt => Bi::Gt,
                T::Ge => Bi::Ge,
                T::EqEq => Bi::Eq,
                T::Ne => Bi::Ne,
                _ => return Ok(l),
            };
            self.bump();
            let r = self.range()?;
            l = self.binary(op, l, r)?;
        }
    }

    fn range(&mut self) -> Result<Ex> {
        let a = self.additive()?;
        if !matches!(self.peek(), T::Colon) || self.colon_ends_index() {
            return Ok(a);
        }
        let at = a.at;
        self.bump();
        let b = self.additive()?;
        let (step, hi) = if matches!(self.peek(), T::Colon) && !self.colon_ends_index() {
            self.bump();
            let c = self.additive()?;
            (Some(Box::new(b)), c)
        } else {
            (None, b)
        };
        let depth = 1 + a
            .depth
            .max(hi.depth)
            .max(step.as_ref().map_or(0, |s| s.depth));
        Ok(Ex {
            k: Ek::Range(Box::new(a), step, Box::new(hi)),
            at,
            depth,
        })
    }

    /// A `:` right before `,` or `)` is a whole-dimension index, not a range.
    fn colon_ends_index(&self) -> bool {
        matches!(self.peek_at(1), T::Comma | T::RParen)
    }

    /// True when the `+` or `-` at the cursor starts a new matrix element: a blank before it and
    /// none after, as in `[a -b]`.
    fn splits_matrix(&self) -> bool {
        self.mat && self.toks[self.pos].ws && !self.toks.get(self.pos + 1).is_some_and(|t| t.ws)
    }

    fn additive(&mut self) -> Result<Ex> {
        let mut l = self.term()?;
        loop {
            let op = match self.peek() {
                T::Plus => Bi::Add,
                T::Minus => Bi::Sub,
                _ => return Ok(l),
            };
            if self.splits_matrix() {
                return Err(self.err(
                    self.pos,
                    Kind::Unsupported,
                    "a blank before a sign inside `[...]` can mean a new element; \
                     separate the elements with `;`",
                ));
            }
            self.bump();
            let r = self.term()?;
            l = self.binary(op, l, r)?;
        }
    }

    fn term(&mut self) -> Result<Ex> {
        let mut l = self.unary()?;
        loop {
            let op = match self.peek() {
                T::Star => Bi::Mul,
                T::Slash => Bi::Div,
                T::Backslash => Bi::LDiv,
                T::DotStar => Bi::EMul,
                T::DotSlash => Bi::EDiv,
                _ => return Ok(l),
            };
            self.bump();
            let r = self.unary()?;
            l = self.binary(op, l, r)?;
        }
    }

    fn unary(&mut self) -> Result<Ex> {
        let at = self.here();
        let op = match self.peek() {
            T::Minus => Un::Neg,
            T::Plus => Un::Pos,
            T::Not => Un::Not,
            _ => return self.power(),
        };
        self.bump();
        self.enter()?;
        let e = self.unary();
        self.leave();
        let e = e?;
        let depth = 1 + e.depth;
        Ok(Ex {
            k: Ek::Un(op, Box::new(e)),
            at,
            depth,
        })
    }

    fn power(&mut self) -> Result<Ex> {
        let mut base = self.postfix()?;
        loop {
            let op = match self.peek() {
                T::Caret => Bi::Pow,
                T::DotCaret => Bi::EPow,
                _ => return Ok(base),
            };
            self.bump();
            let r = self.power_operand()?;
            base = self.binary(op, base, r)?;
        }
    }

    /// The operand of `^`: prefix signs, then one value with its transposes, and no further `^`.
    fn power_operand(&mut self) -> Result<Ex> {
        let at = self.here();
        let op = match self.peek() {
            T::Minus => Un::Neg,
            T::Plus => Un::Pos,
            T::Not => Un::Not,
            _ => return self.postfix(),
        };
        self.bump();
        self.enter()?;
        let e = self.power_operand();
        self.leave();
        let e = e?;
        let depth = 1 + e.depth;
        Ok(Ex {
            k: Ek::Un(op, Box::new(e)),
            at,
            depth,
        })
    }

    fn postfix(&mut self) -> Result<Ex> {
        let mut e = self.primary()?;
        loop {
            match self.peek() {
                T::LParen if !(self.mat && self.toks[self.pos].ws) => {
                    self.bump();
                    self.enter()?;
                    let saved = std::mem::replace(&mut self.mat, false);
                    self.idx += 1;
                    let args = self.args();
                    self.idx -= 1;
                    self.mat = saved;
                    self.leave();
                    let args = args?;
                    let at = e.at;
                    let depth = 1 + e.depth.max(args.iter().map(|a| a.depth).max().unwrap_or(0));
                    if depth > MAX_AST_DEPTH {
                        return Err(self.err(
                            self.pos,
                            Kind::TooLarge,
                            "an expression is nested too deeply",
                        ));
                    }
                    e = Ex {
                        k: Ek::Index(Box::new(e), args),
                        at,
                        depth,
                    };
                }
                T::Quote => {
                    // A run of transposes is read by parity, as 1.0.0 did for any length: two
                    // transposes give the value back, so a long run is not a deep expression.
                    let mut quotes = 0usize;
                    while matches!(self.peek(), T::Quote) {
                        self.bump();
                        quotes += 1;
                    }
                    if quotes.is_multiple_of(2) {
                        continue;
                    }
                    let at = e.at;
                    let depth = e.depth + 1;
                    if depth > MAX_AST_DEPTH {
                        return Err(self.err(
                            self.pos,
                            Kind::TooLarge,
                            "an expression is nested too deeply",
                        ));
                    }
                    e = Ex {
                        k: Ek::Post(Box::new(e)),
                        at,
                        depth,
                    };
                }
                _ => return Ok(e),
            }
        }
    }

    /// The arguments of a call or index, up to and including the closing `)`.
    fn args(&mut self) -> Result<Vec<Ex>> {
        let mut args = Vec::new();
        if self.eat(&T::RParen) {
            return Ok(args);
        }
        loop {
            if matches!(self.peek(), T::Colon) && self.colon_ends_index() {
                let at = self.here();
                self.bump();
                args.push(Ex {
                    k: Ek::Colon,
                    at,
                    depth: 1,
                });
            } else {
                args.push(self.expr()?);
            }
            if self.eat(&T::RParen) {
                return Ok(args);
            }
            self.expect(&T::Comma, "`,` or `)`")?;
        }
    }

    fn primary(&mut self) -> Result<Ex> {
        let at = self.here();
        match self.peek().clone() {
            T::Num(v) => {
                self.bump();
                self.ex(Ek::Num(v), at, &[])
            }
            T::LParen => {
                self.bump();
                self.enter()?;
                let saved = std::mem::replace(&mut self.mat, false);
                let e = self.expr();
                self.mat = saved;
                self.leave();
                let e = e?;
                self.expect(&T::RParen, "`)`")?;
                Ok(e)
            }
            T::LBrack => self.matrix(),
            T::At => {
                let a = self.anon_or_ref()?;
                Ok(a)
            }
            T::Id(name) => {
                self.bump();
                if name == "end" {
                    if self.idx > 0 {
                        return self.ex(Ek::End, at, &[]);
                    }
                    return Err(self.err(
                        self.pos - 1,
                        Kind::Unsupported,
                        "`end` is a value only inside an index such as `y(end)`",
                    ));
                }
                self.ex(Ek::Name(name), at, &[])
            }
            T::Eof | T::Newline | T::Semi => {
                Err(self.err(self.pos, Kind::Syntax, "the expression ends too early"))
            }
            _ => Err(self.err(self.pos, Kind::Syntax, "expected a value")),
        }
    }

    fn matrix(&mut self) -> Result<Ex> {
        let at = self.here();
        self.enter()?;
        self.bump(); // [
        let saved = std::mem::replace(&mut self.mat, true);
        let mut rows: Vec<Vec<Ex>> = Vec::new();
        let mut cur: Vec<Ex> = Vec::new();
        let mut depth = 0u32;
        loop {
            match self.peek() {
                T::RBrack => {
                    self.bump();
                    break;
                }
                T::Semi | T::Newline => {
                    self.bump();
                    if !cur.is_empty() {
                        rows.push(std::mem::take(&mut cur));
                    }
                }
                T::Comma => {
                    self.bump();
                }
                T::Eof => {
                    self.mat = saved;
                    return Err(self.err(self.pos, Kind::Syntax, "a `[` is never closed"));
                }
                _ => {
                    let e = match self.expr() {
                        Ok(e) => e,
                        Err(err) => {
                            self.mat = saved;
                            return Err(err);
                        }
                    };
                    depth = depth.max(e.depth);
                    cur.push(e);
                }
            }
        }
        self.mat = saved;
        self.leave();
        if !cur.is_empty() {
            rows.push(cur);
        }
        self.ex(Ek::Matrix(rows), at, &[]).map(|mut e| {
            e.depth = depth + 1;
            e
        })
    }

    fn anon_or_ref(&mut self) -> Result<Ex> {
        let at = self.here();
        if let T::Id(n) = self.peek_at(1).clone() {
            self.bump();
            self.bump();
            return self.ex(Ek::FuncRef(n), at, &[]);
        }
        let a = self.anon()?;
        let depth = a.body.depth + 1;
        Ok(Ex {
            k: Ek::Anon(a),
            at,
            depth,
        })
    }

    /// `@(a, b) body`.
    fn anon(&mut self) -> Result<Rc<Anon>> {
        let at = self.bump(); // @
        let at = self.toks[at].at;
        if !matches!(self.peek(), T::LParen) {
            return Err(self.err(
                self.pos,
                Kind::Unsupported,
                "a handle to a named function is not translated; use the function file instead",
            ));
        }
        self.bump();
        let mut params = Vec::new();
        if !self.eat(&T::RParen) {
            loop {
                match self.peek().clone() {
                    T::Id(n) => {
                        self.bump();
                        params.push(Some(n));
                    }
                    T::Not => {
                        self.bump();
                        params.push(None);
                    }
                    _ => return Err(self.err(self.pos, Kind::Syntax, "expected an argument name")),
                }
                if self.eat(&T::RParen) {
                    break;
                }
                self.expect(&T::Comma, "`,` or `)`")?;
            }
        }
        let saved = (std::mem::replace(&mut self.mat, false), self.idx);
        self.idx = 0;
        self.enter()?;
        let body = self.expr();
        self.leave();
        self.mat = saved.0;
        self.idx = saved.1;
        Ok(Rc::new(Anon {
            params,
            body: body?,
            at,
        }))
    }
}
