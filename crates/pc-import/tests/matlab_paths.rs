//! Outputs that are set on some ways through a function only.
//!
//! The rule: wherever MATLAB gives a result, the model gives the same result, or the function is
//! refused with a message that says how to change it. Every expected value below was worked out
//! by hand from MATLAB's rules, one point for each way through the function. A way on which MATLAB
//! stops with "Output argument not assigned" has no expected value.

mod common;

use common::load;
use pc_import::{FunctionInput, ImportError, Imported, Kind, from_function};

fn import(text: &str, n: usize) -> Result<Imported, ImportError> {
    let init = vec![1.0; n];
    from_function(&FunctionInput {
        text,
        init: &init,
        ..Default::default()
    })
}

/// A model of two states `function dx = f(t,x)` with this body and these further functions.
fn two(body: &str, more: &str) -> String {
    format!("function dx = f(t,x)\n{body}\nend\n{more}")
}

type Points<'a> = &'a [(&'a [f64], &'a [f64])];

/// The text loads and gives these values; the warnings that speak of an unset output come back.
fn right(text: &str, points: Points<'_>) -> Vec<String> {
    let n = points[0].0.len();
    let imp = import(text, n).unwrap_or_else(|e| panic!("refused: {e}\n{text}"));
    let mut m = load(&imp.ode);
    for (x, want) in points {
        let got = m.f(x, &[], 0.0);
        assert_eq!(&got[..], *want, "at {x:?}\n{text}\n{}", imp.ode);
    }
    imp.warnings
        .into_iter()
        .filter(|w| w.contains("may be unset on some way"))
        .collect()
}

/// [`right`], and no warning about an unset output.
fn right_quiet(text: &str, points: Points<'_>) {
    let w = right(text, points);
    assert!(w.is_empty(), "warnings {w:?}\n{text}");
}

/// [`right`], and one warning that names the output and the line.
fn right_warned(text: &str, points: Points<'_>, name: &str, line: u32) {
    let w = right(text, points);
    assert_eq!(w.len(), 1, "warnings {w:?}\n{text}");
    let (name, line) = (format!("`{name}`"), format!("line {line},"));
    assert!(
        w[0].contains(&name) && w[0].contains(&line),
        "{}\nwants {name} and {line}\n{text}",
        w[0]
    );
}

/// The function is refused, and the message holds every one of these pieces.
fn refused(text: &str, n: usize, pieces: &[&str]) {
    match import(text, n) {
        Ok(imp) => panic!("loads:\n{text}\n{}", imp.ode),
        Err(e) => {
            let m = e.to_string();
            for p in pieces {
                assert!(m.contains(p), "`{p}` is not in: {m}\n{text}");
            }
        }
    }
}

#[test]
fn p01_return_then_one_branch_if() {
    // line 6 is the `if` without `else`
    let t = two(
        "if x(1) < 0\n dx = [-100; 0];\n return\nend\nif x(1) > 0\n dx = [7; x(2)];\nend",
        "",
    );
    right_warned(
        &t,
        &[(&[2.0, 3.0], &[7.0, 3.0]), (&[-2.0, 3.0], &[-100.0, 0.0])],
        "dx",
        6,
    );
}

#[test]
fn p02_return_then_the_other_case() {
    let t = two(
        "if x(1) >= 0\n dx = [x(2); -x(1)];\n return\nend\nif x(1) < 0\n dx = [x(2); -3*x(1)];\nend",
        "",
    );
    right(
        &t,
        &[(&[-5.0, 2.0], &[2.0, 15.0]), (&[5.0, 2.0], &[2.0, -5.0])],
    );
}

#[test]
fn p03_early_return_then_plain_assignment() {
    let t = two(
        "if x(1) > 0\n dx = [1; 1];\n return\nend\ndx = [x(2); x(1)];",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[3.0, -2.0])],
    );
}

