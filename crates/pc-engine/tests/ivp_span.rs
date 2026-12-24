//! A span whose length is not finite must not loop without end.

use pc_engine::{EngineError, Evaluator, IvpOptions, IvpSetup, StopReason, build, integrate};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use std::time::Duration;

/// The end of the run over `[t0, t1]`, or a failure when it does not end.
fn stop_of(src: &'static str, t0: f64, t1: f64, tol: f64) -> (StopReason, usize) {
    let (send, receive) = mpsc::channel();
    let cancel = Arc::new(AtomicBool::new(false));
    let flag = Arc::clone(&cancel);
    std::thread::spawn(move || {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
        let setup = IvpSetup {
            x0: vec![1.0],
            params: Vec::new(),
            t0,
            t1,
            n_aux: 0,
        };
        let opts = IvpOptions {
            rtol: tol,
            atol: tol,
            ..IvpOptions::default()
        };
        let b = integrate(&mut *m, &setup, &opts, &flag, &mut |_| {}).expect("the run starts");
        let _ = send.send((b.stop, b.points.len()));
    });
    receive
        .recv_timeout(Duration::from_secs(20))
        .unwrap_or_else(|_| {
            cancel.store(true, Ordering::Relaxed);
            panic!("the run over [{t0}, {t1}] did not end")
        })
}

#[test]
fn a_span_that_overflows_ends_at_once() {
    for (t0, t1) in [(-1e308, 1e308), (1e308, -1e308)] {
        // A tolerance this small over so slow a rate makes the starting step infinite, and
        // the probe there gives NaN.
        assert_eq!(
            stop_of("x'=-1e-150*x\ninit x=1\ndone\n", t0, t1, 1e-300),
            (StopReason::Error(EngineError::NotFinite("F".into())), 1),
            "[{t0}, {t1}]"
        );
        // Here the squares of the starting step overflow. The step is found and is too
        // small for a time of 1e308.
        assert_eq!(
            stop_of("x'=-x\ninit x=1\ndone\n", t0, t1, 1e-300),
            (StopReason::StepTooSmall, 1),
            "[{t0}, {t1}]"
        );
        // With ordinary tolerances the run ended this way before, and still does.
        assert_eq!(
            stop_of("x'=0\ninit x=1\ndone\n", t0, t1, 1e-8),
            (StopReason::StepTooSmall, 1),
            "[{t0}, {t1}]"
        );
    }
}
