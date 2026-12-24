//! A branch that turns at its branch point, as the curved branch of a pitchfork does. The
//! fold system is singular there, so the LP takes the point of the BP. Every expected value
//! is a closed form of the model.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, SpecialPoint, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The branch in r, downwards from r = 1 and `u0`.
fn down(src: &str, u0: &[f64], lo: f64, hi: f64, hmax: f64) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let o = Options {
        bounds: (lo, hi),
        hmax,
        direction: -1.0,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![hi.min(1.0)], u0.to_vec());
    continue_ep(m.as_mut(), &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn one<'a>(b: &'a Branch, label: &str) -> &'a SpecialPoint {
    let all: Vec<_> = b.specials.iter().filter(|s| s.label == label).collect();
    assert_eq!(all.len(), 1, "{label}: {:?}, {:?}", b.specials, b.warnings);
    all[0]
}

fn off(s: &SpecialPoint, u: &[f64], r: f64) -> f64 {
    s.point
        .u
        .iter()
        .zip(u)
        .fold((s.point.alpha - r).abs(), |m, (a, b)| m.max((a - b).abs()))
}

/// The LP and the BP of the run are both at `(u, r)`, refined, without a warning.
fn both_at(b: &Branch, u: &[f64], r: f64, case: &str) {
    for label in ["LP", "BP"] {
        let s = one(b, label);
        assert!(s.extras.refined, "{case} {label}: {:?}", b.warnings);
        let d = off(s, u, r);
        assert!(d <= 1e-9, "{case} {label}: off by {d:e}");
    }
    assert!(b.warnings.is_empty(), "{case}: {:?}", b.warnings);
}

#[test]
fn the_fold_of_a_pitchfork_is_its_branch_point() {
    for hmax in [0.02, 0.05, 0.1, 0.118, 0.12, 0.2] {
        let b = down("par r=1\nx'=r*x-x^3\ndone\n", &[1.0], -1.0, 1.5, hmax);
        both_at(&b, &[0.0], 0.0, &format!("hmax {hmax}"));
        let b = down(
            "par r=1\nx'=r*x-x^3\ny'=x-y\ndone\n",
            &[1.0, 1.0],
            -1.0,
            1.5,
            hmax,
        );
        both_at(&b, &[0.0, 0.0], 0.0, &format!("two states, hmax {hmax}"));
    }
}

/// (r - 0.1)(x - 0.3) - (x - 0.3)^3: the pitchfork about x = 0.3, r = 0.1, where no
/// coordinate of the branch point is 0.
#[test]
fn the_fold_of_a_shifted_pitchfork_is_its_branch_point() {
    let src = "par r=1\nx'=(r-0.1)*(x-0.3)-(x-0.3)^3\ndone\n";
    for hmax in [0.02, 0.05, 0.1, 0.2] {
        let b = down(src, &[0.3 + 0.9_f64.sqrt()], -1.0, 1.5, hmax);
        both_at(&b, &[0.3], 0.1, &format!("hmax {hmax}"));
    }
}

/// x' = d + r x - x^3 has no branch point, and its fold is at x = -(d/2)^(1/3),
/// r = 3 (d/2)^(2/3).
#[test]
fn the_fold_of_an_imperfect_pitchfork_stays_where_it_is() {
    let mut folds = 0;
    for d in [1e-2, 1e-3] {
        let x = -(d / 2.0_f64).cbrt();
        let src = format!("par r=1\nx'={d}+r*x-x^3\ndone\n");
        for hmax in [0.02, 0.1, 0.2] {
            // The equilibrium at r = 1 on the side of negative x.
            let b = down(&src, &[-1.0], -1.0, 1.5, hmax);
            if b.specials.is_empty() {
                continue;
            }
            let lp = one(&b, "LP");
            assert!(lp.extras.refined, "d {d} hmax {hmax}: {:?}", b.warnings);
            assert!(
                off(lp, &[x], 3.0 * x * x) <= 1e-9,
                "d {d} hmax {hmax}: {lp:?}"
            );
            assert_eq!(b.specials.len(), 1, "d {d} hmax {hmax}: {:?}", b.specials);
            folds += 1;
        }
    }
    assert!(folds >= 4, "only {folds} runs have their fold");
}

/// (r - x^2)(x - c): the parabola r = x^2 turns at (0, 0) and crosses the line x = c at
/// r = c^2, so the fold and the branch point are two points, in one step for these runs.
/// Where Newton refines the fold it is at (0, 0); where it fails, the LP stays where it
/// was located. It is never moved onto the branch point, at which the branch does not turn.
#[test]
fn a_fold_beside_a_branch_point_is_not_moved_onto_it() {
    for c in [
        "0.1", "0.01", "0.001", "1e-4", "1e-5", "1e-6", "1e-7", "1e-8",
    ] {
        let src = format!("par r=1\nx'=(r-x^2)*(x-{c})\ndone\n");
        let x: f64 = c.parse().unwrap();
        for hmax in [0.05, 0.1, 0.2] {
            let b = down(&src, &[1.0], -1.0, 1.5, hmax);
            let bp = one(&b, "BP");
            let case = format!("c {c} hmax {hmax}: {:?}, {:?}", b.specials, b.warnings);
            assert!(off(bp, &[x], x * x) <= 1e-9, "{case}");
            for lp in b.specials.iter().filter(|s| s.label == "LP") {
                assert!(
                    lp.point.u != bp.point.u || lp.point.alpha != bp.point.alpha,
                    "moved onto the BP: {case}"
                );
                if lp.extras.refined {
                    assert!(off(lp, &[0.0], 0.0) <= 1e-9, "{case}");
                }
            }
        }
    }
}

/// The same with the parameter in units of 1e-10: the branch then turns by little in the
/// parameter everywhere, which must not count as turning at the branch point.
#[test]
fn small_parameter_units_do_not_merge_the_fold() {
    let src = "par r=1e-10\nx'=(r*1e10-x^2)*(x-0.001)\ndone\n";
    for hmax in [0.1, 0.2] {
        let b = down(src, &[1.0], -1e-10, 1e-10, hmax);
        let bp = one(&b, "BP");
        for lp in b.specials.iter().filter(|s| s.label == "LP") {
            let at_bp = (lp.point.u[0] - bp.point.u[0]).abs() <= 1e-9;
            assert!(!at_bp, "hmax {hmax}: {:?}", b.specials);
        }
    }
}

/// The pitchfork x' = k r x - x^3 with the parameter in other units.
#[test]
fn the_fold_of_a_pitchfork_is_its_branch_point_in_any_parameter_unit() {
    for k in [1e3, 10.0, 0.1] {
        let src = format!("par r=1\nx'={k:?}*r*x-x^3\ndone\n");
        for hmax in [0.05, 0.1, 0.2] {
            let mut map = SourceMap::new();
            let top = map.add("t.ode", &src);
            let l = load(top, &mut map, &mut MapLoader::new());
            let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
            let r0 = 1.0 / k;
            let o = Options {
                bounds: (-r0, r0),
                hmax,
                direction: -1.0,
                ..Options::default()
            };
            let setup = EpSetup::new(0, vec![r0], vec![1.0]);
            let b =
                continue_ep(m.as_mut(), &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
            both_at(&b, &[0.0], 0.0, &format!("k {k} hmax {hmax}"));
        }
    }
}