/// The two conditions are the same, so every way sets `dx`. The importer does not compare
/// conditions and warns; the model is MATLAB's at every point.
#[test]
fn p04_output_set_in_an_if_before_the_return() {
    let t = two(
        "if x(1) > 0\n dx = [1; 1];\nend\nif x(1) > 0\n return\nend\ndx = [2; 2];",
        "",
    );
    right_warned(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[2.0, 2.0])],
        "dx",
        2,
    );
}

#[test]
fn p05_saturation_helper_with_guard_returns() {
    let t = two(
        "dx = [sat(x(1)); sat(x(2))];",
        "function y = sat(u)\nif u < -1\n y = -1;\n return\nend\nif u > 1\n y = 1;\n return\nend\n\
         if u >= -1 && u <= 1\n y = u;\nend\nend\n",
    );
    right(
        &t,
        &[
            (&[0.5, -3.0], &[0.5, -1.0]),
            (&[5.0, 0.25], &[1.0, 0.25]),
            (&[-2.0, 2.0], &[-1.0, 1.0]),
            (&[1.0, -1.0], &[1.0, -1.0]),
        ],
    );
}

#[test]
fn p06_recursive_factorial_with_two_ifs() {
    let t = two(
        "dx = [fa(x(1)); x(2)];",
        "function r = fa(n)\nif n <= 0\n r = 1;\n return\nend\nif n > 0\n r = n*fa(n-1);\nend\nend\n",
    );
    right(
        &t,
        &[
            (&[3.0, 2.0], &[6.0, 2.0]),
            (&[0.0, 2.0], &[1.0, 2.0]),
            (&[-1.0, 2.0], &[1.0, 2.0]),
            (&[1.0, 2.0], &[1.0, 2.0]),
        ],
    );
}

#[test]
fn p07_output_first_set_in_a_run_time_loop_after_a_return() {
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\nn = 0;\nwhile n < x(2)\n n = n + 1;\n dx = [n; n];\nend",
        "",
    );
    refused(
        &t,
        2,
        &[
            "`dx`",
            "first set inside the loop at line 7",
            "before the loop",
        ],
    );
}

#[test]
fn p08_elements_of_a_row_against_a_column() {
    // `dx(1) = ...` on a new variable makes a row, the early return a column. Both hold one
    // element per state.
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\nif x(2) > 0\n dx(1) = 2;\n dx(2) = -1;\nend",
        "",
    );
    right_warned(
        &t,
        &[(&[-1.0, 1.0], &[0.0, 0.0]), (&[1.0, 1.0], &[2.0, -1.0])],
        "dx",
        6,
    );
}

#[test]
fn p09_one_branch_if_inside_the_returning_arm() {
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n  dx = [1; 2];\n end\n return\nend\ndx = [3; 4];",
        "",
    );
    right_warned(
        &t,
        &[(&[2.0, 3.0], &[1.0, 2.0]), (&[-2.0, 3.0], &[3.0, 4.0])],
        "dx",
        3,
    );
}

#[test]
fn p10_both_cases_inside_the_returning_arm() {
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n  dx = [1; 2];\n else\n  dx = [5; 6];\n end\n return\nend\ndx = [3; 4];",
        "",
    );
    right_quiet(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 2.0]),
            (&[2.0, -3.0], &[5.0, 6.0]),
            (&[-2.0, 3.0], &[3.0, 4.0]),
        ],
    );
}

#[test]
fn p11_nested_ifs_on_the_way_that_goes_on() {
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\nif x(2) > 0\n if x(1) > 1\n  dx = [1; 1];\n else\n  \
         dx = [2; 2];\n end\nelse\n dx = [3; 3];\nend",
        "",
    );
    right_quiet(
        &t,
        &[
            (&[-2.0, 3.0], &[0.0, 0.0]),
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[0.5, 3.0], &[2.0, 2.0]),
            (&[2.0, -3.0], &[3.0, 3.0]),
        ],
    );
}

#[test]
fn p12_two_ifs_that_both_may_set_the_output() {
    let t = two(
        "if t > 100\n dx = [9; 9];\n return\nend\nif x(1) > 0\n dx = [1; 1];\nend\nif x(2) > 0\n dx = [2; 2];\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[2.0, 2.0]),
            (&[2.0, -3.0], &[1.0, 1.0]),
            (&[-2.0, 3.0], &[2.0, 2.0]),
        ],
    );
}

