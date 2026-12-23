//! What the engine says when a switch is refused: the text names what to change.

mod common;

use common::load;
use pc_engine::{EngineError, EpSetup, Evaluator, Options, Run, RunSpec, RunState};

#[test]
fn a_switch_at_a_missing_special_says_what_to_change() {
    // The pitchfork of Lorenz at r = 1 lies past the bound.
    let (model, info) = load("lorenz");
    let setup = EpSetup::new(1, vec![10.0, 0.5, 8.0 / 3.0], vec![0.0; 3]);
    let opts = Options {
        h0: 0.05,
        hmax: 0.05,
        bounds: (f64::NEG_INFINITY, 0.8),
        ..Options::default()
    };
    let mut spec = RunSpec::new(model, info, Evaluator::Jit, setup, opts);
    spec.switch_at = Some("BP1".into());
    let st = Run::start(spec).join();
    let RunState::Failed(EngineError::BadProblem(text)) = st.state else {
        panic!("{:?}", st.state);
    };
    assert_eq!(
        text,
        "no special point BP1 to switch at: the first branch ended without it; give wider \
         bounds or more steps, or a start from which the direction reaches it (a run without \
         switch shows the labels)"
    );
}
