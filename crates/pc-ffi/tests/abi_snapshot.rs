//! A record of what the C ABI gives for each model file, to compare two builds (measurement
//! only, ignored by default). For each file in the list `PC_ABI_SNAPSHOT_LIST` (one path per
//! line) it writes lines `file<TAB>key<TAB>value` to `PC_ABI_SNAPSHOT_OUT`: the codes,
//! messages and FNV-1a 64 hashes of the diagnostics, `model_info` before and after each
//! compile, `F` and `JacU` at the declared start, a few runs and `equilibrium_many` with the
//! JIT and the fallback evaluator, and the C text of `emit_c`. Two builds give the same
//! outputs when the two files are equal. A run that passes 60 s is cancelled and recorded as
//! such, without its points, which depend on the speed of the machine.
//!
//! `PC_ABI_SNAPSHOT_LIST=list.txt PC_ABI_SNAPSHOT_OUT=out.tsv cargo test -p pc-ffi --test abi_snapshot -- --ignored --nocapture`

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use std::ffi::{CStr, CString, c_char};
use std::fmt::Write as _;
use std::ptr;
use std::time::{Duration, Instant};

use pckern::{PcApiV1, pc_api_v1};
use serde_json::{Value, json};

/// Runs, `JacU` and `equilibrium_many` only for models with at most this many states.
const SMALL: usize = 50;

/// Compiles and `emit_c` only for models with at most this many states, as the scan-vs-load
/// sweep did: the C text holds `JacU`, which grows as the square of the state count.
const LARGE: usize = 1500;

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
    unsafe { CStr::from_ptr(p) }
        .to_string_lossy()
        .replace(['\n', '\t'], " ")
}

fn fnv(bytes: &[u8]) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{h:016x}")
}

fn bits(v: &[f64]) -> String {
    let mut b = Vec::with_capacity(v.len() * 8);
    for x in v {
        b.extend_from_slice(&x.to_bits().to_le_bytes());
    }
    format!("{}x{}", v.len(), fnv(&b))
}

fn take(p: *mut c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    let s = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
    unsafe { (api().free_string)(p) };
    Some(s)
}

/// `rc` and, for a failed call, the message.
fn outcome(rc: i32) -> String {
    if rc == 0 {
        "0".into()
    } else {
        format!("{rc} {}", last_error())
    }
}

struct Out {
    file: String,
    text: String,
}

impl Out {
    fn put(&mut self, key: &str, value: impl AsRef<str>) {
        let _ = writeln!(self.text, "{}\t{key}\t{}", self.file, value.as_ref());
    }
}

fn info(id: u64) -> (String, Value) {
    let mut p: *mut c_char = ptr::null_mut();
    let rc = unsafe { (api().model_info)(id, &mut p) };
    match take(p) {
        Some(s) if rc == 0 => (fnv(s.as_bytes()), serde_json::from_str(&s).unwrap()),
        _ => (outcome(rc), Value::Null),
    }
}

fn floats(v: &Value) -> Vec<f64> {
    v.as_array()
        .map(|a| a.iter().map(|x| x.as_f64().unwrap_or(f64::NAN)).collect())
        .unwrap_or_default()
}

fn wait(run: u64) -> (i32, Option<Value>) {
    let t0 = Instant::now();
    loop {
        let mut p: *mut c_char = ptr::null_mut();
        let rc = unsafe { (api().run_poll)(run, &mut p) };
        let v = take(p).map(|s| serde_json::from_str::<Value>(&s).unwrap());
        match &v {
            Some(s) if rc == 0 && s["state"] == "running" => {}
            _ => return (rc, v),
        }
        if t0.elapsed() > Duration::from_secs(60) {
            (api().run_cancel)(run);
        }
        std::thread::sleep(Duration::from_millis(2));
    }
}

fn copy_points(run: u64, stride: usize, points: usize) -> String {
    let mut buf = vec![f64::NAN; stride * points.max(1)];
    let mut rows = 0usize;
    let rc =
        unsafe { (api().run_copy)(run, 0, 0, 0, points, buf.as_mut_ptr(), buf.len(), &mut rows) };
    buf.truncate(rows * stride);
    format!("{} {}", outcome(rc), bits(&buf))
}