#[test]
fn p13_elseif_without_else_after_a_return() {
    let t = two(
        "if x(1) > 10\n dx = [0; 0];\n return\nend\nif x(1) > 0\n dx = [1; 1];\nelseif x(1) <= 0\n dx = [2; 2];\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[-2.0, 3.0], &[2.0, 2.0]),
            (&[11.0, 3.0], &[0.0, 0.0]),
        ],
    );
}

#[test]
fn p14_two_outputs_of_a_local_function() {
    let t = two(
        "[a, b] = g(x(1), x(2));\ndx = [a; b];",
        "function [a, b] = g(u, v)\nif u < 0\n a = -1;\n b = -2;\n return\nend\nif v > 0\n a = 1;\n b = 2;\nend\n\
         if v <= 0\n a = 3;\n b = 4;\nend\nend\n",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 2.0]),
            (&[2.0, -3.0], &[3.0, 4.0]),
            (&[-2.0, 3.0], &[-1.0, -2.0]),
        ],
    );
}

#[test]
fn p15_one_output_set_on_some_ways_the_other_on_all() {
    let t = two(
        "[a, b] = g(x(1), x(2));\ndx = [a; b];",
        "function [a, b] = g(u, v)\nb = v;\nif u < 0\n a = -1;\n return\nend\nif u > 0\n a = 1;\n b = 2*v;\nend\nend\n",
    );
    right(
        &t,
        &[(&[2.0, 3.0], &[1.0, 6.0]), (&[-2.0, 3.0], &[-1.0, 3.0])],
    );
}

/// `b` cannot be translated, and nothing asks for it.
const UNASKED: &str = "function [a, b] = g(u)\na = u;\nif u < 0\n b = 0;\n return\nend\nn = 0;\n\
                       while n < u\n n = n + 1;\n b = n;\nend\nend\n";

#[test]
fn p16_an_output_nothing_asks_for_does_not_refuse() {
    let t = two("a = g(x(1));\ndx = [a; x(2)];", UNASKED);
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[2.0, 3.0]), (&[-2.0, 3.0], &[-2.0, 3.0])],
    );
}

#[test]
fn p17_the_same_output_asked_for_refuses() {
    let t = two("[a, b] = g(x(1));\ndx = [a; b];", UNASKED);
    refused(&t, 2, &["`b`", "first set inside the loop"]);
}

#[test]
fn p18_preallocated_output_set_by_index() {
    let t = two(
        "dx = zeros(2,1);\nif x(1) > 0\n dx(1) = 1;\n dx(2) = 1;\n return\nend\ndx(1) = x(2);\ndx(2) = x(1);",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[3.0, -2.0])],
    );
}

#[test]
fn p19_zeros_elements_set_in_one_branch_only() {
    // MATLAB gives (0,0) at (2,-3). The importer does not fill in a zero, so it refuses.
    let t = two(
        "dx = zeros(2,1);\nif x(1) < 0\n dx(1) = -100;\n dx(2) = 0;\n return\nend\n\
         if x(2) > 0\n dx(1) = 1;\n dx(2) = 2;\nend",
        "",
    );
    refused(&t, 2, &["element of `dx`", "line 8", "every element"]);
}

#[test]
fn p20_return_inside_an_unrolled_loop() {
    let t = two(
        "for i = 1:3\n if i == 2\n  dx = [i; i];\n  return\n end\nend\ndx = [0; 0];",
        "",
    );
    right_quiet(&t, &[(&[2.0, 3.0], &[2.0, 2.0])]);
}

#[test]
fn p21_count_in_a_loop_then_return() {
    let t = two(
        "s = 0;\nfor i = 1:3\n if x(1) > i\n  s = s + 1;\n end\nend\nif x(2) < 0\n dx = [s; 0];\n return\nend\n\
         if x(2) >= 0\n dx = [s; 1];\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.5, 3.0], &[2.0, 1.0]),
            (&[2.5, -3.0], &[2.0, 0.0]),
            (&[0.5, 1.0], &[0.0, 1.0]),
        ],
    );
}

