//! Closed-form references through the table from `pc_api_v1()` (math audit tests C3, D1,
//! D2, D3): `model_jacobian` on two polynomial fields, `model_equilibrium` and
//! `model_equilibrium_many` on `x' = x^3 - x`, on the degenerate `x' = x^3` and on a field
//! whose Newton step leaves the domain.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};

const OK: i32 = 0;
const NUMERIC: i32 = 8;

const CUBIC: &str = "x'=x^3-x\ny'=-y\ndone\n";
const CIRCLE: &str = "x'=x^2+y^2-1\ny'=-y\ndone\n";
const TWO_TIMESCALE: &str = "par k=1e-11, g=1e8\nx'=k*(1-x)\ny'=-g*(y-1)\ndone\n";
const DEGENERATE: &str = "x'=x^3\ny'=-y\ndone\n";
/// `f(x) = -log(x)` has the root x = 1 and `f'(x) = -1/x`; from x = 3 the Newton step
/// `x - f/f'` is `3 - 3 ln 3 = -0.2958`, outside the domain of `log`.
const LOG_FIELD: &str = "x'=-log(x)\ny'=-y\ndone\n";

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

/// Frees the handle when the test ends.
struct Id(u64);

impl Drop for Id {
    fn drop(&mut self) {
        if self.0 != 0 {
            assert_eq!((api().free_handle)(self.0), 0);
        }
    }
}

fn compiled(text: &str) -> Id {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, &mut diag) };
    if !diag.is_null() {
        unsafe { (api().free_string)(diag) };
    }
    assert_eq!(rc, 0, "{}", last_error());
    let m = Id(id);
    let opts = CString::new(r#"{"evaluator":"jit"}"#).unwrap();
    assert_eq!(
        unsafe { (api().model_compile)(m.0, opts.as_ptr()) },
        0,
        "{}",
        last_error()
    );
    m
}

fn jacobian(m: &Id, u: [f64; 2]) -> [f64; 4] {
    let mut jac = [f64::NAN; 4];
    let rc = unsafe {
        (api().model_jacobian)(
            m.0,
            u.as_ptr(),
            2,
            ptr::null(),
            0,
            ptr::null(),
            jac.as_mut_ptr(),
            4,
        )
    };
    assert_eq!(rc, OK, "{}", last_error());
    jac
}

/// One `model_equilibrium` call: the code, u and the eigenvalues (re then im).
fn equilibrium(m: &Id, u0: [f64; 2], opts: Option<&str>) -> (i32, [f64; 2], [f64; 4]) {
    let o = opts.map(|s| CString::new(s).unwrap());
    let mut u = [f64::NAN; 2];
    let mut eig = [f64::NAN; 4];
    let rc = unsafe {
        (api().model_equilibrium)(
            m.0,
            u0.as_ptr(),
            2,
            ptr::null(),
            0,
            o.as_ref().map_or(ptr::null(), |c| c.as_ptr()),
            u.as_mut_ptr(),
            2,
            eig.as_mut_ptr(),
            4,
        )
    };
    (rc, u, eig)
}

fn close(got: f64, want: f64, rel: f64) -> bool {
    (got - want).abs() <= rel * want.abs().max(1.0)
}

/// C3. `x' = x^3 - x, y' = -y` has `J = [[3x^2 - 1, 0], [0, -1]]`; `x' = x^2 + y^2 - 1,
/// y' = -y` has `J = [[2x, 2y], [0, -1]]`. Column-major, relative 1e-12 at three points.
#[test]
fn jacobian_of_two_polynomial_fields_in_closed_form() {
    let cubic = compiled(CUBIC);
    let circle = compiled(CIRCLE);
    for u in [[-1.7, 0.4], [0.3, -2.0], [2.5, 1.1]] {
        let j = jacobian(&cubic, u);
        let want = [3.0 * u[0] * u[0] - 1.0, 0.0, 0.0, -1.0];
        for (g, w) in j.iter().zip(want) {
            assert!(close(*g, w, 1e-12), "cubic {u:?}: {j:?} vs {want:?}");
        }
        let j = jacobian(&circle, u);
        let want = [2.0 * u[0], 0.0, 2.0 * u[1], -1.0];
        for (g, w) in j.iter().zip(want) {
            assert!(close(*g, w, 1e-12), "circle {u:?}: {j:?} vs {want:?}");
        }
    }
}

