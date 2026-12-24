//! Text shared by the ensemble kernels: a prelude per dialect, float literals that survive
//! the round trip through any C-like compiler, and the right-hand side as straight-line code.
//!
//! The same text is built for plain C, OpenCL C, CUDA C and Metal Shading Language. Every
//! construct goes through a `pc_*` macro so the integrator text on top of it is written once.
//! The C dialect is what the tests compile with the system compiler; the other three are
//! checked on a device (CUDA, OpenCL) or on a Mac (Metal).
//!
//! The right-hand side follows `Tape::eval` of `pc-ensemble` op by op, with no fused
//! multiply-add and no reordering, so the kernel and the CPU loop round the same way.

use core::fmt;
use core::fmt::Write as _;

use pc_ir::dag::{Cmp, Fn1, Fn2, NodeId, Op};

/// The language a kernel is written in.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Dialect {
    /// Plain C99. Transcendentals go through a table the host fills in.
    C,
    OpenCl,
    Cuda,
    Msl,
}

impl Dialect {
    pub fn name(self) -> &'static str {
        match self {
            Dialect::C => "c",
            Dialect::OpenCl => "opencl",
            Dialect::Cuda => "cuda",
            Dialect::Msl => "msl",
        }
    }
}

/// How a kernel text writes the product of two reals.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProductForm {
    /// `a * b`. The OpenCL and CUDA texts turn contraction off through the compiler, and C
    /// is compiled without it.
    Plain,
    /// `pc_mul(a, b, pc_z)`, which rounds the product to a real before any add can use it.
    /// Metal's text uses it, because a Metal device can fuse a multiply and an add into one
    /// rounding even in safe math mode with contraction off: the paravirtual GPU of GitHub's
    /// Intel macOS runner did. `pc_z` is a zero the kernel receives at run time (Metal
    /// buffer 14), so no compiler can see through the integer OR in `pc_mul`.
    Rounded,
}

impl ProductForm {
    /// The form of `d`: rounded for Metal, plain for the others.
    pub fn of(d: Dialect) -> ProductForm {
        match d {
            Dialect::Msl => ProductForm::Rounded,
            Dialect::C | Dialect::OpenCl | Dialect::Cuda => ProductForm::Plain,
        }
    }

    /// The product of the operands `a` and `b`, written as one expression.
    pub fn product(self, a: &str, b: &str) -> String {
        match self {
            ProductForm::Plain => format!("{a} * {b}"),
            ProductForm::Rounded => format!("pc_mul({a}, {b}, pc_z)"),
        }
    }
}

/// The scalar type of a kernel.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scalar {
    F32,
    F64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum KernelError {
    /// The right-hand side uses a construct no kernel can run. The text names it.
    Unsupported(String),
    /// Metal Shading Language has no double precision type.
    NoDouble,
}

impl fmt::Display for KernelError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            KernelError::Unsupported(m) => write!(f, "unsupported construct: {m}"),
            KernelError::NoDouble => write!(f, "Metal Shading Language has no double precision"),
        }
    }
}

impl std::error::Error for KernelError {}

/// The name of the construct of `op` that no kernel can run, if there is one.
pub fn unsupported_op(op: &Op) -> Option<&'static str> {
    match *op {
        Op::Dir(_) => Some("directional derivative input"),
        Op::Table(..) => Some("table"),
        Op::TableSlope(..) => Some("table slope"),
        Op::Arg(_) | Op::Call(..) | Op::If(..) | Op::Out(..) => Some("recursive function call"),
        Op::Call1(f, _) => match f {
            Fn1::Erf => Some("erf"),
            Fn1::Erfc => Some("erfc"),
            Fn1::Lgamma => Some("lgamma"),
            _ => None,
        },
        Op::Call2(f, ..) => match f {
            Fn2::BesselJ => Some("besselj"),
            Fn2::BesselY => Some("bessely"),
            Fn2::BesselI => Some("besseli"),
            Fn2::BesselIs => Some("besselis"),
            Fn2::Polygamma => Some("polygamma"),
            _ => None,
        },
        _ => None,
    }
}

