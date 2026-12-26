//! A pitchfork beside directions that are far slower than the states that cross there. The
//! branch point lies at (0, 0) whatever their rates.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

#[test]
fn a_branch_point_beside_slow_directions_is_refined_at_its_place() {
    for (k, slow) in [1e-3, 1e-5, 1e-7, 1e-9, 1e-11, 1e-13]
        .into_iter()
        .flat_map(|k| [(k, 1), (k, 2)])
    {
        let extra: String = (0..slow).map(|i| format!("z{i}'=-{k:?}*z{i}\n")).collect();
        let mut map = SourceMap::new();
        let top = map.add("t.ode", format!("par r=1\nx'=r*x-x^3\n{extra}done\n"));
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let mut u = vec![0.0; 1 + slow];
        u[0] = 1.0;
        let o = Options {
            bounds: (-1.0, 1.5),
            direction: -1.0,
            ..Options::default()
        };
        let setup = EpSetup::new(0, vec![1.0], u);
        let cancel = AtomicBool::new(false);
        let b = continue_ep(m.as_mut(), &setup, &o, &cancel, &mut |_| {}).unwrap();
        let what = format!("rate {k:e}, {slow} slow: {:?}", b.warnings);
        for label in ["BP", "LP"] {
            let sp = b.specials.iter().find(|s| s.label == label).expect(label);
            assert!(
                sp.extras.refined && sp.point.alpha.abs() <= 1e-8 && sp.point.u[0].abs() <= 1e-8,
                "{what}: {label} at {:e} {:?}",
                sp.point.alpha,
                sp.point.u
            );
        }
        assert!(b.warnings.is_empty(), "{what}");
    }
}