#[test]
fn p22_output_set_in_an_if_of_an_unrolled_loop() {
    let t = two(
        "if x(2) < 0\n dx = [0; 0];\n return\nend\nfor i = 1:3\n if x(1) > i\n  dx = [i; i];\n end\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.5, 3.0], &[2.0, 2.0]),
            (&[5.0, 3.0], &[3.0, 3.0]),
            (&[1.5, 3.0], &[1.0, 1.0]),
            (&[2.5, -3.0], &[0.0, 0.0]),
        ],
    );
}

#[test]
fn p23_the_same_without_a_return_is_refused_with_advice() {
    let t = two("for i = 1:3\n if x(1) > i\n  dx = [i; i];\n end\nend", "");
    refused(
        &t,
        2,
        &["`dx`", "only one branch", "line 3", "before the `if`"],
    );
}

#[test]
fn p24_known_while_loop_with_a_return() {
    let t = two(
        "i = 0;\nwhile i < 3\n i = i + 1;\n if i == 3\n  dx = [i; x(1)];\n  return\n end\nend\ndx = [0; 0];",
        "",
    );
    right_quiet(&t, &[(&[2.0, 3.0], &[3.0, 2.0])]);
}

#[test]
fn p25_return_as_the_last_statement() {
    let t = two(
        "if x(1) > 0\n dx = [1; 1];\n return\nend\ndx = [2; 2];\nreturn",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[2.0, 2.0])],
    );
}

#[test]
fn p26_return_in_the_else_branch() {
    let t = two(
        "if x(1) > 0\n a = 5;\nelse\n dx = [0; 0];\n return\nend\ndx = [a; a];",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[5.0, 5.0]), (&[-2.0, 3.0], &[0.0, 0.0])],
    );
}

#[test]
fn p27_returns_in_two_arms_then_two_ifs() {
    let t = two(
        "if x(1) > 1\n dx = [1; 1];\n return\nelseif x(1) < -1\n dx = [-1; -1];\n return\nend\n\
         if x(2) > 0\n dx = [2; 2];\nend\nif x(2) <= 0\n dx = [3; 3];\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[-2.0, 3.0], &[-1.0, -1.0]),
            (&[0.0, 3.0], &[2.0, 2.0]),
            (&[0.0, -3.0], &[3.0, 3.0]),
        ],
    );
}

#[test]
fn p28_three_levels_of_ifs_with_returns() {
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n  if x(1) > 1\n   dx = [1; 1];\n   return\n  end\n  dx = [2; 2];\n end\n \
         if x(2) <= 0\n  dx = [3; 3];\n end\n return\nend\ndx = [4; 4];",
        "",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[0.5, 3.0], &[2.0, 2.0]),
            (&[2.0, -3.0], &[3.0, 3.0]),
            (&[-2.0, 3.0], &[4.0, 4.0]),
        ],
    );
}

#[test]
fn p29_scalar_model() {
    let t = "function dx = f(t,x)\nif x > 2\n dx = -1;\n return\nend\nif x > 0\n dx = -x;\nend\n\
             if x <= 0\n dx = -2*x;\nend\nend\n";
    right(
        t,
        &[
            (&[3.0], &[-1.0]),
            (&[1.5], &[-1.5]),
            (&[-1.0], &[2.0]),
            (&[0.0], &[0.0]),
        ],
    );
}

#[test]
fn p30_a_later_assignment_wins() {
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\nif x(2) > 0\n dx = [1; 1];\nend\ndx = [7; 7];",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[7.0, 7.0]), (&[-2.0, 3.0], &[0.0, 0.0])],
    );
}

#[test]
fn p31_two_returns_that_cover_both_cases() {
    // The importer does not reason about conditions, so it warns although
    // only a NaN would take the third way.
    let t = two(
        "if x(1) > 0\n dx = [1; 1];\n return\nend\nif x(1) <= 0\n dx = [2; 2];\n return\nend",
        "",
    );
    let w = right(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[2.0, 2.0])],
    );
    assert_eq!(w.len(), 1, "{w:?}");
}

