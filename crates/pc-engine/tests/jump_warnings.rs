//! Warnings for a model whose right-hand side can jump (`if`, `sign`, `heav`, `mod`, `flr`,
//! `ceil` or a comparison) along a branch or a cycle (SPEC sections 2 and 7), and the warning
//! for a delay cycle run whose trivial multiplier is far from 1 (section 8n).

use pc_engine::{
    Branch, CycleSetup, CycleStart, DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, DdeHopfCycle,
    EngineError, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, StopReason, build, build_dde,
    continue_cycle, continue_ep, dde_continue_cycle_floquet, dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn from_text(src: &str, which: Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let refused = l
        .diagnostics
        .iter()
        .any(|d| d.severity == pc_ode::Severity::Error);
    assert!(!refused, "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, which).expect("builds")
}

fn ep_of(src: &str, params: &[f64], u0: &[f64], opts: &Options) -> Vec<Branch> {
    [Evaluator::Jit, Evaluator::Fallback]
        .into_iter()
        .map(|which| {
            let mut m = from_text(src, which);
            let setup = EpSetup::new(0, params.to_vec(), u0.to_vec());
            continue_ep(
                m.as_mut(),
                &setup,
                opts,
                &AtomicBool::new(false),
                &mut |_| {},
            )
            .unwrap()
        })
        .collect()
}

fn jumps(b: &Branch) -> Vec<&String> {
    b.warnings.iter().filter(|w| w.contains("jump")).collect()
}

fn unit_opts() -> Options {
    Options {
        bounds: (0.0, 1.0),
        hmax: 0.1,
        max_steps: 100,
        ..Options::default()
    }
}

#[test]
fn a_branch_over_a_switching_surface_is_warned_about() {
    for (rhs, name) in [
        ("a-x*(1+heav(a-0.5))", "heav"),
        ("a-x*(1+sign(x-0.3))/4-x", "sign"),
        ("a-x-if(x>0.3)then(0.1)else(0)", "if"),
        ("a-x-0.1*flr(2*x)", "flr"),
        ("a-x-0.1*ceil(2*x)", "ceil"),
        ("a-x-0.1*mod(x,0.3)", "mod"),
        ("a-x-0.1*(x>0.3)", "comparison"),
    ] {
        let src = format!("par a=0\nx'={rhs}\ndone\n");
        for b in ep_of(&src, &[0.0], &[0.0], &unit_opts()) {
            let w = jumps(&b);
            assert_eq!(w.len(), 1, "{rhs}: {:?}", b.warnings);
            assert!(w[0].contains(name), "{rhs}: {}", w[0]);
        }
    }
}

/// `if` with its condition names `if`, not the comparison inside it.
#[test]
fn the_condition_of_an_if_is_not_named_twice() {
    let src = "par a=0\nx'=a-x-if(x>0.3)then(0.1)else(0)\ndone\n";
    let b = &ep_of(src, &[0.0], &[0.0], &unit_opts())[0];
    assert!(!jumps(b)[0].contains("comparison"), "{}", jumps(b)[0]);
}

/// A kink does not jump, and a switch on a parameter that the run does not change cannot
/// flip along the branch.
#[test]
fn a_model_that_cannot_jump_along_the_branch_is_silent() {
    for rhs in [
        "a-x-0.1*abs(x-0.3)",
        "a-x-0.1*max(x,0.3)-0.1*min(x,0.3)",
        "a-x*(1+heav(c-0.5))",
        "a-x*(1+if(c>0.5)then(1)else(0))",
    ] {
        let src = format!("par a=0, c=1\nx'={rhs}\ndone\n");
        for b in ep_of(&src, &[0.0, 1.0], &[0.0], &unit_opts()) {
            assert!(jumps(&b).is_empty(), "{rhs}: {:?}", b.warnings);
        }
    }
}

/// A switch inside a user function counts.
#[test]
fn a_switch_inside_a_user_function_counts() {
    let src = "par a=0\ng(z)=heav(z-0.3)\nx'=a-x-0.1*g(x)\ndone\n";
    let b = &ep_of(src, &[0.0], &[0.0], &unit_opts())[0];
    assert!(
        jumps(b).iter().any(|w| w.contains("heav")),
        "{:?}",
        b.warnings
    );
}

/// A fixed point branch of a circle map written with `mod` stops at the seam.
#[test]
fn a_map_that_stops_at_a_mod_seam_says_so() {
    let src =
        "par w=0.05\nx(t+1)=mod(x+w-0.9*sin(6.283185307179586*x)/6.283185307179586,1)\ndone\n";
    let mut m = from_text(src, Evaluator::Jit);
    let setup = EpSetup::new(0, vec![0.05], vec![0.0]);
    let opts = Options {
        direction: -1.0,
        hmax: 0.01,
        ..Options::default()
    };
    let b = continue_ep(
        &mut MapAsRoot::new(m.as_mut()),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap();
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(
        jumps(&b)
            .iter()
            .any(|w| w.contains("mod") && w.contains("stopped")),
        "{:?}",
        b.warnings
    );
}

fn numbers(text: &str) -> Vec<f64> {
    text.trim().split(',').map(|s| s.parse().unwrap()).collect()
}

fn orbit_run(
    src: &str,
    params: &[f64],
    text: &str,
    ntst: usize,
    opts: &Options,
) -> Result<Branch, EngineError> {
    let mut m = from_text(src, Evaluator::Jit);
    let mut u = numbers(text);
    let period = u.pop().unwrap();
    let setup = CycleSetup {
        params: params.to_vec(),
        free: 0,
        ntst,
        ncol: 4,
        profile: u,
        period,
    };
    continue_cycle(
        m.as_mut(),
        &CycleStart::Orbit(setup),
        opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

/// The relay loop has multipliers 1, 0.147 and 0.0001, and the collocation Jacobian has no
/// term for the jump of `sign`, so none of its multipliers is 1.
#[test]
fn a_cycle_across_a_jump_blames_the_jump_and_not_the_mesh() {
    let src = "par k=1\nx1'=-x1-k*sign(x3)\nx2'=x1-x2\nx3'=x2-x3\ndone\n";
    let opts = Options {
        bounds: (0.5, 2.0),
        hmax: 0.05,
        max_steps: 3,
        ..Options::default()
    };
    let b = orbit_run(
        src,
        &[1.0],
        include_str!("jump_data/relay3_orbit.txt"),
        40,
        &opts,
    )
    .unwrap();
    let w = b
        .warnings
        .iter()
        .find(|w| w.contains("trivial Floquet multiplier"))
        .unwrap_or_else(|| panic!("{:?}", b.warnings));
    assert!(w.contains("sign") && w.contains("jump"), "{w}");
    assert!(!w.contains("the mesh is too coarse"), "{w}");
}

#[test]
fn a_switched_oscillator_that_cannot_start_names_the_jump() {
    let src = "par mu=0.5\nx'=y\ny'=-x+if(abs(x)<1)then(mu*y)else(-mu*y)\ndone\n";
    let opts = Options {
        bounds: (0.3, 1.0),
        max_steps: 40,
        ..Options::default()
    };
    let e = orbit_run(
        src,
        &[0.5],
        include_str!("jump_data/damped_switch_orbit.txt"),
        20,
        &opts,
    )
    .map(|_| ())
    .unwrap_err();
    let text = e.to_string();
    assert!(matches!(e, EngineError::Singular(_)), "{text}");
    assert!(text.contains("if") && text.contains("jump"), "{text}");
}

/// The delayed logistic equation from its Hopf point at `r = pi/2`. On 20 uniform intervals
/// the multipliers are wrong well before `r = 3`; near the Hopf point they are not.
fn delayed_logistic(r_max: f64, floquet: bool) -> pc_engine::DdeCycleBranch {
    let mut map = SourceMap::new();
    let top = map.add(
        "m.ode",
        "par r=1.5707963267948966\nx'=r*x*(1-delay(x,1))\ndone\n".to_string(),
    );
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let r = std::f64::consts::FRAC_PI_2;
    let setup = DdeCycleSetup {
        params: vec![r],
        free: 0,
        ntst: 20,
        ncol: 4,
    };
    let hopf = DdeHopfCycle {
        x: vec![1.0],
        omega: r,
        eps: 0.02,
    };
    let opts = Options {
        max_newton: 20,
        bounds: (1.4, r_max),
        h0: 0.1,
        hmax: 2.0,
        max_steps: 500,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).expect("Hopf start");
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let fo = floquet.then_some(DdeFloquetOptions {
        nhist: 20,
        count: 4,
    });
    let mut at = setup.clone();
    at.params[0] = c.alpha;
    dde_continue_cycle_floquet(&mut m, &at, &start, &opts, fo.as_ref(), &cancel).expect("runs")
}

#[test]
fn a_delay_cycle_with_a_wrong_trivial_multiplier_is_warned_about() {
    let b = delayed_logistic(3.0, true);
    let bad = b
        .points
        .iter()
        .filter(|p| p.trivial_error.is_nan() || p.trivial_error > 1e-6)
        .count();
    assert!(bad > 0);
    let w: Vec<_> = b
        .warnings
        .iter()
        .filter(|w| w.contains("trivial Floquet multiplier"))
        .collect();
    assert_eq!(w.len(), 1, "{:?}", b.warnings);
    let head = format!("{bad} of {} points", b.points.len());
    assert!(w[0].starts_with(&head), "{}", w[0]);
    assert!(w[0].contains("NTST"), "{}", w[0]);
}

#[test]
fn a_delay_cycle_without_multipliers_is_not_checked() {
    let b = delayed_logistic(3.0, false);
    assert!(
        !b.warnings.iter().any(|w| w.contains("trivial")),
        "{:?}",
        b.warnings
    );
}

/// The counter of a recursive function is a constant, so its `if` cannot switch along the
/// branch. A counter that a state moves can.
#[test]
fn the_constant_counter_of_a_recursion_is_no_switch() {
    let constant = "par a=0\nrs(v,k)=if(k>0)then(v+rs(v,k-1))else(0)\nx'=a-rs(x,4)/4\ndone\n";
    for b in ep_of(constant, &[0.0], &[0.0], &unit_opts()) {
        assert!(jumps(&b).is_empty(), "{:?}", b.warnings);
    }
    let moving = "par a=0\nrs(v,k)=if(k>2+v)then(v+rs(v,k-1))else(0)\nx'=a-rs(x,4)/4-x\ndone\n";
    for b in ep_of(moving, &[0.0], &[0.0], &unit_opts()) {
        assert_eq!(jumps(&b).len(), 1, "{:?}", b.warnings);
    }
}
