//! AOT C emitter.
//!
//! [`emit_c`] turns DAG entries into one self-contained C99 file that includes only
//! `<stdint.h>` and calls no libm function. Every transcendental goes through the
//! `pc_math_t` function table that the host passes to `pc_aot_init`, so the file gives the
//! same bits as `pc_ir::eval::eval` and the JIT when the host passes `pc_ir::math::MATH`.
//! Build it with `-ffp-contract=off`; a fused multiply-add would change the rounding.
//!
//! Constants and table data are written from their bit patterns (`pc_bits` for constants, a
//! `uint64_t` view of each table), because decimal text cannot spell NaN payloads or tell
//! +0.0 from -0.0 in every compiler. A table that the interpreter treats as malformed lowers
//! to a NaN constant, as in the JIT.

use crate::sha256;
use pc_ir::Entry;
use pc_ir::EntryKind;
use pc_ir::IrModel;
use pc_ir::dag::{Cmp, Dag, Fn1, Fn2, NodeId, Op};
use pc_ir::eval::children;
use pc_ir::math::table_ok;
use std::fmt;
use std::fmt::Write;

/// One field of `pc_math_t`: its name and the C parameter list.
const FIELDS: [(&str, &str); 28] = [
    ("sin", "double"),
    ("cos", "double"),
    ("tan", "double"),
    ("asin", "double"),
    ("acos", "double"),
    ("atan", "double"),
    ("atan2", "double, double"),
    ("sinh", "double"),
    ("cosh", "double"),
    ("tanh", "double"),
    ("exp", "double"),
    ("ln", "double"),
    ("log10", "double"),
    ("sqrt", "double"),
    ("pow", "double, double"),
    ("erf", "double"),
    ("erfc", "double"),
    ("lgamma", "double"),
    ("besselj", "double, double"),
    ("bessely", "double, double"),
    ("polygamma", "double, double"),
    ("floor", "double"),
    ("ceil", "double"),
    ("pc_mod", "double, double"),
    ("table", "const double *, double"),
    ("table_slope", "const double *, double"),
    ("besseli", "double, double"),
    ("besselis", "double, double"),
];

/// The field names of `pc_math_t` in order; the same order as `pc_ir::math::MathTable`.
#[cfg(test)]
pub(crate) const MATH_FIELDS: [&str; 28] = {
    let mut names = [""; 28];
    let mut i = 0;
    while i < FIELDS.len() {
        names[i] = FIELDS[i].0;
        i += 1;
    }
    names
};

const NAN_BITS: u64 = 0x7ff8_0000_0000_0000;

const PRELUDE: &str = "\
#include <stdint.h>

#if defined(_MSC_VER)
#pragma fp_contract(off)
#elif defined(__clang__)
#pragma STDC FP_CONTRACT OFF
#endif

#ifdef _WIN32
#define PC_EXPORT __declspec(dllexport)
#else
#define PC_EXPORT __attribute__((visibility(\"default\")))
#endif

#if defined(__GNUC__) || defined(__clang__)
#define PC_UNUSED __attribute__((unused))
#else
#define PC_UNUSED
#endif

PC_UNUSED static inline double pc_bits(uint64_t b) {
    union { uint64_t u; double d; } c;
    c.u = b;
    return c.d;
}

PC_UNUSED static inline double pc_fabs(double x) {
    union { uint64_t u; double d; } c;
    c.d = x;
    c.u &= 0x7fffffffffffffffULL;
    return c.d;
}

PC_UNUSED static inline double pc_heav(double x) { return x >= 0.0 ? 1.0 : 0.0; }

PC_UNUSED static inline double pc_sign(double x) {
    if (x > 0.0) return 1.0;
    if (x < 0.0) return -1.0;
    if (x == 0.0) return 0.0;
    return pc_bits(0x7ff8000000000000ULL);
}

PC_UNUSED static inline double pc_min(double x, double y) { return x < y ? x : y; }

