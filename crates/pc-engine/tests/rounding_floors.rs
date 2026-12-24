//! Tests that are rounding noise make no labels and no coefficients, and tests that are truly
//! small keep them (SPEC sections 6, 8v and 8x). Every floor has a model where the
//! coefficient is zero by symmetry next to one where it is small and not zero, with the
//! states measured in units of 1e-4, 1 and 1e4.

mod common;

use pc_engine::{
    Branch, CurveSetup, Evaluator, ModelEval, Options, SpecialPoint, build, continue_hopf_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const SIZES: [f64; 3] = [1e-4, 1.0, 1e4];
const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

fn model(src: &str, ev: &Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, ev.clone()).expect("builds")
}

#[derive(Clone, Copy)]
enum Curve {
    Hopf,
}

/// Both directions of the curve through `setup`, with the second parameter in `bounds`.
fn both_directions(
    curve: Curve,
    src: &str,
    ev: &Evaluator,
    setup: &CurveSetup,
    opts: &Options,
) -> Vec<Branch> {
    let follow = match curve {
        Curve::Hopf => continue_hopf_curve,
    };
    [1.0, -1.0]
        .iter()
        .map(|&direction| {
            let mut m = model(src, ev);
            let opts = Options {
                direction,
                ..opts.clone()
            };
            let b = follow(
                m.as_mut(),
                setup,
                &opts,
                &AtomicBool::new(false),
                &mut |_| {},
            )
            .unwrap_or_else(|e| panic!("{ev:?} direction {direction}: {e}"));
            assert!(
                b.points.len() > 5,
                "{ev:?} direction {direction}: {} points, {:?}, {:?}",
                b.points.len(),
                b.stop,
                b.warnings
            );
            b
        })
        .collect()
}

fn options(bounds: (f64, f64), hmax: f64, max_steps: usize) -> Options {
    Options {
        bounds,
        hmax,
        max_steps,
        ..Options::default()
    }
}

fn specials<'a>(runs: &'a [Branch], label: &str) -> Vec<&'a SpecialPoint> {
    runs.iter()
        .flat_map(|b| &b.specials)
        .filter(|s| s.label == label)
        .collect()
}

/// Lotka-Volterra with harvesting, `h = 0`: a line of centers, so `l1 = 0` on the whole
/// Hopf curve, while its terms are not zero.
const LOTKA: &str = "par a=1.1, b=0.4, c=0.4, d=0.1, h=0, s=1\n\
    x'=a*x-b*x*y/s-h*x^2/s\ny'=-c*y+d*x*y/s\ndone\n";

/// `z' = i w z + z^2` in sheared coordinates, a holomorphic field: every term of `l1` is zero.
/// `del` adds `del (w - 3/2) z |z|^2`, whose `l1` changes sign at `w = 3/2`.
const HOLOMORPHIC: &str = "par mu=0, w=1.1, del=0, s=1\n\
    ex=x/s-0.5*y/s-2\ney=y/s-3\nr2=ex^2+ey^2\n\
    fx=mu*ex-w*ey+ex^2-ey^2+del*(w-1.5)*ex*r2\nfy=w*ex+mu*ey+2*ex*ey+del*(w-1.5)*ey*r2\n\
    x'=s*(fx+0.5*fy)\ny'=s*fy\ndone\n";

/// A linear rotation pair beside a nonlinear third state, mixed by a change of variables:
/// the second derivative is zero on the plane of the pair, so `l1 = 0`.
const LINEAR_PAIR: &str = "par mu=0, w=1.1, s=1\n\
    ex=0.9*a/s+0.2*b/s-0.3*c/s\ney=-0.1*a/s+1.1*b/s+0.2*c/s\nez=0.25*a/s-0.2*b/s+0.95*c/s\n\
    fx=mu*ex-w*ey\nfy=w*ex+mu*ey\nfz=-ez+0.7*ez^2\n\
    a'=s*(1.0027726432532347*fx-0.12014787430683918*fy+0.34195933456561922*fz)\n\
    b'=s*(0.13401109057301294*fx+0.85951940850277253*fy-0.13863216266173753*fz)\n\
    c'=s*(-0.23567467652495377*fx+0.21256931608133089*fy+0.93345656192236592*fz)\ndone\n";

#[test]
fn a_first_lyapunov_coefficient_of_rounding_noise_gives_no_gh() {
    for ev in &BOTH {
        for s in SIZES {
            let what = format!("{ev:?} s = {s}");
            let lotka = CurveSetup::new(
                [4, 0],
                vec![1.1, 0.4, 0.4, 0.1, 0.0, s],
                vec![4.0 * s, 2.75 * s],
            );
            let holo = CurveSetup::new([1, 0], vec![0.0, 1.1, 0.0, s], vec![3.5 * s, 3.0 * s]);
            // The equilibrium X = Y = 0: x/s - y/(2s) = 2, y/s = 3.
            let linear = CurveSetup::new([1, 0], vec![0.0, 1.1, s], vec![0.0; 3]);
            let wide = options((-10.0, 10.0), 0.05, 60);
            for (name, src, setup, opts) in [
                ("lotka", LOTKA, &lotka, options((-10.0, 10.0), 1.0, 200)),
                ("holomorphic", HOLOMORPHIC, &holo, wide.clone()),
                ("linear pair", LINEAR_PAIR, &linear, wide),
            ] {
                let runs = both_directions(Curve::Hopf, src, ev, setup, &opts);
                let gh = specials(&runs, "GH");
                assert!(
                    gh.is_empty(),
                    "{what} {name}: {} GH labels, first at {:?}",
                    gh.len(),
                    gh.first().map(|s| (s.point.alpha, s.extras.coefficient))
                );
            }
        }
    }
}

#[test]
fn a_small_first_lyapunov_coefficient_keeps_its_gh() {
    for ev in &BOTH {
        for s in SIZES {
            for del in [1e-2, 1e-7] {
                let setup = CurveSetup::new([1, 0], vec![0.0, 1.1, del, s], vec![3.5 * s, 3.0 * s]);
                let opts = options((-10.0, 10.0), 0.05, 60);
                let runs = both_directions(Curve::Hopf, HOLOMORPHIC, ev, &setup, &opts);
                let gh = specials(&runs, "GH");
                let at: Vec<f64> = gh.iter().map(|s| s.point.u[2]).collect();
                assert!(
                    gh.len() == 1 && (at[0] - 1.5).abs() < 1e-6,
                    "{ev:?} s = {s} del = {del}: GH at w = {at:?}"
                );
            }
        }
    }
}