#[test]
fn p32_both_arms_of_one_if_return() {
    let t = two(
        "if x(1) > 0\n dx = [1; 1];\n return\nelse\n dx = [2; 2];\n return\nend",
        "",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[2.0, 2.0])],
    );
}

#[test]
fn p33_return_before_the_output_is_set() {
    let t = two("if x(1) > 0\n return\nend\ndx = x;", "");
    right_warned(&t, &[(&[-1.0, 2.0], &[-1.0, 2.0])], "dx", 2);
}

#[test]
fn p34_output_set_only_in_the_returning_branch() {
    let t = two("if x(1) > 0\n dx = [1; 1];\n return\nend", "");
    right_warned(&t, &[(&[2.0, 3.0], &[1.0, 1.0])], "dx", 2);
}

#[test]
fn p35_no_return_and_one_branch_says_what_to_write() {
    let t = two("if x(1) > 0\n dx = [1; 1];\nend", "");
    refused(
        &t,
        2,
        &[
            "`dx`",
            "only one branch of the `if` at line 2",
            "in every branch",
        ],
    );
    assert_eq!(import(&t, 2).unwrap_err().kind, Kind::Mismatch);
}

#[test]
fn p36_an_output_that_is_never_set() {
    let t = two("a = x(1);", "");
    refused(&t, 2, &["never assigns its output `dx`"]);
}

#[test]
fn p37_switch_is_refused_by_name() {
    let t = two(
        "switch x(1)\n case 1\n  dx = x;\n otherwise\n  dx = -x;\nend",
        "",
    );
    refused(&t, 2, &["switch"]);
}

#[test]
fn p38_a_condition_that_is_a_number() {
    let t = two("if x(1)\n dx = [1; 1];\n return\nend\ndx = [2; 2];", "");
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[0.0, 3.0], &[2.0, 2.0])],
    );
}

#[test]
fn p39_short_circuit_conditions() {
    let t = two(
        "if x(1) > 0 && x(2) > 0\n dx = [1; 1];\n return\nend\nif x(1) <= 0 || x(2) <= 0\n dx = [2; 2];\nend",
        "",
    );
    right(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[-2.0, 3.0], &[2.0, 2.0]),
            (&[2.0, -3.0], &[2.0, 2.0]),
        ],
    );
}

#[test]
fn p40_return_inside_a_run_time_loop_stays_refused() {
    let t = two(
        "n = 0;\nwhile n < x(1)\n n = n + 1;\n if n > 2\n  dx = x;\n  return\n end\nend\ndx = -x;",
        "",
    );
    refused(&t, 2, &["`return`", "break"]);
}

#[test]
fn p41_index_assignment_in_an_else_branch() {
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\ndx = zeros(2,1);\nif x(2) > 0\n dx = [1; 1];\nelse\n \
         dx(1) = 3;\n dx(2) = 4;\nend",
        "",
    );
    right_quiet(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 1.0]),
            (&[2.0, -3.0], &[3.0, 4.0]),
            (&[-2.0, 3.0], &[0.0, 0.0]),
        ],
    );
}

#[test]
fn p42_local_function_called_twice() {
    let t = two(
        "dx = [h(x(1)); h(x(2))];",
        "function y = h(u)\ny = 0;\nif u > 0\n y = u;\n return\nend\ny = -u*2;\nend\n",
    );
    right_quiet(
        &t,
        &[(&[2.0, 3.0], &[2.0, 3.0]), (&[-2.0, -3.0], &[4.0, 6.0])],
    );
}

#[test]
fn p43_a_value_set_before_a_run_time_loop_that_sets_it_again() {
    // At (2,11) MATLAB gives (11,11), the loop's value and not the one set before it.
    let t = two(
        "if x(1) < 0\n dx = [0; 0];\n return\nend\nif x(2) > 10\n dx = [1; 1];\nend\nn = 0;\n\
         while n < x(2)\n n = n + 1;\n dx = [n; n];\nend",
        "",
    );
    refused(
        &t,
        2,
        &["`dx`", "line 6", "before the `if` or in every branch"],
    );
}

