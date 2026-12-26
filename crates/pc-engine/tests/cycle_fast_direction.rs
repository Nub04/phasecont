//! A cycle with a direction that relaxes much faster than a mesh interval. Gauss
//! collocation gives a multiplier near 1 or -1 where it is 0 or very large, so the run
//! must say so, and it must say nothing where the numbers are right.

mod common;

use common::load_in;
use pc_engine::{Branch, CycleStart, Evaluator, HopfStart, Options, build, continue_cycle};
use std::sync::atomic::AtomicBool;

/// The branch of the model `name` from the Hopf point at `params[free] = 0`.
fn branch(name: &str, params: &[f64], u0: &[f64], mesh: (usize, usize), opts: Options) -> Branch {
    let (model, info) = load_in("tests/models-cycles", name);
    let mut model = build(&model, &info, Evaluator::Jit).unwrap();
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: params.to_vec(),
        u0: u0.to_vec(),
        ntst: mesh.0,
        ncol: mesh.1,
    });
    let cancel = AtomicBool::new(false);
    continue_cycle(model.as_mut(), &start, &opts, &cancel, &mut |_| ()).unwrap()
}

/// The first 12 steps from al = 0.
fn short() -> Options {
    Options {
        bounds: (-1.0, 1.0),
        hmax: 0.1,
        max_steps: 12,
        ..Options::default()
    }
}

/// The branch of `fast_relax`, with the third rate `r`.
fn run(r: f64, ntst: usize, ncol: usize) -> Branch {
    let mesh = (ntst, ncol);
    branch("fast_relax", &[0.0, r], &[0.0, 0.0, 1.0], mesh, short())
}

const TEXT: &str = "a Floquet multiplier is wrong";

/// The warnings of `b` about a wrong multiplier.
fn wrong(b: &Branch) -> Vec<&String> {
    b.warnings.iter().filter(|w| w.contains(TEXT)).collect()
}

/// One warning, which names the multiplier and says what to do.
fn assert_named(b: &Branch, what: &str) {
    assert!(b.points.len() > 5, "{what}: {} points", b.points.len());
    let w = wrong(b);
    assert_eq!(w.len(), 1, "{what}: {:?}", b.warnings);
    assert!(w[0].contains("the first is the one shown as"), "{}", w[0]);
    assert!(w[0].contains("Increase NTST"), "{}", w[0]);
}

#[test]
fn a_direction_too_fast_for_the_mesh_is_named() {
    for (r, ntst, ncol) in [(1e3, 20, 4), (1e5, 20, 4), (1e7, 20, 4), (1e5, 21, 3)] {
        let b = run(r, ntst, ncol);
        assert_named(&b, &format!("r={r} ntst={ntst} ncol={ncol}"));
    }
}

#[test]
fn a_direction_that_the_mesh_follows_gives_no_warning() {
    for r in [1.0, 10.0, 20.0] {
        let b = run(r, 20, 4);
        assert!(b.points.len() > 5, "r={r}: {} points", b.points.len());
        assert!(b.warnings.is_empty(), "r={r}: {:?}", b.warnings);
    }
}

#[test]
fn a_contracting_and_an_expanding_direction_do_not_cancel() {
    for r in [1e3, 1e5] {
        let u0 = [0.0, 0.0, 1.0, 1.0];
        let b = branch("opposite_rates", &[0.0, r], &u0, (20, 4), short());
        assert_named(&b, &format!("opposite_rates r={r}"));
        let u0 = [0.0, 0.0, 2.0, 0.0];
        let b = branch("opposite_mixed", &[0.0, r], &u0, (20, 4), short());
        assert_named(&b, &format!("opposite_mixed r={r}"));
    }
}

/// The third multiplier exp(-k T) is right to many digits at every point, and the only
/// one that is off is near 1e-15.
#[test]
fn a_slow_state_beside_a_relaxation_oscillation_is_not_doubted() {
    let opts = Options {
        bounds: (-1.0, 30.0),
        hmax: 2.0,
        max_steps: 200,
        ..Options::default()
    };
    for ntst in [40, 80] {
        let b = branch(
            "relax_slow",
            &[0.0, 0.2],
            &[0.0; 3],
            (ntst, 4),
            opts.clone(),
        );
        assert!(b.points.len() > 50, "ntst={ntst}: {}", b.points.len());
        assert!(wrong(&b).is_empty(), "ntst={ntst}: {:?}", wrong(&b));
    }
}

/// Strong one-way couplings make the length of a right eigenvector vary a great deal
/// along the cycle. That is not a fast direction.
#[test]
fn strongly_driven_linear_states_are_not_doubted() {
    for (ntst, ncol) in [(20, 2), (10, 3), (20, 4)] {
        let params = [0.0, 10.0, -0.3, 30.0];
        let b = branch("sheared_linear", &params, &[0.0; 5], (ntst, ncol), short());
        assert!(b.points.len() > 5, "{} points", b.points.len());
        assert!(wrong(&b).is_empty(), "{ntst} {ncol}: {:?}", wrong(&b));
    }
}