/// `v` as a literal of the scalar type that a C compiler reads back to the same value.
///
/// Finite values are hexadecimal floats, so no decimal rounding sits between the host and the
/// device. For `F32` the value is rounded to `f32` first, the way `v as f32` rounds. A
/// negative value is wrapped in parentheses. Infinities and NaN use the `PC_INF` and
/// `PC_NAN` macros of the prelude; a NaN payload is dropped.
pub fn float_literal(v: f64, s: Scalar) -> String {
    if v.is_nan() {
        return "PC_NAN".into();
    }
    let neg = v.is_sign_negative();
    let body = match s {
        Scalar::F64 => {
            if v.is_infinite() {
                "PC_INF".to_string()
            } else {
                hex_body(v.abs().to_bits(), 52, 11, 1023, "")
            }
        }
        Scalar::F32 => {
            let f = v as f32;
            if f.is_infinite() {
                "PC_INF".to_string()
            } else {
                // 23 mantissa bits are 5.75 hex digits: shifting left by one makes six.
                hex_body(u64::from(f.abs().to_bits()), 23, 8, 127, "f")
            }
        }
    };
    if neg { format!("(-{body})") } else { body }
}

/// The hexadecimal float of a non-negative finite value with the given field widths.
fn hex_body(bits: u64, mant_bits: u32, exp_bits: u32, bias: i64, suffix: &str) -> String {
    let mant = bits & ((1u64 << mant_bits) - 1);
    let exp = ((bits >> mant_bits) & ((1u64 << exp_bits) - 1)) as i64;
    if exp == 0 && mant == 0 {
        return format!("0x0p+0{suffix}");
    }
    // Align the mantissa to whole hex digits.
    let digits = mant_bits.div_ceil(4) as usize;
    let aligned = mant << (digits as u32 * 4 - mant_bits);
    let mut frac = format!("{aligned:0digits$x}");
    while frac.ends_with('0') {
        frac.pop();
    }
    let (lead, e) = if exp == 0 {
        (0, 1 - bias)
    } else {
        (1, exp - bias)
    };
    let dot = if frac.is_empty() {
        String::new()
    } else {
        format!(".{frac}")
    };
    format!("0x{lead}{dot}p{e:+}{suffix}")
}

/// The names of the 15 transcendental functions, in the order of the C dialect's table.
pub const C_TABLE: [&str; 15] = [
    "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "exp", "ln", "log10",
    "atan2", "pow", "fmod",
];

