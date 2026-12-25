//! With states far below 1 the arclength is that of the parameter alone, and a step can land
//! on another part of the curve without any other sign. The run says so.

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

/// The S-shaped curve `0 = a + x/s - (x/s)^3` from `a = -1`, its folds at
/// `a = -+2/(3 sqrt 3)`.
fn s_curve(s: f64, hmax: f64) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add(
        "t.ode",
        &format!("par a=-1\nx'=a+x/{s:e}-(x/{s:e})^3\ndone\n"),
    );
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax,
        ..Options::default()
    };
    continue_ep(
        &mut *m,
        &EpSetup::new(0, vec![-1.0], vec![-1.3247179572447458 * s]),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn told(b: &Branch) -> usize {
    b.warnings
        .iter()
        .filter(|w| w.contains("changed far more than the curve gives"))
        .count()
}

#[test]
fn a_jump_across_an_s_shaped_curve_is_told() {
    for s in [1e-4, 1e-6] {
        let b = s_curve(s, 0.02);
        let folds = b.specials.iter().filter(|p| p.label == "LP").count();
        assert!(folds == 2 || told(&b) == 1, "s = {s:e}: {:?}", b.warnings);
    }
}

#[test]
fn a_curve_that_the_steps_follow_raises_no_such_warning() {
    for (s, hmax) in [
        (1.0, 0.02),
        (1.0, 0.1),
        (1.0, 0.3),
        (10.0, 0.1),
        (1e-2, 0.02),
    ] {
        let b = s_curve(s, hmax);
        assert_eq!(told(&b), 0, "s = {s:e}, hmax = {hmax}: {:?}", b.warnings);
    }
}

/// The imperfect pitchfork `x' = a x - x^3 + d` turns sharply at `a = 0`, and the steps
/// follow it: no jump.
#[test]
fn a_sharp_knee_that_the_steps_follow_raises_no_such_warning() {
    for (d, hmax) in [(1e-6, 0.02), (1e-9, 0.02), (1e-6, 0.005), (1e-4, 0.1)] {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &format!("par a=-1\nx'=a*x-x^3+{d:e}\ndone\n"));
        let l = load_source(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let opts = Options {
            bounds: (-1.0, 1.0),
            hmax,
            ..Options::default()
        };
        let b = continue_ep(
            &mut *m,
            &EpSetup::new(0, vec![-1.0], vec![d]),
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap();
        let end = b.points.last().unwrap().u[0];
        assert!(end > 0.9, "d = {d:e}: the run left the curve, {end}");
        assert_eq!(told(&b), 0, "d = {d:e}, hmax = {hmax}: {:?}", b.warnings);
    }
}
