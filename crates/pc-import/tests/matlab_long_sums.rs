//! A sum or product of too many terms is one formula that is too deep to write.

use pc_import::{FunctionInput, Kind, from_function};

fn import(body: &str, n: usize) -> Result<pc_import::Imported, pc_import::ImportError> {
    let text = format!("function d = f(t, x)\n {body}\nend\n");
    let init = vec![1.0; n];
    from_function(&FunctionInput {
        text: &text,
        init: &init,
        ..Default::default()
    })
}

#[test]
fn the_refusal_names_the_function_and_says_to_write_a_loop() {
    for (body, name) in [
        ("d = sum(x) - x;", "`sum`"),
        ("d = mean(x) - x;", "`mean`"),
        ("d = dot(x, x) - x;", "`dot`"),
        ("d = prod(x) - x;", "`prod`"),
        ("d = x*sum(1:200);", "`sum`"),
    ] {
        let e = import(body, 200).unwrap_err();
        assert_eq!(e.kind, Kind::TooLarge, "{body}: {e:?}");
        // The words that were there stay.
        assert!(
            e.message
                .starts_with("an expression is nested too deeply, past the importer's limit"),
            "{}",
            e.message
        );
        assert!(
            e.message.contains(name) && e.message.contains("`for` loop"),
            "{body}: {}",
            e.message
        );
        assert!(e.line == Some(2), "{e:?}");
    }
}

#[test]
fn the_loop_that_the_refusal_names_is_translated() {
    let body = "s = 0;\n for k = 1:numel(x)\n  s = s + x(k);\n end\n d = s - x;";
    import(body, 200).unwrap();
}
