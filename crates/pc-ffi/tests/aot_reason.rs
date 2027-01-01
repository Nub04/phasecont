//! A library that does not load is refused with the reason of the system loader.

use std::ffi::{CStr, CString};
use std::path::Path;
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

/// The message of `model_compile` with `lib` as the AOT library.
fn refusal(lib: &Path) -> String {
    let text = "par a=1\nx'=-a*x\ndone\n";
    let mut id = 0u64;
    let rc = unsafe {
        (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, ptr::null_mut())
    };
    assert_eq!(rc, 0);
    let path = serde_json::to_string(&lib.to_string_lossy()).unwrap();
    let opts = CString::new(format!(r#"{{"evaluator":"aot","aot_lib":{path}}}"#)).unwrap();
    let rc = unsafe { (api().model_compile)(id, opts.as_ptr()) };
    let message = unsafe { CStr::from_ptr((api().last_error)()) }
        .to_string_lossy()
        .into_owned();
    assert_ne!(rc, 0);
    assert_eq!((api().free_handle)(id), 0);
    message
}

#[test]
fn the_message_holds_the_reason_of_the_loader() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"));
    let missing = refusal(&dir.join("no_such_library.so"));
    let empty = dir.join("empty_library.so");
    std::fs::write(&empty, []).unwrap();
    let empty = refusal(&empty);
    for message in [&missing, &empty] {
        assert!(message.contains("cannot open: "), "{message}");
        assert!(!message.ends_with("failed"), "{message}");
    }
    #[cfg(target_os = "linux")]
    {
        assert!(missing.contains("No such file"), "{missing}");
        assert!(empty.contains("file too short"), "{empty}");
    }
}
