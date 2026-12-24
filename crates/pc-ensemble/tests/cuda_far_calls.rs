//! A CUDA kernel with many math calls makes them out of line (ensgpu-1). NVRTC and the driver
//! take tens of seconds for a kernel that inlines a thousand of them.

mod common;

use common::*;
use pc_codegen::kernel::{CUDA_FAR_CALLS, Dialect, Scalar};
use pc_ensemble::Tape;
use pc_ensemble::cuda::force_far_calls;
use pc_ensemble::device::{Backend, BackendState, find_device, list_devices};
use pc_ensemble::kernel::{Integrator, kernel_source};
use pc_ensemble::run::run_on;
use pc_ensemble::{Math, Method, Precision, StackLayout};

/// The sum of `sin(x+k)` for `k` in `from..to`, bracketed in halves: the reader stops at 200
/// nested levels, and a sum written term after term nests once per term.
fn sines(from: usize, to: usize) -> String {
    if to - from == 1 {
        return format!("sin(x+{from})");
    }
    let mid = from + (to - from) / 2;
    format!("({}+{})", sines(from, mid), sines(mid, to))
}

/// `x' = sum of sin(x + k)` over `calls` values of `k`, so the right-hand side has exactly
/// `calls` math calls.
fn many_sines(calls: usize) -> String {
    format!("x'={}\ndone\n", sines(1, calls + 1))
}

fn text(src: &str, scalar: Scalar, dialect: Dialect) -> String {
    let tape = Tape::build(&build_model(src)).expect("tape");
    kernel_source(&tape, Integrator::Rk4, scalar, dialect).expect("kernel source")
}

#[test]
fn a_cuda_kernel_with_many_math_calls_makes_them_out_of_line() {
    let src = many_sines(1500);
    for scalar in [Scalar::F32, Scalar::F64] {
        let cuda = text(&src, scalar, Dialect::Cuda);
        assert!(cuda.contains("__noinline__"), "{scalar:?}");
    }
    for dialect in [Dialect::C, Dialect::OpenCl, Dialect::Msl] {
        assert!(!text(&src, Scalar::F32, dialect).contains("noinline"));
    }
}

/// `calls` calls of `f`, each with its number for `#`, summed in halves.
fn sum_of(f: &str, calls: usize) -> String {
    let mut t: Vec<String> = (1..=calls)
        .map(|k| f.replace('#', &k.to_string()))
        .collect();
    while t.len() > 1 {
        t = t.chunks(2).map(|c| format!("({})", c.join("+"))).collect();
    }
    t.remove(0)
}

/// In single precision a call out of line makes most functions 1.5 to 2.8 times slower per step
/// on the device, so only the functions that gain by it (sin, cos, tan, mod) go out of line.
#[test]
fn a_single_precision_kernel_keeps_the_calls_that_are_faster_in_line() {
    let sum = |f| sum_of(f, CUDA_FAR_CALLS);
    for f in [
        "exp(x*#e-3)",
        "ln(x*x+#)",
        "(x*x+#)^0.3",
        "atan2(x+#,2)",
        "tanh(x+#)",
    ] {
        let src = format!("x'={}\ndone\n", sum(f));
        let single = text(&src, Scalar::F32, Dialect::Cuda);
        assert!(!single.contains("noinline"), "{f}");
        assert!(
            text(&src, Scalar::F64, Dialect::Cuda).contains("noinline"),
            "{f}"
        );
    }
    // A model with both kinds moves only the ones that gain.
    let src = format!("x'={}+{}\ndone\n", sum("sin(x+#)"), sum("exp(x*#e-3)"));
    let single = text(&src, Scalar::F32, Dialect::Cuda);
    assert_eq!(single.matches("__noinline__").count(), 1);
    assert!(single.contains("pc_far_sin(") && !single.contains("pc_far_exp("));
    assert!(text(&src, Scalar::F64, Dialect::Cuda).contains("pc_far_exp("));
}

#[test]
fn small_cuda_kernels_keep_their_inline_calls() {
    let below = many_sines(CUDA_FAR_CALLS - 1);
    let at = many_sines(CUDA_FAR_CALLS);
    for scalar in [Scalar::F32, Scalar::F64] {
        assert!(!text(&below, scalar, Dialect::Cuda).contains("noinline"));
        let far = text(&at, scalar, Dialect::Cuda);
        assert_eq!(
            far.matches("__noinline__").count(),
            1,
            "one function per name"
        );
        assert_eq!(far.matches("pc_far_sin(x[0]").count(), 0);
        assert_eq!(far.matches("pc_far_sin(v").count(), CUDA_FAR_CALLS);
        // The integrator's own `pc_pow` and the macro definitions are as before.
        assert!(!far.contains("pc_far_pow"), "{scalar:?}");
    }
}

