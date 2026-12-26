//! Hover and go to definition take the name the reader reads at the position:
//! dotted names are one name, a name after a number is a name of its own, and
//! comments and the text after `done` hold none.

mod ask;

use ask::{analysis, at, definition_at, hover_at};

#[test]
fn a_dotted_name_is_one_name() {
    let text = "par k.on=1, k=7\nx.a'=-k.on*x.a\naux P.E=x.a^2\ndone\n";
    let a = analysis(text);
    for inside in [0, 1, 2, 4] {
        let pos = at(text, 1, "k.on", inside);
        assert_eq!(
            hover_at(&a, pos).as_deref(),
            Some("`k.on`: parameter\n\n```ode\npar k.on=1, k=7\n```")
        );
        assert_eq!(definition_at(&a, pos), Some((0, 4)), "inside {inside}");
    }
    let pos = at(text, 1, "x.a", 2);
    assert_eq!(hover_at(&a, pos).as_deref(), Some("`x.a`: ODE variable"));
    let pos = at(text, 2, "P.E", 2);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`P.E`: aux quantity\n\n```ode\naux P.E=x.a^2\n```")
    );
}

#[test]
fn a_name_after_a_number_is_found() {
    let text = "par gna=2\nv'=-2v*2gna+2.5e1v\ndone\n";
    let a = analysis(text);
    let pos = at(text, 1, "2v", 1);
    assert_eq!(hover_at(&a, pos).as_deref(), Some("`v`: ODE variable"));
    let pos = at(text, 1, "2gna", 1);
    assert_eq!(definition_at(&a, pos), Some((0, 4)));
    let pos = at(text, 1, "e1v", 2);
    assert_eq!(hover_at(&a, pos).as_deref(), Some("`v`: ODE variable"));
    // On the digits there is no name.
    assert_eq!(hover_at(&a, at(text, 1, "2gna", 0)), None);
}

#[test]
fn a_name_that_ends_in_digits_stays_whole() {
    let text = "x2'=-x2\ndone\n";
    let a = analysis(text);
    let pos = at(text, 0, "-x2", 2);
    assert_eq!(hover_at(&a, pos).as_deref(), Some("`x2`: ODE variable"));
}

#[test]
fn comments_and_the_text_after_done_have_no_names() {
    let text = "\
# this is a rate
par a=1
x'=-a*x
\" {a=2} set a
# swallow \\
a line without a
done # a
free text a
x'=a
";
    let a = analysis(text);
    for (line, needle, inside) in [
        (0, " a ", 1),
        (3, "set a", 4),
        (5, "without a", 8),
        (6, "# a", 2),
        (7, "text a", 5),
        (8, "=a", 1),
    ] {
        let pos = at(text, line, needle, inside);
        assert_eq!(hover_at(&a, pos), None, "line {line}");
        assert_eq!(definition_at(&a, pos), None, "line {line}");
    }
    // Before all of that the name is found.
    let pos = at(text, 2, "-a", 1);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`a`: parameter\n\n```ode\npar a=1\n```")
    );
}

#[test]
fn a_done_in_an_included_file_does_not_end_the_document() {
    use pc_lsp::analysis::analyze;
    use pc_lsp::overlay::Overlay;

    let mut overlay = Overlay::new();
    overlay.set_buffer("/work/inc.ode", "par a=1\ndone\n".to_string());
    let text = "#include inc.ode\nx'=-a*x\ndone\n";
    let mut loader = overlay.loader(Some("/work"));
    let a = analyze("/work/m.ode", text.to_string(), &mut loader);
    let pos = at(text, 1, "-a", 1);
    assert_eq!(
        hover_at(&a, pos).as_deref(),
        Some("`a`: parameter\n\n```ode\npar a=1\n```")
    );
}
