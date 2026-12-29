//! An adapted mesh of delay cycles whose trivial multiplier is far from 1 (SPEC section 8p):
//! the run says that the orbit and its period may be wrong. The model is the delayed
//! logistic equation, whose period at r = 3 is 7.0668.

use pc_engine::{
    DdeCycleBranch, DdeCycleSetup, DdeCycleStart, DdeFloquetOptions, DdeHopfCycle, DdeMeshAdapt,
    Evaluator, Options, build_dde, dde_continue_cycle_adapt, dde_continue_cycle_floquet,
    dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::FRAC_PI_2;
use std::sync::atomic::AtomicBool;

/// The branch of cycles from the Hopf point at r = pi/2 up to r = 3 with its multipliers,
/// adapting every `every` accepted points or on a fixed mesh.
fn run(ntst: usize, every: Option<usize>) -> DdeCycleBranch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=1.3\nx'=r*x*(1-delay(x,1))\ndone\n");
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
    let cancel = AtomicBool::new(false);
    let mut setup = DdeCycleSetup {
        params: vec![FRAC_PI_2],
        free: 0,
        ntst,
        ncol: 4,
    };
    let opts = Options {
        max_newton: 20,
        bounds: (1.4, 3.0),
        h0: 0.1,
        hmax: 2.0,
        max_steps: 500,
        ..Options::default()
    };
    let hopf = DdeHopfCycle {
        x: vec![1.0],
        omega: FRAC_PI_2,
        eps: 0.02,
    };
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).unwrap();
    setup.params[0] = c.alpha;
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let floquet = DdeFloquetOptions {
        nhist: 20,
        count: 4,
    };
    match every {
        None => dde_continue_cycle_floquet(&mut m, &setup, &start, &opts, Some(&floquet), &cancel),
        Some(every) => {
            let adapt = DdeMeshAdapt { every };
            let f = Some(&floquet);
            dde_continue_cycle_adapt(&mut m, &setup, &start, &opts, f, &adapt, &cancel)
        }
    }
    .unwrap()
}

fn said(b: &DdeCycleBranch) -> usize {
    b.warnings
        .iter()
        .filter(|w| w.contains("set MeshAdapt to 0"))
        .count()
}

#[test]
fn an_adapted_run_says_that_the_period_may_be_wrong() {
    // At the end of this run the period is 7.81, about 11 % above the right one.
    let b = run(12, Some(3));
    let p = b.points.last().unwrap();
    assert!((p.period - 7.0668).abs() > 0.05, "T = {}", p.period);
    assert_eq!(said(&b), 1, "{:?}", b.warnings);
}

#[test]
fn a_good_adapted_mesh_and_a_fixed_mesh_do_not_say_it() {
    // The adapted mesh with ntst 40 has its period right to 5e-4. The fixed mesh with
    // ntst 20 has a trivial multiplier far from 1 and is not adapted.
    for b in [run(40, Some(3)), run(20, None)] {
        assert_eq!(said(&b), 0, "{:?}", b.warnings);
    }
}