/// Every math function a kernel has, with constant and computed exponents and arguments that
/// come close to special values.
const EVERY_CALL: &str = "par a=0.7,q=1.3
f1=sin(x*7)+cos(y*11)+tan(x-y)+asin(x/(1+abs(x)))+acos(y/(1+abs(y)))+atan(x*y)
f2=sinh(x/4)+cosh(y/4)+tanh(x*3)+exp(-x*x)+exp(y/8)+ln(1+x*x)+log10(2+y*y)
f3=atan2(x,y)+atan2(y,1e-300)+mod(x*13,3)+mod(y,x*x+2.5)
f4=(x*x+1)^0.5+(x*x+1)^1.5+(y*y+1)^(-0.5)+(x*x+1)^q+2^y+(y*y)^0.3+(abs(x)+0.1)^y+abs(x)^(1/3)
x'=a*sin(y)-x+1e-3*(f1+f2+f3+f4)
y'=cos(x)-y*exp(-x*x)+1e-3*(f1-f2+f3-f4)
done
";

/// The same calls in a recursive function, so that they are on the call stack of the kernel.
const EVERY_CALL_RECURSIVE: &str = "par a=0.7
f(u,n)=if(n<1)then(u)else(f(sin(u)+exp(-u*u)+ln(1+u*u)+(u*u+1)^0.3+atan2(u,a),n-1))
x'=f(x,5)-x
done
";

struct Reset;

impl Drop for Reset {
    fn drop(&mut self) {
        force_far_calls(None);
    }
}

#[test]
fn the_calls_out_of_line_give_the_bits_of_the_inline_calls_on_the_device() {
    let state = list_devices()
        .backends
        .iter()
        .find(|(b, _)| *b == Backend::Cuda)
        .map(|(_, s)| s.clone())
        .expect("cuda is listed");
    let device = match state {
        BackendState::Available => find_device(Backend::Cuda, 0).expect("device 0"),
        BackendState::Unavailable(why) => return skip_gpu("cuda", &why),
        BackendState::NotBuilt => return skip_gpu("cuda", "not built into this binary"),
    };
    let _reset = Reset;
    let members = 1024;
    let mut checked = 0;
    for (src, states, stacks) in [
        (EVERY_CALL, 2, &[StackLayout::Member][..]),
        (
            EVERY_CALL_RECURSIVE,
            1,
            &[StackLayout::Member, StackLayout::Warp],
        ),
    ] {
        let m = build_model(src);
        // Starts from -3 to 3, with exact zeros and ones among them.
        let x0: Vec<f64> = (0..members * states)
            .map(|k| ((k * 31) % 1537) as f64 / 256.0 - 3.0)
            .collect();
        let params: &[f64] = if states == 2 { &[0.7, 1.3] } else { &[0.7] };
        // The FMA rows check that this tier stays inline: with its calls out of line the last
        // bit of its results changes.
        let rows = [
            (Precision::Double, Math::Exact, false),
            (Precision::Double, Math::Exact, true),
            (Precision::Double, Math::Fma, false),
            (Precision::Double, Math::Fma, true),
            (Precision::Single, Math::Exact, false),
            (Precision::Single, Math::Exact, true),
        ];
        for &stack in stacks {
            for (precision, math, adaptive) in rows {
                if precision == Precision::Double && !device.fp64 {
                    continue;
                }
                let method = match (adaptive, precision) {
                    (false, _) => Method::Rk4 { dt: 0.01 },
                    (true, Precision::Double) => DP5_STD,
                    (true, Precision::Single) => DP5_SINGLE,
                };
                let mut j = job(&m, members, &x0, params, 2.0, method, precision);
                j.math = math;
                j.stack = stack;
                // `mod` jumps, so DP5 can spend many steps at one point. A member that reaches
                // the limit stops with that status, which is compared too.
                j.max_steps = 2000;
                let go = |at| {
                    force_far_calls(Some(at));
                    run_on(&device, &j, &NO_CANCEL()).expect("cuda run")
                };
                let inline = go(usize::MAX);
                let far = go(1);
                let what = format!("{states} states {stack:?} {precision:?} {math:?} {adaptive}");
                assert_eq!(bits(&inline.states), bits(&far.states), "{what}");
                assert_eq!(bits(&inline.t_reached), bits(&far.t_reached), "{what}");
                assert_eq!(inline.status, far.status, "{what}");
                assert_eq!(inline.accepted, far.accepted, "{what}");
                assert_eq!(inline.rejected, far.rejected, "{what}");
                assert!(inline.states.iter().any(|v| v.is_finite()), "{what}");
                checked += 1;
            }
        }
    }
    assert!(checked >= 6, "{checked}");
}