PC_UNUSED static inline double pc_max(double x, double y) { return x > y ? x : y; }

";

/// A C identifier for `name`: other characters become `_`, and a leading digit (or an
/// empty name) gets a `_` in front. [`emit_c`] uses this for every entry function, so a
/// host looks the symbol up under `c_ident(name)`.
pub fn c_ident(name: &str) -> String {
    let mut s: String = name
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    if s.is_empty() || s.starts_with(|c: char| c.is_ascii_digit()) {
        s.insert(0, '_');
    }
    s
}

/// A name that [`emit_c`] cannot use for an entry function.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CNameError {
    /// Emitted C would exceed the output budget.
    TooLarge,
    /// Two names have the same C identifier.
    Duplicate {
        first: String,
        second: String,
        ident: String,
    },
    /// The C identifier of a name is reserved; see [`emit_c`].
    Reserved { name: String, ident: String },
    /// The entry reads a recursive function call, which the C emitter does not lower. The
    /// front end builds such a model on the JIT instead (SPEC 8af-5, F-5).
    Recursive { name: String },
}

impl fmt::Display for CNameError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            CNameError::TooLarge => write!(f, "emitted C exceeds the 16 MiB limit"),
            CNameError::Duplicate {
                first,
                second,
                ident,
            } => write!(
                f,
                "entries {first:?} and {second:?} both map to C name {ident}"
            ),
            CNameError::Reserved { name, ident } => {
                write!(
                    f,
                    "entry {name:?} maps to C name {ident}, which is reserved"
                )
            }
            CNameError::Recursive { name } => write!(
                f,
                "entry {name:?} calls a recursive function, which compiled C does not run; the JIT runs the model"
            ),
        }
    }
}

impl std::error::Error for CNameError {}

/// C keywords through C23 that do not start with `_` (those are caught by the `_` rule),
/// plus `asm`, which gcc and clang treat as a keyword in their GNU modes.
const C_KEYWORDS: [&str; 46] = [
    "alignas",
    "alignof",
    "asm",
    "auto",
    "bool",
    "break",
    "case",
    "char",
    "const",
    "constexpr",
    "continue",
    "default",
    "do",
    "double",
    "else",
    "enum",
    "extern",
    "false",
    "float",
    "for",
    "goto",
    "if",
    "inline",
    "int",
    "long",
    "nullptr",
    "register",
    "restrict",
    "return",
    "short",
    "signed",
    "sizeof",
    "static",
    "static_assert",
    "struct",
    "switch",
    "thread_local",
    "true",
    "typedef",
    "typeof",
    "typeof_unqual",
    "union",
    "unsigned",
    "void",
    "volatile",
    "while",
];

/// Prefixes of the macros that `<stdint.h>` defines or that C reserves for it.
const STDINT_MACRO_PREFIXES: [&str; 7] = [
    "INT",
    "UINT",
    "PTRDIFF_",
    "SIZE_",
    "SIG_ATOMIC_",
    "WCHAR_",
    "WINT_",
];

/// Whether the emitted file cannot define a function named `ident`.
fn reserved(ident: &str) -> bool {
    C_KEYWORDS.contains(&ident)
        || matches!(ident, "main" | "linux" | "unix" | "i386")
        || ident.starts_with('_')
        || ident.starts_with("pc_")
        || ident.starts_with("PC_")
        || ((ident.starts_with("int") || ident.starts_with("uint")) && ident.ends_with("_t"))
        || STDINT_MACRO_PREFIXES.iter().any(|p| ident.starts_with(p))
}

/// `pc_bits(...)` for a constant, with the decimal value in a comment.
fn konst(bits: u64) -> String {
    let x = f64::from_bits(bits);
    format!("pc_bits(0x{bits:016x}ULL) /* {x:e} */")
}

fn nan_const() -> String {
    konst(NAN_BITS)
}

