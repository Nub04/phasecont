//! `besseli` and `besselis` are builtin functions. A model that declares one of the two names
//! itself loaded before they were, so it keeps its own meaning, with a warning that XPPAUT
//! refuses the name.

use pc_ode::{Loaded, MapLoader, Severity, SourceMap, load};

fn loaded(src: &str) -> Loaded {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    load(top, &mut map, &mut MapLoader::new())
}

fn codes(l: &Loaded, severity: Severity) -> Vec<String> {
    l.diagnostics
        .iter()
        .filter(|d| d.severity == severity)
        .map(|d| d.code.to_string())
        .collect()
}

#[test]
fn the_two_functions_load_without_a_message() {
    for text in [
        "x'=besseli(0,x)\ndone\n",
        "x'=BesselI(1,x)\ndone\n",
        "par n=2\nx'=besselis(n,x)\ndone\n",
    ] {
        let l = loaded(text);
        assert!(l.diagnostics.is_empty(), "{text:?}: {:?}", l.diagnostics);
    }
}

#[test]
fn besseli_is_smooth_and_besselis_has_a_kink() {
    assert!(loaded("x'=besseli(0,x)\ndone\n").info.smooth);
    assert!(!loaded("x'=besselis(0,x)\ndone\n").info.smooth);
}

#[test]
fn the_wrong_number_of_arguments_is_an_error() {
    for name in ["besseli", "besselis"] {
        let l = loaded(&format!("x'={name}(x)\ndone\n"));
        assert_eq!(codes(&l, Severity::Error), ["ODE0048"], "{name}");
    }
}

#[test]
fn a_bare_name_is_an_error() {
    let l = loaded("x'=besseli+x\ndone\n");
    assert_eq!(codes(&l, Severity::Error), ["ODE0049"]);
}

#[test]
fn a_model_keeps_its_own_name_with_a_warning() {
    for text in [
        "x'=-x+besseli\npar besseli=1\ndone\n",
        "x'=-x+besselis\npar besselis=1\ndone\n",
        "besseli(n,a)=n+a\nx'=besseli(1,x)\ndone\n",
        "besselis(a)=a\nx'=-besselis(x)\ndone\n",
        "besseli=2*x\nx'=-besseli\ndone\n",
        "besseli'=-besseli\ndone\n",
        "f(besseli)=2*besseli\nx'=f(x)\ndone\n",
    ] {
        let l = loaded(text);
        assert!(
            codes(&l, Severity::Error).is_empty(),
            "{text:?}: {:?}",
            l.diagnostics
        );
        assert!(l.info.smooth, "{text:?}");
        if !text.starts_with("f(") {
            assert_eq!(codes(&l, Severity::Warning), ["ODE0013"], "{text:?}");
        }
    }
}

/// Other builtins stay reserved.
#[test]
fn besselj_cannot_be_declared() {
    let l = loaded("x'=-x\npar besselj=1\ndone\n");
    assert_eq!(codes(&l, Severity::Error), ["ODE0040"]);
}

/// Where the language reference says which names are reserved, it names the two that a model
/// may declare.
#[test]
fn the_language_reference_names_the_exception() {
    let text = include_str!("../docs/language.md");
    for start in [
        "- Reserved names cannot be declared",
        "- Function parameters follow the same rules",
        "| ODE0040 |",
        "| ODE0013 |",
        "One warning code, \"XPPAUT",
    ] {
        let line = text.lines().find(|l| l.starts_with(start)).expect(start);
        for name in ["`besseli`", "`besselis`"] {
            assert!(line.contains(name), "{start}: no {name}");
        }
    }
}

/// XPPAUT 8.5.2 refuses a parameter or a function of the name, but loads a file with such an
/// `aux` quantity and only reports it, so the warning on an aux line must not say "refuses".
#[test]
fn the_warning_on_an_aux_name_does_not_say_that_xppaut_refuses_it() {
    for name in ["besseli", "besselis"] {
        let text = format!("x'=-x\naux {name}=x\ndone\n");
        let mut map = SourceMap::new();
        let top = map.add("t.ode", text);
        let l = load(top, &mut map, &mut MapLoader::new());
        let messages: Vec<&str> = l.diagnostics.iter().map(|d| d.message.as_str()).collect();
        assert_eq!(messages.len(), 1, "{messages:?}");
        assert!(!messages[0].contains("refuses"), "{messages:?}");
        assert!(messages[0].contains("aux quantity"), "{messages:?}");
    }
}

/// No formula can read an aux quantity, so one of the name leaves the builtin callable, as in
/// XPPAUT 8.5.2 (measured with `aux besseli=besseli(0,x)`, which gives 1.2660658 at x = 1).
#[test]
fn an_aux_quantity_of_the_name_leaves_the_builtin() {
    for text in [
        "x'=-x\naux besseli=besseli(0,x)\ndone\n",
        "x'=-x+besselis(1,x)\naux besselis=x\ndone\n",
        "aux besseli=x\nv=besseli(0,x)\nx'=-v\ndone\n",
    ] {
        let l = loaded(text);
        assert!(
            codes(&l, Severity::Error).is_empty(),
            "{text:?}: {:?}",
            l.diagnostics
        );
        assert_eq!(codes(&l, Severity::Warning), ["ODE0013"], "{text:?}");
    }
    let l = loaded("x'=-x\naux besselis=besselis(0,x)\ndone\n");
    assert!(!l.info.smooth);
}
