//! The start value on an array line such as `x[1..3](0)=0.1*[j]` is a formula in XPPAUT
//! 8.5.2. The numbers here are the ones it writes (probes `array-value-*`); every other
//! place for a start value reads one number there and keeps refusing a formula.

use pc_ir::{IrError, IrModel, lower};
use pc_ode::{Expanded, MapLoader, Severity, SourceMap, load, load_expanded};

/// A model with `line` between the states and the end of the file.
fn model(line: &str) -> String {
    format!("par a=4\nnumber n=5\n!d=a*2\nf(u)=u+1\nq=3\ny'=0\ny(0)=7\nx[1..3]'=0\n{line}\ndone\n")
}

fn loaded(text: &str) -> Expanded {
    let mut map = SourceMap::new();
    let file = map.add("m.ode", text);
    load_expanded(file, &mut map, &mut MapLoader::new())
}

fn errors(l: &Expanded) -> Vec<String> {
    l.diagnostics
        .iter()
        .filter(|d| d.severity == Severity::Error)
        .map(|d| format!("{} {}", d.code, d.message))
        .collect()
}

fn lowered(text: &str) -> Result<IrModel, Vec<IrError>> {
    let l = loaded(text);
    assert_eq!(errors(&l), [""; 0], "{text}");
    lower(&l.expanded, &l.info)
}

/// The start values of `x1`, `x2` and `x3`.
fn starts(text: &str) -> [f64; 3] {
    let ir = lowered(text).unwrap_or_else(|e| panic!("{text}: {e:?}"));
    assert_eq!(ir.state_names, ["y", "x1", "x2", "x3"]);
    [ir.init[1], ir.init[2], ir.init[3]]
}

/// What XPPAUT 8.5.2 starts `x1`, `x2` and `x3` at, to the last bit of `f64` arithmetic.
fn accepted() -> Vec<(&'static str, [f64; 3])> {
    let all = |v: f64| [v, v, v];
    let each = |f: fn(f64) -> f64| [f(1.0), f(2.0), f(3.0)];
    vec![
        ("- 2", all(-2.0)),
        ("+ 2", all(2.0)),
        ("++2", all(2.0)),
        ("+-2", all(-2.0)),
        ("--2", all(2.0)),
        ("-+2", all(-2.0)),
        ("2+1", all(3.0)),
        ("+2+1", all(3.0)),
        ("2-1", all(1.0)),
        ("2*3", all(6.0)),
        ("6/4", all(1.5)),
        ("7/3", all(7.0 / 3.0)),
        ("0.1+0.2", all(0.1 + 0.2)),
        ("2^3", all(8.0)),
        ("2**3", all(8.0)),
        ("-2^2", all(-4.0)),
        ("2^-1", all(0.5)),
        ("(2)", all(2.0)),
        ("(2+1)*3", all(9.0)),
        ("-(2)", all(-2.0)),
        ("- (2+1)", all(-3.0)),
        ("pi", all(std::f64::consts::PI)),
        ("-pi", all(-std::f64::consts::PI)),
        ("sqrt(2)", all(std::f64::consts::SQRT_2)),
        ("max(1,2)", all(2.0)),
        ("mod(-7,3)", all(2.0)),
        ("flr(-2.5)", all(-3.0)),
        ("if(1>0)then(2)else(3)", all(2.0)),
        ("1<2", all(1.0)),
        ("not(0)", all(1.0)),
        ("-[j]", each(|j| -j)),
        ("- [j]", each(|j| -j)),
        ("+ [j]", each(|j| j)),
        ("0.1*[j]", each(|j| 0.1 * j)),
        ("[j]*0.1", each(|j| j * 0.1)),
        ("[j]^2", each(|j| j * j)),
        ("1/[j]", each(|j| 1.0 / j)),
        ("[j+1]*2", each(|j| (j + 1.0) * 2.0)),
        ("[j]+[j]", each(|j| j + j)),
        ("([j]-1)/2", each(|j| (j - 1.0) / 2.0)),
        ("min([j],2)", each(|j| j.min(2.0))),
    ]
}

#[test]
fn a_formula_of_numbers_and_j_gives_each_element_its_start_value() {
    for (value, want) in accepted() {
        let got = starts(&model(&format!("x[1..3](0)={value}")));
        assert_eq!(got.map(f64::to_bits), want.map(f64::to_bits), "{value}");
    }
}

