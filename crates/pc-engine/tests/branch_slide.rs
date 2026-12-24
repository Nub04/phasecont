//! A step along the curved branch of a pitchfork can land on the straight branch next to the
//! branch point, where no test function changes sign. The run has to stay on its branch.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, ModelEval, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The branch from `(x0, r0)`, downwards in r, with r in `[-r0, r0]`.
fn down(m: &mut dyn ModelEval, x0: f64, r0: f64, hmax: f64) -> Branch {
    let o = Options {
        bounds: (-r0, r0),
        hmax,
        direction: -1.0,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![r0], vec![x0]);
    continue_ep(m, &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

/// 200 values of hmax from 0.05 to 0.3, then 41 around 0.117.
fn steps() -> impl Iterator<Item = f64> {
    (0..200)
        .map(|k| 0.05 + 0.25 * f64::from(k) / 199.0)
        .chain((0..=40).map(|k| 0.115 + 1e-4 * f64::from(k)))
}

// x = 0 and k r = x^2 cross at (0, 0). A run that starts on k r = x^2 follows it through
// that point to the other sign of x, and reports the branch point there. k sets the unit of
// the parameter against that of the state.
#[test]
fn a_run_on_the_curved_branch_of_a_pitchfork_does_not_slide_onto_the_other() {
    let mut bad = Vec::new();
    for (k, r0) in [(1.0, 1.0), (0.1, 10.0), (10.0, 0.1)] {
        let mut m = model(&format!("par r=-1\nx'={k:?}*r*x-x^3\ndone\n"));
        for hmax in steps() {
            for x0 in [-1.0, 1.0] {
                let b = down(m.as_mut(), x0, r0, hmax);
                let found = b.specials.iter().any(|s| {
                    s.label == "BP" && s.point.alpha.abs() <= 1e-8 && s.point.u[0].abs() <= 1e-8
                });
                let on_curve = b
                    .points
                    .iter()
                    .all(|p| (k * p.alpha - p.u[0] * p.u[0]).abs() <= 1e-7);
                if !(found && on_curve && b.warnings.is_empty()) {
                    bad.push((k, hmax, x0, found, on_curve, b.warnings.clone()));
                }
            }
        }
    }
    assert!(
        bad.is_empty(),
        "{} runs: {:?}",
        bad.len(),
        &bad[..bad.len().min(3)]
    );
}
