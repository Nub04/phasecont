//! Special points that a step loses or invents: test functions that sit at zero for every
//! parameter value, ties, searches that stall and the first step after a switch.
//! Every expected value is a closed form of the model or was computed apart from the engine.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    Branch, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, Run, RunSpec, RunState, build,
    continue_ep,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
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

/// The branch of fixed points of a map from the origin in the first parameter.
fn map_branch(src: &str, r0: f64, o: &Options) -> Branch {
    let mut m = model(src);
    let n = m.n();
    let mut g = MapAsRoot::new(m.as_mut());
    let setup = EpSetup::new(0, vec![r0], vec![0.0; n]);
    continue_ep(&mut g, &setup, o, &AtomicBool::new(false), &mut |_| {}).unwrap()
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

/// The normal form of a Hopf point at al = 0 with frequency 1, then `block`.
fn hopf_and(block: &str) -> String {
    format!(
        "par al=-0.4\n\
         x'=al*x-y-x*(x*x+y*y)\n\
         y'=x+al*y-y*(x*x+y*y)\n\
         {block}\n\
         done\n"
    )
}

#[test]
fn a_hopf_point_is_found_beside_a_pair_that_always_sums_to_zero() {
    // Each block has two eigenvalues whose sum is zero for every al. The blocks do not
    // feed back into (x, y), so the only Hopf point is al = 0 with frequency 1.
    for (case, block) in [
        ("real pair", "u'=u\nv'=-v"),
        ("forcing oscillator", "u'=3*v\nv'=-3*u"),
        ("trace zero", "u'=v\nv'=u"),
        ("driven saddle", "u'=v+x\nv'=3*u"),
        ("driven centre", "u'=0.3*v+x\nv'=-0.3*u"),
        ("oscillator driven by the model", "u'=5*v+x\nv'=-5*u"),
    ] {
        let b = flow(&hopf_and(block), -0.4, None, &[], &opts(-0.5, 0.5));
        expect(&b, &[("H", 0.0)], 1e-8, case);
        let h = &b.specials[0];
        assert!(h.extras.refined, "{case}");
        assert!((h.extras.omega.unwrap() - 1.0).abs() < 1e-8, "{case}");
        // l1 of the normal form with cubic coefficient -1 is -2 / omega for an eigenvector
        // of length 1 in (x, y). A block that (x, y) drives shares that length.
        let l1 = h.extras.coefficient.unwrap();
        if block.contains("+x") {
            assert!(l1 < 0.0 && l1 > -2.0, "{case}: {l1}");
        } else {
            assert!((l1 + 2.0).abs() < 1e-6, "{case}: {l1}");
        }
    }
}

#[test]
fn two_frequencies_that_never_cross_give_no_hopf_point() {
    // Two masses and three springs without damping: the eigenvalues are +-i w1 and +-i w2
    // for every k > 0, since the stiffness matrix stays positive definite.
    let src = "par k=0.5\n\
         x1'=v1\n\
         v1'=-(k+0.3)*x1+0.3*x2\n\
         x2'=v2\n\
         v2'=0.3*x1-1.3*x2\n\
         done\n";
    let o = Options {
        hmax: 0.05,
        ..opts(0.5, 3.0)
    };
    let b = flow(src, 0.5, None, &[], &o);
    expect(&b, &[], 0.0, "two masses");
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

#[test]
fn a_zero_eigenvalue_for_every_parameter_gives_no_branch_point() {
    // y' has no linear term, so the Jacobian at the origin has a zero row for every a.
    let src = "par a=-2\n\
         x'=0.15*x+1.6*y-1.88*x*y-x*x*x+a*x\n\
         y'=-1.99*x*x+0.75*y*y-y*y*y\n\
         done\n";
    let u0 = [-5.6174159707393514e-11, -6.495137216167375e-11];
    let b = flow(src, -2.0, Some(&u0), &[], &opts(-2.0, 2.0));
    let bp: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "BP").collect();
    assert!(bp.is_empty(), "{bp:?}");
    let said = b
        .warnings
        .iter()
        .filter(|w| w.contains("the Jacobian stays singular"))
        .count();
    assert_eq!(said, 1, "{:?}", b.warnings);
}

#[test]
fn a_branch_point_stays_where_the_rows_differ_in_size_or_the_units_are_slow() {
    // x = 0 and x = mu - 1 cross at mu = 1.
    let stiff = "par mu=0\n\
         x'=(mu-1.0)*x-x^2\n\
         y'=-1e10*y\n\
         done\n";
    let slow = "par mu=0\n\
         x'=1e-12*((mu-1.0)*x-x^2)\n\
         y'=-1e-12*y\n\
         done\n";
    for (case, src) in [("stiff", stiff), ("slow", slow)] {
        let b = flow(src, 0.0, None, &[], &opts(-0.1, 2.0));
        let bp: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "BP").collect();
        assert!(
            bp.len() == 1 && (bp[0].1 - 1.0).abs() < 1e-6,
            "{case}: {bp:?}"
        );
    }
}

