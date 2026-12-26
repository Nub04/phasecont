//! With states far below 1 a step can jump past a fold to another part of the curve. Such a
//! step is taken again shorter, so that the run follows the curve.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The S-shaped curve `0 = a + x/s - (x/s)^3` from `a = -1`, its folds at
/// `a = -+2/(3 sqrt 3)`, in a time unit of `1 / s`.
fn s_curve(s: f64, hmax: f64) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add(
        "t.ode",
        format!("par a=-1\nx'={s:e}*(a+x/{s:e}-(x/{s:e})^3)\ndone\n"),
    );
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax,
        max_steps: 3000,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![-1.0], vec![-1.324_717_957_244_746 * s]);
    continue_ep(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

#[test]
fn a_step_past_the_folds_of_small_states_is_taken_again() {
    for hmax in [0.02, 0.1, 0.3] {
        let b = s_curve(1e-3, hmax);
        let got: Vec<(&str, f64)> = b
            .specials
            .iter()
            .map(|p| (p.label.as_str(), p.point.alpha))
            .collect();
        let fold = 2.0 / (3.0 * 3.0_f64.sqrt());
        assert!(
            got.len() == 2
                && got
                    .iter()
                    .all(|(l, a)| *l == "LP" && (a.abs() - fold).abs() <= 1e-8)
                && b.warnings.is_empty(),
            "hmax {hmax}: {got:?} {:?}",
            b.warnings
        );
    }
}
