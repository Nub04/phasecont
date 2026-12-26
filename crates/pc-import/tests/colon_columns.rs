//! `x(:)` is a column, whatever shape `x` has, as in MATLAB.

mod common;

use common::load;
use pc_import::{CaptureMeta, FunctionInput, Kind, from_function};

const PARAMS: [(&str, f64); 2] = [("c", 0.25), ("w", 3.0)];

/// The imported model text, or the refusal.
fn import(
    text: &str,
    captures: &[(String, Vec<f64>)],
    meta: &[CaptureMeta],
) -> Result<String, pc_import::ImportError> {
    let params = PARAMS.map(|(n, v)| (n.to_string(), v));
    let states = ["u".to_string(), "v".to_string()];
    from_function(&FunctionInput {
        text,
        captures,
        capture_meta: meta,
        params: &params,
        state_names: Some(&states),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .map(|imp| imp.ode)
}

/// The right side at `u` = 2, `v` = 4 of the model that the body imports to.
fn rhs(body: &str) -> Vec<f64> {
    let text = format!("function d = f(t, y, p)\n{body}\nend\n");
    let ode = import(&text, &[], &[]).unwrap_or_else(|e| panic!("{body}: {e}"));
    load(&ode).f(&[2.0, 4.0], &[0.25, 3.0], 0.0)
}

fn refusal(body: &str) -> String {
    let text = format!("function d = f(t, y, p)\n{body}\nend\n");
    let e = import(&text, &[], &[]).expect_err(body);
    assert!(
        matches!(e.kind, Kind::Unsupported | Kind::Mismatch),
        "{body}: {e}"
    );
    e.message
}

#[test]
fn a_row_read_with_a_colon_is_a_column() {
    let size = "d = [size(w,1); size(w,2)];";
    assert_eq!(
        rhs(&format!("r = [y(1) y(2)]; w = r(:); {size}")),
        [2.0, 1.0]
    );
    assert_eq!(rhs("r = [y(1) y(2)]; w = r(:); d = w + y;"), [4.0, 8.0]);
    assert_eq!(rhs("r = [y(2) y(1)]; d = r(:);"), [4.0, 2.0]);
    // Two of them stack, as two columns do.
    let two = "r = [y(2) 7]; s = [y(1) 5]; a = [r(:); s(:)]; d = a([1 3]);";
    assert_eq!(rhs(two), [4.0, 2.0]);
    // A transpose makes the row again.
    assert_eq!(
        rhs("r = [y(1) y(2)]; w = r(:).'; d = [size(w,1); size(w,2)];"),
        [1.0, 2.0]
    );
    assert_eq!(rhs("w = y(:); d = [size(w,1); size(w,2)];"), [2.0, 1.0]);
    assert_eq!(rhs("w = p(:); d = [size(w,1); size(w,2)];"), [2.0, 1.0]);
    assert_eq!(
        rhs("s = y(1); w = s(:); d = [size(w,1); size(w,2)];"),
        [1.0, 1.0]
    );
    assert_eq!(
        rhs("e = zeros(1,0); w = e(:); d = [size(w,1); size(w,2)];"),
        [0.0, 1.0]
    );
    assert_eq!(
        rhs("e = []; w = e(:); d = [size(w,1); size(w,2)];"),
        [0.0, 1.0]
    );
}

#[test]
fn a_captured_row_read_with_a_colon_is_a_column() {
    let caps = [("k".to_string(), vec![5.0, 7.0])];
    let row = [CaptureMeta {
        name: "k".to_string(),
        row: true,
        logical: false,
    }];
    let ode = import("@(t,y) k(:).*y", &caps, &row).expect("k(:).*y");
    assert_eq!(load(&ode).f(&[2.0, 4.0], &[0.25, 3.0], 0.0), [10.0, 28.0]);
}

#[test]
fn a_loop_over_a_row_read_with_a_colon_is_refused() {
    // MATLAB runs such a loop once, over the whole column.
    let message = refusal("r = [y(1) y(2)]; a = 0; for v = r(:); a = a + 1; end; d = [a; a];");
    assert!(message.contains("once per column"), "{message}");
    let message = refusal("r = [y(1) y(2)]; d = [r(:) y];");
    assert!(message.contains("matrix"), "{message}");
}

#[test]
fn a_colon_on_the_left_writes_the_elements_that_are_there() {
    assert_eq!(rhs("d = zeros(2,1); d(:) = [y(2) y(1)];"), [4.0, 2.0]);
    assert_eq!(rhs("d = zeros(2,1); d(:) = y(1);"), [2.0, 2.0]);
    assert_eq!(rhs("d = zeros(2,1); d(:,1) = [y(2); y(1)];"), [4.0, 2.0]);
    assert_eq!(rhs("d(:,1) = [y(2) y(1)];"), [4.0, 2.0]);
    assert_eq!(rhs("d = []; d(:,1) = [y(2); y(1)];"), [4.0, 2.0]);
    // A row stays a row.
    let row = "r = zeros(1,2); r(:) = [y(2); y(1)]; d = [size(r,1); r(1)];";
    assert_eq!(rhs(row), [1.0, 4.0]);
    for body in [
        "d(:) = [y(2); y(1)];",
        "d = []; d(:) = [y(2); y(1)];",
        "d = zeros(1,0); d(:,1) = [y(2); y(1)];",
    ] {
        let message = refusal(body);
        assert!(message.contains("create it first"), "{body}: {message}");
    }
    let message = refusal("d = zeros(2,1); d(:) = [y(1); y(2); 1];");
    assert!(
        message.contains("3 values are assigned to 2 places"),
        "{message}"
    );
    let message = refusal("d = zeros(2,1); d(:,1) = [];");
    assert!(message.contains("deleting"), "{message}");
}

/// A row on one way and a column on the other have the same count: the sentence
/// has to name the orientation.
#[test]
fn a_row_on_one_way_and_a_column_on_the_other_is_said_in_those_words() {
    let message =
        refusal("r = [y(1) y(2)]; if y(1) > 0; a = r(:); else; a = [0 0]; end; d = [a(1); a(2)];");
    assert!(
        message.contains("`a` is a column vector in the then-branch and a row vector"),
        "{message}"
    );
    let message =
        refusal("r = [y(1) y(2)]; if y(1) > 0; a = r; else; a = r(:); end; d = [a(1); a(2)];");
    assert!(
        message.contains("`a` is a row vector in the then-branch and a column vector"),
        "{message}"
    );
    let message = refusal(
        "a = [y(1) y(2)]; for i = 1:floor(abs(y(1))*4); a = a(:)*2; end; d = [a(1); a(2)];",
    );
    assert!(
        message.contains("`a` turns from a row vector into a column vector"),
        "{message}"
    );
}

/// Nothing reads the output of the entry function again, so a row before one
/// `return` and a column at the end are the same equations.
#[test]
fn a_row_and_a_column_output_of_the_entry_function_are_the_same_equations() {
    let row_late = "r = [y(1) y(2)]; d = r(:); if y(1) > 5; return; end; d = [7 9];";
    assert_eq!(rhs(row_late), [7.0, 9.0]);
    let row_early = "r = [y(1) y(2)]; d = r; if y(1) > 0; return; end; d = r(:) * 3;";
    assert_eq!(rhs(row_early), [2.0, 4.0]);
    // The caller of another function reads the orientation: still refused.
    let text = "function d = f(t, y, p)\nw = g(y(1)); d = [size(w,1); size(w,2)];\nend\n\
                function w = g(a)\nr = [a a]; w = r(:); if a > 0; return; end; w = [a a];\nend\n";
    let e = import(text, &[], &[]).expect_err(text);
    assert!(matches!(e.kind, Kind::Mismatch), "{e}");
}
