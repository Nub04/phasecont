//! `run_start` says which keys of the problem text it does not use: "bpc" and
//! "switch_direction" for an IVP or ITER run, and the first of two keys of one name.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::json::problem::repeated_key_warnings;
use pckern::{PcApiV1, pc_api_v1};
use serde_json::Value;

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        unsafe { &*p }
    }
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

const ODE: &str = "par a=0.5\nx'=-a*x\ninit x=1\ndone\n";
const MAP: &str = "par a=0.5\nx(t+1)=a*x\ninit x=1\ndone\n";

#[test]
fn ivp_and_iter_warn_about_keys_they_ignore() {
    for (model, problem) in [
        (ODE, r#"{"type":"IVP","tspan":[0,1]"#),
        (MAP, r#"{"type":"ITER","tspan":[0,5]"#),
    ] {
        assert_eq!(
            warnings(model, &format!("{problem}}}")),
            [Vec::<String>::new()]
        );
        for key in [r#""bpc":true"#, r#""switch_direction":1"#] {
            let w = warnings(model, &format!("{problem},{key}}}"));
            let name = key.split(':').next().unwrap();
            assert!(
                w.len() == 1 && w[0].len() == 1 && w[0][0].contains(name),
                "{problem} {key}: {w:?}"
            );
            assert!(w[0][0].contains("ignored"), "{w:?}");
        }
    }
}

#[test]
fn a_key_given_twice_is_a_warning() {
    let ivp = r#"{"type":"IVP","tspan":[0,1],"options":{"max_steps":2},"options":{"max_steps":7}}"#;
    let w = warnings(ODE, ivp);
    assert!(
        w[0].len() == 1 && w[0][0].contains("\"options\"") && w[0][0].contains("last value"),
        "{w:?}"
    );
    // In a nested object too, and for a continuation run.
    let ep = r#"{"type":"EP","free":"a","options":{"max_steps":2,"max_steps":3}}"#;
    let w = warnings(ODE, ep);
    assert!(w[0].iter().any(|w| w.contains("\"max_steps\"")), "{w:?}");
    // The same key in two objects, or a string that reads like a key, is not given twice.
    for ok in [r#"{"a":{"x":1},"b":{"x":1}}"#, r#"{"a":"a","b":["a","a"]}"#] {
        assert!(repeated_key_warnings(ok).is_empty(), "{ok}");
    }
    // At most ten lines of their own, and one for the rest.
    let twice: Vec<String> = (0..12).map(|i| format!("\"k{i}\":1,\"k{i}\":2")).collect();
    let w = repeated_key_warnings(&format!("{{{}}}", twice.join(",")));
    assert_eq!(w.len(), 11, "{w:?}");
    assert!(w[10].starts_with("2 more keys"), "{w:?}");
}
