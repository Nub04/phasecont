//! Limits on the work and the output of one pipeline run: the statement and
//! size caps of the include pass and the diagnostic caps of every pass.

use pc_ode::lexer::TOO_MANY_LINES;
use pc_ode::{
    Diagnostic, MAX_DIAGNOSTICS, MAX_INCLUDED_BYTES, MAX_INCLUDED_STATEMENTS, MAX_LINES, MapLoader,
    Severity, SourceMap, TOO_MANY_DIAGNOSTICS, check, expand, load, parse, resolve_includes,
};
use proptest::prelude::*;

fn load_text(top: &str, files: &[(String, String)]) -> pc_ode::Loaded {
    let mut map = SourceMap::new();
    let id = map.add("main.ode", top);
    let mut loader = MapLoader::new();
    for (name, text) in files {
        loader.insert(name.as_str(), text.as_str());
    }
    load(id, &mut map, &mut loader)
}

/// `n` ODE lines, each using a different undefined name.
fn undefined_lines(n: usize) -> String {
    (0..n).map(|i| format!("y{i}'=u{i}\n")).collect()
}

fn count(diags: &[Diagnostic], code: pc_ode::Code) -> usize {
    diags.iter().filter(|d| d.code == code).count()
}

/// The number in "N more diagnostics not shown".
fn dropped_in(d: &Diagnostic) -> usize {
    assert_eq!(d.code, TOO_MANY_DIAGNOSTICS);
    d.message
        .split_whitespace()
        .next()
        .and_then(|n| n.parse().ok())
        .unwrap_or_else(|| panic!("no count in {:?}", d.message))
}

#[test]
fn small_file_included_many_times_stops_at_the_statement_cap() {
    // 50 comment lines per copy: 2000 copies are exactly the cap.
    let leaf = "# c\n".repeat(50);
    let files = [("leaf.ode".to_string(), leaf)];
    let at_cap = "#include leaf.ode\n".repeat(MAX_INCLUDED_STATEMENTS / 50);
    let loaded = load_text(&at_cap, &files);
    assert_eq!(loaded.expanded.statements.len(), MAX_INCLUDED_STATEMENTS);
    assert!(loaded.diagnostics.is_empty(), "{:#?}", loaded.diagnostics);

    let over = "#include leaf.ode\n".repeat(MAX_INCLUDED_STATEMENTS / 50 + 5);
    let loaded = load_text(&over, &files);
    let too_much: Vec<_> = loaded
        .diagnostics
        .iter()
        .filter(|d| d.code == pc_ode::include::INCLUDE_TOO_MUCH)
        .collect();
    assert_eq!(too_much.len(), 1, "{:#?}", loaded.diagnostics);
    assert_eq!(loaded.diagnostics.len(), 1, "{:#?}", loaded.diagnostics);
    assert_eq!(loaded.expanded.statements.len(), MAX_INCLUDED_STATEMENTS);
    // It points at the first include past the cap.
    let line = "#include leaf.ode\n".len() * (MAX_INCLUDED_STATEMENTS / 50);
    assert_eq!(too_much[0].span.start, line);
    assert!(too_much[0].message.contains("100000"));
}

#[test]
fn text_cap_stops_a_few_long_statements() {
    // One 200000-byte comment per copy.
    let leaf = format!("# {}\n", "x".repeat(199_998));
    let files = [("leaf.ode".to_string(), leaf)];
    let fits = MAX_INCLUDED_BYTES / 200_000;
    let loaded = load_text(&"#include leaf.ode\n".repeat(fits), &files);
    assert!(loaded.diagnostics.is_empty(), "{:#?}", loaded.diagnostics);
    assert_eq!(loaded.expanded.statements.len(), fits);

    let loaded = load_text(&"#include leaf.ode\n".repeat(fits + 3), &files);
    assert_eq!(loaded.diagnostics.len(), 1, "{:#?}", loaded.diagnostics);
    assert_eq!(
        loaded.diagnostics[0].code,
        pc_ode::include::INCLUDE_TOO_MUCH
    );
    assert!(loaded.diagnostics[0].message.contains("bytes"));
    assert_eq!(loaded.expanded.statements.len(), fits);
}

