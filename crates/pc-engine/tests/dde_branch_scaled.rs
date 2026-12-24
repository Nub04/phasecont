//! Branches of delay equilibria when the states differ widely in size, when `n` is too small
//! and when roots are multiple (SPEC sections 8c and 8e).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeBranch, EpSetup, Evaluator, Options, RootOptions, build_dde, dde_continue_equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::FRAC_PI_2;
use std::sync::atomic::AtomicBool;

/// One run along the first declared parameter, which starts at `params[0]`.
fn run(
    src: &str,
    params: &[f64],
    x0: &[f64],
    n: usize,
    bounds: (f64, f64),
    hmax: f64,
) -> DdeBranch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
    let setup = EpSetup::new(0, params.to_vec(), x0.to_vec());
    let ro = RootOptions { n, re_min: -0.5 };
    let opts = Options {
        hmax,
        h0: hmax.min(0.02),
        bounds,
        max_steps: 2000,
        tol_x: 1e-9,
        tol_f: 1e-8,
        ..Options::default()
    };
    dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false)).expect("branch")
}

fn labels(b: &DdeBranch) -> Vec<&'static str> {
    b.specials.iter().map(|s| s.label).collect()
}

#[test]
fn predator_and_prey_of_any_size_have_one_hopf_point() {
    // At N = kc/2, P = r/2 the roots are those of l^2 + (r/2) l exp(-l) + r/2 = 0 for every
    // kc, so there is one Hopf point at w = pi/2, r = 2 w^2 / (w + 1).
    let w = FRAC_PI_2;
    let r_h = 2.0 * w * w / (w + 1.0);
    for kc in [1.0, 1e3, 1e4, 3e4, 1e5, 1e6] {
        let src =
            format!("par r=1.5, kc={kc}\nN'=r*N*(1-delay(N,1)/kc)-N*P\nP'=2*N*P/kc-P\ndone\n");
        let b = run(&src, &[1.5, kc], &[kc / 2.0, 0.75], 30, (1.0, 4.0), 0.1);
        assert_eq!(labels(&b), ["H"], "kc {kc:e}: {:?}", b.warnings);
        let h = &b.specials[0];
        assert!((h.alpha - r_h).abs() < 1e-6, "kc {kc:e}: r {}", h.alpha);
        assert!((h.omega.unwrap() - w).abs() < 1e-6, "kc {kc:e}");
        assert_eq!((h.unstable_before, h.unstable_after), (0, 2), "kc {kc:e}");
        assert!(
            b.points
                .iter()
                .all(|p| p.unstable == if p.alpha < r_h { 0 } else { 2 })
        );
        assert!(b.warnings.is_empty(), "kc {kc:e}: {:?}", b.warnings);
    }
}

#[test]
fn a_large_one_way_coupling_keeps_the_one_hopf_point_of_a_branch() {
    for (k, n) in [
        (1e4, 15),
        (1e4, 30),
        (1e4, 60),
        (2e4, 20),
        (1e5, 30),
        (1e6, 30),
    ] {
        let src = format!("par a=1\nx'=-a*delay(x,1)*(1+x)\ny'=-y+{k}*x\ndone\n");
        let b = run(&src, &[1.0], &[0.0, 0.0], n, (0.5, 2.0), 0.05);
        assert_eq!(labels(&b), ["H"], "k {k:e} n {n}: {:?}", b.warnings);
        assert!(
            (b.specials[0].alpha - FRAC_PI_2).abs() < 1e-7,
            "k {k:e} n {n}"
        );
        assert_eq!(b.points.last().unwrap().unstable, 2, "k {k:e} n {n}");
        assert!(b.warnings.is_empty(), "k {k:e} n {n}: {:?}", b.warnings);
    }
}

#[test]
fn equal_units_cross_with_four_roots() {
    let src = "par b=1.3\nx'=-b*delay(x,1)\ny'=-b*delay(y,1)\ndone\n";
    let b = run(src, &[1.3], &[0.0, 0.0], 30, (1.2, 2.0), 0.05);
    assert_eq!(labels(&b), ["H"], "{:?}", b.warnings);
    let h = &b.specials[0];
    assert!((h.alpha - FRAC_PI_2).abs() < 1e-7);
    assert_eq!((h.unstable_before, h.unstable_after), (0, 4));
    assert_eq!(b.points.last().unwrap().unstable, 4);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn too_small_a_degree_is_said_and_the_state_is_not_reported_stable() {
    // x'' = -x - 0.1 x' + k x(t - 80). Six Hopf points on 0.02 to 0.5.
    let src = "par k=0.02, tau=80\nx'=y\ny'=-x-0.1*y+k*delay(x,tau)\ndone\n";
    let p = [0.02, 80.0];
    let fine = run(src, &p, &[0.0, 0.0], 80, (0.01, 0.5), 0.02);
    assert_eq!(labels(&fine).len(), 6, "{:?}", fine.warnings);
    // Roots far left of the axis do not converge at this delay, which is said; none of the
    // two warnings about roots with a positive real part may appear.
    let about_unstable = |w: &String| w.contains("too small") || w.contains("positive real part");
    assert!(
        !fine.warnings.iter().any(about_unstable),
        "{:?}",
        fine.warnings
    );
    let coarse = run(src, &p, &[0.0, 0.0], 20, (0.01, 0.5), 0.02);
    assert!(
        coarse
            .warnings
            .iter()
            .any(|w| w.starts_with("n = 20 is too small")),
        "{:?}",
        coarse.warnings
    );
    // The counts are those of the run that resolves the roots, and no Hopf point is made up.
    let count = |b: &DdeBranch, at: f64| {
        let i = b
            .points
            .partition_point(|p| p.alpha < at)
            .min(b.points.len() - 1);
        b.points[i].unstable
    };
    for at in [0.1, 0.2, 0.4] {
        assert_eq!(count(&coarse, at), count(&fine, at), "k = {at}");
    }
    assert!(coarse.points.last().unwrap().unstable > 0);
    for s in &coarse.specials {
        assert!(
            fine.specials
                .iter()
                .any(|f| (f.alpha - s.alpha).abs() < 1e-6),
            "a Hopf point at {} that is not there",
            s.alpha
        );
    }
}

#[test]
fn a_delay_too_long_to_count_is_said_on_a_branch() {
    let src = "par a=1, tau=100000\nx'=-a*delay(x,tau)\ndone\n";
    let b = run(src, &[1.0, 1e5], &[0.0], 20, (0.999, 1.001), 0.001);
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("could not be counted")),
        "{:?}",
        b.warnings
    );
}
