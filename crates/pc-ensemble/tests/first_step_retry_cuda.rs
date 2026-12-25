//! A DP5 member repeats the trial point of its starting step when the model overflows there,
//! with the rule of `pc_engine::integrate`, so the member equals its `simulate` run.

mod common;

use common::shim::check;
use common::*;
use pc_engine::{Branch, IvpOptions, IvpSetup, StopReason, integrate};
use pc_ensemble::device::{Backend, find_device};
use pc_ensemble::run::run_on;
use pc_ensemble::{Job, Method, Params, Precision, Status};
use pc_ir::EntryKind;

/// The solution is `x = 1 + t` up to `t = 0.004`; the trial point `x = 1.01` overflows.
const EDGE: &str = "x'=1+exp(1000000*(x-1.005))\ndone\n";
/// The same through a recursive function, so the kernel runs its call tape.
const EDGE_CALLS: &str =
    "par n=3\ns(m)=if(m<1)then(0)else(1+s(m-1))\nx'=s(n)/3+exp(1000000*(x-1.005))\ndone\n";
/// A circle of radius 1. The trial point, one Euler step, lies outside radius^2 = 1.00008.
const RING: &str = "x'=v\nv'=-x\nz'=exp(1000000000*(x*x+v*v-1.00008))\ndone\n";

fn simulate(src: &str, x0: &[f64], p: &[f64], t0: f64, t1: f64) -> Branch {
    let mut model = engine_model(src);
    let setup = IvpSetup {
        x0: x0.to_vec(),
        params: p.to_vec(),
        t0,
        t1,
        n_aux: 0,
    };
    let opts = IvpOptions {
        rtol: 1e-8,
        atol: 1e-10,
        max_steps: 1_000_000,
        hmax: f64::INFINITY,
    };
    integrate(model.as_mut(), &setup, &opts, &NO_CANCEL(), &mut |_| {}).expect("integrate")
}

/// Equal up to the last bits: the three may take another `pow` for their step sizes.
fn close(what: &str, got: &[f64], want: &[f64]) {
    for (g, w) in got.iter().zip(want) {
        let same = g.to_bits() == w.to_bits() || (g - w).abs() <= 1e-12 * w.abs();
        assert!(same, "{what}: {g} vs {w}");
    }
}

/// The CPU member takes the steps of `simulate` and ends on its state, and the C text of the
/// kernel equals the CPU bit for bit, as does a CUDA device up to its own `pow`. The last bits of
/// the state may differ from `simulate`, which may take another `pow` for its step sizes.
fn equals_simulate(what: &str, src: &str, x0: &[f64], p: &[f64], t1: f64) {
    let m = build_model(src);
    let j = job(&m, 1, x0, p, t1, DP5_STD, Precision::Double);
    let r = run(&j);
    let b = simulate(src, x0, p, 0.0, t1);
    let last = b.points.last().expect("points");
    assert_eq!(r.status[0], Status::Ok, "{what}");
    assert_eq!(r.accepted[0] as usize, b.points.len() - 1, "{what}");
    close(what, r.state(0, 0), &last.u);
    check(what, &j);
    on_cuda(what, &j);
}

fn on_cuda(what: &str, j: &Job) {
    let device = match find_device(Backend::Cuda, 0) {
        Ok(d) => d,
        Err(why) => return skip_gpu("cuda", &why),
    };
    let want = run(j);
    let got = run_on(&device, j, &NO_CANCEL()).expect("cuda run");
    assert_eq!(got.status, want.status, "{what}");
    assert_eq!(got.accepted, want.accepted, "{what}");
    assert_eq!(got.rejected, want.rejected, "{what}");
    // The device has its own `pow`, so the last bits of the step sizes may differ.
    close(what, &got.states, &want.states);
}

/// The first trial step reaches past the end of the run, so the repeat is cut to end there.
#[test]
fn a_trial_point_that_overflows_past_the_end_is_repeated_at_the_end() {
    equals_simulate("retry-cut", EDGE, &[1.0], &[], 0.004);
    let r = run(&job(
        &build_model(EDGE),
        1,
        &[1.0],
        &[],
        0.004,
        DP5_STD,
        Precision::Double,
    ));
    assert!((r.state(0, 0)[0] - 1.004).abs() < 1e-8);
}

/// The first trial step lies inside the run, so each repeat is a fifth as long.
#[test]
fn a_trial_point_that_overflows_inside_the_run_is_repeated_shorter() {
    equals_simulate("retry-shorter", RING, &[0.6, 0.8, 0.0], &[], 0.5);
}

#[test]
fn a_call_tape_repeats_the_trial_point_too() {
    equals_simulate("retry-calls", EDGE_CALLS, &[1.0], &[3.0], 0.004);
}

