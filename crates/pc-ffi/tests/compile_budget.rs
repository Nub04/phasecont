//! `model_compile` evaluates the right-hand side once. A function that calls itself more
//! often there than the budget of SPEC section 8af-5 ends the compile with an error, through
//! the table from `pc_api_v1()`.

use std::ffi::{CStr, CString};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    assert!(!p.is_null());
    // SAFETY: the table is a static of the library.
    unsafe { &*p }
}

fn last_error() -> String {
    let p = (api().last_error)();
    assert!(!p.is_null());
    // SAFETY: a non-null result is a C string of the library.
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

#[test]
fn a_compile_that_calls_past_the_budget_ends_with_an_error() {
    // fib(60) is about 3e12 calls: without a budget this test does not end.
    let text = "par a=1,k=60\nfib(n)=if(n<2)then(n)else(fib(n-1)+fib(n-2))\n\
                x'=a-x+1e-20*fib(k)\ndone\n";
    let mut id = 0u64;
    // SAFETY: the text outlives the call and `id` is a local.
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0, "{}", last_error());
    // The interpreter reaches the budget in a third of the time of the compiled code.
    let opts = CString::new(r#"{"evaluator":"fallback"}"#).unwrap();
    // SAFETY: the options are a C string that outlives the call.
    let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
    assert_ne!(rc, 0, "the compile evaluated fib(60) to the end");
    let message = last_error();
    assert!(
        message.contains("fib") && message.contains("recursive"),
        "{message}"
    );
    assert_eq!((api().free_handle)(id), 0);
}
