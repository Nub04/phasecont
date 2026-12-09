//! Times recursive ensembles on every OpenCL device and prints a hash of each result, to
//! compare the call-stack allocation of two builds (the stack is no longer cleared before a
//! launch, so the hashes must not change and the time per run should fall).
//!
//! It is a measurement, not a check, so it is ignored in a normal run. On Windows, with the
//! test executable built for `x86_64-pc-windows-gnu`:
//!
//! ```text
//! PC_REQUIRE_GPU=opencl PC_ST_MEMBERS=256,4096,16384 ./opencl_stack_time.exe --ignored --nocapture
//! ```
//!
//! Settings, all optional: `PC_ST_MEMBERS` (comma list, default `256,4096,16384`),
//! `PC_ST_REPEATS` (default 5) and `PC_OPENCL_DEVICE` (one device index). Every case prints one
//! `ST` line per device, precision, method, stack layout and member count with the fastest run
//! of the repeats and an FNV-1a hash of the statuses, the states, the times reached and the
//! step counts. The first run of a case pays for the driver's compile, so it is not timed.

mod common;

use std::sync::atomic::AtomicBool;
use std::time::Instant;

use common::*;
use pc_ensemble::device::{Backend, BackendState, DeviceInfo, list_devices};
use pc_ensemble::run::run_on;
use pc_ensemble::{Method, Params, Precision, StackLayout};

/// A call shared by both arms of an `if` and read after it, at depths up to 60.
const SHARED: &str = "par n=0\nq(m)=if(m<1)then(0)else(1+q(m-1))\n\
b(m)=if(m<1)then(1)else((if(m>3)then(q(m)+b(m-1))else(2*q(m)))+q(m))\n\
x'=-x*b(n+flr(4*(1+sin(x))))/(1+b(n+flr(4*(1+sin(x)))))\ndone\n";

fn u(i: usize) -> f64 {
    ((i as u64 * 2_654_435_761) % 4_294_967_296) as f64 / 4_294_967_296.0
}

fn fnv(h: &mut u64, v: u64) {
    for b in v.to_le_bytes() {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
}

fn number(name: &str, default: usize) -> usize {
    std::env::var(name)
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

#[test]
#[ignore = "a timing measurement that needs an OpenCL device"]
fn time_recursive_runs_and_hash_the_results() {
    let list = list_devices();
    let state = list
        .backends
        .iter()
        .find(|(b, _)| *b == Backend::OpenCl)
        .map(|(_, s)| s.clone())
        .expect("opencl is listed");
    match state {
        BackendState::Available => {}
        BackendState::Unavailable(why) => return skip_gpu("opencl", &why),
        BackendState::NotBuilt => return skip_gpu("opencl", "not built into this binary"),
    }
    let only = std::env::var("PC_OPENCL_DEVICE")
        .ok()
        .and_then(|v| v.parse::<usize>().ok());
    let devices: Vec<DeviceInfo> = list
        .devices
        .into_iter()
        .filter(|d| d.backend == Backend::OpenCl && only.is_none_or(|i| d.index == i))
        .collect();
    let repeats = number("PC_ST_REPEATS", 5);
    let sizes: Vec<usize> = std::env::var("PC_ST_MEMBERS")
        .unwrap_or_else(|_| "256,4096,16384".to_string())
        .split(',')
        .filter_map(|s| s.trim().parse().ok())
        .collect();
    let model = build_model(SHARED);
    for device in &devices {
        eprintln!(
            "ST device {} {} ({}), memory {:?} bytes, fp64 {}",
            device.index, device.name, device.driver, device.memory_bytes, device.fp64
        );
        let mut precisions = vec![Precision::Single];
        if device.fp64 {
            precisions.push(Precision::Double);
        }
        for &p in &precisions {
            let dp5 = match p {
                Precision::Single => DP5_SINGLE,
                Precision::Double => DP5_STD,
            };
            for (mname, method) in [("rk4", Method::Rk4 { dt: 0.05 }), ("dp5", dp5)] {
                for stack in [StackLayout::Member, StackLayout::Warp] {
                    for &members in &sizes {
                        let n: Vec<f64> = (0..members).map(|i| (u(i) * 60.0).floor()).collect();
                        let x0: Vec<f64> =
                            (0..members).map(|i| 0.25 + 2.5 * u(i * 7 + 3)).collect();
                        let mut j = job(&model, members, &x0, &[], 0.5, method, p);
                        j.params = Params::PerMember(&n);
                        j.stack = stack;
                        let mut best = f64::INFINITY;
                        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
                        let mut failure = None;
                        for round in 0..=repeats {
                            let t = Instant::now();
                            match run_on(device, &j, &AtomicBool::new(false)) {
                                Ok(r) => {
                                    if round > 0 {
                                        best = best.min(t.elapsed().as_secs_f64());
                                    }
                                    hash = 0xcbf2_9ce4_8422_2325;
                                    for s in &r.status {
                                        fnv(&mut hash, *s as u64);
                                    }
                                    for b in bits(&r.states) {
                                        fnv(&mut hash, b);
                                    }
                                    for b in bits(&r.t_reached) {
                                        fnv(&mut hash, b);
                                    }
                                    fnv(&mut hash, r.accepted.iter().map(|&a| a as u64).sum());
                                    fnv(&mut hash, r.rejected.iter().map(|&a| a as u64).sum());
                                }
                                Err(e) => {
                                    failure = Some(e.to_string());
                                    break;
                                }
                            }
                        }
                        let head = format!(
                            "ST dev={} {} {mname} {} members={members}",
                            device.index,
                            p.name(),
                            stack.name()
                        );
                        match failure {
                            Some(e) => {
                                eprintln!("{head} FAILED: {}", e.lines().next().unwrap_or(""))
                            }
                            None => eprintln!("{head} hash={hash:016x} best_ms={:.2}", best * 1e3),
                        }
                    }
                }
            }
        }
    }
}