#[test]
fn p44_output_that_is_the_variable_of_an_empty_loop() {
    let t = "function dx = f(t,x)\nif x < 0\n dx = 0;\n return\nend\nfor dx = 1:0\nend\nend\n";
    refused(t, 1, &["`dx`", "zero times"]);
}

#[test]
fn p45_a_later_variable_of_the_way_that_goes_on() {
    let t = two(
        "a = 0;\nif x(1) > 0\n a = 1;\n if x(2) > 0\n  dx = [a; 10];\n  return\n end\n a = 2;\nend\ndx = [a; 20];",
        "",
    );
    right_quiet(
        &t,
        &[
            (&[2.0, 3.0], &[1.0, 10.0]),
            (&[2.0, -3.0], &[2.0, 20.0]),
            (&[-2.0, 3.0], &[0.0, 20.0]),
        ],
    );
}

#[test]
fn p46_recursion_that_returns_in_the_first_if() {
    let t = two(
        "dx = [s(x(1)); x(2)];",
        "function r = s(n)\nif n >= 1\n r = n + s(n-1);\n return\nend\nif n < 1\n r = 0;\nend\nend\n",
    );
    right(
        &t,
        &[(&[3.0, 1.0], &[6.0, 1.0]), (&[0.0, 1.0], &[0.0, 1.0])],
    );
}

#[test]
fn p47_a_loop_on_the_way_that_goes_on_changes_a_set_output() {
    let t = two(
        "dx = [0; 0];\nif x(1) < 0\n dx = [-1; -1];\n return\nend\nn = 0;\nwhile n < x(2)\n n = n + 1;\n dx = [n; n];\nend",
        "",
    );
    right_quiet(
        &t,
        &[
            (&[2.0, 3.0], &[3.0, 3.0]),
            (&[2.0, -3.0], &[0.0, 0.0]),
            (&[-2.0, 3.0], &[-1.0, -1.0]),
        ],
    );
}

#[test]
fn p48_the_returning_arm_is_the_second_of_two_ways_that_go_on() {
    // c1 and d return 1; c1 without d is an error in MATLAB; else 2.
    let t = "function dx = f(t,x)\nif x > 0\n if x > 1\n  dx = 1;\n  return\n end\nelse\n dx = 2;\nend\nend\n";
    right_warned(t, &[(&[3.0], &[1.0]), (&[-3.0], &[2.0])], "dx", 2);
}

#[test]
fn too_many_partial_ifs_in_a_row_are_refused_for_their_number() {
    // `dx` has a value after an early return only, so each `if` adds one more way to it. With
    // 1100 of them the limit is met where an `if` ends, with 1000 where the return joins.
    for n in [1000, 1100] {
        let mut body = String::from("if x(2) < 0\n dx = [0; 0];\n return\nend\n");
        for i in 0..n {
            body.push_str(&format!("if x(1) > {i}\n dx = [{i}; x(2)];\nend\n"));
        }
        let e = import(&two(&body, ""), 2).unwrap_err();
        assert_eq!(e.kind, Kind::TooLarge, "{n}: {e}");
        assert!(
            e.message.contains("`dx`") && e.message.contains("fewer `if` statements"),
            "{n}: {e}"
        );
        assert!(!e.message.contains("only one branch"), "{n}: {e}");
    }
}

#[test]
fn p49_the_output_of_a_local_function_that_may_stay_unset_is_warned() {
    let t = two(
        "dx = [g(x(1)); x(2)];",
        "function y = g(u)\nif u > 0\n y = u;\n return\nend\nend\n",
    );
    let w = right(&t, &[(&[2.0, 3.0], &[2.0, 3.0])]);
    assert_eq!(w.len(), 1, "{w:?}");
    assert!(w[0].contains("`y`") && w[0].contains("`g`"), "{}", w[0]);
}

