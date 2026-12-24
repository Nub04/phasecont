//! A landing on a bound that fails halves the step, as a failed corrector does (SPEC
//! section 5).

use pc_engine::{EpSetup, Evaluator, Options, StopReason, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

/// At default options the corrector passes the sharp fold of `x' = a - sqrt(x^2 + 1e-6)`
/// by a long way, beyond the bound, where no point of the bound can be computed from it.
#[test]
fn a_failed_landing_is_tried_again_with_a_shorter_step() {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", "par a=1\nx'=a-sqrt(x*x+1e-6)\ndone\n".to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![1.0], vec![1.0]);
    let opts = Options {
        direction: -1.0,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    let lp: Vec<_> = b.specials.iter().filter(|s| s.label == "LP").collect();
    assert_eq!(lp.len(), 1, "{:?}", b.warnings);
    assert!(
        (lp[0].point.alpha - 0.001).abs() < 1e-8,
        "{}",
        lp[0].point.alpha
    );
    let last = b.points.last().unwrap();
    assert!((last.alpha - 1.0).abs() < 1e-10, "{}", last.alpha);
    let want = -(1.0f64 - 1e-6).sqrt();
    assert!((last.u[0] - want).abs() < 1e-8, "{} {want}", last.u[0]);
}
