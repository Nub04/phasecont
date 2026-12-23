//! A job too large for memory is an error that names its size, not an abort.
//!
//! An infallible allocation that fails aborts the process, so each large job runs in a child
//! process of this test binary under an address-space limit.

mod common;

use common::*;

/// The logistic map, one state, one iterate per sample: the cheapest way to a large output.
#[cfg(target_os = "linux")]
fn large(members: usize, samples: usize, precision: pc_ensemble::Precision) -> String {
    use pc_ensemble::{Method, Output, run_cpu};
    let m = build_model(LOGISTIC_MAP);
    let x0 = vec![0.5; members];
    let t: Vec<f64> = (1..=samples).map(|i| i as f64).collect();
    let mut j = job(
        &m,
        members,
        &x0,
        &[2.5],
        samples as f64,
        Method::Iter,
        precision,
    );
    j.output = Output::Samples(t);
    match run_cpu(&j, u64::MAX, &std::sync::atomic::AtomicBool::new(false)) {
        Ok(_) => "the run succeeded".into(),
        Err(e) => e.to_string(),
    }
}

/// Runs the test `name` of this binary again under `ulimit -v kib` and returns what it
/// printed, after checking that it ended normally.
#[cfg(target_os = "linux")]
fn under_limit(name: &str, kib: u64) -> String {
    let exe = std::env::current_exe().expect("test binary");
    let out = std::process::Command::new("sh")
        .arg("-c")
        .arg(format!("ulimit -v {kib} && exec \"$0\" \"$@\""))
        .arg(exe)
        .args([name, "--exact", "--nocapture", "--test-threads=1"])
        .env("PC_ALLOC_CHILD", "1")
        .env("RAYON_NUM_THREADS", "2")
        .env("MALLOC_ARENA_MAX", "2")
        .output()
        .expect("child");
    let text = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(out.status.success(), "{}: {text}", out.status);
    text
}

#[cfg(target_os = "linux")]
fn child() -> bool {
    std::env::var_os("PC_ALLOC_CHILD").is_some()
}

#[cfg(target_os = "linux")]
#[test]
fn an_output_too_large_for_memory_is_an_error() {
    if child() {
        println!(
            "got: {}",
            large(20_000, 20_000, pc_ensemble::Precision::Double)
        );
        return;
    }
    // The output is 3.2 GB.
    let text = under_limit("an_output_too_large_for_memory_is_an_error", 2_000_000);
    assert!(
        text.contains("got: bad ensemble job: 20000 members x 20000 samples x 1 states"),
        "{text}"
    );
}

#[cfg(target_os = "linux")]
#[test]
fn a_single_precision_result_too_large_to_widen_is_an_error() {
    if child() {
        println!(
            "got: {}",
            large(20_000, 5_000, pc_ensemble::Precision::Single)
        );
        return;
    }
    // The f32 output is 400 MB and fits; the f64 copy of it is 800 MB more.
    let text = under_limit(
        "a_single_precision_result_too_large_to_widen_is_an_error",
        1_000_000,
    );
    assert!(
        text.contains("got: bad ensemble job: 20000 members x 5000 samples x 1 states"),
        "{text}"
    );
}

#[cfg(target_os = "linux")]
#[test]
fn a_gpu_host_buffer_too_large_for_memory_is_an_error() {
    use pc_ensemble::abi::try_pack_in;
    use pc_ensemble::job::validate;
    use pc_ensemble::kernel::Layout;
    use pc_ensemble::{Method, Output, Precision, Tape};

    if child() {
        let m = build_model(LOGISTIC_MAP);
        let x0 = vec![0.5; 20_000];
        let t: Vec<f64> = (1..=20_000).map(|i| i as f64).collect();
        let mut j = job(
            &m,
            20_000,
            &x0,
            &[2.5],
            20_000.0,
            Method::Iter,
            Precision::Double,
        );
        j.output = Output::Samples(t);
        let checked = validate(&j).expect("valid job");
        let tape = Tape::build(&m).expect("tape");
        match try_pack_in::<f64>(&j, &checked, &tape, Layout::Private) {
            Ok(p) => println!("got: {} members", p.members),
            Err(e) => println!("got: {e}"),
        }
        return;
    }
    let text = under_limit(
        "a_gpu_host_buffer_too_large_for_memory_is_an_error",
        2_000_000,
    );
    assert!(
        text.contains("got: bad ensemble job: 20000 members x 20000 samples x 1 states"),
        "{text}"
    );
}

#[test]
fn a_joined_result_too_large_for_memory_is_an_error() {
    use pc_ensemble::{EnsembleResult, Method, Precision, run_cpu};

    let m = build_model(LOGISTIC_MAP);
    let j = job(&m, 1, &[0.5], &[2.5], 4.0, Method::Iter, Precision::Double);
    let part = run_cpu(&j, u64::MAX, &std::sync::atomic::AtomicBool::new(false)).expect("run");
    // Past `isize::MAX` bytes, so no machine can reserve it.
    let joined = EnsembleResult::with_members_like(&part, usize::MAX / 2);
    let text = joined.expect_err("no memory holds this join").to_string();
    assert!(text.contains("x 1 samples x 1 states"), "{text}");
}