fn runs(o: &mut Out, tag: &str, id: u64, x0: &[f64], p: &[f64], params: &[String]) {
    let mut problems = vec![
        json!({"type": "IVP", "tspan": [0.0, 0.5]}),
        json!({"type": "ITER", "tspan": 5}),
    ];
    if let Some(p0) = params.first() {
        let opts = json!({"max_steps": 15});
        problems.push(json!({"type": "EP", "free": p0, "options": opts}));
        problems.push(json!({"type": "H", "free": p0, "options": opts}));
        problems.push(json!({"type": "LC", "free": p0, "ntst": 4, "ncol": 2}));
        if let Some(p1) = params.get(1) {
            problems.push(json!({"type": "LP", "free": [p0, p1], "options": opts}));
        }
    }
    for prob in problems {
        let key = format!("{tag}.run.{}", prob["type"].as_str().unwrap());
        let text = CString::new(prob.to_string()).unwrap();
        let mut run = 0u64;
        let rc = unsafe {
            (api().run_start)(
                id,
                text.as_ptr(),
                x0.as_ptr(),
                x0.len(),
                p.as_ptr(),
                p.len(),
                &mut run,
            )
        };
        if rc != 0 {
            o.put(&key, format!("start {}", outcome(rc)));
            continue;
        }
        let (rc, status) = wait(run);
        let line = match status {
            // Where a run stops at the 60 s cap depends on the speed of the machine.
            Some(s) if rc == 0 && s["state"] == "cancelled" => "cancelled at the 60 s cap".into(),
            Some(s) if rc == 0 => {
                let stride = s["stride"].as_u64().unwrap_or(0) as usize;
                let points = s["branches"][0]["points"].as_u64().unwrap_or(0) as usize;
                let pts = copy_points(run, stride, points);
                format!("poll {} {pts}", fnv(s.to_string().as_bytes()))
            }
            _ => format!("poll {}", outcome(rc)),
        };
        o.put(&key, line);
        assert_eq!((api().free_handle)(run), 0);
    }
}

fn evaluate(o: &mut Out, tag: &str, id: u64, n: usize, x0: &[f64], p: &[f64], params: &[String]) {
    let mut f = vec![f64::NAN; n];
    let rc =
        unsafe { (api().model_rhs)(id, x0.as_ptr(), n, p.as_ptr(), p.len(), f.as_mut_ptr(), n) };
    o.put(
        &format!("{tag}.rhs"),
        format!("{} {}", outcome(rc), bits(&f)),
    );
    let t = 0.0;
    let mut f = vec![f64::NAN; n];
    let rc = unsafe {
        (api().model_rhs_t)(
            id,
            t,
            x0.as_ptr(),
            n,
            p.as_ptr(),
            p.len(),
            f.as_mut_ptr(),
            n,
        )
    };
    o.put(
        &format!("{tag}.rhs_t"),
        format!("{} {}", outcome(rc), bits(&f)),
    );
    if n == 0 || n > SMALL {
        return;
    }
    let mut j = vec![f64::NAN; n * n];
    let rc = unsafe {
        (api().model_jacobian)(
            id,
            x0.as_ptr(),
            n,
            p.as_ptr(),
            p.len(),
            ptr::null(),
            j.as_mut_ptr(),
            n * n,
        )
    };
    o.put(
        &format!("{tag}.jacobian"),
        format!("{} {}", outcome(rc), bits(&j)),
    );
    let k = 3;
    let mut u0 = Vec::with_capacity(n * k);
    for s in [1.0, 0.9, 1.1] {
        u0.extend(x0.iter().map(|x| x * s + (s - 1.0)));
    }
    let mut u = vec![f64::NAN; n * k];
    let mut eig = vec![f64::NAN; 2 * n * k];
    let mut res = vec![f64::NAN; k];
    let mut status = vec![-1i32; k];
    let rc = unsafe {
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
    };
    o.put(
        &format!("{tag}.equilibrium_many"),
        format!(
            "{} {} {} {} {status:?}",
            outcome(rc),
            bits(&u),
            bits(&eig),
            bits(&res)
        ),
    );
    runs(o, tag, id, x0, p, params);
}