/// A rotation by 1 rad with modulus r / 1.5: its pair reaches the circle at r = 1.5.
const ROTATION: &str = "y(t+1)=(r/1.5)*(cos(1)*y-sin(1)*v)\nv(t+1)=(r/1.5)*(sin(1)*y+cos(1)*v)";

/// The labels and values of a map run with PD and NS kept.
fn flips_and_tori(b: &Branch) -> Vec<(String, f64)> {
    specials(b)
        .into_iter()
        .filter(|s| s.0 == "PD" || s.0 == "NS")
        .collect()
}

fn one(b: &Branch, label: &str, alpha: f64, case: &str) {
    let got = flips_and_tori(b);
    assert!(
        got.len() == 1 && got[0].0 == label && (got[0].1 - alpha).abs() < 1e-6,
        "{case}: {got:?}, want {label} at {alpha}; {:?}",
        b.warnings
    );
}

#[test]
fn a_flip_is_found_beside_a_multiplier_that_stays_at_minus_one() {
    // x = 0 of the logistic map has its multiplier at -1 where r = -1, and the other fixed
    // point 1 - 1/r at r = 3. The second block is -x for every r.
    let plain = "par r=2.5\n\
         z(t+1)=r*z*(1-z)\n\
         x(t+1)=-x\n\
         init z=0.6\n\
         done\n";
    // The same two blocks in the coordinates u = z + 2 x, v = z + 3 x.
    let mixed = "par r=2.5\n\
         z=3*u-2*v\n\
         x=v-u\n\
         u(t+1)=r*z*(1-z)-2*x\n\
         v(t+1)=r*z*(1-z)-3*x\n\
         init u=0.6, v=0.6\n\
         done\n";
    for (case, src, u0, hmax) in [
        ("plain", plain, [0.6, 0.0], 0.1),
        ("mixed, h 0.03", mixed, [0.6, 0.6], 0.03),
        ("mixed, h 0.05", mixed, [0.6, 0.6], 0.05),
        ("mixed, h 0.1", mixed, [0.6, 0.6], 0.1),
    ] {
        let mut m = model(src);
        let mut g = MapAsRoot::new(m.as_mut());
        let setup = EpSetup::new(0, vec![2.5], u0.to_vec());
        let o = Options {
            h0: hmax,
            hmax,
            ..opts(2.5, 3.5)
        };
        let b = continue_ep(&mut g, &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
        one(&b, "PD", 3.0, case);
    }
}

#[test]
fn a_torus_point_is_found_beside_a_pair_that_stays_on_the_circle() {
    // The delayed logistic map has its NS point at r = 2; multipliers of product 1 for
    // every r sit beside it.
    for (case, block) in [
        ("2 and 0.5", "p(t+1)=2*p\nq(t+1)=0.5*q"),
        ("3 and 1/3", "p(t+1)=3*p\nq(t+1)=q/3"),
        (
            "rotation by 1",
            "p(t+1)=cos(1)*p-sin(1)*q\nq(t+1)=sin(1)*p+cos(1)*q",
        ),
    ] {
        let src = format!(
            "par r=1.5\n\
             x(t+1)=r*x*(1-y)\n\
             y(t+1)=x\n\
             {block}\n\
             done\n"
        );
        let mut m = model(&src);
        let mut g = MapAsRoot::new(m.as_mut());
        let setup = EpSetup::new(0, vec![1.5], vec![1.0 / 3.0, 1.0 / 3.0, 0.0, 0.0]);
        let o = opts(1.5, 2.3);
        let b = continue_ep(&mut g, &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
        one(&b, "NS", 2.0, case);
    }
}

#[test]
fn a_torus_point_is_found_among_many_fast_states() {
    // x = 0 flips at r = 1 and the rotation pair crosses the circle at r = 1.5. The pair
    // product spans many orders of magnitude on one step.
    for (n, mu) in [(20usize, -0.9), (8, -0.7)] {
        let mut src = format!("par r=0.5\nx(t+1)=-r*x+x^3\n{ROTATION}\n");
        for k in 1..=n {
            src += &format!("z{k}(t+1)=({mu})*z{k}\n");
        }
        src += "done\n";
        let o = Options {
            h0: 0.1,
            hmax: 0.3,
            ..opts(0.0, 2.0)
        };
        let b = map_branch(&src, 0.5, &o);
        let case = format!("{n} states at {mu}");
        let got = flips_and_tori(&b);
        assert!(
            got.len() == 2
                && got[0].0 == "PD"
                && (got[0].1 - 1.0).abs() < 1e-6
                && got[1].0 == "NS"
                && (got[1].1 - 1.5).abs() < 1e-6,
            "{case}: {got:?}; {:?}",
            b.warnings
        );
    }
}

#[test]
fn the_first_step_after_a_switch_finds_the_next_flip() {
    // The 8-cycle of the logistic map is born at r = 3.544090359551923 and flips at
    // r = 3.5644072660954326 (Newton on F^8(x) = x with multiplier -1 in quadruple precision).
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=2.5\nx(t+1)=r*x*(1-x)\ninit x=0.6\ndone\n");
    let l = load(top, &mut map, &mut MapLoader::new());
    let setup = EpSetup::new(0, vec![3.544090359551923], vec![0.8840495454013579]);
    let mut spec = RunSpec::new(l.expanded, l.info, Evaluator::Jit, setup, opts(2.9, 3.6));
    spec.iterate = 8;
    spec.pd_start = true;
    let run = Run::start(spec);
    while run.poll().state == RunState::Running {
        std::thread::sleep(std::time::Duration::from_millis(2));
    }
    assert_eq!(run.poll().state, RunState::Done);
    let got: Vec<(String, f64)> = run
        .specials(0)
        .iter()
        .filter(|s| s.label == "PD")
        .map(|s| (s.label.clone(), s.point.alpha))
        .collect();
    assert!(
        got.len() == 1 && (got[0].1 - 3.564_407_266_095_433).abs() < 1e-7,
        "{got:?}"
    );
}

#[test]
fn a_start_on_a_flip_or_torus_point_of_a_map_does_not_report_it_again() {
    let cases = [
        (
            "par r=2.5\nx(t+1)=r*x*(1-x)\ndone\n",
            3.0,
            vec![2.0 / 3.0],
            3.3,
        ),
        (
            "par r=1.5\nx(t+1)=r*x*(1-y)\ny(t+1)=x\ndone\n",
            2.0,
            vec![0.5, 0.5],
            2.3,
        ),
    ];
    for (src, r0, u0, hi) in cases {
        let mut m = model(src);
        let mut g = MapAsRoot::new(m.as_mut());
        let mut setup = EpSetup::new(0, vec![r0], u0);
        setup.start_is_special = true;
        let o = opts(1.2, hi);
        let b = continue_ep(&mut g, &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
        assert!(b.points.len() > 3, "{r0}");
        assert!(flips_and_tori(&b).is_empty(), "{r0}: {:?}", specials(&b));
    }
}

#[test]
fn a_stalled_hopf_search_keeps_the_point_its_best_trial_leads_to() {
    // Hopf points at B = 0.657 and 0.683 and a neutral saddle at 0.764, all on one step.
    let src = "par B=0\n\
         x1'=16*(B-0.657)*x1-y1\n\
         y1'=x1+16*(B-0.657)*y1\n\
         x2'=20*(B-0.683)*x2-y2\n\
         y2'=x2+20*(B-0.683)*y2\n\
         r1'=(3+27*(B-0.764))*r1\n\
         s1'=(-3+27*(B-0.764))*s1\n\
         done\n";
    let o = Options {
        h0: 0.5,
        hmax: 0.5,
        max_steps: 100,
        ..opts(0.0, 1.2)
    };
    let b = flow(src, 0.0, None, &[], &o);
    let h: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "H").collect();
    assert!(h.iter().any(|s| (s.1 - 0.657).abs() < 1e-8), "{h:?}");
    assert!(
        h.iter()
            .all(|s| (s.1 - 0.657).abs() < 1e-8 || (s.1 - 0.683).abs() < 1e-8),
        "{h:?}"
    );
}

#[test]
fn a_stalled_hopf_search_on_a_chain_keeps_its_first_point() {
    // A chain of 30 Brusselator cells with a = 1, zero-flux ends, diffusion 0.05 and 0.4.
    // Mode k has mu = 2 - 2 cos(k pi / 30) and the Hopf point B = 2 + 0.45 mu.
    let n = 30;
    let mut src = String::from("par B=0.5, du=0.05, dv=0.4\n");
    for i in 1..=n {
        let (l, r) = (
            if i == 1 { i } else { i - 1 },
            if i == n { i } else { i + 1 },
        );
        src += &format!("x{i}'=1-(B+1)*x{i}+x{i}^2*y{i}+du*(x{l}-2*x{i}+x{r})\n");
        src += &format!("y{i}'=B*x{i}-x{i}^2*y{i}+dv*(y{l}-2*y{i}+y{r})\n");
    }
    src += "done\n";
    let u0: Vec<f64> = (0..n).flat_map(|_| [1.0, 0.5]).collect();
    let o = Options {
        hmax: 0.1,
        max_steps: 100,
        ..opts(0.5, 2.02)
    };
    let b = flow(&src, 0.5, Some(&u0), &[0.05, 0.4], &o);
    let h: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "H").collect();
    let exact = |k: usize| 2.0 + 0.45 * (2.0 - 2.0 * (k as f64 * PI / n as f64).cos());
    for k in [1, 2] {
        assert!(
            h.iter().any(|s| (s.1 - exact(k)).abs() < 1e-8),
            "mode {k}: {h:?}"
        );
    }
    assert!(
        h.iter()
            .all(|s| (0..3).any(|k| (s.1 - exact(k)).abs() < 1e-8)),
        "{h:?}"
    );
}

#[test]
fn the_first_step_of_a_special_start_of_a_map_finds_a_flip() {
    // A run from a special start looks for flips on its first step too: the multiplier at
    // the start, 2 - r = -0.99, is not at -1. The fixed point 1 - 1/r flips at r = 3.
    let mut m = model("par r=2.5\nx(t+1)=r*x*(1-x)\ndone\n");
    let mut g = MapAsRoot::new(m.as_mut());
    let mut setup = EpSetup::new(0, vec![2.99], vec![1.0 - 1.0 / 2.99]);
    setup.start_is_special = true;
    let o = Options {
        h0: 0.05,
        ..opts(2.9, 3.3)
    };
    let b = continue_ep(&mut g, &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
    assert!(b.points[1].alpha > 3.0, "{}", b.points[1].alpha);
    one(&b, "PD", 3.0, "special start");
    assert_eq!(b.specials[0].index, 1);
}

#[test]
fn an_oscillator_at_the_frequency_of_the_hopf_point_gives_no_point_elsewhere() {
    // u' = v + x, v' = -u has the frequency of the Hopf point at al = 0, where the two
    // pairs meet in a double root. Nothing else crosses the axis.
    for block in ["u'=v\nv'=-u", "u'=v+x\nv'=-u"] {
        let b = flow(&hopf_and(block), -0.4, None, &[], &opts(-0.5, 0.5));
        let got = specials(&b);
        assert!(
            got.len() <= 1 && got.iter().all(|s| s.0 == "H" && s.1.abs() < 1e-6),
            "{block}: {got:?}"
        );
    }
}

#[test]
fn an_oscillator_at_twice_the_frequency_leaves_the_point_without_a_coefficient() {
    // The block u' = 2 v + x, v' = -2 u has twice the frequency of the Hopf point, where the
    // formula for l1 has a pole. The point itself is al = 0.
    let b = flow(
        &hopf_and("u'=2*v+x\nv'=-2*u"),
        -0.4,
        None,
        &[],
        &opts(-0.5, 0.5),
    );
    expect(&b, &[("H", 0.0)], 1e-8, "1 to 2");
    assert!(b.specials[0].extras.refined);
    assert!(b.specials[0].extras.coefficient.is_none());
}

#[test]
fn a_branch_point_stays_where_the_states_are_in_small_units() {
    // x = 0 and x = mu / k cross at mu = 0, and x^2 = mu / k leaves x = 0 there. A large k
    // is a state in small units, such as a concentration in mol/l.
    for (case, rhs) in [
        ("transcritical 1e9", "mu*x-1e9*x^2"),
        ("pitchfork 1e18", "mu*x-1e18*x^3"),
    ] {
        let src = format!("par mu=-1\nx'={rhs}\ndone\n");
        for hmax in [0.1, 0.01] {
            let o = Options {
                hmax,
                ..opts(-1.0, 1.0)
            };
            let b = flow(&src, -1.0, None, &[], &o);
            expect(&b, &[("BP", 0.0)], 1e-8, &format!("{case}, hmax {hmax}"));
            assert!(
                !b.warnings.iter().any(|w| w.contains("stays singular")),
                "{case}: {:?}",
                b.warnings
            );
        }
    }
}

#[test]
fn a_hopf_point_at_the_start_stays_beside_a_pair_that_always_sums_to_zero() {
    // Two Hopf normal forms in rotated coordinates: the pair +-0.9 i of the second stays on
    // the axis along the branch in b1, and the first crosses it at the start, b1 = 0.
    let src = include_str!("models/hh_rot.ode");
    let rest = [
        0.0, 2.0, 0.9, -0.8, 0.3, 1.7, -0.4, 0.6, 0.5, -1.1, 0.2, 0.7, -0.5, 1.1, 0.4,
    ];
    for direction in [1.0, -1.0] {
        let o = Options {
            h0: 0.05,
            hmax: 0.2,
            max_steps: 150,
            direction,
            ..opts(-2.0, 2.0)
        };
        let b = flow(src, 0.0, None, &rest, &o);
        let h: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "H").collect();
        assert!(
            h.len() == 1 && h[0].1.abs() < 1e-12,
            "direction {direction}: {h:?}; {:?}",
            b.warnings
        );
    }
}

/// The branch points of a branch: exactly one, at `alpha`.
fn one_bp(b: &Branch, alpha: f64, case: &str) {
    let bp: Vec<_> = specials(b).into_iter().filter(|s| s.0 == "BP").collect();
    assert!(
        bp.len() == 1 && (bp[0].1 - alpha).abs() < 1e-6,
        "{case}: got {bp:?}, want one BP at {alpha}; {:?}",
        b.warnings
    );
}

#[test]
fn a_branch_point_stays_with_a_raised_tolerance_a_short_step_and_beside_another_state() {
    // x = 0 and x = r / c cross at r = 0.
    let loose = "par r=-0.1\nx'=r*x-1e4*x^2\ndone\n";
    let o = Options {
        hmax: 0.01,
        tol_x: 1e-6,
        tol_f: 1e-6,
        ..opts(-0.1, 0.1)
    };
    let b = flow(loose, -0.1, None, &[], &o);
    one_bp(&b, 0.0, "tolerances 1e-6");
    let short = "par r=-0.0137\nx'=r*x-1e6*x^2\ndone\n";
    let o = Options {
        hmax: 0.001,
        ..opts(-0.0137, 0.01)
    };
    one_bp(&flow(short, -0.0137, None, &[], &o), 0.0, "hmax 0.001");
    let map = "par r=0.5\nx(t+1)=r*x-1e9*x^2\ndone\n";
    let o = Options {
        h0: 0.05,
        hmax: 0.05,
        ..opts(0.5, 1.5)
    };
    one_bp(&map_branch(map, 0.5, &o), 1.0, "map");
    // Two states in mol/l: x = 0 and x = f/d - 1/k cross at d = k f.
    let two = "par d=500,k=1e9,f=1e-6\nx'=k*x*y-d*x\ny'=f-y-k*x*y\ndone\n";
    let o = Options {
        hmax: 20.0,
        ..opts(500.0, 1500.0)
    };
    one_bp(
        &flow(two, 500.0, Some(&[0.0, 1e-6]), &[1e9, 1e-6], &o),
        1000.0,
        "two states",
    );
}

#[test]
fn a_branch_point_stays_at_a_state_that_is_not_zero() {
    // x = 1 and x = 1 + (r - 0.03) / 1e12 cross at r = 0.03. One unit in the last place of
    // x moves the determinant by 4e-4, far less than its size at the ends of the step.
    let src = "par r=-0.1\nx'=(r-0.03)*(x-1)-1e12*(x-1)^2\ndone\n";
    let o = Options {
        hmax: 0.01,
        ..opts(-0.1, 0.17)
    };
    one_bp(&flow(src, -0.1, Some(&[1.0]), &[], &o), 0.03, "state 1");
}

#[test]
fn a_zero_eigenvalue_at_a_state_that_is_not_zero_gives_no_branch_point() {
    // The model of a_zero_eigenvalue_for_every_parameter_gives_no_branch_point, shifted to
    // (1, 2).
    let src = "par a=-2\n\
         x'=0.15*(x-1)+1.6*(y-2)-1.88*(x-1)*(y-2)-(x-1)^3+a*(x-1)\n\
         y'=-1.99*(x-1)^2+0.75*(y-2)^2-(y-2)^3\n\
         done\n";
    let u0 = [1.000_786_208_528_134_7, 1.999_449_389_179_552];
    let b = flow(src, -2.0, Some(&u0), &[], &opts(-2.0, 2.0));
    let bp: Vec<_> = specials(&b).into_iter().filter(|s| s.0 == "BP").collect();
    assert!(bp.is_empty(), "{bp:?}");
}

#[test]
fn a_broken_branch_point_is_none_under_a_stiff_coupling() {
    // A small d breaks the branch point of x = y apart, so the branch from r = -1 keeps to
    // one side. TolF times the size of a row of F_x is far more than d here.
    for (case, nl, d, k) in [
        ("pitchfork", "r*x-x^3", 1e-5, 1e5),
        ("transcritical", "r*x-x^2", 1e-4, 1e6),
        ("transcritical, k 4e5", "r*x-x^2", 1e-4, 4e5),
    ] {
        let src = format!("par r=-1\nx'={d}+{nl}+{k}*(y-x)\ny'={k}*(x-y)\ndone\n");
        let o = Options {
            hmax: 0.1,
            ..opts(-1.0, 1.0)
        };
        let b = flow(&src, -1.0, None, &[], &o);
        assert!(
            specials(&b).iter().all(|s| s.0 != "BP"),
            "{case}: {:?}; {:?}",
            specials(&b),
            b.warnings
        );
        let last = b.points.last().unwrap().u[0];
        assert!((last - 1.0).abs() < 1e-3, "{case}: ends at x = {last}");
    }
}

#[test]
fn a_branch_point_stays_under_a_stiff_coupling() {
    // x = 0.7 s and a second branch cross at r = 0.03, with y = x or y = x / 3.
    for k in [1.0, 1e2, 1e4, 1e6, 1e8] {
        for s in [1e-3, 1.0, 1e3] {
            let a = 0.7 * s;
            for nl in [
                format!("(r-0.03)*(x-{a})-(x-{a})^2/{s}"),
                format!("(r-0.03)*(x-{a})-(x-{a})^3/{}", s * s),
            ] {
                for (coupling, y0) in [
                    (format!("+{k}*(y-x)\ny'={k}*(x-y)"), a),
                    (format!("+{k}*(3*y-x)\ny'={k}*(x/3-y)"), a / 3.0),
                ] {
                    let src = format!("par r=-0.1\nx'={nl}{coupling}\ndone\n");
                    let o = Options {
                        hmax: 0.01,
                        ..opts(-0.1, 0.17)
                    };
                    let b = flow(&src, -0.1, Some(&[a, y0]), &[], &o);
                    one_bp(&b, 0.03, &src);
                    assert!(
                        !b.warnings
                            .iter()
                            .any(|w| w.contains("no branch point near")),
                        "{src}: {:?}",
                        b.warnings
                    );
                }
            }
        }
    }
}

#[test]
fn a_neutral_saddle_stays_one_beside_a_damped_pair_in_slow_units_of_time() {
    // The saddle (m, -1) is neutral at m = 1. The pair -a +- i is damped for every m by a
    // hundredth or more of its size, so it never crosses, in any unit of time e.
    for (e, a) in [
        (1.0, 0.03),
        (1e-7, 0.03),
        (1e-8, 0.3),
        (3e-8, 0.1),
        (1e-7, 0.01),
    ] {
        let src = format!(
            "par m=0.5\n\
             x'={e}*m*x\n\
             y'=-{e}*y\n\
             u'={e}*(-{a}*u-v)\n\
             v'={e}*(u-{a}*v)\n\
             done\n"
        );
        let o = Options {
            hmax: 0.13,
            ..opts(0.5, 1.5)
        };
        let b = flow(&src, 0.5, None, &[], &o);
        expect(&b, &[("NSA", 1.0)], 1e-6, &format!("e = {e}, a = {a}"));
    }
}

#[test]
fn a_branch_point_stays_where_the_tolerance_is_wider_than_the_two_branches() {
    // x = 1000 and x = 1000 + (r - 0.03) / 1e4 cross at r = 0.03, at most 1.3e-5 apart here.
    // The run starts on the second branch, so its points are off by about TolX.
    let src = "par r=-0.1\nx'=(r-0.03)*(x-1000)-1e4*(x-1000)^2\ndone\n";
    for tol in [1e-6, 1e-4] {
        let o = Options {
            hmax: 0.01,
            tol_x: tol,
            tol_f: tol,
            ..opts(-0.1, 0.17)
        };
        let b = flow(src, -0.1, Some(&[1000.0 - 0.13 / 1e4]), &[], &o);
        one_bp(&b, 0.03, &format!("tolerances {tol}"));
        assert!(
            !b.warnings.iter().any(|w| w.contains("stays singular")),
            "{tol}: {:?}",
            b.warnings
        );
    }
}

#[test]
fn a_branch_point_stays_where_constants_cancel_in_a_stiff_coupling() {
    // x = 0 and a second branch cross at r = 0.03. The states are 0 there, so the terms of
    // the Jacobian times the states are small while the constants in f are not.
    for k in [1e4, 1e6, 1e8] {
        for coupling in [
            format!("+{k}*((y+1)-1-x/3)\ny'={k}*(x/3-y)"),
            format!("+{k}*(exp(y)-exp(x/3))\ny'={k}*(x/3-y)"),
            format!("+{k}*((y+0.1)-(x/3+0.1))\ny'={k}*((x/3+0.3)-(y+0.3))"),
        ] {
            let src = format!("par r=-0.1\nx'=(r-0.03)*x-x^2{coupling}\ndone\n");
            let o = Options {
                hmax: 0.01,
                ..opts(-0.1, 0.17)
            };
            one_bp(&flow(&src, -0.1, None, &[], &o), 0.03, &src);
        }
    }
}

#[test]
fn a_broken_branch_point_is_none_where_eps_times_the_row_exceeds_what_broke_it() {
    // 16 eps times the row of F_x is 7e-7 here, more than d. The floor of an equation is
    // measured by its terms, so its rounding part does not depend on the unit of the states.
    // tol_f is absolute, so a residual within tol_f still counts as zero.
    for nl in ["r*x-x^3", "r*x-x^2"] {
        let src = format!("par r=-1\nx'=1e-7+{nl}+1e8*(y-x)\ny'=1e8*(x-y)\ndone\n");
        let o = Options {
            hmax: 0.03,
            ..opts(-1.0, 1.0)
        };
        let b = flow(&src, -1.0, None, &[], &o);
        assert!(
            specials(&b).iter().all(|s| s.0 != "BP"),
            "{nl}: {:?}; {:?}",
            specials(&b),
            b.warnings
        );
        let last = b.points.last().unwrap().u[0];
        assert!((last - 1.0).abs() < 1e-3, "{nl}: ends at x = {last}");
    }
}

/// A computed point lands on the branch point, where the sign of the determinant is that of
/// rounding, so both steps beside it find it: it is one point.
#[test]
fn a_branch_point_that_a_step_lands_on_is_reported_once() {
    for (c, x0) in [(1e8, 1.0 - 0.13e-8), (1e12, 1.0 - 0.13e-12)] {
        let src = format!("par r=-0.1\nx'=(r-0.03)*(x-1)-{c:e}*(x-1)^2\ndone\n");
        let b = flow(&src, -0.1, Some(&[x0]), &[], &opts(-0.1, 0.17));
        // The defaults of the sweep that showed it.
        let o = Options {
            hmax: 0.01,
            max_steps: 400,
            ..opts(-0.1, 0.17)
        };
        let b2 = flow(&src, -0.1, Some(&[x0]), &[], &o);
        for (b, what) in [(b, "default steps"), (b2, "hmax 0.01")] {
            let bp = specials(&b).iter().filter(|s| s.0 == "BP").count();
            assert!(
                bp <= 1,
                "c = {c:e}, {what}: {:?} {:?}",
                specials(&b),
                b.warnings
            );
        }
    }
}

/// Two changes of side on neighbouring steps, away from any computed point, stay two
/// points although Newton refines both onto one: nothing is told as missing for them.
#[test]
fn two_searches_that_no_computed_point_shares_stay_two() {
    let src = "par al=-1\nx'=1e-9*(al*(x/1e-9)-(x/1e-9)^3+0.001)\ndone\n";
    let o = Options {
        hmax: 0.1,
        max_steps: 3000,
        ..opts(-1.0, 1.0)
    };
    let b = flow(src, -1.0, Some(&[-0.001 * 1e-9]), &[], &o);
    assert_eq!(
        specials(&b).iter().filter(|s| s.0 == "BP").count(),
        2,
        "{:?}",
        b.specials
    );
    assert!(
        !b.warnings.iter().any(|w| w.contains("may be missing")),
        "{:?}",
        b.warnings
    );
}
