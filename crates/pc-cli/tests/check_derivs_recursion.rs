//! `pc-cli check-derivs` on models with a recursive function.

mod common;

use common::{code, stderr, stdout};

/// Writes `model` in a directory of its own, runs `check-derivs` on it and returns the
/// exit code with the two streams.
fn check(tag: &str, model: &str) -> (i32, String, String) {
    let dir = std::env::temp_dir().join(format!("pc-cli-{tag}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("m.ode"), model).unwrap();
    let o = common::run(&dir, &["check-derivs", "--points", "3", "m.ode"]);
    let _ = std::fs::remove_dir_all(&dir);
    (code(&o), stdout(&o), stderr(&o))
}

/// Every evaluation goes down a million calls: without the refusal one point took over 200 s.
#[test]
fn a_recursion_without_an_end_is_refused_at_once() {
    let model = "par a=1\nr(u,k)=r(u,k-1)+1\nx'=a-r(x,3)\ndone\n";
    let (rc, out, err) = check("endless", model);
    assert_eq!(rc, 1, "{out}{err}");
    assert!(out.is_empty(), "{out}");
    assert!(
        err.contains(
            "m.ode: recursion limit: a call of r would make more than 1000000 calls of \
             recursive functions active at once"
        ),
        "{err}"
    );
}

#[test]
fn a_recursion_that_ends_is_checked() {
    let model = "par a=1\nr(u,k)=if(k<=0)then(u)else(r(u,k-1)+1)\nx'=a-r(x,3)\ndone\n";
    let (rc, out, err) = check("ends", model);
    assert_eq!(rc, 0, "{out}{err}");
    assert!(out.contains("checks pass"), "{out}");
}
