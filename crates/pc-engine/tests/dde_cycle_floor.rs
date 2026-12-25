//! The floor under the mesh monitor of a delay cycle (SPEC section 8p). The delayed logistic
//! equation at r = 3 has a long stretch with x near 1e-6, where the monitor, which reads only
//! the orbit, gives few points, while the delayed rows need them there.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeCycleBranch, DdeCycleSetup, DdeCycleStart, DdeHopfCycle, DdeMeshAdapt, DdeModel, Evaluator,
    Options, build_dde, dde_continue_cycle, dde_continue_cycle_adapt, dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::FRAC_PI_2;
use std::sync::atomic::AtomicBool;

fn logistic() -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=1.3\nx'=r*x*(1-delay(x,1))\ndone\n");
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// The branch of cycles from the Hopf point at r = pi/2 up to r = 3, adapting every `every`
/// accepted points or on a fixed mesh.
fn run(ntst: usize, every: Option<usize>) -> DdeCycleBranch {
    let mut m = logistic();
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
    match every {
        None => dde_continue_cycle(&mut m, &setup, &start, &opts, &cancel),
        Some(every) => {
            let adapt = DdeMeshAdapt { every };
            dde_continue_cycle_adapt(&mut m, &setup, &start, &opts, None, &adapt, &cancel)
        }
    }
    .unwrap()
}

#[test]
fn an_adapted_mesh_keeps_the_flat_stretch_of_a_relaxation_orbit() {
    // The reference is a fixed mesh twice as fine.
    let reference = run(80, None).points.pop().unwrap();
    assert!((reference.alpha - 3.0).abs() < 1e-12);
    let fixed = run(40, None).points.pop().unwrap();
    let fixed_error = (fixed.period - reference.period).abs();
    for every in [1, 3] {
        let p = run(40, Some(every)).points.pop().unwrap();
        let error = (p.period - reference.period).abs();
        assert!((p.alpha - 3.0).abs() < 1e-12);
        assert!(
            error <= fixed_error,
            "every {every}: T = {}, off by {error:e}, the fixed mesh by {fixed_error:e}",
            p.period
        );
        let least = p.profile.iter().fold(f64::INFINITY, |a, &v| a.min(v));
        assert!(least > 0.0, "every {every}: smallest x {least:e}");
    }
}

#[test]
fn an_adapted_mesh_also_follows_the_delayed_orbit() {
    // The spike of the orbit is read one delay later, where the orbit itself is flat. A mesh
    // that follows the orbit alone gives that place few points, and the period is then off by
    // 0.7 with every = 1 and by 0.3 with every = 3, far more than on a fixed mesh.
    let reference = run(80, None).points.pop().unwrap().period;
    for every in [1, 3] {
        for (ntst, bound) in [(20, 0.01), (40, 1e-4)] {
            let p = run(ntst, Some(every)).points.pop().unwrap();
            let error = (p.period - reference).abs();
            assert!((p.alpha - 3.0).abs() < 1e-12);
            assert!(
                error <= bound,
                "ntst {ntst}, every {every}: T = {}, off by {error:e}",
                p.period
            );
        }
    }
}
