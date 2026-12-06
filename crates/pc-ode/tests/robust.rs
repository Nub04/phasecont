//! Item 8 of the model-file safety list (advisor ruling of 2026-12-03, not owner approval):
//! proptests over arbitrary text in place of a fuzzer. Any text loads without a panic, every
//! diagnostic and every fix points inside the file it names, and the list stays within its
//! cap.

use pc_ode::{Diagnostic, MAX_DIAGNOSTICS, MapLoader, SourceMap, Span, load_expanded};
use proptest::prelude::*;

/// Pieces of `.ode` text, odd ones included, so random strings reach the passes after the
/// lexer more often than random characters alone would.
const PIECES: &[&str] = &[
    "x",
    "y",
    "p",
    "t",
    "u",
    "f",
    "g",
    "arg1",
    "x'",
    "x(t+1)",
    "dx/dt",
    "=",
    "par ",
    "number ",
    "aux ",
    "init ",
    "table ",
    "markov ",
    "wiener ",
    "global ",
    "set ",
    "options ",
    "@ ",
    "done",
    "#include inc.ode",
    "#include cyc.ode",
    "#include none.ode",
    "#include \"inc.ode\"",
    "#",
    "\\",
    "\n",
    "\n",
    "\n",
    "\r\n",
    "\r",
    " ",
    "\t",
    "(",
    ")",
    "[",
    "]",
    "{",
    "}",
    "..",
    "1",
    "0.5",
    "1e309",
    "-",
    "+",
    "*",
    "/",
    "^",
    "**",
    ",",
    ";",
    ":",
    "'",
    "\"",
    "<",
    ">=",
    "==",
    "!=",
    "&",
    "|",
    "!",
    "if",
    "then",
    "else",
    "sin(",
    "besselj(",
    "delay(",
    "heav(",
    "sum(",
    "shift(",
    "%",
    "j",
    "[1..3]",
    "[j]",
    "[j-1]",
    "x[1..3]'=",
    "\u{e9}",
    "\u{202e}",
    "\u{0}",
    "\u{feff}",
    "\u{3c0}",
];

fn piece() -> impl Strategy<Value = String> {
    prop_oneof![
        12 => prop::sample::select(PIECES).prop_map(str::to_string),
        1 => any::<char>().prop_map(|c| c.to_string()),
    ]
}

fn inside(map: &SourceMap, span: Span) -> Result<(), String> {
    if span.file.0 as usize >= map.file_count() {
        return Err(format!("file {} of {}", span.file.0, map.file_count()));
    }
    let text = map.text(span.file);
    if span.start() > span.end() || span.end() > text.len() {
        return Err(format!(
            "{}..{} in {} bytes",
            span.start(),
            span.end(),
            text.len()
        ));
    }
    if !text.is_char_boundary(span.start()) || !text.is_char_boundary(span.end()) {
        return Err(format!(
            "{}..{} splits a character",
            span.start(),
            span.end()
        ));
    }
    Ok(())
}

fn check(map: &SourceMap, d: &Diagnostic) -> Result<(), String> {
    inside(map, d.span).map_err(|e| format!("span: {e}"))?;
    for fix in d.fix_it.iter().chain(d.fixes.iter().map(|q| &q.edit)) {
        inside(map, fix.span).map_err(|e| format!("fix: {e}"))?;
        if fix.span.file != d.span.file {
            return Err("a fix in another file".to_string());
        }
    }
    Ok(())
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(1024))]
    #[test]
    fn any_text_loads_and_its_diagnostics_point_inside_their_file(
        top in prop::collection::vec(piece(), 0..160),
        inc in prop::collection::vec(piece(), 0..40),
    ) {
        let top = top.concat();
        let mut loader = MapLoader::new();
        loader.insert("inc.ode", inc.concat());
        loader.insert("cyc.ode", "#include cyc.ode\npar c=1\n");
        let mut map = SourceMap::new();
        let id = map.add("main.ode", top.clone());
        let loaded = load_expanded(id, &mut map, &mut loader);
        prop_assert!(loaded.diagnostics.len() <= MAX_DIAGNOSTICS + 1);
        for d in &loaded.diagnostics {
            let r = check(&map, d);
            prop_assert!(r.is_ok(), "{:?} for {:?}: {:?}", r, top, d);
        }
    }
}

/// Heads of statements, so that more texts parse and reach the include, array and check
/// passes.
const HEADS: &[&str] = &[
    "x'=",
    "y'=",
    "par p=",
    "par p=1, q=",
    "aux a=",
    "init x=",
    "f(u)=",
    "g(u,v)=",
    "w=",
    "x[1..3]'=",
    "z[j]=",
    "number n=",
    "x(t+1)=",
    "@ total=",
    "table tb % 3 0 1 ",
    "global 1 x-1 {x=0}",
    "#include inc.ode",
    "wiener ",
    "set s {p=2}",
    "#",
];

/// Pieces of formulas.
const BODY: &[&str] = &[
    "x", "y", "p", "q", "u", "v", "t", "j", "a", "n", "tb(", "f(", "g(", "1", "0.5", "1e309", "+",
    "-", "*", "/", "^", "(", ")", ",", "sin(", "besselj(", "delay(", "heav(", "[j]", "[j-1]",
    "if(", ")then(", ")else(", "<", "&", " ",
];

fn line() -> impl Strategy<Value = String> {
    (
        prop::sample::select(HEADS),
        prop::collection::vec(prop::sample::select(BODY), 0..12),
    )
        .prop_map(|(head, body)| format!("{head}{}", body.concat()))
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(1024))]
    #[test]
    fn any_statement_lines_load_and_their_diagnostics_point_inside_their_file(
        lines in prop::collection::vec(line(), 0..30),
        inc in prop::collection::vec(line(), 0..6),
        done in any::<bool>(),
    ) {
        let mut top = lines.join("\n");
        if done {
            top.push_str("\ndone\n");
        }
        let mut loader = MapLoader::new();
        loader.insert("inc.ode", inc.join("\n"));
        let mut map = SourceMap::new();
        let id = map.add("main.ode", top.clone());
        let loaded = load_expanded(id, &mut map, &mut loader);
        prop_assert!(loaded.diagnostics.len() <= MAX_DIAGNOSTICS + 1);
        for d in &loaded.diagnostics {
            let r = check(&map, d);
            prop_assert!(r.is_ok(), "{:?} for {:?}: {:?}", r, top, d);
        }
    }
}
