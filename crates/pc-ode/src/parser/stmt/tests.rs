use super::*;
use crate::ast::{BinaryOp as B, DUMMY_SPAN, Expr, IndexOp};
use crate::diag::CODES;
use crate::diag::Severity;
use crate::lexer::{BACKSLASH_COMMENT, BACKSLASH_TEXT, STRAY_CHARACTER};
use crate::parser::expr::UNCLOSED_DELIMITER;

const F: FileId = FileId(0);

fn parse_all(text: &str) -> (Model, Vec<Diagnostic>) {
    parse(text, F)
}

fn codes(text: &str) -> Vec<Code> {
    parse_all(text).1.iter().map(|d| d.code).collect()
}

/// The statements of `text`, without spans.
fn stmts(text: &str) -> Vec<Stmt> {
    parse_all(text).0.strip_spans().statements
}

/// The statement kinds of `text`, which must parse with no diagnostic.
fn clean(text: &str) -> Vec<StmtKind> {
    let (model, diags) = parse_all(text);
    assert!(diags.is_empty(), "{text:?}: {diags:#?}");
    model
        .strip_spans()
        .statements
        .into_iter()
        .map(|s| s.kind)
        .collect()
}

/// The one statement kind of `text`, which must parse cleanly.
fn clean_one(text: &str) -> StmtKind {
    let kinds = clean(text);
    assert_eq!(kinds.len(), 1, "{text:?}: {kinds:#?}");
    kinds.into_iter().next().unwrap()
}

fn one(text: &str) -> Diagnostic {
    let (_, diags) = parse_all(text);
    assert_eq!(diags.len(), 1, "{text:?}: {diags:#?}");
    diags.into_iter().next().unwrap()
}

fn sp(start: usize, end: usize) -> Span {
    Span::new(F, start, end)
}

/// The byte range of the first `needle` in `text`.
fn at(text: &str, needle: &str) -> (usize, usize) {
    let start = text.find(needle).unwrap_or_else(|| panic!("{needle:?}"));
    (start, start + needle.len())
}

/// Checks code, severity, span and fix-it of the one diagnostic of `text`.
fn check_one(text: &str, code: Code, span: (usize, usize), fix: Option<((usize, usize), &str)>) {
    let d = one(text);
    assert_eq!(d.code, code, "{text:?}: {d:#?}");
    let severity = CODES.iter().find(|(c, _, _)| *c == code).unwrap().1;
    assert_eq!(d.severity, severity, "{text:?}");
    assert_eq!(d.span, sp(span.0, span.1), "{text:?}: {d:#?}");
    let fix = fix.map(|((s, e), r)| FixIt {
        span: sp(s, e),
        replacement: r.to_string(),
    });
    assert_eq!(d.fix_it, fix, "{text:?}: {d:#?}");
    assert!(d.message.len() <= 340, "{text:?}: {}", d.message);
}

fn ident(text: &str) -> Ident {
    Ident::new(text, &text.to_ascii_lowercase(), None, DUMMY_SPAN)
}

fn indexed(text: &str, index: Index) -> Ident {
    let mut id = ident(text);
    id.index = Some(Box::new(index));
    id
}

fn ident_j(text: &str) -> Ident {
    indexed(
        text,
        Index::Var {
            op: IndexOp::None,
            n: 0,
            span: DUMMY_SPAN,
        },
    )
}

fn n(text: &str) -> Expr {
    Expr::Num {
        value: text.parse().unwrap(),
        text: text.into(),
        span: DUMMY_SPAN,
    }
}

fn v(text: &str) -> Expr {
    Expr::Name(ident(text))
}

fn neg(e: Expr) -> Expr {
    Expr::Unary {
        op: crate::ast::UnaryOp::Neg,
        operand: Box::new(e),
        span: DUMMY_SPAN,
    }
}

fn bin(op: B, lhs: Expr, rhs: Expr) -> Expr {
    Expr::Binary {
        op,
        lhs: Box::new(lhs),
        rhs: Box::new(rhs),
        implicit: false,
        span: DUMMY_SPAN,
    }
}

fn num(text: &str) -> Value {
    Value::Num {
        value: text.parse().unwrap(),
        text: text.into(),
        span: DUMMY_SPAN,
    }
}

fn entry(name: &str, value: Option<Value>) -> Entry {
    Entry {
        name: ident(name),
        value,
        span: DUMMY_SPAN,
    }
}

fn raw(name: &str, value: &str) -> RawAssign {
    RawAssign {
        name: ident(name),
        value: value.to_string(),
        value_span: DUMMY_SPAN,
        span: DUMMY_SPAN,
        spaced: false,
    }
}

fn comment(text: &str) -> Comment {
    Comment {
        text: text.to_string(),
        span: DUMMY_SPAN,
    }
}

fn row(entries: Vec<Expr>) -> MarkovRow {
    MarkovRow {
        entries,
        comment: None,
        span: DUMMY_SPAN,
    }
}

fn unsupported(family: Unsupported, text: &str) -> StmtKind {
    StmtKind::Unsupported {
        family,
        text: text.to_string(),
    }
}

/// The kinds of `text`, ignoring diagnostics.
fn kinds(text: &str) -> Vec<StmtKind> {
    stmts(text).into_iter().map(|s| s.kind).collect()
}

// ---------------------------------------------------------------------------
// Statement forms.

#[test]
fn formulas() {
    assert_eq!(
        clean_one("x'=-x"),
        StmtKind::Ode {
            name: ident("x"),
            form: OdeForm::Prime,
            rhs: Box::new(neg(v("x"))),
        }
    );
    assert_eq!(
        clean_one("dx/dt = -x"),
        StmtKind::Ode {
            name: ident("x"),
            form: OdeForm::Ddt,
            rhs: Box::new(neg(v("x"))),
        }
    );
    assert_eq!(
        clean_one("x(t+1)=a*x"),
        StmtKind::Map {
            name: ident("x"),
            rhs: Box::new(bin(B::Mul, v("a"), v("x"))),
        }
    );
    assert_eq!(
        clean_one("x(0)=0.5"),
        StmtKind::InitValue {
            name: ident("x"),
            value: Box::new(num("0.5")),
        }
    );
    assert_eq!(
        clean_one("!c=a*2"),
        StmtKind::Derived {
            name: ident("c"),
            rhs: Box::new(bin(B::Mul, v("a"), n("2"))),
        }
    );
    assert_eq!(
        clean_one("w=a+1"),
        StmtKind::Fixed {
            name: ident("w"),
            rhs: Box::new(bin(B::Add, v("a"), n("1"))),
        }
    );
    assert_eq!(
        clean_one("f(u,v)=u+v"),
        StmtKind::Function {
            name: ident("f"),
            params: vec![ident("u"), ident("v")],
            rhs: Box::new(bin(B::Add, v("u"), v("v"))),
        }
    );
}

#[test]
fn ddt_needs_a_letter_after_d_and_no_j_index() {
    // `d2/dt=1` is not a d/dt form: `d2` is a name and `/` is not a left side.
    assert_eq!(codes("d2/dt=1"), vec![UNRECOGNIZED_STATEMENT]);
    // `dx[j]/dt` is not a d/dt form either (only a constant `[n]` is read).
    assert_eq!(codes("dx[j]/dt=1"), vec![UNRECOGNIZED_STATEMENT]);
}

#[test]
fn keyword_letter_names_are_formulas() {
    let fixed = |name: &str, value: &str| StmtKind::Fixed {
        name: ident(name),
        rhs: Box::new(n(value)),
    };
    assert_eq!(
        clean_one("p'=1"),
        StmtKind::Ode {
            name: ident("p"),
            form: OdeForm::Prime,
            rhs: Box::new(n("1")),
        }
    );
    assert_eq!(clean_one("a=1"), fixed("a", "1"));
    assert_eq!(clean_one("d=3"), fixed("d", "3"));
    assert_eq!(clean_one("p=5"), fixed("p", "5"));
    assert_eq!(clean_one("p = 5"), fixed("p", "5"));
    assert_eq!(clean_one("w = 1"), fixed("w", "1"));
    assert_eq!(clean_one("par = 1"), fixed("par", "1"));
    assert_eq!(
        clean_one("t(0)=1"),
        StmtKind::InitValue {
            name: ident("t"),
            value: Box::new(num("1")),
        }
    );
}

#[test]
fn every_keyword_abbreviation() {
    let par = StmtKind::Par {
        entries: vec![entry("a", Some(num("1")))],
    };
    for word in ["p", "par", "param", "pzz", "PAR"] {
        assert_eq!(clean_one(&format!("{word} a=1")), par, "{word}");
    }
    let init = StmtKind::Init {
        entries: vec![entry("x", Some(num("1")))],
    };
    for word in ["i", "init", "ic"] {
        assert_eq!(clean_one(&format!("{word} x=1")), init, "{word}");
    }
    let aux = StmtKind::Aux {
        name: ident("e"),
        rhs: Box::new(v("x")),
    };
    for word in ["a", "aux", "ax"] {
        assert_eq!(clean_one(&format!("{word} e=x")), aux, "{word}");
    }
    let wiener = StmtKind::Wiener {
        names: vec![ident("w1")],
    };
    for word in ["w", "wiener"] {
        assert_eq!(clean_one(&format!("{word} w1")), wiener, "{word}");
    }
    for word in ["t", "table", "tab"] {
        assert!(matches!(
            clean_one(&format!("{word} f % 2 0 1 t")),
            StmtKind::Table { .. }
        ));
    }
    for word in ["g", "global"] {
        assert!(matches!(
            clean_one(&format!("{word} 1 x {{x=0}}")),
            StmtKind::Global { .. }
        ));
    }
    for word in ["m", "markov"] {
        assert!(matches!(
            clean_one(&format!("{word} z 1\n{{0}}")),
            StmtKind::Markov { .. }
        ));
    }
    for word in ["d", "done"] {
        assert_eq!(
            clean(&format!("x'=1\n{word}")).last(),
            Some(&StmtKind::Done)
        );
    }
    for word in ["b", "bndry"] {
        assert_eq!(
            kinds(&format!("{word} x-1")),
            vec![unsupported(Unsupported::Boundary, &format!("{word} x-1"))]
        );
    }
    // `number` takes only its first letter, like the nine declarations
    // (measured on XPPAUT 8.2.2: `n`, `nu`, `num`, `numbers`, `numx`, `nx` and
    // `nuxx` all declare a constant; probes `number-n` and `number-num`).
    let number = StmtKind::Number {
        entries: vec![entry("c", Some(num("3")))],
    };
    for word in ["n", "nu", "num", "number", "numbers", "numx", "nx", "NUM"] {
        assert_eq!(clean_one(&format!("{word} c=3")), number, "{word}");
    }
    // A name that starts with `n` is still a name before `=` or `(`.
    assert!(matches!(clean_one("n=1"), StmtKind::Fixed { .. }));
    assert!(matches!(clean_one("num=1"), StmtKind::Fixed { .. }));
    assert!(matches!(clean_one("nf(x)=x"), StmtKind::Function { .. }));
    // The other full-spelling words do not abbreviate.
    assert_eq!(codes("se f {a=1}"), vec![UNRECOGNIZED_STATEMENT]);
}

