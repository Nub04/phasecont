//! XPPAUT 8.5.2 reads lines of up to 1021 characters (measured 2026-12-24); the importer
//! writes each formula on one line and says when a line is longer.

use pc_import::from_sbml;

/// A state `S` with the rate rule `S' = <parameter>`, so that the length of the parameter's
/// name sets the length of the line.
fn rate_of(name_len: usize) -> pc_import::Imported {
    let k = "k".repeat(name_len);
    let text = format!(
        "<sbml xmlns=\"http://www.sbml.org/sbml/level3/version1/core\" level=\"3\" version=\"1\">\
         <model id=\"m\"><listOfParameters><parameter id=\"{k}\" value=\"1\"/>\
         <parameter id=\"S\" value=\"0\" constant=\"false\"/></listOfParameters>\
         <listOfRules><rateRule variable=\"S\"><math xmlns=\"http://www.w3.org/1998/Math/MathML\">\
         <ci>{k}</ci></math></rateRule></listOfRules></model></sbml>"
    );
    from_sbml(text.as_bytes()).unwrap_or_else(|e| panic!("{e:?}"))
}

fn state_line(ode: &str) -> usize {
    ode.lines()
        .find(|l| l.starts_with("S'="))
        .unwrap_or_else(|| panic!("{ode}"))
        .len()
}

fn long_line_warnings(w: &[String]) -> Vec<&String> {
    w.iter().filter(|w| w.contains("1021")).collect()
}

#[test]
fn a_line_past_1021_characters_is_reported_once() {
    let extra = state_line(&rate_of(100).ode) - 100;

    let fits = rate_of(1021 - extra);
    assert_eq!(state_line(&fits.ode), 1021);
    // The `par` line holds the same name, a few characters longer than the state line needs.
    let long_par: Vec<usize> = fits
        .ode
        .lines()
        .map(str::len)
        .filter(|&l| l > 1021)
        .collect();
    let w = long_line_warnings(&fits.warnings);
    assert_eq!(w.len(), usize::from(!long_par.is_empty()), "{w:?}");

    let long = rate_of(1022 - extra);
    assert_eq!(state_line(&long.ode), 1022);
    let w = long_line_warnings(&long.warnings);
    assert_eq!(w.len(), 1, "{:?}", long.warnings);
    assert!(w[0].contains("XPPAUT"), "{}", w[0]);
}

#[test]
fn short_lines_get_no_warning() {
    let imp = rate_of(1000 - 30);
    assert!(
        long_line_warnings(&imp.warnings).is_empty(),
        "{:?}",
        imp.warnings
    );
}

/// The title is a comment, and XPPAUT 8.5.2 breaks on a long comment line too, so the title that
/// the importer writes from the model's name is cut.
#[test]
fn a_long_title_is_cut_to_a_line_that_xppaut_reads() {
    for name in ["n".repeat(3000), "rate of α ".repeat(150)] {
        let text = format!(
            "<sbml xmlns=\"http://www.sbml.org/sbml/level3/version1/core\" level=\"3\" version=\"1\">\
             <model name=\"{name}\"><listOfParameters>\
             <parameter id=\"S\" value=\"0\" constant=\"false\"/></listOfParameters>\
             <listOfRules><rateRule variable=\"S\"><math xmlns=\"http://www.w3.org/1998/Math/MathML\">\
             <cn>1</cn></math></rateRule></listOfRules></model></sbml>"
        );
        let imp = from_sbml(text.as_bytes()).unwrap_or_else(|e| panic!("{e:?}"));
        let title = imp.ode.lines().next().unwrap();
        assert!(title.starts_with("# "), "{title}");
        assert!(title.len() <= 1021, "{} characters", title.len());
        assert!(title.len() > 1000, "{} characters", title.len());
        assert_eq!(title, title.trim_end());
        assert!(
            long_line_warnings(&imp.warnings).is_empty(),
            "{:?}",
            imp.warnings
        );
    }
}
