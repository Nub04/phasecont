//! Forms of MATLAB and SBML that the importer refused, crashed on or reported wrongly.
//!
//! The expected values are MATLAB's (or, for SBML, the specification's), worked out by hand.

mod common;

use common::load;
use pc_import::{
    CapturedAsParams, FunctionInput, FunctionSource, ImportError, Imported, Kind, SourceKind,
    from_function, from_sbml,
};

fn import(text: &str, n: usize) -> Result<Imported, ImportError> {
    let init = vec![1.0; n];
    from_function(&FunctionInput {
        text,
        init: &init,
        ..Default::default()
    })
}

fn ok(text: &str, n: usize) -> Imported {
    import(text, n).unwrap_or_else(|e| panic!("refused: {e}\n{text}"))
}

fn rhs(text: &str, x: &[f64]) -> Vec<f64> {
    let imp = ok(text, x.len());
    load(&imp.ode).f(x, &[], 0.0)
}

fn two(body: &str) -> String {
    format!("function dx = f(t,x)\n{body}\nend\n")
}

// ---- joining vectors -------------------------------------------------------------------------

#[test]
fn a_vector_that_keeps_doubling_is_refused_and_does_not_end_the_process() {
    for join in ["[a; a]", "[a a]"] {
        let t = two(&format!("a = 1;\nfor i = 1:24\n a = {join};\nend\ndx = x;"));
        let e = import(&t, 2).unwrap_err();
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
        assert!(e.message.contains("1048576"), "{e}");
    }
}

#[test]
fn a_join_up_to_the_cap_still_loads() {
    // 2^20 elements, and one more
    let t = two("a = 1;\nfor i = 1:20\n a = [a; a];\nend\ndx = x*a(1048576);");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [2.0, 3.0]);
    let t = two("a = 1;\nfor i = 1:20\n a = [a; a];\nend\nb = [a; 1];\ndx = x;");
    assert_eq!(import(&t, 2).unwrap_err().kind, Kind::TooLarge);
}

// 2^19 elements.
const LONG: &str = "a = 1;\nfor i = 1:19\n a = [a; a];\nend\n";

fn refused_for_the_vectors_alive_at_once(text: &str) {
    let e = import(text, 2).unwrap_err();
    assert_eq!(e.kind, Kind::TooLarge, "{e}");
    assert!(
        e.message.contains("4194304 vector elements at once") && e.message.contains("shorter"),
        "{e}"
    );
}

#[test]
fn vectors_that_are_alive_at_once_have_a_bound() {
    // 32 variables of 2^19 elements each.
    let kept: String = (1..=32).map(|i| format!("b{i} = a;\n")).collect();
    refused_for_the_vectors_alive_at_once(&two(&format!("{LONG}{kept}dx = x;")));
    // An `if` on the state keeps a copy of the variables until its `end`. Four vectors load, and
    // two nested `if` statements hold them three times.
    let four: String = (1..=3).map(|i| format!("b{i} = a;\n")).collect();
    ok(&two(&format!("{LONG}{four}dx = x;")), 2);
    let nested = format!(
        "{LONG}{four}c = 0;\n{}c = 1;\n{}dx = x;",
        "if x(1) > 0\n".repeat(2),
        "end\n".repeat(2)
    );
    refused_for_the_vectors_alive_at_once(&two(&nested));
}

#[test]
fn vectors_and_copies_that_are_freed_again_do_not_count() {
    // 40 vectors of 2^19 elements are built one after the other, and two are alive.
    ok(&two(&format!("{LONG}{}dx = x;", "b = a;\n".repeat(40))), 2);
    // A call of an anonymous function copies what it captured until it returns.
    ok(
        &two(&format!(
            "{LONG}r = @(i) a(i)*x(1);\nfor i = 1:40\n s = r(i);\nend\ndx = x;"
        )),
        2,
    );
    // An ordinary loop over many states with an `if` in it: each `if` copies the variables.
    let n = 3000;
    let body = format!(
        "n = {n};\ndx = zeros(n,1);\nfor i = 1:n\n if x(i) > 0\n  dx(i) = -x(i);\n else\n  \
         dx(i) = x(i);\n end\nend"
    );
    ok(&two(&body), n);
}