#[test]
fn entry_lists() {
    assert_eq!(
        clean_one("par a=1, b=-2  c=1e-3,d=[j]"),
        StmtKind::Par {
            entries: vec![
                entry("a", Some(num("1"))),
                entry("b", Some(num("-2"))),
                entry("c", Some(num("1e-3"))),
                entry(
                    "d",
                    Some(Value::Index(Index::Var {
                        op: IndexOp::None,
                        n: 0,
                        span: DUMMY_SPAN
                    }))
                ),
            ],
        }
    );
    // `par` allows a bare name (a parameter with value 0).
    assert_eq!(
        clean_one("par a, b=2"),
        StmtKind::Par {
            entries: vec![entry("a", None), entry("b", Some(num("2")))],
        }
    );
    assert_eq!(
        clean_one("number c=3,e=2.5"),
        StmtKind::Number {
            entries: vec![entry("c", Some(num("3"))), entry("e", Some(num("2.5")))],
        }
    );
    assert_eq!(
        clean_one("init x=1 y=2"),
        StmtKind::Init {
            entries: vec![entry("x", Some(num("1"))), entry("y", Some(num("2")))],
        }
    );
    assert_eq!(
        clean_one("par x[1..2]=1"),
        StmtKind::Par {
            entries: vec![Entry {
                name: indexed(
                    "x",
                    Index::Range {
                        start: 1,
                        end: 2,
                        span: DUMMY_SPAN
                    }
                ),
                value: Some(num("1")),
                span: DUMMY_SPAN,
            }],
        }
    );
}

#[test]
fn literal_values_keep_their_text() {
    let StmtKind::Par { entries } = clean_one("par a=1.50E+2") else {
        panic!();
    };
    assert_eq!(entries[0].value, Some(num("1.50E+2")));
}

#[test]
fn trailing_comments_after_par_number_and_options_are_kept() {
    let text = "par a=1 # rate";
    let s = &parse_all(text).0.statements[0];
    assert!(parse_all(text).1.is_empty());
    assert_eq!(s.comment.as_ref().unwrap().text, "# rate");
    assert_eq!(s.comment.as_ref().unwrap().span, sp(8, 14));
    assert_eq!(s.span, sp(0, 14));
    for text in ["number c=3 # c", "@ dt=0.1 # step"] {
        let (model, diags) = parse_all(text);
        assert!(diags.is_empty(), "{text:?}: {diags:#?}");
        assert!(model.statements[0].comment.is_some(), "{text:?}");
    }
}

#[test]
fn options_and_set() {
    assert_eq!(
        clean_one("@ total=100, dt=.1 maxstor=5000,meth=stiff"),
        StmtKind::Options {
            entries: vec![
                raw("total", "100"),
                raw("dt", ".1"),
                raw("maxstor", "5000"),
                raw("meth", "stiff"),
            ],
        }
    );
    assert_eq!(
        clean_one("set fast {a=10,b=2}"),
        StmtKind::Set {
            name: ident("fast"),
            entries: vec![raw("a", "10"), raw("b", "2")],
        }
    );
    let text = "@ xp=x";
    let (model, _) = parse_all(text);
    let StmtKind::Options { entries } = &model.statements[0].kind else {
        panic!();
    };
    assert_eq!(entries[0].value_span, sp(5, 6));
    assert_eq!(entries[0].span, sp(2, 6));
}

#[test]
fn global_markov_wiener_include_comment() {
    assert_eq!(
        clean_one("global -1 x-1 {x=0; y=y+1}"),
        StmtKind::Global {
            sign: -1,
            cond: Box::new(bin(B::Sub, v("x"), n("1"))),
            assigns: vec![
                Assign {
                    name: ident("x"),
                    rhs: n("0"),
                    span: DUMMY_SPAN,
                },
                Assign {
                    name: ident("y"),
                    rhs: bin(B::Add, v("y"), n("1")),
                    span: DUMMY_SPAN,
                },
            ],
        }
    );
    for (text, sign) in [("global 0 x {x=0}", 0), ("global 1 x {x=0}", 1)] {
        assert!(matches!(clean_one(text), StmtKind::Global { sign: s, .. } if s == sign));
    }
    let text = "markov z 2\n{0} {a}\n# note\n{b} {0}\nx'=z";
    let kinds = clean(text);
    assert_eq!(
        kinds[0],
        StmtKind::Markov {
            name: ident("z"),
            states: 2,
            lines: vec![
                MarkovLine::Row(row(vec![n("0"), v("a")])),
                MarkovLine::Comment(comment("# note")),
                MarkovLine::Row(row(vec![v("b"), n("0")])),
            ],
        }
    );
    // The comment between the rows stays inside the statement.
    assert_eq!(kinds.len(), 2);
    assert!(matches!(kinds[1], StmtKind::Ode { .. }));
    let model = parse_all(text).0;
    assert_eq!(model.statements[0].span, sp(0, at(text, "{b} {0}").1));
    assert_eq!(
        clean_one("wiener w1, w2 w3"),
        StmtKind::Wiener {
            names: vec![ident("w1"), ident("w2"), ident("w3")],
        }
    );
    let text = "#include  lib/other.ode ";
    assert_eq!(
        clean_one(text),
        StmtKind::Include {
            path: "lib/other.ode".to_string(),
            path_span: DUMMY_SPAN,
        }
    );
    let StmtKind::Include { path_span, .. } = &parse_all(text).0.statements[0].kind else {
        panic!();
    };
    assert_eq!(*path_span, sp(10, 23));
    assert_eq!(
        clean_one("# just a note"),
        StmtKind::Comment(comment("# just a note"))
    );
    // `#includes` is a comment.
    assert!(matches!(clean_one("#includes"), StmtKind::Comment(_)));
}

#[test]
fn table_forms() {
    assert_eq!(
        clean_one("table f % 51 -1 1 t^2"),
        StmtKind::Table {
            name: ident("f"),
            npts: Box::new(num("51")),
            lo: Box::new(num("-1")),
            hi: Box::new(num("1")),
            rhs: Box::new(bin(B::Pow, v("t"), n("2"))),
        }
    );
    assert_eq!(
        kinds("table f data.tab"),
        vec![unsupported(Unsupported::FileTable, "table f data.tab")]
    );
}

#[test]
fn blocks() {
    let text = "%[1..3]\nx[j]'=-x[j]\n%\ny'=1";
    let kinds = clean(text);
    assert_eq!(
        kinds[0],
        StmtKind::Block {
            start: 1,
            end: 3,
            range_span: DUMMY_SPAN,
            body: vec![Stmt {
                kind: StmtKind::Ode {
                    name: ident_j("x"),
                    form: OdeForm::Prime,
                    rhs: Box::new(neg(Expr::Name(ident_j("x")))),
                },
                comment: None,
                span: DUMMY_SPAN,
                array_index: None,
                array_template: None,
            }],
        }
    );
    assert!(matches!(kinds[1], StmtKind::Ode { .. }));
    let model = parse_all(text).0;
    assert_eq!(model.statements[0].span, sp(0, 21));
    let StmtKind::Block { range_span, .. } = &model.statements[0].kind else {
        panic!();
    };
    assert_eq!(*range_span, sp(1, 7));
    // Negative bounds are kept for Task 8 to reject.
    assert!(matches!(
        clean_one("%[-1..2]\n%"),
        StmtKind::Block {
            start: -1,
            end: 2,
            ..
        }
    ));
}

#[test]
fn done_ends_the_file() {
    let text = "x'=1\ndone\n$$ not ode @ junk";
    assert_eq!(
        clean(text),
        vec![
            StmtKind::Ode {
                name: ident("x"),
                form: OdeForm::Prime,
                rhs: Box::new(n("1")),
            },
            StmtKind::Done,
        ]
    );
    assert_eq!(parse_all(text).0.statements[1].span, sp(5, 9));
}

#[test]
fn every_statement_span_covers_its_text() {
    let text = "x'=1\n  par a=1  \n@ dt=1\n!b=2\n";
    let model = parse_all(text).0;
    let spans: Vec<Span> = model.statements.iter().map(|s| s.span).collect();
    assert_eq!(spans, vec![sp(0, 4), sp(7, 14), sp(17, 23), sp(24, 28)]);
}

#[test]
fn crlf_lines() {
    assert_eq!(clean("x'=1\r\npar a=1\r\n").len(), 2);
}

// ---------------------------------------------------------------------------
// Unsupported constructs.

#[test]
fn unsupported_families() {
    let cases = [
        ("volt x=1", Unsupported::Volterra, UNSUPPORTED_VOLTERRA),
        (
            "x(t)=1+int{exp(-t)#x}",
            Unsupported::Volterra,
            UNSUPPORTED_VOLTERRA,
        ),
        (
            "u=int[1]{exp(-t)#v}",
            Unsupported::Volterra,
            UNSUPPORTED_VOLTERRA,
        ),
        (
            "aux q=int{exp(-t)#v}",
            Unsupported::Volterra,
            UNSUPPORTED_VOLTERRA,
        ),
        ("bndry x-1", Unsupported::Boundary, UNSUPPORTED_BOUNDARY),
        ("solv z=1", Unsupported::Dae, UNSUPPORTED_DAE),
        (
            "special k=conv(x,1,w,u)",
            Unsupported::Special,
            UNSUPPORTED_SPECIAL,
        ),
        ("export {x} {y}", Unsupported::Export, UNSUPPORTED_EXPORT),
        (
            "options my.opt",
            Unsupported::OptionsFile,
            UNSUPPORTED_OPTIONS_FILE,
        ),
        ("hom_bcs", Unsupported::HomBcs, UNSUPPORTED_HOM_BCS),
        (
            "table f data.tab",
            Unsupported::FileTable,
            UNSUPPORTED_FILE_TABLE,
        ),
        (
            "z=sum(0,4)of(x[i'])",
            Unsupported::SumOf,
            UNSUPPORTED_SUM_OF,
        ),
        (
            "\" {x=1} set x",
            Unsupported::ActiveComment,
            UNSUPPORTED_ACTIVE_COMMENT,
        ),
    ];
    for (text, family, code) in cases {
        assert_eq!(kinds(text), vec![unsupported(family, text)], "{text:?}");
        check_one(text, code, (0, text.len()), None);
        assert!(one(text).message.contains("not supported"), "{text:?}");
    }
    // `0=` cannot start a file, which would make it an old-style file.
    let text = "x'=1\n0=x+y-1";
    assert_eq!(kinds(text)[1], unsupported(Unsupported::Dae, "0=x+y-1"));
    check_one(text, UNSUPPORTED_DAE, (5, 12), None);
}

/// XPPAUT 8.2.2 reads any first word that starts with `so` as `solv`
/// (measured: `solve`, `sol`, `so`, `solver`, `sozz` and `SOLVE` all declare
/// an algebraic constraint; `s`, `sa` and `sz` are not keywords). The probes
/// are `references/xpp-probes/solv-*.ode`.
#[test]
fn a_backslash_then_blanks_gives_the_same_statements_as_a_plain_backslash() {
    // XPPAUT 8.2.2 (probes backslash-blanks, backslash-tab,
    // backslash-mixed-blanks) computes the same model for all of these.
    let plain = stmts("x'=1+\\\n2\npar a=1,\\\nb=2\n");
    for gap in [" ", "  ", "\t", " \t "] {
        let text = format!("x'=1+\\{gap}\n2\npar a=1,\\{gap}\nb=2\n");
        let (model, diags) = parse_all(&text);
        assert!(diags.is_empty(), "{text:?}: {diags:#?}");
        assert_eq!(model.strip_spans().statements, plain, "{text:?}");
    }
    // Other text after the backslash is dropped with a warning, and the next
    // line is joined, as in XPPAUT 8.2.2 (probe backslash-text).
    assert_eq!(codes("x'=1+\\ 2\n3\n"), vec![BACKSLASH_TEXT]);
    assert_eq!(stmts("x'=1+\\ 2\n3\n"), stmts("x'=1+3\n"));
}

