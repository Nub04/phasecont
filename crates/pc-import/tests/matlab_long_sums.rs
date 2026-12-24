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
fn the_refusal_names_the_function_and_says_to_write_it_in_parts() {
    for (body, name, parts) in [
        ("d = sum(x) - x;", "`sum`", "`sum(x(1:100)) + sum("),
        ("d = mean(x) - x;", "`mean`", "`(sum(x(1:100)) + sum("),
        (
            "d = dot(x, x) - x;",
            "`dot`",
            "`dot(x(1:100), y(1:100)) + dot(",
        ),
        ("d = prod(x) - x;", "`prod`", "`prod(x(1:100)) * prod("),
        ("d = x*sum(1:200);", "`sum`", "`sum(x(1:100)) + sum("),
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
            e.message.contains(name) && e.message.contains(parts),
            "{body}: {}",
            e.message
        );
        assert!(e.line == Some(2), "{e:?}");
    }
}

/// `op(a(1:100)) JOIN op(a(101:200)) JOIN ...` for the first `n` entries of `a`.
fn parts(op: &str, join: &str, n: usize) -> String {
    let part = |i: usize| format!("{op}(a({}:{}))", i + 1, (i + 100).min(n));
    (0..n).step_by(100).map(part).collect::<Vec<_>>().join(join)
}

// A loop over one variable stops at about 500 turns, so the message does not name one.
#[test]
fn the_parts_that_the_refusal_names_are_translated() {
    for (op, join) in [("sum", " + "), ("prod", " * ")] {
        let body = format!(
            "a = ones(1000,1)*x(1); d = [{}; x(2)];",
            parts(op, join, 1000)
        );
        import(&body, 2).unwrap_or_else(|e| panic!("{op}: {e:?}"));
    }
}
