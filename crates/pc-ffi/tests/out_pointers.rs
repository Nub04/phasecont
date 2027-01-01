//! `codec` and `debug_panic` set their out-pointers to 0 before a check can fail, as
//! `pckern.h` says.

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
fn codec_zeroes_used_before_a_check_fails() {
    let mut values = [1.0f64, 2.0];
    let mut bytes = [0u8; 64];
    let cases: [(u32, usize, usize, usize, usize); 4] = [
        // rows * cols overflows
        (0, usize::MAX, 2, 2, 64),
        // wrong length
        (0, 3, 1, 2, 64),
        // unknown op
        (7, 2, 1, 2, 64),
        // bytes that are no block
        (1, 2, 1, 2, 3),
    ];
    for (op, rows, cols, n_values, n_bytes) in cases {
        let mut used = 123usize;
        let rc = unsafe {
            (api().codec)(
                op,
                rows,
                cols,
                values.as_mut_ptr(),
                n_values,
                bytes.as_mut_ptr(),
                n_bytes,
                &mut used,
            )
        };
        assert_ne!(rc, 0, "op {op} {rows}x{cols}");
        assert_eq!(used, 0, "op {op} {rows}x{cols}");
    }
}

#[test]
fn debug_panic_zeroes_run_before_a_check_fails() {
    for where_ in [7, -1] {
        let mut run = 123u64;
        let rc = unsafe { (api().debug_panic)(where_, &mut run) };
        assert_ne!(rc, 0);
        assert_eq!(run, 0, "where {where_}");
    }
}