#[test]
fn a_backslash_warning_is_not_an_error() {
    for text in ["x'=1+\\ 2\n3\n", "x'=1\n# c \\\ny'=2\n"] {
        let diags = parse_all(text).1;
        assert_eq!(diags.len(), 1, "{text:?}");
        assert_eq!(diags[0].severity, Severity::Warning, "{text:?}");
    }
}

#[test]
fn a_backslash_warning_survives_inside_raw_text() {
    // XPPAUT drops the text in every kind of line, so the warning stays
    // where the lexer's other diagnostics are dropped: an `@` value, an
    // unsupported statement, a `set` value and an active comment.
    for text in [
        "@ total=10,\\ dt=1\nmaxstor=5\n",
        "bndry x\\ y\nz\n",
        "x'=1\nset a {x=1,\\ y=2\nz=3}\n",
        "x'=1\n\"note\\ here\ny'=1\n",
        "x'=1\n# c \\\n@ total=5\n",
    ] {
        let codes = codes(text);
        assert!(
            codes.contains(&BACKSLASH_TEXT) || codes.contains(&BACKSLASH_COMMENT),
            "{text:?}: {codes:?}"
        );
    }
}

#[test]
fn a_backslash_warning_is_dropped_where_nothing_is_read() {
    // After `done` and in an old-style file the text is not read at all.
    for text in ["x'=1\ndone\ny'=2 \\ zz\n3\n", "x'=1\ndone\n# c \\\ny'=2\n"] {
        assert!(codes(text).is_empty(), "{text:?}");
    }
    assert_eq!(codes("1 2 3\nfoo \\ bar\nbaz\n").len(), 1);
}

#[test]
fn a_comment_that_swallows_a_statement_gives_one_warning() {
    let (model, diags) = parse_all("x'=1\n# c \\\ny'=2\nz'=3\n");
    assert_eq!(diags.len(), 1, "{diags:#?}");
    assert_eq!(diags[0].code, BACKSLASH_COMMENT);
    // `y'=2` is not in the model.
    let names: Vec<String> = model
        .statements
        .iter()
        .filter_map(|s| match &s.kind {
            StmtKind::Ode { name, .. } => Some(name.key().to_string()),
            _ => None,
        })
        .collect();
    assert_eq!(names, vec!["x", "z"]);
}

#[test]
fn the_first_line_of_a_main_file_is_exempt_but_an_included_file_is_not() {
    let text = "# note \\\ny'=2\n";
    let (model, diags) = parse_file(text, F, true);
    assert!(diags.is_empty(), "{diags:#?}");
    assert_eq!(model.statements.len(), 2);
    let (model, diags) = parse_file(text, F, false);
    assert_eq!(diags.len(), 1, "{diags:#?}");
    assert_eq!(diags[0].code, BACKSLASH_COMMENT);
    assert_eq!(model.statements.len(), 1);
}

#[test]
fn solv_is_the_first_two_letters() {
    for word in [
        "solv", "solve", "sol", "so", "solver", "sozz", "SOLVE", "So",
    ] {
        let text = format!("{word} z=1");
        assert_eq!(
            kinds(&text),
            vec![unsupported(Unsupported::Dae, &text)],
            "{text:?}"
        );
        check_one(&text, UNSUPPORTED_DAE, (0, text.len()), None);
    }
    // One letter, or another second letter, is not the keyword.
    for text in ["s z=1", "sa z=1", "sz z=1"] {
        assert_eq!(codes(text), vec![UNRECOGNIZED_STATEMENT], "{text:?}");
    }
    // A name that starts with `so` is still a name before `=` or `(`.
    assert!(matches!(clean_one("sol=1"), StmtKind::Fixed { .. }));
    assert!(matches!(
        clean_one("solve(x)=x^2"),
        StmtKind::Function { .. }
    ));
}

#[test]
fn delay_shift_and_del_shft_stay_calls() {
    assert!(matches!(
        clean_one("x'=delay(x,1)+shift(y,1)+del_shft(y,1,2)"),
        StmtKind::Ode { .. }
    ));
}

// ---------------------------------------------------------------------------
// Diagnostics, one per code.

#[test]
fn old_style_file() {
    let text = "2\nx'=1 $\n";
    check_one(text, OLD_STYLE_FILE, (0, 1), None);
    assert!(parse_all(text).0.statements.is_empty());
    let text = "\u{feff}  3 1 0\r\n";
    check_one(text, OLD_STYLE_FILE, (5, 10), None);
}

#[test]
fn unrecognized_statement() {
    check_one("+x=1", UNRECOGNIZED_STATEMENT, (0, 4), None);
    check_one("x y", UNRECOGNIZED_STATEMENT, (0, 3), None);
    check_one("x'=1\n  x y z # c\n", UNRECOGNIZED_STATEMENT, (7, 16), None);
}

#[test]
fn constant_index_on_a_left_side() {
    let two = Index::Fixed {
        n: 2,
        span: DUMMY_SPAN,
    };
    let id = |text: &str| indexed(text, two.clone());
    // `dy[2]/dt=` has the name `y[2]`, as `dy/dt=` has the name `y`.
    assert_eq!(
        clean_one("dy[2]/dt=1"),
        StmtKind::Ode {
            name: id("y"),
            form: OdeForm::Ddt,
            rhs: Box::new(n("1")),
        }
    );
    assert_eq!(
        clean_one("y[2]'=1"),
        StmtKind::Ode {
            name: id("y"),
            form: OdeForm::Prime,
            rhs: Box::new(n("1")),
        }
    );
    assert_eq!(
        clean_one("f[3]=1"),
        StmtKind::Fixed {
            name: indexed(
                "f",
                Index::Fixed {
                    n: 3,
                    span: DUMMY_SPAN
                }
            ),
            rhs: Box::new(n("1")),
        }
    );
    // A function name takes the index, too.
    assert_eq!(clean("g[2](u)=u*2").len(), 1);
    // The name part of `dy[2]/dt` spans `y[2]`.
    let (model, _) = parse_all("dy[2]/dt=1");
    let StmtKind::Ode { name, .. } = &model.statements[0].kind else {
        panic!("not an ODE");
    };
    assert_eq!(name.span, sp(1, 5));
    // Other index forms are not read on `dx/dt=`.
    assert_eq!(codes("dy[j]/dt=1"), vec![UNRECOGNIZED_STATEMENT]);
    assert_eq!(clean("dy[1..2]/dt=1").len(), 1);
}

#[test]
fn malformed_statements() {
    check_one("par", MALFORMED_STATEMENT, (3, 3), None);
    check_one("init x", MALFORMED_STATEMENT, (5, 6), None);
    check_one("aux 3=1", MALFORMED_STATEMENT, (4, 5), None);
    check_one("x' 1", MALFORMED_STATEMENT, (3, 4), None);
    check_one("x(0) 1", MALFORMED_STATEMENT, (5, 6), None);
    check_one("f(1)=2", MALFORMED_STATEMENT, (1, 2), None);
    // A function needs at least one parameter (PhaseCont choice).
    check_one("g()=1", MALFORMED_STATEMENT, (1, 2), None);
    check_one("f[j](u)=u", MALFORMED_STATEMENT, (1, 4), None);
    check_one("global 2 x {x=0}", MALFORMED_STATEMENT, (7, 8), None);
    check_one("global 1 x {x=0", MALFORMED_STATEMENT, (11, 12), None);
    check_one("set s a=1", MALFORMED_STATEMENT, (6, 7), None);
    check_one("set s {a=1", MALFORMED_STATEMENT, (6, 7), None);
    check_one("@", DROPPED_ENTRY, (1, 1), None);
    check_one("@ dt", DROPPED_ENTRY, (2, 4), None);
    check_one("#include", MALFORMED_STATEMENT, (0, 8), None);
    check_one("wiener", MALFORMED_STATEMENT, (6, 6), None);
    check_one("table f", MALFORMED_STATEMENT, (7, 7), None);
    check_one("markov z", MALFORMED_STATEMENT, (8, 8), None);
    check_one("markov z 0", MALFORMED_STATEMENT, (9, 10), None);
    let text = "markov z 1 extra words\n{0}";
    check_one(text, MALFORMED_STATEMENT, (11, 22), Some(((10, 22), "")));
    assert!(matches!(kinds(text)[0], StmtKind::Markov { states: 1, .. }));
}

#[test]
fn trailing_text() {
    check_one("x'=1)", TRAILING_TEXT, (4, 5), None);
    check_one("x(0)=1 2", BAD_VALUE, (5, 8), None);
    check_one("global 1 x {x=0} y", TRAILING_TEXT, (17, 18), None);
}

#[test]
fn a_comment_after_a_statement_is_dropped_with_a_warning_that_keeps_its_text() {
    let text = "x'=1 # c";
    check_one(text, DROPPED_COMMENT, (5, 8), Some(((4, 8), "")));
    assert_eq!(one(text).severity, Severity::Warning);
    assert!(one(text).message.contains("`# c`"), "{}", one(text).message);
    let s = &parse_all(text).0.statements[0];
    assert!(matches!(s.kind, StmtKind::Ode { .. }));
    assert_eq!(s.comment.as_ref().unwrap().text, "# c");
    // XPPAUT 8.5.2 reads each of these as if the comment were not there.
    for text in [
        "init x=1 # c",
        "aux e=x # c",
        "f(u)=u # c",
        "x(0)=1 # c",
        "w=2 # c",
        "!b=2*a # c",
        "x(t+1)=x/2 # c",
        "wiener w # c",
        "set s {a=1} # c",
        "global 1 x {x=0} # c",
        "table h % 2 0 1 t # c",
        "init x[1..2]=1 # c",
        "x[1..2]'=-x[j] # c",
    ] {
        assert_eq!(codes(text), vec![DROPPED_COMMENT], "{text:?}");
        let with = kinds(text);
        let without = kinds(text.split(" #").next().unwrap());
        assert_eq!(with, without, "{text:?}");
    }
    check_one(
        "%[1..2] # c\n%",
        DROPPED_COMMENT,
        (8, 11),
        Some(((7, 11), "")),
    );
}

#[test]
fn a_comment_on_an_array_line_of_initial_values_is_an_error() {
    // XPPAUT 8.5.2 reads each initial value of such a line as 0.
    for text in ["x[1..2](0)=1 # c", "x[1..2](0)=[j]#", "x[1..1](0)=1 # c"] {
        let d = one(text);
        assert_eq!(d.code, TRAILING_COMMENT, "{text:?}");
        assert_eq!(d.severity, Severity::Error, "{text:?}");
        assert!(d.message.contains("XPPAUT 8.5.2"), "{}", d.message);
        assert!(d.message.contains("as 0"), "{}", d.message);
    }
}

#[test]
fn bad_values() {
    check_one("par a=x", BAD_VALUE, (6, 7), None);
    check_one("par a=2*3, b=1", BAD_VALUE, (6, 9), None);
    check_one("par a=", BAD_VALUE, (6, 6), None);
    check_one("x(0)=1+y", BAD_VALUE, (5, 8), None);
    check_one("par a=[1..2]", BAD_VALUE, (6, 12), None);
    check_one("par a=-x", BAD_VALUE, (6, 8), None);
    check_one("table f % 2.5 0 1 t", BAD_VALUE, (10, 13), None);
    check_one("table f % 0 0 1 t", BAD_VALUE, (10, 11), None);
    let StmtKind::Par { entries } = &kinds("par a=x, b=1")[0] else {
        panic!();
    };
    assert_eq!(entries[0].value, Some(Value::Error { span: DUMMY_SPAN }));
    assert_eq!(entries[1].value, Some(num("1")));
}

