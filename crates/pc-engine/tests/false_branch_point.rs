//! A branch point must be an equilibrium: the value b of the branch point system is 0
//! there (SPEC section 6). Near a broken branch point Newton converges to b != 0, and such
//! a point gets no label.

use pc_engine::{
    Branch, EpSetup, Evaluator, ModelEval, Options, SpecialPoint, build, continue_ep,
    refine_special, refine_specials,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// A run of the imperfect pitchfork with the unfolding d, its BP special replaced by a
/// hand-made one at the origin, which is no equilibrium.
fn with_false_bp(m: &mut dyn ModelEval, d: f64) -> (Branch, SpecialPoint) {
    let setup = EpSetup::new(0, vec![-1.0, d], vec![d]);
    let opts = Options {
        bounds: (-1.5, -0.5),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_ep(m, &setup, &opts, &cancel, &mut |_| {}).unwrap();
    let mut point = b.points[1].clone();
    point.u = vec![0.0];
    point.alpha = 0.0;
    point.h = 1.0;
    let sp = SpecialPoint {
        label: "BP".to_string(),
        index: 1,
        point,
        extras: Default::default(),
    };
    (b, sp)
}

const IMPERFECT: &str = "par a=-1, d=1e-3\nx'=d+a*x-x^3\ndone\n";

#[test]
fn refining_a_branch_point_that_is_no_equilibrium_fails() {
    let mut m = model(IMPERFECT);
    let (_, sp) = with_false_bp(m.as_mut(), 1e-3);
    let cancel = AtomicBool::new(false);
    let r = refine_special(
        m.as_mut(),
        &[-1.0, 1e-3],
        0,
        &sp,
        &Options::default(),
        &cancel,
    );
    assert!(r.is_err(), "{r:?}");
}

#[test]
fn a_false_branch_point_loses_its_label_with_a_warning() {
    let mut m = model(IMPERFECT);
    let (mut b, sp) = with_false_bp(m.as_mut(), 1e-3);
    b.specials = vec![sp];
    b.warnings.clear();
    let cancel = AtomicBool::new(false);
    refine_specials(
        m.as_mut(),
        &[-1.0, 1e-3],
        0,
        &Options::default(),
        &cancel,
        &mut b,
    );
    assert!(b.specials.is_empty(), "{:?}", b.specials);
    assert_eq!(b.warnings.len(), 1, "{:?}", b.warnings);
    assert!(
        b.warnings[0].contains("no branch point near point 1"),
        "{:?}",
        b.warnings
    );
}