// ---- zeros(size(x)) ---------------------------------------------------------------------------

#[test]
fn zeros_and_ones_take_the_size_of_a_vector() {
    for make in [
        "zeros(size(x))",
        "ones(size(x))",
        "zeros(size(p))",
        "zeros([2 1])",
    ] {
        let t =
            format!("function dx = f(t,x,p)\ndx = {make};\ndx(1) = x(2);\ndx(2) = -x(1);\nend\n");
        let params = [("a".to_string(), 1.0), ("b".to_string(), 2.0)];
        let imp = from_function(&FunctionInput {
            text: &t,
            params: &params,
            init: &[1.0, 1.0],
            ..Default::default()
        })
        .unwrap_or_else(|e| panic!("{make}: {e}"));
        let got = load(&imp.ode).f(&[2.0, 3.0], &[1.0, 2.0], 0.0);
        assert_eq!(got, [3.0, -2.0], "{make}");
    }
    let e = import(&two("a = zeros([2 2]);\ndx = x;"), 2).unwrap_err();
    assert!(e.message.contains("matrix"), "{e}");
    let e = import(&two("a = zeros([x(1) 1]);\ndx = x;"), 2).unwrap_err();
    assert!(e.message.contains("must be known"), "{e}");
}

// ---- the state vector on one path and a computed vector on the other ---------------------------

