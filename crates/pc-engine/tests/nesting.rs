//! A coefficient that the fallback evaluator drops at its nesting limit comes with a warning
//! that names the limit.

use pc_engine::{
    Branch, CurveSetup, DdeHopfSetup, Evaluator, ModelEval, Options, build, build_dde,
    continue_hopf_curve, dde_continue_hopf_with_lyapunov,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The Bautin model with `x` read through a chain of `links` fixed quantities, which
/// lengthens the expression the interpreter walks and changes no value.
fn bautin(links: usize, which: Evaluator) -> Box<dyn ModelEval> {
    let mut src = String::from("par b=0, c=-1\nq1=x\n");
    for i in 2..=links {
        src.push_str(&format!("q{i}=q{}+0\n", i - 1));
    }
    src.push_str(&format!(
        "x'=b*q{links}-y+c*x*(x^2+y^2)-x*(x^2+y^2)^2\n\
         y'=x+b*y+c*y*(x^2+y^2)-y*(x^2+y^2)^2\ndone\n"
    ));
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, which).expect("model builds")
}

fn hopf_curve(m: &mut dyn ModelEval) -> Branch {
    let setup = CurveSetup::new([0, 1], vec![0.0, -1.0], vec![0.0, 0.0]);
    let opts = Options {
        bounds: (-2.0, 2.0),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    continue_hopf_curve(m, &setup, &opts, &cancel, &mut |_| {}).expect("curve runs")
}

#[test]
fn a_coefficient_dropped_at_the_nesting_limit_is_reported() {
    // Past the limit of the order 5 forms, inside the limits of orders 1 to 3, in both
    // build profiles.
    let links = if cfg!(debug_assertions) { 80 } else { 170 };
    let jit = hopf_curve(&mut *bautin(links, Evaluator::Jit));
    let fallback = hopf_curve(&mut *bautin(links, Evaluator::Fallback));
    let gh = |b: &Branch| {
        b.specials
            .iter()
            .find(|s| s.label == "GH")
            .cloned()
            .expect("GH")
    };
    assert!(gh(&jit).extras.coefficient.is_some(), "{:?}", jit.warnings);
    assert!(jit.warnings.is_empty(), "{:?}", jit.warnings);
    // The value is not computed, and the run says why.
    assert_eq!(gh(&fallback).extras.coefficient, None);
    assert_eq!(fallback.stop, jit.stop);
    assert_eq!(fallback.points.len(), jit.points.len());
    assert!(
        fallback
            .warnings
            .iter()
            .any(|w| w.contains("GH point") && w.contains("levels the fallback evaluator follows")),
        "{:?}",
        fallback.warnings
    );
}

/// The delay-Hopf curve computes `l2` on its own path, so it warns on its own path too.
#[test]
fn a_delay_coefficient_dropped_at_the_nesting_limit_is_reported() {
    let links = if cfg!(debug_assertions) { 80 } else { 170 };
    let mut src = String::from("par a=1.5, b=0\nq1=u\n");
    for i in 2..=links {
        src.push_str(&format!("q{i}=q{}+0\n", i - 1));
    }
    src.push_str(&format!("u'=-a*delay(u,1)*(1+q{links})+b*u^3\ndone\n"));
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Fallback).expect("model builds");
    let setup = DdeHopfSetup {
        free: [0, 1],
        params: vec![1.57, 0.0],
        x0: vec![0.001],
        omega: 1.57,
    };
    let opts = Options {
        hmax: 0.05,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = dde_continue_hopf_with_lyapunov(&mut m, &setup, &opts, &cancel).expect("curve runs");
    let gh = b.specials.iter().find(|s| s.label == "GH").expect("GH");
    assert_eq!(gh.l2, None);
    assert!(
        b.warnings.iter().any(
            |w| w.contains("GH special") && w.contains("levels the fallback evaluator follows")
        ),
        "{:?}",
        b.warnings
    );
}
