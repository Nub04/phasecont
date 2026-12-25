//! A cycle branch whose first orbit from a Hopf point is not found says what to try.

use pc_engine::{
    CycleStart, EngineError, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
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

/// The Brusselator with both states times `s`, from its Hopf point at b = 2. A run with the
/// default H0 takes a first amplitude of the size of the states when it has to (the tests of
/// `hopf_scale`), so the failures here are runs that give an H0 of their own.
fn run(s: f64, h0: Option<f64>) -> Result<usize, EngineError> {
    let src = format!("par a=1, b=3, s={s}\nx'=s*a-(b+1)*x+x^2*y/s^2\ny'=b*x-x^2*y/s^2\ndone\n");
    let mut m = from_text(&src);
    let start = CycleStart::Hopf(HopfStart {
        free: 1,
        params: vec![1.0, 2.0, s],
        u0: vec![s, 2.0 * s],
        ntst: 20,
        ncol: 4,
    });
    let mut opts = Options {
        bounds: (1.0, 3.0),
        max_steps: 5,
        ..Options::default()
    };
    opts.h0 = h0.unwrap_or(opts.h0);
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .map(|b| b.points.len())
}

const HINT: &str =
    "if the states are far from 1 in size, set H0 to about 0.01 of their size or rescale the model";

#[test]
fn large_states_name_h0_and_rescaling() {
    let e = run(1e5, Some(0.009)).expect_err("the start fails");
    assert!(matches!(e, EngineError::NewtonFailed { .. }), "{e:?}");
    let t = e.to_string();
    assert!(
        t.starts_with("Newton failed after 6 iterations, residual "),
        "{t}"
    );
    assert!(t.contains(HINT) && !t.contains("NaN"), "{t}");
}

#[test]
fn small_states_name_h0_and_rescaling() {
    let e = run(1e-6, Some(0.009)).expect_err("the start fails");
    let t = e.to_string();
    assert!(t.contains(HINT), "{t}");
}

/// The advice works: with H0 at 0.01 of the size of the states both runs start.
#[test]
fn the_advised_first_step_starts_the_branch() {
    assert!(run(1e5, Some(1e3)).expect("large states") > 1);
    assert!(run(1e-6, Some(2e-8)).expect("small states") > 1);
}
