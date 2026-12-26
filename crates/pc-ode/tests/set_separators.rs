//! The separators of a `set` block that XPPAUT 8.5.2 reads: blanks, commas
//! and semicolons, one or many, before the first entry and before `}`
//! (probes `set-*` in `references/xpp-probes/`).

use pc_ode::{FileId, Severity, StmtKind, parse, write};

/// The entries of the only `set` of `line`, as (name, value, ignored), of a
/// model that loads without any diagnostic.
fn entries(line: &str) -> Vec<(String, String, bool)> {
    let text = format!("par a=1,b=2\nx'=-a*x+b\n{line}\ndone\n");
    let (model, diagnostics) = parse(&text, FileId(0));
    assert!(
        diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{line:?}: {diagnostics:?}"
    );
    model
        .statements
        .iter()
        .find_map(|s| match &s.kind {
            StmtKind::Set { entries, .. } => Some(
                entries
                    .iter()
                    .map(|e| (e.name.text.to_string(), e.value.clone(), e.spaced))
                    .collect(),
            ),
            _ => None,
        })
        .expect("a set")
}

fn read(list: &[(&str, &str)]) -> Vec<(String, String, bool)> {
    list.iter()
        .map(|(n, v)| (n.to_string(), v.to_string(), false))
        .collect()
}

const BOTH: &[(&str, &str)] = &[("a", "5"), ("b", "7")];

#[test]
fn every_separator_xppaut_reads_is_read() {
    for line in [
        "set s {a=5 ; b=7}",
        "set s {a=5 ;b=7}",
        "set s {a=5, ;b=7}",
        "set s {a=5,;b=7}",
        "set s {a=5,, b=7}",
        "set s {a=5, , b=7}",
        "set s {a=5 ;; b=7}",
        "set s {, a=5, b=7}",
        "set s {,,a=5,b=7}",
        "set s {, ;a=5,b=7}",
        "set s {a=5 ; b=7 ;}",
        "set s {a=5, b=7 , }",
        "set s {a=5\t;\tb=7}",
        "set s {\t,\ta=5\t,\t,\tb=7\t}",
        "set s {  ;  a=5  ;  b=7  ;  }",
    ] {
        assert_eq!(entries(line), read(BOTH), "{line:?}");
    }
    // A semicolon that another entry follows ends the value too.
    for line in ["set s {;a=5;b=7}", "set s {a=5;b=7}", "set s {a=5;;b=7}"] {
        let got: Vec<_> = entries(line)
            .into_iter()
            .map(|(n, v, s)| (n, v.trim_end_matches(';').to_string(), s))
            .collect();
        assert_eq!(got, read(BOTH), "{line:?}");
    }
    for line in [
        "set s {, a=5}",
        "set s {;a=5}",
        "set s { ; a=5}",
        "set s {a=5 ;}",
        "set s {a=5 ,}",
        "set s {a=5 ; ,}",
    ] {
        assert_eq!(entries(line), read(&[("a", "5")]), "{line:?}");
    }
    for line in ["set s {,}", "set s {;}", "set s { , ; }"] {
        assert_eq!(entries(line), [], "{line:?}");
    }
}

/// XPPAUT ignores an entry with a blank next to `=` and one that only a tab
/// separates from the entry before. The mark says so, and the writer keeps it.
#[test]
fn an_ignored_entry_is_marked_and_stays_ignored_when_written() {
    for (line, ignored) in [
        ("set s {a =5 ; b=7}", [true, false]),
        ("set s {a= 5 ; b=7}", [true, false]),
        ("set s {a=5 ; b =7}", [false, true]),
        ("set s {a=5;b= 7}", [false, true]),
        ("set s {a=5\tb=7}", [false, true]),
        ("set s {a=5 ; b=7}", [false, false]),
    ] {
        let got = entries(line);
        let marks: Vec<bool> = got.iter().map(|e| e.2).collect();
        assert_eq!(marks, ignored, "{line:?}: {got:?}");
    }
}

#[test]
fn what_is_written_reads_as_the_same_entries() {
    for line in [
        "set s {a=5 ; b=7}",
        "set s {, a=5}",
        "set s {;a=5;b=7}",
        "set s {a=5, ;b=7}",
        "set s {a =5 ; b=7}",
        "set s {a=5 ; b= 7}",
        "set s {a=5\tb=7}",
        "set s {a=5;;junk}",
        "set s {a=;b=7}",
        "set s {,}",
    ] {
        let text = format!("par a=1,b=2\nx'=-a*x+b\n{line}\ndone\n");
        let (model, _) = parse(&text, FileId(0));
        let written = write(&model);
        let (again, diagnostics) = parse(&written, FileId(0));
        assert!(
            diagnostics.is_empty(),
            "{line:?}: {written:?}: {diagnostics:?}"
        );
        assert_eq!(
            again.strip_spans(),
            model.strip_spans(),
            "{line:?}: {written:?}"
        );
    }
}

#[test]
fn what_xppaut_does_not_read_stays_an_error() {
    for line in ["set s a=1", "set s {a=1", "set s {a=5 ; b", "set s {5}"] {
        let text = format!("par a=1,b=2\nx'=-a*x+b\n{line}\ndone\n");
        let (_, diagnostics) = parse(&text, FileId(0));
        assert!(
            diagnostics.iter().any(|d| d.severity == Severity::Error),
            "{line:?}"
        );
    }
}

/// XPPAUT 8.5.2 reads nothing after the `}` of a set. Separators there hide
/// nothing and are passed over; other text is still reported, since its values
/// would not be read (probe `set-trailing-separator`).
#[test]
fn separators_after_the_closing_brace_are_passed_over() {
    for line in [
        "set s {a=5};",
        "set s {a=5},",
        "set s {a=5} ;",
        "set s {a=5} ;;",
        "set s {a=5} , ;",
        "set s {a=5}\t;\t",
        "set s {a=5};;  # c",
    ] {
        assert_eq!(entries(line), read(&[("a", "5")]), "{line:?}");
    }
    for line in ["set s {a=5};b=7", "set s {a=5}, b=7", "set s {a=5} ; }"] {
        let text = format!("par a=1,b=2\nx'=-a*x+b\n{line}\ndone\n");
        let (_, diagnostics) = parse(&text, FileId(0));
        assert!(
            diagnostics.iter().any(|d| d.severity == Severity::Error),
            "{line:?}"
        );
    }
}
