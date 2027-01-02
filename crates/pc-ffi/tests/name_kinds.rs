//! `run_start` says what a name is when it is given as a parameter and is not one.

use std::ffi::{CStr, CString};
use std::ptr;

use pckern::pc_api_v1;

#[test]
fn run_start_names_the_kind() {
    let p = pc_api_v1();
    let api = if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        unsafe { &*p }
    };
    let last_error = || {
        unsafe { CStr::from_ptr((api.last_error)()) }
            .to_string_lossy()
            .into_owned()
    };
    let text = "par a=1\nq=2*a\nx'=a-x+0*q\ninit x=1\ndone\n";
    let mut model = 0u64;
    let rc = unsafe {
        (api.model_from_ode)(
            text.as_ptr().cast(),
            text.len(),
            &mut model,
            ptr::null_mut(),
        )
    };
    assert_eq!(rc, 0, "{}", last_error());
    let options = CString::new(r#"{"evaluator":"jit"}"#).unwrap();
    assert_eq!(unsafe { (api.model_compile)(model, options.as_ptr()) }, 0);

    for (free, want) in [
        (
            "q",
            "free: unknown parameter \"q\"; q is a fixed quantity: free or set a parameter that \
             its formula uses",
        ),
        ("nope", "free: unknown parameter \"nope\""),
    ] {
        let problem = CString::new(format!(r#"{{"type":"EP","free":"{free}"}}"#)).unwrap();
        let (u, p) = ([1.0f64], [1.0f64]);
        let mut run = 0u64;
        let rc = unsafe {
            (api.run_start)(
                model,
                problem.as_ptr(),
                u.as_ptr(),
                1,
                p.as_ptr(),
                1,
                &mut run,
            )
        };
        assert_ne!(rc, 0, "{free}");
        assert!(last_error().ends_with(want), "{}", last_error());
    }
    assert_eq!((api.free_handle)(model), 0);
}
