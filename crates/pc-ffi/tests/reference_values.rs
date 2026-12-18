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
const DEGENERATE: &str = "x'=x^3\ny'=-y\ndone\n";
/// `f(x) = -log(x)` has the root x = 1 and `f'(x) = -1/x`; from x = 3 the Newton step
/// `x - f/f'` is `3 - 3 ln 3 = -0.2958`, outside the domain of `log`.
const LOG_FIELD: &str = "x'=-log(x)\ny'=-y\ndone\n";

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    assert!(!p.is_null());
    unsafe { &*p }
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
/// numeric error (the first Newton step lands at a NaN F, and the next Jacobian is not finite)
/// and no panic.
#[test]
fn a_newton_step_into_nan_is_a_numeric_error() {
    let m = compiled(LOG_FIELD);
    let (rc, u, _) = equilibrium(&m, [3.0, 0.0], None);
    assert_eq!(rc, NUMERIC, "{}", last_error());
    assert!(u.iter().all(|v| v.is_nan()), "{u:?}");
    // From x = 0.5 the same field converges to its root x = 1.
    let (rc, u, _) = equilibrium(&m, [0.5, 0.0], Some(r#"{"max_newton":50}"#));
    assert_eq!(rc, OK, "{}", last_error());
    assert!((u[0] - 1.0).abs() < 1e-9, "{u:?}");
}
