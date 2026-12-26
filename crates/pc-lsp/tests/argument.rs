//! A function parameter hides a global name of the same spelling inside the
//! function body (language.md, "Names and order"), so hover and go to
//! definition answer for the parameter there.

mod ask;

use ask::{analysis, at, definition_at, hover_at};

const MODEL: &str = "\
par a=5
v'=f(2,v)-v+minf(v)
f(x,a)=x+a+arg1
minf(v)=1/(1+exp(-v))
g(u)=2*u+a
done
";

#[test]
fn an_argument_is_not_the_parameter_of_the_same_name() {
    let a = analysis(MODEL);
    assert!(
        a.loaded
            .diagnostics
            .iter()
            .all(|d| d.severity != pc_ode::Severity::Error)
    );
    // In the body and in the parameter list.
    for pos in [at(MODEL, 2, "+a", 1), at(MODEL, 2, ",a", 1)] {
        assert_eq!(hover_at(&a, pos).as_deref(), Some("`a`: argument of `f`"));
        assert_eq!(definition_at(&a, pos), Some((2, 4)));
    }
}

#[test]
fn an_argument_is_not_the_state_of_the_same_name() {
    let a = analysis(MODEL);
    let pos = at(MODEL, 3, "-v", 1);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`v`: argument of `minf`")
    );
    assert_eq!(definition_at(&a, pos), Some((3, 5)));
}

#[test]
fn an_argument_that_hides_nothing_has_a_hover() {
    let a = analysis(MODEL);
    let pos = at(MODEL, 4, "*u", 1);
    assert_eq!(hover_at(&a, pos).as_deref(), Some("`u`: argument of `g`"));
    assert_eq!(definition_at(&a, pos), Some((4, 2)));
}

#[test]
fn a_positional_name_leads_to_its_argument() {
    let a = analysis(MODEL);
    let pos = at(MODEL, 2, "arg1", 0);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`arg1`: argument of `f`, declared as `x`")
    );
    assert_eq!(definition_at(&a, pos), Some((2, 2)));
}

#[test]
fn the_function_name_and_names_outside_a_function_are_unchanged() {
    let a = analysis(MODEL);
    let name = at(MODEL, 2, "f(", 0);
    assert_eq!(
        hover_at(&a, name).as_deref(),
        Some("`f`: function of 2 arguments\n\n```ode\nf(x,a)=x+a+arg1\n```")
    );
    // `a` is not a parameter of `g`, and `v` in the state line is the state.
    let global = at(MODEL, 4, "+a", 1);
    let got = hover_at(&a, global).unwrap();
    assert!(got.starts_with("`a`: parameter\n"), "{got}");
    assert_eq!(definition_at(&a, global), Some((0, 4)));
    let state = at(MODEL, 1, ",v", 1);
    assert_eq!(hover_at(&a, state).as_deref(), Some("`v`: ODE variable"));
}
