//! Hover shows the line that declares a name.

mod ask;

use ask::{analysis, at, hover_at};
use pc_lsp::analysis::analyze;
use pc_lsp::overlay::Overlay;

const MODEL: &str = "\
par a=1, b=0.5  # rates
number n=3
!c=a*2
  w=x+n
aux total=w
f(u)=u*c
table g % 5 0 1 t*t
x'=-a*x+f(x)+g(x)+w
done
";

fn hover(line: u32, needle: &str, inside: usize) -> String {
    let a = analysis(MODEL);
    hover_at(&a, at(MODEL, line, needle, inside)).expect("a hover")
}

/// The hover of a name with its declaring line.
fn shown(head: &str, line: &str) -> String {
    format!("{head}\n\n```ode\n{line}\n```")
}

#[test]
fn a_parameter_shows_its_line() {
    assert_eq!(
        hover(7, "a*x", 0),
        shown("`a`: parameter", "par a=1, b=0.5  # rates")
    );
}

#[test]
fn a_number_a_derived_parameter_and_a_fixed_quantity_show_their_lines() {
    assert_eq!(hover(3, "+n", 1), shown("`n`: number", "number n=3"));
    assert_eq!(hover(5, "*c", 1), shown("`c`: derived parameter", "!c=a*2"));
    // The indentation of the line is left out.
    assert_eq!(hover(7, "+w", 1), shown("`w`: fixed quantity", "w=x+n"));
}

#[test]
fn a_function_a_table_and_an_aux_quantity_show_their_lines() {
    assert_eq!(
        hover(7, "f(x)", 0),
        shown("`f`: function of 1 argument", "f(u)=u*c")
    );
    assert_eq!(
        hover(7, "g(x)", 0),
        shown("`g`: table", "table g % 5 0 1 t*t")
    );
    assert_eq!(
        hover(4, "total", 0),
        shown("`total`: aux quantity", "aux total=w")
    );
}

#[test]
fn a_state_a_builtin_and_an_argument_get_no_line() {
    assert_eq!(hover(7, "x'", 0), "`x`: ODE variable");
    assert_eq!(hover(5, "u*", 0), "`u`: argument of `f`");
    let text = "x'=sin(x)\ndone\n";
    let a = analysis(text);
    let got = hover_at(&a, at(text, 0, "sin", 0)).unwrap();
    assert!(!got.contains("```"), "{got}");
}

#[test]
fn the_line_of_an_included_file_is_shown() {
    let mut overlay = Overlay::new();
    overlay.set_buffer("/work/p.ode", "par rate=2\n".to_string());
    let text = "#include p.ode\nx'=-rate*x\ndone\n";
    let mut loader = overlay.loader(Some("/work"));
    let a = analyze("/work/m.ode", text.to_string(), &mut loader);
    assert_eq!(
        hover_at(&a, at(text, 1, "rate", 0)).unwrap(),
        shown("`rate`: parameter", "par rate=2")
    );
}

#[test]
fn a_long_line_is_cut_around_the_name() {
    let list: Vec<String> = (0..100).map(|i| format!("p{i}={i}")).collect();
    let text = format!("par {}\nx'=-p80*x\ndone\n", list.join(", "));
    let a = analysis(&text);
    let got = hover_at(&a, at(&text, 1, "p80", 0)).unwrap();
    let line = got.lines().nth(3).unwrap();
    assert!(line.contains("p80=80"), "{line}");
    assert!(line.starts_with("... ") && line.ends_with(" ..."), "{line}");
    assert!(line.len() <= 208, "{}", line.len());
}

#[test]
fn a_long_line_with_letters_outside_ascii_is_cut_between_letters() {
    let comment = "\u{e9}".repeat(300);
    let text = format!("par a=1 # {comment}\nx'=-a*x\ndone\n");
    let a = analysis(&text);
    let got = hover_at(&a, at(&text, 1, "a*", 0)).unwrap();
    assert!(got.contains("par a=1 # "), "{got}");
    assert!(got.contains(" ..."), "{got}");
}

#[test]
fn a_statement_over_two_lines_is_shown_whole() {
    let text = "par a=1, \\\n b=2\nx'=-b*x\ndone\n";
    let a = analysis(text);
    assert_eq!(
        hover_at(&a, at(text, 2, "b*", 0)).unwrap(),
        shown("`b`: parameter", "par a=1, \\\n b=2")
    );
}