/// The macros, types and helpers every kernel text starts with.
pub fn prelude(d: Dialect, s: Scalar) -> Result<String, KernelError> {
    if d == Dialect::Msl && s == Scalar::F64 {
        return Err(KernelError::NoDouble);
    }
    let f32_ = s == Scalar::F32;
    let mut t = String::new();
    let real = if f32_ { "float" } else { "double" };
    let sfx = if f32_ { "f" } else { "" };
    match d {
        Dialect::C => {
            t.push_str("#include <math.h>\n");
            let _ = writeln!(t, "typedef {real} pc_real;");
            t.push_str("typedef unsigned int pc_uint;\ntypedef unsigned long long pc_ulong;\n");
            t.push_str(
                "#define PC_FN static inline\n#define PC_GLOBAL\n#define PC_PRIV\n#define PC_IN const\n#define PC_RESTRICT\n#define PC_CONSTANT static const\n",
            );
            let _ = writeln!(t, "#define PC_INF ((pc_real)INFINITY)");
            let _ = writeln!(t, "#define PC_NAN ((pc_real)NAN)");
            let _ = writeln!(
                t,
                "#define PC_ZERO 0.0{sfx}\n#define PC_ONE 1.0{sfx}\n#define pc_isfinite(x) isfinite(x)"
            );
            for (pc, c) in [
                ("sqrt", "sqrt"),
                ("fabs", "fabs"),
                ("floor", "floor"),
                ("ceil", "ceil"),
            ] {
                let _ = writeln!(t, "#define pc_{pc} {c}{sfx}");
            }
            t.push_str("typedef struct {\n");
            for name in C_TABLE {
                if name == "atan2" || name == "pow" || name == "fmod" {
                    let _ = writeln!(t, "    pc_real (*m_{name})(pc_real, pc_real);");
                } else {
                    let _ = writeln!(t, "    pc_real (*m_{name})(pc_real);");
                }
            }
            t.push_str("} pc_tbl_t;\nstatic pc_tbl_t pc_tbl;\n");
            for name in C_TABLE {
                let _ = writeln!(t, "#define pc_{name} pc_tbl.m_{name}");
            }
            t.push_str("void pc_shim_init(const pc_tbl_t *tbl) { pc_tbl = *tbl; }\n");
        }
        Dialect::OpenCl => {
            if !f32_ {
                t.push_str("#pragma OPENCL EXTENSION cl_khr_fp64 : enable\n");
            }
            // A compiler may fuse a multiply and an add on its own. The ensemble kernel must
            // round every operation, so it matches the CPU backend operation for operation.
            t.push_str("#pragma OPENCL FP_CONTRACT OFF\n");
            let _ = writeln!(t, "typedef {real} pc_real;");
            t.push_str("typedef uint pc_uint;\ntypedef ulong pc_ulong;\n");
            t.push_str(
                "#define PC_FN\n#define PC_GLOBAL __global\n#define PC_PRIV\n#define PC_IN __global const\n#define PC_RESTRICT restrict\n#define PC_CONSTANT __constant\n",
            );
            t.push_str("#define PC_INF ((pc_real)INFINITY)\n#define PC_NAN ((pc_real)NAN)\n");
            let _ = writeln!(
                t,
                "#define PC_ZERO 0.0{sfx}\n#define PC_ONE 1.0{sfx}\n#define pc_isfinite(x) isfinite(x)"
            );
            math_names(&mut t, "", false);
        }
        Dialect::Cuda => {
            let _ = writeln!(t, "typedef {real} pc_real;");
            t.push_str("typedef unsigned int pc_uint;\ntypedef unsigned long long pc_ulong;\n");
            t.push_str(
                "#define PC_FN __device__\n#define PC_GLOBAL\n#define PC_PRIV\n#define PC_IN const\n#define PC_RESTRICT __restrict__\n#define PC_CONSTANT __constant__\n",
            );
            if f32_ {
                t.push_str(
                    "#define PC_INF __int_as_float(0x7f800000)\n#define PC_NAN __int_as_float(0x7fc00000)\n",
                );
            } else {
                t.push_str(
                    "#define PC_INF __longlong_as_double(0x7ff0000000000000LL)\n#define PC_NAN __longlong_as_double(0x7ff8000000000000LL)\n",
                );
            }
            let _ = writeln!(
                t,
                "#define PC_ZERO 0.0{sfx}\n#define PC_ONE 1.0{sfx}\n#define pc_isfinite(x) isfinite(x)"
            );
            math_names(&mut t, sfx, false);
        }
        Dialect::Msl => {
            t.push_str("#include <metal_stdlib>\nusing namespace metal;\n");
            // Metal compiles with fast math unless told otherwise, and the kernel tests for
            // NaN and infinity. Safe math also stops the compiler from fusing a multiply and
            // an add on its own, so a run matches the CPU backend operation for operation.
            // The pragmas are Metal 3.2; an older compiler ignores them, and the host sets the
            // same modes through the compile options.
            t.push_str("#pragma METAL fp math_mode(safe)\n#pragma METAL fp contract(off)\n");
            t.push_str("typedef float pc_real;\ntypedef uint pc_uint;\ntypedef ulong pc_ulong;\n");
            t.push_str(
                "#define PC_FN inline\n#define PC_GLOBAL device\n#define PC_PRIV thread\n#define PC_IN device const\n#define PC_RESTRICT\n#define PC_CONSTANT constant\n",
            );
            t.push_str("#define PC_INF INFINITY\n#define PC_NAN NAN\n");
            t.push_str(
                "#define PC_ZERO 0.0f\n#define PC_ONE 1.0f\n#define pc_isfinite(x) isfinite(x)\n",
            );
            math_names(&mut t, "", true);
            // Every product of reals goes through `pc_mul` (see `ProductForm::Rounded`). The
            // OR with the run-time zero `z` keeps the bits and sits between the product and
            // its use, so the product is rounded before any add, whatever the compiler does.
            t.push_str(
                "PC_FN pc_real pc_mul(pc_real a, pc_real b, pc_uint z) {\n    return as_type<pc_real>(as_type<pc_uint>(a * b) | z);\n}\n",
            );
        }
    }
    // The qualifier of the scratch arrays that a function receives. It starts as the private
    // one. A kernel that keeps its scratch in global memory redefines it as `PC_GLOBAL`:
    // OpenCL C 1.2 and Metal have no generic address space, so a function cannot take both.
    t.push_str("#define PC_SCR PC_PRIV\n");
    Ok(t)
}

