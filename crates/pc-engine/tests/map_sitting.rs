//! PD and NS on a fixed point branch of a map that holds a multiplier at -1, or a neutral
//! pair, for every parameter value (SPEC section 8v).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{EpSetup, Evaluator, MapAsRoot, ModelEval, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The specials, as label and alpha, of the branch of fixed points from the origin in the
/// first parameter.
fn run(src: &str, r0: f64, hmax: f64) -> Vec<(String, f64)> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let n = m.n();
    let mut g = MapAsRoot::new(m.as_mut());
    let setup = EpSetup::new(0, vec![r0], vec![0.0; n]);
    let opts = Options {
        h0: 0.01,
        hmax,
        bounds: (0.05, 1.4),
        ..Options::default()
    };
    let b = continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
    b.specials
        .iter()
        .map(|s| (s.label.clone(), s.point.alpha))
        .collect()
}

/// `x + y` changes sign at each iterate for every `r`, so one multiplier is -1 up to
/// rounding.
const HELD_PD: &str = "par r=0.1\n\
     x(t+1)=-x+(r*sin(x-y)+0.3*(x-y)^2+0.1)\n\
     y(t+1)=-y-(r*sin(x-y)+0.3*(x-y)^2+0.1)\n\
     done\n";

/// A rotation by an angle that depends on `r`, so the pair has |mu| = 1 up to rounding.
const HELD_NS: &str = "par r=0.3\n\
     x(t+1)=cos(1+0.1*r)*x-sin(1+0.1*r)*y\n\
     y(t+1)=sin(1+0.1*r)*x+cos(1+0.1*r)*y\n\
     w(t+1)=r+0.5*w\n\
     done\n";

#[test]
fn a_multiplier_held_at_minus_one_gives_no_pd() {
    for hmax in [0.03, 0.1] {
        assert_eq!(run(HELD_PD, 0.1, hmax), [], "hmax {hmax}");
    }
}

#[test]
fn a_neutral_pair_held_on_the_circle_gives_no_ns() {
    for hmax in [0.03, 0.1] {
        assert_eq!(run(HELD_NS, 0.3, hmax), [], "hmax {hmax}");
    }
}

#[test]
fn a_real_pd_and_ns_stay_next_to_a_held_multiplier() {
    // One multiplier is -1 up to rounding for every r. The one of w passes -1 at r = 0.45,
    // and the pair of (u, v) crosses the unit circle at r = 0.6.
    let src = "par r=0.1\n\
         x(t+1)=-x+0.7*(x-y)\n\
         y(t+1)=-y-0.7*(x-y)\n\
         w(t+1)=-(0.55+r)*w+w^3\n\
         u(t+1)=(0.4+r)*(cos(2)*u-sin(2)*v)\n\
         v(t+1)=(0.4+r)*(sin(2)*u+cos(2)*v)\n\
         done\n";
    let got = run(src, 0.1, 0.1);
    let labels: Vec<&str> = got.iter().map(|s| s.0.as_str()).collect();
    assert_eq!(labels, ["PD", "NS"], "{got:?}");
    assert!((got[0].1 - 0.45).abs() < 1e-8, "{got:?}");
    assert!((got[1].1 - 0.6).abs() < 1e-8, "{got:?}");
}

#[test]
fn a_real_pd_and_ns_stay_next_to_a_held_neutral_pair() {
    // The pair of (x, y) has |mu| = 1 up to rounding for every r.
    let src = "par r=0.1\n\
         x(t+1)=cos(2.5)*x-sin(2.5)*y\n\
         y(t+1)=sin(2.5)*x+cos(2.5)*y\n\
         u(t+1)=(0.4+r)*(cos(2)*u-sin(2)*v)\n\
         v(t+1)=(0.4+r)*(sin(2)*u+cos(2)*v)\n\
         w(t+1)=-(0.55+r)*w+w^3\n\
         done\n";
    let got = run(src, 0.1, 0.1);
    let labels: Vec<&str> = got.iter().map(|s| s.0.as_str()).collect();
    assert_eq!(labels, ["PD", "NS"], "{got:?}");
    assert!((got[0].1 - 0.45).abs() < 1e-8, "{got:?}");
    assert!((got[1].1 - 0.6).abs() < 1e-8, "{got:?}");
}
