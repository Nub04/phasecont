//! Coefficients of zero-Hopf and Hopf-Hopf points that are made of rounding (SPEC sections 8i
//! and 8j-2): one that has cancelled out is read as 0, one that only the rounding of the point
//! or of the null vectors can make is named in a warning, and small true ones stay.

use pc_engine::{DdeHopfHopf, DdeZeroHopf, Evaluator, build_dde, dde_hopf_hopf, dde_zero_hopf};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;

fn model(src: &str) -> pc_engine::DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// `1 + pi^2 / 4`, which divides the coefficients of the Hopf pair of `-w delay(y, pi/(2w))`.
const K: f64 = 1.0 + PI * PI / 4.0;

fn zh(src: &str, x: f64, omega: f64) -> DdeZeroHopf {
    dde_zero_hopf(&mut model(src), &[x, 0.0], &[], omega).expect("coefficients")
}

/// `x' = w (c2 X^2 + c3 X^3 + c11 y^2)`, `y' = w (-y(t - T) + X y)` with `X = x - 0.3` and
/// `T = pi / (2 w)`: `g200 = w c2`, `g011 = 2 w c11`, `Re g110 = w / K`.
fn zh_axis(c2: &str, c3: &str, c11: &str, w: f64) -> String {
    let t = PI / (2.0 * w);
    format!(
        "x'={w}*(({c2})*(x-0.3)^2+({c3})*(x-0.3)^3+({c11})*y^2)\n\
         y'={w}*(-delay(y,{t})+(x-0.3)*y)\ndone\n"
    )
}

/// The same equations without `c3` and with `x0 = 0` in the coordinates `u = X + y/2`,
/// `v = y - 0.3 X`, so that no critical vector lies along an axis.
fn zh_mixed(c2: &str, c11: &str, w: f64) -> String {
    let t = PI / (2.0 * w);
    let (x, y) = ("((u-0.5*v)/1.15)", "((v+0.3*u)/1.15)");
    let fx = format!("{w}*(({c2})*{x}^2+({c11})*{y}^2)");
    let fy = format!("{w}*(-(delay(v,{t})+0.3*delay(u,{t}))/1.15+{x}*{y})");
    format!("u'={fx}+0.5*{fy}\nv'={fy}-0.3*{fx}\ndone\n")
}

/// The warning that starts with `name` and says `what`, if there is one.
fn said(words: &[String], name: &str, what: &str) -> bool {
    words
        .iter()
        .any(|w| w.starts_with(name) && w.contains(what))
}

const ZERO: &str = "as 0, being below 1e-10 of the terms added up";
const DOUBT: &str = "may be nothing but rounding";

// One term makes g200 here, so nothing cancels: the value stays and is named.
#[test]
fn a_g200_that_one_bit_of_the_point_makes_is_named() {
    let src = zh_axis("0", "-1", "1", 1.0);
    let exact = zh(&src, 0.3, 1.0);
    assert_eq!((exact.g200[0], exact.zeroed, exact.doubted), (0.0, 0, 0));
    assert_eq!((exact.theta, exact.e, exact.s), (None, None, 0));
    assert!(exact.rounding_warnings().is_empty());
    let off = zh(&src, 0.3f64.next_up(), 1.0);
    assert_ne!(off.g200[0], 0.0, "the test needs a remainder");
    assert_eq!((off.zeroed, off.doubted), (0, 1), "{:?}", off.g200);
    assert!(off.theta.is_some() && off.s != 0, "{:?}", off.theta);
    let words = off.rounding_warnings();
    assert!(said(&words, "g200 ", DOUBT), "{words:?}");
}

#[test]
fn a_g011_that_cancels_in_mixed_coordinates_is_no_value() {
    for w in [1e-3, 1.0, 1e3] {
        let r = zh(&zh_mixed("1", "0", w), 0.0, w);
        assert_eq!(
            (r.s, r.s_product, r.e),
            (0, 0.0, None),
            "w {w}: {:?}",
            r.g011
        );
        assert!(r.s_product.is_sign_positive(), "w {w}");
        let theta = r.theta.expect("theta");
        assert!((theta - 1.0 / K).abs() < 1e-9, "w {w}: {theta}");
        let words = r.rounding_warnings();
        assert!(said(&words, "g011 counts ", ZERO), "w {w}: {words:?}");
    }
}

