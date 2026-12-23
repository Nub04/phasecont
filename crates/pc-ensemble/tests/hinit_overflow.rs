//! A starting-step norm of DP5 that overflows `f32` does not fail a finite member.

mod common;

use common::shim::check;
use common::*;
use pc_ensemble::{Method, Precision, Status};

/// `x' = k (1 - x)` from 0 has `x(t) = 1 - exp(-k t)`.
const STIFF: &str = "par k=1\nx'=k*(1-x)\ndone\n";

#[test]
fn a_starting_step_norm_that_overflows_still_integrates() {
    let m = build_model(STIFF);
    // At atol 1e-12 both norms of HINIT overflow, at atol 1e-10 only the second one.
    for atol in [1e-12, 1e-10] {
        let method = Method::Dp5 {
            rtol: 1e-5,
            atol,
            hmax: f64::INFINITY,
        };
        let j = job(&m, 1, &[0.0], &[1e8], 1e-7, method, Precision::Single);
        let r = run(&j);
        assert_eq!(r.status[0], Status::Ok, "atol {atol:e}");
        let want = 1.0 - pc_ir::hostmath::exp(-10.0);
        let got = r.state(0, 0)[0];
        assert!((got - want).abs() < 1e-4, "atol {atol:e}: {got}");
        check("hinit-overflow", &j);
    }
}

#[test]
fn an_infinite_right_hand_side_stays_non_finite() {
    let m = build_model("x'=1/x\ndone\n");
    let method = Method::Dp5 {
        rtol: 1e-5,
        atol: 1e-12,
        hmax: f64::INFINITY,
    };
    let j = job(&m, 1, &[0.0], &[], 1.0, method, Precision::Single);
    assert_eq!(run(&j).status[0], Status::NonFinite);
    check("hinit-infinite", &j);
}
