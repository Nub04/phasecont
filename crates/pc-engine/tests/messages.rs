//! What a run says when it fails or stops early: the option and its value, what is wrong in
//! the model or the start, and no internal names.

use pc_engine::{
    Branch, CurveSetup, CycleCurveStart, CycleSetup, CycleStart, EngineError, EpSetup, Evaluator,
    HomStart, HomStartKind, HopfStart, ModelEval, Options, RootOptions, StopReason, build,
    build_dde, continue_cycle, continue_ep, continue_hom_curve, continue_hopf_curve,
    continue_lpc_curve, continue_ns_curve, dde_continue_equilibrium, dde_continue_hopf,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

fn from_text(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn ep(src: &str, p: &[f64], u0: &[f64], opts: &Options) -> Result<Branch, EngineError> {
    let mut m = from_text(src);
    let setup = EpSetup::new(0, p.to_vec(), u0.to_vec());
    continue_ep(
        m.as_mut(),
        &setup,
        opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

fn text<T>(r: Result<T, EngineError>) -> String {
    match r {
        Ok(_) => panic!("the run did not fail"),
        Err(e) => e.to_string(),
    }
}

fn has_warning(b: &Branch, parts: &[&str]) -> bool {
    b.warnings
        .iter()
        .any(|w| parts.iter().all(|p| w.contains(p)))
}

// ---- equilibrium starts ----

#[test]
fn a_conserved_quantity_is_named_as_a_cause_of_the_singular_start() {
    let src = "par k=1, k2=1\nx'=-k*x+k2*y\ny'=k*x-k2*y\ndone\n";
    let t = text(ep(src, &[1.0, 1.0], &[0.5, 0.5], &Options::default()));
    assert!(t.starts_with("singular matrix: "), "{t}");
    assert!(t.contains("conserved") && t.contains("Jacobian"), "{t}");
}

#[test]
fn a_start_at_a_branch_point_sends_the_user_to_a_point_before_it() {
    let mut m = from_text("par r=0\nx'=r*x-x^3\ndone\n");
    let mut setup = EpSetup::new(0, vec![0.0], vec![0.0]);
    setup.start_is_special = true;
    let t = text(continue_ep(
        m.as_mut(),
        &setup,
        &Options::default(),
        &AtomicBool::new(false),
        &mut |_| {},
    ));
    // A run cannot start at the branch point with Switch either, so the advice names the
    // start that works.
    assert!(t.contains("the start is a branch point"), "{t}");
    assert!(
        t.contains("start from a point of the branch before it") && t.contains("Switch"),
        "{t}"
    );
}

#[test]
fn a_delay_equilibrium_start_says_the_same() {
    let mut map = SourceMap::new();
    let top = map.add(
        "m.ode",
        "par k=1\nx'=-k*delay(x,1)+y\ny'=k*delay(x,1)-y\ndone\n".to_string(),
    );
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![1.0], vec![0.5, 0.5]);
    let roots = RootOptions {
        n: 20,
        re_min: -1.0,
    };
    let t = text(dde_continue_equilibrium(
        &mut m,
        &setup,
        &roots,
        &Options::default(),
        &AtomicBool::new(false),
    ));
    assert!(t.contains("conserved"), "{t}");
}

// ---- step options ----

#[test]
fn hmax_below_hmin_is_named_with_both_values() {
    let opts = Options {
        hmax: 1e-9,
        ..Options::default()
    };
    let t = text(ep("par a=1\nx'=a-x\ndone\n", &[1.0], &[1.0], &opts));
    assert!(t.contains("bad step control options"), "{t}");
    assert!(
        t.contains("Hmax = 1e-9") && t.contains("Hmin = 1e-8"),
        "{t}"
    );
    let opts = Options {
        hmin: 0.5,
        ..Options::default()
    };
    let t = text(ep("par a=1\nx'=a-x\ndone\n", &[1.0], &[1.0], &opts));
    assert!(t.contains("Hmax = 0.1") && t.contains("Hmin = 0.5"), "{t}");
}

#[test]
fn h0_below_hmin_names_both_in_a_warning() {
    let opts = Options {
        hmin: 0.02,
        ..Options::default()
    };
    let b = ep("par a=1\nx'=a-x\ndone\n", &[1.0], &[1.0], &opts).unwrap();
    assert_eq!(b.stop, StopReason::StepTooSmall);
    assert_eq!(b.points.len(), 1);
    assert!(
        has_warning(&b, &["H0 = 0.01", "Hmin = 0.02"]),
        "{:?}",
        b.warnings
    );
}

#[test]
fn a_step_that_shrinks_during_the_run_does_not_blame_h0() {
    let src = "par a=1\nx'=a-x^2\ndone\n";
    let opts = Options {
        hmin: 0.01,
        max_newton: 1,
        direction: -1.0,
        ..Options::default()
    };
    let mut m = from_text(src);
    let setup = EpSetup::new(0, vec![1.0], vec![1.0]);
    let r = continue_ep(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    );
    if let Ok(b) = r {
        assert!(!has_warning(&b, &["H0 ="]), "{:?}", b.warnings);
    }
}

// ---- cycle starts ----

const BRUSSELATOR: &str = "par a=1, b=3\nx'=a-(b+1)*x+x^2*y\ny'=b*x-x^2*y\ndone\n";

fn hopf_cycle_start(h0: f64) -> Result<Branch, EngineError> {
    let mut m = from_text(BRUSSELATOR);
    let start = CycleStart::Hopf(HopfStart {
        free: 1,
        params: vec![1.0, 2.0],
        u0: vec![1.0, 2.0],
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        h0,
        bounds: (1.0, 3.0),
        max_steps: 5,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

#[test]
fn a_failed_cycle_start_has_no_nan_in_its_text() {
    let t = text(hopf_cycle_start(1e-6));
    assert!(!t.contains("NaN"), "{t}");
    assert!(
        t.starts_with("Newton failed after 6 iterations, residual "),
        "{t}"
    );
}

#[test]
fn a_far_too_small_first_orbit_names_h0() {
    let t = text(hopf_cycle_start(1e-300));
    assert!(t.contains("H0") && t.contains("1e-300"), "{t}");
    assert!(!t.contains("bordered"), "{t}");
}

#[test]
fn a_constant_start_orbit_says_that_it_does_not_oscillate() {
    let mut m = from_text(BRUSSELATOR);
    let points = 20 * 4 + 1;
    let setup = CycleSetup {
        params: vec![1.0, 3.0],
        free: 1,
        ntst: 20,
        ncol: 4,
        profile: [1.0, 3.0].repeat(points),
        period: 6.0,
    };
    let opts = Options::default();
    let t = text(continue_cycle(
        m.as_mut(),
        &CycleStart::Orbit(setup),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    ));
    assert!(t.contains("does not oscillate"), "{t}");
    assert!(!t.contains("bordered"), "{t}");
}

#[test]
fn a_flat_homoclinic_start_orbit_names_the_saddle() {
    let mut m = from_text("par p=0, q=0\nx'=x+p*x*x\ny'=-2*y+q\ndone\n");
    let points = 10 * 3 + 1;
    let start = HomStart {
        free: [0, 1],
        params: vec![0.0, 0.0],
        kind: HomStartKind::Orbit,
        orbit: vec![0.0; 2 * points],
        period: 20.0,
        mesh: None,
        ntst: 10,
        ncol: 3,
        inclination_flips: false,
    };
    let t = text(continue_hom_curve(
        m.as_mut(),
        &start,
        &Options::default(),
        &AtomicBool::new(false),
        &mut |_| {},
    ));
    assert!(t.contains("does not leave the saddle"), "{t}");
}

/// Lorenz from the Hopf point at r = 24.74 toward the homoclinic orbit near r = 13.9: the
/// period grows without bound, and a finer mesh does not cure the multipliers there.
#[test]
fn the_mesh_advice_mentions_a_period_that_grew() {
    let src = "par r=20, s=10, b=2.66666666666666666\n\
               x'=s*(y-x)\ny'=r*x-y-x*z\nz'=x*y-b*z\ndone\n";
    let mut m = from_text(src);
    let q = 8.0 / 3.0 * (24.736842105263154 - 1.0);
    let x = f64::sqrt(q);
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![24.736842105263154, 10.0, 8.0 / 3.0],
        u0: vec![x, x, 23.736842105263154],
        ntst: 40,
        ncol: 4,
    });
    let opts = Options {
        hmax: 1.0,
        max_steps: 600,
        bounds: (10.0, 30.0),
        ..Options::default()
    };
    let b = continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap();
    let w = b
        .warnings
        .iter()
        .find(|w| w.contains("trivial Floquet multiplier"))
        .unwrap_or_else(|| panic!("{:?}", b.warnings));
    assert!(w.contains("period") && w.contains("homoclinic"), "{w}");
}

// ---- cycle curve starts ----

/// The unit circle with period pi, turned by `phase`, on a uniform mesh of 20 by 4.
fn circle(dim: usize) -> (Vec<f64>, Vec<f64>) {
    let (ntst, ncol) = (20, 4);
    let n = ntst * ncol;
    let mut u = Vec::new();
    for i in 0..=n {
        let t = 2.0 * PI * i as f64 / n as f64;
        u.extend([t.cos(), t.sin()]);
        u.resize(u.len() + dim - 2, 0.0);
    }
    (u, (0..=ntst).map(|j| j as f64 / ntst as f64).collect())
}

fn curve_start(dim: usize, free: [usize; 2], params: Vec<f64>) -> CycleCurveStart {
    let (orbit, mesh) = circle(dim);
    CycleCurveStart {
        free,
        params,
        orbit,
        period: PI,
        mesh,
        ntst: 20,
        ncol: 4,
    }
}

#[test]
fn a_cycle_curve_that_does_not_move_in_the_second_parameter_says_what_to_swap() {
    let src = "par mu=0, nu=0\nq=x*x+y*y-1\nx'=x*(mu-q*q)-y*(2+nu*q)\n\
               y'=y*(mu-q*q)+x*(2+nu*q)\ndone\n";
    let mut m = from_text(src);
    let start = curve_start(2, [1, 0], vec![0.0, 0.0]);
    let opts = Options {
        hmax: 0.05,
        max_steps: 6,
        ..Options::default()
    };
    let t = text(continue_lpc_curve(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    ));
    assert!(
        t.contains("the start did not converge onto the curve"),
        "{t}"
    );
    assert!(t.contains("first free parameter"), "{t}");
}

/// The multipliers at this fold of cycles are 1, 1 and exp(-pi): there is no complex pair.
#[test]
fn an_ns_curve_from_a_fold_of_cycles_is_refused() {
    let src = "par mu=0, nu=1\nq=x*x+y*y-1\nx'=x*(mu-q*q)-y*(2+q)\ny'=y*(mu-q*q)+x*(2+q)\n\
               w'=-nu*w\ndone\n";
    for (ntst, ncol) in [(10, 4), (20, 3), (20, 4), (40, 4)] {
        let mut m = from_text(src);
        let n = ntst * ncol;
        let mut orbit = Vec::new();
        for i in 0..=n {
            let t = 2.0 * PI * i as f64 / n as f64;
            orbit.extend([t.cos(), t.sin(), 0.0]);
        }
        let start = CycleCurveStart {
            free: [0, 1],
            params: vec![0.0, 1.0],
            orbit,
            period: PI,
            mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
            ntst,
            ncol,
        };
        let opts = Options {
            hmax: 0.05,
            max_steps: 6,
            ..Options::default()
        };
        let r = continue_ns_curve(
            m.as_mut(),
            &start,
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        );
        match r {
            Err(EngineError::BadProblem(t)) => {
                assert!(t.contains("no complex pair"), "{ntst}x{ncol}: {t}")
            }
            other => panic!("{ntst}x{ncol}: {:?}", other.map(|b| b.points.len())),
        }
    }
}

// ---- normal forms and specials ----

#[test]
fn a_hopf_hopf_point_at_one_to_two_says_why_it_has_no_coefficient() {
    let src = "par b1=-0.2, b2=0, w1=3, w2=1.3\n\
               x'=b1*x-w1*y-x*(x^2+y^2)\ny'=w1*x+b1*y-y*(x^2+y^2)\n\
               z'=b2*z-w2*w-z*(z^2+w^2)\nw'=w2*z+b2*w-w*(z^2+w^2)\ndone\n";
    let mut m = from_text(src);
    let setup = CurveSetup::new([1, 0], vec![0.0, -0.2, 2.0, 1.0], vec![0.0; 4]);
    let opts = Options {
        bounds: (-0.5, 0.5),
        hmax: 0.05,
        max_steps: 30,
        ..Options::default()
    };
    let b = continue_hopf_curve(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap();
    assert!(
        b.specials.iter().any(|s| s.label == "HH"),
        "{:?}",
        b.specials.iter().map(|s| &s.label).collect::<Vec<_>>()
    );
    assert!(
        has_warning(&b, &["HH point", "no normal form coefficient", "resonance"]),
        "{:?}",
        b.warnings
    );
}

/// The located BP is refined on its own system afterwards, so the warning of the search that
/// did not converge no longer applies to it.
#[test]
fn a_refined_point_carries_no_unfinished_search_warning() {
    let opts = Options {
        bounds: (-1.0, 1.5),
        hmax: 0.05,
        direction: -1.0,
        ..Options::default()
    };
    let b = ep("par r=1\nx'=r*x-x^3\ndone\n", &[1.0], &[-1.0], &opts).unwrap();
    let bp = b.specials.iter().find(|s| s.label == "BP").expect("BP");
    assert!(bp.extras.refined, "{:?}", b.warnings);
    assert!(
        !has_warning(&b, &["search for BP", "did not converge"]),
        "{:?}",
        b.warnings
    );
}

/// The step that lands on the branch point reports it there; the next step is not missing one.
#[test]
fn a_delay_branch_point_on_a_computed_point_is_not_missed_twice() {
    let mut map = SourceMap::new();
    let top = map.add(
        "m.ode",
        "par a=-1\nx'=a*x-x+delay(x,1)-x^3\ndone\n".to_string(),
    );
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![-1.0], vec![0.0]);
    let roots = RootOptions {
        n: 20,
        re_min: -1.0,
    };
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-1.0, 1.0),
        max_steps: 200,
        ..Options::default()
    };
    let b =
        dde_continue_equilibrium(&mut m, &setup, &roots, &opts, &AtomicBool::new(false)).unwrap();
    assert!(b.specials.iter().any(|s| s.label == "BP"));
    assert!(
        !b.warnings
            .iter()
            .any(|w| w.contains("no LP or BP is reported")),
        "{:?}",
        b.warnings
    );
}

/// A delay of 1e-6 is valid; the difference step of the Jacobian must stay inside it.
#[test]
fn a_tiny_delay_is_not_called_nan() {
    let mut map = SourceMap::new();
    let top = map.add(
        "m.ode",
        "par r=1570796.3267948965, tau=0.000001\nx'=r*x*(1-delay(x,tau))\ndone\n".to_string(),
    );
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = pc_engine::DdeHopfSetup {
        free: [0, 1],
        params: vec![1570796.3267948965, 0.000001],
        x0: vec![1.0],
        omega: 1570796.3267948965,
    };
    let opts = Options {
        max_steps: 30,
        bounds: (0.0000005, 0.000003),
        ..Options::default()
    };
    if let Err(e) = dde_continue_hopf(&mut m, &setup, &opts, &AtomicBool::new(false)) {
        let t = e.to_string();
        assert!(!t.contains("NaN") && !t.contains("delay time is"), "{t}");
    }
}

// ---- small units ----

/// The start texts do not depend on the units of the states: an orbit of amplitude 1e-9
/// moves, however small its numbers are.
#[test]
fn a_small_cycle_guess_is_not_called_constant() {
    let src = "par a=1e-9, b=3, s=1e18\nx'=a-(b+1)*x+s*x^2*y\ny'=b*x-s*x^2*y\ndone\n";
    let mut m = from_text(src);
    let (ntst, ncol) = (20, 4);
    let mut profile = Vec::new();
    for i in 0..=ntst * ncol {
        let t = 2.0 * PI * i as f64 / (ntst * ncol) as f64;
        profile.extend([1e-9 + 1e-9 * t.cos(), 3e-9 + 1e-9 * t.sin()]);
    }
    let setup = CycleSetup {
        params: vec![1e-9, 3.0, 1e18],
        free: 1,
        ntst,
        ncol,
        profile,
        period: 6.0,
    };
    let r = continue_cycle(
        m.as_mut(),
        &CycleStart::Orbit(setup),
        &Options::default(),
        &AtomicBool::new(false),
        &mut |_| {},
    );
    let t = text(r);
    assert!(!t.contains("does not oscillate"), "{t}");
}

#[test]
fn a_small_homoclinic_guess_is_not_called_flat() {
    let mut m = from_text("par p=0, q=0\nx'=x+p*x*x\ny'=-2*y+q\ndone\n");
    let mut orbit = Vec::new();
    for i in 0..=30 {
        let t = 2.0 * PI * i as f64 / 30.0;
        orbit.extend([1e-9 * (1.0 - t.cos()), 1e-9 * t.sin()]);
    }
    let start = HomStart {
        free: [0, 1],
        params: vec![0.0, 0.0],
        kind: HomStartKind::Orbit,
        orbit,
        period: 20.0,
        mesh: None,
        ntst: 10,
        ncol: 3,
        inclination_flips: false,
    };
    let r = continue_hom_curve(
        m.as_mut(),
        &start,
        &Options::default(),
        &AtomicBool::new(false),
        &mut |_| {},
    );
    if let Err(e) = r {
        let t = e.to_string();
        assert!(!t.contains("does not leave the saddle"), "{t}");
    }
}

#[test]
fn h0_and_hmin_are_written_with_an_exponent() {
    let opts = Options {
        h0: 1e-20,
        hmin: 1e-12,
        ..Options::default()
    };
    let b = ep("par a=1\nx'=a-x\ndone\n", &[1.0], &[1.0], &opts).unwrap();
    assert!(
        has_warning(&b, &["H0 = 1e-20", "Hmin = 1e-12"]),
        "{:?}",
        b.warnings
    );
}

/// `a - x^2` from `x = 0` has no conserved quantity and no fold at the start: the slope
/// vanishes at the start value, and another start is the cure.
#[test]
fn a_start_with_no_slope_is_told_to_try_another_start() {
    let t = text(ep(
        "par a=1\nx'=a-x^2\ndone\n",
        &[1.0],
        &[0.0],
        &Options::default(),
    ));
    assert!(t.contains("another start"), "{t}");
}

/// The loop of x'' = x - x^2 + b x' - 0.1 x x' in the slow time s t. The factor s changes no
/// orbit, so b is the same along the whole curve, and a b that moves is the error of the time
/// T, which the run keeps at 20 while the rates of the saddle fall with s.
#[test]
fn a_homoclinic_curve_says_where_its_time_is_too_short() {
    let (ntst, ncol, period) = (40, 4, 20.0);
    let orbit: Vec<f64> = (0..=ntst * ncol)
        .flat_map(|k| {
            let t = period * (k as f64 / (ntst * ncol) as f64 - 0.5);
            let s = 1.0 / (t / 2.0).cosh().powi(2);
            [1.5 * s, -1.5 * s * (t / 2.0).tanh()]
        })
        .collect();
    let run = |lowest: f64| {
        let mut m =
            from_text("par b=0.0857, s=1\nx'=s*y\ny'=s*(x-x^2+b*y-0.1*x*y)\ninit x=0,y=0\ndone\n");
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [0, 1],
            params: vec![0.0857, 1.0],
            orbit: orbit.clone(),
            period,
            mesh: None,
            ntst,
            ncol,
            inclination_flips: false,
        };
        let opts = Options {
            direction: -1.0,
            hmax: 0.05,
            max_steps: 400,
            bounds: (lowest, 1.1),
            ..Options::default()
        };
        continue_hom_curve(
            m.as_mut(),
            &start,
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap()
    };
    let error = |b: &Branch, i: usize| {
        let value = |i: usize| *b.points[i].u.last().unwrap();
        (value(i) / value(0) - 1.0).abs()
    };
    let near = run(0.6);
    assert!(error(&near, near.points.len() - 1) < 1e-4);
    assert!(!has_warning(&near, &["too short"]), "{:?}", near.warnings);

    let far = run(0.1);
    assert!(error(&far, far.points.len() - 1) > 0.4);
    let w = far
        .warnings
        .iter()
        .find(|w| w.contains("too short"))
        .unwrap_or_else(|| panic!("no warning: {:?}", far.warnings));
    assert!(w.contains("T = 20") && w.contains("percent"), "{w}");
    let first: usize = w
        .split("first: point ")
        .nth(1)
        .and_then(|r| r.split(')').next())
        .and_then(|n| n.parse().ok())
        .unwrap_or_else(|| panic!("no first point: {w}"));
    assert!((0..first).all(|i| error(&far, i) < 1e-3), "{w}");
}
