//! `free_handle` on a CUDA ensemble whose kernel NVRTC is still compiling: it returns at once,
//! the compile goes on in the background and its kernel is kept. It needs a CUDA device; one
//! test in its own program, because it counts the compiles of the process.

use std::ffi::{CStr, CString, c_char};
use std::ptr;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pc_ensemble::cuda::kernel_compiles;
use pc_ensemble::device::{Backend, BackendState, list_devices};
use pckern::{PcApiV1, pc_api_v1};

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
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn parse(text: &str) -> u64 {
    let mut id = 0u64;
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0, "{}", last_error());
    id
}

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
fn slow(salt: u128) -> String {
    let mut src = String::new();
    for i in 0..5 {
        let terms: Vec<String> = (0..100)
            .map(|k| format!("(x{i}+{k})/(x{i}-{k}-0.5-{salt}e-30)"))
            .collect();
        src.push_str(&format!("x{i}'=-x{i}+{}*1e-6\n", bracketed(&terms)));
    }
    src.push_str("done\n");
    src
}

const JOB: &str = r#"{"backend":"cuda","precision":"double","t0":0,"t1":0.1,"method":{"type":"rk4","dt":0.025},"output":"final","bounds":null,"max_steps":100000,"params":"shared"}"#;

fn start(model: u64, n: usize) -> u64 {
    let job = CString::new(JOB).unwrap();
    let x0: Vec<f64> = (0..64 * n).map(|k| 0.01 * (k % 17) as f64).collect();
    let p: [f64; 0] = [];
    let mut ens = 0u64;
    let rc = unsafe {
        (api().ens_start)(
            model,
            job.as_ptr(),
            x0.as_ptr(),
            x0.len(),
            p.as_ptr(),
            0,
            &mut ens,
        )
    };
    assert_eq!(rc, 0, "{}", last_error());
    ens
}

fn wait_done(ens: u64) {
    let began = Instant::now();
    loop {
        let mut s: *mut c_char = ptr::null_mut();
        let rc = unsafe { (api().ens_poll)(ens, &mut s) };
        assert_eq!(rc, 0, "{}", last_error());
        let text = unsafe { CStr::from_ptr(s) }.to_string_lossy().into_owned();
        unsafe { (api().free_string)(s) };
        if !text.contains("\"running\"") {
            assert!(text.contains("\"done\""), "{text}");
            return;
        }
        assert!(began.elapsed() < Duration::from_secs(600), "no result");
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn free(id: u64) -> Duration {
    let began = Instant::now();
    assert_eq!((api().free_handle)(id), 0, "{}", last_error());
    began.elapsed()
}

/// Threads and memory of the process, from the file of Linux that lists them.
fn process() -> String {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    ["Threads:", "VmRSS:", "VmSize:"]
        .iter()
        .filter_map(|name| status.lines().find(|l| l.starts_with(name)))
        .collect::<Vec<_>>()
        .join(", ")
}

#[test]
fn free_during_a_compile_returns_at_once_and_keeps_the_kernel() {
    let cuda = list_devices()
        .backends
        .iter()
        .any(|(b, s)| *b == Backend::Cuda && *s == BackendState::Available);
    if !cuda {
        let required =
            std::env::var("PC_REQUIRE_GPU").is_ok_and(|v| v.split(',').any(|b| b.trim() == "cuda"));
        assert!(
            !required,
            "PC_REQUIRE_GPU names cuda, but there is no device"
        );
        eprintln!("SKIPPED: no cuda device");
        return;
    }
    let salt = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("after 1970")
        .as_nanos()
        % 1_000_000_000;
    let big = parse(&slow(salt));
    let new = parse(&format!("x'=-(1+{salt}e-12)*x\ndone\n"));
    let kept = parse(&format!("x'=-(2+{salt}e-12)*x\ndone\n"));
    let warm = start(kept, 1);
    wait_done(warm);
    free(warm);

    let began = Instant::now();
    let first = start(big, 5);
    while kernel_compiles() < 2 {
        assert!(began.elapsed() < Duration::from_secs(60), "no compile");
        std::thread::sleep(Duration::from_millis(5));
    }
    std::thread::sleep(Duration::from_millis(200));
    // A second run with the same kernel waits for the compile of the first.
    let second = start(big, 5);
    std::thread::sleep(Duration::from_millis(200));
    let compiling_free = free(first);
    let same_key_free = free(second);
    // Fifty more runs with that kernel, started and freed while it is compiled.
    let before = process();
    let mut slowest = Duration::ZERO;
    for _ in 0..50 {
        let again = start(big, 5);
        std::thread::sleep(Duration::from_millis(2));
        slowest = slowest.max(free(again));
    }
    println!(
        "free of the compiling run {compiling_free:?}, free of the run that waits for the same \
         kernel {same_key_free:?}"
    );
    println!(
        "50 pairs: slowest free {slowest:?}; before {before}; after {}",
        process()
    );

    // Other kernels beside the abandoned compile. NVRTC and the kept list do not make them
    // wait, but the CUDA driver holds its own lock while it loads a module (SPEC.md, the kept
    // kernels), so how long they take is printed and not asserted.
    std::thread::sleep(Duration::from_secs(3));
    let t = Instant::now();
    let again = start(kept, 1);
    std::thread::sleep(Duration::from_secs(1));
    let kept_free = free(again);
    let other = start(new, 1);
    wait_done(other);
    println!(
        "a kept kernel, freed after 1 s: free took {kept_free:?}; then a new small kernel was \
         done {:?} after the first of the two started",
        t.elapsed()
    );
    free(other);
    // The model may go while the abandoned compile still reads its copy.
    assert_eq!((api().free_handle)(big), 0);

    // The same text again waits for the abandoned compile and takes its kernel.
    let big = parse(&slow(salt));
    let third = start(big, 5);
    wait_done(third);
    let compile = began.elapsed();
    println!(
        "the big kernel was ready after {compile:?}; then {}",
        process()
    );
    assert_eq!(kernel_compiles(), 3, "one compile for each kernel");
    free(third);
    for model in [big, new, kept] {
        assert_eq!((api().free_handle)(model), 0);
    }

    let second_of = Duration::from_secs(1);
    assert!(
        compile > Duration::from_secs(3),
        "too fast to tell: {compile:?}"
    );
    assert!(compiling_free < second_of, "{compiling_free:?}");
    assert!(same_key_free < second_of, "{same_key_free:?}");
    assert!(slowest < second_of, "{slowest:?}");
}
