use super::*;
use crate::ast::{BinaryOp as B, DUMMY_SPAN, Ident, Index, IndexOp, UnaryOp};
use crate::diag::FixIt;
use crate::diag::{CODES, Severity};
use crate::lexer::TokenKind;

const F: FileId = FileId(0);

/// The longest diagnostic message any input may produce, in bytes. A
/// message quotes at most four pieces of source, each cut to `QUOTE_MAX`
/// bytes, around less than 100 bytes of fixed text.
const MESSAGE_MAX: usize = 340;

fn parse(text: &str) -> (Expr, Vec<Diagnostic>) {
    parse_expr_text(F, text)
}

fn tree(text: &str) -> Expr {
    parse(text).0.strip_spans()
}

fn codes(text: &str) -> Vec<Code> {
    parse(text).1.iter().map(|d| d.code).collect()
}

/// The tree of `text`, which must parse with no diagnostic at all.
fn clean(text: &str) -> Expr {
    let (e, diags) = parse(text);
    assert!(diags.is_empty(), "{text:?}: {diags:#?}");
    e.strip_spans()
}

fn sp(start: usize, end: usize) -> Span {
    Span::new(F, start, end)
}

fn n(text: &str) -> Expr {
    Expr::Num {
        value: text.parse().unwrap(),
        text: text.into(),
        span: DUMMY_SPAN,
    }
}

fn ident(text: &str, index: Option<Index>) -> Ident {
    Ident::new(
        text,
        &text.to_ascii_lowercase(),
        index.map(Box::new),
        DUMMY_SPAN,
    )
}

fn v(text: &str) -> Expr {
    Expr::Name(ident(text, None))
}

fn vi(text: &str, index: Index) -> Expr {
    Expr::Name(ident(text, Some(index)))
}

fn var(op: IndexOp, n: u32) -> Index {
    Index::Var {
        op,
        n,
        span: DUMMY_SPAN,
    }
}

fn fixed(n: u32) -> Index {
    Index::Fixed {
        n,
        span: DUMMY_SPAN,
    }
}

