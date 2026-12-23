//! What the import says about a dotted name.

use pc_import::{FunctionInput, Kind, from_function};

#[test]
fn a_dotted_name_says_how_to_read_a_parameter() {
    let e = from_function(&FunctionInput {
        text: "@(t,x,p) -p.k*x(1)",
        init: &[0.5],
        ..Default::default()
    })
    .expect_err("a struct field is not translated");
    assert_eq!(e.kind, Kind::Unsupported);
    let text = e.to_string();
    assert!(
        text.contains(
            "(`p.k`) is not part of the translated subset; read a parameter by its position, \
             as p(1), in the field order of Params"
        ),
        "{text}"
    );
}