/// An entry with at least this many outputs that are the constant +0.0 clears `out` with a
/// loop and stores only the other outputs. A dense Jacobian of a sparse model has thousands
/// of zero entries, and one store statement each makes gcc -O2 slow. Clearing the zeros with
/// a loop makes the build about 10 times faster (200 states: 79 s to 7.5 s).
const MIN_ZERO_OUTPUTS: usize = 16;

/// Whether output `o` is the constant +0.0, so that `out[k] = o` (or `o + 0.0`) stores +0.0.
fn is_zero_output(dag: &Dag, o: NodeId) -> bool {
    (o.0 as usize) < dag.len() && matches!(dag.op(o), Op::Const(0))
}

/// Which outputs of an entry get their own store, and whether the entry clears `out` first.
/// With a clear, the +0.0 outputs are left out of the stores.
fn stored_outputs(dag: &Dag, outputs: &[NodeId]) -> (Vec<bool>, bool) {
    let zeros = outputs.iter().filter(|&&o| is_zero_output(dag, o)).count();
    let clear = zeros >= MIN_ZERO_OUTPUTS;
    let store = outputs
        .iter()
        .map(|&o| !(clear && is_zero_output(dag, o)))
        .collect();
    (store, clear)
}

/// The nodes this entry emits: those reachable from `outputs`, except that a table node
/// whose table is unusable becomes a NaN constant and keeps its argument dead. The set is a
/// bitset: node `i` is bit `i & 63` of word `i >> 6`.
fn live_set(dag: &Dag, outputs: &[NodeId]) -> Vec<u64> {
    let len = dag.len();
    let mut live = vec![0u64; len.div_ceil(64)];
    let mark = |live: &mut [u64], i: usize| {
        if i < len {
            live[i >> 6] |= 1u64 << (i & 63);
        }
    };
    for o in outputs {
        mark(&mut live, o.0 as usize);
    }
    for i in (0..len).rev() {
        if (live[i >> 6] >> (i & 63)) & 1 == 0 {
            continue;
        }
        let op = dag.op(NodeId(i as u32));
        if let Op::Table(t, _) | Op::TableSlope(t, _) = *op
            && !dag.tables.get(t as usize).is_some_and(|d| table_ok(d))
        {
            continue;
        }
        children(op, &mut |c| mark(&mut live, c.0 as usize));
    }
    live
}

/// Calls `f` with the index of every set bit of `live`, in increasing order.
fn for_each_live(live: &[u64], mut f: impl FnMut(usize)) {
    for (w, &word) in live.iter().enumerate() {
        let mut bits = word;
        while bits != 0 {
            f((w << 6) | bits.trailing_zeros() as usize);
            bits &= bits - 1;
        }
    }
}

fn math1(f: Fn1) -> &'static str {
    match f {
        Fn1::Sin => "pc_math->sin",
        Fn1::Cos => "pc_math->cos",
        Fn1::Tan => "pc_math->tan",
        Fn1::Asin => "pc_math->asin",
        Fn1::Acos => "pc_math->acos",
        Fn1::Atan => "pc_math->atan",
        Fn1::Sinh => "pc_math->sinh",
        Fn1::Cosh => "pc_math->cosh",
        Fn1::Tanh => "pc_math->tanh",
        Fn1::Exp => "pc_math->exp",
        Fn1::Ln => "pc_math->ln",
        Fn1::Log10 => "pc_math->log10",
        Fn1::Sqrt => "pc_math->sqrt",
        Fn1::Abs => "pc_fabs",
        Fn1::Erf => "pc_math->erf",
        Fn1::Erfc => "pc_math->erfc",
        Fn1::Lgamma => "pc_math->lgamma",
        Fn1::Floor => "pc_math->floor",
        Fn1::Ceil => "pc_math->ceil",
        Fn1::Heav => "pc_heav",
        Fn1::Sign => "pc_sign",
    }
}