fn snapshot(o: &mut Out, bytes: &[u8], scratch: &std::path::Path) {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(bytes.as_ptr().cast(), bytes.len(), &mut id, &mut diag) };
    let d = take(diag).map(|s| fnv(s.as_bytes())).unwrap_or_default();
    o.put("parse", format!("{} {d}", outcome(rc)));
    if rc != 0 {
        return;
    }
    let (h, v) = info(id);
    o.put("info", &h);
    let n = v["n"].as_u64().unwrap_or(0) as usize;
    let x0 = floats(&v["init"]);
    let p = floats(&v["values"]);
    let params: Vec<String> = v["parameters"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|s| s.as_str().map(String::from))
                .collect()
        })
        .unwrap_or_default();
    if n > LARGE {
        o.put("skip", format!("{n} states"));
        assert_eq!((api().free_handle)(id), 0);
        return;
    }
    for ev in ["jit", "fallback"] {
        let opts = CString::new(format!(r#"{{"evaluator":"{ev}"}}"#)).unwrap();
        let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
        o.put(&format!("{ev}.compile"), outcome(rc));
        o.put(&format!("{ev}.info"), info(id).0);
        if rc == 0 && x0.len() == n {
            evaluate(o, ev, id, n, &x0, &p, &params);
        }
    }
    let dir = scratch.join(fnv(o.file.as_bytes()));
    let _ = std::fs::remove_dir_all(&dir);
    let opts = json!({"evaluator": "none", "emit_c": dir.to_string_lossy()}).to_string();
    let opts = CString::new(opts).unwrap();
    let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
    let mut c = String::new();
    if let Ok(rd) = std::fs::read_dir(&dir) {
        for e in rd.flatten() {
            let text = std::fs::read(e.path()).unwrap_or_default();
            let _ = write!(c, " {} {}", e.file_name().to_string_lossy(), fnv(&text));
        }
    }
    let _ = std::fs::remove_dir_all(&dir);
    o.put("emit_c", format!("{}{c}", outcome(rc)));
    o.put("info.end", info(id).0);
    assert_eq!((api().free_handle)(id), 0);
}

#[test]
#[ignore = "measurement; set PC_ABI_SNAPSHOT_LIST and PC_ABI_SNAPSHOT_OUT"]
fn record_what_the_abi_gives_for_each_file() {
    let list = std::env::var("PC_ABI_SNAPSHOT_LIST").expect("PC_ABI_SNAPSHOT_LIST");
    let out = std::env::var("PC_ABI_SNAPSHOT_OUT").expect("PC_ABI_SNAPSHOT_OUT");
    // A fixed folder, since `model_info` reports the path of the C file: two recordings
    // compare equal only if they write it to the same place.
    let scratch = std::env::temp_dir().join("pc-abi-snapshot");
    let _ = std::fs::remove_dir_all(&scratch);
    std::fs::write(&out, "").unwrap();
    let t0 = Instant::now();
    for (k, file) in std::fs::read_to_string(list).unwrap().lines().enumerate() {
        let file = file.trim();
        if file.is_empty() {
            continue;
        }
        eprintln!("[{:7.1} s] {k} {file}", t0.elapsed().as_secs_f64());
        let bytes = std::fs::read(file).unwrap();
        let mut o = Out {
            file: file.to_string(),
            text: String::new(),
        };
        snapshot(&mut o, &bytes, &scratch);
        let mut f = std::fs::OpenOptions::new().append(true).open(&out).unwrap();
        std::io::Write::write_all(&mut f, o.text.as_bytes()).unwrap();
    }
    let _ = std::fs::remove_dir_all(&scratch);
}
