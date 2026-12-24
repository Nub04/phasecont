//! A cancel request ends a run whose model is inside one long evaluation of a recursive
//! function (SPEC 8af-5).

use pc_engine::{
    EpSetup, Evaluator, IvpOptions, Options, Run, RunKind, RunSpec, RunState, StopReason, ThinRule,
};
use pc_ode::{MapLoader, Severity, SourceMap, load};
use std::time::{Duration, Instant};

/// `fib(45)` makes about 3.7e9 calls, minutes of work in one evaluation.
const FIB: &str = "fib(n)=if(n<2)then(n)else(fib(n-1)+fib(n-2))\n\
    par a=1,k=45\n\
    x'=a-x+1e-20*fib(k)\n\
    init x=1\n\
    done\n";

fn cancel_ends_the_run(evaluator: Evaluator, kind: RunKind) {
    let mut map = SourceMap::new();
    let top = map.add("fib.ode", FIB);
    let loaded = load(top, &mut map, &mut MapLoader::new());
    assert!(
        loaded
            .diagnostics
            .iter()
            .all(|d| d.severity != Severity::Error)
    );
    let setup = EpSetup::new(0, vec![1.0, 45.0], vec![1.0]);
    let mut spec = RunSpec::new(
        loaded.expanded,
        loaded.info,
        evaluator.clone(),
        setup,
        Options::default(),
    );
    spec.kind = kind;
    let what = format!("{evaluator:?}, {:?}", std::mem::discriminant(&spec.kind));
    let mut run = Run::start(spec);
    std::thread::sleep(Duration::from_millis(500));
    run.cancel();
    let asked = Instant::now();
    while run.poll().state == RunState::Running {
        if asked.elapsed() > Duration::from_secs(20) {
            // Dropping the run would wait for the worker, which is what hangs.
            std::mem::forget(run);
            panic!("{what}: the run did not end 20 s after the cancel");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    run.wait();
    assert_eq!(run.poll().state, RunState::Cancelled, "{what}");
    assert_eq!(run.stop(0), Some(StopReason::Cancelled), "{what}");
}

fn kinds() -> [RunKind; 3] {
    [
        RunKind::Ep,
        RunKind::Ivp {
            tspan: [0.0, 1.0],
            opts: IvpOptions::default(),
            n_aux: 0,
            thin: None,
            thin_rule: ThinRule::default(),
        },
        RunKind::Iter {
            n: [0, 10],
            n_aux: 0,
        },
    ]
}

#[test]
fn cancel_ends_a_branching_recursion_on_the_jit() {
    for kind in kinds() {
        cancel_ends_the_run(Evaluator::Jit, kind);
    }
}

#[test]
fn cancel_ends_a_branching_recursion_on_the_interpreter() {
    for kind in kinds() {
        cancel_ends_the_run(Evaluator::Fallback, kind);
    }
}