/// D2. Newton (50 steps, the MATLAB default; the C ABI default of 6 stops one of these
/// starts at a residual of 4.6e-12 before the step test) from (-2,0), (0.3,0) and (2,0)
/// reaches -1, 0 and 1. The eigenvalues are
/// (2, -1) at +-1 (`3x^2 - 1 = 2`) and (-1, -1) at 0. Tolerance 1e-9: Newton stops at
/// 1e-10.
#[test]
fn three_equilibria_of_the_cubic_field() {
    let m = compiled(CUBIC);
    for (start, want) in [(-2.0, -1.0), (0.3, 0.0), (2.0, 1.0)] {
        let (rc, u, eig) = equilibrium(&m, [start, 0.0], Some(r#"{"max_newton":50}"#));
        assert_eq!(rc, OK, "{}", last_error());
        assert!(
            (u[0] - want).abs() < 1e-9 && u[1].abs() < 1e-9,
            "{start}: {u:?}"
        );
        let fx = 3.0 * want * want - 1.0;
        let mut re = [eig[0], eig[1]];
        re.sort_by(|a, b| b.total_cmp(a));
        let mut w = [fx, -1.0];
        w.sort_by(|a, b| b.total_cmp(a));
        assert!(
            (re[0] - w[0]).abs() < 1e-8 && (re[1] - w[1]).abs() < 1e-8,
            "{eig:?}"
        );
        assert!(eig[2].abs() < 1e-12 && eig[3].abs() < 1e-12, "{eig:?}");
    }
}

/// D1 through the C ABI: `x' = x^3, y' = -y` from (0.01, 0.5) with 50 Newton steps (the
/// MATLAB default) ends at a point with `x` near 1e-8, `y = 0`, the eigenvalues
/// `3 x^2 ~ 0` and -1, and the call is a success so that the front end can label the
/// point non-hyperbolic.
#[test]
fn a_degenerate_equilibrium_comes_back_with_its_zero_eigenvalue() {
    let m = compiled(DEGENERATE);
    let (rc, u, eig) = equilibrium(&m, [0.01, 0.5], Some(r#"{"max_newton":50}"#));
    assert_eq!(rc, OK, "{}", last_error());
    assert!(u[0].abs() < 1e-7 && u[1].abs() < 1e-12, "{u:?}");
    assert!(
        eig[0].abs() < 1e-12 && (eig[1] + 1.0).abs() < 1e-12,
        "{eig:?}"
    );
    assert!(eig[2] == 0.0 && eig[3] == 0.0, "{eig:?}");
}

/// D3. A Newton step that leaves the domain of `log` makes F NaN. The call fails with a
/// numeric error (the engine refuses the NaN value of F) and no panic.
#[test]
fn a_newton_step_into_nan_is_a_numeric_error() {
    let m = compiled(LOG_FIELD);
    let (rc, u, _) = equilibrium(&m, [3.0, 0.0], None);
    assert_eq!(rc, NUMERIC, "{}", last_error());
    assert_eq!(last_error(), "NaN or infinity in F");
    assert!(u.iter().all(|v| v.is_nan()), "{u:?}");
    // From x = 0.5 the same field converges to its root x = 1.
    let (rc, u, _) = equilibrium(&m, [0.5, 0.0], Some(r#"{"max_newton":50}"#));
    assert_eq!(rc, OK, "{}", last_error());
    assert!((u[0] - 1.0).abs() < 1e-9, "{u:?}");
}

/// One `model_equilibrium_many` call from the columns of `u0` (two states): the code, u,
/// the eigenvalues, the residuals and the statuses.
#[allow(clippy::type_complexity)]
fn equilibrium_many(
    m: &Id,
    u0: &[f64],
    opts: &str,
) -> (i32, Vec<f64>, Vec<f64>, Vec<f64>, Vec<i32>) {
    let k = u0.len() / 2;
    let o = CString::new(opts).unwrap();
    let mut u = vec![f64::NAN; 2 * k];
    let mut eig = vec![f64::NAN; 4 * k];
    let mut res = vec![f64::NAN; k];
    let mut status = vec![-1i32; k];
    let rc = unsafe {
        (api().model_equilibrium_many)(
            m.0,
            u0.as_ptr(),
            2,
            k,
            ptr::null(),
            0,
            o.as_ptr(),
            u.as_mut_ptr(),
            2,
            eig.as_mut_ptr(),
            4,
            res.as_mut_ptr(),
            1,
            status.as_mut_ptr(),
            1,
        )
    };
    (rc, u, eig, res, status)
}

/// D3 through the batch: the start that steps into NaN has status NUMERIC, NaN columns and
/// a NaN residual, and the start beside it still converges. The degenerate `x^3` start is
/// status OK with a residual below `tol_f`.
#[test]
fn the_batch_reports_a_nan_step_and_a_degenerate_start() {
    let log = compiled(LOG_FIELD);
    let (rc, u, _, res, status) =
        equilibrium_many(&log, &[3.0, 0.0, 0.5, 0.0], r#"{"max_newton":50}"#);
    assert_eq!(rc, OK, "{}", last_error());
    assert_eq!(status, vec![NUMERIC, OK]);
    assert!(res[0].is_nan(), "{res:?}");
    assert!(u[0].is_nan() && u[1].is_nan(), "{u:?}");
    assert!((u[2] - 1.0).abs() < 1e-9 && res[1] < 1e-10, "{u:?} {res:?}");

    let cubic = compiled(DEGENERATE);
    let (rc, u, eig, res, status) = equilibrium_many(&cubic, &[0.01, 0.5], r#"{"max_newton":50}"#);
    assert_eq!(rc, OK, "{}", last_error());
    assert_eq!(status, vec![OK]);
    assert!(u[0].abs() < 1e-7 && res[0] <= 1e-10, "{u:?} {res:?}");
    assert!(
        eig[0].abs() < 1e-12 && (eig[1] + 1.0).abs() < 1e-12,
        "{eig:?}"
    );
}

/// Reach of the degenerate accept (math audit D1). It fires only when the LU factorization
/// reports a singular matrix inside `max_newton`. From (10, 0.5) the iterates fall as
/// `10 (2/3)^k`, so 50 steps end near 1e-7, above the pivot threshold of 1.2e-8: the solve
/// is `NewtonFailed`, not an equilibrium.
#[test]
fn a_far_start_runs_out_of_steps_before_the_pivot_test_fires() {
    let m = compiled(DEGENERATE);
    let (rc, u, _) = equilibrium(&m, [10.0, 0.5], Some(r#"{"max_newton":50}"#));
    assert_eq!(rc, NUMERIC, "{u:?}");
    let msg = last_error();
    assert!(
        msg.starts_with("Newton failed after 50 iterations, residual "),
        "{msg}"
    );
    let res: f64 = msg.rsplit(' ').next().unwrap().parse().unwrap();
    assert!(res < 1e-20, "{msg}");
}

/// Verify D1 of the 1.0.1 night run. `x' = k (1 - x)`, `y' = -g (y - 1)` with `k = 1e-11`
/// and `g = 1e8` has `|F| = 1e-11` at (0, 1), below `tol_f`, and a Jacobian whose pivots
/// differ by 1e-19. The only equilibrium is (1, 1), so the start must not come back as an
/// equilibrium: the call is a numeric error, as in v1.0.0.
#[test]
fn a_badly_scaled_start_with_a_small_residual_is_not_an_equilibrium() {
    let m = compiled(TWO_TIMESCALE);
    let u0 = [0.0, 1.0];
    let params = [1e-11, 1e8];
    let o = CString::new(r#"{"max_newton":50}"#).unwrap();
    let mut u = [f64::NAN; 2];
    let mut eig = [f64::NAN; 4];
    let rc = unsafe {
        (api().model_equilibrium)(
            m.0,
            u0.as_ptr(),
            2,
            params.as_ptr(),
            2,
            o.as_ptr(),
            u.as_mut_ptr(),
            2,
            eig.as_mut_ptr(),
            4,
        )
    };
    assert_eq!(rc, NUMERIC, "{u:?} {}", last_error());
    assert!(last_error().contains("singular"), "{}", last_error());
}
