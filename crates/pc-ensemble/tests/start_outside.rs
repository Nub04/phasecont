//! A member that starts outside Bounds counts as stopped at the start (enscpu-5), on the CPU,
//! in the kernel text and on a CUDA device alike.

mod common;

use common::shim::check;
use common::*;
use pc_ensemble::device::{Backend, BackendState, find_device, list_devices};
use pc_ensemble::order::{REPAY, set_repay_factor};
use pc_ensemble::run::run_on;
use pc_ensemble::{EnsembleResult, Job, Method, Output, Params, Precision, StackLayout, Status};

/// Halves each iterate.
const HALF_MAP: &str = "x(t+1)=0.5*x\ndone\n";

/// The second member starts outside bounds 1.5 and every first step lands it inside; the
/// third starts outside on the negative side.
const X0: [f64; 3] = [1.0, 2.0, -40.0];

fn check_stopped(r: &EnsembleResult, t0: f64, p: Precision) {
    let t0 = match p {
        Precision::Double => t0,
        Precision::Single => f64::from(t0 as f32),
    };
    assert_eq!(
        r.status,
        [Status::Ok, Status::Bounds, Status::Bounds],
        "{p:?}"
    );
    for m in 1..3 {
        assert_eq!((r.accepted[m], r.rejected[m]), (0, 0), "member {m}");
        assert_eq!(r.t_reached[m].to_bits(), t0.to_bits(), "member {m}");
    }
    let per = r.states.len() / 3;
    assert!(r.states[..per].iter().all(|v| v.is_finite()));
    assert!(r.states[per..].iter().all(|v| v.is_nan()), "{:?}", r.states);
}

fn jobs<'a>(
    decay: &'a pc_ir::IrModel,
    half: &'a pc_ir::IrModel,
    p: Precision,
) -> Vec<(&'static str, Job<'a>)> {
    let dp5 = match p {
        Precision::Double => DP5_STD,
        Precision::Single => DP5_SINGLE,
    };
    let mut out = Vec::new();
    for (name, m, t0, t1, method) in [
        ("rk4", decay, 0.1, 2.1, Method::Rk4 { dt: 1.0 }),
        ("dp5", decay, 0.1, 2.1, dp5),
        ("iter", half, 1.0, 4.0, Method::Iter),
    ] {
        let params: &[f64] = if name == "iter" { &[] } else { &[1.0] };
        let mut j = job(m, 3, &X0, params, t1, method, p);
        j.t0 = t0;
        j.bounds = 1.5;
        j.output = Output::Samples(vec![t0 + 1.0, t1]);
        out.push((name, j));
    }
    out
}

#[test]
fn a_start_outside_bounds_stops_the_member_at_t0() {
    let (decay, half) = (build_model(DECAY), build_model(HALF_MAP));
    for p in [Precision::Double, Precision::Single] {
        for (name, j) in jobs(&decay, &half, p) {
            eprintln!("cpu {name} {p:?}");
            check_stopped(&run(&j), j.t0, p);
        }
    }
}

#[test]
fn the_kernel_text_gets_the_same_stopped_members() {
    let (decay, half) = (build_model(DECAY), build_model(HALF_MAP));
    for p in [Precision::Double, Precision::Single] {
        for (name, j) in jobs(&decay, &half, p) {
            let Some(r) = check(name, &j) else {
                return;
            };
            check_stopped(&r, j.t0, p);
        }
    }
}

/// Lane groups of the CPU RK4 loop with stopped members inside them.
#[test]
fn a_full_lane_group_goes_on_around_the_stopped_members() {
    let decay = build_model(DECAY);
    let x0: Vec<f64> = (0..64)
        .map(|i| if i % 5 == 0 { 3.0 } else { 0.5 })
        .collect();
    let mut j = job(
        &decay,
        64,
        &x0,
        &[1.0],
        1.0,
        Method::Rk4 { dt: 0.1 },
        Precision::Double,
    );
    j.bounds = 1.5;
    let r = run(&j);
    let mut alone = job(
        &decay,
        1,
        &[0.5],
        &[1.0],
        1.0,
        Method::Rk4 { dt: 0.1 },
        Precision::Double,
    );
    alone.bounds = 1.5;
    let one = run(&alone);
    for i in 0..64 {
        if i % 5 == 0 {
            assert_eq!((r.status[i], r.accepted[i]), (Status::Bounds, 0), "{i}");
        } else {
            assert_eq!((r.status[i], r.accepted[i]), (Status::Ok, 10), "{i}");
            assert_eq!(r.states[i].to_bits(), one.states[0].to_bits(), "{i}");
        }
    }
}

