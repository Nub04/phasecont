//! Heap peak and time of each step of a model load, through the calls `phasecont.Model`
//! makes (measurement only, ignored by default). A counting allocator in this test binary
//! alone tracks the live heap bytes of every thread; code pages of the JIT are not heap and
//! are not counted. Run with the files in `PC_LOAD_PEAK_FILES` (separated by `;`):
//!
//! `PC_LOAD_PEAK_FILES=a.ode;b.ode cargo test -p pc-ffi --test load_peak -- --ignored --nocapture`

use std::alloc::{GlobalAlloc, Layout, System};
use std::ffi::{CStr, CString, c_char};
use std::ptr;
use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};
use std::time::Instant;

use pc_ode::{MapLoader, SourceMap, load_expanded};
use pckern::{PcApiV1, pc_api_v1};

struct Counting;

static LIVE: AtomicUsize = AtomicUsize::new(0);
static PEAK: AtomicUsize = AtomicUsize::new(0);

fn grow(n: usize) {
    let now = LIVE.fetch_add(n, Relaxed) + n;
    PEAK.fetch_max(now, Relaxed);
}

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        let p = unsafe { System.alloc(l) };
        if !p.is_null() {
            grow(l.size());
        }
        p
    }
    unsafe fn alloc_zeroed(&self, l: Layout) -> *mut u8 {
        let p = unsafe { System.alloc_zeroed(l) };
        if !p.is_null() {
            grow(l.size());
        }
        p
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        unsafe { System.dealloc(p, l) };
        LIVE.fetch_sub(l.size(), Relaxed);
    }
    unsafe fn realloc(&self, p: *mut u8, l: Layout, size: usize) -> *mut u8 {
        let q = unsafe { System.realloc(p, l, size) };
        if !q.is_null() {
            if size >= l.size() {
                grow(size - l.size());
            } else {
                LIVE.fetch_sub(l.size() - size, Relaxed);
            }
        }
        q
    }
}

#[global_allocator]
static ALLOC: Counting = Counting;

const MIB: f64 = 1024.0 * 1024.0;

/// Runs `f` and prints the live heap before, the peak above that while `f` ran, the live
/// heap after, and the time.
fn step<T>(name: &str, f: impl FnOnce() -> T) -> T {
    let before = LIVE.load(Relaxed);
    PEAK.store(before, Relaxed);
    let t = Instant::now();
    let out = f();
    let secs = t.elapsed().as_secs_f64();
    let peak = PEAK.load(Relaxed);
    let after = LIVE.load(Relaxed);
    println!(
        "  {name:<24} live before {:8.1} MiB  peak +{:8.1} MiB  live after {:8.1} MiB  {secs:6.2} s",
        before as f64 / MIB,
        (peak - before) as f64 / MIB,
        after as f64 / MIB
    );
    out
}

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    assert!(!p.is_null());
    unsafe { &*p }
}

