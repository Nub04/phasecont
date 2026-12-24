//! A singular bordered matrix at one trial Newton iterate halves the step (SPEC section 5).
//! The run stops with `Singular` only when no smaller step is left.

use pc_engine::{Branch, EpSetup, Evaluator, Options, StopReason, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, params: &[f64], u0: &[f64], opts: Options) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, params.to_vec(), u0.to_vec());
    let cancel = AtomicBool::new(false);
    continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

/// `x' = a - abs(x)` has a corner at a = 0. Past it the bordered matrix with the old
/// tangent is exactly singular, which a smaller step does not meet.
#[test]
fn a_singular_trial_iterate_does_not_end_the_run_early() {
    for hmax in [0.1, 0.01] {
        let opts = Options {
            direction: -1.0,
            hmax,
            bounds: (-1.0, 2.0),
            ..Options::default()
        };
        let b = run("par a=1\nx'=a-abs(x)\ndone\n", &[1.0], &[1.0], opts);
        let last = b.points.last().unwrap();
        assert!(
            last.alpha < 1e-6,
            "hmax {hmax}: {} {:?}",
            last.alpha,
            b.stop
        );
        assert_eq!(
            b.stop,
            StopReason::Singular,
            "hmax {hmax}: {:?}",
            b.warnings
        );
    }
}
