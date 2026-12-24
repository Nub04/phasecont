//! A normal form coefficient has a pole where another eigenvalue meets one that its formula
//! inverts at. A point there has no coefficient, and a warning says why (SPEC section 6).

use pc_engine::{
    Branch, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, SpecialPoint, build, continue_ep,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The branch in the first parameter from `u0`, towards smaller values.
fn run(src: &str, map: bool, params: &[f64], u0: &[f64], hmax: f64, lo: f64) -> Branch {
    let mut m = model(src);
    let setup = EpSetup::new(0, params.to_vec(), u0.to_vec());
    let opts = Options {
        direction: -1.0,
        hmax,
        bounds: (lo, 1.3),
        max_steps: 500,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    if map {
        let mut g = MapAsRoot::new(m.as_mut());
        continue_ep(&mut g, &setup, &opts, &cancel, &mut |_| {}).expect("runs")
    } else {
        continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).expect("runs")
    }
}

fn only<'a>(b: &'a Branch, label: &str) -> &'a SpecialPoint {
    let mut of = b.specials.iter().filter(|s| s.label == label);
    let first = of.next().unwrap_or_else(|| panic!("a {label} point"));
    assert!(of.next().is_none(), "one {label} point");
    first
}

/// The Rossler system with a = b has its Hopf point on the fold of its equilibria. Before,
/// l1 came out as 1e11 there with a sign that depended on the step length.
#[test]
fn a_hopf_point_with_a_zero_eigenvalue_has_no_coefficient() {
    let src = "par c=1.2, a=0.2, b=0.2\nx'=-y-z\ny'=x+a*y\nz'=b+z*(x-c)\ndone\n";
    for hmax in [0.02, 0.03, 0.04, 0.05, 0.1] {
        let b = run(src, false, &[1.2, 0.2, 0.2], &[0.04, -0.2, 0.2], hmax, 0.1);
        let h = only(&b, "H");
        assert!((h.point.alpha - 0.4).abs() < 1e-9, "{}", h.point.alpha);
        assert_eq!(h.extras.coefficient, None, "hmax {hmax}");
        assert!(only(&b, "LP").extras.coefficient.is_some());
        assert_eq!(b.warnings.len(), 1, "{:?}", b.warnings);
        let w = &b.warnings[0];
        assert!(
            w.contains("the first Lyapunov coefficient l1 of the H point"),
            "{w}"
        );
        assert!(
            w.contains("zero eigenvalue") && !w.contains("singular matrix"),
            "{w}"
        );
    }
}

/// The planar Hopf normal form with al (x, y), l1 = -2, and `rest` beside it.
fn planar(rest: &str) -> String {
    format!(
        "par al=0.3\nx'=al*x-y-x*(x^2+y^2)\ny'=x+al*y-y*(x^2+y^2)\n{rest}\ndone\n",
        rest = rest.trim()
    )
}

#[test]
fn an_eigenvalue_at_twice_the_frequency_leaves_no_coefficient() {
    let src = planar("u'=-2*v+x^2\nv'=2*u");
    let b = run(&src, false, &[0.3], &[0.0; 4], 0.05, -0.3);
    assert_eq!(only(&b, "H").extras.coefficient, None);
    assert!(
        b.warnings.iter().any(|w| w.contains("twice the frequency")),
        "{:?}",
        b.warnings
    );
}

/// A slow eigenvalue beside the pair is not on the pole: the value stands.
#[test]
fn a_slow_eigenvalue_keeps_the_coefficient() {
    let alone = run(&planar(""), false, &[0.3], &[0.0; 2], 0.05, -0.3);
    let l1 = only(&alone, "H").extras.coefficient.expect("l1");
    for rate in ["1e-3", "1e-6"] {
        let src = planar(&format!("z'=-{rate}*z"));
        let b = run(&src, false, &[0.3], &[0.0; 3], 0.05, -0.3);
        let got = only(&b, "H").extras.coefficient.expect("l1");
        assert!((got - l1).abs() < 1e-9 * l1.abs(), "{rate}: {got} {l1}");
    }
}

