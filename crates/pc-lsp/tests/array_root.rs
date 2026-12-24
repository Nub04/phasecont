//! The name an array is written with, `x` in `x[1..3]` and in `x[j]`, is not a
//! symbol of its own. Hover says which names it stands for and go to
//! definition leads to the line that declares them.

mod ask;

use ask::{analysis, at, definition_at, hover_at};

const MODEL: &str = "\
par d=1
x[1..3]'=-x[j]*d
y[1..2]'=-x[j]
%[4..5]
x[j]'=-x[j]
%
init x[1..3]=1
done
";

#[test]
fn an_array_name_says_which_names_it_stands_for() {
    let a = analysis(MODEL);
    assert!(
        a.loaded
            .diagnostics
            .iter()
            .all(|d| d.severity != pc_ode::Severity::Error)
    );
    let want = Some("`x`: array, `x1` to `x5` (ODE variable)");
    for pos in [
        at(MODEL, 1, "x[1", 0),
        at(MODEL, 1, "-x[j]", 1),
        at(MODEL, 2, "x[j]", 0),
        at(MODEL, 4, "x[j]", 0),
    ] {
        assert_eq!(hover_at(&a, pos).as_deref(), want);
        assert_eq!(definition_at(&a, pos), Some((1, 0)));
    }
    let pos = at(MODEL, 2, "y[1", 0);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`y`: array, `y1` to `y2` (ODE variable)")
    );
    assert_eq!(definition_at(&a, pos), Some((2, 0)));
}

#[test]
fn a_name_without_an_index_or_with_no_array_gives_nothing() {
    // `x1` is a plain declaration, not part of an array, and `q` has none.
    let text = "x1'=-x1\ny'=q[1]\n# x[1]\ndone\n";
    let a = analysis(text);
    assert_eq!(hover_at(&a, at(text, 1, "q[", 0)), None);
    assert_eq!(definition_at(&a, at(text, 1, "q[", 0)), None);
}
