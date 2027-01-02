//! A branch that stops with "Error" says why in its warnings, so that the reason reaches
//! the caller of the C interface.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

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

/// The status of `problem` on the model `text`, run to its end, or the message of the run that
/// failed. The model has one state and at most one parameter.
fn ran(text: &str, problem: &str) -> Result<Value, String> {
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
    if rc != 0 {
        return Err(last_error());
    }
    let status = loop {
        let mut s: *mut c_char = ptr::null_mut();
        if unsafe { (api.run_poll)(run, &mut s) } != 0 {
            break Err(last_error());
        }
        let v: Value =
            serde_json::from_str(unsafe { CStr::from_ptr(s) }.to_str().unwrap()).unwrap();
        unsafe { (api.free_string)(s) };
        if v["state"] != "running" {
            break Ok(v);
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
    };
    assert_eq!((api.free_handle)(run), 0);
    assert_eq!((api.free_handle)(model), 0);
    status
}

/// The warnings of each branch of a run that did not fail.
fn warnings(text: &str, problem: &str) -> Vec<Vec<String>> {
    let status = ran(text, problem).unwrap();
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

#[test]
fn a_continuation_that_stops_with_an_error_gives_its_reason() {
    // The bound a = 1.5 is a pole, so no step can compute the point on it.
    let w = warnings(
        "par a=0\nx'=a-x+1e-300/(a-1.5)\ninit x=0\ndone\n",
        r#"{"type":"EP","free":"a","options":{"bounds":[-1,1.5],"direction":1,"hmax":0.1}}"#,
    );
    assert_eq!(
        w,
        [[
            "the point on the bound 1.5 could not be computed with any step",
            "the run stopped: Newton failed after 6 iterations, residual not available",
        ]]
    );
}

/// What the caller reads of a run that ends early: the stop name and the warnings of the
/// branch, or the message of a run that failed.
fn read(text: &str, problem: &str) -> String {
    match ran(text, problem) {
        Ok(status) => {
            let b = &status["branches"][0];
            format!("{} {}", b["stop"].as_str().unwrap(), b["warnings"])
        }
        Err(e) => e,
    }
}

#[test]
fn every_stop_on_an_error_says_what_the_engine_knows() {
    let ep = r#"{"type":"EP","free":"a"}"#;
    let time = r#"{"type":"IVP","tspan":[0,5]}"#;
    // NaN in a time run and in a map run.
    // The run starts at x = 1 with a = 0.5.
    assert_eq!(
        read("par a=1\nx'=-2*a-sqrt(x)\ndone\n", time),
        r#"Error ["the run stopped: NaN or infinity in F"]"#
    );
    assert_eq!(
        read(
            "par a=1\nx'=sqrt(x)-4*a\n@ meth=discrete\ndone\n",
            r#"{"type":"ITER","tspan":[0,20]}"#
        ),
        r#"Error ["the run stopped: NaN or infinity in F"]"#
    );
    // A step that became too small has no sentence of the engine beyond its name.
    assert_eq!(read("par a=1\nx'=x^2\ndone\n", time), "StepTooSmall []");
    // A first point that cannot be found fails the run with the whole sentence.
    let flat = read("par a=1\nx'=(x-1)^2+a\ndone\n", ep);
    assert!(
        flat.starts_with("singular matrix: the Jacobian is singular"),
        "{flat}"
    );
    let none = read("par a=1\nx'=x^2+a\ndone\n", ep);
    assert!(none.starts_with("Newton failed after "), "{none}");
    let calls = read("f(n)=f(n+1)\npar a=1\nx'=-a*x+0*f(x)\ndone\n", ep);
    assert!(calls.starts_with("recursion limit: a call of f"), "{calls}");
    let timed = read("par a=1\nx'=a-x+sin(t)\ndone\n", ep);
    assert!(timed.contains("depends on t"), "{timed}");
    // A singular matrix past the first point stops the branch. The engine's sentence, that the
    // matrix is singular to working precision, says no more than the name of the stop.
    assert_eq!(
        read(
            "par a=1\nx'=a-abs(x)\ndone\n",
            r#"{"type":"EP","free":"a","options":{"bounds":[-1,3],"direction":-1,"hmax":0.1}}"#
        ),
        "Singular []"
    );
}