/// The same for a second pair of a map at twice the angle of the critical one.
#[test]
fn a_map_pair_at_twice_the_angle_leaves_no_coefficient() {
    let src = "par al=0.25\nx(t+1)=(1+al)*(cos(1.1)*x-sin(1.1)*y)-x*(x^2+y^2)\n\
               y(t+1)=(1+al)*(sin(1.1)*x+cos(1.1)*y)-y*(x^2+y^2)\n\
               u(t+1)=cos(2.2)*u-sin(2.2)*v+x^2\nv(t+1)=sin(2.2)*u+cos(2.2)*v\ndone\n";
    let b = run(src, true, &[0.25], &[0.0; 4], 0.05, -0.3);
    let ns = b.specials.iter().find(|s| s.label == "NS").expect("NS");
    assert!(ns.point.alpha.abs() < 1e-9, "{}", ns.point.alpha);
    assert_eq!(ns.extras.coefficient, None);
    assert!(
        b.warnings.iter().any(|w| w.contains("twice the angle")),
        "{:?}",
        b.warnings
    );
}

/// The same for the points of a map: a multiplier 1 beside -1 or beside the pair.
#[test]
fn a_map_point_with_a_multiplier_one_names_it() {
    let flip = "par al=0.25\nx(t+1)=x+al-x^2+y^2\ny(t+1)=-(1+al)*y+x*y\ndone\n";
    let turn = "par al=0.25\nx(t+1)=x+al-x^2+y^2+z^2\n\
                y(t+1)=(1-x)*(cos(1.1)*y-sin(1.1)*z)\n\
                z(t+1)=(1-x)*(sin(1.1)*y+cos(1.1)*z)\ndone\n";
    for (src, label, u0) in [
        (flip, "PD", &[0.5, 0.0][..]),
        (turn, "NS", &[0.5, 0.0, 0.0]),
    ] {
        let b = run(src, true, &[0.25], u0, 0.05, -1.0);
        assert_eq!(only(&b, label).extras.coefficient, None);
        assert!(
            b.warnings
                .iter()
                .any(|w| w.starts_with(&format!("{label} point at alpha"))
                    && w.contains("a multiplier 1 beside")
                    && !w.contains("singular matrix")),
            "{:?}",
            b.warnings
        );
    }
}

/// A second multiplier -1 with no eigenvector of its own beside the flip (a 1:2 resonance):
/// `p^T q` is rounding noise there, and `b` came out near 1e11 with a sign that depended on
/// the step length. The linear part is a Jordan block in the coordinates
/// w1 = 1.21 z1 - 0.3 z2, w2 = z2 - 0.7 z1, so that no entry is exact.
#[test]
fn a_flip_beside_a_second_multiplier_minus_one_has_no_coefficient() {
    let w1 = "(1.21*z1-0.3*z2)";
    let w2 = "(z2-0.7*z1)";
    let f1 = format!("(-(1+al)*{w1}+0.7*{w2}+{w1}^2+0.3*{w1}*{w2})");
    let f2 = format!("(-{w2}+{w1}^2+{w1}*{w2}+0.9*{w1}^3)");
    let src = format!("par al=0.25\nz1(t+1)={f1}+0.3*{f2}\nz2(t+1)=0.7*{f1}+1.21*{f2}\ndone\n");
    let mut seen = 0;
    for hmax in [0.047, 0.03, 0.011] {
        let b = run(&src, true, &[0.25], &[0.0; 2], hmax, -0.3);
        for s in b.specials.iter().filter(|s| s.label == "PD") {
            seen += 1;
            assert_eq!(s.extras.coefficient, None, "hmax {hmax}");
        }
    }
    assert!(seen > 0, "no PD point");
}
