//! A branch that stops with "Error" says why in its warnings, so that the reason reaches
//! the caller of the C interface.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};
use serde_json::Value;

fn api() -> &'static PcApiV1 {
    unsafe { &*pc_api_v1() }
}

fn last_error() -> String {
    unsafe { CStr::from_ptr((api().last_error)()) }
        .to_string_lossy()
        .into_owned()
}

/// The warnings of each branch of `problem` on the model `text`, run to its end. The model
/// has one state and one parameter.
fn warnings(text: &str, problem: &str) -> Vec<Vec<String>> {
    let api = api();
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
    let problem = CString::new(problem).unwrap();
    let (u, p) = ([1.0f64], [0.5f64]);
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
    assert_eq!(rc, 0, "{}", last_error());
    let status = loop {
        let mut s: *mut c_char = ptr::null_mut();
        assert_eq!(
            unsafe { (api.run_poll)(run, &mut s) },
            0,
            "{}",
            last_error()
        );
        let v: Value =
            serde_json::from_str(unsafe { CStr::from_ptr(s) }.to_str().unwrap()).unwrap();
        unsafe { (api.free_string)(s) };
        if v["state"] != "running" {
            break v;
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
    };
    assert_eq!((api.free_handle)(run), 0);
    assert_eq!((api.free_handle)(model), 0);
    status["branches"]
        .as_array()
        .unwrap()
        .iter()
        .map(|b| {
            b["warnings"]
                .as_array()
                .unwrap()
                .iter()
                .map(|w| w.as_str().unwrap().to_string())
                .collect()
        })
        .collect()
}

#[test]
fn an_error_stop_gives_its_reason() {
    // x reaches 0 at t = 2 - 2 ln 2 and sqrt(x) is NaN after it.
    let w = warnings(
        "par a=1\nx'=-a-sqrt(x)\ninit x=1\ndone\n",
        r#"{"type":"IVP","tspan":[0,5]}"#,
    );
    assert_eq!(w.len(), 1);
    assert!(
        w[0].len() == 1 && w[0][0].starts_with("the run stopped: NaN or infinity"),
        "{w:?}"
    );
    // A run that reaches its end says nothing.
    let w = warnings(
        "par a=1\nx'=-a*x\ninit x=1\ndone\n",
        r#"{"type":"IVP","tspan":[0,5]}"#,
    );
    assert_eq!(w, [Vec::<String>::new()]);
}