fn math2(f: Fn2) -> &'static str {
    match f {
        Fn2::Atan2 => "pc_math->atan2",
        Fn2::Pow => "pc_math->pow",
        Fn2::Mod => "pc_math->pc_mod",
        Fn2::BesselJ => "pc_math->besselj",
        Fn2::BesselY => "pc_math->bessely",
        Fn2::BesselI => "pc_math->besseli",
        Fn2::BesselIs => "pc_math->besselis",
        Fn2::Polygamma => "pc_math->polygamma",
        Fn2::Min => "pc_min",
        Fn2::Max => "pc_max",
    }
}

fn var(id: NodeId) -> String {
    format!("t{}", id.0)
}

/// Statements for `PowI`, in the multiplication order documented on `Op::PowI`.
fn powi(out: &mut String, id: NodeId, a: NodeId, n: i32) {
    let mut m = n.unsigned_abs();
    let mut base = var(a);
    let mut acc: Option<String> = None;
    let mut k = 0;
    let mut step = |out: &mut String, expr: String| {
        k += 1;
        let name = format!("t{}_{k}", id.0);
        let _ = writeln!(out, "    const double {name} = {expr};");
        name
    };
    loop {
        if m == 0 {
            break;
        }
        if m & 1 == 1 {
            acc = Some(match acc {
                None => base.clone(),
                Some(a) => step(out, format!("{a} * {base}")),
            });
        }
        m >>= 1;
        if m == 0 {
            break;
        }
        base = step(out, format!("{base} * {base}"));
    }
    let r = acc.unwrap_or_else(|| "1.0".to_string());
    let expr = if n < 0 { format!("1.0 / {r}") } else { r };
    let _ = writeln!(out, "    const double {} = {expr};", var(id));
}

/// Array lengths of one entry: leaf indices at or past them read as NaN, as in `eval`.
struct Lens {
    x: usize,
    p: usize,
    v: usize,
}

fn leaf(name: &str, i: u32, len: usize) -> String {
    if (i as usize) < len {
        format!("{name}[{i}]")
    } else {
        nan_const()
    }
}

fn node(out: &mut String, dag: &Dag, id: NodeId, lens: &Lens, table_ok: &dyn Fn(u32) -> bool) {
    let t = var(id);
    let expr = match *dag.op(id) {
        Op::Const(b) => konst(b),
        Op::Var(i) => leaf("x", i, lens.x),
        Op::Param(j) => leaf("p", j, lens.p),
        Op::Dir(k) => leaf("v", k, lens.v),
        Op::Neg(a) => format!("-{}", var(a)),
        Op::Add(a, b) => format!("{} + {}", var(a), var(b)),
        Op::Sub(a, b) => format!("{} - {}", var(a), var(b)),
        Op::Mul(a, b) => format!("{} * {}", var(a), var(b)),
        // `t == 0.0` gives +0 whatever `p` is; see `Op::ZMul`.
        Op::ZMul(t, p) => format!("({0} == 0.0) ? 0.0 : {0} * {1}", var(t), var(p)),
        Op::Div(a, b) => format!("{} / {}", var(a), var(b)),
        // `n == 0.0` gives +0 whatever `d` is; see `Op::ZDiv`.
        Op::ZDiv(n, d) => format!("({0} == 0.0) ? 0.0 : {0} / {1}", var(n), var(d)),
        Op::PowI(a, n) => {
            powi(out, id, a, n);
            return;
        }
        Op::Call1(f, a) => format!("{}({})", math1(f), var(a)),
        Op::Call2(f, a, b) => format!("{}({}, {})", math2(f), var(a), var(b)),
        Op::Cmp(c, a, b) => {
            let o = match c {
                Cmp::Lt => "<",
                Cmp::Le => "<=",
                Cmp::Gt => ">",
                Cmp::Ge => ">=",
                Cmp::Eq => "==",
            };
            format!("({} {o} {}) ? 1.0 : 0.0", var(a), var(b))
        }
        Op::And(a, b) => format!("({} != 0.0 && {} != 0.0) ? 1.0 : 0.0", var(a), var(b)),
        Op::Or(a, b) => format!("({} != 0.0 || {} != 0.0) ? 1.0 : 0.0", var(a), var(b)),
        Op::Not(a) => format!("({} == 0.0) ? 1.0 : 0.0", var(a)),
        Op::Select(c, a, b) => format!("({} != 0.0) ? {} : {}", var(c), var(a), var(b)),
        // `emit_c_tagged` refuses an entry that reads one of these.
        Op::Arg(_) | Op::Call(..) | Op::If(..) | Op::Out(..) => nan_const(),
        Op::Table(tid, a) if table_ok(tid) => {
            format!("pc_math->table(pc_table_{tid}.d, {})", var(a))
        }
        Op::TableSlope(tid, a) if table_ok(tid) => {
            format!("pc_math->table_slope(pc_table_{tid}.d, {})", var(a))
        }
        Op::Table(..) | Op::TableSlope(..) => nan_const(),
    };
    let _ = writeln!(out, "    const double {t} = {expr};");
}