#[test]
fn small_true_coefficients_keep_their_values() {
    for w in [1e-3, 1.0, 1e3] {
        for small in [1e-14, 1e-11, 1e-9, 1e-3] {
            let text = format!("{small}");
            let r = zh(&zh_axis(&text, "0", "-1", w), 0.3, w);
            let theta = r.theta.expect("theta");
            assert!(
                (theta * small * K - 1.0).abs() < 1e-7,
                "w {w} c2 {small}: {theta}"
            );
            assert_eq!(
                (r.zeroed, r.s, r.e.is_some()),
                (0, -1, true),
                "w {w} c2 {small}"
            );
            // Above what rounding of the point can make, nothing is said.
            if small >= 1e-11 {
                assert_eq!(r.doubted, 0, "w {w} c2 {small}");
            }
            let r = zh(&zh_axis("1", "0", &format!("-{small}"), w), 0.3, w);
            assert_eq!((r.zeroed, r.s), (0, -1), "w {w} c11 {small}");
        }
    }
}

fn hh(src: &str, states: usize, w1: f64, w2: f64) -> DdeHopfHopf {
    dde_hopf_hopf(&mut model(src), &vec![0.0; states], &[], w1, w2).expect("coefficients")
}

/// Two oscillators whose cross terms have no `g1011` and no `g1110` by hand: a term that
/// couples them acts only where the left null vector of the other one is zero.
fn oscillators(w1: f64, w2: f64) -> String {
    format!(
        "x1'=-{w1}*x2+x3^3-x1^3\nx2'={w1}*x1\nx3'=-{w2}*x4-x3^3\nx4'={w2}*x3+x1*x3^2\n\
         w'=-2*w-delay(w,1)\ndone\n"
    )
}

// What makes the cross terms is the rounding of a null vector times one term. Where nothing
// cancels they stay as computed and are named; where something does they count as 0.
#[test]
fn cross_terms_that_are_rounding_are_named() {
    for (w1, w2) in [(3.0, 1.0), (1.7, 1.0), (1700.0, 1000.0)] {
        let r = hh(&oscillators(w1, w2), 5, w1, w2);
        let words = r.rounding_warnings();
        for (bit, value, name) in [(2, r.g1011[0], "g1011"), (4, r.g1110[0], "g1110")] {
            let named = words.iter().any(|w| w.contains(name));
            let flagged = (r.zeroed | r.doubted) & bit != 0;
            assert_eq!(flagged, value != 0.0, "{w1} {w2} {name}: {value:e}");
            assert_eq!(named, value != 0.0, "{w1} {w2} {name}: {words:?}");
        }
        assert_eq!((r.zeroed | r.doubted) & 0b1001, 0, "{w1} {w2}");
        assert_eq!(
            r.case.is_none(),
            r.zeroed != 0 || r.g1011[0] * r.g1110[0] == 0.0
        );
    }
}

/// `x' = w1 (-x(t - T1) + a x^3 + b x y^2)`, `y' = w2 (-y(t - T2) + c y x^2 + d y^3)` in the
/// coordinates of [`zh_mixed`]; `abcd` are the four factors.
fn hh_mixed(w1: f64, w2: f64, abcd: [f64; 4]) -> String {
    let [a, b, c, d] = abcd;
    let (t1, t2) = (PI / (2.0 * w1), PI / (2.0 * w2));
    let (x, y) = ("((u-0.5*v)/1.15)", "((v+0.3*u)/1.15)");
    let fx = format!("{w1}*(-(delay(u,{t1})-0.5*delay(v,{t1}))/1.15+({a})*{x}^3+({b})*{x}*{y}^2)");
    let fy = format!("{w2}*(-(delay(v,{t2})+0.3*delay(u,{t2}))/1.15+({c})*{y}*{x}^2+({d})*{y}^3)");
    format!("u'={fx}+0.5*{fy}\nv'={fy}-0.3*{fx}\ndone\n")
}

