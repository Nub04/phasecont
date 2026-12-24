//! Forms of MATLAB and SBML that the importer refused, crashed on or reported wrongly.
//!
//! The expected values are MATLAB's (or, for SBML, the specification's), worked out by hand.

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
