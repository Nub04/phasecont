//! The warning for special points that a branch may have missed: the number of unstable
//! eigenvalues or multipliers changes over a step by more than the points reported there
//! explain (SPEC section 5). The warning changes no point, label or number.

use pc_engine::{
    Branch, CycleSetup, CycleStart, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, build,
    continue_cycle, continue_ep,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn from_text(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn ep(src: &str, p: f64, u0: &[f64], opts: Options) -> Branch {
    run(from_text(src).as_mut(), p, u0, opts)
}

/// A fixed point branch of the map `src`.
fn map(src: &str, p: f64, u0: &[f64], opts: Options) -> Branch {
    let mut m = from_text(src);
    run(&mut MapAsRoot::new(m.as_mut()), p, u0, opts)
}

fn run(m: &mut dyn ModelEval, p: f64, u0: &[f64], opts: Options) -> Branch {
    let setup = EpSetup::new(0, vec![p], u0.to_vec());
    continue_ep(m, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap()
}

fn range(lo: f64, hi: f64, hmax: f64) -> Options {
    Options {
        bounds: (lo, hi),
        hmax,
        ..Options::default()
    }
}

fn labels(b: &Branch) -> Vec<&str> {
    b.specials.iter().map(|s| s.label.as_str()).collect()
}

/// The warnings about missing points.
fn lost(b: &Branch) -> Vec<&String> {
    b.warnings
        .iter()
        .filter(|w| w.contains("do not explain"))
        .collect()
}

/// One Hopf oscillator in (x`n`, y`n`) that crosses at al = `at`.
fn hopf(n: u32, at: f64) -> String {
    format!(
        "x{n}'=(al-({at}))*x{n}-y{n}-x{n}*(x{n}^2+y{n}^2)\n\
         y{n}'=x{n}+(al-({at}))*y{n}-y{n}*(x{n}^2+y{n}^2)\n"
    )
}

#[test]
fn a_single_hopf_point_gives_no_warning() {
    let src = format!("par al=-0.4\n{}done\n", hopf(1, 0.0));
    let b = ep(&src, -0.4, &[0.0; 2], range(-0.4, 0.5, 0.05));
    assert_eq!(labels(&b), ["H"]);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn two_hopf_points_at_once_give_one_warning_with_the_parameter_values() {
    let src = format!("par al=-0.4\n{}{}done\n", hopf(1, 0.0), hopf(2, 0.0));
    let b = ep(&src, -0.4, &[0.0; 4], range(-0.4, 0.5, 0.05));
    assert!(labels(&b).is_empty(), "{:?}", labels(&b));
    assert_eq!(lost(&b).len(), 1, "{:?}", b.warnings);
    let w = lost(&b)[0];
    assert!(w.contains("unstable eigenvalues goes from 0 to 4"), "{w}");
    assert!(w.contains("Hmax"), "{w}");
    // The two parameter values are those of the step that holds al = 0.
    let k = b.points.iter().position(|p| p.alpha > 0.0).unwrap();
    for a in [b.points[k - 1].alpha, b.points[k].alpha] {
        let short: f64 = format!("{a:.5e}").parse().unwrap();
        assert!(w.contains(&format!("{short}")), "{short} not in {w}");
    }
}

/// The parameter values of the special points with `label`, in the order of the branch.
fn at(b: &Branch, label: &str) -> Vec<f64> {
    b.specials
        .iter()
        .filter(|s| s.label == label)
        .map(|s| s.point.alpha)
        .collect()
}

fn near(got: &[f64], want: &[f64], tol: f64) -> bool {
    got.len() == want.len() && got.iter().zip(want).all(|(a, b)| (a - b).abs() <= tol)
}

#[test]
fn a_hopf_point_and_a_neutral_saddle_in_one_step_are_both_found() {
    // Eigenvalues al-0.001 +- i, 1 and al-1.004: H at 0.001 and a neutral saddle at 0.004.
    let src = "par al=-0.1\n\
               u'=(al-0.001)*u-v-u^3\n\
               v'=u+(al-0.001)*v-v^3\n\
               w'=w\n\
               z'=(al-1.004)*z\n\
               done\n";
    let b = ep(src, -0.1, &[0.0; 4], range(-0.1, 0.1, 0.05));
    assert!(near(&at(&b, "H"), &[0.001], 1e-7), "{:?}", at(&b, "H"));
    assert!(near(&at(&b, "NSA"), &[0.004], 1e-7), "{:?}", at(&b, "NSA"));
    assert_eq!(labels(&b), ["H", "NSA"]);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
    assert!(b.specials[0].extras.refined);
}

#[test]
fn hopf_points_that_share_a_step_are_found_without_new_points() {
    // Three oscillators that cross at 0, 0.001 and 0.0025, with steps of about 0.05.
    let src = format!(
        "par al=-0.17\n{}{}{}done\n",
        hopf(1, 0.0),
        hopf(2, 0.001),
        hopf(3, 0.0025)
    );
    let opts = range(-0.3, 0.3, 0.05);
    let b = ep(&src, -0.17, &[0.0; 6], opts.clone());
    assert!(
        near(&at(&b, "H"), &[0.0, 0.001, 0.0025], 1e-7),
        "{:?} {:?}",
        at(&b, "H"),
        b.warnings
    );
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
    // Each of them lies on the step that its index names.
    for s in &b.specials {
        let (from, to) = (b.points[s.index - 1].alpha, b.points[s.index].alpha);
        assert!(from <= s.point.alpha && s.point.alpha <= to, "{}", s.index);
    }
    // The branch is that of a run which looks for no Hopf point, bit for bit.
    let plain = ep(
        &src,
        -0.17,
        &[0.0; 6],
        Options {
            detect_h: false,
            ..opts
        },
    );
    let bits = |b: &Branch| -> Vec<(u64, u64)> {
        b.points
            .iter()
            .map(|p| (p.alpha.to_bits(), p.h.to_bits()))
            .collect()
    };
    assert_eq!(bits(&b), bits(&plain));
}

#[test]
fn a_neutral_mode_alone_raises_no_warning() {
    // A centre stays on the axis for every al: alone it warns nothing.
    let only = "par al=-0.4\nu'=v\nv'=-u\ndone\n";
    let b = ep(only, -0.4, &[0.0; 2], range(-0.4, 0.5, 0.05));
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_hopf_point_beside_a_neutral_mode_is_found() {
    // The centre is left out of the Hopf test, so the point at al = 0 is no longer lost. Its
    // frequency is that of the centre, where the refinement has a double root and may fail.
    let src = format!("par al=-0.4\n{}u'=v\nv'=-u\ndone\n", hopf(1, 0.0));
    let b = ep(&src, -0.4, &[0.0; 4], range(-0.4, 0.5, 0.05));
    assert_eq!(labels(&b), ["H"], "{:?}", b.warnings);
    assert!(b.specials[0].point.alpha.abs() < 1e-6);
    assert!(lost(&b).is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_nearly_neutral_coupled_pair_raises_no_warning() {
    // Resonant one-way coupled centres: a defective pair on the axis, noise about 1e-9.
    let src = "par al=-0.4\n\
               u1'=3*v1\n\
               v1'=-3*u1\n\
               u2'=3*v2+1000*u1+al*u1\n\
               v2'=-3*u2\n\
               w'=al*w\n\
               done\n";
    let b = ep(src, -0.4, &[0.0; 5], range(-0.4, 0.5, 0.05));
    assert!(lost(&b).is_empty(), "{:?}", b.warnings);
}

#[test]
fn two_real_zeros_at_once_are_reported() {
    // Two uncoupled pitchforks: both eigenvalues cross at al = 0 and no BP is given.
    let src = "par al=-0.3\n\
               x'=al*x-x^3\n\
               y'=al*y-y^3\n\
               done\n";
    let b = ep(src, -0.3, &[0.0; 2], range(-0.3, 0.3, 0.05));
    assert!(!labels(&b).contains(&"BP"), "{:?}", labels(&b));
    assert_eq!(lost(&b).len(), 1, "{:?}", b.warnings);
}

#[test]
fn a_switched_off_detector_raises_no_warning() {
    let src = format!("par al=-0.4\n{}done\n", hopf(1, 0.0));
    let opts = Options {
        detect_h: false,
        ..range(-0.4, 0.5, 0.05)
    };
    let b = ep(&src, -0.4, &[0.0; 2], opts);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn many_lost_steps_are_counted_after_three() {
    // Five pairs of Hopf points, each pair at one value of al.
    let mut src = String::from("par al=-0.3\n");
    for (k, at) in [0.0, 0.2, 0.4, 0.6, 0.8].into_iter().enumerate() {
        src.push_str(&hopf(2 * k as u32, at));
        src.push_str(&hopf(2 * k as u32 + 1, at));
    }
    src.push_str("done\n");
    let b = ep(&src, -0.3, &[0.0; 20], range(-0.3, 1.0, 0.05));
    // Three steps with their own warning, and one that counts the other two.
    assert_eq!(lost(&b).len(), 4, "{:?}", b.warnings);
    assert_eq!(b.warnings.len(), 4, "{:?}", b.warnings);
    assert!(b.warnings[3].contains("2 more steps"), "{:?}", b.warnings);
}

#[test]
fn two_flips_of_a_map_in_one_step_are_both_found() {
    // Two logistic maps coupled with e = 0.001: flips at r = 3 and r = 2 + 1/(1 - 2e).
    let src = "par r=2.5\n\
               x(t+1)=0.999*r*x*(1-x)+0.001*r*y*(1-y)\n\
               y(t+1)=0.999*r*y*(1-y)+0.001*r*x*(1-x)\n\
               done\n";
    let b = map(src, 2.5, &[0.6, 0.6], range(2.5, 3.4, 0.05));
    let want = [3.0, 2.0 + 1.0 / 0.998];
    assert!(near(&at(&b, "PD"), &want, 1e-7), "{:?}", at(&b, "PD"));
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn one_flip_of_a_map_and_a_multiplier_on_the_circle_raise_no_warning() {
    let src = "par r=2.5\n\
               x(t+1)=r*x*(1-x)\n\
               y(t+1)=-y\n\
               u(t+1)=cos(1)*u-sin(1)*v\n\
               v(t+1)=sin(1)*u+cos(1)*v\n\
               done\n";
    let b = map(src, 2.5, &[0.6, 0.0, 0.0, 0.0], range(2.5, 2.9, 0.05));
    assert!(lost(&b).is_empty(), "{:?}", b.warnings);
}

/// A unit cycle in (x, y) of period 2 pi with a half speed block per value of `at`, each with
/// a flip at a = `at` (frame turning at half speed: rates a - at and -1).
fn flips(at: &[f64]) -> Branch {
    let mut src = String::from(
        "par a=-0.25\n\
         x'=x-y-x*(x*x+y*y)\n\
         y'=x+y-y*(x*x+y*y)\n",
    );
    for (k, at) in at.iter().enumerate() {
        let b = format!("(a-({at}))");
        src.push_str(&format!(
            "u{k}'=(({b}-1)/2+({b}+1)/2*x)*u{k}+(({b}+1)/2*y-0.5)*v{k}\n\
             v{k}'=(({b}+1)/2*y+0.5)*u{k}+(({b}-1)/2-({b}+1)/2*x)*v{k}\n"
        ));
    }
    src.push_str("done\n");
    let mut m = from_text(&src);
    let (ntst, ncol) = (10, 4);
    let n = 2 + 2 * at.len();
    let nm = ntst * ncol;
    let mut profile = vec![0.0; n * (nm + 1)];
    for k in 0..=nm {
        let th = 2.0 * std::f64::consts::PI * k as f64 / nm as f64;
        profile[n * k] = th.cos();
        profile[n * k + 1] = th.sin();
    }
    let start = CycleStart::Orbit(CycleSetup::new(
        0,
        vec![-0.25],
        ntst,
        ncol,
        profile,
        2.0 * std::f64::consts::PI,
    ));
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-0.3, 0.2),
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

#[test]
fn one_flip_of_a_cycle_raises_no_warning() {
    let b = flips(&[0.0]);
    assert_eq!(labels(&b), ["PD"], "{:?}", b.warnings);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn two_flips_of_a_cycle_at_once_are_reported() {
    let b = flips(&[0.0, 0.0]);
    assert!(labels(&b).is_empty(), "{:?}", labels(&b));
    assert_eq!(lost(&b).len(), 1, "{:?}", b.warnings);
    assert!(
        lost(&b)[0].contains("multipliers outside the unit circle"),
        "{:?}",
        b.warnings
    );
}

#[test]
fn two_flips_of_a_cycle_in_one_step_are_both_found() {
    let b = flips(&[0.0, 0.002]);
    assert!(
        near(&at(&b, "PD"), &[0.0, 0.002], 1e-5),
        "{:?} {:?}",
        at(&b, "PD"),
        b.warnings
    );
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_point_on_the_crossing_does_not_hide_the_change() {
    // Two equal oscillators. At hmax 0.01 a point lands on al = 0, where all four values are
    // on the axis, and the change of the count is split over two steps.
    let src = format!("par al=-0.5\n{}{}done\n", hopf(1, 0.0), hopf(2, 0.0));
    for hmax in [0.1, 0.05, 0.01, 0.005] {
        let b = ep(&src, -0.5, &[0.0; 4], range(-0.5, 0.5, hmax));
        assert!(labels(&b).is_empty(), "{hmax}: {:?}", labels(&b));
        assert_eq!(lost(&b).len(), 1, "{hmax}: {:?}", b.warnings);
        let w = lost(&b)[0];
        assert!(
            w.contains("unstable eigenvalues goes from 0 to 4"),
            "{hmax}: {w}"
        );
    }
    // One oscillator: the Hopf point on the crossing explains both steps.
    let one = format!("par al=-0.5\n{}done\n", hopf(1, 0.0));
    for hmax in [0.01, 0.005] {
        let b = ep(&one, -0.5, &[0.0; 2], range(-0.5, 0.5, hmax));
        assert_eq!(labels(&b), ["H"], "{hmax}");
        assert!(b.warnings.is_empty(), "{hmax}: {:?}", b.warnings);
    }
}

/// `hopf` with both right-hand sides times `k`, the same model in another unit of time.
fn timed_hopf(n: u32, at: f64, k: f64) -> String {
    format!(
        "x{n}'={k:e}*((al-({at}))*x{n}-y{n}-x{n}*(x{n}^2+y{n}^2))\n\
         y{n}'={k:e}*(x{n}+(al-({at}))*y{n}-y{n}*(x{n}^2+y{n}^2))\n"
    )
}

#[test]
fn two_hopf_points_in_one_step_are_told_in_slow_units_of_time() {
    let lost_or_found = |k: f64, more: &str| {
        let src = format!(
            "par al=-1\n{}{}{more}done\n",
            timed_hopf(1, 0.111, k),
            timed_hopf(2, 0.113, k)
        );
        let n = src.lines().count() - 2;
        let b = ep(&src, -1.0, &vec![0.0; n], range(-1.0, 1.0, 0.1));
        let found = at(&b, "H").len() == 2;
        assert!(
            found || !lost(&b).is_empty(),
            "k = {k:e}: {:?} {:?}",
            labels(&b),
            b.warnings
        );
    };
    for k in [1e12, 1e6, 1.0, 1e-3, 1e-6, 1e-8] {
        lost_or_found(k, "");
    }
    // A fast mode beside them leaves the band of the slow values as it was.
    lost_or_found(1.0, "w'=-1e6*w\n");
}

#[test]
fn centres_raise_no_warning_in_any_unit_of_time() {
    for e in [-12, -9, -6, -3, 0, 3, 6, 9, 12] {
        let k = 10.0_f64.powi(e);
        let lotka = format!("par al=1\nx'={k:e}*x*(al-y)\ny'={k:e}*y*(x-1)\ndone\n");
        let b = ep(&lotka, 1.0, &[1.0, 1.0], range(0.5, 2.0, 0.05));
        assert!(b.points.len() > 10, "k = {k:e}: {:?}", b.stop);
        assert!(lost(&b).is_empty(), "k = {k:e}: {:?}", b.warnings);
        let pendulum = format!("par al=0\nx'={k:e}*y\ny'={k:e}*(al-sin(x))\ndone\n");
        let b = ep(&pendulum, 0.0, &[0.0, 0.0], range(-0.5, 0.5, 0.05));
        assert!(b.points.len() > 10, "k = {k:e}: {:?}", b.stop);
        assert!(lost(&b).is_empty(), "k = {k:e}: {:?}", b.warnings);
    }
}