#[test]
fn the_state_vector_merges_with_a_computed_vector() {
    let t = two("if x(1) > 1\n dx = x;\nelse\n dx = -x;\nend");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [2.0, 3.0]);
    assert_eq!(rhs(&t, &[0.5, 3.0]), [-0.5, -3.0]);
    let t = two("dx = x;\nif x(1) > 1\n dx = -x;\nend");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [-2.0, -3.0]);
    assert_eq!(rhs(&t, &[0.5, 3.0]), [0.5, 3.0]);
    let t = two("if x(1) > 1\n dx = -x;\n return\nend\ndx = x;");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [-2.0, -3.0]);
    assert_eq!(rhs(&t, &[0.5, 3.0]), [0.5, 3.0]);
    let t = two("if x(1) > 1\n dx = x;\n return\nend\ndx = [0; 0];");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [2.0, 3.0]);
    assert_eq!(rhs(&t, &[0.5, 3.0]), [0.0, 0.0]);
    let t = two("dx = [0; 0];\nif x(1) > 1\n dx = x;\nend");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [2.0, 3.0]);
    assert_eq!(rhs(&t, &[0.5, 3.0]), [0.0, 0.0]);
    // one state
    let t = "function dx = f(t,x)\ndx = x;\nif x > 1\n dx = -x;\nend\nend\n";
    assert_eq!(rhs(t, &[2.0]), [-2.0]);
    assert_eq!(rhs(t, &[0.5]), [0.5]);
    // the parameter vector
    let t = "function dx = f(t,x,p)\nq = p;\nif x(1) > 1\n q = [1; 1];\nend\ndx = q.*x;\nend\n";
    let params = [("a".to_string(), 5.0), ("b".to_string(), 7.0)];
    let imp = from_function(&FunctionInput {
        text: t,
        params: &params,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    assert_eq!(m.f(&[2.0, 3.0], &[5.0, 7.0], 0.0), [2.0, 3.0]);
    assert_eq!(m.f(&[0.5, 3.0], &[5.0, 7.0], 0.0), [2.5, 21.0]);
}

// ---- a copy of the state vector changed by index ----------------------------------------------

#[test]
fn a_copy_of_the_state_vector_can_be_changed_by_index() {
    let t = two("dx = x;\ndx(1) = x(2);\ndx(2) = -x(1);");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [3.0, -2.0]);
    let t = two("v = x;\nfor i = 1:2\n v(i) = -x(i);\nend\ndx = v;");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [-2.0, -3.0]);
    // the argument itself: MATLAB changes its own copy
    let t = two("x(2) = max(x(2), 0);\ndx = x;");
    assert_eq!(rhs(&t, &[2.0, -3.0]), [2.0, 0.0]);
    // a later read sees the new value
    let t = two("dx = x;\ndx(1) = x(2);\ndx(2) = -dx(1);");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [3.0, -3.0]);
    let t = two("y = x;\nif x(1) > 0\n y(1) = 7;\nend\ndx = y;");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [7.0, 3.0]);
    assert_eq!(rhs(&t, &[-2.0, 3.0]), [-2.0, 3.0]);
    let t = "function dx = f(t,x,p)\np(2) = 2*p(1);\ndx = p;\nend\n";
    let params = [("a".to_string(), 5.0), ("b".to_string(), 7.0)];
    let imp = from_function(&FunctionInput {
        text: t,
        params: &params,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    assert_eq!(load(&imp.ode).f(&[0.0, 0.0], &[5.0, 7.0], 0.0), [5.0, 10.0]);
}

// ---- local variables that are spelled like a generated state name -----------------------------

#[test]
fn a_local_variable_named_like_a_state_is_renamed() {
    let t = two("x1 = x(2); x2 = x(1);\ndx = [x1; x2];");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [3.0, 2.0]);
    let t = two("x1 = 0.5;\ndx = [x(1)*x1; x(2)];");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [1.0, 3.0]);
    let t = "function dy = f(t,y)\ny1 = y(2); y2 = y(1);\ndy = [y1; y2];\nend\n";
    assert_eq!(rhs(t, &[2.0, 3.0]), [3.0, 2.0]);
    // the alias of its own state still writes nothing
    let imp = ok(&two("x1 = x(1); x2 = x(2);\ndx = [x2; -x1];"), 2);
    assert!(imp.ode.contains("x1'=x2\n"), "{}", imp.ode);
    assert!(!imp.ode.contains("x1_2"), "{}", imp.ode);
    // the count of equations is still checked against the states that are read
    let e = import(&two("dx = [x(1); x(2)];"), 3).unwrap_err();
    assert_eq!(e.kind, Kind::Mismatch, "{e}");
}

// ---- a captured handle to a built-in function -------------------------------------------------

fn alias(name: &str, target: &str) -> FunctionSource {
    FunctionSource {
        name: name.into(),
        kind: SourceKind::Alias,
        target: target.into(),
        ..Default::default()
    }
}