/// `#define`s that map the `pc_*` math names to a dialect's functions. `sfx` is the `f`
/// of CUDA's single precision names. `precise` selects Metal's `metal::precise::` versions.
fn math_names(t: &mut String, sfx: &str, precise: bool) {
    let ns = if precise { "metal::precise::" } else { "" };
    for (pc, c) in [
        ("sin", "sin"),
        ("cos", "cos"),
        ("tan", "tan"),
        ("asin", "asin"),
        ("acos", "acos"),
        ("atan", "atan"),
        ("sinh", "sinh"),
        ("cosh", "cosh"),
        ("tanh", "tanh"),
        ("exp", "exp"),
        ("ln", "log"),
        ("log10", "log10"),
        ("atan2", "atan2"),
        ("pow", "pow"),
        ("fmod", "fmod"),
        ("sqrt", "sqrt"),
    ] {
        let _ = writeln!(t, "#define pc_{pc} {ns}{c}{sfx}");
    }
    // Exact in every dialect, so these are not the precise variants.
    for c in ["fabs", "floor", "ceil"] {
        let _ = writeln!(t, "#define pc_{c} {c}{sfx}");
    }
}

fn v(i: u32) -> String {
    format!("v{i}")
}

fn fn1_name(f: Fn1) -> &'static str {
    match f {
        Fn1::Sin => "pc_sin",
        Fn1::Cos => "pc_cos",
        Fn1::Tan => "pc_tan",
        Fn1::Asin => "pc_asin",
        Fn1::Acos => "pc_acos",
        Fn1::Atan => "pc_atan",
        Fn1::Sinh => "pc_sinh",
        Fn1::Cosh => "pc_cosh",
        Fn1::Tanh => "pc_tanh",
        Fn1::Exp => "pc_exp",
        Fn1::Ln => "pc_ln",
        Fn1::Log10 => "pc_log10",
        Fn1::Sqrt => "pc_sqrt",
        Fn1::Abs => "pc_fabs",
        Fn1::Floor => "pc_floor",
        Fn1::Ceil => "pc_ceil",
        Fn1::Heav | Fn1::Sign | Fn1::Erf | Fn1::Erfc | Fn1::Lgamma => "",
    }
}

/// The right-hand side `out[k] = f_k(t, x, p)` as the function `name`.
///
/// `ops` and `outputs` are a tape: each op reads the slots before it. A parameter index equal
/// to `n_p` is the time `t`. The function takes `(pc_real t, PC_SCR const pc_real *x, PC_IN
/// pc_real *p, PC_SCR pc_real *out)`: the state and the output are scratch arrays of the
/// calling thread, private by default and global when the kernel redefines `PC_SCR`, and the
/// parameters are in the device's read-only memory.
pub fn emit_rhs(
    ops: &[Op],
    outputs: &[u32],
    n_p: usize,
    scalar: Scalar,
    name: &str,
) -> Result<String, KernelError> {
    emit_rhs_with(ops, outputs, n_p, scalar, name, ProductForm::Plain)
}

/// [`emit_rhs`] with the products written in the form `pf`. A rounded product reads the
/// zero `pc_z`, which the caller adds to the function's parameters.
pub fn emit_rhs_with(
    ops: &[Op],
    outputs: &[u32],
    n_p: usize,
    scalar: Scalar,
    name: &str,
    pf: ProductForm,
) -> Result<String, KernelError> {
    let mut names: Vec<&'static str> = Vec::new();
    for op in ops {
        if let Some(n) = unsupported_op(op)
            && !names.contains(&n)
        {
            names.push(n);
        }
    }
    if !names.is_empty() {
        return Err(KernelError::Unsupported(names.join(", ")));
    }
    let mut b = String::new();
    let _ = writeln!(
        b,
        "PC_FN void {name}(pc_real t, PC_SCR const pc_real *x, PC_IN pc_real *p, PC_SCR pc_real *out) {{"
    );
    b.push_str("    (void)t;\n    (void)x;\n    (void)p;\n");
    for (i, op) in ops.iter().enumerate() {
        let i = i as u32;
        let id = v(i);
        if let Op::PowI(a, n) = *op {
            emit_powi(&mut b, i, &v(a.0), n, pf);
            continue;
        }
        let expr = op_expr_with(op, &mut |a| v(a.0), n_p, scalar, &id, &mut b, pf);
        let _ = writeln!(b, "    const pc_real {id} = {expr};");
    }
    for (k, &o) in outputs.iter().enumerate() {
        let _ = writeln!(b, "    out[{k}] = {};", v(o));
    }
    b.push_str("}\n");
    Ok(b)
}

