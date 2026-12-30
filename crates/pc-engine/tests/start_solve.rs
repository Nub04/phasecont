//! The Newton solve for the first point of a run (SPEC section 5): its iteration cap and its
//! cancel flag.

use pc_engine::{
    Branch, EngineError, EpSetup, Evaluator, ModelEval, Options, build, build_dde, continue_ep,
    dde_continue_equilibrium, equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

fn from_text(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn run(src: &str, u0: f64, opts: &Options) -> Result<Branch, EngineError> {
    let mut m = from_text(src);
    let setup = EpSetup::new(0, vec![1.0], vec![u0]);
    continue_ep(
        m.as_mut(),
        &setup,
        opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
}

const CUBIC: &str = "par a=1\nx'=a-x^3\ndone\n";

fn cubic_opts() -> Options {
    Options {
        bounds: (0.5, 2.0),
        ..Options::default()
    }
}

/// From 3, 5 and 10 Newton needs 7 to 10 iterations.
#[test]
fn a_rough_start_converges_with_the_default_options() {
    for u0 in [3.0, 5.0, 10.0] {
        let b = run(CUBIC, u0, &cubic_opts()).unwrap_or_else(|e| panic!("from {u0}: {e}"));
        assert!(
            (b.points[0].u[0] - 1.0).abs() < 1e-10,
            "{}",
            b.points[0].u[0]
        );
    }
}

/// A start that converged within the old cap of 6 gives the same bits: the first point is
/// that of a solve capped at 6, and the branch is that of a run given that point.
#[test]
fn a_start_that_converged_before_keeps_every_bit() {
    let mut m = from_text(CUBIC);
    let setup = EpSetup::new(0, vec![1.0], vec![1.2]);
    let six = equilibrium(m.as_mut(), &setup, &cubic_opts()).expect("within 6");
    let b = run(CUBIC, 1.2, &cubic_opts()).unwrap();
    assert_eq!(b.points[0].u[0].to_bits(), six[0].to_bits());
}

/// A caller that sets `max_newton` caps the start solve with it.
#[test]
fn a_given_max_newton_caps_the_start() {
    for cap in [1, 3] {
        let opts = Options {
            max_newton: cap,
            ..cubic_opts()
        };
        match run(CUBIC, 10.0, &opts) {
            Err(EngineError::NewtonFailed { iters, .. }) => assert_eq!(iters, cap),
            other => panic!("cap {cap}: {:?}", other.map(|_| ())),
        }
    }
}

/// `x' = 1 + x^2` has no equilibrium, so the start solve runs until its cap. The cancel flag
/// ends it.
#[test]
fn a_cancel_ends_the_start_solve() {
    let cancel = Arc::new(AtomicBool::new(false));
    let flag = Arc::clone(&cancel);
    let setter = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(50));
        flag.store(true, Ordering::Relaxed);
    });
    let mut m = from_text("par a=1\nx'=a+x*x\ndone\n");
    let setup = EpSetup::new(0, vec![1.0], vec![0.3]);
    let opts = Options {
        max_newton: 2_000_000_000,
        ..Options::default()
    };
    let r = continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {});
    setter.join().unwrap();
    assert!(
        matches!(r, Err(EngineError::Cancelled)),
        "{:?}",
        r.map(|_| ())
    );
}

/// The start of a delay equilibrium branch is the same kind of solve.
#[test]
fn a_rough_start_of_a_delay_equilibrium_branch_converges() {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", "par a=1\nx'=a-delay(x,1)^3\ndone\n".to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![1.0], vec![5.0]);
    let roots = pc_engine::RootOptions {
        n: 20,
        re_min: -1.0,
    };
    let opts = Options {
        max_steps: 2,
        ..Options::default()
    };
    let b = dde_continue_equilibrium(&mut m, &setup, &roots, &opts, &AtomicBool::new(false))
        .expect("the start converges");
    assert!((b.points[0].x[0] - 1.0).abs() < 1e-10);
}
