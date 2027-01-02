//! Runs on one model handle share the compiled code of the handle, through the table from
//! `pc_api_v1()`. They must have the bits of runs that compile for themselves, whatever ran
//! before them, beside them or while the handle was freed.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use std::ffi::{CStr, CString, c_char};
use std::ptr;
use std::sync::{Arc, Barrier};
use std::time::{Duration, Instant};

use pckern::{PcApiV1, pc_api_v1};
use serde_json::Value;

const ML: &str = "par I=100,phi=0.04\npar C=20,gL=2,gK=8,gCa=4.4\npar vL=-60,vK=-84,vCa=120\n\
par v1=-1.2,v2=18,v3=2,v4=30\n\
minf=0.5*(1+tanh((v-v1)/v2))\nwinf=0.5*(1+tanh((v-v3)/v4))\ntauw=1/cosh((v-v3)/(2*v4))\n\
v'=(I-gL*(v-vL)-gK*w*(v-vK)-gCa*minf*(v-vCa))/C\nw'=phi*(winf-w)/tauw\n\
init v=-20,w=0.1\ndone\n";
const ML_P: [f64; 13] = [
    100.0, 0.04, 20.0, 2.0, 8.0, 4.4, -60.0, -84.0, 120.0, -1.2, 18.0, 2.0, 30.0,
];
const ML_U0: [f64; 2] = [-20.0, 0.1];

/// A recursive function of the state: `x` deep calls on each evaluation, kept by the zero factor.
const SUM: &str = "par k=0\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\ninit x=0\nx'=1+0*sum(x)\ndone\n";

const IVP: &str = r#"{"type":"IVP","tspan":[0,200],"options":{"rtol":1e-8,"atol":1e-10}}"#;
const EP_I: &str = r#"{"type":"EP","free":"I","options":{"max_steps":300}}"#;
const EP_PHI: &str = r#"{"type":"EP","free":"phi","options":{"max_steps":200}}"#;

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        unsafe { &*p }
    }
}