#[test]
fn unknown_option() {
    check_one("@ dt=1, nosuch=3", UNKNOWN_OPTION, (8, 14), None);
    assert!(codes("@ XP=x, xp2=y, s1=a, epsl=1e-5, NEWT_TOL=1e-6").is_empty());
}

#[test]
fn spaced_option() {
    check_one(
        "@ total = 100",
        SPACED_OPTION,
        (7, 10),
        Some(((7, 10), "=")),
    );
    check_one("@ total =100", SPACED_OPTION, (7, 9), Some(((7, 9), "=")));
    check_one("@ total= 100", SPACED_OPTION, (7, 9), Some(((7, 9), "=")));
    let StmtKind::Options { entries } = &kinds("@ total = 100")[0] else {
        panic!();
    };
    assert_eq!(entries[0].value, "100");
}

#[test]
fn markov_rows() {
    let text = "markov z 2\n{0} {1}\nx'=1";
    check_one(text, MARKOV_ROWS, (7, 8), None);
    // The line after the short chain is still parsed.
    assert!(matches!(kinds(text)[1], StmtKind::Ode { .. }));
    let text = "markov z 2\n{0}\n{1} {0}";
    check_one(text, MARKOV_ROWS, (11, 14), None);
    let text = "markov z 1\n{0";
    check_one(text, MARKOV_ROWS, (11, 12), None);
}

#[test]
fn bad_blocks() {
    let text = "%\nx'=1";
    check_one(text, BAD_BLOCK, (0, 1), None);
    let text = "%[1..2]\n%[3..4]\nx[j]'=1\n%\n%";
    check_one(text, BAD_BLOCK, (8, 15), None);
    let kinds = kinds(text);
    assert_eq!(kinds.len(), 1);
    let StmtKind::Block { body, .. } = &kinds[0] else {
        panic!();
    };
    assert_eq!(body.len(), 1);
    let text = "%[1..2]\nx[j]'=1";
    check_one(text, BAD_BLOCK, (1, 7), None);
    assert!(matches!(self::kinds(text)[0], StmtKind::Block { .. }));
    check_one("%[1..2] x\n%", BAD_BLOCK, (0, 9), None);
    check_one("%[a..2]\n%", BAD_BLOCK, (0, 7), None);
}

#[test]
fn unclosed_malformed_block_is_reported_once() {
    check_one("%[1..\n", BAD_BLOCK, (0, 5), None);
    check_one("x'=1\n%[1..\nx=1\n", BAD_BLOCK, (5, 10), None);
    // A well-formed block that is not closed still gets its own report.
    check_one("%[1..2]\nx[j]'=1", BAD_BLOCK, (1, 7), None);
}

#[test]
fn stray_character_after_a_percent_is_reported_by_the_lexer_only() {
    assert_eq!(codes("%\u{e9}\n"), vec![STRAY_CHARACTER]);
    assert_eq!(codes("x'=1\n%\u{e9}\n%[1..2]\n%\n"), vec![STRAY_CHARACTER]);
}

#[test]
fn a_comma_is_a_missing_table_field() {
    let text = "table h % 3, 0, 1 t";
    let d = one(text);
    assert_eq!(d.code, MALFORMED_STATEMENT);
    assert_eq!(d.span, sp(11, 12));
    assert!(
        d.message
            .starts_with("expected the lower bound of table `h`")
    );
}

#[test]
fn a_missing_table_field_at_a_comment_has_a_zero_width_span() {
    let text = "table h % 11 0 1 # c";
    let (_, diags) = parse_all(text);
    assert_eq!(diags[0].code, MALFORMED_STATEMENT);
    assert_eq!(diags[0].span, sp(17, 17));
    assert!(diags[0].message.contains("formula"));
    let (_, diags) = parse_all("table h % 11 0 # c");
    assert_eq!(diags[0].span, sp(15, 15));
}

#[test]
fn messages_never_hold_a_line_break() {
    assert_eq!(clip("a\nb\r\tc"), "a\\nb\\r\\tc");
    for text in [
        "%[1..\\\n2\n",
        "%x \\\n y\n",
        "x'=1 \\\n 2 \\\n 3\n",
        "@ a=\\\n1 \\\n b\n",
        "foo \\\n bar\n",
    ] {
        for d in parse_all(text).1 {
            assert!(!d.message.contains(['\n', '\r']), "{text:?}: {d:#?}");
        }
    }
}

// ---------------------------------------------------------------------------
// R12 details.

#[test]
fn lexer_diagnostics_inside_raw_text_are_dropped() {
    for text in [
        "@ dt=1$",
        "set s {a=1$}",
        "\" $ {x=1}",
        "special k=$",
        "done\n$ $ \"",
        "1\n$",
    ] {
        assert!(
            !codes(text).contains(&STRAY_CHARACTER),
            "{text:?}: {:?}",
            codes(text)
        );
    }
    // Outside raw text they are kept.
    assert_eq!(codes("x'=1$"), vec![STRAY_CHARACTER]);
    assert!(!codes("x'=1 2").is_empty());
}

#[test]
fn sorted_diagnostics_from_lexer_and_parser() {
    let text = "par a=x\nx'=1$\n+";
    let (_, diags) = parse_all(text);
    let starts: Vec<usize> = diags.iter().map(|d| d.span.start()).collect();
    let mut sorted = starts.clone();
    sorted.sort();
    assert_eq!(starts, sorted);
    assert_eq!(
        diags.iter().map(|d| d.code).collect::<Vec<_>>(),
        vec![BAD_VALUE, STRAY_CHARACTER, UNRECOGNIZED_STATEMENT]
    );
}

#[test]
fn recovery_reports_every_bad_line() {
    let text = "\
par a=1
x' 1
+y=2
y'=a*y
global 5 y {y=0}
par b=q
%
markov m 2
{0} {1}
z'=1
init q=1 # c
w=2
";
    assert_eq!(
        codes(text),
        vec![
            MALFORMED_STATEMENT,
            UNRECOGNIZED_STATEMENT,
            MALFORMED_STATEMENT,
            BAD_VALUE,
            BAD_BLOCK,
            MARKOV_ROWS,
            DROPPED_COMMENT,
        ]
    );
    let kinds = kinds(text);
    let good = kinds
        .iter()
        .filter(|k| {
            matches!(
                k,
                StmtKind::Par { .. }
                    | StmtKind::Ode { .. }
                    | StmtKind::Markov { .. }
                    | StmtKind::Init { .. }
                    | StmtKind::Fixed { .. }
            )
        })
        .count();
    // par a, y', par b, markov, z', init, w.
    assert_eq!(good, 7, "{kinds:#?}");
}

#[test]
fn messages_stay_short() {
    let long = "x".repeat(2000);
    for text in [
        format!("{long} y"),
        format!("par a={long}+1"),
        format!("@ {long}=1"),
        format!("x'=1 {long}"),
    ] {
        for d in parse_all(&text).1 {
            assert!(d.message.len() <= 340, "{}", d.message);
        }
    }
}

#[test]
fn deep_nesting_is_bounded() {
    let text = format!("x'={}1{}", "(".repeat(5000), ")".repeat(5000));
    let (_, diags) = parse_all(&text);
    assert!(!diags.is_empty());
    let text = "%[1..2]\n".repeat(5000);
    let (model, _) = parse_all(&text);
    assert_eq!(model.statements.len(), 1);
}

#[test]
fn strip_spans_is_idempotent() {
    let text = "par a=1 # c\n%[1..2]\nx[j]'=1\n%\n@ dt=1";
    let model = parse_all(text).0;
    let once = model.strip_spans();
    assert_eq!(once.strip_spans(), once);
    assert_ne!(once, model);
}

#[test]
fn one_error_for_an_empty_list_with_a_bad_entry() {
    check_one("par 3", MALFORMED_STATEMENT, (4, 5), None);
    check_one("wiener 3", MALFORMED_STATEMENT, (7, 8), None);
}