/// Emits a C99 file with one exported function per `(name, entry)` pair.
///
/// Plain entries (`F`, `Aux`, `JacU`, `JacP`) get `void name(const double *x, const double
/// *p, double *out)`; `Dir` entries get `void name(const double *x, const double *p, const
/// double *v, double *out)`. The array lengths are the contract in `pc_ir::entry`.
///
/// Each function is named `c_ident(name)`. A [`CNameError`] is returned, and no text, when
/// two names have the same `c_ident`, or when a `c_ident` is reserved:
/// - a C keyword through C23, or `asm`;
/// - `main`, or `linux`, `unix` or `i386`, which gcc and clang predefine as macros in their
///   GNU modes;
/// - a name that starts with `_` (reserved at file scope), `pc_` or `PC_` (used by this
///   file);
/// - a `<stdint.h>` type (`int...` or `uint...` ending in `_t`) or macro (starting with
///   `INT`, `UINT`, `PTRDIFF_`, `SIZE_`, `SIG_ATOMIC_`, `WCHAR_` or `WINT_`).
///
/// The names should also avoid other C library functions with external linkage, such as
/// `sin` or `printf`, which C reserves; that is not checked.
///
/// Rules for the caller:
/// - The host calls `pc_aot_init` with a `pc_math_t` table (for example
///   `pc_ir::math::MATH`) before any entry; `pc_math` is NULL until then.
/// - Build with `-ffp-contract=off` under gcc (it ignores the pragma that the file carries
///   for clang and MSVC), or the compiler may fuse multiplies and adds and change bits.
///
/// Before its last function the file exports `pc_aot_shape(k)`, which returns the state,
/// parameter and aux counts for `k` 0, 1 and 2, and `pc_aot_digest(k)`, which returns the
/// four big-endian words of the SHA-256 of the text before it (so the counts are part of the
/// digest). It ends with `PC_EXPORT unsigned long long pc_aot_tag(void)`, which returns the
/// hash of the text before it (see [`emit_c_tagged`]).
///
/// A leaf index outside the array lengths of its entry, and a table node whose table is
/// missing or malformed, give a NaN constant, as `pc_ir::eval::eval` does. Table data is
/// written as bit patterns, so every value (NaN payloads, -0.0, infinities) is exact.
pub fn emit_c(ir: &IrModel, entries: &[(String, &Entry)]) -> Result<String, CNameError> {
    emit_c_tagged(ir, entries).map(|e| e.text)
}

