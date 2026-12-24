//! A branch point whose test is 0 over a stretch of the branch is reported with a warning
//! that its position is uncertain; a step that lands on a simple branch point is not.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn zero_branch(eq: &str, end: f64, h: f64) -> Branch {
    let src = format!("par a=0\nx'={eq}\ndone\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![0.0], vec![0.0]);
    let opts = Options {
        bounds: (0.0, end),
        h0: h,
        hmax: h,
        max_steps: 5000,
        ..Options::default()
    };
    continue_ep(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn uncertain(b: &Branch) -> usize {
    b.warnings
        .iter()
        .filter(|w| w.contains("uncertain"))
        .count()
}

// Each of these has one branch point, at the named value, and a test that is 0 to working
// precision from well before it.
#[test]
fn a_flat_branch_point_says_that_its_position_is_uncertain() {
    let mut far = 0;
    for (eq, at, end, h) in [
        ("x*((a-505)/500)^7", 505.0, 1000.0, 0.5),
        ("x*((a-505)/500)^21", 505.0, 1000.0, 0.5),
        ("1e-18*x*(a-505.25)", 505.25, 1000.0, 0.5),
        ("1e6*x*((a-0.505)/0.5)^7", 0.505, 1.0, 0.0005),
    ] {
        let br = zero_branch(eq, end, h);
        let bp: Vec<f64> = br
            .specials
            .iter()
            .filter(|s| s.label == "BP")
            .map(|s| s.point.alpha)
            .collect();
        let case = format!("{eq}: BP at {bp:?}, {:?}", br.warnings);
        assert!(!bp.is_empty(), "{case}");
        // Where a BP is off by more than a step, the warning stands.
        if (bp[0] - at).abs() > 2.0 * h {
            assert_eq!(uncertain(&br), 1, "{case}");
            far += 1;
        }
    }
    assert!(far > 0, "no case has its BP off by more than a step");
}

// Steps of 0.25 from 0 land on a = 1 exactly, where the test is exactly 0.
#[test]
fn a_step_that_lands_on_a_simple_branch_point_gives_no_warning() {
    for eq in ["x*(a-1)", "1e-6*x*(a-1)", "1e6*x*(a-1)", "x*(a-1)^3"] {
        let br = zero_branch(eq, 2.0, 0.25);
        let case = format!("{eq}: {:?} {:?}", br.specials, br.warnings);
        assert_eq!(
            br.specials.iter().filter(|s| s.label == "BP").count(),
            1,
            "{case}"
        );
        assert_eq!(uncertain(&br), 0, "{case}");
    }
}
