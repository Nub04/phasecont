//! The component that the right-hand side entries name when a value is NaN or
//! infinite, through the table from `pc_api_v1()`.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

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
    assert!(!p.is_null());
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// Frees the model when the test ends.
struct Mod(u64);

impl Drop for Mod {
    fn drop(&mut self) {
        assert_eq!((api().free_handle)(self.0), 0);
    }
}

fn take_string(p: *mut c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    let s = unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_owned();
    unsafe { (api().free_string)(p) };
    Some(s)
}

fn model(text: &str) -> Mod {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, &mut diag) };
    take_string(diag);
    assert_eq!(rc, 0, "{}", last_error());
    Mod(id)
}

fn compile(m: &Mod, evaluator: &str) {
    let opts = CString::new(format!(r#"{{"evaluator":"{evaluator}"}}"#)).unwrap();
    assert_eq!(
        unsafe { (api().model_compile)(m.0, opts.as_ptr()) },
        0,
        "{}",
        last_error()
    );
}

/// `vv` is the second state: `ln(vv)` is NaN below 0, and `1/u` is infinite at 0.
const TWO: &str = "u'=1/u\nvv'=ln(vv)\ndone\n";

fn rhs_error(m: &Mod, x: [f64; 2]) -> (i32, String) {
    let mut out = [0.0; 2];
    let rc = unsafe { (api().model_rhs)(m.0, x.as_ptr(), 2, ptr::null(), 0, out.as_mut_ptr(), 2) };
    (rc, last_error())
}

#[test]
fn rhs_names_the_component_that_is_not_finite() {
    for evaluator in ["jit", "fallback"] {
        let m = model(TWO);
        compile(&m, evaluator);
        let (rc, text) = rhs_error(&m, [1.0, -1.0]);
        assert_eq!(rc, 8, "{evaluator}: {text}");
        assert_eq!(
            text, "NaN or infinity in F: component vv (2)",
            "{evaluator}"
        );
        // The first component that is not finite is named.
        let (_, text) = rhs_error(&m, [0.0, -1.0]);
        assert_eq!(text, "NaN or infinity in F: component u (1)", "{evaluator}");
    }
}

#[test]
fn rhs_of_many_points_gives_the_error_of_the_single_call() {
    // The gateway adds the column (tests/EaseRhsTest.m).
    for evaluator in ["jit", "fallback"] {
        let m = model(TWO);
        compile(&m, evaluator);
        let x = [1.0, 1.0, 1.0, 2.0, 1.0, -1.0, 0.0, 1.0];
        let mut out = [0.0; 8];
        let mut done = 99usize;
        let rc = unsafe {
            (api().model_rhs_many)(
                m.0,
                ptr::null(),
                x.as_ptr(),
                2,
                4,
                ptr::null(),
                0,
                out.as_mut_ptr(),
                2,
                &mut done,
            )
        };
        assert_eq!(rc, 8, "{evaluator}");
        assert_eq!(done, 2, "{evaluator}");
        assert_eq!(
            last_error(),
            "NaN or infinity in F: component vv (2)",
            "{evaluator}"
        );
    }
}