/// The C expression of one op whose operands are named by `o`. An op that needs a temporary
/// first (`mod`) writes it to `pre` under the name `{id}_r`. `n_p` is the index of `t` among
/// the parameters. `PowI` and the ops `unsupported_op` refuses are not one expression.
pub fn op_expr(
    op: &Op,
    o: &mut dyn FnMut(NodeId) -> String,
    n_p: usize,
    scalar: Scalar,
    id: &str,
    pre: &mut String,
) -> String {
    op_expr_with(op, o, n_p, scalar, id, pre, ProductForm::Plain)
}

/// [`op_expr`] with a product written in the form `pf`.
pub fn op_expr_with(
    op: &Op,
    o: &mut dyn FnMut(NodeId) -> String,
    n_p: usize,
    scalar: Scalar,
    id: &str,
    pre: &mut String,
    pf: ProductForm,
) -> String {
    match *op {
        Op::Const(bits) => float_literal(f64::from_bits(bits), scalar),
        Op::Var(k) => format!("x[{k}]"),
        Op::Param(j) => {
            if j as usize == n_p {
                "t".to_string()
            } else {
                format!("p[{j}]")
            }
        }
        Op::Neg(a) => format!("-{}", o(a)),
        Op::Add(a, c) => format!("{} + {}", o(a), o(c)),
        Op::Sub(a, c) => format!("{} - {}", o(a), o(c)),
        Op::Mul(a, c) => pf.product(&o(a), &o(c)),
        // `t == 0` gives +0 whatever `p` is; see `Op::ZMul`.
        Op::ZMul(t, p) => {
            let t = o(t);
            let tp = pf.product(&t, &o(p));
            format!("({t} == PC_ZERO) ? PC_ZERO : {tp}")
        }
        Op::Div(a, c) => format!("{} / {}", o(a), o(c)),
        // `n == 0` gives +0 whatever `d` is; see `Op::ZDiv`.
        Op::ZDiv(n, d) => format!("({0} == PC_ZERO) ? PC_ZERO : {0} / {1}", o(n), o(d)),
        Op::Call1(f, a) => {
            let x = o(a);
            match f {
                Fn1::Heav => format!("({x} >= PC_ZERO) ? PC_ONE : PC_ZERO"),
                Fn1::Sign => format!(
                    "({x} > PC_ZERO) ? PC_ONE : (({x} < PC_ZERO) ? (-PC_ONE) : (({x} == PC_ZERO) ? PC_ZERO : PC_NAN))"
                ),
                _ => format!("{}({x})", fn1_name(f)),
            }
        }
        Op::Call2(f, a, c) => {
            let (x, y) = (o(a), o(c));
            match f {
                Fn2::Atan2 => format!("pc_atan2({x}, {y})"),
                Fn2::Pow => format!("pc_pow({x}, {y})"),
                Fn2::Mod => {
                    let _ = writeln!(pre, "    const pc_real {id}_r = pc_fmod({x}, {y});");
                    format!("({id}_r < PC_ZERO) ? ({id}_r + {y}) : {id}_r")
                }
                Fn2::Min => format!("({x} < {y}) ? {x} : {y}"),
                Fn2::Max => format!("({x} > {y}) ? {x} : {y}"),
                Fn2::BesselJ | Fn2::BesselY | Fn2::BesselI | Fn2::BesselIs | Fn2::Polygamma => {
                    unreachable!("not one expression")
                }
            }
        }
        Op::Cmp(c, a, d) => {
            let sym = match c {
                Cmp::Lt => "<",
                Cmp::Le => "<=",
                Cmp::Gt => ">",
                Cmp::Ge => ">=",
                Cmp::Eq => "==",
            };
            format!("({} {sym} {}) ? PC_ONE : PC_ZERO", o(a), o(d))
        }
        Op::And(a, c) => format!(
            "(({} != PC_ZERO) && ({} != PC_ZERO)) ? PC_ONE : PC_ZERO",
            o(a),
            o(c)
        ),
        Op::Or(a, c) => format!(
            "(({} != PC_ZERO) || ({} != PC_ZERO)) ? PC_ONE : PC_ZERO",
            o(a),
            o(c)
        ),
        Op::Not(a) => format!("({} == PC_ZERO) ? PC_ONE : PC_ZERO", o(a)),
        Op::Select(c, a, d) => format!("({} != PC_ZERO) ? {} : {}", o(c), o(a), o(d)),
        Op::PowI(..)
        | Op::Dir(_)
        | Op::Table(..)
        | Op::TableSlope(..)
        | Op::Arg(_)
        | Op::Call(..)
        | Op::If(..)
        | Op::Out(..) => unreachable!("not one expression"),
    }
}

