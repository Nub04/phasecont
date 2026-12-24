//! Special points that a step loses or invents: test functions that sit at zero for every
//! parameter value, ties, searches that stall and the first step after a switch.
//! Every expected value is a closed form of the model or was computed apart from the engine.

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

fn opts(lo: f64, hi: f64) -> Options {
    Options {
        bounds: (lo, hi),
        ..Options::default()
    }
}

/// The branch of equilibria of a flow from the origin (or `u0`) in the first parameter.
fn flow(src: &str, r0: f64, u0: Option<&[f64]>, rest: &[f64], o: &Options) -> Branch {
    let mut m = model(src);
    let u = u0.map_or_else(|| vec![0.0; m.n()], <[f64]>::to_vec);
    let mut p = vec![r0];
    p.extend_from_slice(rest);
    let setup = EpSetup::new(0, p, u);
    continue_ep(m.as_mut(), &setup, o, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

/// The labels and parameter values of the specials.
fn specials(b: &Branch) -> Vec<(String, f64)> {
    b.specials
        .iter()
        .map(|s| (s.label.clone(), s.point.alpha))
        .collect()
}

/// Exactly the labels and values of `want`, each within `tol`.
fn expect(b: &Branch, want: &[(&str, f64)], tol: f64, case: &str) {
    let got = specials(b);
    assert!(
        got.len() == want.len()
            && got
                .iter()
                .zip(want)
                .all(|(g, w)| g.0 == w.0 && (g.1 - w.1).abs() <= tol),
        "{case}: got {got:?}, want {want:?}; {:?}",
        b.warnings
    );
}

#[test]
fn a_conjugate_pair_wins_a_tie_with_pairs_that_are_not() {
    // Three blocks al +- i, al - 0.5 +- i and al + 0.5 +- i. At al = 0 the sum of the first
    // pair and the sums across the other two blocks vanish together.
    let src = "par al=-0.8\n\
         x'=al*x-y\n\
         y'=x+al*y\n\
         u'=(al-0.5)*u-v\n\
         v'=u+(al-0.5)*v\n\
         z'=(al+0.5)*z-w\n\
         w'=z+(al+0.5)*w\n\
         done\n";
    let b = flow(src, -0.8, None, &[], &opts(-0.8, 0.8));
    expect(
        &b,
        &[("H", -0.5), ("H", 0.0), ("H", 0.5)],
        1e-8,
        "three blocks",
    );
    for h in &b.specials {
        assert!((h.extras.omega.unwrap() - 1.0).abs() < 1e-8);
    }
}
