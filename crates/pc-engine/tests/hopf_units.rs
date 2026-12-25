//! The zeros of psi_H in slow and fast units of time and beside double zero eigenvalues
//! (SPEC section 5): a Hopf point keeps its label in every unit, rounding noise is no Hopf
//! point, and two zero eigenvalues at once are told and not called a neutral saddle.

use pc_engine::{Branch, EpSetup, Evaluator, ModelEval, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// A branch in `al` from `al = -1` at `u0` to a bound of [-1, 1].
fn equilibria(src: &str, u0: &[f64]) -> Branch {
    let mut m = model(src);
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax: 0.1,
        max_steps: 500,
        ..Options::default()
    };
    continue_ep(
        &mut *m,
        &EpSetup::new(0, vec![-1.0], u0.to_vec()),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn labels(b: &Branch) -> Vec<&str> {
    b.specials.iter().map(|s| s.label.as_str()).collect()
}

/// Two states `(u, v) = S z` of the planar system `z' = k f(z)`.
#[derive(Clone, Copy)]
struct Mix([[f64; 2]; 2]);

const NOT_MIXED: Mix = Mix([[1.0, 0.0], [0.0, 1.0]]);
const MIXES: [Mix; 4] = [
    NOT_MIXED,
    Mix([[1.0, 0.7], [-0.4, 1.3]]),
    Mix([[0.3, -1.9], [1.1, 0.8]]),
    Mix([[5.0, 3.0], [-2.0, 0.25]]),
];

impl Mix {
    /// The model of `f`, written in the names z1 and z2.
    fn source(self, k: f64, f: &str, g: &str) -> String {
        let [[a, b], [c, d]] = self.0;
        let det = a * d - b * c;
        let z1 = format!("((({d:e})*u+({:e})*v)/({det:e}))", -b);
        let z2 = format!("((({:e})*u+({a:e})*v)/({det:e}))", -c);
        let f = f.replace("z1", &z1).replace("z2", &z2);
        let g = g.replace("z1", &z1).replace("z2", &z2);
        format!(
            "par al=-1\nu'={k:e}*(({a:e})*({f})+({b:e})*({g}))\n\
             v'={k:e}*(({c:e})*({f})+({d:e})*({g}))\ndone\n"
        )
    }

    fn state(self, z: [f64; 2]) -> [f64; 2] {
        let [[a, b], [c, d]] = self.0;
        [a * z[0] + b * z[1], c * z[0] + d * z[1]]
    }
}

const UNITS: [f64; 9] = [1e-12, 1e-10, 1e-9, 1e-8, 1e-6, 1.0, 1e6, 1e9, 1e12];

/// The one Hopf point at `al = 0` with the frequency `omega` and the coefficient `l1`.
fn one_hopf(b: &Branch, omega: f64, what: &str) {
    assert_eq!(labels(b), ["H"], "{what}: {:?}", b.warnings);
    let h = &b.specials[0];
    assert!(h.point.alpha.abs() < 1e-6, "{what}: {}", h.point.alpha);
    let w = h.extras.omega.unwrap_or(f64::NAN);
    assert!((w / omega - 1.0).abs() < 1e-6, "{what}: omega {w:e}");
}

#[test]
fn the_unit_of_time_does_not_decide_the_hopf_label() {
    let f = "al*z1-z2-z1*(z1^2+z2^2)";
    let g = "z1+al*z2-z2*(z1^2+z2^2)";
    for k in UNITS {
        let b = equilibria(&NOT_MIXED.source(k, f, g), &[0.0, 0.0]);
        one_hopf(&b, k, &format!("k = {k:e}"));
        let l1 = b.specials[0].extras.coefficient.unwrap_or(f64::NAN);
        assert!((l1 + 2.0).abs() < 1e-6, "k = {k:e}: l1 {l1}");
    }
    for mix in MIXES {
        for k in [1e-9, 1.0, 1e9] {
            let b = equilibria(&mix.source(k, f, g), &[0.0, 0.0]);
            one_hopf(&b, k, &format!("k = {k:e}, mixed"));
        }
    }
}

#[test]
fn a_slow_pair_beside_a_faster_mode_is_a_hopf_point() {
    for slow in [1e-9, 1e-11] {
        let src = format!(
            "par al=-1\nx'=al*x-{slow:e}*y-x*(x^2+y^2)\ny'={slow:e}*x+al*y-y*(x^2+y^2)\n\
             z'=-z\ndone\n"
        );
        let b = equilibria(&src, &[0.0, 0.0, 0.0]);
        one_hopf(&b, slow, &format!("omega = {slow:e}"));
    }
}

/// `z1' = z2`, `z2' = al + z1^2 - z1 z2` turns at its Bogdanov-Takens point at `al = 0`. The
/// trace of its Jacobian is zero nowhere else, so it has no Hopf point. In faster units than
/// these the noise pair passes the floor of 1e-8, which this test does not cover.
#[test]
fn noise_at_a_bogdanov_takens_point_is_no_hopf_point() {
    for mix in MIXES {
        for k in [1e-12, 1e-9, 1e-6, 1e-3, 1.0] {
            for x0 in [1.0, -1.0] {
                let src = mix.source(k, "z2", "al+z1^2-z1*z2");
                let b = equilibria(&src, &mix.state([x0, 0.0]));
                assert!(
                    !labels(&b).contains(&"H"),
                    "k = {k:e}, x = {x0}: {:?} {:?}",
                    b.specials,
                    b.warnings
                );
                assert_eq!(told_of_two_zeros(&b), 0, "k = {k:e}: {:?}", b.warnings);
            }
        }
    }
}

/// A real pair `+-k` stays a neutral saddle: `z2' = al + z1 + z1^2 - z1 z2` at `al = 0`.
#[test]
fn a_neutral_saddle_stays_one_in_every_unit_of_time() {
    for k in UNITS {
        let src = NOT_MIXED.source(k, "z2", "al+z1+z1^2-z1*z2");
        let z = 0.5 * (-1.0 + 5.0_f64.sqrt());
        let b = equilibria(&src, &[z, 0.0]);
        assert!(labels(&b).contains(&"NSA"), "k = {k:e}: {:?}", b.specials);
        assert!(!labels(&b).contains(&"H"), "k = {k:e}: {:?}", b.specials);
    }
}

/// Centres and conservative models raise no H in any unit of time.
#[test]
fn centres_have_no_hopf_point_in_any_unit_of_time() {
    for k in UNITS {
        let lotka = format!("par al=-1\nx'={k:e}*x*(al+2-y)\ny'={k:e}*y*(x-1)\ndone\n");
        let pendulum = format!("par al=-1\nx'={k:e}*y\ny'={k:e}*(al/2-sin(x))\ndone\n");
        for (src, u0) in [
            (lotka, [1.0, 1.0]),
            (pendulum, [-std::f64::consts::FRAC_PI_6, 0.0]),
        ] {
            let b = equilibria(&src, &u0);
            assert!(!labels(&b).contains(&"H"), "k = {k:e}: {:?}", b.specials);
        }
    }
}

/// The same at a Bogdanov-Takens point away from the origin, with states in units 1e6 apart
/// and beside a third mode.
#[test]
fn noise_at_a_shifted_or_badly_scaled_bogdanov_takens_point_is_no_hopf_point() {
    for k in [1e-12, 1e-9, 1e-6, 1e-3, 1.0] {
        let shifted =
            format!("par al=-1\nx'={k:e}*y\ny'={k:e}*((al-0.1/3)+(x-0.7)^2-(x-0.7)*y)\ndone\n");
        let units = format!("par al=-1\nx'={k:e}*y/1e6\ny'={k:e}*1e6*(al+x^2-x*y/1e6)\ndone\n");
        let third = format!("par al=-1\nx'={k:e}*y\ny'={k:e}*(al+x^2-x*y)\nw'=-{k:e}*w\ndone\n");
        for (src, u0) in [
            (shifted, vec![0.7 + 31f64.sqrt() / 30f64.sqrt(), 0.0]),
            (units, vec![1.0, 0.0]),
            (third, vec![1.0, 0.0, 0.0]),
        ] {
            let b = equilibria(&src, &u0);
            assert!(!labels(&b).contains(&"H"), "k = {k:e}: {:?}", b.specials);
        }
    }
}

/// `z2' = al - w^2 z1 + z1^2 - z1 z2` has a Hopf point at `al = 0` with the frequency `w`,
/// `w^2 / 2` from its Bogdanov-Takens point: one end of the step has no pair, and it stays H.
#[test]
fn a_hopf_point_close_to_a_bogdanov_takens_point_keeps_its_label() {
    for omega in [1e-7, 1e-6] {
        for k in [1.0, 1e3, 1e6, 1e9] {
            let src = format!(
                "par al=-1\nx'={k:e}*y\ny'={k:e}*(al-{:e}*x+x^2-x*y)\ndone\n",
                omega * omega
            );
            let b = equilibria(&src, &[1.0, 0.0]);
            let h: Vec<_> = b.specials.iter().filter(|s| s.label == "H").collect();
            assert_eq!(h.len(), 1, "k = {k:e}, omega = {omega:e}: {:?}", b.specials);
            let w = h[0].extras.omega.unwrap_or(f64::NAN);
            assert!((w / (k * omega) - 1.0).abs() < 1e-3, "omega {w:e}");
        }
    }
}

fn told_of_two_zeros(b: &Branch) -> usize {
    b.warnings
        .iter()
        .filter(|w| w.contains("two eigenvalues are zero at once"))
        .count()
}

#[test]
fn two_uncoupled_pitchforks_are_told_and_not_called_a_neutral_saddle() {
    for k in [1e-9, 1.0, 1e9] {
        for (f, g) in [("al*z1-z1^3", "al*z2-z2^3"), ("al*z1-z1^3", "2*al*z2-z2^3")] {
            for mix in MIXES {
                let b = equilibria(&mix.source(k, f, g), &[0.0, 0.0]);
                assert!(
                    !labels(&b).contains(&"NSA") && !labels(&b).contains(&"H"),
                    "k = {k:e}: {:?}",
                    b.specials
                );
                assert_eq!(told_of_two_zeros(&b), 1, "k = {k:e}: {:?}", b.warnings);
            }
        }
    }
}

/// Three identical cells in a ring: the eigenvalues at 0 are `al` and twice `al - 0.3`.
#[test]
fn a_ring_of_identical_cells_is_told_of_its_double_zero() {
    for k in [1e-9, 1.0, 1e9] {
        let cell =
            |x: &str, a: &str, b: &str| format!("{x}'={k:e}*(al*{x}-{x}^3+0.1*({a}+{b}-2*{x}))\n");
        let src = format!(
            "par al=-1\n{}{}{}done\n",
            cell("x", "y", "z"),
            cell("y", "x", "z"),
            cell("z", "x", "y")
        );
        let b = equilibria(&src, &[0.0, 0.0, 0.0]);
        assert!(!labels(&b).contains(&"H"), "k = {k:e}: {:?}", b.specials);
        for s in &b.specials {
            assert!(
                s.label != "NSA" || (s.point.alpha - 0.3).abs() > 0.01,
                "k = {k:e}: NSA at {}",
                s.point.alpha
            );
        }
        assert_eq!(told_of_two_zeros(&b), 1, "k = {k:e}: {:?}", b.warnings);
    }
}

/// The same beside a fast mode, which sets the size of the Jacobian.
#[test]
fn a_fast_mode_does_not_hide_the_two_zeros_or_make_them_of_a_jordan_block() {
    let src = "par al=-1\nx'=al*x-x^3\ny'=al*y-y^3\nw'=-1e9*w\ndone\n";
    let b = equilibria(src, &[0.0, 0.0, 0.0]);
    assert_eq!(
        told_of_two_zeros(&b),
        1,
        "{:?} {:?}",
        b.specials,
        b.warnings
    );
    let src = "par al=-1\nx'=y\ny'=al+x^2-x*y\nw'=-1e9*w\ndone\n";
    let b = equilibria(src, &[1.0, 0.0, 0.0]);
    assert_eq!(
        told_of_two_zeros(&b),
        0,
        "{:?} {:?}",
        b.specials,
        b.warnings
    );
}

/// One Jordan block with a coupling far below the other entries, or far above, is not two
/// independent zeros.
#[test]
fn a_badly_scaled_bogdanov_takens_point_is_not_told_of_two_zeros() {
    for k in [1e-9, 1.0, 1e9] {
        for (f, g, u0) in [
            ("1e-9*y", "al+x^2-x*y", vec![1.0, 0.0]),
            ("y/1e6", "1e6*(al+x^2-x*y/1e6)", vec![1.0, 0.0]),
            ("1e6*y", "(al+x^2-x*y*1e6)/1e6", vec![1.0, 0.0]),
            (
                "y",
                "(al-0.1/3)+(x-0.7)^2-(x-0.7)*y",
                vec![0.7 + 31f64.sqrt() / 30f64.sqrt(), 0.0],
            ),
        ] {
            let src = format!("par al=-1\nx'={k:e}*({f})\ny'={k:e}*({g})\ndone\n");
            let b = equilibria(&src, &u0);
            assert_eq!(told_of_two_zeros(&b), 0, "k = {k:e}, {f}: {:?}", b.warnings);
        }
    }
}

/// A pair `+-i w` with `w` far below the size of the step is still one pair, not two zero
/// eigenvalues: in a wide parameter window, and beside a faster mode with long steps.
#[test]
fn a_slow_hopf_point_is_not_told_of_two_zeros() {
    for (w, third, half, hmax, h0) in [
        (1e-11, "z'=-z\n", 1.0, 0.3, 0.01),
        (5e-8, "", 100.0, 10.0, 7.0),
    ] {
        let src = format!(
            "par al=-{half}\nx'=al*x-{w:e}*y-x*(x^2+y^2)\ny'={w:e}*x+al*y-y*(x^2+y^2)\n{third}done\n"
        );
        let mut m = model(&src);
        let opts = Options {
            bounds: (-1.05 * half, 1.05 * half),
            hmax,
            h0,
            ..Options::default()
        };
        let u0 = vec![0.0; if third.is_empty() { 2 } else { 3 }];
        let b = continue_ep(
            &mut *m,
            &EpSetup::new(0, vec![-half], u0),
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap();
        one_hopf(&b, w, &format!("omega = {w:e}"));
        assert_eq!(told_of_two_zeros(&b), 0, "omega = {w:e}: {:?}", b.warnings);
    }
}

/// At a zero-Hopf point the Jacobian is singular for the zero eigenvalue, not for the pair.
#[test]
fn a_zero_hopf_point_keeps_the_label_h_in_every_unit_of_time() {
    for k in UNITS {
        let src = format!(
            "par al=-1\nx'={k:e}*(al*x-0.3*y-x*(x^2+y^2))\ny'={k:e}*(0.3*x+al*y-y*(x^2+y^2))\n\
             z'={k:e}*(al*z-z^3)\ndone\n"
        );
        let b = equilibria(&src, &[0.0, 0.0, 0.0]);
        let found = labels(&b);
        assert!(found.contains(&"H"), "k = {k:e}: {found:?}");
        assert!(!found.contains(&"NSA"), "k = {k:e}: {found:?}");
    }
}