#[test]
fn a_cuda_device_stops_the_same_members() {
    let state = list_devices()
        .backends
        .iter()
        .find(|(b, _)| *b == Backend::Cuda)
        .map(|(_, s)| s.clone())
        .expect("cuda is listed");
    let device = match state {
        BackendState::Available => find_device(Backend::Cuda, 0).expect("device 0"),
        BackendState::Unavailable(why) => return skip_gpu("cuda", &why),
        BackendState::NotBuilt => return skip_gpu("cuda", "not built into this binary"),
    };
    let (decay, half) = (build_model(DECAY), build_model(HALF_MAP));
    for p in [Precision::Double, Precision::Single] {
        for (name, j) in jobs(&decay, &half, p) {
            eprintln!("cuda {name} {p:?}");
            let r = run_on(&device, &j, &NO_CANCEL()).expect("the job runs on the device");
            check_stopped(&r, j.t0, p);
            // The step size of DP5 comes from `pow`, which a device rounds in its own way.
            if name != "dp5" {
                assert_eq!(bits(&r.states), bits(&run(&j).states), "{name} {p:?}");
            }
        }
    }
}

/// Puts the factor of the compile gate back, also when the test panics.
struct Reset;

impl Drop for Reset {
    fn drop(&mut self) {
        set_repay_factor(REPAY);
    }
}

/// A recursive decay `x' = -x` whose right-hand side takes k + 1 frames, with k per member.
const DEEP_DECAY: &str = "par k=3\ns(n)=if(n<1)then(0)else(1+s(n-1))\nx'=-s(k)*x/k\ndone\n";

/// A device may run the members in another order (a warp stack sorts them by depth), and a
/// stopped member must stay the one that started outside. The second job has none left.
#[test]
fn a_cuda_device_keeps_the_stopped_members_in_their_places() {
    let state = list_devices()
        .backends
        .iter()
        .find(|(b, _)| *b == Backend::Cuda)
        .map(|(_, s)| s.clone())
        .expect("cuda is listed");
    let device = match state {
        BackendState::Available => find_device(Backend::Cuda, 0).expect("device 0"),
        BackendState::Unavailable(why) => return skip_gpu("cuda", &why),
        BackendState::NotBuilt => return skip_gpu("cuda", "not built into this binary"),
    };
    let m = build_model(DEEP_DECAY);
    const N: usize = 4096;
    let k: Vec<f64> = (0..N).map(|i| (1 + (i * 37) % 251) as f64).collect();
    let some: Vec<f64> = (0..N)
        .map(|i| {
            if i % 7 == 3 {
                2.0
            } else {
                1.0 - 1e-4 * (i % 13) as f64
            }
        })
        .collect();
    let all = vec![3.0; N];
    // With the factor at 0 `auto` passes its compile gate once the member kernel is kept,
    // so it sorts the members by depth and puts them back afterwards.
    let _reset = Reset;
    set_repay_factor(0.0);
    for x0 in [&some, &all] {
        for stack in [StackLayout::Member, StackLayout::Warp, StackLayout::Auto] {
            let mut j = job(
                &m,
                N,
                x0,
                &[],
                1.0,
                Method::Rk4 { dt: 0.1 },
                Precision::Double,
            );
            j.params = Params::PerMember(&k);
            j.bounds = 1.5;
            j.stack = stack;
            let want = run(&j);
            let got = run_on(&device, &j, &NO_CANCEL()).expect("the job runs on the device");
            eprintln!(
                "cuda {stack:?} ran {:?} sorted {}",
                got.label.stack_ran, got.label.sorted
            );
            assert_eq!(got.status, want.status, "{stack:?}");
            assert_eq!(got.accepted, want.accepted, "{stack:?}");
            assert_eq!(bits(&got.t_reached), bits(&want.t_reached), "{stack:?}");
            assert_eq!(bits(&got.states), bits(&want.states), "{stack:?}");
            if stack == StackLayout::Auto {
                assert!(got.label.sorted, "the members ran in another order");
            }
            let stopped = got.status.iter().filter(|&&s| s == Status::Bounds).count();
            assert_eq!(stopped, x0.iter().filter(|&&v| v > 1.5).count());
        }
    }
}
