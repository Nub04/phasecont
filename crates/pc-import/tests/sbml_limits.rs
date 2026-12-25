//! SBML files whose tags would keep the XML parser busy for seconds to minutes are refused
//! before it runs.

use pc_import::{ImportError, Imported, Kind, from_sbml};

const NS: &str = "http://www.sbml.org/sbml/level3/version1/core";

fn model(annotation: &str) -> String {
    format!(
        "<?xml version=\"1.0\"?>\n<sbml xmlns=\"{NS}\" level=\"3\" version=\"1\"><model id=\"m\">\n\
         <annotation>{annotation}</annotation>\n\
         <listOfParameters><parameter id=\"q\" value=\"1\" constant=\"false\"/></listOfParameters>\n\
         <listOfRules><rateRule variable=\"q\">\
         <math xmlns=\"http://www.w3.org/1998/Math/MathML\"><cn>1</cn></math>\
         </rateRule></listOfRules></model></sbml>"
    )
}

fn import(annotation: &str) -> Result<Imported, ImportError> {
    from_sbml(model(annotation).as_bytes())
}

fn refused(annotation: &str) -> ImportError {
    match import(annotation) {
        Ok(_) => panic!("expected a refusal"),
        Err(e) => e,
    }
}

/// `n` elements, each inside the one before, each with its own namespace declaration.
fn nested(n: usize) -> String {
    let mut s = String::new();
    for i in 0..n {
        s += &format!("<a xmlns:p{i}=\"u{i}\">");
    }
    s + &"</a>".repeat(n)
}

/// One element with `n` attributes.
fn wide(n: usize) -> String {
    let mut s = String::from("<a");
    for i in 0..n {
        s += &format!(" a{i}=\"1\"");
    }
    s + "/>"
}

#[test]
fn a_thousand_open_namespace_declarations_load() {
    // The `sbml` element holds one of them.
    let plain = import("").expect("plain");
    assert_eq!(import(&nested(999)).expect("999 more").ode, plain.ode);
}

#[test]
fn more_than_a_thousand_open_namespace_declarations_are_refused() {
    let e = refused(&nested(1000));
    assert_eq!(e.kind, Kind::TooLarge, "{e}");
    assert!(e.message.contains("1001"), "{e}");
    assert!(e.message.contains("1000"), "{e}");
    assert_eq!(e.line, Some(3), "{e}");
}

#[test]
fn declarations_count_only_while_their_element_is_open() {
    let siblings = "<a xmlns:p=\"u\"></a><b xmlns:p=\"u\" xmlns=\"v\"/>".repeat(1500);
    import(&siblings).expect("siblings");
    // A self-closing element holds its own declarations too.
    let e = refused(&format!(
        "{}<b xmlns:z=\"u\"/>{}",
        "<a xmlns:p=\"u\">".repeat(999),
        "</a>".repeat(999)
    ));
    assert_eq!(e.kind, Kind::TooLarge, "{e}");
}

#[test]
fn ten_thousand_attributes_load_and_one_more_is_refused() {
    let plain = import("").expect("plain");
    assert_eq!(import(&wide(10_000)).expect("10000").ode, plain.ode);
    let e = refused(&wide(10_001));
    assert_eq!(e.kind, Kind::TooLarge, "{e}");
    assert!(e.message.contains("10001 attributes"), "{e}");
    assert_eq!(e.line, Some(3), "{e}");
    // Declarations are attributes too.
    let mut s = wide(9_999);
    s.truncate(s.len() - 2);
    s += " xmlns:x=\"u\" xmlns:y=\"v\"/>";
    assert!(refused(&s).message.contains("10001 attributes"));
}

#[test]
fn text_that_is_not_a_tag_does_not_count() {
    let deep = nested(1001);
    let many = wide(10_001);
    for hidden in [
        format!("<!-- > {deep} {many} -->"),
        format!("<![CDATA[ ]> {deep} {many} ]]>"),
        format!("<?note > {deep} {many} ?>"),
        // `>` and tag-like text inside quoted values, with either quote.
        format!("<b v='/> {}' w=\"'>\"></b>", "xmlns:q=\"u\" ".repeat(1001)),
        "<b v = \"&lt;a xmlns:r='u'>\" />".to_string(),
        "text with <![CDATA[ a <b ]]> and > alone".to_string(),
    ] {
        import(&hidden).unwrap_or_else(|e| panic!("{e}: {}", &hidden[..hidden.len().min(80)]));
    }
}

#[test]
fn a_file_that_is_no_xml_still_gets_the_parsers_message() {
    for broken in [
        "<a x=>",
        "<a x=\"1>",
        "<a x y>",
        "<a /x>",
        "<!-- ",
        "<![CDATA[ ",
        "<?x ",
        "<",
    ] {
        let e = from_sbml(broken.as_bytes()).expect_err(broken);
        assert_eq!(e.kind, Kind::Xml, "{broken}: {e}");
        let e = refused(broken);
        assert_eq!(e.kind, Kind::Xml, "{broken}: {e}");
    }
    let e = from_sbml(b"<!DOCTYPE x><sbml/>").expect_err("doctype");
    assert!(e.message.contains("DOCTYPE"), "{e}");
}