#[test]
fn p50_many_partial_ifs_in_a_row_stay_small() {
    // Each `if` may set the output again. The model must load and stay short.
    let mut body = String::from("if x(2) < 0\n dx = [0; 0];\n return\nend\n");
    for i in 0..60 {
        body.push_str(&format!("if x(1) > {i}\n dx = [{i}; x(2)];\nend\n"));
    }
    let t = two(&body, "");
    right(
        &t,
        &[
            (&[100.0, 3.0], &[59.0, 3.0]),
            (&[7.5, 3.0], &[7.0, 3.0]),
            (&[7.5, -3.0], &[0.0, 0.0]),
        ],
    );
    let imp = import(&t, 2).unwrap();
    assert!(imp.ode.len() < 40_000, "{} bytes", imp.ode.len());
}

#[test]
fn p51_partial_ifs_nested_in_partial_ifs_do_not_grow_without_end() {
    let mut body = String::from("if x(2) < 0\n dx = [0; 0];\n return\nend\n");
    for i in 0..40 {
        body.push_str(&format!(
            "if x(1) > {i}\n if x(2) > {i}\n  dx = [{i}; 1];\n end\nend\n"
        ));
    }
    let t = two(&body, "");
    right(
        &t,
        &[
            (&[100.0, 100.0], &[39.0, 1.0]),
            (&[100.0, 4.5], &[4.0, 1.0]),
            (&[7.5, -3.0], &[0.0, 0.0]),
        ],
    );
    let imp = import(&t, 2).unwrap();
    assert!(imp.ode.len() < 80_000, "{} bytes", imp.ode.len());
}

#[test]
fn p52_a_return_inside_an_arm_that_itself_returns() {
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n  dx = [1; 1];\n  return\n end\n return\nend\ndx = [2; 2];",
        "",
    );
    let w = right(
        &t,
        &[(&[2.0, 3.0], &[1.0, 1.0]), (&[-2.0, 3.0], &[2.0, 2.0])],
    );
    assert_eq!(w.len(), 1, "{w:?}");
    assert!(w[0].contains("line 2, column 1"), "{}", w[0]);
}