fn last_error() -> String {
    let p = (api().last_error)();
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn take_string(p: *mut c_char) -> usize {
    if p.is_null() {
        return 0;
    }
    let n = unsafe { CStr::from_ptr(p) }.to_bytes().len();
    unsafe { (api().free_string)(p) };
    n
}

#[test]
#[ignore = "measurement; set PC_LOAD_PEAK_FILES"]
fn heap_peak_of_each_load_step() {
    let files = std::env::var("PC_LOAD_PEAK_FILES").unwrap_or_default();
    for path in files.split(';').filter(|s| !s.is_empty()) {
        let text = std::fs::read_to_string(path).unwrap();
        println!("{path}: {} bytes", text.len());
        // The engine half alone: lex, parse, checks and expansion, then lowering.
        let mut map = SourceMap::new();
        let loaded = step("load_expanded (Rust)", || {
            let id = map.add("main.ode", text.clone());
            load_expanded(id, &mut map, &mut MapLoader::new())
        });
        println!(
            "    statements {} capacity {} size_of Stmt {} Expr {} Token {} Ident {}",
            loaded.expanded.statements.len(),
            loaded.expanded.statements.capacity(),
            std::mem::size_of::<pc_ode::ast::Stmt>(),
            std::mem::size_of::<pc_ode::ast::Expr>(),
            std::mem::size_of::<pc_ode::Token>(),
            std::mem::size_of::<pc_ode::ast::Ident>()
        );
        let ir = step("lower (Rust)", || {
            pc_ir::lower(&loaded.expanded, &loaded.info)
        });
        if let Ok(ir) = ir {
            // What `Lowered::build` copies for every evaluator it builds.
            let copy = step("clone ir (Rust)", || ir.clone());
            step("drop ir and clone (Rust)", || drop((ir, copy)));
        }
        step("check_tables (Rust)", || {
            pc_engine::check_tables(&loaded.expanded, &loaded.info).is_ok()
        });
        step("drop (Rust)", || drop(loaded));
        drop(map);
        // The calls of `phasecont.Model`, in its order.
        let c = CString::new(text.as_str()).unwrap();
        let mut id = 0u64;
        let mut diag: *mut c_char = ptr::null_mut();
        let rc = step("model_from_ode", || unsafe {
            (api().model_from_ode)(c.as_ptr(), text.len(), &mut id, &mut diag)
        });
        let n = take_string(diag);
        println!("    rc {rc}, diagnostics JSON {n} bytes");
        if rc != 0 {
            println!("    {}", last_error());
            continue;
        }
        let info = |label: &str| {
            let mut out: *mut c_char = ptr::null_mut();
            let rc = step(label, || unsafe { (api().model_info)(id, &mut out) });
            assert_eq!(rc, 0);
            println!("    model_info JSON {} bytes", take_string(out));
        };
        info("model_info (first)");
        let opts = CString::new(r#"{"evaluator":"jit"}"#).unwrap();
        let rc = step("model_compile jit", || unsafe {
            (api().model_compile)(id, opts.as_ptr())
        });
        println!(
            "    rc {rc} {}",
            if rc == 0 { String::new() } else { last_error() }
        );
        info("model_info (second)");
        // `PC_LOAD_PEAK_EQ` limits the many-start steps to paths that contain it.
        let eq = std::env::var("PC_LOAD_PEAK_EQ").unwrap_or_default();
        if rc == 0 && path.contains(&eq) {
            equilibrium_many(id, "jit");
        }
        let fb = CString::new(r#"{"evaluator":"fallback"}"#).unwrap();
        let rc = step("model_compile fallback", || unsafe {
            (api().model_compile)(id, fb.as_ptr())
        });
        println!(
            "    rc {rc} {}",
            if rc == 0 { String::new() } else { last_error() }
        );
        if rc == 0 && path.contains(&eq) {
            equilibrium_many(id, "fallback");
        }
        step("free_handle", || (api().free_handle)(id));
    }
}

/// `model_equilibrium_many` from zero columns at the declared parameter values, once for
/// each count in `PC_LOAD_PEAK_STARTS` (separated by `,`; default 8000). A call starts one
/// worker per 500 starts up to the CPU threads, each with its own evaluator.
fn equilibrium_many(id: u64, evaluator: &str) {
    let counts = std::env::var("PC_LOAD_PEAK_STARTS").unwrap_or_else(|_| "8000".into());
    let mut out: *mut c_char = ptr::null_mut();
    assert_eq!(unsafe { (api().model_info)(id, &mut out) }, 0);
    let json = unsafe { CStr::from_ptr(out) }
        .to_string_lossy()
        .into_owned();
    unsafe { (api().free_string)(out) };
    let v: serde_json::Value = serde_json::from_str(&json).unwrap();
    drop(json);
    let n = v["n"].as_u64().unwrap() as usize;
    let p: Vec<f64> = v["values"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x.as_f64().unwrap())
        .collect();
    drop(v);
    for k in counts
        .split(',')
        .filter_map(|s| s.trim().parse::<usize>().ok())
    {
        let workers = pc_ensemble::cpu_threads().min(k.div_ceil(500)).max(1);
        let u0 = vec![0.0; n * k];
        let mut u = vec![0.0; n * k];
        let mut eig = vec![0.0; 2 * n * k];
        let mut res = vec![0.0; k];
        let mut status = vec![-1i32; k];
        let rc = step(&format!("eq_many {evaluator} {k}"), || unsafe {
            (api().model_equilibrium_many)(
                id,
                u0.as_ptr(),
                n,
                k,
                p.as_ptr(),
                p.len(),
                ptr::null(),
                u.as_mut_ptr(),
                n,
                eig.as_mut_ptr(),
                2 * n,
                res.as_mut_ptr(),
                1,
                status.as_mut_ptr(),
                1,
            )
        });
        if rc == 0 {
            let ok = status.iter().filter(|s| **s == 0).count();
            println!("    rc 0, {workers} workers, n {n}, {ok} of {k} converged");
        } else {
            println!("    rc {rc} {}", last_error());
        }
    }
}