#[test]
fn every_prefix_of_a_model_parses_without_panic() {
    let text = "\
# model
par a=1, b=-2 # rates
number c=3
init x=1 y=[j]
x'=-a*x + c
dy/dt = b*y
z(t+1)=z/2
z(0)=1
!d=a*b
f(u,v)=u*v
aux e=f(x,y)
table h % 3 0 1 t^2
global 1 x-1 {x=0; y=1}
set fast {a=10}
markov m 2
{0} {1}
{1} {0}
wiener w1
%[1..2]
q[j]'=-q[j]
%
\" active $
@ dt=.1 total = 5 nosuch=1
x(t)=int{exp(-t)#x}
done
junk é
";
    for (i, _) in text.char_indices() {
        let _ = parse_all(&text[..i]);
        let _ = parse_all(&text[i..]);
    }
    let (model, diags) = parse_all(text);
    assert_eq!(
        diags.iter().map(|d| d.code).collect::<Vec<_>>(),
        vec![
            UNSUPPORTED_ACTIVE_COMMENT,
            SPACED_OPTION,
            UNKNOWN_OPTION,
            UNSUPPORTED_VOLTERRA,
        ]
    );
    assert_eq!(model.statements.len(), 21);
}

#[test]
fn include_spelling() {
    assert!(matches!(clean_one("#INCLUDE a.ode"), StmtKind::Comment(_)));
    assert!(matches!(clean_one("#done"), StmtKind::Comment(_)));
    assert!(matches!(
        clean_one("  #include\ta.ode"),
        StmtKind::Include { .. }
    ));
    // `done` inside a block ends the file and the block with it.
    let text = "%[1..2]\nx[j]'=1\ndone";
    check_one(text, BAD_BLOCK, (1, 7), None);
    assert_eq!(kinds(text).last(), Some(&StmtKind::Done));
}

// ---------------------------------------------------------------------------
// Fix round 1.

/// The parser diagnostics with `code` in `text`.
fn count(text: &str, code: Code) -> usize {
    codes(text).iter().filter(|&&c| c == code).count()
}

#[test]
fn continued_option_is_not_spaced() {
    // XPPAUT 8.0 applies `dt=\<newline>.5` (measured).
    let text = "@ total=1, dt=\\\n.5";
    assert_eq!(
        clean_one(text),
        StmtKind::Options {
            entries: vec![raw("total", "1"), raw("dt", ".5")],
        }
    );
    assert!(clean("@ dt\\\n=.5").len() == 1);
    // A real blank is still reported, and the message has no line break.
    let text = "@ dt= .5";
    check_one(text, SPACED_OPTION, (4, 6), Some(((4, 6), "=")));
    let d = one(text);
    assert!(d.message.contains("`dt=.5`"), "{}", d.message);
    let d = one("@ dt=\\\n .5");
    assert_eq!(d.code, SPACED_OPTION);
    assert!(!d.message.contains('\n'), "{}", d.message);
}

#[test]
fn include_with_a_trailing_comment() {
    let text = "#include a.ode # c";
    check_one(text, TRAILING_COMMENT, (15, 18), Some(((14, 18), "")));
    let s = &parse_all(text).0.statements[0];
    let StmtKind::Include { path, path_span } = &s.kind else {
        panic!("{s:#?}");
    };
    assert_eq!(path, "a.ode");
    assert_eq!(*path_span, sp(9, 14));
    assert_eq!(s.comment.as_ref().unwrap().text, "# c");
    // A `#` inside the path is part of it; quotes stay as written.
    let path_of = |text: &str| match clean_one(text) {
        StmtKind::Include { path, .. } => path,
        other => panic!("{other:#?}"),
    };
    assert_eq!(path_of("#include a#b.ode"), "a#b.ode");
    assert_eq!(path_of("#include \"a.ode\""), "\"a.ode\"");
    check_one("#include # c", MALFORMED_STATEMENT, (0, 12), None);
}

#[test]
fn malformed_block_openers_poison_their_block() {
    for opener in [
        "%[1.5..3]",
        "%[1..2",
        "%[a..3]",
        "%[1..3] x",
        "%[1e2..2]",
        "%[1..99999999999999999999]",
    ] {
        let text = format!("{opener}\nx[j]'=1\n%\ny'=1");
        assert_eq!(count(&text, BAD_BLOCK), 1, "{text:?}: {:?}", codes(&text));
        let kinds = kinds(&text);
        assert_eq!(kinds.len(), 2, "{text:?}: {kinds:#?}");
        let StmtKind::BadBlock { body } = &kinds[0] else {
            panic!("{text:?}: {kinds:#?}");
        };
        assert_eq!(body.len(), 1);
        assert!(matches!(kinds[1], StmtKind::Ode { .. }));
    }
    let text = "%[a..3]\nx'=1\n%";
    check_one(text, BAD_BLOCK, (0, 7), None);
    assert_eq!(parse_all(text).0.statements[0].span, sp(0, 14));
    // An unclosed bad block is not reported a second time.
    assert_eq!(codes("%[a..3]\nx'=1"), vec![BAD_BLOCK]);
    // A bad opener inside a block: its `%` is ignored.
    let text = "%[1..2]\n%[a..3]\nx[j]'=1\n%\n%";
    check_one(text, BAD_BLOCK, (8, 15), None);
    let kinds = kinds(text);
    assert_eq!(kinds.len(), 1);
    assert!(matches!(&kinds[0], StmtKind::Block { body, .. } if body.len() == 1));
    // A malformed closer changes nothing.
    let text = "%[1..2]\n% x\nx[j]'=1\n%";
    check_one(text, BAD_BLOCK, (8, 11), None);
    assert!(matches!(&self::kinds(text)[0], StmtKind::Block { body, .. } if body.len() == 1));
}

#[test]
fn raw_ranges_filter_lexer_diagnostics() {
    let text = "@ dt=$ total=$\nx'=1$\nspecial k=$\ndone $\ny'=1$";
    assert_eq!(codes(text), vec![STRAY_CHARACTER, UNSUPPORTED_SPECIAL]);
    let text = "special k=$\nspecial j=$\nx'=1$";
    assert_eq!(
        codes(text),
        vec![UNSUPPORTED_SPECIAL, UNSUPPORTED_SPECIAL, STRAY_CHARACTER]
    );
}

#[test]
fn unknown_tokens_are_reported_once() {
    for text in [
        "par é=1",
        "par a=1 é",
        "wiener é",
        "@ é=1",
        "@ dt=1 é",
        "global 1 x {é=1}",
        "global é x {x=0}",
        "set é {a=1}",
        "set s {é=1}",
        "table é % 3 0 1 t",
        "markov é 2",
        "markov z é",
        "par a=1, $",
        "f(é)=1",
        "xé'=1",
        "!é=1",
        "!é",
        "aux é=1",
        "x' é",
        "global 1 x {x=0} é",
        "markov z 1\n{1} é",
        "markov z 1 é\n{1}",
        "x'=1 é",
    ] {
        assert_eq!(codes(text), vec![STRAY_CHARACTER], "{text:?}");
    }
    // Text after the unknown token is still reported.
    assert_eq!(
        codes("global 1 x {x=0} é y"),
        vec![STRAY_CHARACTER, TRAILING_TEXT]
    );
}

#[test]
fn table_fields_are_named() {
    for (text, field, at) in [
        ("table h %", "number of points", 9),
        ("table h % 11", "lower bound", 12),
        ("table h % 11 0", "upper bound", 14),
        ("table h % 11 0 1", "formula", 16),
    ] {
        check_one(text, MALFORMED_STATEMENT, (at, at), None);
        let d = one(text);
        assert!(d.message.contains(field), "{text:?}: {}", d.message);
        assert!(matches!(kinds(text)[0], StmtKind::Table { .. }), "{text:?}");
    }
    let text = "table h % 3 - 1 0 t";
    check_one(text, BAD_VALUE, (12, 15), None);
    assert!(one(text).message.contains("lower bound"));
    assert!(matches!(kinds(text)[0], StmtKind::Table { .. }));
    let text = "table h % x 0 1 t";
    check_one(text, BAD_VALUE, (10, 11), None);
    assert!(one(text).message.contains("number of points"));
    check_one("table h % 3 0 y t", BAD_VALUE, (14, 15), None);
}

#[test]
fn spaced_sign_is_one_bad_value() {
    check_one("init x=- 1", BAD_VALUE, (7, 10), None);
    check_one("par a=- 1, b=2", BAD_VALUE, (6, 9), None);
}

#[test]
fn missing_at_line_end_is_zero_width() {
    for text in ["markov z", "markov z\n", "markov z\r\n", "markov z  \n"] {
        let d = one(text);
        assert_eq!(d.code, MALFORMED_STATEMENT, "{text:?}");
        assert_eq!(d.span.start(), d.span.end(), "{text:?}: {d:#?}");
    }
    check_one("markov z\r\n", MALFORMED_STATEMENT, (8, 8), None);
    check_one("aux x\n", MALFORMED_STATEMENT, (5, 5), None);
    check_one("@ dt\r\n", DROPPED_ENTRY, (2, 4), None);
}

#[test]
fn trailing_comments_on_done_and_markov() {
    let text = "done # c";
    check_one(text, DROPPED_COMMENT, (5, 8), Some(((4, 8), "")));
    let s = &parse_all(text).0.statements[0];
    assert_eq!(s.kind, StmtKind::Done);
    assert_eq!(s.comment.as_ref().unwrap().text, "# c");
    // Text after `done` is still ignored.
    assert!(codes("done x # c").is_empty());
    let text = "markov z 1\n{1} # c";
    check_one(text, DROPPED_COMMENT, (15, 18), Some(((14, 18), "")));
    let StmtKind::Markov { lines, .. } = &kinds(text)[0] else {
        panic!();
    };
    let MarkovLine::Row(r) = &lines[0] else {
        panic!();
    };
    assert_eq!(r.comment.as_ref().unwrap().text, "# c");
    assert_eq!(parse_all(text).0.statements[0].span, sp(0, 18));
    let text = "markov z 1 # c\n{1}";
    check_one(text, DROPPED_COMMENT, (11, 14), Some(((10, 14), "")));
    let s = &parse_all(text).0.statements[0];
    assert_eq!(s.comment.as_ref().unwrap().text, "# c");
    assert_eq!(s.span, sp(0, 18));
}

#[test]
fn markov_lines_keep_source_order() {
    let text = "# a\nmarkov z 2\n{0} {a}\n\n# note\n{b} {0}\nx'=z";
    let model = parse_all(text).0;
    assert_eq!(model.statements.len(), 3);
    let spans: Vec<Span> = model.statements.iter().map(|s| s.span).collect();
    for pair in spans.windows(2) {
        assert!(pair[0].end() <= pair[1].start(), "{spans:?}");
    }
    // An `#include` line ends the rows and is parsed as a statement.
    let text = "markov z 2\n{0} {1}\n#include a.ode\n{1} {0}";
    assert_eq!(codes(text), vec![MARKOV_ROWS, UNRECOGNIZED_STATEMENT]);
    assert!(matches!(kinds(text)[1], StmtKind::Include { .. }));
    // Comments after a short chain are not taken into it.
    let text = "markov z 2\n{0} {1}\n# c\nx'=1";
    check_one(text, MARKOV_ROWS, (7, 8), None);
    let kinds = kinds(text);
    assert_eq!(kinds.len(), 3);
    assert!(matches!(&kinds[0], StmtKind::Markov { lines, .. } if lines.len() == 1));
    assert_eq!(kinds[1], StmtKind::Comment(comment("# c")));
}

#[test]
fn set_and_global_brace_lists() {
    // Measured with XPPAUT 8.0: blanks separate set entries, and an empty
    // set list loads.
    assert_eq!(
        clean_one("set s {a=2 b=3}"),
        StmtKind::Set {
            name: ident("s"),
            entries: vec![raw("a", "2"), raw("b", "3")],
        }
    );
    assert_eq!(
        clean_one("set s {}"),
        StmtKind::Set {
            name: ident("s"),
            entries: vec![],
        }
    );
    // Measured: XPPAUT rejects an empty global list ("Bad global").
    let text = "global 1 x-5 {}";
    check_one(text, MALFORMED_STATEMENT, (13, 15), None);
    assert!(one(text).message.contains("at least one assignment"));
}

#[test]
fn coverage_gaps() {
    // `0=` on line 1 is an old-style file, not an algebraic constraint.
    check_one("0=x+y", OLD_STYLE_FILE, (0, 5), None);
    // An unsupported statement inside a block stays in the block.
    let text = "%[1..2]\nbndry x\n%";
    assert_eq!(codes(text), vec![UNSUPPORTED_BOUNDARY]);
    let StmtKind::Block { body, .. } = &kinds(text)[0] else {
        panic!();
    };
    assert_eq!(body[0].kind, unsupported(Unsupported::Boundary, "bndry x"));
    // Backslash continuation inside statements.
    let kinds = clean("par a=1,\\\n  b=2\nx'=a+\\\nb\nglobal 1 x \\\n{x=0}");
    assert_eq!(kinds.len(), 3);
    assert!(matches!(&kinds[0], StmtKind::Par { entries } if entries.len() == 2));
    assert_eq!(
        kinds[1],
        StmtKind::Ode {
            name: ident("x"),
            form: OdeForm::Prime,
            rhs: Box::new(bin(B::Add, v("a"), v("b"))),
        }
    );
}

#[test]
fn message_text_per_code() {
    let cases: [(&str, Code, &str); 20] = [
        ("2\n", OLD_STYLE_FILE, "old XPPAUT format"),
        ("+x=1", UNRECOGNIZED_STATEMENT, "PhaseCont cannot read"),
        ("par", MALFORMED_STATEMENT, "needs at least one entry"),
        ("x'=1)", TRAILING_TEXT, "after the statement"),
        ("x'=1 # c", DROPPED_COMMENT, "on a line of its own"),
        ("par a=x", BAD_VALUE, "is not a number literal"),
        ("@ nosuch=1", UNKNOWN_OPTION, "unknown option `nosuch`"),
        ("@ dt =1", SPACED_OPTION, "blanks around `=`"),
        ("markov z 2\n{0} {1}", MARKOV_ROWS, "needs 2 rows"),
        ("%\nx'=1", BAD_BLOCK, "closes no array block"),
        (
            "volt x=1",
            UNSUPPORTED_VOLTERRA,
            "Volterra integral equations are not supported",
        ),
        (
            "bndry x",
            UNSUPPORTED_BOUNDARY,
            "boundary conditions are not supported",
        ),
        (
            "solv x",
            UNSUPPORTED_DAE,
            "algebraic constraints are not supported",
        ),
        (
            "special k=1",
            UNSUPPORTED_SPECIAL,
            "`special` is not supported",
        ),
        (
            "export {x} {y}",
            UNSUPPORTED_EXPORT,
            "`export` is not supported",
        ),
        (
            "options a.opt",
            UNSUPPORTED_OPTIONS_FILE,
            "`options` files are not supported",
        ),
        (
            "hom_bcs 1",
            UNSUPPORTED_HOM_BCS,
            "`hom_bcs` is not supported",
        ),
        (
            "table f a.tab",
            UNSUPPORTED_FILE_TABLE,
            "tables read from a file are not supported",
        ),
        (
            "x'=sum(1,2)of(i')",
            UNSUPPORTED_SUM_OF,
            "`sum(..)of(..)` is not supported",
        ),
        (
            "\" note",
            UNSUPPORTED_ACTIVE_COMMENT,
            "active comments are not supported",
        ),
    ];
    for (text, code, needle) in cases {
        let d = one(text);
        assert_eq!(d.code, code, "{text:?}: {d:#?}");
        assert!(d.message.contains(needle), "{text:?}: {}", d.message);
    }
}

#[test]
fn global_condition_may_be_in_braces() {
    // Measured with XPPAUT 8.0 (probe global-braces): `global 1 {t-0.5} {x=5}`
    // acts like `global 1 t-0.5 {x=5}`.
    let plain = clean_one("global 1 t-0.5 {x=5}");
    assert!(matches!(plain, StmtKind::Global { sign: 1, .. }));
    assert_eq!(clean_one("global 1 {t-0.5} {x=5}"), plain);
    assert_eq!(clean_one("global -1 { t-0.5 } { x=5 }"), {
        let StmtKind::Global { cond, assigns, .. } = plain else {
            panic!()
        };
        StmtKind::Global {
            sign: -1,
            cond,
            assigns,
        }
    });
    // No closing brace after the condition.
    let text = "global 1 {t-0.5 {x=5}";
    assert_eq!(codes(text), vec![MALFORMED_STATEMENT]);
    // A lone brace list is still an error.
    assert!(codes("global 1 {x=5}").contains(&MALFORMED_STATEMENT));
}

/// The names of the ODE statements of `text` and its diagnostic codes.
fn odes_and_codes(text: &str, main: bool) -> (Vec<String>, Vec<Code>) {
    let (model, diags) = parse_file(text, F, main);
    let names = model
        .statements
        .iter()
        .filter_map(|s| match &s.kind {
            StmtKind::Ode { name, .. } => Some(name.key().to_string()),
            _ => None,
        })
        .collect();
    (names, diags.iter().map(|d| d.code).collect())
}

#[test]
fn an_active_comment_that_ends_in_a_backslash_swallows_the_next_line() {
    // XPPAUT 8.2.2 reads the next line as part of the active comment (probe
    // backslash-active-comment), and a backslash in that line swallows the
    // line after it (probe backslash-active-comment-chain). PhaseCont warns
    // once for each swallowed line that holds more than blanks or a comment
    // (probe backslash-active-comment-blank).
    let w = BACKSLASH_COMMENT;
    let ac = UNSUPPORTED_ACTIVE_COMMENT;
    for (text, odes, want) in [
        ("x'=1\n\"note \\\ny'=2\nz'=3\n", vec!["x", "z"], vec![ac, w]),
        (
            "x'=1\n\"note \\\ny'=1 \\\ny'=3\nz'=2\n",
            vec!["x", "z"],
            vec![ac, w, w],
        ),
        ("x'=1\n\"note \\\n\ny'=2\n", vec!["x", "y"], vec![ac]),
        ("x'=1\n\"note \\\n# c\ny'=2\n", vec!["x", "y"], vec![ac]),
        // Text after the backslash is part of the comment, so only the
        // swallowed line is reported, not the dropped text.
        (
            "x'=1\n\"note \\ more\ny'=2\nz'=3\n",
            vec!["x", "z"],
            vec![ac, w],
        ),
        // A `#` in the active comment gives the same one warning.
        (
            "x'=1\n\"a # b \\\ny'=2\nz'=3\n",
            vec!["x", "z"],
            vec![ac, w],
        ),
        (
            "x'=1\n\"note \\\r\ny'=2\r\nz'=3\r\n",
            vec!["x", "z"],
            vec![ac, w],
        ),
    ] {
        let (names, codes) = odes_and_codes(text, true);
        assert_eq!(names, odes, "{text:?}");
        assert_eq!(codes, want, "{text:?}");
    }
    let d = parse_all("x'=1\n\"note \\\ny'=2\n").1;
    let warn = d.iter().find(|d| d.code == BACKSLASH_COMMENT).unwrap();
    assert_eq!(warn.severity, Severity::Warning);
    assert!(warn.message.contains("`y'=2`"), "{}", warn.message);
}

#[test]
fn an_active_comment_on_the_first_line_of_a_main_file_does_not_swallow() {
    // XPPAUT 8.2.2 reads the line after it (probes
    // backslash-active-comment-line1 and -line1-comment); in an included
    // file the line is swallowed.
    let ac = UNSUPPORTED_ACTIVE_COMMENT;
    for text in ["\"note \\\ny'=2\n", "\"note \\ more\ny'=2\n"] {
        assert_eq!(
            odes_and_codes(text, true),
            (vec!["y".to_string()], vec![ac]),
            "{text:?}"
        );
        assert_eq!(
            odes_and_codes(text, false),
            (vec![], vec![ac, BACKSLASH_COMMENT]),
            "{text:?}"
        );
    }
}

#[test]
fn a_quote_that_does_not_start_a_line_is_not_an_active_comment() {
    // After a continuation the quote is in the middle of a statement, and
    // its backslash continues the line as usual.
    let codes = codes("x'=1+\\\n\"a \\\n2\n");
    assert!(!codes.contains(&BACKSLASH_COMMENT), "{codes:?}");
}

// ---------------------------------------------------------------------
// `only` lists (round E)
// ---------------------------------------------------------------------

fn only(names: &[&str]) -> StmtKind {
    StmtKind::Only {
        names: names.iter().map(|n| ident(n)).collect(),
    }
}

#[test]
fn only_reads_names_split_by_commas_and_blanks() {
    for text in [
        "only x,y",
        "only x y",
        "only x, y",
        "only  x ,y",
        "only\tx\t,\ty",
        "ONLY x,y",
        "Only x y",
    ] {
        assert_eq!(clean_one(text), only(&["x", "y"]), "{text:?}");
    }
    // Several lines are several statements; the check joins them.
    assert_eq!(
        clean("only x,y\nonly z\n"),
        vec![only(&["x", "y"]), only(&["z"])]
    );
}

#[test]
fn only_keeps_the_spelling_and_a_lower_case_key() {
    let StmtKind::Only { names } = clean_one("only Xy,T,aB") else {
        panic!()
    };
    let words: Vec<(&str, &str)> = names.iter().map(|n| (&*n.text, n.key())).collect();
    assert_eq!(words, vec![("Xy", "xy"), ("T", "t"), ("aB", "ab")]);
}

#[test]
fn a_bare_only_is_an_empty_list_without_a_diagnostic() {
    assert_eq!(clean_one("only"), only(&[]));
    assert_eq!(clean_one("only  "), only(&[]));
    assert_eq!(clean_one("only , ,"), only(&[]));
}

#[test]
fn only_words_and_statement_carry_spans() {
    let text = "only x, yy ,zzz";
    let (model, diags) = parse_all(text);
    assert!(diags.is_empty(), "{diags:#?}");
    let s = &model.statements[0];
    assert_eq!(s.span, sp(0, text.len()));
    let StmtKind::Only { names } = &s.kind else {
        panic!("{s:#?}")
    };
    let spans: Vec<Span> = names.iter().map(|n| n.span).collect();
    assert_eq!(spans, vec![sp(5, 6), sp(8, 10), sp(12, 15)]);
}

#[test]
fn only_words_are_raw_text_that_the_check_matches_later() {
    // XPPAUT splits the line at blanks and commas only, so `v;y` is one
    // word (the check drops it), not two names and not a lexer error.
    assert_eq!(clean_one("only v;y"), only(&["v;y"]));
    assert_eq!(clean_one("only x[1],y'"), only(&["x[1]", "y'"]));
    assert_eq!(clean_one("only 1,é"), only(&["1", "é"]));
}

#[test]
fn only_reads_a_trailing_comment_as_words() {
    // XPPAUT 8.2.2 reads the text after `#` as more names (measured), so a
    // state named `c` is kept. The parser gives no comment error; the words
    // are the check's to match and drop.
    let text = "only x # c";
    assert_eq!(clean_one(text), only(&["x", "#", "c"]));
    let (model, _) = parse_all(text);
    assert!(model.statements[0].comment.is_none());
}

#[test]
fn only_joins_a_continued_line() {
    assert_eq!(clean_one("only x,\\\ny"), only(&["x", "y"]));
}

#[test]
fn only_is_not_an_unsupported_statement_any_more() {
    let (model, diags) = parse_all("only x\n");
    assert!(
        !model
            .statements
            .iter()
            .any(|s| matches!(s.kind, StmtKind::Unsupported { .. })),
        "{model:#?}"
    );
    assert!(diags.iter().all(|d| d.code != Code(33)), "{diags:#?}");
}

#[test]
fn only_as_a_name_is_still_a_formula() {
    // `only=3` is a fixed quantity, the way the other keyword words are.
    let kinds = clean("only=3");
    assert!(matches!(kinds[0], StmtKind::Fixed { .. }), "{kinds:#?}");
}

/// Lines for the proptest of a refused main file: statements of each kind
/// the parser builds, text it keeps as written, errors, `done`, an array
/// block, an include line, a joined line and a stray character.
const REFUSAL_LINES: &[&str] = &[
    "x'=-x+a",
    "par a=1, b=2",
    "aux s=x+y*2",
    "# a comment",
    "@ total=10, dt=0.1",
    "special k=conv(x,10,w)",
    "par a=(",
    "x'=",
    "%[1..3]",
    "y[j]'=-y[j]",
    "%",
    "done",
    "#include inc.ode",
    "init x=1",
    "w(t)=sin(t)",
    "x'=-x \\\n +1",
    "$ x",
];

proptest::proptest! {
    #![proptest_config(proptest::prelude::ProptestConfig {
        cases: 512,
        ..proptest::prelude::ProptestConfig::default()
    })]

    /// A main file that the lexer stopped at a cap, with no `done` before
    /// the stop, builds no statement and reports what a full parse reports:
    /// the same diagnostics, the same count of dropped ones and the same
    /// share of the budget. Every other file parses as before.
    #[test]
    fn a_refused_main_file_builds_nothing_and_reports_the_same(
        picks in proptest::collection::vec(0..REFUSAL_LINES.len(), 0..40),
        budget in 1usize..160,
        cap in proptest::prop_oneof![proptest::strategy::Just(usize::MAX), 1usize..6],
        main in proptest::bool::ANY,
    ) {
        let text: String = picks
            .iter()
            .map(|&i| format!("{}\n", REFUSAL_LINES[i]))
            .collect();
        let (model, diags, dropped, used) =
            parse_bounded_with(&text, F, main, cap, budget, Build::UnlessRefused);
        let (all, all_diags, all_dropped, all_used) =
            parse_bounded_with(&text, F, main, cap, budget, Build::Always);
        proptest::prop_assert_eq!(&diags, &all_diags);
        proptest::prop_assert_eq!(dropped, all_dropped);
        proptest::prop_assert_eq!(used, all_used);
        let refused = main && diags.iter().any(crate::lexer::is_cap_error);
        if refused {
            proptest::prop_assert_eq!(model, Model::default());
        } else {
            proptest::prop_assert_eq!(model, all);
        }
    }
}