#[test]
fn p53_a_return_that_grows_the_output_to_one_element() {
    // With `x(1) > 0` MATLAB stops: `dx` is unset there or has one element. So the text is the
    // one the function had before, and a warning says why.
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n else\n  dx(1) = x(2);\n end\n return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    right(&t, &[(&[-2.0, 3.0], &[3.0, 2.0])]);
    let imp = import(&t, 2).unwrap();
    assert!(imp.ode.contains("x1'=x2\nx2'=(-x1)\n"), "{}", imp.ode);
    assert!(
        imp.warnings
            .iter()
            .any(|w| w.contains("`dx` does not have 2 elements")),
        "{:?}",
        imp.warnings
    );
    // The same value on every way to the `return` is refused, as before.
    let t = two(
        "if x(1) > 0\n dx(1) = x(2);\n return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    refused(&t, 2, &["differ in size or kind"]);
}

#[test]
fn p54_the_short_value_is_dropped_also_below_another_return() {
    let t = two(
        "if x(2) > 5\n dx = [9; 9];\n return\nend\nif x(1) > 0\n if x(2) > 0\n  dx(1) = 7;\n end\n \
         return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    right(
        &t,
        &[(&[2.0, 6.0], &[9.0, 9.0]), (&[-2.0, 3.0], &[3.0, 2.0])],
    );
    let ode = import(&t, 2).unwrap().ode;
    let both = "(if((((x2>5)&1)|((x1>0)&1)))then(9)else(";
    assert!(
        ode.contains(&format!("x1'={both}x2))\nx2'={both}(-x1)))\n")),
        "{ode}"
    );
}

#[test]
fn p55_a_row_and_a_column_on_two_ways() {
    // A row on one way and a column on another are the same equations.
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n else\n  dx(1) = 7;\n  dx(2) = 8;\n end\n return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    right(
        &t,
        &[(&[-2.0, 3.0], &[3.0, 2.0]), (&[2.0, -3.0], &[7.0, 8.0])],
    );
}

#[test]
fn p56_a_wrong_length_that_a_way_always_has_is_refused() {
    // With `x(2) <= 0` the function always sets three elements for two states. The way that has
    // only one of its ways set must not replace it.
    let t = two(
        "if x(2) > 0\n if x(1) > 0\n  dx = [1; 2];\n end\n return\nend\ndx = [1; 2; 3];",
        "",
    );
    refused(&t, 2, &["differ in size or kind"]);
    // The same when the long value is that of the early `return`.
    let t = two(
        "if x(1) > 0\n dx = [1; 2; 3];\n return\nend\nif x(2) > 0\n dx = [x(2); -x(1)];\nend",
        "",
    );
    refused(&t, 2, &["differ in size or kind"]);
    // And when only one of two wrong values can be unset.
    let t = two(
        "if x(1) > 0\n if x(2) > 0\n  dx(1) = 7;\n end\n return\nend\nif x(1) < -1\n dx = 5;\n \
         return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    refused(&t, 2, &["differ in size or kind"]);
}

#[test]
fn p57_a_wrong_length_behind_an_if_that_can_leave_it_unset_still_loads() {
    // With `x(2) <= 0` MATLAB stops or gives a wrong number of elements, so the early `return`
    // holds every result. The function loaded with that text before and keeps it.
    let t = two(
        "if x(2) > 0\n dx = [x(2); -x(1)];\n return\nend\nif x(1) > 0\n if x(1) > 1\n  dx(1) = 7;\n \
         end\nelse\n dx = [1; 2; 3];\nend",
        "",
    );
    right(
        &t,
        &[(&[-2.0, 3.0], &[3.0, 2.0]), (&[2.0, 5.0], &[5.0, -2.0])],
    );
    let imp = import(&t, 2).unwrap();
    assert!(imp.ode.contains("x1'=x2\nx2'=(-x1)\n"), "{}", imp.ode);
}

/// An element of a `zeros` vector that only one way sets. The message names the output and the
/// `if`, and the remedy it gives loads.
#[test]
fn p60_the_advice_for_an_element_of_one_way_loads() {
    let rest = "dx = [x(2); -x(1)];";
    for body in [
        format!("dx = zeros(2,1);\nif x(1) > 0\n return\nend\n{rest}"),
        "dx = zeros(2,1);\nif x(1) > 0\n return\nend\ndx(1) = x(2);\ndx(2) = -x(1);".to_string(),
        format!("if x(1) > 0\n dx = zeros(2,1);\n return\nend\n{rest}"),
    ] {
        let line = body.lines().position(|l| l.starts_with("if")).unwrap() + 2;
        refused(
            &two(&body, ""),
            2,
            &[
                "an element of `dx` is assigned on one path only",
                &format!("(the `if` at line {line},"),
                "before each `return`, give the full value, for two elements for example `[0;0]`",
            ],
        );
    }
    // What the message says to write.
    for body in [
        format!("dx = [0;0];\nif x(1) > 0\n return\nend\n{rest}"),
        "dx = zeros(2,1);\nif x(1) > 0\n dx = [0;0];\n return\nend\ndx(1) = x(2);\ndx(2) = -x(1);"
            .to_string(),
        format!("if x(1) > 0\n dx = [0;0];\n return\nend\n{rest}"),
    ] {
        right(
            &two(&body, ""),
            &[(&[1.0, 2.0], &[0.0, 0.0]), (&[-1.0, 2.0], &[2.0, 1.0])],
        );
    }
}

/// Outputs of different size on two ways: the message asks for the full value before `return`.
#[test]
fn p61_the_mismatch_message_asks_for_the_full_value() {
    let t = two(
        "if x(1) > 0\n dx = 0;\n return\nend\ndx = [x(2); -x(1)];",
        "",
    );
    refused(
        &t,
        2,
        &[
            "differ in size or kind",
            "before each `return`, give the full value, for two elements for example `[0;0]`",
        ],
    );
}