/// XPPAUT writes these to seven digits.
#[test]
fn a_formula_with_functions_gives_the_values_of_xppaut() {
    for (value, want) in [
        ("exp(1)", [std::f64::consts::E; 3]),
        ("sin(pi/2)", [1.0; 3]),
        ("ln(10)", [std::f64::consts::LN_10; 3]),
        ("atan2(1,1)", [std::f64::consts::FRAC_PI_4; 3]),
        ("sin([j])", [0.84147096, 0.90929741, 0.14112]),
        ("besselj(1,[j])", [0.4400506, 0.5767248, 0.339059]),
    ] {
        let got = starts(&model(&format!("x[1..3](0)={value}")));
        for (g, w) in got.iter().zip(want) {
            assert!((g - w).abs() <= 1e-6 * w.abs(), "{value}: {got:?}");
        }
    }
}

#[test]
fn a_written_start_value_reads_back_as_the_same_number() {
    let mut values: Vec<&str> = accepted().into_iter().map(|(v, _)| v).collect();
    values.extend([
        "sin([j])", "exp(1)", "-0*[j]", "-(-[j])", "2^-[j]", "-(1e-3)",
    ]);
    for value in values {
        let text = model(&format!("x[1..3](0)={value}"));
        let want = starts(&text).map(f64::to_bits);
        let mut map = SourceMap::new();
        let file = map.add("m.ode", &*text);
        let l = load(file, &mut map, &mut MapLoader::new());
        for written in [
            pc_ode::write(&l.template),
            pc_ode::write_expanded(&l.expanded),
        ] {
            let got = starts(&written).map(f64::to_bits);
            assert_eq!(got, want, "{value}: {written}");
        }
        let once = pc_ode::write(&l.template);
        let mut map = SourceMap::new();
        let file = map.add("m.ode", &*once);
        let again = load(file, &mut map, &mut MapLoader::new());
        assert_eq!(pc_ode::write(&again.template), once, "{value}");
    }
}

/// The one error of `value` on an array line.
fn refusal(value: &str) -> String {
    let e = errors(&loaded(&model(&format!("x[1..3](0)={value}"))));
    assert!(!e.is_empty(), "{value} loads");
    e.join("\n")
}

#[test]
fn a_name_in_the_formula_is_refused_with_its_name() {
    for (value, name) in [
        ("a", "a"),
        ("+a", "a"),
        ("2*a", "a"),
        ("a*[j]", "a"),
        ("a[j]", "a[j]"),
        ("n", "n"),
        ("d", "d"),
        ("q", "q"),
        ("y+[j]", "y"),
        ("t+2", "t"),
        ("x2+1", "x2"),
        ("zz", "zz"),
        ("f(2)", "f"),
        ("sqrt(a)", "a"),
        ("if(1)then(a)else(2)", "a"),
    ] {
        let e = refusal(value);
        assert!(e.starts_with("ODE0023 "), "{value}: {e}");
        assert!(e.contains(&format!("`{name}`")), "{value}: {e}");
        assert!(e.contains("write the number"), "{value}: {e}");
    }
}

#[test]
fn what_xppaut_reads_as_zero_stays_an_error() {
    // Each of these starts the elements at 0 in XPPAUT 8.5.2, or is random there.
    for value in [
        "2pi",
        "2(3)",
        "2([j])",
        "2sqrt(2)",
        "-2(3)",
        "1+2(3)",
        "ceil(2.5)",
        "ran(1)",
        "normal(0,1)",
        "2)",
        "(2",
        "!1",
        "x[1..2]",
        "2;3",
        "{2}",
        "max(1,2,3)",
        "sin()",
        "2*[J]",
        "[J]+1",
        "-[J]",
        "- [J]",
        "+ [J]",
        "sin([J])",
        "[j]+[J]",
        "2*[J+1]",
    ] {
        refusal(value);
    }
    for value in ["2,3", "2 3", "[3]", "1 + [3]"] {
        refusal(value);
    }
    let e = refusal("2+1 # c");
    assert!(e.starts_with("ODE0022 "), "{e}");
}

#[test]
fn a_formula_stays_refused_where_xppaut_reads_one_number() {
    for line in [
        "x1(0)=2+1\nx2(0)=0\nx3(0)=0",
        "%[1..3]\nx[j](0)=2+1\n%",
        "init x[1..3]=2+1",
        "%[1..3]\nx[j](0)=-[j]\n%",
    ] {
        let e = errors(&loaded(&model(line)));
        assert!(e.iter().any(|m| m.starts_with("ODE0023 ")), "{line}: {e:?}");
    }
}