/// The C text of a model and its load tag.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmittedC {
    /// The whole file, ending in the `pc_aot_tag` function.
    pub text: String,
    /// What `pc_aot_tag` returns: the FNV-1a 64 hash of every byte of `text` before that
    /// function. A host that loads a built library compares it with the library's value to
    /// see that the library came from this text.
    pub tag: u64,
    /// The SHA-256 of every byte of `text` before the `pc_aot_digest` function. The library
    /// returns it as four big-endian 64-bit words from `pc_aot_digest(0..4)`. Unlike the tag,
    /// there is no practical way to make it equal for two texts that differ, so a host
    /// compares it to know that the library was built from this text and not from one with
    /// the same tag.
    pub digest: [u8; 32],
}

/// FNV-1a, 64 bit. It tags the library, so it must not change between releases. It is not
/// collision resistant, so the emitted C file is named and cached by its SHA-256 instead.
pub fn fnv1a64(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| {
        (h ^ u64::from(b)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

/// [`emit_c`] with the tag that the file's `pc_aot_tag` returns. The text is the same.
pub fn emit_c_tagged(ir: &IrModel, entries: &[(String, &Entry)]) -> Result<EmittedC, CNameError> {
    let mut idents: Vec<(&str, String)> = Vec::with_capacity(entries.len());
    for (name, _) in entries {
        let ident = c_ident(name);
        if reserved(&ident) {
            return Err(CNameError::Reserved {
                name: name.clone(),
                ident,
            });
        }
        if let Some((first, _)) = idents.iter().find(|(_, id)| *id == ident) {
            return Err(CNameError::Duplicate {
                first: first.to_string(),
                second: name.clone(),
                ident,
            });
        }
        idents.push((name, ident));
    }

    let dag = &ir.dag;
    if let Some((name, _)) = entries
        .iter()
        .find(|(_, e)| e.outputs.iter().any(|&o| dag.has_call(o)))
    {
        return Err(CNameError::Recursive { name: name.clone() });
    }
    let (n, n_p) = (ir.n(), ir.n_p());
    let lives: Vec<Vec<u64>> = entries
        .iter()
        .map(|(_, e)| {
            let (store, _) = stored_outputs(dag, &e.outputs);
            let kept: Vec<NodeId> = e
                .outputs
                .iter()
                .zip(&store)
                .filter_map(|(&o, &s)| s.then_some(o))
                .collect();
            live_set(dag, &kept)
        })
        .collect();
    let usable = |t: u32| dag.tables.get(t as usize).is_some_and(|d| table_ok(d));
    // Tables that some emitted node reads.
    let mut used = vec![false; dag.tables.len()];
    for live in &lives {
        for_each_live(live, |i| {
            if let Op::Table(t, _) | Op::TableSlope(t, _) = *dag.op(NodeId(i as u32))
                && usable(t)
                && let Some(u) = used.get_mut(t as usize)
            {
                *u = true;
            }
        });
    }

    // The two fields at the end of `pc_math_t` are written only for a model that calls them, so
    // the text of every other model stays what it was. Such a file reads the start of the
    // host's table, which has them all.
    let modified_bessel = (0..dag.len()).any(|i| {
        matches!(
            *dag.op(NodeId(i as u32)),
            Op::Call2(Fn2::BesselI | Fn2::BesselIs, ..)
        )
    });
    let fields = FIELDS.len() - if modified_bessel { 0 } else { 2 };

    const MAX_C_BYTES: usize = 16 << 20;
    let mut s = String::from(PRELUDE);
    s.push_str("typedef struct pc_math_t {\n");
    for (name, args) in FIELDS.iter().take(fields) {
        let _ = writeln!(s, "    double (*{name})({args});");
    }
    s.push_str("} pc_math_t;\n\nPC_UNUSED static const pc_math_t *pc_math;\n\n");
    // Each library has its own pc_math. The guard keeps a second init with the same table
    // from writing while another thread runs an entry.
    s.push_str(
        "PC_EXPORT void pc_aot_init(const pc_math_t *m) {\n    if (pc_math != m) pc_math = m;\n}\n\n",
    );

    for (id, data) in dag.tables.iter().enumerate() {
        if !used.get(id).copied().unwrap_or(false) {
            continue;
        }
        if data.len().saturating_mul(24) > MAX_C_BYTES.saturating_sub(s.len()) {
            return Err(CNameError::TooLarge);
        }
        let words: Vec<String> = data
            .iter()
            .map(|x| format!("0x{:016x}ULL", x.to_bits()))
            .collect();
        let _ = writeln!(
            s,
            "static const union {{ uint64_t u[{len}]; double d[{len}]; }} pc_table_{id} = {{{{\n    {}\n}}}};\n",
            words.join(", "),
            len = data.len()
        );
    }

    for (((_, e), live), (_, name)) in entries.iter().zip(&lives).zip(&idents) {
        let is_dir = matches!(e.kind, EntryKind::Dir(_));
        let v_len = match &e.kind {
            EntryKind::Dir(slots) => slots.iter().map(|sl| sl.len(n, n_p)).sum(),
            _ => 0,
        };
        let lens = Lens {
            x: n,
            p: n_p + 1,
            v: v_len,
        };
        let _ = write!(
            s,
            "PC_EXPORT void {name}(const double *x, const double *p, "
        );
        if is_dir {
            s.push_str("const double *v, ");
        }
        s.push_str("double *out) {\n    (void)x;\n    (void)p;\n");
        if is_dir {
            s.push_str("    (void)v;\n");
        }
        s.push_str("    (void)out;\n");
        for_each_live(live, |i| {
            if s.len() <= MAX_C_BYTES {
                node(&mut s, dag, NodeId(i as u32), &lens, &usable);
            }
        });
        // A derivative entry stores `out + 0.0`, so a zero derivative is +0, as in the JIT and
        // `pc_ir::eval::eval_entry`. The build flags keep signed zeros (no fast math).
        let plus_zero = if e.kind.is_derivative() { " + 0.0" } else { "" };
        let (store, clear) = stored_outputs(dag, &e.outputs);
        if clear {
            let _ = writeln!(
                s,
                "    for (int i = 0; i < {}; i++) out[i] = 0.0;",
                e.outputs.len()
            );
        }
        for (k, o) in e.outputs.iter().enumerate() {
            if !store[k] {
                continue;
            }
            if s.len() > MAX_C_BYTES {
                return Err(CNameError::TooLarge);
            }
            if (o.0 as usize) < dag.len() {
                let _ = writeln!(s, "    out[{k}] = {}{plus_zero};", var(*o));
            } else {
                let _ = writeln!(s, "    out[{k}] = {};", nan_const());
            }
        }
        s.push_str("}\n\n");
    }
    // The sizes are in the text that the digest covers, so a library built for other sizes
    // cannot return this digest.
    let n_aux = ir.aux.len();
    let _ = write!(
        s,
        "PC_EXPORT unsigned long long pc_aot_shape(int k) {{\n    return k == 0 ? {n}ULL : k == 1 ? {n_p}ULL : k == 2 ? {n_aux}ULL : 0ULL;\n}}\n\n"
    );
    let digest = sha256::sha256(s.as_bytes());
    s.push_str("PC_EXPORT unsigned long long pc_aot_digest(int k) {\n    return ");
    for (k, word) in digest.as_chunks::<8>().0.iter().enumerate() {
        let _ = write!(s, "k == {k} ? 0x{:016x}ULL : ", u64::from_be_bytes(*word));
    }
    s.push_str("0ULL;\n}\n\n");
    let tag = fnv1a64(s.as_bytes());
    let _ = write!(
        s,
        "PC_EXPORT unsigned long long pc_aot_tag(void) {{\n    return 0x{tag:016x}ULL;\n}}\n"
    );
    if s.len() > MAX_C_BYTES {
        return Err(CNameError::TooLarge);
    }
    Ok(EmittedC {
        text: s,
        tag,
        digest,
    })
}
