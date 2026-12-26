//! With states far below 1 a step can jump past a fold to another part of the curve. Such a
//! step is taken again shorter, so that the run follows the curve.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, StopReason, build, continue_ep};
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

// With states near 1e-6 no shorter step gets past the fold. The run then goes on as it did
// before the steps were refused: to the bound, with the warning of the jump. The points given
// out while it ran are those of the branch.
#[test]
fn a_fold_that_no_shorter_step_passes_does_not_end_the_run() {
    let y = "(-847609.19096369809)*x";
    let mut map = SourceMap::new();
    let top = map.add(
        "t.ode",
        format!("par a=1\nx'=-1.1797890002384703e-6*(a+{y}-({y})^3)\ndone\n"),
    );
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let opts = Options {
        bounds: (-1.0, 1.5),
        hmax: 0.3,
        h0: 0.03,
        hmin: 1e-9,
        max_steps: 4000,
        direction: -1.0,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![1.0], vec![-1.562_887_674_375_727_6e-6]);
    let mut given = Vec::new();
    let b = continue_ep(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |p| {
            given.push(p.alpha);
        },
    )
    .unwrap();
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert!(
        b.warnings.iter().any(|w| w.contains("may have jumped")),
        "{:?}",
        b.warnings
    );
    let kept: Vec<f64> = b.points.iter().map(|p| p.alpha).collect();
    assert_eq!(given, kept);
}
