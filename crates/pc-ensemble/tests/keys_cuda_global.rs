//! The depth keys from the key kernel when the run's kernels use the global scratch layout
//! (SPEC section 8af-5): the key kernel then takes its state and stage vector from a device
//! buffer indexed by the thread, not from private arrays, and its keys must still be the CPU
//! keys. The models have 3 states and a depth that follows the state, so a thread that read
//! or wrote another thread's rows of the buffer would change a key.
//!
//! A machine with no CUDA device skips with a `SKIPPED` line, and `PC_REQUIRE_GPU=cuda` turns
//! the skip into a failure. `force_layout` is a process-wide switch, so this file has one test.

mod common;

use std::sync::atomic::AtomicBool;

use common::*;
use pc_ensemble::cuda::{device_keys, force_layout};
use pc_ensemble::device::{Backend, BackendState, find_device, list_devices};
use pc_ensemble::kernel::Layout;
use pc_ensemble::order::depth_keys;
use pc_ensemble::{Job, Method, Params, Precision, Tape};

/// The depth follows both of the first two states, and the third state is coupled in.
const DRIFT3: &str = "par w=1\ns(m)=if(m<1)then(0)else(1+s(m-1))\n\
x'=w+1e-12*s(flr(900*(1+sin(x)))+flr(900*(1+sin(y))))\n\
y'=-y*1e-12+1e-12*s(flr(700*(1+cos(z))))\n\
z'=0.5*x-0.25*z\ndone\n";
const SUM3: &str = "par n=0\ns(m)=if(m<1)then(0)else(1+s(m-1))\n\
x'=-x*(1+s(n))/(1+n)\ny'=-y*(1+s(n))/(2+n)\nz'=-z*(1+s(n))/(3+n)\ndone\n";

/// Puts the layout choice back to the size rule, also when the test panics.
struct Reset;

impl Drop for Reset {
    fn drop(&mut self) {
        force_layout(None);
    }
}

/// A fixed number in [0, 1) for member `i`.
fn u(i: usize) -> f64 {
    ((i as u64 * 2_654_435_761) % 4_294_967_296) as f64 / 4_294_967_296.0
}

fn same_keys(device: &pc_ensemble::device::DeviceInfo, what: &str, j: &Job, chunks: &[usize]) {
    let tape = Tape::build(j.model).expect("tape");
    let want = depth_keys(&tape, j, &AtomicBool::new(false))
        .expect("cpu keys")
        .expect("a tape with calls");
    for &chunk in chunks {
        let got = device_keys(device, j, chunk)
            .unwrap_or_else(|e| panic!("{what} chunk {chunk}: the key kernel failed: {e}"))
            .expect("a tape with calls");
        assert_eq!(got.len(), want.len(), "{what} chunk {chunk}: length");
        if let Some(m) = (0..want.len()).find(|&m| got[m] != want[m]) {
            panic!(
                "{what} chunk {chunk}: member {m} has device key {:?} and CPU key {:?}",
                got[m], want[m]
            );
        }
    }
}

#[test]
fn the_key_kernel_gives_the_cpu_keys_under_the_global_layout() {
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
    eprintln!("cuda device 0: {} ({})", device.name, device.driver);
    let _reset = Reset;
    force_layout(Some(Layout::Global));
    let mut precisions = vec![Precision::Single];
    if device.fp64 {
        precisions.push(Precision::Double);
    } else {
        eprintln!("SKIPPED: double precision, which this device does not have");
    }
    let rk4 = Method::Rk4 { dt: 0.05 };
    let members = 700;
    let chunks = [1, 7, 32, 33, 300, members];

    let drift = build_model(DRIFT3);
    let x0: Vec<f64> = (0..members)
        .flat_map(|i| [6.0 * u(i * 3 + 1), 6.0 * u(i * 7 + 2), 6.0 * u(i * 13 + 3)])
        .collect();
    let w: Vec<f64> = (0..members).map(|i| 0.5 + 2.5 * u(i)).collect();
    let sum = build_model(SUM3);
    let sum_x0: Vec<f64> = (0..members)
        .flat_map(|i| [0.5 + u(i * 3 + 1), 1.0 + u(i * 5 + 2), 2.0 + u(i * 9 + 3)])
        .collect();
    let depth: Vec<f64> = (0..members)
        .map(|i| match i % 7 {
            0 => 0.0,
            1 => 4095.0,
            2 => 4096.0,
            _ => (u(i) * 3000.0).floor(),
        })
        .collect();

    for &p in &precisions {
        let mut j = job(&drift, members, &x0, &[], 0.5, rk4, p);
        j.params = Params::PerMember(&w);
        same_keys(&device, &format!("drift3 {}", p.name()), &j, &chunks);

        let mut j = job(&sum, members, &sum_x0, &[], 0.2, rk4, p);
        j.params = Params::PerMember(&depth);
        same_keys(&device, &format!("sum3 {}", p.name()), &j, &chunks);
    }
}