#[test]
fn a_start_value_that_is_not_finite_names_its_element() {
    for (value, element) in [
        ("1/([j]-2)", "x2"),
        ("sqrt(1-[j])", "x2"),
        ("ln([j]-1)", "x1"),
        ("exp(500*[j])", "x2"),
        ("0^-1", "x1"),
    ] {
        let Err(errors) = lowered(&model(&format!("x[1..3](0)={value}"))) else {
            panic!("{value} lowers");
        };
        assert_eq!(errors.len(), 1, "{value}");
        let first = &errors[0].message;
        assert!(first.contains(&format!("`{element}`")), "{value}: {first}");
        assert!(first.contains("not a finite number"), "{value}: {first}");
    }
}

/// An element of an expanded model is written as an array line of one element.
#[test]
fn the_elements_of_a_range_past_nine_are_written_and_read_back() {
    let text = "x[9..11]'=0\nx[9..11](0)=2*[j]\ndone\n";
    let l = loaded(text);
    let written = pc_ode::write_expanded(&l.expanded);
    for text in [text, &written] {
        let ir = lowered(text).unwrap_or_else(|e| panic!("{text}: {e:?}"));
        assert_eq!(ir.state_names, ["x9", "x10", "x11"], "{text}");
        assert_eq!(ir.init, [18.0, 20.0, 22.0], "{text}");
    }
}

/// A model may declare `besseli` itself, and its function then wins, also here.
#[test]
fn a_function_of_the_model_named_besseli_gives_a_value_only_without_parameters() {
    let ir = lowered(&model("besseli(u,v)=u+10*v\nx[1..3](0)=besseli([j],2)"))
        .unwrap_or_else(|e| panic!("{e:?}"));
    assert_eq!(ir.init[1..], [21.0, 22.0, 23.0]);
    let Err(errors) = lowered(&model("besseli(u,v)=a*u+v\nx[1..3](0)=besseli([j],2)")) else {
        panic!("a start value that reads a parameter lowers");
    };
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(errors[0].message.contains("write the number"), "{errors:?}");
}

/// A long formula, on the small stack of a program on Windows.
#[test]
fn a_long_formula_loads_on_a_small_stack() {
    let text = model(&format!("x[1..3](0)={}[j]", "1+".repeat(500)));
    std::thread::Builder::new()
        .stack_size(1 << 20)
        .spawn(move || assert_eq!(starts(&text), [501.0, 502.0, 503.0]))
        .unwrap()
        .join()
        .unwrap();
}

/// XPPAUT 8.5.2 puts the number of an index into the text and reads `e` after a number as a
/// power of ten, so each of these is a number there and no product: `2[j]` is 21 at j = 1,
/// `[j]0` is 10, `2e` is 2 and `2e+[j]` is 20 (measured 2026-12-25). The message must not
/// say that XPPAUT starts at 0, nor advise a `*` that gives another value.
#[test]
fn a_number_that_xppaut_reads_across_two_parts_is_named_as_that() {
    for (value, form) in [
        ("2[j]", "2[j]"),
        ("2 [j]", "2 [j]"),
        ("2[j]+1", "2[j]"),
        ("1.5[j]", "1.5[j]"),
        ("1.[j]", "1.[j]"),
        ("[j]0", "[j]0"),
        ("2*[j]0", "[j]0"),
        ("[j].5", "[j].5"),
        ("[j][j]", "[j][j]"),
        ("[j] [j]", "[j] [j]"),
        ("2e", "2e"),
        ("1+2e*3", "2e"),
        ("2e+[j]", "2e"),
        ("2e[j]", "2e[j]"),
        ("2E[j+1]", "2E[j+1]"),
        ("[j]e2", "[j]e2"),
        ("5*[j] 2", "[j] 2"),
    ] {
        let e = refusal(value);
        assert!(e.starts_with("ODE0023 "), "{value}: {e}");
        assert!(e.contains(&format!("`{form}`")), "{value}: {e}");
        assert!(e.contains("as one number"), "{value}: {e}");
        assert!(!e.contains("at 0"), "{value}: {e}");
        assert!(!e.contains("missing operator"), "{value}: {e}");
        assert_eq!(e.lines().count(), 1, "{value}: {e}");
    }
    // A number written with an exponent, and a name after a number that is no exponent.
    assert_eq!(starts(&model("x[1..3](0)=2e1+[j]")), [21.0, 22.0, 23.0]);
    for value in ["2eta", "2exp(1)", "[j]exp(1)", "2pi"] {
        assert!(!refusal(value).contains("as one number"), "{value}");
    }
}
