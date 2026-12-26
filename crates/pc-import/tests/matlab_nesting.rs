//! A formula that the `.ode` reader would refuse as too deeply nested is refused by the import.

mod common;

use pc_import::{FunctionInput, Kind, from_function};

/// `n` `if` blocks in a row, each with an early `return`.
fn returns(n: usize) -> Result<pc_import::Imported, pc_import::ImportError> {
    let mut text = "function d = f(t, x)\n".to_string();
    for k in 1..=n {
        text += &format!(" if x(1) > {k}\n d = {k}*x(1); return;\n end\n");
    }
    text += " d = -x(1);\nend\n";
    from_function(&FunctionInput {
        text: &text,
        init: &[1.0],
        ..Default::default()
    })
}

#[test]
fn a_model_that_imports_also_loads() {
    let mut refused = 0;
    for n in [40, 90, 95, 96, 97, 98, 99, 100, 120] {
        match returns(n) {
            // `load` fails the test on any error of the reader.
            Ok(m) => {
                let mut model = common::load(&m.ode);
                assert_eq!(model.f(&[0.5], &[], 0.0), [-0.5], "{n}");
                assert_eq!(model.f(&[1.5], &[], 0.0), [1.5], "{n}");
            }
            Err(e) => {
                assert!(n > 90, "{n}: {e:?}");
                assert_eq!(e.kind, Kind::TooLarge, "{n}: {e:?}");
                assert!(
                    e.message.starts_with("the formula of `")
                        && e.message.contains("more than 200 levels deep")
                        && e.message.contains("`if`"),
                    "{n}: {}",
                    e.message
                );
                refused += 1;
            }
        }
    }
    assert!(refused >= 2, "{refused}");
}
