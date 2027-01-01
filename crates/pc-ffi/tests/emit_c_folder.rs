//! `model_compile` refuses an empty `emit_c` folder name and writes nothing.

use std::ffi::{CStr, CString};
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

#[test]
fn an_empty_emit_c_folder_is_refused() {
    let text = "par a=1\nx'=-a*x\ndone\n";
    let mut id = 0u64;
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0);
    for evaluator in ["jit", "none"] {
        let opts = CString::new(format!(r#"{{"emit_c":"","evaluator":"{evaluator}"}}"#)).unwrap();
        let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
        let message = unsafe { CStr::from_ptr((api().last_error)()) }.to_string_lossy();
        assert_ne!(rc, 0, "{evaluator}");
        assert!(message.contains("emit_c"), "{message}");
    }
    let written = std::fs::read_dir(".")
        .unwrap()
        .filter_map(Result::ok)
        .any(|e| e.file_name().to_string_lossy().starts_with("pc_model_"));
    assert_eq!((api().free_handle)(id), 0);
    assert!(!written, "a C file in the current folder");
}