#[test]
fn a_refused_main_file_builds_nothing_but_an_included_one_does() {
    // The stop falls in the `aux` line.
    let text = "x'=-x\npar a=1\naux b=2\n";
    let (model, diags, _, _) = parse_bounded(text, F, true, usize::MAX, 9);
    assert!(diags.iter().any(crate::lexer::is_cap_error), "{diags:#?}");
    assert_eq!(model, Model::default());
    let (model, _, _, _) = parse_bounded(text, F, false, usize::MAX, 9);
    assert!(model.statements.len() >= 2, "{model:#?}");
    // A `done` before the stop: the model is read, the cap error dropped.
    let text = "x'=-x\ndone\npar a=1\naux b=2\n";
    let (model, diags, _, _) = parse_bounded(text, F, true, usize::MAX, 9);
    assert!(diags.is_empty(), "{diags:#?}");
    assert_eq!(model.statements.len(), 2);
}

#[test]
fn a_closed_index_after_an_unclosed_one_is_still_read() {
    // The first `[` has no `]` on the line; the second one has, and gives
    // an unsupported index form and not a second unclosed one.
    let text = "par a[,b[x]=1";
    let got: Vec<(Code, Span)> = parse_all(text).1.iter().map(|d| (d.code, d.span)).collect();
    assert_eq!(
        got,
        vec![
            (UNCLOSED_DELIMITER, sp(5, 6)),
            (UNSUPPORTED_INDEX, sp(8, 11))
        ]
    );
    let text = "wiener a[,b[x]";
    let got: Vec<(Code, Span)> = parse_all(text).1.iter().map(|d| (d.code, d.span)).collect();
    assert_eq!(
        got,
        vec![
            (UNCLOSED_DELIMITER, sp(8, 9)),
            (UNSUPPORTED_INDEX, sp(11, 14))
        ]
    );
}

