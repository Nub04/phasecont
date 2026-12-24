//! Names that XPPAUT 8.5.2 keeps for itself and PhaseCont reads: written as they are, with a
//! warning.

use pc_import::from_sbml;

fn with_parameter(name: &str) -> pc_import::Imported {
    let text = format!(
        "<sbml xmlns=\"http://www.sbml.org/sbml/level3/version1/core\" level=\"3\" version=\"1\">\
         <model id=\"m\"><listOfParameters><parameter id=\"{name}\" value=\"1\"/>\
         <parameter id=\"S\" value=\"0\" constant=\"false\"/></listOfParameters>\
         <listOfRules><rateRule variable=\"S\"><math xmlns=\"http://www.w3.org/1998/Math/MathML\">\
         <ci>{name}</ci></math></rateRule></listOfRules></model></sbml>"
    );
    from_sbml(text.as_bytes()).unwrap_or_else(|e| panic!("{e:?}"))
}

#[test]
fn a_name_xppaut_reserves_is_kept_and_reported() {
    for name in [
        "sum", "SUM", "of", "besseli", "ishift", "end", "arg10", "Arg15", "arg19", "arg20",
    ] {
        let imp = with_parameter(name);
        assert!(imp.ode.contains(&format!("par {name}=1")), "{}", imp.ode);
        assert!(
            imp.warnings
                .iter()
                .any(|w| w.contains(&format!("`{name}`")) && w.contains("XPPAUT")),
            "{name}: {:?}",
            imp.warnings
        );
    }
}

#[test]
fn a_near_name_gets_no_warning() {
    for name in [
        "sum1", "off", "arg0", "arg21", "arg100", "arg010", "hom_bc", "argx",
    ] {
        let imp = with_parameter(name);
        assert!(imp.warnings.is_empty(), "{name}: {:?}", imp.warnings);
    }
}