#[test]
fn load_keeps_at_most_the_limit_and_says_how_many_more() {
    // One undefined name per line, all different: nothing collapses.
    let n = MAX_DIAGNOSTICS + 5_000;
    let text = undefined_lines(n);
    let loaded = load_text(&text, &[]);
    let d = &loaded.diagnostics;
    assert_eq!(d.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(dropped_in(&d[MAX_DIAGNOSTICS]), 5_000);
    assert_eq!(count(d, pc_ode::check::UNDEFINED_NAME), MAX_DIAGNOSTICS);
}

#[test]
fn check_alone_keeps_at_most_the_limit() {
    let text = undefined_lines(MAX_DIAGNOSTICS + 7);
    let (model, _) = parse(&text, pc_ode::FileId(0));
    let (_, d) = check(&model);
    assert_eq!(d.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(dropped_in(d.last().unwrap()), 7);
    // Under the limit there is no summary.
    let (model, _) = parse("x'=0+a+b", pc_ode::FileId(0));
    let (_, d) = check(&model);
    assert_eq!(d.len(), 2);
}

#[test]
fn expand_alone_keeps_at_most_the_limit() {
    let n = MAX_DIAGNOSTICS + 11;
    let text = "x[j]=1\n".repeat(n);
    let (model, parse_diags) = parse(&text, pc_ode::FileId(0));
    assert!(parse_diags.is_empty());
    let (_, d) = expand(&model);
    assert_eq!(d.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(dropped_in(d.last().unwrap()), 11);
}

#[test]
fn include_pass_alone_keeps_at_most_the_limit() {
    // 4000 files with 3 parse errors each, read once each.
    let one = "par a=(\npar b=(\npar c=(\n";
    let per_file = parse(one, pc_ode::FileId(0)).1.len();
    assert!(per_file >= 1);
    let files = 4000;
    let mut map = SourceMap::new();
    let mut loader = MapLoader::new();
    let mut top = String::new();
    for i in 0..files {
        loader.insert(format!("f{i}.ode"), one);
        top.push_str(&format!("#include f{i}.ode\n"));
    }
    let id = map.add("main.ode", top.as_str());
    let (model, _) = parse(&top, id);
    let (_, d) = resolve_includes(&model, id, &mut map, &mut loader);
    let total = files * per_file;
    assert!(total > MAX_DIAGNOSTICS, "make the test bigger");
    assert_eq!(d.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(dropped_in(d.last().unwrap()), total - MAX_DIAGNOSTICS);
}

#[test]
fn copies_of_one_line_do_not_fill_the_list() {
    // 20000 copies of a call with 14 undefined names: the copies give the
    // same diagnostics, which collapse as they arrive.
    let text = "x[1..20000]'=f(a,b,c,d,e,g,h,i,j,k,l,m,n,o)\n";
    let loaded = load_text(text, &[]);
    let d = &loaded.diagnostics;
    assert!(d.len() < 40, "{} diagnostics", d.len());
    assert_eq!(count(d, TOO_MANY_DIAGNOSTICS), 0);
    // Each of the 14 names is reported once, at its copy of j = 1.
    assert_eq!(count(d, pc_ode::check::UNDEFINED_NAME), 15);
}

#[test]
fn a_full_list_still_collapses_nothing_wrongly() {
    // Fill the list, then add copies: they are counted, not stored, and the
    // result still ends with exactly one summary.
    let mut text = undefined_lines(MAX_DIAGNOSTICS);
    text.push_str("\nx[1..1000]'=f(b,c,d)\n");
    let loaded = load_text(&text, &[]);
    let d = &loaded.diagnostics;
    assert_eq!(d.len(), MAX_DIAGNOSTICS + 1);
    assert_eq!(count(d, TOO_MANY_DIAGNOSTICS), 1);
    assert!(dropped_in(d.last().unwrap()) >= 4);
}

#[test]
fn a_lone_cr_ends_a_line_in_diagnostic_positions() {
    // Lines separated by a lone CR, a CRLF and an LF. The error is on
    // line 2 (the `(` at column 4) and the comment on line 3 does not run into it.
    let text = "x'=-x\rfoo(\r\n# c\ndone";
    let mut map = SourceMap::new();
    let id = map.add("main.ode", text);
    let loaded = load(id, &mut map, &mut MapLoader::new());
    let d = loaded
        .diagnostics
        .iter()
        .find(|d| d.span.start == 9)
        .unwrap_or_else(|| panic!("{:#?}", loaded.diagnostics));
    assert_eq!(map.line_col(d.span), (2, 4));
    assert_eq!(map.line_text(id, 3), Some("# c"));
    assert_eq!(map.line_text(id, 4), Some("done"));
    // The comment is a comment of its own: nothing is reported there.
    assert!(loaded.diagnostics.iter().all(|d| d.span.start < 11));
}

#[test]
fn a_file_at_the_line_cap_loads() {
    let text = "# c\n".repeat(MAX_LINES - 1) + "x'=-x\n";
    let loaded = load_text(&text, &[]);
    assert!(loaded.diagnostics.is_empty(), "{:#?}", loaded.diagnostics);
    assert_eq!(loaded.template.statements.len(), MAX_LINES);
}

#[test]
fn a_file_past_the_line_cap_is_refused_and_read_no_further() {
    let text = "# c\n".repeat(MAX_LINES) + "x'=-x\n" + &"# d\n".repeat(1000);
    let loaded = load_text(&text, &[]);
    let errors: Vec<_> = loaded
        .diagnostics
        .iter()
        .filter(|d| d.severity == Severity::Error)
        .collect();
    assert_eq!(errors.len(), 1, "{:#?}", loaded.diagnostics);
    assert_eq!(errors[0].code, TOO_MANY_LINES);
    // It sits on the first token past the cap, the ODE line.
    assert_eq!(errors[0].span.start, "# c\n".len() * MAX_LINES);
    assert_eq!(loaded.template.statements.len(), MAX_LINES);
}

#[test]
fn blank_and_joined_lines_do_not_count_toward_the_line_cap() {
    // Blank lines hold no token; a backslash joins a line to the one before.
    // Counted line by line, the joined `par` lines alone pass the cap.
    let text = "\n \t\r\n".repeat(MAX_LINES)
        + "x'=-x+\\\n0\n"
        + &"par a=1,\\\nb=2\n".repeat(MAX_LINES / 2);
    let loaded = load_text(&text, &[]);
    assert_eq!(
        count(&loaded.diagnostics, TOO_MANY_LINES),
        0,
        "{:#?}",
        &loaded.diagnostics[..loaded.diagnostics.len().min(3)]
    );
}

#[test]
fn the_largest_text_of_comment_lines_stops_at_the_line_cap() {
    // 16 MiB of bare `#` lines: 8 million statements without the cap.
    let text = "#\n".repeat(8 * 1024 * 1024);
    let loaded = load_text(&text, &[]);
    assert_eq!(count(&loaded.diagnostics, TOO_MANY_LINES), 1);
    assert_eq!(loaded.template.statements.len(), MAX_LINES);
    assert!(loaded.expanded.statements.len() <= MAX_LINES);
}

#[test]
fn lines_after_done_do_not_refuse_the_model() {
    // The lexer reads the whole file before the parser finds `done` and stops
    // at the cap there too, but the parser drops what lies after `done`, the
    // cap's error included, so a model followed by many notes still loads.
    let text = "x'=-x\ndone\n".to_string() + &"# note\n".repeat(MAX_LINES);
    let loaded = load_text(&text, &[]);
    assert!(loaded.diagnostics.is_empty(), "{:#?}", loaded.diagnostics);
    assert_eq!(loaded.expanded.statements.len(), 2);
}

#[test]
fn runs_of_blank_lines_parse_like_one_line_break() {
    let text = "\n".repeat(1000) + "\r\n\r".repeat(1000).as_str() + "x'=-x\n";
    let mut map = SourceMap::new();
    let id = map.add("main.ode", text.as_str());
    let (model, diags) = parse(map.text(id), id);
    assert!(diags.is_empty(), "{diags:#?}");
    assert_eq!(model.statements.len(), 1);
}

/// Lines that hold a token, for the line cap proptest. `{nl}` is the line
/// break of the case: the last one is two physical lines joined by a
/// backslash, which count as one.
const COUNTED: &[&str] = &[
    "x'=-x",
    "par a=1",
    "# c",
    "aux b=x+1",
    "@ total=10",
    "init x=1",
    "aux c=x+\\{nl}1",
];

/// Lines that hold no token and do not count.
const BLANK: &[&str] = &["", "  ", "\t "];

proptest! {
    #![proptest_config(ProptestConfig { cases: 16, ..ProptestConfig::default() })]

    /// Safety item 8 (advisor ruling of 2026-12-03, not owner approval): a
    /// text with more than `MAX_LINES` lines that hold a token, and no `done`
    /// before the limit, always carries an error, whatever its line breaks,
    /// blank lines, joined lines and line kinds, and whether a `done` follows
    /// the limit.
    #[test]
    fn a_text_over_the_line_cap_with_no_early_done_carries_an_error(
        pattern in prop::collection::vec((0..COUNTED.len(), 0..BLANK.len() + 1), 1..12),
        extra in 1usize..64,
        nl in prop::sample::select(vec!["\n", "\r\n", "\r"]),
        done_after in any::<bool>(),
    ) {
        let mut text = String::new();
        for &(kind, blank) in pattern.iter().cycle().take(MAX_LINES + extra) {
            text.push_str(&COUNTED[kind].replace("{nl}", nl));
            text.push_str(nl);
            if let Some(b) = BLANK.get(blank) {
                text.push_str(b);
                text.push_str(nl);
            }
        }
        if done_after {
            text.push_str("done");
            text.push_str(nl);
        }
        let loaded = load_text(&text, &[]);
        prop_assert!(
            loaded.diagnostics.iter().any(|d| d.severity == Severity::Error),
            "no error in {} diagnostics",
            loaded.diagnostics.len()
        );
    }
}