#[test]
fn many_unclosed_brackets_on_one_line_take_linear_time() {
    // Each `[` used to look ahead to the end of the line for a `]`, so a
    // line of n of them took time in proportion to n squared (about
    // 1.5 * n^2 token reads). Here n is 10^5.
    let n: usize = 100_000;
    let list = "a[,".repeat(n);
    let args = "[,".repeat(n);
    let cases = [
        (format!("par {list}a"), n),
        (format!("par {list}a[x]"), n),
        (format!("par {}", "a[,b[x],".repeat(n / 2)), n / 2),
        (format!("wiener {list}a"), n),
        (format!("x=f({args}[)"), n + 1),
        (format!("x=f({args}[x])"), n),
    ];
    for (text, unclosed) in cases {
        let start = std::time::Instant::now();
        let (_, diags) = parse_all(&text);
        let elapsed = start.elapsed();
        let got = diags
            .iter()
            .filter(|d| d.code == UNCLOSED_DELIMITER)
            .count();
        assert_eq!(got, unclosed, "{:?}", &text[..24]);
        assert!(
            elapsed < std::time::Duration::from_secs(5),
            "{:?} took {elapsed:?}",
            &text[..24]
        );
    }
}

#[test]
fn an_option_entry_that_cannot_be_read_is_dropped_and_the_others_stay() {
    // XPPAUT 8.5.2 applies `dt=.5` and ignores the dropped text in each of
    // these (measured 2026-12-24).
    for (text, dropped) in [
        ("@ total,dt=.5", "total"),
        ("@ total 2 dt=.5", "total 2"),
        ("@ total,2,dt=.5", "total,2"),
        ("@ =2,dt=.5", "=2"),
        ("@ total=,dt=.5", "total="),
        ("@ total ,= 2 dt=.5", "total ,= 2"),
        ("@ 2=3,dt=.5", "2=3"),
        ("@ dt=.5 total", "total"),
        ("@ dt=.5 {", "{"),
        ("@ total:2,dt=.5", "total:2"),
        ("@ \"x\" dt=.5", "\"x\""),
    ] {
        check_one(text, DROPPED_ENTRY, at(text, dropped), None);
        let d = one(text);
        assert_eq!(d.severity, Severity::Warning, "{text:?}");
        assert!(d.message.contains(&format!("`{dropped}`")), "{}", d.message);
        assert_eq!(
            kinds(text),
            vec![StmtKind::Options {
                entries: vec![raw("dt", ".5")],
            }],
            "{text:?}"
        );
    }
    // Every entry dropped, or none at all.
    for text in ["@", "@ ,", "@ total 2"] {
        assert_eq!(codes(text), vec![DROPPED_ENTRY], "{text:?}");
        assert_eq!(kinds(text), vec![StmtKind::Options { entries: vec![] }]);
    }
    // A stray character outside ASCII keeps its own error, alone.
    assert_eq!(codes("@ total\u{e9} dt=.5"), vec![STRAY_CHARACTER]);
}

#[test]
fn an_option_right_after_the_at_sign_says_what_it_was_read_as() {
    let d = one("@total=2");
    assert_eq!(d.code, XPPAUT_DROPS);
    assert!(d.message.contains("`total=2`"), "{}", d.message);
}

#[test]
fn an_unreadable_line_says_what_to_write() {
    let d = one("hello");
    assert_eq!(d.code, UNRECOGNIZED_STATEMENT);
    assert!(
        d.message.starts_with("PhaseCont cannot read `hello`"),
        "{}",
        d.message
    );
    assert!(d.message.contains("`x'=...`"), "{}", d.message);
    assert!(d.message.contains("`#`"), "{}", d.message);
    assert!(!d.message.contains("XPPAUT"), "{}", d.message);
}

#[test]
fn an_option_name_with_an_index_is_still_refused() {
    // XPPAUT reads `total[1]` as `total1`, which sets `total`, so it is not
    // dropped (probe idx-option-total).
    check_one("@ total[1]=2,dt=1", MALFORMED_STATEMENT, (7, 8), None);
}

#[test]
fn an_entry_that_xppaut_reads_and_phasecont_does_not_stays_an_error() {
    // XPPAUT 8.5.2 takes a key that starts with `total` as `total`, whatever
    // follows it: `total:=2` and `total!=2` set 2 and `total==2` sets 0
    // (measured 2026-12-24). Dropping such an entry would change the run.
    for (text, code) in [
        ("@ total==2", MALFORMED_STATEMENT),
        ("@ total!=2", MALFORMED_STATEMENT),
        ("@ total<=2", MALFORMED_STATEMENT),
        ("@ total(1)=2", MALFORMED_STATEMENT),
        ("@ total:=2", STRAY_CHARACTER),
        ("@ total\"=2", STRAY_CHARACTER),
        ("@ junk total==2 dt=.5", MALFORMED_STATEMENT),
    ] {
        assert!(codes(text).contains(&code), "{text:?}: {:?}", codes(text));
        let d = parse_all(text).1;
        assert!(
            d.iter().any(|d| d.severity == Severity::Error),
            "{text:?}: {d:#?}"
        );
    }
    assert_eq!(
        codes("@ junk total==2 dt=.5"),
        vec![DROPPED_ENTRY, MALFORMED_STATEMENT]
    );
    // An unknown key, and words that XPPAUT splits at the blank, are ignored
    // there, so they are dropped.
    for text in ["@ zz:=2", "@ total == 2", "@ \"total\"=2", "@ $total=2"] {
        assert_eq!(codes(text), vec![DROPPED_ENTRY], "{text:?}");
    }
}

#[test]
fn the_entries_after_a_refused_one_are_read() {
    assert_eq!(codes("@ total==2,dt=.5"), vec![MALFORMED_STATEMENT]);
    assert_eq!(
        kinds("@ total==2,dt=.5"),
        vec![StmtKind::Options {
            entries: vec![raw("dt", ".5")],
        }]
    );
}

#[test]
fn a_name_with_no_value_does_not_take_the_next_option() {
    // XPPAUT 8.5.2 cuts the line at blanks, so `total=` has no value there
    // and `dt=.5` is read (measured 2026-12-24).
    for (text, dropped) in [
        ("@ total= dt=.5", "total="),
        ("@ total = dt=.5", "total ="),
        ("@ meth=  dt=.5", "meth="),
    ] {
        check_one(text, DROPPED_ENTRY, at(text, dropped), None);
        assert_eq!(
            kinds(text),
            vec![StmtKind::Options {
                entries: vec![raw("dt", ".5")],
            }],
            "{text:?}"
        );
    }
    // With no blank before the value, XPPAUT reads it as the value, and a
    // blank before the value alone is the spaced form.
    for text in [
        "@ total=dt=.5",
        "@ total =dt=.5",
        "@ total= 2",
        "@ total= x",
    ] {
        assert!(!codes(text).contains(&DROPPED_ENTRY), "{text:?}");
    }
}

#[test]
fn a_word_with_a_tab_that_xppaut_reads_is_not_dropped() {
    // XPPAUT 8.5.2 cuts an `@` line at blanks and commas, not at tabs, so
    // each of these words sets an option there (measured 2026-12-24).
    for text in [
        "@ total\tdt=.5",
        "@ dt+\t.5=junk",
        "@ total\t2=:dt",
        "@ dt=\t,total=2",
        "@ dt= total!=2",
        "@ total= dt:=.5",
    ] {
        let d = parse_all(text).1;
        assert!(
            d.iter().any(|d| d.severity == Severity::Error),
            "{text:?}: {d:#?}"
        );
    }
    // Words that set nothing there are dropped as before.
    for text in [
        "@ total\t2",
        "@ total\t",
        "@ nosuch\ttotal",
        "@ tota\tdt=.5",
    ] {
        let codes = codes(text);
        assert!(codes.contains(&DROPPED_ENTRY), "{text:?}: {codes:?}");
        let d = parse_all(text).1;
        assert!(
            d.iter().all(|d| d.severity != Severity::Error),
            "{text:?}: {d:#?}"
        );
    }
}

#[test]
fn a_refused_option_with_an_equals_says_what_to_write() {
    let d = parse_all("@ dt=\t,total=2").1;
    let message = &d
        .iter()
        .find(|d| d.code == MALFORMED_STATEMENT)
        .expect("refused")
        .message;
    assert!(message.contains("`dt=value`"), "{message}");
    assert!(!message.contains("expected `=`"), "{message}");
}

#[test]
fn a_tab_next_to_equals_is_not_said_to_be_ignored_by_xppaut() {
    // XPPAUT 8.5.2 cuts an `@` line at blanks and commas, not at tabs, and
    // applies `total=2` in each of these (measured 2026-12-24).
    let message = |text: &str| {
        parse_all(text)
            .1
            .iter()
            .find(|d| d.code == SPACED_OPTION)
            .map(|d| d.message.clone())
            .unwrap_or_else(|| panic!("{text:?}: no ODE0025"))
    };
    for text in ["@ total\t=2", "@ total=\t2", "@ total\t=\t2"] {
        assert_eq!(
            message(text),
            "PhaseCont ignores option `total` because of the tab next to `=`, and XPPAUT \
             8.5.2 can still read it; write `total=2`",
            "{text:?}"
        );
    }
    for text in ["@ total =2", "@ total= 2", "@ total \t=2"] {
        assert!(
            message(text).starts_with("XPPAUT 8.5.2 ignores option `total`"),
            "{text:?}"
        );
    }
}

