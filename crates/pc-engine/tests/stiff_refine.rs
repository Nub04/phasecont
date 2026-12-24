//! Refining a special point of a stiff model: the residual of each equation is measured
//! against the size of its own row (SPEC section 6).

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(k: f64) -> Branch {
    let src = format!("par al=-1, K={k:e}\nx'=al*x-y+z-x^3\ny'=x+al*y-y^3\nz'=K*(x-z)\ndone\n");
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![-1.0, k], vec![0.0, 0.0, 0.0]);
    let opts = Options {
        bounds: (-1.0, 0.2),
        hmax: 0.05,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

/// The Routh condition gives al = -1/2 + 1/(4 K) and omega near sqrt(3)/2.
#[test]
fn a_stiff_hopf_point_is_refined() {
    for (k, tol) in [(1e3, 1e-6), (1e9, 1e-12), (1e12, 1e-8)] {
        let b = run(k);
        let h = b.specials.iter().find(|s| s.label == "H").expect("H");
        assert!(h.extras.refined, "K {k:e}: {:?}", b.warnings);
        let want = -0.5 + 0.25 / k;
        assert!(
            (h.point.alpha - want).abs() < tol,
            "K {k:e}: {} {want}",
            h.point.alpha
        );
        let omega = h.extras.omega.expect("omega");
        assert!((omega - 0.75f64.sqrt()).abs() < 2.0 / k, "K {k:e}: {omega}");
        let l1 = h.extras.coefficient.expect("l1");
        assert!(
            l1 < 0.0 && (l1 + 2.0 / 3f64.sqrt()).abs() < 5.0 / k + 1e-4,
            "K {k:e}: {l1}"
        );
    }
}
