//! A test function of a map that leaves the range of f64 at large multipliers still shows
//! its zeros. The expected point is a closed form of the model.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, MapAsRoot, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The delayed logistic map, whose fixed point has a Neimark-Sacker point at r = 2, beside
/// `count` states with the multiplier `mu`.
fn neimark_sacker(count: usize, mu: f64) -> Branch {
    let mut src = String::from("par r=1.8\nx(t+1)=r*x*(1-y)\ny(t+1)=x\n");
    for i in 0..count {
        src += &format!("z{i}(t+1)={mu:?}*z{i}\n");
    }
    src += "done\n";
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let n = m.n();
    let mut u = vec![0.0; n];
    (u[0], u[1]) = (4.0 / 9.0, 4.0 / 9.0);
    let mut g = MapAsRoot::new(m.as_mut());
    let setup = EpSetup::new(0, vec![1.8], u);
    let opts = Options {
        bounds: (1.5, 2.5),
        ..Options::default()
    };
    continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

// The NS test is the product of mu_i mu_j - 1 over all pairs. With many multipliers far
// from 1 it is infinite at every point.
#[test]
fn a_neimark_sacker_point_is_found_where_its_test_overflows() {
    for (count, mu) in [(2, 1e6), (40, 1e6), (12, 1e12), (100, 1.5), (40, -1e6)] {
        let br = neimark_sacker(count, mu);
        let got: Vec<(&str, f64)> = br
            .specials
            .iter()
            .map(|s| (s.label.as_str(), s.point.alpha))
            .collect();
        let case = format!("{count} states at {mu}: {got:?}; {:?}", br.warnings);
        assert!(
            got.len() == 1 && got[0].0 == "NS" && (got[0].1 - 2.0).abs() <= 1e-8,
            "{case}"
        );
        assert!(
            !br.warnings.iter().any(|w| w.contains("not finite")),
            "{case}"
        );
    }
}

// The logistic map flips at r = 3. The PD test is the product of mu_i + 1, so many
// multipliers far from 1 take it out of the range of f64 as well.
#[test]
fn a_period_doubling_point_is_found_where_its_test_overflows() {
    for (count, mu) in [(30, 1e12), (60, -1e6), (400, 9.0), (30, -1e12)] {
        let mut src = String::from("par r=2.8\nx(t+1)=r*x*(1-x)\n");
        for i in 0..count {
            src += &format!("z{i}(t+1)={mu:?}*z{i}\n");
        }
        src += "done\n";
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let mut u = vec![0.0; m.n()];
        u[0] = 1.0 - 1.0 / 2.8;
        let mut g = MapAsRoot::new(m.as_mut());
        let setup = EpSetup::new(0, vec![2.8], u);
        let opts = Options {
            bounds: (2.5, 3.5),
            ..Options::default()
        };
        let br = continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
        let got: Vec<(&str, f64)> = br
            .specials
            .iter()
            .map(|s| (s.label.as_str(), s.point.alpha))
            .collect();
        let case = format!("{count} states at {mu}: {got:?}; {:?}", br.warnings);
        assert!(
            got.iter().any(|s| s.0 == "PD" && (s.1 - 3.0).abs() <= 1e-8),
            "{case}"
        );
        assert!(
            !br.warnings.iter().any(|w| w.contains("not finite")),
            "{case}"
        );
    }
}