// XPPAUT 8.5.2 reads `dz[j]/dt=` inside a `%[..]` block as `z[j]'=`, and gives the same
// numbers for both spellings (measured 2026-12-24).
#[test]
fn a_block_reads_the_d_dt_form_of_an_indexed_name() {
    let kinds = clean("%[6..7]\ndz[j]/dt=-z[j]\nDw[j+1]/DT=1\n%");
    let StmtKind::Block { body, .. } = &kinds[0] else {
        panic!("not a block: {kinds:?}");
    };
    assert_eq!(
        body[0].kind,
        StmtKind::Ode {
            name: ident_j("z"),
            form: OdeForm::Ddt,
            rhs: Box::new(neg(Expr::Name(ident_j("z")))),
        }
    );
    let StmtKind::Ode { name, form, .. } = &body[1].kind else {
        panic!("not an ODE: {:?}", body[1].kind);
    };
    assert_eq!((&name.text[..], *form), ("w", OdeForm::Ddt));
    assert!(matches!(name.index.as_deref(), Some(Index::Var { .. })));
    // The writer keeps the form, and the text it writes reads back as the same model.
    let model = parse_all("%[6..7]\ndz[j]/dt=-z[j]\n%").0;
    let text = crate::writer::write(&model);
    assert!(text.contains("dz[j]/dt="), "{text}");
    assert_eq!(stmts(&text), stmts("%[6..7]\ndz[j]/dt=-z[j]\n%"));
    // With a space before the `/`, XPPAUT 8.5.2 reads the first word as `done` and runs no such
    // line, so it is not read here either. A tab there is no space to XPPAUT.
    assert_eq!(
        codes("%[6..7]\ndz[j] /dt=-z[j]\n%"),
        vec![UNRECOGNIZED_STATEMENT]
    );
    clean("%[6..7]\ndz[j]\t/dt=-z[j]\n%");
    clean("%[6..7]\ndz[j]/ dt =-z[j]\n%");
    // After the block closes, the line is not read, as before.
    assert_eq!(
        codes("%[6..7]\nz[j]'=1\n%\ndy[j]/dt=1"),
        vec![UNRECOGNIZED_STATEMENT]
    );
}

#[test]
fn a_plus_before_a_number_value_is_dropped_as_in_xppaut() {
    // XPPAUT 8.5.2 reads one attached `+` before the number in these places
    // (measured 2026-12-24).
    for (text, plain) in [
        ("par a=+3", "par a=3"),
        ("p a=+.5", "p a=.5"),
        ("par a= +1e+3,b=+4", "par a= 1e+3,b=4"),
        ("number n=+3", "number n=3"),
        ("init x=+1", "init x=1"),
        ("i x=+1,y=+2", "i x=1,y=2"),
        ("x[1..2](0)=+2", "x[1..2](0)=2"),
        ("table f % +3 +1 +3 t", "table f % 3 1 3 t"),
        ("global +1 x-1 {x=0}", "global 1 x-1 {x=0}"),
        ("global +0 x-1 {x=0}", "global 0 x-1 {x=0}"),
    ] {
        assert_eq!(clean(text), clean(plain), "{text}");
    }
}

#[test]
fn a_plus_that_xppaut_reads_as_another_number_stays_an_error() {
    // XPPAUT 8.5.2 reads each of these as 0, not as the number written.
    for text in [
        "par a=++3",
        "par a=+-3",
        "par a=-+3",
        "par a=+ 3",
        "par a=+",
        "par a=+a",
        "init x=+ 1",
        "x(0)=+1",
        "x(0)= +1",
        "x(0)=+x",
    ] {
        assert_eq!(codes(text), vec![BAD_VALUE], "{text}");
    }
    assert!(!codes("par a=+3x").is_empty());
    for text in [
        "global + 1 x-1 {x=0}",
        "global ++1 x-1 {x=0}",
        "global +-1 x-1 {x=0}",
    ] {
        assert!(!codes(text).is_empty(), "{text}");
    }
}

#[test]
fn a_plus_before_an_index_value_is_dropped_as_in_xppaut() {
    // XPPAUT 8.5.2 reads `+[j]` in a list and in an array line as `[j]`
    // (measured 2026-12-24).
    for (text, plain) in [
        ("x[1..2](0)=+[j]", "x[1..2](0)=[j]"),
        ("par a[1..2]=+[j]", "par a[1..2]=[j]"),
        ("init x[1..2]=+[j]", "init x[1..2]=[j]"),
        ("number n[1..2]=+[j]", "number n[1..2]=[j]"),
    ] {
        assert_eq!(clean(text), clean(plain), "{text}");
    }
    // On an array line the value is a formula, so a blank or a sum is read too.
    assert_eq!(clean("x[1..2](0)=+ [j]"), clean("x[1..2](0)=[j]"));
    assert_eq!(codes("x[1..2](0)=+[j]+1"), []);
    // After a plain `(0)=`, and in an array line that a comment follows, XPPAUT
    // starts at 0. The other forms PhaseCont refuses as it does `+ 3`.
    for text in [
        "x(0)=+[j]",
        "x[1..2](0)=+[j] # c",
        "par a[1..2]=+ [j]",
        "par a[1..2]=++[j]",
    ] {
        assert!(!codes(text).is_empty(), "{text}");
    }
}

#[test]
fn a_plus_in_a_start_value_says_that_xppaut_starts_at_zero() {
    let d = one("x(0)=+1.5");
    assert_eq!(d.code, BAD_VALUE);
    assert_eq!(d.span, sp(5, 9));
    assert!(d.message.contains("starts `x` at 0"), "{}", d.message);
    assert_eq!(
        d.fix_it,
        Some(FixIt {
            span: sp(5, 6),
            replacement: String::new(),
        })
    );
}

#[test]
fn a_name_or_a_number_in_brackets_after_a_derivative_is_dropped_as_in_xppaut() {
    // XPPAUT 8.5.2 runs `x'(t)=-x` and `dx/dt(t)=-x` as `x'=-x` (measured
    // 2026-12-24).
    for (text, plain) in [
        ("x'(t)=-x", "x'=-x"),
        ("X'(T)=-x", "X'=-x"),
        ("x' ( t ) = -x", "x'=-x"),
        ("x'(s)=-x", "x'=-x"),
        ("dx/dt(t)=-x", "dx/dt=-x"),
        ("dx/dt( s )=-x", "dx/dt=-x"),
        ("dy[2]/dt(t)=-y2", "dy[2]/dt=-y2"),
        ("y[2]'(t)=-y2", "y[2]'=-y2"),
        ("x'(2)=-x", "x'=-x"),
        ("x'(0)=-x", "x'=-x"),
        ("x'(.5)=-x", "x'=-x"),
        ("x'(1e3)=-x", "x'=-x"),
        ("x'(time)=-x", "x'=-x"),
        ("x'(x)=-x", "x'=-x"),
        ("dx/dt(2)=-x", "dx/dt=-x"),
        ("dx/dt(time)=-x", "dx/dt=-x"),
        ("dy[2]/dt(12.5)=-y2", "dy[2]/dt=-y2"),
    ] {
        assert_eq!(clean(text), clean(plain), "{text}");
    }
    assert_eq!(
        clean("%[1..2]\ndy[j]/dt(t)=-y[j]\nx[j]'(t)=1\n%"),
        clean("%[1..2]\ndy[j]/dt=-y[j]\nx[j]'=1\n%")
    );
}

#[test]
fn other_text_in_brackets_after_a_derivative_stays_an_error() {
    for text in [
        "x'(-1)=-x",
        "x'()=-x",
        "x'(t+1)=-x",
        "x'(t,s)=-x",
        "x'(t) -x",
        "x'(t)(t)=-x",
    ] {
        assert_eq!(codes(text), vec![MALFORMED_STATEMENT], "{text}");
    }
    for text in ["dx/dt(t+1)=-x", "dx/dt()=-x", "dy[2]/dt(-1)=-y2"] {
        assert_eq!(codes(text), vec![UNRECOGNIZED_STATEMENT], "{text}");
    }
    // XPPAUT refuses these two as well: it reads `x(t)` as a Volterra equation.
    for text in ["x(t)'=-x", "dx(t)/dt=-x"] {
        assert_ne!(codes(text), Vec::<Code>::new(), "{text}");
    }
}

#[test]
fn a_blank_before_the_slash_of_a_range_derivative_stays_an_error() {
    // XPPAUT 8.5.2 refuses the file (measured 2026-12-24).
    assert_eq!(codes("dy[1..2] /dt=1"), vec![UNRECOGNIZED_STATEMENT]);
    assert_eq!(clean("dy[1..2]/dt=1").len(), 1);
}

#[test]
fn a_blank_after_the_index_of_a_function_array_stays_an_error() {
    // XPPAUT 8.5.2 refuses `f[1..2] (u)=u` (measured 2026-12-24).
    check_one(
        "f[1..2] (u)=u",
        MALFORMED_STATEMENT,
        (7, 8),
        Some(((7, 8), "")),
    );
}

#[test]
fn the_writer_keeps_function_arrays_and_range_derivatives() {
    let text = "f[1..3](u)=u*[j]\ndy[1..2]/dt=-y[j]\ndz[3..1]/dt=1\n%[1..2]\ng[j](u)=u\n\
                dw[j]/dt=1\n%\n";
    let (model, diags) = parse_all(text);
    assert!(diags.is_empty(), "{diags:#?}");
    let written = crate::writer::write(&model);
    assert_eq!(written, text);
    assert_eq!(stmts(&written), stmts(text));
}

#[test]
fn an_option_in_the_comment_of_an_options_line_warns() {
    // XPPAUT 8.5.2 reads the words of this comment as options (measured
    // 2026-12-24): `# meth=discrete` makes it iterate a map.
    for (text, word) in [
        ("@ total=1 # meth=discrete", "meth=discrete"),
        ("@ total=1 # see total=4 here", "total=4"),
        ("@ total=1 # # TOTAL=4", "TOTAL=4"),
        ("@ total=1 # a,total=4,b", "total=4"),
        ("@ total=1 # total=abc dt=1", "total=abc"),
        ("@ total=1,# dt=.5, total=4", "dt=.5"),
        ("@ total=1 # a total=4\tb", "total=4\tb"),
    ] {
        check_one(text, COMMENT_OPTION, at(text, word), None);
        let d = one(text);
        assert!(d.message.contains("XPPAUT 8.5.2 reads"), "{}", d.message);
        let kinds: Vec<StmtKind> = stmts(text).into_iter().map(|s| s.kind).collect();
        assert!(
            matches!(&kinds[..], [StmtKind::Options { entries }] if entries.len() == 1),
            "{text:?}: {kinds:#?}"
        );
    }
}

#[test]
fn a_comment_that_xppaut_reads_no_option_in_gives_nothing() {
    for text in [
        "@ total=1 # a note",
        "@ total=1 #total=4",
        "@ dt=.5#total=4",
        "@ total=1 # total = 4",
        "@ total=1 # total= 4",
        "@ total=1 # total =4",
        "@ total=1 # (total=4)",
        "@ total=1 # a;total=4",
        "@ total=1 # total:4",
        "@ total=1 # k=4",
        "@ total=1 # a\ttotal=4",
        "@ total=1\n# total=4",
    ] {
        clean(text);
    }
    assert_eq!(codes("x'=1 # total=4"), vec![DROPPED_COMMENT]);
    assert_eq!(codes(" @ total=1 # total=4"), vec![XPPAUT_DROPS]);
    // The first line of a file is exempt from the backslash rule, so these have
    // one line in front.
    let text = "x'=1\n@ total=1 # note \\\n,dt=0.5,meth=euler";
    assert_eq!(codes(text), vec![BACKSLASH_COMMENT]);
    let text = "x'=1\n@ total=1 # total=4 \\\n,dt=0.5";
    let mut both = codes(text);
    both.sort_by_key(|c| c.0);
    assert_eq!(both, vec![BACKSLASH_COMMENT, COMMENT_OPTION]);
}
