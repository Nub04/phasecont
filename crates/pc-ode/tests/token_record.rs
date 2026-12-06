//! Names and numbers in every case and form parse the same whatever the token record keeps:
//! a name's key is its text in lower case, and a number's value is `str::parse::<f64>` of
//! its text. With `PC_TOKEN_PIN_OUT` set, `the_parse_of_every_input_is_written_out` also
//! writes each parse (model and diagnostics, with spans) to that file, so that two builds
//! can be compared.

use pc_ode::lexer::NUMBER_TOO_LARGE;
use pc_ode::{Expr, FileId, Model, StmtKind, Value, check, parse, write};

const F: FileId = FileId(0);

/// Keywords, names, builtins and the `d/dt` form in upper and mixed case.
const MIXED: &str = "PAR Alpha=1, bETA=2\nNUMBER Ka=3\nINIT X=2, Y=0\n\
                     dX/dT=-Alpha*X+IF(X>1)THEN(bETA)ELSE(NOT(X))+Ka\n\
                     Y'=X-Max(Y,bETA)\nAUX Q=SIN(X)+T\nDONE\n";

/// Every number form of the lexer, in values and in formulas, and a range.
const NUMBERS: &str = "par a=1.e2, b=.5, c=5., d=007, e=1e-400, f=2.5E-3\n\
                       aux z=1.e2+.5+5.+007+1e-400+2.5E-3+1e+2\n\
                       x[1..10]'=-x[j]\n";

/// A literal too large for `f64`.
const TOO_LARGE: &str = "aux w=1e999\n";

fn clean(text: &str) -> Model {
    let (model, diags) = parse(text, F);
    assert!(diags.is_empty(), "{text:?}: {diags:#?}");
    model
}

/// The number literals of `e` in order: value and text.
fn numbers(e: &Expr, out: &mut Vec<(f64, String)>) {
    match e {
        Expr::Num { value, text, .. } => out.push((*value, text.to_string())),
        Expr::Unary { operand, .. } => numbers(operand, out),
        Expr::Binary { lhs, rhs, .. } => {
            numbers(lhs, out);
            numbers(rhs, out);
        }
        Expr::Call { args, .. } => args.iter().for_each(|a| numbers(a, out)),
        Expr::If {
            cond, then, else_, ..
        } => {
            numbers(cond, out);
            numbers(then, out);
            numbers(else_, out);
        }
        _ => {}
    }
}

#[test]
fn names_in_any_case_have_lower_case_keys() {
    let mixed = clean(MIXED);
    let lower = clean(&MIXED.to_lowercase());
    // The same statements: only the spelling of the names differs.
    assert_eq!(write(&mixed).to_lowercase(), write(&lower));
    assert_eq!(
        write(&mixed),
        "par Alpha=1,bETA=2\nnumber Ka=3\ninit X=2,Y=0\n\
         dX/dt=-Alpha*X + if(X > 1)then(bETA)else(not X) + Ka\n\
         Y'=X - Max(Y,bETA)\naux Q=SIN(X) + T\ndone\n"
    );
    let (info, diags) = check(&mixed);
    assert!(diags.is_empty(), "{diags:#?}");
    let keys: Vec<(&str, &str)> = info
        .symbols
        .iter()
        .map(|s| (&*s.name.text, s.name.key()))
        .collect();
    assert_eq!(
        keys,
        [
            ("Alpha", "alpha"),
            ("bETA", "beta"),
            ("Ka", "ka"),
            ("X", "x"),
            ("Y", "y"),
            ("Q", "q"),
        ]
    );
    // A builtin name in upper case is still the builtin.
    let StmtKind::Aux { rhs, .. } = &mixed.statements[5].kind else {
        panic!("{:#?}", mixed.statements[5]);
    };
    let Expr::Binary { lhs, .. } = &**rhs else {
        panic!("{rhs:#?}");
    };
    let Expr::Call { name, .. } = &**lhs else {
        panic!("{lhs:#?}");
    };
    assert_eq!((&*name.text, name.key()), ("SIN", "sin"));
}

#[test]
fn numbers_have_the_value_of_their_text() {
    let m = clean(NUMBERS);
    let StmtKind::Par { entries } = &m.statements[0].kind else {
        panic!("{:#?}", m.statements[0]);
    };
    let values: Vec<(f64, String)> = entries
        .iter()
        .map(|e| match &e.value {
            Some(Value::Num { value, text, .. }) => (*value, text.to_string()),
            v => panic!("{v:#?}"),
        })
        .collect();
    let StmtKind::Aux { rhs, .. } = &m.statements[1].kind else {
        panic!("{:#?}", m.statements[1]);
    };
    let mut terms = Vec::new();
    numbers(rhs, &mut terms);
    let want = [100.0, 0.5, 5.0, 7.0, 0.0, 0.0025];
    assert_eq!(values.iter().map(|v| v.0).collect::<Vec<_>>(), want);
    assert_eq!(
        terms.iter().map(|v| v.0).collect::<Vec<_>>(),
        [&want[..], &[100.0]].concat()
    );
    for (value, text) in values.iter().chain(&terms) {
        assert_eq!(
            value.to_bits(),
            text.parse::<f64>().unwrap().to_bits(),
            "{text}"
        );
    }
    assert_eq!(
        write(&m),
        "par a=1.e2,b=.5,c=5.,d=007,e=1e-400,f=2.5E-3\n\
         aux z=1.e2 + .5 + 5. + 007 + 1e-400 + 2.5E-3 + 1e+2\n\
         x[1..10]'=-x[j]\n"
    );
}

#[test]
fn a_number_too_large_is_infinity_with_an_error() {
    let (m, diags) = parse(TOO_LARGE, F);
    assert_eq!(diags.len(), 1, "{diags:#?}");
    assert_eq!(diags[0].code, NUMBER_TOO_LARGE);
    let StmtKind::Aux { rhs, .. } = &m.statements[0].kind else {
        panic!("{:#?}", m.statements[0]);
    };
    let mut terms = Vec::new();
    numbers(rhs, &mut terms);
    assert_eq!(terms, [(f64::INFINITY, "1e999".to_string())]);
}

#[test]
fn the_parse_of_every_input_is_written_out() {
    let Ok(path) = std::env::var("PC_TOKEN_PIN_OUT") else {
        return;
    };
    let mut out = String::new();
    for text in [MIXED, NUMBERS, TOO_LARGE] {
        out.push_str(&format!("{text:?}\n{:#?}\n", parse(text, F)));
    }
    std::fs::write(path, out).unwrap();
}
