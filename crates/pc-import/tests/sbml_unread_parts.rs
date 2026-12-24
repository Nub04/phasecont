//! SBML files with a required package or with parts the importer does not read.

use pc_import::{Kind, from_sbml};

const CORE: &str = "http://www.sbml.org/sbml/level3/version1/core";

fn doc(attrs: &str, reaction: &str, extra: &str) -> String {
    format!(
        "<sbml xmlns=\"{CORE}\" {attrs} level=\"3\" version=\"1\"><model id=\"m\">\
         <listOfCompartments><compartment id=\"C\" size=\"1\" constant=\"true\"/></listOfCompartments>\
         <listOfSpecies><species id=\"A\" compartment=\"C\" initialConcentration=\"1\"/>\
         <species id=\"B\" compartment=\"C\" initialConcentration=\"0\"/></listOfSpecies>\
         <listOfReactions><reaction id=\"R\" reversible=\"false\">{reaction}</reaction></listOfReactions>\
         {extra}</model></sbml>"
    )
}

const FROM_A: &str =
    "<listOfReactants><speciesReference species=\"A\" stoichiometry=\"1\"/></listOfReactants>";
const TO_B: &str =
    "<listOfProducts><speciesReference species=\"B\" stoichiometry=\"1\"/></listOfProducts>";
const LAW: &str =
    "<kineticLaw><math xmlns=\"http://www.w3.org/1998/Math/MathML\"><ci>A</ci></math></kineticLaw>";

fn whole() -> String {
    format!("{FROM_A}{TO_B}{LAW}")
}

#[test]
fn a_package_required_with_1_is_refused_like_true() {
    for value in ["1", "true", " 1 "] {
        let attrs = format!(
            "xmlns:comp=\"http://www.sbml.org/sbml/level3/version1/comp/version1\" comp:required=\"{value}\""
        );
        let e = from_sbml(doc(&attrs, &whole(), "").as_bytes()).unwrap_err();
        assert_eq!(e.kind, Kind::Unsupported, "{value}: {e:?}");
        assert!(e.message.contains("package"), "{}", e.message);
    }
    for value in ["0", "false"] {
        let attrs = format!(
            "xmlns:comp=\"http://www.sbml.org/sbml/level3/version1/comp/version1\" comp:required=\"{value}\""
        );
        from_sbml(doc(&attrs, &whole(), "").as_bytes()).unwrap();
    }
}

fn warnings(reaction: &str, extra: &str) -> Vec<String> {
    from_sbml(doc("", reaction, extra).as_bytes())
        .unwrap_or_else(|e| panic!("{e:?}"))
        .warnings
}

#[test]
fn an_element_the_importer_does_not_know_is_named() {
    let has = |w: &[String], name: &str| {
        assert!(
            w.iter()
                .any(|w| w.contains(&format!("`{name}`")) && w.contains("ignored")),
            "{name}: {w:?}"
        );
    };
    // A misspelt species reference: B is not produced.
    let r = format!(
        "{FROM_A}<listOfProducts><speciesreference species=\"B\" stoichiometry=\"1\"/>\
         <speciesreference species=\"B\" stoichiometry=\"1\"/></listOfProducts>{LAW}"
    );
    let w = warnings(&r, "");
    has(&w, "speciesreference");
    assert_eq!(
        w.iter()
            .filter(|w| w.contains("`speciesreference`"))
            .count(),
        1,
        "one line for one kind: {w:?}"
    );
    // A misspelt list in a reaction and in the model.
    let r = format!("{FROM_A}{TO_B}{LAW}<listofProducts/>");
    has(&warnings(&r, ""), "listofProducts");
    has(&warnings(&whole(), "<listofRules/>"), "listofRules");
    // A second kinetic law.
    let w = warnings(&format!("{}{LAW}", whole()), "");
    assert!(
        w.iter()
            .any(|w| w.contains("`R`") && w.contains("second `kineticLaw`")),
        "{w:?}"
    );
}

#[test]
fn what_sbml_allows_stays_quiet() {
    let extra = "<notes/><annotation/><listOfUnitDefinitions><unitDefinition id=\"u\"/></listOfUnitDefinitions>\
        <listOfCompartmentTypes/><listOfSpeciesTypes/><listOfConstraints/><listOfEvents/>\
        <listOfInitialAssignments/><listOfFunctionDefinitions/>\
        <layout:listOfLayouts xmlns:layout=\"http://www.sbml.org/sbml/level3/version1/layout/version1\"/>";
    let reaction = format!(
        "<notes/><annotation/>{FROM_A}{TO_B}<listOfModifiers><modifierSpeciesReference species=\"B\"/></listOfModifiers>{LAW}\
         <fbc:geneProductAssociation xmlns:fbc=\"http://www.sbml.org/sbml/level3/version1/fbc/version2\"/>"
    );
    let w = warnings(&reaction, extra);
    assert!(w.is_empty(), "{w:?}");
}