// A coefficient that is 0 by hand is never passed off as a value: it counts as 0, or a
// warning names it. A full set of four is neither.
#[test]
fn a_zero_coefficient_in_mixed_coordinates_is_read_as_0_or_named() {
    let names = ["g2100", "g1011", "g1110", "g0021"];
    for w in [1e-3, 1.0, 1e3] {
        let w1 = 1.7 * w;
        let full = [-1.0, -2.0, -0.5, -1.5];
        let r = hh(&hh_mixed(w1, w, full), 2, w1, w);
        assert_eq!((r.zeroed, r.doubted), (0, 0), "w {w}");
        assert!(r.case.is_some(), "w {w}");
        for gone in 0..4 {
            let mut abcd = full;
            abcd[gone] = 0.0;
            let r = hh(&hh_mixed(w1, w, abcd), 2, w1, w);
            let value = [r.g2100, r.g1011, r.g1110, r.g0021][gone][0];
            let bit = 1 << gone;
            assert!(
                value == 0.0 || (r.zeroed | r.doubted) & bit != 0,
                "w {w}, factor {gone}: {value:e}"
            );
            if value != 0.0 {
                let words = r.rounding_warnings();
                assert!(
                    words.iter().any(|x| x.contains(names[gone])),
                    "w {w}, factor {gone}: {words:?}"
                );
            }
            // What counts as 0 names no case and is divided by nowhere.
            if value == 0.0 || r.zeroed & bit != 0 {
                assert_eq!(r.case, None, "w {w}, factor {gone}");
                assert_eq!(r.theta.is_none(), gone == 3, "w {w}, factor {gone}");
                assert_eq!(r.delta.is_none(), gone == 0, "w {w}, factor {gone}");
                if gone == 0 || gone == 3 {
                    assert_eq!((r.sign, r.product), (0, 0.0), "w {w}, factor {gone}");
                }
            }
        }
    }
}

// `Re g110` cancels here and `g200` is small, so `e` multiplies what is left of `g110` by about
// 1e10: a `g110` that counts as 0 does so in `e` too. Whether the cancellation leaves a
// remainder or gives exactly 0 depends on the last bits of the math library, so the test runs
// a few factors `k` of one term: all of them must be right, and some must leave a remainder.
#[test]
fn a_g110_that_counts_as_0_does_so_in_e() {
    let t = PI / 2.0;
    let (x, y) = ("((u-0.5*v)/1.15)", "((v+0.3*u)/1.15)");
    let mut remainders = 0;
    for k in [7.3, 7.1, 6.7, 3.3, 1.9, 0.9, 5.5, 2.2] {
        let fx = format!("(1e-9)*{x}^2+(-7)*{x}^3+(-1)*{y}^2+{k}*{x}*{y}+0.7*{x}*{y}^2");
        let fy = format!(
            "-(delay(v,{t})+0.3*delay(u,{t}))/1.15+0.4*{x}^2*{y}+0.3*{x}^3+0.2*{y}^3+0.9*{x}^2"
        );
        let src = format!("u'={fx}+0.5*({fy})\nv'={fy}-0.3*({fx})\ndone\n");
        let r = zh(&src, 0.0, 1.0);
        let left = r.g110[0] != 0.0;
        remainders += usize::from(left);
        let zeroed = if left { 0b010 } else { 0 };
        assert_eq!((r.zeroed, r.doubted), (zeroed, 0), "k {k}: {:?}", r.g110);
        assert_eq!(r.theta, Some(0.0), "k {k}");
        // e = Re[g210 + g110 (Re g021 / g011 - 3/2 g300 / g200 + g111 / (2 g011))
        //        - g021 g200 / g011] with g200 and g011 real and Re g110 = 0.
        assert_eq!((r.g200[1], r.g011[1]), (0.0, 0.0), "k {k}");
        let inner_im = -1.5 * r.g300[1] / r.g200[0] + r.g111[1] / (2.0 * r.g011[0]);
        let want = r.g210[0] - r.g110[1] * inner_im - r.g021[0] * r.g200[0] / r.g011[0];
        let e = r.e.expect("e");
        assert!((e - want).abs() <= 1e-12 * want.abs(), "k {k}: {e} {want}");
    }
    assert!(remainders > 0, "the test needs a remainder");
}
