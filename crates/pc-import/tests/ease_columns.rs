//! `v(k,1)` on a column vector is read and written as `v(k)`. A second index
//! on a row vector stays refused.

mod common;

use common::load;
use pc_import::{CaptureMeta, FunctionInput, Kind, from_function};

fn s(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

/// The right side at `x` of the model that `text` imports to, with the
/// parameters `c` = 0.25 and `w` = 3 and two states.
fn at(text: &str, captures: &[(String, Vec<f64>)], x: [f64; 2]) -> Vec<f64> {
    let params = [("c".to_string(), 0.25), ("w".to_string(), 3.0)];
    let imp = from_function(&FunctionInput {
        text,
        captures,
        params: &params,
        state_names: Some(&s(&["u", "v"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .unwrap_or_else(|e| panic!("{text}: {e}"));
    load(&imp.ode).f(&x, &[0.25, 3.0], 0.0)
}

fn refused(text: &str, captures: &[(String, Vec<f64>)], meta: &[CaptureMeta]) -> String {
    let params = [("c".to_string(), 0.25), ("w".to_string(), 3.0)];
    let e = from_function(&FunctionInput {
        text,
        captures,
        capture_meta: meta,
        params: &params,
        state_names: Some(&s(&["u", "v"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .map(|imp| imp.ode)
    .expect_err(text);
    assert_eq!(e.kind, Kind::Unsupported, "{text}: {e}");
    e.message
}

#[test]
fn a_preallocated_column_is_written_and_read_with_two_indices() {
    let text = "function d = f(t, y, p)\n\
                d = zeros(2,1);\n\
                d(1,1) = p(2,1)*y(2,1);\n\
                d(2,1) = -y(1,1) - p(1,1)*y(end,1) - d(1,1);\n\
                end\n";
    assert_eq!(at(text, &[], [2.0, 4.0]), [12.0, -2.0 - 1.0 - 12.0]);
}

#[test]
fn an_empty_vector_grows_into_a_column() {
    let text = "function d = f(t, y)\n\
                d = [];\n\
                d(1,1) = y(2);\n\
                d(2,1) = -y(1);\n\
                end\n";
    assert_eq!(at(text, &[], [2.0, 4.0]), [4.0, -2.0]);
}

#[test]
fn a_colon_a_local_column_and_the_end_of_the_second_index_work() {
    let text = "function d = f(t, y)\n\
                v = [y(2); -y(1)];\n\
                w = v(:,1);\n\
                d = w([1 2],end);\n\
                end\n";
    assert_eq!(at(text, &[], [2.0, 4.0]), [4.0, -2.0]);
}

#[test]
fn a_captured_column_is_read_with_two_indices() {
    let caps = [("k".to_string(), vec![5.0, 7.0])];
    let got = at("@(t,y) [k(1,1)*y(1,1); k(2,1)*y(2,1)]", &caps, [2.0, 4.0]);
    assert_eq!(got, [10.0, 28.0]);
}

#[test]
fn a_second_index_on_a_row_or_not_1_stays_refused() {
    let caps = [("k".to_string(), vec![5.0, 7.0])];
    let row = [CaptureMeta {
        name: "k".to_string(),
        row: true,
        logical: false,
    }];
    for (text, meta) in [
        (
            "function d = f(t, y)\n r = [1 2];\n d = [r(1,2); y(1)];\n end\n",
            &[][..],
        ),
        (
            "function d = f(t, y)\n r = [1 2];\n d = [r(2,1); y(1)];\n end\n",
            &[],
        ),
        (
            "function d = f(t, y)\n r = [1 2];\n r(2,1) = 5;\n d = r;\n end\n",
            &[],
        ),
        ("@(t,y) [k(2,1); y(1)]", &row[..]),
        ("@(t,y) [y(1,2); y(1)]", &[]),
        (
            "function d = f(t, y)\n d = zeros(2,1);\n d(1,2) = 1;\n end\n",
            &[],
        ),
        ("@(t,y) [y(1,y(1)); y(1)]", &[]),
        ("@(t,y) [y(1,1,1); y(1)]", &[]),
    ] {
        let message = refused(text, &caps, meta);
        assert!(message.contains("indexes a matrix"), "{text}: {message}");
    }
}
