//! `x' = d + r x - x^3` with a `d` below TolF: the pitchfork is broken apart and the true fold
//! lies at x = -(d / 2)^(1/3), but the branch point system still accepts (0, 0). A fold that
//! cannot be refined must not be shown there as a refined point.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn run(d: f64, hmax: f64, tol_f: f64) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", format!("par r=1\nx'={d:?}+r*x-x^3\ndone\n"));
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let o = Options {
        bounds: (-1.0, 1.5),
        hmax,
        tol_f,
        direction: -1.0,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![1.0], vec![1.0]);
    continue_ep(m.as_mut(), &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

#[test]
fn a_fold_that_cannot_be_told_from_the_branch_point_is_not_shown_as_refined() {
    // With these steps the fold system fails from the located point.
    let mut failed = 0;
    for (d, hmax) in [(9e-11, 0.15), (9e-11, 0.2), (3e-11, 0.07), (1e-12, 0.1)] {
        let b = run(d, hmax, 1e-10);
        let lp = b.specials.iter().find(|s| s.label == "LP").expect("an LP");
        let what = format!("d {d:e} hmax {hmax}: {:?}", b.warnings);
        if lp.point.u[0].abs() > 0.5 * (d / 2.0).cbrt() {
            continue;
        }
        failed += 1;
        assert!(!lp.extras.refined, "{what}");
        assert!(
            b.warnings.iter().any(|w| {
                w.contains("the LP near point")
                    && w.contains("cannot be told from")
                    && w.contains("tol_f = ")
            }),
            "{what}"
        );
    }
    assert_eq!(failed, 4);
}

// The named TolF tells them apart: no fold and no branch point is left on the followed branch.
#[test]
fn a_tighter_tolf_tells_them_apart() {
    let b = run(9e-11, 0.15, 1e-11);
    assert!(b.specials.is_empty(), "{:?}", b.specials);
}

#[test]
fn a_true_pitchfork_keeps_its_refined_fold() {
    for hmax in [0.07, 0.1, 0.15, 0.2] {
        let b = run(0.0, hmax, 1e-10);
        let lp = b.specials.iter().find(|s| s.label == "LP").expect("an LP");
        assert!(
            lp.extras.refined && lp.point.alpha == 0.0 && b.warnings.is_empty(),
            "hmax {hmax}: {:?}",
            b.warnings
        );
    }
}
