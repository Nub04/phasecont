//! The kept CUDA kernels under several threads (GX-13): one compile per kernel text, a kept
//! kernel does not wait for the list while another kernel compiles, a cancel during a compile
//! ends the run, and more models than are kept evict the oldest.
//!
//! The kept kernel is run while NVRTC works. While the driver loads the new module, a kept
//! kernel still waits, inside the driver (SPEC.md, the kept kernels).

mod common;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Barrier};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use common::*;
use pc_ensemble::cuda::{kept_kernels, kernel_compiles};
use pc_ensemble::device::{Backend, BackendState, DeviceInfo, find_device, list_devices};
use pc_ensemble::run::run_on;
use pc_ensemble::{EnsembleError, EnsembleResult, Method, Precision, Status};
use pc_ir::IrModel;

/// How many kernels a device keeps.
const KEPT: usize = 8;

fn bracketed(terms: &[String]) -> String {
    if terms.len() == 1 {
        return terms[0].clone();
    }
    let mid = terms.len() / 2;
    format!(
        "({}+{})",
        bracketed(&terms[..mid]),
        bracketed(&terms[mid..])
    )
}

/// A model whose kernel takes several seconds to compile: many divisions and no math call.
/// `salt` makes a text that the driver has not seen, so its disk cache does not help.
fn slow(salt: u128) -> IrModel {
    let mut src = String::new();
    for i in 0..5 {
        let terms: Vec<String> = (0..100)
            .map(|k| format!("(x{i}+{k})/(x{i}-{k}-0.5-{salt}e-30)"))
            .collect();
        src.push_str(&format!("x{i}'=-x{i}+{}*1e-6\n", bracketed(&terms)));
    }
    src.push_str("done\n");
    build_model(&src)
}

/// Decay with rate `a`: one kernel text for each `a`.
fn decay(a: f64) -> IrModel {
    build_model(&format!("x'=-{a}*x\ndone\n"))
}

fn go(
    device: &DeviceInfo,
    m: &IrModel,
    n: usize,
    cancel: &AtomicBool,
) -> Result<EnsembleResult, EnsembleError> {
    let x0: Vec<f64> = (0..64 * n).map(|k| 0.01 * (k % 17) as f64).collect();
    let j = job(
        m,
        64,
        &x0,
        &[],
        0.1,
        Method::Rk4 { dt: 0.025 },
        Precision::Double,
    );
    run_on(device, &j, cancel)
}

fn solo(device: &DeviceInfo, m: &IrModel, n: usize) -> Vec<u64> {
    let r = go(device, m, n, &NO_CANCEL()).expect("cuda run");
    assert!(r.status.iter().all(|s| *s == Status::Ok));
    bits(&r.states)
}

#[test]
fn several_threads_share_the_kept_kernels() {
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
    if !device.fp64 {
        return skip_gpu("cuda", "no double precision");
    }

    // Eight threads with one model: one compile, one result.
    let m = decay(1.25);
    let before = kernel_compiles();
    let gate = Barrier::new(8);
    let results: Vec<Vec<u64>> = std::thread::scope(|s| {
        let hs: Vec<_> = (0..8)
            .map(|_| {
                s.spawn(|| {
                    gate.wait();
                    solo(&device, &m, 1)
                })
            })
            .collect();
        hs.into_iter().map(|h| h.join().expect("thread")).collect()
    });
    assert_eq!(kernel_compiles() - before, 1);
    assert!(results.windows(2).all(|w| w[0] == w[1]));

    // Six threads with six models at once: six compiles, each the result of its own model.
    let models: Vec<IrModel> = (0..6).map(|k| decay(2.0 + f64::from(k))).collect();
    let before = kernel_compiles();
    let gate = Barrier::new(models.len());
    let together: Vec<Vec<u64>> = std::thread::scope(|s| {
        let hs: Vec<_> = models
            .iter()
            .map(|m| {
                let (gate, device) = (&gate, &device);
                s.spawn(move || {
                    gate.wait();
                    solo(device, m, 1)
                })
            })
            .collect();
        hs.into_iter().map(|h| h.join().expect("thread")).collect()
    });
    assert_eq!(kernel_compiles() - before, models.len());
    for (m, got) in models.iter().zip(&together) {
        assert_eq!(&solo(&device, m, 1), got);
    }
    // All six are still kept, so the solo runs compiled nothing.
    assert_eq!(kernel_compiles() - before, models.len());

    // A compile of some seconds: a kept kernel runs while NVRTC works, a second thread with the same
    // model waits for that one compile, and a cancel set meanwhile ends both runs.
    let salt = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("after 1970")
        .as_nanos()
        % 1_000_000_000;
    let big = Arc::new(slow(salt));
    let before = kernel_compiles();
    let cancel = AtomicBool::new(false);
    std::thread::scope(|s| {
        let first = s.spawn(|| go(&device, &big, 5, &cancel).map(|r| r.members));
        let began = Instant::now();
        while kernel_compiles() == before {
            assert!(began.elapsed() < Duration::from_secs(60), "no compile");
            std::thread::sleep(Duration::from_millis(5));
        }
        let second = s.spawn(|| go(&device, &big, 5, &cancel).map(|r| r.members));
        cancel.store(true, Ordering::SeqCst);
        let waited = Instant::now();
        let kept = solo(&device, &m, 1);
        let kept_took = waited.elapsed();
        assert_eq!(kept, results[0]);
        let still_compiling = !first.is_finished();
        for h in [first, second] {
            let got = h.join().expect("no panic");
            assert!(matches!(got, Err(EnsembleError::Cancelled)), "{got:?}");
        }
        let compile = began.elapsed();
        println!("big kernel {compile:?}, kept kernel beside it {kept_took:?}");
        assert!(
            still_compiling,
            "the big kernel was ready first: {compile:?}"
        );
        assert!(kept_took < compile / 2, "{kept_took:?} of {compile:?}");
    });
    assert_eq!(kernel_compiles() - before, 1, "the second run waited");
    // The kernel of the cancelled runs is kept.
    assert!(go(&device, &big, 5, &NO_CANCEL()).is_ok());
    assert_eq!(kernel_compiles() - before, 1);

    // Twenty models in a row: the list stays at its bound and drops the oldest.
    let models: Vec<IrModel> = (0..20).map(|k| decay(10.0 + f64::from(k))).collect();
    let before = kernel_compiles();
    let first: Vec<Vec<u64>> = models.iter().map(|m| solo(&device, m, 1)).collect();
    assert_eq!(kernel_compiles() - before, models.len());
    assert_eq!(kept_kernels(0), KEPT);
    assert_eq!(solo(&device, &models[19], 1), first[19]);
    assert_eq!(kernel_compiles() - before, models.len());
    assert_eq!(solo(&device, &models[0], 1), first[0]);
    assert_eq!(kernel_compiles() - before, models.len() + 1);
}