fn last_error() -> String {
    let p = (api().last_error)();
    assert!(!p.is_null());
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn model(text: &str) -> u64 {
    let mut id = 0u64;
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0, "{}", last_error());
    let opts = CString::new(r#"{"evaluator":"jit"}"#).unwrap();
    let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
    assert_eq!(rc, 0, "{}", last_error());
    id
}

fn start(m: u64, json: &str, u0: &[f64], p: &[f64]) -> u64 {
    let c = CString::new(json).unwrap();
    let mut run = 0u64;
    let rc = unsafe {
        (api().run_start)(
            m,
            c.as_ptr(),
            u0.as_ptr(),
            u0.len(),
            p.as_ptr(),
            p.len(),
            &mut run,
        )
    };
    assert_eq!(rc, 0, "u0 {u0:?} p {p:?}: {}", last_error());
    run
}

/// The status of a run, or the code and message that `run_poll` gives for a failed one.
fn poll_result(run: u64) -> Result<Value, (i32, String)> {
    let mut s: *mut c_char = ptr::null_mut();
    let rc = unsafe { (api().run_poll)(run, &mut s) };
    if rc != 0 {
        return Err((rc, last_error()));
    }
    let text = unsafe { CStr::from_ptr(s) }.to_str().unwrap().to_owned();
    unsafe { (api().free_string)(s) };
    Ok(serde_json::from_str(&text).unwrap())
}

fn poll(run: u64) -> Value {
    poll_result(run).unwrap_or_else(|(rc, e)| panic!("run_poll gave {rc}: {e}"))
}

/// Waits for a run that fails and returns the code and message of its failure.
fn failure(run: u64) -> (i32, String) {
    let t0 = Instant::now();
    loop {
        match poll_result(run) {
            Err(e) => {
                assert_eq!((api().free_handle)(run), 0);
                return e;
            }
            Ok(v) => assert_eq!(v["state"], "running", "{v}"),
        }
        assert!(t0.elapsed() < Duration::from_secs(120), "run did not fail");
        std::thread::sleep(Duration::from_micros(200));
    }
}

fn wait(run: u64) -> Value {
    let t0 = Instant::now();
    loop {
        let v = poll(run);
        if v["state"] != "running" {
            return v;
        }
        assert!(
            t0.elapsed() < Duration::from_secs(120),
            "run did not finish"
        );
        std::thread::sleep(Duration::from_micros(200));
    }
}

fn fnv(h: &mut u64, x: f64) {
    for b in x.to_bits().to_le_bytes() {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
}

/// The finished run's state, the stop of every branch and a hash of every row of every
/// branch. Frees the run.
fn finish(run: u64) -> (Vec<String>, u64) {
    let st = wait(run);
    assert_eq!(st["state"], "done", "{st}");
    let stride = st["stride"].as_u64().unwrap() as usize;
    let mut h = 0xCBF2_9CE4_8422_2325u64;
    let mut stops = Vec::new();
    for (b, br) in st["branches"].as_array().unwrap().iter().enumerate() {
        stops.push(br["stop"].as_str().unwrap_or("").to_owned());
        let cnt = br["points"].as_u64().unwrap() as usize;
        let mut buf = vec![0.0f64; cnt.max(1) * stride];
        let mut rows = 0usize;
        let rc = unsafe {
            (api().run_copy)(
                run,
                b as u32,
                0,
                0,
                cnt,
                buf.as_mut_ptr(),
                buf.len(),
                &mut rows,
            )
        };
        assert_eq!(rc, 0, "{}", last_error());
        buf[..rows * stride].iter().for_each(|&v| fnv(&mut h, v));
    }
    assert_eq!((api().free_handle)(run), 0);
    (stops, h)
}

fn ml_run(m: u64, json: &str) -> u64 {
    finish(start(m, json, &ML_U0, &ML_P)).1
}

/// What a run of `json` gives on a handle of its own, compiled for that run alone.
fn alone(json: &str) -> u64 {
    let m = model(ML);
    let h = ml_run(m, json);
    assert_eq!((api().free_handle)(m), 0);
    h
}

#[test]
fn runs_on_one_handle_have_the_bits_of_runs_on_fresh_handles_in_any_order() {
    let want = [alone(IVP), alone(EP_I), alone(EP_PHI)];
    assert!(want[0] != want[1] && want[1] != want[2]);
    let a = model(ML);
    for &i in &[0usize, 1, 2, 0, 1, 2, 2, 1, 0] {
        let json = [IVP, EP_I, EP_PHI][i];
        assert_eq!(ml_run(a, json), want[i], "run of problem {i}");
    }
    // Another handle meets the problems in the opposite order, the first one cold.
    let b = model(ML);
    for &i in &[2usize, 1, 0, 1] {
        let json = [IVP, EP_I, EP_PHI][i];
        assert_eq!(ml_run(b, json), want[i], "run of problem {i}");
    }
    assert_eq!((api().free_handle)(a), 0);
    assert_eq!((api().free_handle)(b), 0);
}

#[test]
fn runs_at_the_same_time_on_one_handle_have_the_bits_of_runs_alone() {
    let want = [alone(IVP), alone(EP_I), alone(EP_PHI)];
    for round in 0..4 {
        // A cold handle each round, so the threads race to compile the same entries.
        let m = model(ML);
        let go = Arc::new(Barrier::new(6));
        let threads: Vec<_> = (0..6)
            .map(|t| {
                let go = Arc::clone(&go);
                std::thread::spawn(move || {
                    go.wait();
                    let mut got = Vec::new();
                    for j in 0..3 {
                        let i = (t + j + round) % 3;
                        let json = [IVP, EP_I, EP_PHI][i];
                        got.push((i, ml_run(m, json)));
                    }
                    got
                })
            })
            .collect();
        for th in threads {
            for (i, h) in th.join().unwrap() {
                assert_eq!(h, want[i], "round {round}, problem {i}");
            }
        }
        assert_eq!((api().free_handle)(m), 0);
    }
}

#[test]
fn a_run_goes_on_when_its_handle_is_freed_and_keeps_its_code() {
    let long = r#"{"type":"IVP","tspan":[0,20000],"options":{"rtol":1e-8,"atol":1e-10}}"#;
    let want = alone(long);
    // After an earlier run the handle holds the code, which the next run reads from it.
    let warm = model(ML);
    ml_run(warm, IVP);
    let run = start(warm, long, &ML_U0, &ML_P);
    assert_eq!((api().free_handle)(warm), 0);
    assert_eq!(finish(run).1, want, "freed after the start of a warm run");
    // A cold handle freed at once: the run compiles on its worker after the handle is gone.
    let cold = model(ML);
    let run = start(cold, long, &ML_U0, &ML_P);
    assert_eq!((api().free_handle)(cold), 0);
    assert_eq!(finish(run).1, want, "freed after the start of a cold run");
    // Freed while the run has rows.
    let mid = model(ML);
    ml_run(mid, IVP);
    let run = start(mid, long, &ML_U0, &ML_P);
    let t0 = Instant::now();
    while poll(run)["branches"][0]["points"].as_u64().unwrap_or(0) == 0 {
        assert!(t0.elapsed() < Duration::from_secs(60));
        std::thread::sleep(Duration::from_micros(200));
    }
    assert_eq!((api().free_handle)(mid), 0);
    assert_eq!(finish(run).1, want, "freed while the run had rows");
}

#[test]
fn a_call_error_of_one_run_does_not_reach_a_run_beside_it() {
    // `sum(x)` recurses x deep on every evaluation, and a million deep is over the cap. One
    // run starts under it and walks over it, the other stays at a depth of a few.
    let ivp = r#"{"type":"IVP","tspan":[0,2000],"options":{"rtol":1e-8,"atol":1e-10}}"#;
    let run_from = |m: u64, x0: f64| finish(start(m, ivp, &[x0], &[0.0]));
    let fresh = model(SUM);
    let (good_stops, good) = run_from(fresh, 3.0);
    assert_eq!(good_stops, ["End"]);
    let (code, msg) = failure(start(fresh, ivp, &[999_000.0], &[0.0]));
    assert_eq!(code, 8, "{msg}");
    assert!(msg.contains("recursion limit"), "{msg}");
    assert_eq!((api().free_handle)(fresh), 0);

    // Both kinds of run on one handle at the same time, on the same compiled code.
    let m = model(SUM);
    let go = Arc::new(Barrier::new(2));
    let bad = {
        let go = Arc::clone(&go);
        std::thread::spawn(move || {
            go.wait();
            for _ in 0..2 {
                let (code, msg) = failure(start(m, ivp, &[999_000.0], &[0.0]));
                assert_eq!(code, 8, "{msg}");
                assert!(msg.contains("recursion limit"), "{msg}");
            }
        })
    };
    let good_runs = {
        let go = Arc::clone(&go);
        std::thread::spawn(move || {
            go.wait();
            (0..15)
                .map(|_| {
                    let (stops, h) = run_from(m, 3.0);
                    assert_eq!(stops, ["End"]);
                    h
                })
                .collect::<Vec<_>>()
        })
    };
    bad.join().unwrap();
    for h in good_runs.join().unwrap() {
        assert_eq!(h, good);
    }
    assert_eq!((api().free_handle)(m), 0);
}
