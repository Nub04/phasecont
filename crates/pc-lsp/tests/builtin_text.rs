//! What hover and completion say about the builtin functions.

mod ask;

use ask::{analysis, at, hover_at};
use lsp_types::Position;
use pc_lsp::features::completion;

/// The builtins that are not smooth have derivative rules, so continuation runs through them
/// (docs/SPEC.md, "Non-smooth models").
#[test]
fn a_function_that_is_not_smooth_can_be_continued() {
    for (name, call, arguments) in [
        ("abs", "abs(x)", "1 argument"),
        ("heav", "heav(x)", "1 argument"),
        ("sign", "sign(x)", "1 argument"),
        ("mod", "mod(x,2)", "2 arguments"),
        ("min", "min(x,2)", "2 arguments"),
        ("max", "max(x,2)", "2 arguments"),
        ("flr", "flr(x)", "1 argument"),
        ("ceil", "ceil(x)", "1 argument"),
        ("besselis", "besselis(0,x)", "2 arguments"),
    ] {
        let text = format!("x'={call}\ndone\n");
        let a = analysis(&text);
        let want = format!(
            "`{name}`: builtin function of {arguments}. It is not smooth: continuation uses \
             the derivative of the active branch"
        );
        assert_eq!(
            hover_at(&a, at(&text, 0, name, 1)).as_deref(),
            Some(want.as_str())
        );
    }
}

/// A random number has none, and the model cannot be continued.
#[test]
fn a_random_function_is_for_simulation_only() {
    let text = "x'=ran(1)\ndone\n";
    let a = analysis(text);
    assert_eq!(
        hover_at(&a, at(text, 0, "ran", 1)).as_deref(),
        Some(
            "`ran`: builtin function of 1 argument. Continuation cannot use it, because it \
             has no derivative. A model that calls it can only be simulated"
        )
    );
}

/// A model's own `besseli` or `besselis` is listed once, as the model's.
#[test]
fn completion_lists_an_own_name_once() {
    for (text, own, what) in [
        (
            "par besseli=1\nx'=-x+besseli\ndone\n",
            "besseli",
            "parameter",
        ),
        (
            "BesselIs(a)=a\nx'=-besselis(x)\ndone\n",
            "besselis",
            "function of 1 argument",
        ),
    ] {
        let a = analysis(text);
        let items = completion(&a, a.top, Position::new(1, 0));
        let of = |name: &str| -> Vec<String> {
            items
                .iter()
                .filter(|i| i.label.eq_ignore_ascii_case(name))
                .map(|i| i.detail.clone().unwrap_or_default())
                .collect()
        };
        assert_eq!(of(own), [what], "{text:?}");
        let other = if own == "besseli" {
            "besselis"
        } else {
            "besseli"
        };
        assert_eq!(of(other).len(), 1, "{text:?}");
    }
}

/// An aux quantity of the name cannot be read by a formula, so the builtin stays on the list.
#[test]
fn completion_keeps_the_builtin_beside_an_aux_quantity() {
    let a = analysis("x'=-x\naux besseli=besseli(0,x)\ndone\n");
    let mut found: Vec<String> = completion(&a, a.top, Position::new(1, 0))
        .iter()
        .filter(|i| i.label == "besseli")
        .map(|i| i.detail.clone().unwrap_or_default())
        .collect();
    found.sort();
    assert_eq!(found, ["aux quantity", "builtin function of 2 arguments"]);
}
