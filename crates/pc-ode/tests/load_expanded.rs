//! `load_expanded` gives what `load` gives, less the template.

mod common;

use pc_ode::{Expanded, FsLoader, Loaded, MapLoader, SourceMap, load, load_expanded};
use proptest::prelude::*;

fn assert_same(loaded: Loaded, expanded: Expanded, what: &str) {
    assert_eq!(expanded.expanded, loaded.expanded, "{what}: expanded model");
    assert_eq!(expanded.info, loaded.info, "{what}: model info");
    assert_eq!(
        expanded.diagnostics, loaded.diagnostics,
        "{what}: diagnostics"
    );
}

#[test]
fn every_model_of_the_repository_loads_the_same_without_the_template() {
    let files = common::repo_ode_files();
    assert!(files.len() >= 500, "found only {} .ode files", files.len());
    for path in files {
        let mut map = SourceMap::new();
        let Ok(top) = FsLoader::new().load_top(&mut map, &path) else {
            continue;
        };
        let loaded = load(top, &mut map, &mut FsLoader::new());
        let mut map = SourceMap::new();
        let top = FsLoader::new().load_top(&mut map, &path).unwrap();
        let expanded = load_expanded(top, &mut map, &mut FsLoader::new());
        assert_same(loaded, expanded, &path.display().to_string());
    }
}

/// Lines for the proptest: statements, an include, array blocks and range
/// lines, errors and `done`. `{i}` is the line number.
const LINES: &[&str] = &[
    "x'=-x",
    "par a{i}=1",
    "aux b{i}=x+1",
    "#include inc.ode",
    "%[1..3]\naux c{i}[j]=j\n%",
    "y{i}[1..2]'=-y{i}[j]",
    "# note",
    "done",
    "foo(",
    "$",
    "@ total=10",
    "init x=2",
    "special 1 1",
    "aux d{i}=",
];

fn load_both(text: &str) -> (Loaded, Expanded) {
    let files = [("inc.ode", "par q=2\nw'=-w\n")];
    let run = |keep: bool| {
        let mut map = SourceMap::new();
        let top = map.add("main.ode", text);
        let mut loader = MapLoader::new();
        for (name, body) in files {
            loader.insert(name, body);
        }
        if keep {
            (Some(load(top, &mut map, &mut loader)), None)
        } else {
            (None, Some(load_expanded(top, &mut map, &mut loader)))
        }
    };
    (run(true).0.unwrap(), run(false).1.unwrap())
}

proptest! {
    #![proptest_config(ProptestConfig { cases: 64, ..ProptestConfig::default() })]

    #[test]
    fn a_generated_model_loads_the_same_without_the_template(
        lines in prop::collection::vec(0..LINES.len(), 0..40),
        nl in prop::sample::select(vec!["\n", "\r\n"]),
    ) {
        let text: String = lines
            .iter()
            .enumerate()
            .map(|(i, &k)| LINES[k].replace("{i}", &i.to_string()).replace('\n', nl) + nl)
            .collect();
        let (loaded, expanded) = load_both(&text);
        prop_assert_eq!(&expanded.expanded, &loaded.expanded);
        prop_assert_eq!(&expanded.info, &loaded.info);
        prop_assert_eq!(&expanded.diagnostics, &loaded.diagnostics);
    }
}