/// `v{i} = base^n` in the order documented on `Op::PowI`.
fn emit_powi(b: &mut String, i: u32, base0: &str, n: i32, pf: ProductForm) {
    let mut m = n.unsigned_abs();
    let mut base = base0.to_string();
    let mut acc: Option<String> = None;
    let mut k = 0;
    if m == 0 {
        let _ = writeln!(b, "    const pc_real {} = PC_ONE;", v(i));
        return;
    }
    loop {
        if m & 1 == 1 {
            acc = Some(match acc {
                None => base.clone(),
                Some(a) => {
                    let nm = format!("v{i}_{k}");
                    k += 1;
                    let _ = writeln!(b, "    const pc_real {nm} = {};", pf.product(&a, &base));
                    nm
                }
            });
        }
        m >>= 1;
        if m == 0 {
            break;
        }
        let nb = format!("v{i}_{k}");
        k += 1;
        let _ = writeln!(b, "    const pc_real {nb} = {};", pf.product(&base, &base));
        base = nb;
    }
    let r = acc.unwrap_or_else(|| "PC_ONE".into());
    if n < 0 {
        let _ = writeln!(b, "    const pc_real {} = PC_ONE / {r};", v(i));
    } else {
        let _ = writeln!(b, "    const pc_real {} = {r};", v(i));
    }
}

/// From this many math calls in its right-hand side a CUDA kernel makes calls out of line
/// ([`cuda_far_calls`]).
///
/// Measured on an RTX 5060 laptop GPU, models of 200 calls of one function on 4 states, driver
/// cache off: compile and load take 6 to 68 s in line and 0.5 to 1.4 s out of line in double
/// precision, 1.2 to 18.5 s and 0.3 to 1 s in single. A step costs at most about 8 percent more
/// out of line in double precision. In single precision it costs 1.5 to 2.8 times as much for
/// most functions, see [`FAR_SINGLE`].
pub const CUDA_FAR_CALLS: usize = 100;

/// The functions of [`C_TABLE`] that also go out of line in single precision, bit `i` for
/// `C_TABLE[i]`: `sin`, `cos`, `tan` and `fmod`, whose step is not slower out of line. The
/// others stay in line, where their step is fast.
const FAR_SINGLE: u16 = 0b100_0000_0000_0111;

/// The CUDA right-hand side `rhs` with math calls out of line when it makes `at` of them or
/// more, and `rhs` as it is otherwise. In double precision every function goes out of line, in
/// single precision those of [`FAR_SINGLE`].
///
/// NVRTC inlines every call of a math function, and the time NVRTC and the driver need grows
/// much faster than the number of inlined bodies. Out of line, each name of [`C_TABLE`] that
/// goes out of line is one `__noinline__` device function `pc_far_<name>` around `pc_<name>`,
/// and the calls go there. The functions are the same, so the results of a kernel compiled with
/// `--fmad=false` do not change. With `--fmad=true` they change in the last bit, so the FMA
/// tier does not use this.
/// `sqrt`, `fabs`, `floor` and `ceil` are single instructions and stay as they are.
pub fn cuda_far_calls(rhs: String, at: usize, scalar: Scalar) -> String {
    let mut calls = 0;
    // Bit `i`: `rhs` calls `C_TABLE[i]`.
    let mut used = 0u16;
    for (i, name) in C_TABLE.iter().enumerate() {
        let n = rhs.matches(&format!("pc_{name}(")).count();
        calls += n;
        used |= u16::from(n > 0) << i;
    }
    if scalar == Scalar::F32 {
        used &= FAR_SINGLE;
    }
    if calls < at || used == 0 {
        return rhs;
    }
    let mut head = String::new();
    let mut body = rhs;
    for (i, name) in C_TABLE.iter().enumerate() {
        if used & (1 << i) == 0 {
            continue;
        }
        let (formals, actuals) = if matches!(*name, "atan2" | "pow" | "fmod") {
            ("pc_real a, pc_real b", "a, b")
        } else {
            ("pc_real a", "a")
        };
        let _ = writeln!(
            head,
            "__device__ __noinline__ pc_real pc_far_{name}({formals}) {{\n    return pc_{name}({actuals});\n}}"
        );
        body = body.replace(&format!("pc_{name}("), &format!("pc_far_{name}("));
    }
    head.push_str(&body);
    head
}