#[test]
fn a_captured_handle_to_a_built_in_is_that_function() {
    let cases: [(&str, &str, [f64; 2]); 5] = [
        ("@(t,x) b(x)", "sin", [2f64.sin(), 3f64.sin()]),
        ("@(t,x) b(x)", "abs", [2.0, 3.0]),
        ("@(t,x) b(x, 2.5)", "max", [2.5, 3.0]),
        (
            "@(t,x) b(x)",
            "exp",
            [pc_ir::hostmath::exp(2.0), pc_ir::hostmath::exp(3.0)],
        ),
        (
            "function dx = f(t,x)\ng = @b;\ndx = g(x);\nend\n",
            "sin",
            [2f64.sin(), 3f64.sin()],
        ),
    ];
    for (text, target, want) in cases {
        let functions = [alias("b", target)];
        let imp = from_function(&FunctionInput {
            text,
            functions: &functions,
            init: &[1.0, 1.0],
            ..Default::default()
        })
        .unwrap_or_else(|e| panic!("{text} with {target}: {e}"));
        let got = load(&imp.ode).f(&[2.0, 3.0], &[], 0.0);
        assert_eq!(got, want, "{text} with {target}");
    }
    // a handle to a name that is nothing is still refused
    let functions = [alias("b", "nothing")];
    let e = from_function(&FunctionInput {
        text: "@(t,x) b(x)",
        functions: &functions,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert!(e.message.contains("not translated"), "{e}");
}

// ---- captured parameters that decide a branch or a count ---------------------------------------

fn captured(text: &str, caps: &[(&str, f64)]) -> Imported {
    let captures: Vec<(String, Vec<f64>)> = caps
        .iter()
        .map(|(n, v)| (n.to_string(), vec![*v]))
        .collect();
    from_function(&FunctionInput {
        text,
        captures: &captures,
        captured_as_params: CapturedAsParams::All,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap_or_else(|e| panic!("{e}\n{text}"))
}

fn warns_of(imp: &Imported, name: &str, what: &str) -> bool {
    let name = format!("`{name}`");
    imp.warnings
        .iter()
        .any(|w| w.contains(&name) && w.contains(what))
}

#[test]
fn every_captured_parameter_of_a_frozen_branch_is_named() {
    let imp = captured(
        "function dx = f(t,x)\nif k > a\n dx = [1;1];\n return\nend\ndx = [a*x(1); k];\nend\n",
        &[("k", 1.0), ("a", 2.0)],
    );
    for n in ["k", "a"] {
        assert!(warns_of(&imp, n, "does not change"), "{:?}", imp.warnings);
    }
}

#[test]
fn every_captured_parameter_of_a_frozen_trip_count_is_named() {
    for range in ["a + k", "a*k", "max(a, k)", "sum([a k a])"] {
        let imp = captured(
            &format!(
                "function dx = f(t,x)\ns = 0;\nfor i = 1:({range})\n s = s + 1;\nend\ndx = [s*a; k];\nend\n"
            ),
            &[("k", 1.0), ("a", 2.0)],
        );
        for n in ["k", "a"] {
            assert!(
                warns_of(&imp, n, "does not change"),
                "{range}: {:?}",
                imp.warnings
            );
        }
    }
}

#[test]
fn a_parameter_of_a_frozen_condition_is_not_called_unused() {
    let imp = captured(
        "function dx = f(t,x)\nif a > 1 && k > 0\n dx = [1;1];\n return\nend\ndx = x;\nend\n",
        &[("k", 1.0), ("a", 2.0)],
    );
    for n in ["k", "a"] {
        assert!(
            !warns_of(&imp, n, "does not reach the equations"),
            "{:?}",
            imp.warnings
        );
        assert!(
            warns_of(&imp, n, "stays the constant"),
            "{:?}",
            imp.warnings
        );
    }
}

#[test]
fn seventy_captured_parameters_of_one_count_are_all_reported() {
    // A captured vector of 70 ones makes 70 parameters; their sum is the trip count.
    let captures = [("v".to_string(), vec![1.0; 70])];
    let imp = from_function(&FunctionInput {
        text: "function dx = f(t,x)\ns = 0;\nfor i = 1:sum(v)\n s = s + 1;\nend\ndx = x*s;\nend\n",
        captures: &captures,
        captured_as_params: CapturedAsParams::All,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    for n in ["v_1", "v_2", "v_63", "v_64", "v_70"] {
        assert!(
            !warns_of(&imp, n, "does not reach the equations"),
            "{n}: {:?}",
            imp.warnings
        );
    }
    assert!(
        warns_of(&imp, "v_1", "does not change"),
        "{:?}",
        imp.warnings
    );
}

// ---- small ones --------------------------------------------------------------------------------

#[test]
fn an_empty_output_list_is_a_syntax_error() {
    let e = import(&two("[] = size(x);\ndx = x;"), 2).unwrap_err();
    assert_eq!(e.kind, Kind::Syntax, "{e}");
    assert_eq!(e.line, Some(2), "{e}");
    let e = import(&two("[] = x;\ndx = x;"), 2).unwrap_err();
    assert_eq!(e.kind, Kind::Syntax, "{e}");
}

#[test]
fn dot_takes_a_row_and_a_column() {
    let t = "@(t,x) dot(x, x.')*[1; 1]";
    assert_eq!(rhs(t, &[2.0, 3.0]), [13.0, 13.0]);
    let e = import("@(t,x) dot(x, [1; 2; 3])*[1; 1]", 2).unwrap_err();
    assert!(e.message.contains("same size"), "{e}");
}

#[test]
fn min_and_max_of_whole_numbers_may_end_a_range() {
    let t = two("s = 0;\nfor i = 1:min(floor(x(1)), 3)\n s = s + i;\nend\ndx = [s; s];");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [3.0, 3.0]);
    assert_eq!(rhs(&t, &[7.0, 3.0]), [6.0, 6.0]);
    let t = two("s = 0;\nfor i = max(1, ceil(x(1))):3\n s = s + i;\nend\ndx = [s; s];");
    assert_eq!(rhs(&t, &[2.0, 3.0]), [5.0, 5.0]);
    let t = two("for i = 1:min(x(1), 3)\nend\ndx = x;");
    assert!(import(&t, 2).is_err());
}

#[test]
fn the_loop_warning_names_only_functions_the_text_holds() {
    let t = two("y = x(1); n = 0;\nwhile y > 1\n y = y/2;\n n = n + 1;\nend\ndx = [y; y];");
    let imp = ok(&t, 2);
    let w = imp
        .warnings
        .iter()
        .find(|w| w.contains("lp1v1"))
        .unwrap_or_else(|| panic!("{:?}", imp.warnings));
    assert!(
        imp.ode.contains("lp1v1(") && !imp.ode.contains("lp1v2("),
        "{}",
        imp.ode
    );
    assert!(!w.contains("lp1v2"), "{w}");
}

// ---- SBML: the id of a species reference in math -----------------------------------------------

/// `2 A -> B` with the law `k*n1*A`, where `n1` is the id of the species reference of `A`.
fn sref(level: u32, reference: &str, law: &str) -> String {
    let (ns, version) = if level == 3 {
        ("http://www.sbml.org/sbml/level3/version1/core", 1)
    } else {
        ("http://www.sbml.org/sbml/level2/version4", 4)
    };
    format!(
        "<sbml xmlns=\"{ns}\" level=\"{level}\" version=\"{version}\"><model>\
         <listOfCompartments><compartment id=\"C\" size=\"1\" constant=\"true\"/></listOfCompartments>\
         <listOfSpecies>\
         <species id=\"A\" compartment=\"C\" initialAmount=\"2\" hasOnlySubstanceUnits=\"true\"/>\
         <species id=\"B\" compartment=\"C\" initialAmount=\"2\" hasOnlySubstanceUnits=\"true\"/>\
         </listOfSpecies>\
         <listOfParameters><parameter id=\"k\" value=\"1\" constant=\"true\"/></listOfParameters>\
         <listOfReactions><reaction id=\"r\" reversible=\"false\">\
         <listOfReactants><speciesReference species=\"A\" {reference}/></listOfReactants>\
         <listOfProducts><speciesReference species=\"B\" stoichiometry=\"1\" constant=\"true\"/></listOfProducts>\
         <kineticLaw><math xmlns=\"http://www.w3.org/1998/Math/MathML\">{law}</math></kineticLaw>\
         </reaction></listOfReactions></model></sbml>"
    )
}

const LAW: &str = "<apply><times/><ci>k</ci><ci>n1</ci><ci>A</ci></apply>";

#[test]
fn the_id_of_a_species_reference_is_its_stoichiometry() {
    let text = sref(3, "id=\"n1\" stoichiometry=\"2\" constant=\"true\"", LAW);
    let imp = from_sbml(text.as_bytes()).unwrap_or_else(|e| panic!("{e}"));
    let mut m = load(&imp.ode);
    // the rate is 1*2*A = 4 at A = 2; A loses 2 of it, B gains 1
    assert_eq!(
        m.f(&[2.0, 2.0], &[1.0, 1.0], 0.0),
        [-8.0, 4.0],
        "{}",
        imp.ode
    );
}

#[test]
fn a_species_reference_id_of_level_2_has_no_value_in_math() {
    let text = sref(2, "id=\"n1\" stoichiometry=\"2\"", LAW);
    let e = from_sbml(text.as_bytes()).unwrap_err();
    assert_eq!(e.kind, Kind::Undeclared, "{e}");
    assert!(e.message.contains("species reference"), "{e}");
}

#[test]
fn an_element_that_is_never_set_is_named_after_the_output() {
    let e = import(
        &two("v = zeros(3,1); v(1) = x(1); v(2) = x(2);\ndx = v;"),
        2,
    )
    .unwrap_err();
    assert!(e.message.contains("is never assigned"), "{e}");
    let t = "function dy = f(t,y)\ndy = zeros(3,1);\ndy(1) = y(2);\ndy(2) = -y(1);\nend\n";
    let e = import(t, 2).unwrap_err();
    assert!(e.message.contains("`dy(3)` is never assigned"), "{e}");
    assert!(!e.message.contains('$'), "{e}");
}

// ---- a handle captured under the name of a built-in -------------------------------------------

fn anon(name: &str, text: &str) -> FunctionSource {
    FunctionSource {
        name: name.into(),
        kind: SourceKind::Anonymous,
        text: text.into(),
        ..Default::default()
    }
}

fn file(name: &str, text: &str) -> FunctionSource {
    FunctionSource {
        name: name.into(),
        kind: SourceKind::File,
        text: text.into(),
        ..Default::default()
    }
}

fn with(text: &str, functions: &[FunctionSource]) -> Result<Imported, ImportError> {
    from_function(&FunctionInput {
        text,
        functions,
        init: &[1.0, 1.0],
        ..Default::default()
    })
}

fn at_2_3(text: &str, functions: &[FunctionSource]) -> Vec<f64> {
    let imp = with(text, functions).unwrap_or_else(|e| panic!("{e}\n{text}"));
    load(&imp.ode).f(&[2.0, 3.0], &[], 0.0)
}

fn sin(x: f64) -> f64 {
    x.sin()
}

fn cos(x: f64) -> f64 {
    x.cos()
}

#[test]
fn a_handle_under_the_name_of_a_built_in_is_followed() {
    let cos23 = [cos(2.0), cos(3.0)];
    // MATLAB calls the captured handle: sin = @cos
    assert_eq!(at_2_3("@(t,x) sin(x)", &[alias("sin", "cos")]), cos23);
    // captured by a nested handle only
    let f = [alias("sin", "cos"), anon("g", "@(x) sin(x)")];
    assert_eq!(at_2_3("@(t,x) g(x)", &f), cos23);
    // a handle inside the text of the handle sees it too
    let apply = file("apply", "function y = apply(g, x)\ny = g(x);\nend\n");
    let f = [alias("sin", "cos"), apply];
    assert_eq!(at_2_3("@(t,x) apply(@(y) sin(y), x)", &f), cos23);
    // a handle whose input has the name does not use the captured variable
    let f = [alias("sin", "cos"), anon("g", "@(sin) sin(1)")];
    assert_eq!(
        at_2_3("@(t,x) g(x) + sin(x)", &f),
        [2.0 + cos(2.0), 2.0 + cos(3.0)]
    );
    // a function of your own under the handle
    let f = [
        alias("sin", "twice"),
        file("twice", "function y = twice(x)\ny = 2*x;\nend\n"),
    ];
    assert_eq!(at_2_3("@(t,x) sin(x)", &f), [4.0, 6.0]);
    // and one that calls the built-in: that is MATLAB's sin, not itself
    let f = [
        alias("sin", "more"),
        file("more", "function y = more(x)\ny = sin(x) + 1;\nend\n"),
    ];
    assert_eq!(
        at_2_3("@(t,x) sin(x)", &f),
        [sin(2.0) + 1.0, sin(3.0) + 1.0]
    );
}

#[test]
fn a_function_file_does_not_see_a_captured_handle() {
    let h = file("h", "function y = h(x)\ny = sin(x);\nend\n");
    let want = [sin(2.0) + cos(2.0), sin(3.0) + cos(3.0)];
    let f = [alias("sin", "cos"), h.clone()];
    assert_eq!(at_2_3("@(t,x) h(x) + sin(x)", &f), want);
    let f = [anon("sin", "@(x) cos(x)"), h];
    assert_eq!(at_2_3("@(t,x) h(x) + sin(x)", &f), want);
    // the text that was imported is a function file: it has no captured variables
    let f = [alias("sin", "cos")];
    let t = "function dx = f(t,x)\ndx = sin(x);\nend\n";
    assert_eq!(at_2_3(t, &f), [sin(2.0), sin(3.0)]);
}

#[test]
fn a_captured_anonymous_handle_may_call_the_built_in_of_its_name() {
    let f = [anon("abs", "@(x) abs(x) + 1")];
    assert_eq!(at_2_3("@(t,x) abs(-x)", &f), [3.0, 4.0]);
}

#[test]
fn a_handle_under_a_built_in_name_that_cannot_be_followed_is_refused() {
    let refused = |text: &str, functions: &[FunctionSource], words: &[&str]| {
        let e = match with(text, functions) {
            Ok(imp) => panic!("imported: {text}\n{}", imp.ode),
            Err(e) => e,
        };
        assert_eq!(e.kind, Kind::Unsupported, "{text}: {e}");
        for w in words {
            assert!(
                e.message.to_lowercase().contains(w),
                "{text}: {w} is missing in: {e}"
            );
        }
    };
    // the target is not translated, or is nothing
    for target in ["cosd", "nothing"] {
        let f = [alias("sin", target)];
        let t = format!("`{target}`");
        refused("@(t,x) sin(x)", &f, &["`sin`", &t, "rename"]);
    }
    // two handles call the name, and the request does not say which of them captured it
    let f = [alias("sin", "cos"), anon("g", "@(x) sin(x)")];
    refused("@(t,x) g(x) + sin(x)", &f, &["`sin`", "rename"]);
    // the handle read as a value
    let f = [alias("pi", "cos")];
    refused("@(t,x) pi*x", &f, &["`pi`"]);
}

/// A function of the user's own under the name of a built-in was followed before, and still is,
/// with the same warning.
#[test]
fn a_function_of_your_own_under_a_built_in_name_imports_as_before() {
    let twice = file("twice", "function y = twice(x)\ny = 2*x;\nend\n");
    let imp = with("@(t,x) sin(x)", &[alias("sin", "twice"), twice]).unwrap();
    assert_eq!(
        imp.warnings,
        ["`sin` is your own function `twice.m`, not MATLAB's `sin`"]
    );
    assert_eq!(load(&imp.ode).f(&[2.0, 3.0], &[], 0.0), [4.0, 6.0]);
}

#[test]
fn what_a_captured_name_did_before_stays() {
    // a handle to the function of its own name changes nothing, however many call it
    let f = [alias("sin", "sin"), anon("g", "@(x) sin(x)")];
    let same = [sin(2.0) * 2.0, sin(3.0) * 2.0];
    assert_eq!(at_2_3("@(t,x) g(x) + sin(x)", &f), same);
    // an anonymous handle, called by the text or by a handle of it
    let f = [anon("abs", "@(x) x.^2")];
    assert_eq!(at_2_3("@(t,x) abs(x)", &f), [4.0, 9.0]);
    let f = [anon("abs", "@(x) x.^2"), anon("g", "@(x) abs(x)")];
    assert_eq!(at_2_3("@(t,x) g(x)", &f), [4.0, 9.0]);
    // a number
    let t = "@(t,x) exp*x + exp(1)";
    let captures = [("exp".to_string(), vec![2.0])];
    let imp = from_function(&FunctionInput {
        text: t,
        captures: &captures,
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    assert_eq!(load(&imp.ode).f(&[2.0, 3.0], &[], 0.0), [6.0, 8.0]);
    // the name as an input of the function itself
    assert_eq!(at_2_3("@(t,sin) sin(1)*sin", &[]), [4.0, 6.0]);
}

/// `@name` is a handle to the function, and so is a captured handle: MATLAB never reads a variable
/// of that name for either.
#[test]
fn a_handle_names_the_function_and_not_the_captured_variable() {
    let apply = file("apply", "function y = apply(g, x)\ny = g(x);\nend\n");
    let square = anon("sin", "@(y) y.^2");
    let sin_x = [sin(2.0), sin(3.0)];
    // `@sin` in the text, while the variable sin holds another handle
    let text = "@(t,x) sin(x) + apply(@sin, x)";
    let f = [square.clone(), apply.clone()];
    assert_eq!(at_2_3(text, &f), [4.0 + sin(2.0), 9.0 + sin(3.0)]);
    let twice = file("twice", "function y = twice(x)\ny = 2*x;\nend\n");
    let f = [alias("sin", "twice"), twice, apply.clone()];
    assert_eq!(at_2_3(text, &f), [4.0 + sin(2.0), 6.0 + sin(3.0)]);
    let f = [
        anon("abs", "@(x) abs(x) + 1"),
        anon("g", "@(x) apply(@abs, x)"),
        apply.clone(),
    ];
    assert_eq!(at_2_3("@(t,x) g(x)", &f), [2.0, 3.0]);
    // a captured handle g = @sin beside a variable sin
    let f = [alias("g", "sin"), square.clone()];
    assert_eq!(at_2_3("@(t,x) g(x)", &f), sin_x);
    assert_eq!(
        at_2_3("@(t,x) g(x) + sin(x)", &f),
        [4.0 + sin(2.0), 9.0 + sin(3.0)]
    );
    let f = [alias("g", "sin"), alias("sin", "cos")];
    let want = [sin(2.0) + cos(2.0), sin(3.0) + cos(3.0)];
    assert_eq!(at_2_3("@(t,x) g(x) + sin(x)", &f), want);
    // two captured handles that name each other's function
    let f = [alias("sin", "cos"), alias("cos", "sin")];
    let want = [cos(2.0) + 2.0 * sin(2.0), cos(3.0) + 2.0 * sin(3.0)];
    assert_eq!(at_2_3("@(t,x) sin(x) + 2*cos(x)", &f), want);
    // passed on as a value, such a handle is refused, never computed with the variable
    for variable in [square.clone(), alias("sin", "cos")] {
        let f = [alias("g", "sin"), variable, apply.clone()];
        let got = with("@(t,x) apply(g, x)", &f);
        assert!(got.is_err(), "{}", got.unwrap().ode);
    }
}

/// Two handle texts use a name that one of them captured. The others mean the built-in, and the
/// request does not say which is which.
#[test]
fn a_captured_name_that_two_handle_texts_use_is_refused() {
    let twice = file("twice", "function y = twice(x)\ny = 2*x;\nend\n");
    let cases = [
        vec![anon("abs", "@(x) x.^2"), anon("g", "@(x) abs(x)")],
        vec![alias("abs", "twice"), twice, anon("g", "@(x) abs(x)")],
    ];
    for f in cases {
        let got = with("@(t,x) g(x) + abs(x)", &f);
        let e = match got {
            Ok(imp) => panic!("imported\n{}", imp.ode),
            Err(e) => e,
        };
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("`abs`") && e.message.contains("Rename"),
            "{e}"
        );
    }
}
