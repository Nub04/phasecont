//! A count in a problem file may be written as `1e5` or `100000.0`.

mod common;

use std::path::{Path, PathBuf};
use std::sync::Once;

use common::{code, run, stderr, stdout};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("whole_numbers");
    // Once: the tests run at the same time, and a second write would empty the model
    // while another test reads it.
    static MODEL: Once = Once::new();
    MODEL.call_once(|| {
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("decay.ode"), "par a=1\nx'=-a*x\ninit x=1\ndone\n").unwrap();
    });
    dir
}

fn cont(tag: &str, max_steps: &str) -> (i32, String, String) {
    let dir = scratch();
    let name = format!("{tag}.json");
    std::fs::write(
        dir.join(&name),
        format!(r#"{{"type":"IVP","tspan":[0,1],"options":{{"max_steps":{max_steps}}}}}"#),
    )
    .unwrap();
    let o = run(&dir, &["cont", "decay.ode", &name]);
    (code(&o), stdout(&o), stderr(&o))
}

#[test]
fn a_whole_number_with_an_exponent_or_a_point_is_a_count() {
    let (rc, plain, err) = cont("plain", "100000");
    assert_eq!(rc, 0, "{err}");
    for (tag, text) in [("e5", "1e5"), ("point", "100000.0"), ("e17", "1e+17")] {
        let (rc, out, err) = cont(tag, text);
        assert_eq!(rc, 0, "{text}: {err}");
        assert_eq!(out, plain, "{text}");
    }
}

#[test]
fn other_numbers_are_still_refused() {
    for (tag, text) in [
        ("half", "1.5"),
        ("zero", "0.0"),
        ("negative", "-1e3"),
        ("too_large", "1e30"),
        ("word", "\"1e5\""),
    ] {
        let (rc, _, err) = cont(tag, text);
        assert_eq!(rc, 2, "{text}: {err}");
        assert!(
            err.contains("options.max_steps: expected an integer of at least 1"),
            "{text}: {err}"
        );
    }
}
