//! A vertical branch of delay cycles: every orbit exists at one parameter value.

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeHopfCycle, Evaluator, Options, build_dde, dde_continue_cycle,
    dde_continue_cycle_from_hopf, dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::{FRAC_PI_2, TAU};
use std::sync::atomic::AtomicBool;

/// The linear delay equation x' = -a x(t - 1) has the cycles of every size at a = pi/2. The
/// tangent test changes sign with the rounding of the parameter there, and each search for
/// the LPC failed with a warning of its own.
#[test]
fn a_vertical_branch_gets_one_line_and_not_a_warning_per_step() {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par a=1\nx'=-a*delay(x,1)\ndone\n");
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
    let cancel = AtomicBool::new(false);
    let mut setup = DdeCycleSetup {
        params: vec![FRAC_PI_2],
        free: 0,
        ntst: 40,
        ncol: 4,
    };
    let opts = Options {
        max_newton: 20,
        bounds: (1.4, 3.0),
        h0: 0.1,
        hmax: 2.0,
        max_steps: 100,
        ..Options::default()
    };
    let hopf = DdeHopfCycle {
        x: vec![0.0],
        omega: FRAC_PI_2,
        eps: 0.02,
    };
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).expect("the first orbit");
    setup.params[0] = c.alpha;
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let b = dde_continue_cycle_from_hopf(&mut m, &setup, &start, &opts, None, None, false, &cancel)
        .expect("runs");
    assert!(b.points.len() > 50, "{}", b.points.len());
    assert!(
        b.points.iter().all(|p| (p.alpha - FRAC_PI_2).abs() < 1e-12),
        "the branch is vertical"
    );
    assert!(b.specials.is_empty(), "{:?}", b.specials.len());
    assert!(
        !b.warnings
            .iter()
            .any(|w| w.contains("could not locate LPC")),
        "{:?}",
        b.warnings
    );
    let said = b
        .warnings
        .iter()
        .filter(|w| w.starts_with("the parameter does not change along the branch"));
    assert_eq!(said.count(), 1, "{:?}", b.warnings);
}

/// The same branch on a mesh where the searches between noise do not all fail: they placed
/// LPC points (nine on x64, one on NTST 40 with the math library of windows-gnu) on a branch
/// that the warning says can have none.
#[test]
fn a_vertical_branch_lists_no_lpc_point() {
    let cancel = AtomicBool::new(false);
    let meshes = [(14, 5, 2.0), (14, 5, 0.5), (10, 3, 1.0)];
    // The parameter is pi/2 on the first branch and 0 on the second.
    for (at, (ntst, ncol, hmax)) in [FRAC_PI_2, 0.0]
        .into_iter()
        .flat_map(|at| meshes.map(|m| (at, m)))
    {
        let mut map = SourceMap::new();
        let src = format!("par a=1\nx'=-(a+{:?})*delay(x,1)\ndone\n", FRAC_PI_2 - at);
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
        let mut setup = DdeCycleSetup {
            params: vec![at],
            free: 0,
            ntst,
            ncol,
        };
        let opts = Options {
            max_newton: 20,
            bounds: (at - 0.17, at + 1.4),
            h0: 0.1,
            hmax,
            max_steps: 100,
            ..Options::default()
        };
        let hopf = DdeHopfCycle {
            x: vec![0.0],
            omega: FRAC_PI_2,
            eps: 0.02,
        };
        let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).expect("the first orbit");
        setup.params[0] = c.alpha;
        let start = DdeCycleStart {
            profile: c.profile,
            period: c.period,
        };
        let b =
            dde_continue_cycle_from_hopf(&mut m, &setup, &start, &opts, None, None, false, &cancel)
                .expect("runs");
        let at = format!("a = {at} NTST {ntst} NCOL {ncol} hmax {hmax}");
        assert!(
            b.points.len() > 50 && b.points.iter().all(|p| (p.alpha - c.alpha).abs() < 1e-12),
            "{at}: the branch is vertical"
        );
        assert!(b.specials.is_empty(), "{at}: {}", b.specials.len());
        let said = b
            .warnings
            .iter()
            .filter(|w| w.starts_with("the parameter does not change along the branch"));
        assert_eq!(said.count(), 1, "{at}: {:?}", b.warnings);
    }
}

