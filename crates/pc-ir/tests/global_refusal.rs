//! A model with a `global` line is refused with words that say what PhaseCont lacks.

use pc_ir::{IrErrorKind, lower};
use pc_ode::{MapLoader, Severity, SourceMap, load};

/// The simulation-only refusals of `src`, with the source line of each.
fn refusals(src: &str) -> Vec<(String, String)> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    let Err(errors) = lower(&l.expanded, &l.info) else {
        panic!("{src:?} is not refused");
    };
    errors
        .into_iter()
        .filter(|e| e.kind == IrErrorKind::SimulationOnly)
        .map(|e| {
            let line = src[e.span.start()..].lines().next().unwrap_or("");
            (e.message, line.to_string())
        })
        .collect()
}

#[test]
fn a_global_line_is_named_as_an_event_that_is_not_run() {
    // Also behind a `markov` chain, which makes the model simulation only by itself.
    for src in [
        "v'=1-v\nglobal 1 v-0.5 {v=0}\ndone\n",
        "markov z 2\n{0} {1}\n{1} {0}\nv'=1-v+z\nglobal 1 v-0.5 {v=0}\ndone\n",
    ] {
        let found = refusals(src);
        assert_eq!(found.len(), 1, "{found:?}");
        let (message, line) = &found[0];
        assert!(
            message.starts_with("the model is for simulation only"),
            "{message}"
        );
        assert!(
            message.contains("PhaseCont does not run global events"),
            "{message}"
        );
        assert!(line.starts_with("global"), "{line}");
    }
    let found = refusals("wiener w\nv'=-v+w\ndone\n");
    assert_eq!(found[0].0, "the model is for simulation only");
}

/// The front end adds its sentence about noise terms where the message says
/// that the model has noise as well as events.
#[test]
fn a_global_line_beside_noise_names_both() {
    for (src, noise) in [
        ("wiener w\nv'=-v+w\nglobal 1 v-0.5 {v=0}\ndone\n", true),
        (
            "markov z 2\n{0} {1}\n{1} {0}\nv'=1-v+z\nglobal 1 v-0.5 {v=0}\ndone\n",
            true,
        ),
        ("v'=1-v\nglobal 1 v-0.5 {v=0}\ndone\n", false),
    ] {
        let found = refusals(src);
        let (message, _) = &found[0];
        assert!(
            message.contains("PhaseCont does not run global events"),
            "{message}"
        );
        assert_eq!(
            message.contains("simulation only and has noise"),
            noise,
            "{src:?}: {message}"
        );
    }
}