fn range(start: u32, end: u32) -> Index {
    Index::Range {
        start,
        end,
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

fn imp(lhs: Expr, rhs: Expr) -> Expr {
    Expr::Binary {
        op: B::Mul,
        lhs: Box::new(lhs),
        rhs: Box::new(rhs),
        implicit: true,
        span: DUMMY_SPAN,
    }
}

fn un(op: UnaryOp, operand: Expr) -> Expr {
    Expr::Unary {
        op,
        operand: Box::new(operand),
        span: DUMMY_SPAN,
    }
}

fn neg(e: Expr) -> Expr {
    un(UnaryOp::Neg, e)
}

fn not(e: Expr) -> Expr {
    un(UnaryOp::Not, e)
}

fn call(name: &str, args: Vec<Expr>) -> Expr {
    Expr::Call {
        name: Box::new(ident(name, None)),
        args,
        span: DUMMY_SPAN,
    }
}

fn if_(cond: Expr, then: Expr, else_: Expr) -> Expr {
    Expr::If {
        cond: Box::new(cond),
        then: Box::new(then),
        else_: Box::new(else_),
        span: DUMMY_SPAN,
    }
}

fn err() -> Expr {
    Expr::Error { span: DUMMY_SPAN }
}

/// The one diagnostic of `text`.
fn one(text: &str) -> Diagnostic {
    let (_, diags) = parse(text);
    assert_eq!(diags.len(), 1, "{text:?}: {diags:#?}");
    diags.into_iter().next().unwrap()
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
}

// ---------------------------------------------------------------------------
// The measured precedence table in language.md.

/// Each row: text, tree, and whether one precedence warning fires.
fn table() -> Vec<(&'static str, Expr, bool)> {
    let x = || v("x");
    vec![
        (
            "1|0+1",
            bin(B::Add, bin(B::Or, n("1"), n("0")), n("1")),
            true,
        ),
        (
            "2+1|0",
            bin(B::Or, bin(B::Add, n("2"), n("1")), n("0")),
            true,
        ),
        (
            "2*1&1",
            bin(B::And, bin(B::Mul, n("2"), n("1")), n("1")),
            true,
        ),
        (
            "1&1*2",
            bin(B::Mul, bin(B::And, n("1"), n("1")), n("2")),
            true,
        ),
        (
            "3>2>1",
            bin(B::Gt, bin(B::Gt, n("3"), n("2")), n("1")),
            false,
        ),
        (
            "2==2>1",
            bin(B::Gt, bin(B::Eq, n("2"), n("2")), n("1")),
            false,
        ),
        (
            "2^3^2",
            bin(B::Pow, bin(B::Pow, n("2"), n("3")), n("2")),
            true,
        ),
        (
            "2**3**2",
            bin(B::StarStar, bin(B::StarStar, n("2"), n("3")), n("2")),
            true,
        ),
        ("-x^2", neg(bin(B::Pow, x(), n("2"))), false),
        ("-x>2", neg(bin(B::Gt, x(), n("2"))), true),
        ("-x*2", bin(B::Mul, neg(x()), n("2")), false),
        ("-2&1", bin(B::And, neg(n("2")), n("1")), false),
        ("not 0+1", bin(B::Add, not(n("0")), n("1")), false),
        ("not 1>2", not(bin(B::Gt, n("1"), n("2"))), false),
        (
            "2*3>5",
            bin(B::Mul, n("2"), bin(B::Gt, n("3"), n("5"))),
            true,
        ),
        (
            "3>2+5",
            bin(B::Add, bin(B::Gt, n("3"), n("2")), n("5")),
            true,
        ),
        (
            "2^3>9",
            bin(B::Gt, bin(B::Pow, n("2"), n("3")), n("9")),
            false,
        ),
    ]
}

#[test]
fn measured_precedence_table() {
    for (text, expected, warns) in table() {
        let (e, diags) = parse(text);
        assert_eq!(e.strip_spans(), expected, "{text:?}");
        let want = if warns { vec![PRECEDENCE] } else { vec![] };
        let got: Vec<Code> = diags.iter().map(|d| d.code).collect();
        assert_eq!(got, want, "{text:?}: {diags:#?}");
    }
}

#[test]
fn parenthesized_forms_do_not_warn_and_give_the_same_tree() {
    let pairs = [
        ("(1|0)+1", "1|0+1"),
        ("(2+1)|0", "2+1|0"),
        ("(2*1)&1", "2*1&1"),
        ("(1&1)*2", "1&1*2"),
        ("(2^3)^2", "2^3^2"),
        ("(2**3)**2", "2**3**2"),
        ("-(x>2)", "-x>2"),
        ("2*(3>5)", "2*3>5"),
        ("(3>2)+5", "3>2+5"),
    ];
    for (with, without) in pairs {
        assert_eq!(clean(with), tree(without), "{with:?}");
    }
    assert_eq!(clean("(2*x)"), clean("2*x"));
    clean("(2*x)>1");
    clean("2*(x>1)");
    clean("(a&b)+c");
    clean("a&(b+c)");
    clean("2^(3^2)");
}

#[test]
fn comparisons_under_and_or_do_not_warn() {
    assert_eq!(
        clean("x>1&y<2|z==3"),
        bin(
            B::Or,
            bin(
                B::And,
                bin(B::Gt, v("x"), n("1")),
                bin(B::Lt, v("y"), n("2"))
            ),
            bin(B::Eq, v("z"), n("3"))
        )
    );
    clean("a&b|c");
}

#[test]
fn levels_are_left_associative() {
    assert_eq!(
        clean("1-2+3"),
        bin(B::Add, bin(B::Sub, n("1"), n("2")), n("3"))
    );
    assert_eq!(
        clean("8/4*2"),
        bin(B::Mul, bin(B::Div, n("8"), n("4")), n("2"))
    );
    assert_eq!(
        clean("1<=2>=3"),
        bin(B::Ge, bin(B::Le, n("1"), n("2")), n("3"))
    );
    assert_eq!(
        clean("1+2*3"),
        bin(B::Add, n("1"), bin(B::Mul, n("2"), n("3")))
    );
}

#[test]
fn precedence_warning_spans_and_fix_its() {
    // The fix-it wraps the operand that XPPAUT reads as a unit.
    check_one("2*x>1", PRECEDENCE, (0, 5), Some(((2, 5), "(x>1)")));
    check_one("-x>2", PRECEDENCE, (0, 4), Some(((1, 4), "(x>2)")));
    check_one("a|b+c", PRECEDENCE, (0, 5), Some(((0, 3), "(a|b)")));
    check_one("a+b|c", PRECEDENCE, (0, 5), Some(((0, 3), "(a+b)")));
    check_one("a&b+c", PRECEDENCE, (0, 5), Some(((0, 3), "(a&b)")));
    check_one("a+b&c", PRECEDENCE, (0, 5), Some(((2, 5), "(b&c)")));
    check_one("a*b&c", PRECEDENCE, (0, 5), Some(((0, 3), "(a*b)")));
    check_one("a^b^c", PRECEDENCE, (0, 5), Some(((0, 3), "(a^b)")));
    let d = one("2*x>1");
    assert!(d.message.contains("2*(x>1)"), "{}", d.message);
    let d = one("a^b^c");
    assert!(d.message.contains("(a^b)^c"), "{}", d.message);
}

#[test]
fn implicit_multiplication_counts_as_arithmetic_next_to_and() {
    let (e, diags) = parse("2x&1");
    assert_eq!(e.strip_spans(), bin(B::And, imp(n("2"), v("x")), n("1")));
    let got: Vec<Code> = diags.iter().map(|d| d.code).collect();
    assert_eq!(got, vec![PORTABILITY, PRECEDENCE]);
}

// ---------------------------------------------------------------------------
// Prefix operators.

#[test]
fn prefix_at_a_start_is_accepted() {
    assert_eq!(clean("-x"), neg(v("x")));
    assert_eq!(clean("(-3)"), neg(n("3")));
    assert_eq!(clean("f(-1,-2)"), call("f", vec![neg(n("1")), neg(n("2"))]));
    assert_eq!(
        clean("if(-x)then(-1)else(-2)"),
        if_(neg(v("x")), neg(n("1")), neg(n("2")))
    );
    assert_eq!(clean("not(x)"), not(v("x")));
    assert_eq!(clean("not 0"), not(n("0")));
    assert_eq!(clean("(not 0)"), not(n("0")));
}

#[test]
fn a_sign_after_an_operator_is_read_as_xppaut_reads_it() {
    // Each pair was compared as values in XPPAUT 8.5.2 on 2026-12-24.
    for (text, meaning) in [
        ("2*-3", "2*(-3)"),
        ("2+-1", "2+(-1)"),
        ("2^-1", "2^(-1)"),
        ("2**-1", "2**(-1)"),
        ("--2", "-(-2)"),
        ("---a", "-(-(-a))"),
        ("x - -1", "x-(-1)"),
        ("a/-b*c", "(a/(-b))*c"),
        ("a*-2^2", "a*(-(2^2))"),
        ("a&-b", "a&(-b)"),
        ("a|-b", "a|(-b)"),
        ("a==-b", "a==(-b)"),
        ("a>-1", "a>(-1)"),
        ("a<=-b", "a<=(-b)"),
        ("2^-a*b+c", "((2^(-a))*b)+c"),
    ] {
        assert_eq!(tree(text), tree(meaning), "{text}");
        assert!(codes(text).is_empty(), "{text}: {:?}", codes(text));
    }
}

#[test]
fn a_sign_takes_the_comparisons_and_powers_that_follow_it() {
    // As with a sign at the start, the sign binds looser than `<` and `^`.
    // Every row was compared as values in XPPAUT 8.5.2 on 2026-12-24.
    for (text, meaning) in [
        ("a^-b^c", "a^(-(b^c))"),
        ("a^-b^-a", "a^(-(b^(-a)))"),
        ("a^b^-c^z", "(a^b)^(-(c^z))"),
        ("a^-b<c", "a^(-(b<c))"),
        ("a*-b<c", "a*(-(b<c))"),
        ("a<-b<c", "a<(-(b<c))"),
        ("a+-b<c", "a+(-(b<c))"),
        ("a*-b^c", "a*(-(b^c))"),
        ("a^-b*c", "(a^(-b))*c"),
    ] {
        assert_eq!(tree(text), tree(meaning), "{text}");
    }
    // A comparison that a sign takes is warned, as at the start.
    check_one("2*-x>1", PRECEDENCE, (2, 6), Some(((3, 6), "(x>1)")));
    // Powers group to the left, so a power that a sign takes after `^` is
    // warned: the fix keeps the reading.
    check_one("a^-b^c", PRECEDENCE, (2, 6), Some(((2, 6), "(-b^c)")));
    check_one("a**-b**c", PRECEDENCE, (3, 8), Some(((3, 8), "(-b**c)")));
    clean("a^-(b^c)");
    clean("a^-b");
    clean("a*-b^c");
}

#[test]
fn not_after_an_operator_is_still_an_error_with_a_fix_it() {
    // XPPAUT 8.5.2 computes a wrong value for these.
    check_one(
        "0&not 0",
        MISPLACED_PREFIX,
        (2, 7),
        Some(((2, 7), "(not 0)")),
    );
    assert_eq!(tree("0&not 0"), bin(B::And, n("0"), not(n("0"))));
    check_one(
        "5*not 0",
        MISPLACED_PREFIX,
        (2, 7),
        Some(((2, 7), "(not 0)")),
    );
    check_one(
        "2^not 0",
        MISPLACED_PREFIX,
        (2, 7),
        Some(((2, 7), "(not 0)")),
    );
    assert_eq!(tree("2^not 0"), bin(B::Pow, n("2"), not(n("0"))));
    check_one(
        "-not 0",
        MISPLACED_PREFIX,
        (1, 6),
        Some(((1, 6), "(not 0)")),
    );
    assert_eq!(tree("-not 0"), neg(not(n("0"))));
    check_one(
        "not not 0",
        MISPLACED_PREFIX,
        (4, 9),
        Some(((4, 9), "(not 0)")),
    );
    assert_eq!(tree("not not 0"), not(not(n("0"))));
    // XPPAUT 8.5.2 refuses a sign right after `not`.
    check_one("not -a", MISPLACED_PREFIX, (4, 6), Some(((4, 6), "(-a)")));
    assert!(one("not -a").message.contains("after `not`"));
}

#[test]
fn a_plus_after_an_operator_is_dropped() {
    for (text, meaning) in [
        ("2*+3", "2*3"),
        ("2^+3", "2^3"),
        ("a-+b", "a-b"),
        ("a<+b^c", "a<b^c"),
        ("-+a", "-a"),
        ("a*+-+-b", "a*(-(-b))"),
        ("a^-+b", "a^(-b)"),
    ] {
        assert_eq!(tree(text), tree(meaning), "{text}");
        assert!(!codes(text).contains(&UNARY_PLUS), "{text}");
    }
}

#[test]
fn a_leading_plus_is_dropped_as_in_xppaut() {
    // XPPAUT 8.5.2 reads a `+` in each of these places and drops it
    // (measured 2026-12-24).
    for (text, meaning) in [
        ("+x", "x"),
        ("+ x", "x"),
        ("(+x)", "x"),
        ("2+(+x)", "2+x"),
        ("f(1,+x)", "f(1,x)"),
        ("f(+1,x)", "f(1,x)"),
        ("++x", "x"),
        ("+++x", "x"),
        ("+-x", "-x"),
        ("+-+x", "-x"),
        ("+x^2", "x^2"),
        ("+(x)", "x"),
        ("+sin(x)", "sin(x)"),
        ("not(+x)", "not(x)"),
        ("+not(0)", "not(0)"),
        ("if(+x>0)then(+1)else(+2)", "if(x>0)then(1)else(2)"),
        ("(+(+x))", "x"),
    ] {
        assert_eq!(clean(text), clean(meaning), "{text}");
    }
}

#[test]
fn a_plus_right_after_not_stays_an_error() {
    // XPPAUT 8.5.2 refuses `not +x` (`Illegal syntax`).
    check_one("not +x", UNARY_PLUS, (4, 5), Some(((4, 5), "")));
    assert!(one("not +x").message.contains("after `not`"));
    assert_eq!(codes("not ++x"), vec![UNARY_PLUS, UNARY_PLUS]);
    assert_eq!(codes("NOT +x"), vec![UNARY_PLUS]);
    // What is not a formula stays an error.
    for text in ["+", "(+)", "x+", "+*2", "x*+*2"] {
        assert!(!codes(text).is_empty(), "{text}");
    }
}

// ---------------------------------------------------------------------------
// Blanks.

#[test]
fn blanks_that_split_a_token_are_errors() {
    check_one("2 x", BLANK_IN_TOKEN, (1, 2), Some(((1, 2), "")));
    assert_eq!(tree("2 x"), imp(n("2"), v("x")));
    check_one("a x", BLANK_IN_TOKEN, (1, 2), Some(((1, 2), "")));
    assert_eq!(tree("a x"), imp(v("a"), v("x")));
    check_one("1 2", BLANK_IN_TOKEN, (1, 2), Some(((1, 2), "")));
    check_one("1. 5", BLANK_IN_TOKEN, (2, 3), Some(((2, 3), "")));
    check_one("si n(0)", BLANK_IN_TOKEN, (2, 3), Some(((2, 3), "")));
    assert_eq!(tree("si n(0)"), imp(v("si"), call("n", vec![n("0")])));
    check_one("x * * 2", BLANK_IN_TOKEN, (3, 4), Some(((3, 4), "")));
    assert_eq!(tree("x * * 2"), bin(B::StarStar, v("x"), n("2")));
    check_one("3< =3", BLANK_IN_TOKEN, (2, 3), Some(((2, 3), "")));
    assert_eq!(tree("3< =3"), bin(B::Le, n("3"), n("3")));
    check_one("3>  =3", BLANK_IN_TOKEN, (2, 4), Some(((2, 4), "")));
    assert_eq!(tree("3> =3"), bin(B::Ge, n("3"), n("3")));
    check_one("3= =3", BLANK_IN_TOKEN, (2, 3), Some(((2, 3), "")));
    assert_eq!(tree("3= =3"), bin(B::Eq, n("3"), n("3")));
}

#[test]
fn blank_split_pairs_do_not_also_warn_about_portability() {
    // `2 x` is reported once, as a blank error, not as implicit multiplication.
    assert_eq!(codes("2 x"), vec![BLANK_IN_TOKEN]);
}

#[test]
fn blanks_between_ordinary_tokens_are_fine() {
    assert_eq!(clean(" 1 + 2 * x "), clean("1+2*x"));
    assert_eq!(clean("not 0"), not(n("0")));
    assert_eq!(
        clean("if (x) then (1) else (2)"),
        if_(v("x"), n("1"), n("2"))
    );
    assert_eq!(clean("sin (x)"), call("sin", vec![v("x")]));
    assert_eq!(clean("sin (x)"), clean("sin(x)"));
    assert_eq!(clean("x ** 2"), bin(B::StarStar, v("x"), n("2")));
    assert_eq!(clean("3 <= 3"), bin(B::Le, n("3"), n("3")));
}

// ---------------------------------------------------------------------------
// `!`, `!=` and `=`.

#[test]
fn bang_equals_is_an_error_read_as_equals() {
    check_one("a!=b", BANG_OPERATOR, (1, 3), None);
    assert!(one("a!=b").message.contains("not(a==b)"));
    assert_eq!(tree("a!=b"), bin(B::Eq, v("a"), v("b")));
}

#[test]
fn lone_bang_is_an_error() {
    check_one("!x", BANG_OPERATOR, (0, 1), None);
    assert_eq!(tree("!x"), v("x"));
    check_one("a ! b", BANG_OPERATOR, (2, 3), None);
}

#[test]
fn equals_in_an_expression_is_an_error_read_as_double_equals() {
    check_one("a=b", EQUALS_IN_EXPRESSION, (1, 2), Some(((1, 2), "==")));
    assert_eq!(tree("a=b"), bin(B::Eq, v("a"), v("b")));
}

// ---------------------------------------------------------------------------
// Implicit multiplication.

#[test]
fn implicit_multiplication_binds_at_level_two() {
    let (e, diags) = parse("2v^2(1-w)");
    assert_eq!(
        e.strip_spans(),
        imp(
            imp(n("2"), bin(B::Pow, v("v"), n("2"))),
            bin(B::Sub, n("1"), v("w"))
        )
    );
    let got: Vec<Code> = diags.iter().map(|d| d.code).collect();
    assert_eq!(got, vec![PORTABILITY, PORTABILITY]);
    assert_eq!(tree("2P.E."), imp(n("2"), v("P.E.")));
    assert_eq!(tree("2exp(x)"), imp(n("2"), call("exp", vec![v("x")])));
    assert_eq!(tree("2e-3x"), imp(n("2e-3"), v("x")));
    assert_eq!(tree("3x+1"), bin(B::Add, imp(n("3"), v("x")), n("1")));
    assert_eq!(tree("-2x"), imp(neg(n("2")), v("x")));
}

#[test]
fn implicit_multiplication_warning() {
    check_one("2x", PORTABILITY, (0, 2), Some(((1, 1), "*")));
    let d = one("2x");
    assert!(d.message.contains("XPPAUT 8.0 rejects"), "{}", d.message);
    assert!(
        d.message.contains("implicit multiplication"),
        "{}",
        d.message
    );
    check_one("2(x)", PORTABILITY, (0, 4), Some(((1, 1), "*")));
    check_one("2e-3x", PORTABILITY, (0, 5), Some(((4, 4), "*")));
}

#[test]
fn implicit_multiplication_after_a_division_says_how_it_reads() {
    let d = one("a/2v");
    assert_eq!(d.code, PORTABILITY);
    assert_eq!(d.fix_it.as_ref().unwrap().span, sp(3, 3));
    assert!(d.message.contains("(a/2)*v"), "{}", d.message);
    assert_eq!(tree("a/2v"), imp(bin(B::Div, v("a"), n("2")), v("v")));
    let d = one("a/2(b+c)");
    assert!(d.message.contains("(a/2)*(b+c)"), "{}", d.message);
    assert!(!one("a*2v").message.contains("reads as"));
}

#[test]
fn only_a_number_multiplies_implicitly() {
    assert_eq!(clean("x(1)"), call("x", vec![n("1")]));
    check_one("2 (x)", MISSING_OPERATOR, (2, 3), Some(((2, 2), "*")));
    check_one("(a)(b)", MISSING_OPERATOR, (3, 4), Some(((3, 3), "*")));
    assert_eq!(tree("(a)(b)"), imp(v("a"), v("b")));
    check_one("x[j] y", MISSING_OPERATOR, (5, 6), Some(((5, 5), "*")));
}

// ---------------------------------------------------------------------------
// Calls and if.

#[test]
fn calls_take_any_number_of_arguments() {
    assert_eq!(clean("f()"), call("f", vec![]));
    assert_eq!(clean("Max(1,2,3)"), {
        let mut e = call("Max", vec![n("1"), n("2"), n("3")]);
        if let Expr::Call { name, .. } = &mut e {
            assert_eq!(name.key(), "max");
        }
        e
    });
    assert_eq!(
        clean("f(g(x),y+1)"),
        call(
            "f",
            vec![call("g", vec![v("x")]), bin(B::Add, v("y"), n("1"))]
        )
    );
}

#[test]
fn if_is_an_atom() {
    assert_eq!(
        clean("1+if(x>0)then(x)else(-x)*2"),
        bin(
            B::Add,
            n("1"),
            bin(
                B::Mul,
                if_(bin(B::Gt, v("x"), n("0")), v("x"), neg(v("x"))),
                n("2")
            )
        )
    );
    assert_eq!(clean("IF(x)THEN(1)ELSE(2)"), clean("if(x)then(1)else(2)"));
}

#[test]
fn malformed_if_is_one_error() {
    check_one("if(x)then(1)", MALFORMED_IF, (12, 12), None);
    check_one("if x", MALFORMED_IF, (3, 4), None);
    check_one("if(x)1 else(2)", MALFORMED_IF, (5, 6), None);
    check_one("if(x)then(1)els(2)", MALFORMED_IF, (12, 15), None);
    assert_eq!(tree("if(x)then(1)"), if_(v("x"), n("1"), err()));
}

// ---------------------------------------------------------------------------
// Index forms.

#[test]
fn index_forms_after_a_name() {
    assert_eq!(clean("x[j]"), vi("x", var(IndexOp::None, 0)));
    assert_eq!(clean("x[j+1]"), vi("x", var(IndexOp::Add, 1)));
    assert_eq!(clean("x[j-1]"), vi("x", var(IndexOp::Sub, 1)));
    assert_eq!(clean("x[J*2]"), vi("x", var(IndexOp::Mul, 2)));
    assert_eq!(clean("x[ j + 1 ]"), vi("x", var(IndexOp::Add, 1)));
    assert_eq!(clean("x[1..10]"), vi("x", range(1, 10)));
    assert_eq!(clean("x[10..1]"), vi("x", range(10, 1)));
    assert_eq!(clean("x[1 .. 3]"), vi("x", range(1, 3)));
    assert_eq!(
        clean("x[j]-x[j-1]"),
        bin(
            B::Sub,
            vi("x", var(IndexOp::None, 0)),
            vi("x", var(IndexOp::Sub, 1))
        )
    );
    assert_eq!(
        clean("f[j](x)"),
        Expr::Call {
            name: Box::new(ident("f", Some(var(IndexOp::None, 0)))),
            args: vec![v("x")],
            span: DUMMY_SPAN,
        }
    );
}

/// `J` is the index too, with a warning, since XPPAUT 8.5.2 reads it as 0.
#[test]
fn an_upper_case_index_is_the_same_form() {
    let (e, diags) = parse("x[J*2]");
    assert_eq!(e.strip_spans(), vi("x", var(IndexOp::Mul, 2)));
    let found: Vec<Code> = diags.iter().map(|d| d.code).collect();
    assert_eq!(found, [UPPER_CASE_INDEX]);
    assert_eq!(clean("x[ j + 1 ]"), vi("x", var(IndexOp::Add, 1)));
    assert_eq!(clean("x[1..10]"), vi("x", range(1, 10)));
    assert_eq!(clean("x[10..1]"), vi("x", range(10, 1)));
    assert_eq!(clean("x[1 .. 3]"), vi("x", range(1, 3)));
    assert_eq!(
        clean("x[j]-x[j-1]"),
        bin(
            B::Sub,
            vi("x", var(IndexOp::None, 0)),
            vi("x", var(IndexOp::Sub, 1))
        )
    );
    assert_eq!(
        clean("f[j](x)"),
        Expr::Call {
            name: Box::new(ident("f", Some(var(IndexOp::None, 0)))),
            args: vec![v("x")],
            span: DUMMY_SPAN,
        }
    );
}

#[test]
fn constant_index_after_a_name() {
    assert_eq!(clean("x[3]"), vi("x", fixed(3)));
    assert_eq!(clean("x[ 3 ]"), vi("x", fixed(3)));
    // The integer is read, so a leading zero does not make another name.
    assert_eq!(clean("x[03]"), vi("x", fixed(3)));
    assert_eq!(clean("x[0]"), vi("x", fixed(0)));
    assert_eq!(clean("x[4294967295]"), vi("x", fixed(4294967295)));
    assert_eq!(
        clean("flux[100]+y[2]"),
        bin(B::Add, vi("flux", fixed(100)), vi("y", fixed(2)))
    );
    assert_eq!(
        clean("g[2](4)"),
        Expr::Call {
            name: Box::new(ident("g", Some(fixed(2)))),
            args: vec![n("4")],
            span: DUMMY_SPAN,
        }
    );
    let (e, _) = parse("ab[12]");
    let Expr::Name(id) = e else { panic!() };
    assert_eq!(id.span, sp(0, 6));
    assert_eq!(id.index.unwrap().span(), sp(2, 6));
}

#[test]
fn bare_constant_index_is_an_error() {
    check_one("[3]", UNSUPPORTED_INDEX, (0, 3), None);
    assert_eq!(tree("[3]"), err());
    check_one("2*[3]", UNSUPPORTED_INDEX, (2, 5), None);
}

#[test]
fn bare_index_forms_are_operands() {
    assert_eq!(clean("[j]"), Expr::Index(var(IndexOp::None, 0)));
    assert_eq!(
        clean("2*[j+1]"),
        bin(B::Mul, n("2"), Expr::Index(var(IndexOp::Add, 1)))
    );
}

#[test]
fn index_spans() {
    let (e, _) = parse("ab[j+1]");
    let Expr::Name(id) = e else { panic!() };
    assert_eq!(id.span, sp(0, 7));
    assert_eq!(id.index.unwrap().span(), sp(2, 7));
}

#[test]
fn unsupported_index_forms() {
    for (text, end) in [
        ("x[-1]", 5),
        ("x[k]", 4),
        ("x[j/2]", 6),
        ("x[2+j]", 6),
        ("x[1.5]", 6),
        ("x[1.0]", 6),
        ("x[]", 3),
        ("x[j+k]", 6),
        ("x[j+1+2]", 8),
        ("x[1..]", 6),
        ("x[1e2]", 6),
        ("x[1+1]", 6),
        ("x[4294967296]", 13),
    ] {
        check_one(text, UNSUPPORTED_INDEX, (1, end), None);
        assert_eq!(tree(text), v("x"), "{text:?}");
    }
    // Recovery skips to the matching `]` and goes on.
    assert_eq!(
        codes("x[k]+y[k]"),
        vec![UNSUPPORTED_INDEX, UNSUPPORTED_INDEX]
    );
    check_one("[k]", UNSUPPORTED_INDEX, (0, 3), None);
    assert_eq!(tree("[k]"), err());
}

#[test]
fn unclosed_brackets() {
    check_one("x[j", UNCLOSED_DELIMITER, (1, 2), None);
    check_one("(1+2", UNCLOSED_DELIMITER, (0, 1), None);
    check_one("f(1,2", UNCLOSED_DELIMITER, (1, 2), None);
    assert_eq!(tree("(1+2"), bin(B::Add, n("1"), n("2")));
    assert_eq!(tree("f(1,2"), call("f", vec![n("1"), n("2")]));
}

#[test]
fn unclosed_brackets_in_call_arguments() {
    // The second `[` is an index form; the other two are unclosed, and the
    // call is still closed by its `)`.
    let text = "f([,[j],[)";
    let (e, diags) = parse(text);
    let got: Vec<(Code, Span)> = diags.iter().map(|d| (d.code, d.span)).collect();
    assert_eq!(
        got,
        vec![
            (UNCLOSED_DELIMITER, sp(2, 3)),
            (UNCLOSED_DELIMITER, sp(8, 9))
        ]
    );
    assert!(
        matches!(e, Expr::Call { ref args, .. } if args.len() == 3),
        "{e:#?}"
    );
}

/// What `parse_index` does at token `pos`: whether it gives an index, the
/// code and span of each diagnostic and where the cursor stops.
fn index_at(
    tokens: &[Token],
    text: &str,
    pos: usize,
    unmatched: &mut Vec<usize>,
) -> (bool, Vec<(Code, Span)>, usize) {
    let mut diags = Vec::new();
    let mut c = ExprCursor {
        tokens,
        pos,
        text,
        diags: &mut diags,
        unmatched,
    };
    let index = parse_index(&mut c);
    let stop = c.pos;
    let got = diags.iter().map(|d| (d.code, d.span)).collect();
    (index.is_some(), got, stop)
}

#[test]
fn the_unmatched_list_changes_no_result() {
    // The list of `[` known to have no `]` only saves a look-ahead. Take every
    // text of up to 6 of these symbols and every `[` in it, and compare what
    // `parse_index` does with an empty list (the plain look-ahead) with what
    // it does when one list is kept from `[` to `[`, in either direction.
    let symbols = ["[", "]", ",", ";", "\n", "j"];
    let mut texts = vec![String::new()];
    let mut from = 0;
    for _ in 0..6 {
        let to = texts.len();
        for i in from..to {
            for s in symbols {
                texts.push(format!("{}{s}", texts[i]));
            }
        }
        from = to;
    }
    let mut opens = 0;
    for text in &texts {
        let (tokens, _) = lex(F, text);
        let at: Vec<usize> = (0..tokens.len())
            .filter(|&i| tokens[i].kind == TokenKind::LBracket)
            .collect();
        opens += at.len();
        let mut forward = Vec::new();
        let mut backward = Vec::new();
        for &i in &at {
            let plain = index_at(&tokens, text, i, &mut Vec::new());
            assert_eq!(
                index_at(&tokens, text, i, &mut forward),
                plain,
                "{text:?} {i}"
            );
        }
        for &i in at.iter().rev() {
            let plain = index_at(&tokens, text, i, &mut Vec::new());
            assert_eq!(
                index_at(&tokens, text, i, &mut backward),
                plain,
                "{text:?} {i}"
            );
        }
    }
    assert!(opens > 50_000, "{opens}");
}

// ---------------------------------------------------------------------------
// Missing operands, stray tokens and recovery.

#[test]
fn missing_operands() {
    check_one("2*", EXPECTED_EXPRESSION, (2, 2), None);
    assert_eq!(tree("2*"), bin(B::Mul, n("2"), err()));
    check_one("*3", EXPECTED_EXPRESSION, (0, 1), None);
    assert_eq!(tree("*3"), bin(B::Mul, err(), n("3")));
    check_one("()", EXPECTED_EXPRESSION, (1, 2), None);
    assert_eq!(tree("()"), err());
    check_one("", EXPECTED_EXPRESSION, (0, 0), None);
    check_one("-", EXPECTED_EXPRESSION, (1, 1), None);
    check_one("f(1,)", EXPECTED_EXPRESSION, (4, 5), None);
    assert_eq!(tree("f(1,)"), call("f", vec![n("1"), err()]));
}

#[test]
fn unknown_tokens_are_not_reported_again() {
    // The lexer reports the stray `$` and the malformed number; the parser
    // adds nothing.
    let (e, diags) = parse("2*$");
    assert_eq!(diags.len(), 1);
    assert_eq!(diags[0].code, crate::lexer::STRAY_CHARACTER);
    assert_eq!(e.strip_spans(), bin(B::Mul, n("2"), err()));
    let (_, diags) = parse("2 $ 3");
    assert_eq!(diags.len(), 1);
    let (_, diags) = parse("1_000+x");
    assert_eq!(diags.len(), 1);
    assert_eq!(diags[0].code, crate::lexer::MALFORMED_NUMBER);
}

#[test]
fn unexpected_tokens() {
    check_one("a'b", UNEXPECTED_TOKEN, (1, 2), None);
    assert_eq!(tree("a'b"), v("a"));
    check_one("a % 2", UNEXPECTED_TOKEN, (2, 3), None);
    check_one("(a'b)+1", UNEXPECTED_TOKEN, (2, 3), None);
    assert_eq!(tree("(a'b)+1"), bin(B::Add, v("a"), n("1")));
    check_one("(a,b)", UNEXPECTED_TOKEN, (2, 3), None);
    // A leftover stop token is reported by parse_expr_text.
    check_one("1+2)", UNEXPECTED_TOKEN, (3, 4), None);
    check_one("1+2, 3", UNEXPECTED_TOKEN, (3, 4), None);
}

#[test]
fn one_expression_reports_every_independent_mistake() {
    let text = "2*not 3 + (a!=b) + (not +c) + 2 x";
    assert_eq!(
        codes(text),
        vec![MISPLACED_PREFIX, BANG_OPERATOR, UNARY_PLUS, BLANK_IN_TOKEN]
    );
    let text = "x * * 2 + 5*not 0 + y[k] + (a=b) + 2v";
    assert_eq!(
        codes(text),
        vec![
            BLANK_IN_TOKEN,
            MISPLACED_PREFIX,
            UNSUPPORTED_INDEX,
            EQUALS_IN_EXPRESSION,
            PORTABILITY
        ]
    );
    let text = "f(2*, -x^not 1, (1+2)";
    assert_eq!(
        codes(text),
        vec![UNCLOSED_DELIMITER, EXPECTED_EXPRESSION, MISPLACED_PREFIX]
    );
}

/// Parses with the slice parser from `pos` and returns the tree, the
/// position where it stopped and the diagnostics.
fn slice(text: &str, pos: usize) -> (Expr, usize, Vec<Diagnostic>) {
    let (tokens, _) = lex(F, text);
    let mut diags = Vec::new();
    let mut unmatched = Vec::new();
    let mut c = ExprCursor {
        tokens: &tokens,
        pos,
        text,
        diags: &mut diags,
        unmatched: &mut unmatched,
    };
    let e = parse_expr(&mut c);
    let stop = c.pos;
    (e.strip_spans(), stop, diags)
}

#[test]
fn slice_parser_stops_before_a_stop_token() {
    let cases: [(&str, usize, TokenKind); 8] = [
        ("1+2, 3", 3, TokenKind::Comma),
        ("1+2) 3", 3, TokenKind::RParen),
        ("x] 3", 1, TokenKind::RBracket),
        ("x} 3", 1, TokenKind::RBrace),
        ("x-1 {x=0}", 3, TokenKind::LBrace),
        ("x-1\ny", 3, TokenKind::Newline),
        ("x-1 # c", 3, TokenKind::Comment),
        ("x-1", 3, TokenKind::Eof),
    ];
    for (text, stop, kind) in cases {
        let (tokens, _) = lex(F, text);
        let (_, at, diags) = slice(text, 0);
        assert_eq!(at, stop, "{text:?}");
        assert_eq!(tokens[at].kind, kind, "{text:?}");
        assert!(diags.is_empty(), "{text:?}: {diags:#?}");
    }
    // Inside parentheses a comma or brace does not end the expression early.
    let (e, at, diags) = slice("f(1,2),3", 0);
    assert_eq!(e, call("f", vec![n("1"), n("2")]));
    assert_eq!(at, 6);
    assert!(diags.is_empty());
}

#[test]
fn slice_parser_start_counts_as_a_prefix_position() {
    // `x=-1` from a statement: the parser starts after `=`.
    let (e, at, diags) = slice("x=-1", 2);
    assert_eq!(e, neg(n("1")));
    assert_eq!(at, 4);
    assert!(diags.is_empty(), "{diags:#?}");
    let (_, _, diags) = slice("{x=-1}", 3);
    assert!(diags.is_empty(), "{diags:#?}");
}

#[test]
fn slice_parser_skips_junk_to_the_stop_token() {
    let (e, at, diags) = slice("a'b(c,d), 3", 0);
    assert_eq!(e, v("a"));
    assert_eq!(at, 8);
    assert_eq!(diags.len(), 1);
}

#[test]
fn slice_parser_survives_an_empty_or_short_token_list() {
    let mut diags = Vec::new();
    let mut unmatched = Vec::new();
    let mut c = ExprCursor {
        tokens: &[],
        pos: 0,
        text: "",
        diags: &mut diags,
        unmatched: &mut unmatched,
    };
    assert!(parse_expr(&mut c).is_error());
    // Every error node has a diagnostic, even this one.
    assert_eq!(diags.len(), 1);
    assert_eq!(diags[0].code, EXPECTED_EXPRESSION);
    let (tokens, _) = lex(F, "1");
    let mut c = ExprCursor {
        tokens: &tokens,
        pos: 7,
        text: "1",
        diags: &mut diags,
        unmatched: &mut unmatched,
    };
    assert!(parse_expr(&mut c).is_error());
}

#[test]
fn codes_are_registered_in_order() {
    let ours = [
        (EXPECTED_EXPRESSION, 4, Severity::Error),
        (MISSING_OPERATOR, 5, Severity::Error),
        (UNEXPECTED_TOKEN, 6, Severity::Error),
        (BANG_OPERATOR, 7, Severity::Error),
        (EQUALS_IN_EXPRESSION, 8, Severity::Error),
        (UNCLOSED_DELIMITER, 9, Severity::Error),
        (MISPLACED_PREFIX, 10, Severity::Error),
        (UNARY_PLUS, 11, Severity::Error),
        (BLANK_IN_TOKEN, 12, Severity::Error),
        (PORTABILITY, 13, Severity::Warning),
        (PRECEDENCE, 14, Severity::Warning),
        (UNSUPPORTED_INDEX, 15, Severity::Error),
        (MALFORMED_IF, 16, Severity::Error),
        (EXPRESSION_TOO_DEEP, 17, Severity::Error),
    ];
    for (code, number, severity) in ours {
        assert_eq!(code, Code(number));
        let entry = CODES.iter().find(|(c, _, _)| *c == code).unwrap();
        assert_eq!(entry.1, severity, "{code}");
    }
}

/// Every diagnostic and fix-it span lies inside the text, every node span
/// too, and parsing never panics.
fn check_spans(text: &str) {
    let (e, diags) = parse(text);
    let inside = |s: Span| {
        s.file == F
            && s.start() <= s.end()
            && s.end() <= text.len()
            && text.is_char_boundary(s.start())
            && text.is_char_boundary(s.end())
    };
    assert!(
        diags
            .windows(2)
            .all(|w| w[0].span.start() <= w[1].span.start()),
        "{text:?}: diagnostics out of source order: {diags:#?}"
    );
    for d in &diags {
        assert!(inside(d.span), "{text:?}: {d:#?}");
        if let Some(fix) = &d.fix_it {
            assert!(inside(fix.span), "{text:?}: {d:#?}");
        }
    }
    fn walk(e: &Expr, f: &dyn Fn(Span) -> bool, text: &str) {
        assert!(f(e.span()), "{text:?}: {e:#?}");
        match e {
            Expr::Unary { operand, .. } => walk(operand, f, text),
            Expr::Binary { lhs, rhs, .. } => {
                walk(lhs, f, text);
                walk(rhs, f, text);
            }
            Expr::Call { args, .. } => args.iter().for_each(|a| walk(a, f, text)),
            Expr::If {
                cond, then, else_, ..
            } => {
                walk(cond, f, text);
                walk(then, f, text);
                walk(else_, f, text);
            }
            _ => {}
        }
    }
    walk(&e, &inside, text);
}

#[test]
fn parser_keeps_spans_inside_the_text_on_every_short_string() {
    let alphabet = [
        "x", "2", "-", "+", "*", "(", ")", "[", "]", "j", "..", ",", " ", "not ", "if", "=", "!",
        "<", "^", "'", "$", "é",
    ];
    let mut frontier = vec![String::new()];
    check_spans("");
    for _ in 0..4 {
        let mut next = Vec::new();
        for s in &frontier {
            for a in alphabet {
                let mut t = s.clone();
                t.push_str(a);
                check_spans(&t);
                next.push(t);
            }
        }
        frontier = next;
    }
}

/// The height of a tree: 1 for a leaf, plus 1 per level of nodes above it.
fn height(e: &Expr) -> usize {
    match e {
        Expr::Unary { operand, .. } => 1 + height(operand),
        Expr::Binary { lhs, rhs, .. } => 1 + height(lhs).max(height(rhs)),
        Expr::Call { args, .. } => 1 + args.iter().map(height).max().unwrap_or(0),
        Expr::If {
            cond, then, else_, ..
        } => 1 + height(cond).max(height(then)).max(height(else_)),
        _ => 1,
    }
}

fn too_deep_count(diags: &[Diagnostic]) -> usize {
    diags
        .iter()
        .filter(|d| d.code == EXPRESSION_TOO_DEEP)
        .count()
}

#[test]
fn long_chains_and_deep_nesting_are_capped() {
    // Runs on the default 2 MB test thread. Without the cap the tree for
    // each of these is thousands of levels deep, and the recursive
    // `strip_spans`, `Clone` and `Drop` overflow the stack.
    let n = 10000;
    let inputs = [
        vec!["x"; n].join("+"),
        vec!["x"; n].join("^"),
        vec!["x"; n].join("*"),
        vec!["x"; n].join("<"),
        format!("{}x{}", "(".repeat(n), ")".repeat(n)),
        format!("{}x{}", "f(".repeat(n), ")".repeat(n)),
        format!("{}x", "-".repeat(n)),
        format!("{}0", "not ".repeat(n)),
        format!("{}x", "!".repeat(n)),
        format!("{}1", "2^".repeat(n)),
    ];
    for text in &inputs {
        let (e, diags) = parse(text);
        let head = &text[..20];
        assert_eq!(too_deep_count(&diags), 1, "{head:?}");
        assert!(height(&e) <= MAX_CHAIN, "{head:?}: {}", height(&e));
        let copy = e.clone();
        let stripped = e.strip_spans();
        drop(stripped);
        drop(copy);
        drop(e);
    }
}

#[test]
fn the_depth_limit_is_exact_for_a_chain() {
    let text = vec!["x"; MAX_CHAIN].join("+");
    let e = clean(&text);
    assert_eq!(height(&e), MAX_CHAIN);
    let text = vec!["x"; MAX_CHAIN + 1].join("+");
    let (e, diags) = parse(&text);
    assert_eq!(codes(&text), vec![EXPRESSION_TOO_DEEP]);
    assert_eq!(height(&e), MAX_CHAIN);
    // The diagnostic points at the operator that would go too deep.
    let at = 2 * MAX_CHAIN - 1;
    assert_eq!(diags[0].span, sp(at, at + 1));
}

#[test]
fn moderate_nesting_is_fine() {
    clean(&format!("{}x{}", "(".repeat(150), ")".repeat(150)));
    clean(&format!("{}x{}", "sin(".repeat(150), ")".repeat(150)));
    clean(&vec!["x"; 150].join("*"));
}

#[test]
fn mistakes_after_a_too_deep_part_are_not_lost_on_other_lines() {
    // The cap ends the expression, but a slice parser on the next line
    // starts fresh.
    let text = format!("{}\ny+1", vec!["x"; MAX_CHAIN + 100].join("+"));
    let (tokens, _) = lex(F, &text);
    let (_, at, diags) = slice(&text, 0);
    assert_eq!(too_deep_count(&diags), 1);
    assert_eq!(tokens[at].kind, TokenKind::Newline);
}

#[test]
fn messages_stay_short_on_long_input() {
    let sum = vec!["x"; 150].join("+");
    let long_a = "a".repeat(5000);
    let long_b = "b".repeat(5000);
    let inputs = [
        vec!["x"; 16000].join("^"),
        vec!["2x"; 16000].join("/"),
        vec!["2x"; 16000].join("*"),
        format!("({sum})*({sum})>({sum})"),
        format!("({sum})/2({sum})"),
        format!("({sum})^({sum})^({sum})"),
        format!("{long_a}+{long_b}&1"),
        format!("{long_a} {long_b}"),
        format!("(1){long_b}"),
        format!("x[{long_b}]"),
        format!("2*not {long_b}"),
        format!("{long_a}'"),
        // The worst case: four long quotes.
        format!("{long_a}/{}{long_b}", "2".repeat(100)),
        format!("if({long_a})then(1){long_b}"),
    ];
    for text in &inputs {
        let (_, diags) = parse(text);
        assert!(!diags.is_empty(), "{:?}", &text[..20]);
        for d in &diags {
            assert!(
                d.message.len() <= MESSAGE_MAX,
                "{:?}: {} bytes: {}",
                &text[..20],
                d.message.len(),
                d.message
            );
        }
    }
}

#[test]
fn long_quotes_are_cut_in_the_middle_at_char_boundaries() {
    assert_eq!(clip("short"), "short");
    let s = "é".repeat(100);
    let c = clip(&s);
    assert!(c.len() <= QUOTE_MAX + 3, "{}", c.len());
    assert!(c.contains("..."));
    assert!(c.starts_with('é') && c.ends_with('é'));
}

#[test]
fn semicolon_ends_an_expression_at_any_depth() {
    // `global 1 x-1 {x=0;y=1}`: the statement parser parses each value.
    let text = "x=0;y=1";
    let (tokens, _) = lex(F, text);
    let (e, at, diags) = slice(text, 2);
    assert_eq!(e, n("0"));
    assert_eq!(tokens[at].kind, TokenKind::Semicolon);
    assert_eq!(at, 3);
    assert!(diags.is_empty(), "{diags:#?}");
    let (e, at, diags) = slice(text, 6);
    assert_eq!(e, n("1"));
    assert_eq!(tokens[at].kind, TokenKind::Eof);
    assert!(diags.is_empty(), "{diags:#?}");
    // Inside parentheses too, so a missing `)` cannot swallow the rest.
    let text = "f(1;y=2";
    let (tokens, _) = lex(F, text);
    let (_, at, diags) = slice(text, 0);
    assert_eq!(tokens[at].kind, TokenKind::Semicolon);
    let got: Vec<Code> = diags.iter().map(|d| d.code).collect();
    assert_eq!(got, vec![UNCLOSED_DELIMITER]);
    // No false `=` or precedence diagnostics from the next assignment.
    assert_eq!(codes("x;y=1"), vec![UNEXPECTED_TOKEN]);
}

#[test]
fn no_precedence_warning_on_recovered_nodes() {
    // The lexer reports `$`; nothing else is said about it.
    let (_, diags) = parse("2*$>1+2");
    assert_eq!(diags.len(), 1, "{diags:#?}");
    assert_eq!(diags[0].code, crate::lexer::STRAY_CHARACTER);
    assert_eq!(codes("a x>1"), vec![BLANK_IN_TOKEN]);
    assert_eq!(codes("a!=b+1"), vec![BANG_OPERATOR]);
    assert_eq!(codes("a=b+1"), vec![EQUALS_IN_EXPRESSION]);
    assert_eq!(codes("2*not x>1"), vec![MISPLACED_PREFIX]);
    assert_eq!(codes("3< =3+1"), vec![BLANK_IN_TOKEN]);
    // A valid operand next to a recovered one still has no warning, but a
    // valid expression elsewhere in the line keeps its own.
    assert_eq!(
        codes("(a=b)+(2*x>1)"),
        vec![EQUALS_IN_EXPRESSION, PRECEDENCE]
    );
}

#[test]
fn precedence_message_does_not_claim_what_xppaut_does_for_implicit_products() {
    let (_, diags) = parse("2x>1");
    assert_eq!(
        diags.iter().map(|d| d.code).collect::<Vec<_>>(),
        vec![PORTABILITY, PRECEDENCE]
    );
    assert!(!diags[1].message.contains("XPPAUT"), "{}", diags[1].message);
    assert!(diags[1].message.contains("2(x>1)"), "{}", diags[1].message);
}

#[test]
fn a_power_chain_warns_once() {
    check_one("a^b^c^d", PRECEDENCE, (0, 7), Some(((0, 5), "((a^b)^c)")));
    assert!(one("a^b^c^d").message.contains("((a^b)^c)^d"));
    check_one("a**b^c", PRECEDENCE, (0, 6), Some(((0, 4), "(a**b)")));
    check_one("(a^b)^c^d", PRECEDENCE, (0, 9), Some(((0, 7), "((a^b)^c)")));
    clean("a^(b^c)");
    clean("(a^b)^c");
    assert_eq!(
        codes(&vec!["x"; 50].join("^")),
        vec![PRECEDENCE],
        "one warning for the whole chain"
    );
}

#[test]
fn implicit_multiplication_warning_is_local() {
    check_one("y*2x", PORTABILITY, (2, 4), Some(((3, 3), "*")));
    check_one("a+b*c*2x", PORTABILITY, (6, 8), Some(((7, 7), "*")));
    let d = one("a+b*c*2x");
    assert!(d.message.contains("`2*x`"), "{}", d.message);
    assert!(!d.message.contains("b*c"), "{}", d.message);
}

#[test]
fn malformed_if_keeps_parsing_after_an_operator() {
    assert_eq!(
        codes("if(x)then(1) + 2*not 3"),
        vec![MALFORMED_IF, MISPLACED_PREFIX]
    );
    assert_eq!(
        tree("if(x)then(1)+2"),
        bin(B::Add, if_(v("x"), n("1"), err()), n("2"))
    );
    // A token that cannot go on still skips the rest.
    assert_eq!(codes("if(x)then(1) 2*not 3"), vec![MALFORMED_IF]);
}

#[test]
fn bare_range_is_an_error() {
    check_one("[1..3]", UNSUPPORTED_INDEX, (0, 6), None);
    assert_eq!(tree("[1..3]"), err());
    check_one("2*[1..3]", UNSUPPORTED_INDEX, (2, 8), None);
    // A range after a name is fine (`global 1 x[1..5]-1 {x[j]=0}`).
    clean("x[1..5]-1");
}

#[test]
fn parse_expr_text_accepts_a_trailing_line_end() {
    clean("x+1\r\n");
    clean("x+1\n\n");
    let (_, diags) = parse("x+\r\n1");
    let got: Vec<(Code, Span)> = diags.iter().map(|d| (d.code, d.span)).collect();
    assert_eq!(
        got,
        vec![
            (EXPECTED_EXPRESSION, sp(2, 4)),
            (UNEXPECTED_TOKEN, sp(4, 5))
        ]
    );
}

#[test]
fn diagnostics_come_in_source_order() {
    let (_, diags) = parse("2 not x");
    let got: Vec<(Code, Span)> = diags.iter().map(|d| (d.code, d.span)).collect();
    assert_eq!(
        got,
        vec![(BLANK_IN_TOKEN, sp(1, 2)), (MISPLACED_PREFIX, sp(2, 7))]
    );
}

#[test]
fn operator_symbols_parse_back_to_the_same_operator() {
    let ops = [
        B::Add,
        B::Sub,
        B::Mul,
        B::Div,
        B::Pow,
        B::StarStar,
        B::Lt,
        B::Gt,
        B::Le,
        B::Ge,
        B::Eq,
        B::And,
        B::Or,
    ];
    for op in ops {
        let text = format!("a{}b", op.symbol());
        assert_eq!(clean(&text), bin(op, v("a"), v("b")), "{text:?}");
    }
}

#[test]
fn applying_a_fix_it_removes_the_diagnostic() {
    let cases = [
        ("5*not 0", bin(B::Mul, n("5"), not(n("0")))),
        ("2 x", imp(n("2"), v("x"))),
        ("x * * 2", bin(B::StarStar, v("x"), n("2"))),
        ("3< =3", bin(B::Le, n("3"), n("3"))),
        ("not +x", not(v("x"))),
        ("a=b", bin(B::Eq, v("a"), v("b"))),
        ("2x", bin(B::Mul, n("2"), v("x"))),
        ("2*x>1", bin(B::Mul, n("2"), bin(B::Gt, v("x"), n("1")))),
        ("a|b+c", bin(B::Add, bin(B::Or, v("a"), v("b")), v("c"))),
        ("a^b^c", bin(B::Pow, bin(B::Pow, v("a"), v("b")), v("c"))),
        (
            "a^b^c^d",
            bin(
                B::Pow,
                bin(B::Pow, bin(B::Pow, v("a"), v("b")), v("c")),
                v("d"),
            ),
        ),
        ("2 (x)", bin(B::Mul, n("2"), v("x"))),
    ];
    for (text, expected) in cases {
        let d = one(text);
        let fix = d.fix_it.unwrap();
        let fixed = format!(
            "{}{}{}",
            &text[..fix.span.start()],
            fix.replacement,
            &text[fix.span.end()..]
        );
        let (e, after) = parse(&fixed);
        assert!(
            after.iter().all(|a| a.code != d.code),
            "{text:?} -> {fixed:?}: {after:#?}"
        );
        assert_eq!(e.strip_spans(), expected, "{text:?} -> {fixed:?}");
    }
}

#[test]
fn a_plus_after_the_equals_of_a_statement_is_a_leading_plus() {
    // `x'=+1` from a statement: the parser starts after `=`.
    let (e, _, diags) = slice("x=+1", 2);
    assert_eq!(e, n("1"));
    let got: Vec<Code> = diags.iter().map(|d| d.code).collect();
    assert!(got.is_empty(), "{diags:#?}");
    let (_, _, diags) = slice("x=1*+1", 2);
    assert!(diags.is_empty(), "{diags:#?}");
}

#[test]
fn a_long_sum_or_product_is_not_nesting() {
    // XPPAUT 8.5.2 reads a flat sum of 500 terms (measured 2026-12-24).
    for n in [200, 201, 300, 500, MAX_CHAIN] {
        for op in ["+", "-", "*", "/", "&", "|"] {
            let text = vec!["x"; n].join(op);
            assert_eq!(height(&clean(&text)), n, "{n} {op}");
        }
    }
    // The tree is the left chain as before.
    let e = clean("a-b+c-d");
    assert_eq!(e.strip_spans(), clean("((a-b)+c)-d").strip_spans());
    // A sum whose terms are products, with a sign in front.
    let text = format!("-{}", vec!["a*x"; 500].join("+"));
    assert_eq!(height(&clean(&text)), 502);
    // Brackets still count, also around a chain: 198 levels and the sum in them.
    let calls = |n: usize| {
        let sum = vec!["x"; 400].join("+");
        format!("{}{sum}{}", "f(".repeat(n), ")".repeat(n))
    };
    clean(&calls(198));
    assert_eq!(too_deep_count(&parse(&calls(199)).1), 1);
}

#[test]
fn nesting_to_the_right_is_still_counted() {
    // Each bracket on the right of an operator is one level more.
    let right = |n: usize| format!("{}x{}", "x+(".repeat(n), ")".repeat(n));
    clean(&right(MAX_DEPTH - 1));
    assert_eq!(codes(&right(MAX_DEPTH)), vec![EXPRESSION_TOO_DEEP]);
    // A chain of powers or comparisons groups to the left and still counts.
    for op in ["^", "<"] {
        let text = vec!["x"; MAX_DEPTH + 1].join(op);
        assert_eq!(too_deep_count(&parse(&text).1), 1, "{op}");
    }
    // A chain that changes its level counts one level for each change.
    let mut text = "x".to_string();
    for _ in 0..MAX_DEPTH {
        text = format!("({text}+x)*x");
    }
    assert_eq!(too_deep_count(&parse(&text).1), 1);
}

#[test]
fn the_chain_limit_says_its_number() {
    let text = vec!["x"; MAX_CHAIN + 1].join("+");
    let (_, diags) = parse(&text);
    assert_eq!(too_deep_count(&diags), 1);
    assert!(
        diags[0]
            .message
            .contains(&format!("more than {MAX_CHAIN} levels")),
        "{}",
        diags[0].message
    );
}
