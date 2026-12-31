//! The warnings of a delay equation whose right-hand side can jump where an argument that reads
//! a delayed value crosses a switching value (SPEC sections 2, 8e and 8n).

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, DdeHopfCycle, DdeModel, EpSetup, Evaluator,
    Options, RootOptions, build_dde, dde_continue_cycle_floquet, dde_continue_equilibrium,
    dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::FRAC_PI_2;
use std::sync::atomic::AtomicBool;

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// The warnings of the branch of equilibria of `x' = law` in `r`, with `c = 0.5`.
fn equilibrium_warnings(law: &str) -> Vec<String> {
    let src = format!("par r=0.2, c=0.5\nx'={law}\ndone\n");
    let setup = EpSetup::new(0, vec![0.2, 0.5], vec![-0.2]);
    let ro = RootOptions {
        n: 10,
        re_min: -1.0,
    };
    let opts = Options {
        h0: 0.05,
        hmax: 0.05,
        bounds: (0.1, 0.4),
        ..Options::default()
    };
    dde_continue_equilibrium(&mut dde(&src), &setup, &ro, &opts, &AtomicBool::new(false))
        .expect("branch")
        .warnings
}

#[test]
fn an_equilibrium_branch_names_a_jump_of_a_delayed_value() {
    for (law, name) in [
        ("-x+heav(delay(x,1)-c)-r", "heav"),
        ("-x+0.1*sign(delay(x,1)-c)-r", "sign"),
    ] {
        let said = equilibrium_warnings(law);
        let needle = format!("the right-hand side uses {name}, so it may jump");
        assert!(said.iter().any(|w| w.contains(&needle)), "{law}: {said:?}");
    }
    // A switch on a parameter that does not move, and a smooth delayed term, do not jump.
    for law in ["-x+heav(c-1)*delay(x,1)-r", "-x+0.1*delay(x,1)^2-r"] {
        let said = equilibrium_warnings(law);
        assert!(!said.iter().any(|w| w.contains("uses")), "{law}: {said:?}");
    }
}

/// The multiplier warning of a short branch of `x' = -a delay(x,1) (1 + x) + extra` from the
/// orbit of the smooth equation near its Hopf point.
fn multiplier_warning(extra: &str, ntst: usize, ncol: usize) -> String {
    let src = |extra: &str| format!("par a=1.6, c=0.5\nx'=-a*delay(x,1)*(1+x){extra}\ndone\n");
    let cancel = AtomicBool::new(false);
    let setup = DdeCycleSetup {
        params: vec![FRAC_PI_2, 0.5],
        free: 0,
        ntst,
        ncol,
    };
    let hopf = DdeHopfCycle {
        x: vec![0.0],
        omega: FRAC_PI_2,
        eps: 0.3,
    };
    let first = dde_hopf_cycle(
        &mut dde(&src("")),
        &setup,
        &hopf,
        &Options::default(),
        &cancel,
    )
    .expect("orbit");
    let setup = DdeCycleSetup {
        params: vec![first.alpha, 0.5],
        ..setup
    };
    let start = DdeCycleStart {
        profile: first.profile,
        period: first.period,
    };
    let opts = Options {
        h0: 0.01,
        hmax: 0.01,
        max_steps: 2,
        ..Options::default()
    };
    let floquet = DdeFloquetOptions { nhist: 8, count: 4 };
    let branch = dde_continue_cycle_floquet(
        &mut dde(&src(extra)),
        &setup,
        &start,
        &opts,
        Some(&floquet),
        &cancel,
    )
    .expect("cycle branch");
    let said: Vec<_> = branch
        .warnings
        .iter()
        .filter(|w| w.contains("no trivial Floquet multiplier"))
        .collect();
    assert_eq!(said.len(), 1, "{extra}: {:?}", branch.warnings);
    said[0].clone()
}

const MESH: &str = "wrong; increase NTST or NCOL, or NHist for the multipliers";

#[test]
fn the_multiplier_warning_of_a_delay_cycle_names_the_jump() {
    let said = multiplier_warning("+1e-3*heav(delay(x,1))", 20, 4);
    for needle in [
        "wrong; the model uses heav: if the orbit crosses a jump of the right-hand side",
        "a finer mesh will not help; otherwise increase NTST or NCOL, or NHist for the multipliers",
    ] {
        assert!(said.contains(needle), "{said}");
    }
}

#[test]
fn a_smooth_delay_cycle_and_a_fixed_switch_keep_the_mesh_text() {
    for extra in ["", "+1e-9*heav(c-1)"] {
        let said = multiplier_warning(extra, 3, 2);
        assert!(said.ends_with(MESH), "{extra}: {said}");
        assert!(!said.contains("the model uses"), "{extra}: {said}");
    }
}