#[test]
fn single_precision_repeats_the_trial_point_too() {
    let m = build_model(EDGE);
    let x0 = [1.0, 0.9];
    let j = job(&m, 2, &x0, &[], 0.004, DP5_SINGLE, Precision::Single);
    let r = run(&j);
    assert_eq!(r.status, [Status::Ok, Status::Ok]);
    assert!((r.state(0, 0)[0] - 1.004).abs() < 1e-5);
    check("retry-single", &j);
    on_cuda("retry-single", &j);
}

/// Members beside one that repeats its trial point keep their own start.
#[test]
fn only_the_member_that_overflows_repeats() {
    let m = build_model(EDGE);
    let x0 = [0.5, 1.0, 0.7];
    let j = job(&m, 3, &x0, &[], 0.004, DP5_STD, Precision::Double);
    let r = run(&j);
    for (i, &a) in x0.iter().enumerate() {
        let one = run(&job(&m, 1, &[a], &[], 0.004, DP5_STD, Precision::Double));
        assert_eq!(r.status[i], Status::Ok, "member {i}");
        assert_eq!(bits(r.state(i, 0)), bits(one.state(0, 0)), "member {i}");
    }
    check("retry-mixed", &j);
    on_cuda("retry-mixed", &j);
}

/// A trial point that no shorter step mends ends the member at `t0`, as `simulate` stops.
/// The later trial points give NaN, which alone would not stop the member.
#[test]
fn a_trial_point_that_never_gets_finite_stops_the_member() {
    let src = "x'=1+exp(1000000*(x-1.005))+sqrt((x-1)*(x-1.005))\ndone\n";
    let m = build_model(src);
    let mut j = job(&m, 1, &[1.0], &[], 1.004, DP5_STD, Precision::Double);
    j.t0 = 1.0;
    j.params = Params::Shared(&[]);
    let r = run(&j);
    assert_eq!(r.status[0], Status::NonFinite);
    assert_eq!((r.accepted[0], r.rejected[0]), (0, 0));
    let b = simulate(src, &[1.0], &[], 1.0, 1.004);
    assert!(matches!(b.stop, StopReason::Error(_)), "{:?}", b.stop);
    assert_eq!(b.points.len(), 1);
    check("retry-never", &j);
    on_cuda("retry-never", &j);
}

/// A trial point with an infinity and a NaN is not repeated: the NaN hides the infinity, and
/// such a member starts with the step of the first derivative, as before. `simulate` repeats
/// such a point, so its first step is another one.
#[test]
fn a_trial_point_with_a_nan_keeps_the_step_it_had() {
    // A circle of radius 1 at speed 10. Outside radius^2 = 1.0001, z' is NaN and w' infinite.
    let src = "x'=10*v\nv'=-10*x\nz'=0.001*sqrt(1.0001-x*x-v*v)\nw'=exp(100000000*(x*x+v*v-1.0001))\ndone\n";
    let x0 = [0.6, 0.8, 1.0, 1.0];
    let (rtol, atol) = (1e-10, 1e-12);

    // The starting step of Hairer, Nørsett and Wanner, by hand.
    let mut model = engine_model(src);
    let mut f0 = [0.0; 4];
    model
        .eval(&EntryKind::F, &x0, &[0.0], &[], &mut f0)
        .expect("f0");
    let norm = |v: &[f64]| {
        v.iter()
            .zip(&x0)
            .map(|(v, x)| (v / (atol + rtol * x.abs())).powi(2))
            .sum::<f64>()
            .sqrt()
    };
    let h0 = 0.01 * norm(&x0) / norm(&f0);
    let trial: Vec<f64> = x0.iter().zip(f0).map(|(x, f)| x + h0 * f).collect();
    let mut f1 = [0.0; 4];
    assert!(
        model
            .eval(&EntryKind::F, &trial, &[h0], &[], &mut f1)
            .is_err()
    );
    assert!(f1[2].is_nan() && f1[3].is_infinite(), "{f1:?}");
    // The first step when the trial point gives no second derivative.
    let h1 = pc_ir::hostmath::powf(0.01 / norm(&f0), 0.2);
    assert!(h1 < 100.0 * h0);

    let m = build_model(src);
    let method = Method::Dp5 {
        rtol,
        atol,
        hmax: f64::INFINITY,
    };
    let mut j = job(&m, 1, &x0, &[], 0.05, method, Precision::Double);
    assert_eq!(run(&j).status[0], Status::Ok);
    check("retry-nan", &j);
    on_cuda("retry-nan", &j);

    // One accepted step, with none rejected, ends at the first step.
    j.max_steps = 1;
    let r = run(&j);
    assert_eq!((r.accepted[0], r.rejected[0]), (1, 0));
    let got = r.t_reached[0];
    assert!((got - h1).abs() <= 1e-12 * h1, "{got} vs {h1}");
    let b = simulate(src, &x0, &[], 0.0, 0.05);
    assert!((b.points[1].h - h1).abs() > 0.1 * h1, "{}", b.points[1].h);
}