/// A true fold of cycles is listed whatever unit its parameter is written in: here `q` is in
/// units of 1e-10, so the whole branch moves it by less than the tolerance of the corrector.
/// The fold is at `q = 0`, where `rho^2 = 1` in `x = rho sin t`.
#[test]
// The start orbit uses the std sine: see clippy.toml.
#[allow(clippy::disallowed_methods)]
fn a_fold_of_a_parameter_in_small_units_stays_listed() {
    for unit in [1.0, 1e10] {
        let src = format!(
            "par q={:?}, tau={FRAC_PI_2:?}\n\
             x'=-delay(x,tau)+x*({unit:?}*q-(x^2+delay(x,tau)^2-1)^2)\n\
             done\n",
            0.25 / unit
        );
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
        let (ntst, ncol) = (20, 4);
        let setup = DdeCycleSetup {
            params: vec![0.25 / unit, FRAC_PI_2],
            free: 0,
            ntst,
            ncol,
        };
        let nodes = ntst * ncol;
        let r = 1.5_f64.sqrt();
        let start = DdeCycleStart {
            profile: (0..=nodes)
                .map(|i| r * (TAU * i as f64 / nodes as f64).sin())
                .collect(),
            period: TAU,
        };
        let opts = Options {
            max_newton: 10,
            bounds: (-0.5 / unit, 0.4 / unit),
            direction: -1.0,
            max_steps: 400,
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = dde_continue_cycle(&mut m, &setup, &start, &opts, &cancel).expect("runs");
        let folds: Vec<f64> = b
            .specials
            .iter()
            .filter(|s| s.label == "LPC")
            .map(|s| s.point.alpha * unit)
            .collect();
        assert!(
            folds.len() == 1 && folds[0].abs() < 1e-9,
            "unit {unit}: {folds:?} {:?}",
            b.warnings
        );
        assert!(
            !b.warnings
                .iter()
                .any(|w| w.starts_with("the parameter does not change")),
            "unit {unit}: {:?}",
            b.warnings
        );
    }
}

/// A short branch around a true fold keeps the point. In most cases the equations change by
/// less than 10 times the tolerance of the corrector, but always by more than 200 times the
/// change that counts as rounding. The fold is at `q = 0`, where `rho^2 = 1` in `x = c + rho sin t`.
#[test]
// The start orbit uses the std sine: see clippy.toml.
#[allow(clippy::disallowed_methods)]
fn a_fold_on_a_short_branch_stays_listed() {
    // The state offset, 1 / unit of q, rho^2 - 1 at the start, the tolerance, the step, the
    // number of steps and the mesh.
    let cases = [
        (0.0, 1e4, 1e-4, 1e-10, 3e-5, 30, (40, 5)),
        (100.0, 1e4, 1e-4, 1e-10, 3e-5, 30, (40, 5)),
        (100.0, 1e8, 1e-4, 1e-10, 3e-5, 30, (40, 5)),
        (0.0, 1.0, 1e-5, 1e-10, 3e-6, 36, (40, 5)),
        (0.0, 1.0, 1e-5, 1e-10, 3e-6, 45, (40, 5)),
        (0.0, 1.0, 1e-3, 1e-6, 3e-4, 16, (20, 4)),
        (0.0, 1.0, 1e-3, 1e-6, 3e-4, 20, (20, 4)),
        (0.0, 1.0, 1e-3, 1e-6, 3e-4, 30, (20, 4)),
    ];
    for (c, unit, over, tol, h, max_steps, (ntst, ncol)) in cases {
        let q: f64 = over * over / unit;
        let src = format!(
            "par q={q:?}, tau={FRAC_PI_2:?}\n\
             x'=-(delay(x,tau)-{c:?})+(x-{c:?})*({unit:?}*q-((x-{c:?})^2+(delay(x,tau)-{c:?})^2-1)^2)\n\
             done\n"
        );
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
        let setup = DdeCycleSetup {
            params: vec![q, FRAC_PI_2],
            free: 0,
            ntst,
            ncol,
        };
        let nodes = ntst * ncol;
        let r = (1.0_f64 + over).sqrt();
        let start = DdeCycleStart {
            profile: (0..=nodes)
                .map(|i| c + r * (TAU * i as f64 / nodes as f64).sin())
                .collect(),
            period: TAU,
        };
        let far = 4.0 * q.max(1.0 / unit);
        let opts = Options {
            max_newton: 10,
            bounds: (-far, far),
            direction: -1.0,
            h0: h,
            hmax: h,
            tol_x: tol,
            tol_f: tol,
            max_steps,
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = dde_continue_cycle(&mut m, &setup, &start, &opts, &cancel).expect("runs");
        let folds = b.specials.iter().filter(|s| s.label == "LPC").count();
        let what = format!("c {c} unit {unit} over {over} steps {max_steps}");
        assert_eq!(folds, 1, "{what}: {:?}", b.warnings);
        assert!(
            !b.warnings.iter().any(|w| w.contains("so no LPC point")),
            "{what}: {:?}",
            b.warnings
        );
    }
}
