//! `model_compile` evaluates the right-hand side once. A function that calls itself more
//! often there than the budget of SPEC section 8af-5 gets that evaluation given up, and the
//! model compiles all the same, through the table from `pc_api_v1()`.

use std::ffi::{CStr, CString};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};
use serde_json::Value;

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        // SAFETY: the table is a static of the library.
        unsafe { &*p }
    }
}

fn last_error() -> String {
    let p = (api().last_error)();
    assert!(!p.is_null());
    // SAFETY: a non-null result is a C string of the library.
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// Loads and compiles the model with `fib(k)` at the value `k` of the file, then gives the
/// bits of its right-hand side at `k` = 12 and the `jit_max_frame` of `model_info`.
fn compiled(k: u32, evaluator: &str) -> (u64, u64) {
    let text = format!(
        "par a=1,k={k}\nfib(n)=if(n<2)then(n)else(fib(n-1)+fib(n-2))\n\
         x'=a-x+1e-3*fib(k)\ndone\n"
    );
    let mut id = 0u64;
    // SAFETY: the text outlives the call and `id` is a local.
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0, "{}", last_error());
    let opts = CString::new(format!(r#"{{"evaluator":"{evaluator}"}}"#)).unwrap();
    // SAFETY: the options are a C string that outlives the call.
    let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
    assert_eq!(rc, 0, "k={k} {evaluator}: {}", last_error());

    let (x, p) = ([0.25], [1.0, 12.0]);
    let mut out = [0.0];
    // SAFETY: the buffers are locals with the lengths that are passed.
    let rc = unsafe { (api().model_rhs)(id, x.as_ptr(), 1, p.as_ptr(), 2, out.as_mut_ptr(), 1) };
    assert_eq!(rc, 0, "{}", last_error());

    let mut info = ptr::null_mut();
    // SAFETY: `info` is a local.
    let rc = unsafe { (api().model_info)(id, &mut info) };
    assert_eq!(rc, 0, "{}", last_error());
    // SAFETY: a successful call gives a C string, freed once below.
    let json: Value = serde_json::from_str(unsafe { CStr::from_ptr(info) }.to_str().unwrap())
        .expect("model_info is JSON");
    unsafe { (api().free_string)(info) };
    let frame = json["jit_max_frame"].as_u64().expect("jit_max_frame");
    assert_eq!((api().free_handle)(id), 0);
    (out[0].to_bits(), frame)
}

#[test]
fn a_compile_that_calls_past_the_budget_still_gives_the_model() {
    for evaluator in ["jit", "fallback"] {
        // fib(60) is about 3e12 calls: a compile that evaluated it to the end would not
        // return, and fib(10) is inside every budget.
        let (far, far_frame) = compiled(60, evaluator);
        let (near, near_frame) = compiled(10, evaluator);
        assert_eq!(far, near, "{evaluator}");
        assert_eq!(f64::from_bits(far), 1.0 - 0.25 + 1e-3 * 144.0);
        // The entry is compiled before it runs, so the frame is known all the same.
        assert_eq!(far_frame, near_frame, "{evaluator}");
        assert_eq!(far_frame > 0, evaluator == "jit", "{evaluator}");
    }
}
