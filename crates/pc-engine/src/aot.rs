//! Evaluating model entries with a compiled AOT C library.
//!
//! The library comes from `pc_codegen::emit_c`: it exports `pc_aot_init`, `pc_aot_shape`,
//! `pc_aot_digest`, `pc_aot_tag` and one function per entry, named by [`entry_symbol`]. [`AotEval`] opens it, hands it the `pc-ir` math
//! table so that it calls the same functions as the JIT, and keeps it loaded for as long
//! as the evaluator lives.

use crate::error::EngineError;
use crate::model::{ModelEval, check_cols, check_finite, copy_cols, lengths};
use libloading::Library;
use pc_ir::math::{MATH, MathTable};
use pc_ir::{EntryKind, IrModel, Slot};
use std::collections::HashMap;
use std::path::Path;
use std::sync::Arc;

type PlainFn = unsafe extern "C" fn(*const f64, *const f64, *mut f64);
type DirFn = unsafe extern "C" fn(*const f64, *const f64, *const f64, *mut f64);

/// An entry function taken from the library.
#[derive(Clone, Copy)]
enum RawFn {
    Plain(PlainFn),
    Dir(DirFn),
}

/// What the system loader said. `libloading` keeps it as the source of its error, and the
/// error itself only names the call that failed.
fn why(e: &libloading::Error) -> String {
    std::error::Error::source(e).map_or_else(|| e.to_string(), ToString::to_string)
}

/// The symbol that the library exports for `kind`: `f`, `aux`, `jac_u`, `jac_p`, and `d_`
/// followed by one letter per slot (`u`, `p`, `f` for `Full`) for a directional entry,
/// for example `d_uu` or `d_fp`. The caller of `emit_c` names the entries with this.
pub fn entry_symbol(kind: &EntryKind) -> String {
    match kind {
        EntryKind::F => "f".to_string(),
        EntryKind::Aux => "aux".to_string(),
        EntryKind::JacU => "jac_u".to_string(),
        EntryKind::JacP => "jac_p".to_string(),
        EntryKind::Dir(slots) => {
            let mut s = String::from("d_");
            for slot in slots {
                s.push(match slot {
                    Slot::U => 'u',
                    Slot::P => 'p',
                    Slot::Full => 'f',
                });
            }
            s
        }
    }
}

/// The entries the engine asks for: the plain ones, `Dir` of orders 1 to 5 with `U`
/// slots (normal forms), the two mixed ones that the Hopf and branch-point systems use,
/// `Dir([Full])`, which the k-th iterate of a map asks for when it applies the chain rule
/// to a mixed entry, and `F_up` for the LPC, PD and NS systems of cycles. A library that
/// holds all of them serves every problem type of an ODE or a map. Delay models have no
/// AOT route.
pub fn engine_kinds() -> Vec<EntryKind> {
    let mut kinds = vec![
        EntryKind::F,
        EntryKind::Aux,
        EntryKind::JacU,
        EntryKind::JacP,
    ];
    for k in 1..=5 {
        kinds.push(EntryKind::Dir(vec![Slot::U; k]));
    }
    kinds.push(EntryKind::Dir(vec![Slot::Full]));
    kinds.push(EntryKind::Dir(vec![Slot::U, Slot::Full]));
    kinds.push(EntryKind::Dir(vec![Slot::Full, Slot::Full]));
    kinds.push(EntryKind::Dir(vec![Slot::U, Slot::P]));
    kinds
}

/// `bytes` as lower-case hex.
fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write as _;
    bytes.iter().fold(String::new(), |mut s, b| {
        let _ = write!(s, "{b:02x}");
        s
    })
}

/// An AOT library wrapped as a [`ModelEval`].
pub struct AotEval {
    n: usize,
    n_p: usize,
    n_aux: usize,
    fns: HashMap<EntryKind, RawFn>,
    /// The lowered model the library was emitted from, for `jumps`; `None` when the caller
    /// opened the library by itself.
    pub(crate) ir: Option<Arc<IrModel>>,
    /// Declared last so that it drops last; every `RawFn` points into this library.
    lib: Library,
}

impl AotEval {
    /// Opens `path`, checks it against the model, calls `pc_aot_init` with the math table
    /// and resolves the entries that the model sizes call for: `f`, `jac_u`, `aux` when
    /// `n_aux > 0` and `jac_p` when `n_p > 0`. Directional entries are resolved on first
    /// use. The checks run in this order, all before `pc_aot_init` and before any entry:
    /// `pc_aot_tag` against `tag`, `pc_aot_shape` against `n`, `n_p` and `n_aux`, and
    /// `pc_aot_digest` against `digest`. A library that cannot be opened, lacks one of those
    /// three symbols, returns another value from one of them, or lacks `pc_aot_init` or a
    /// required entry, is `EngineError::Model`.
    ///
    /// `tag` and `digest` are `pc_codegen::EmittedC::tag` and `digest` of the text the
    /// library was built from. The tag finds a stale, misplaced or wrong-path library. It
    /// is FNV-1a 64, so two texts can share it. The sizes and the SHA-256 digest keep a
    /// library of one model from serving another, so the buffers that the entries write
    /// are never sized for other counts than the library was built for. None of these
    /// checks is a defence against a hostile library file, since the loader has already run
    /// the file's initializers.
    pub fn open(
        path: &Path,
        n: usize,
        n_p: usize,
        n_aux: usize,
        tag: u64,
        digest: &[u8; 32],
    ) -> Result<AotEval, EngineError> {
        let bad =
            |what: String| EngineError::Model(format!("AOT library {}: {what}", path.display()));
        // SAFETY: loading runs the initializers of the file. The file is a library that
        // PhaseCont's C emitter wrote and the host compiled; its initializers are empty.
        let lib =
            unsafe { Library::new(path) }.map_err(|e| bad(format!("cannot open: {}", why(&e))))?;
        // SAFETY: `pc_aot_tag` is emitted as `unsigned long long pc_aot_tag(void)`, which
        // has the layout of `extern "C" fn() -> u64` on every supported target.
        let found = unsafe {
            let f: libloading::Symbol<unsafe extern "C" fn() -> u64> =
                lib.get(b"pc_aot_tag\0").map_err(|e| {
                    bad(format!(
                        "no pc_aot_tag, so it was not built from this model's C text: {}",
                        why(&e)
                    ))
                })?;
            f()
        };
        if found != tag {
            return Err(bad(format!(
                "pc_aot_tag is {found:#018x}, expected {tag:#018x}; the library was built from other C text"
            )));
        }
        // SAFETY: `pc_aot_shape` and `pc_aot_digest` are emitted as `unsigned long long
        // f(int k)`, which has the layout of `extern "C" fn(i32) -> u64` on every supported
        // target, and they read nothing but `k`.
        let (shape, words) = unsafe {
            let shape: libloading::Symbol<unsafe extern "C" fn(i32) -> u64> =
                lib.get(b"pc_aot_shape\0").map_err(|e| {
                    bad(format!(
                        "no pc_aot_shape, so its sizes are unknown and it was not built from this model's C text: {}",
                        why(&e)
                    ))
                })?;
            let words: libloading::Symbol<unsafe extern "C" fn(i32) -> u64> =
                lib.get(b"pc_aot_digest\0").map_err(|e| {
                    bad(format!(
                        "no pc_aot_digest, so it was not built from this model's C text: {}",
                        why(&e)
                    ))
                })?;
            (*shape, *words)
        };
        // SAFETY: both functions are total over `i32` and have no side effects.
        let sizes = [0, 1, 2].map(|k| unsafe { shape(k) });
        // `usize` to `u64` does not narrow on any supported target.
        let want = [n as u64, n_p as u64, n_aux as u64];
        if sizes != want {
            return Err(bad(format!(
                "pc_aot_shape is (n, n_p, n_aux) = ({}, {}, {}), expected ({n}, {n_p}, {n_aux}); the library was built for another model",
                sizes[0], sizes[1], sizes[2]
            )));
        }
        let mut got = [0u8; 32];
        for (k, bytes) in got.as_chunks_mut::<8>().0.iter_mut().enumerate() {
            // SAFETY: as above; `k` is 0 to 3.
            *bytes = unsafe { words(k as i32) }.to_be_bytes();
        }
        if got != *digest {
            return Err(bad(format!(
                "pc_aot_digest is {}, expected {}; the library was built from other C text",
                hex(&got),
                hex(digest)
            )));
        }
        // SAFETY: `pc_aot_init` is emitted as `void pc_aot_init(const pc_math_t *)`, and
        // `pc_math_t` has the field order of the `#[repr(C)]` `MathTable`.
        unsafe {
            let init: libloading::Symbol<unsafe extern "C" fn(*const MathTable)> = lib
                .get(b"pc_aot_init\0")
                .map_err(|e| bad(format!("no pc_aot_init: {}", why(&e))))?;
            // `MATH` is a static, so the pointer the library keeps stays valid.
            init(&MATH);
        }
        let mut ev = AotEval {
            ir: None,
            n,
            n_p,
            n_aux,
            fns: HashMap::new(),
            lib,
        };
        let mut need = vec![EntryKind::F, EntryKind::JacU];
        if n_aux > 0 {
            need.push(EntryKind::Aux);
        }
        if n_p > 0 {
            need.push(EntryKind::JacP);
        }
        for kind in need {
            ev.resolve(&kind)?;
        }
        Ok(ev)
    }

    /// Looks up the symbol for `kind` and stores it.
    fn resolve(&mut self, kind: &EntryKind) -> Result<RawFn, EngineError> {
        if let Some(f) = self.fns.get(kind) {
            return Ok(*f);
        }
        let name = entry_symbol(kind);
        let missing = |e: libloading::Error| {
            EngineError::Model(format!(
                "AOT library has no entry {name} for {kind:?}: {}",
                why(&e)
            ))
        };
        let sym = format!("{name}\0");
        let f = if matches!(kind, EntryKind::Dir(_)) {
            // SAFETY: `emit_c` gives a `Dir` entry the signature (x, p, v, out), and the
            // pointer is used only while `self.lib` is alive (it is dropped last).
            let s: libloading::Symbol<DirFn> =
                unsafe { self.lib.get(sym.as_bytes()) }.map_err(missing)?;
            RawFn::Dir(*s)
        } else {
            // SAFETY: `emit_c` gives the other entries the signature (x, p, out); same
            // lifetime argument as above.
            let s: libloading::Symbol<PlainFn> =
                unsafe { self.lib.get(sym.as_bytes()) }.map_err(missing)?;
            RawFn::Plain(*s)
        };
        self.fns.insert(kind.clone(), f);
        Ok(f)
    }

    /// Runs one entry after checking every length, and returns whatever it computed,
    /// NaN and infinity included. [`ModelEval::eval`] adds the finite check.
    pub fn call(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let (out_len, v_len) = lengths(kind, self.n, self.n_p, self.n_aux);
        for (name, got, want) in [
            ("x", x.len(), self.n),
            ("p", p.len(), self.n_p + 1),
            ("v", v.len(), v_len),
            ("out", out.len(), out_len),
        ] {
            if got != want {
                return Err(EngineError::Model(format!(
                    "bad length: {name} has {got} values, expected {want}"
                )));
            }
        }
        // An empty entry (no aux, no parameters) may be missing from the library.
        if out_len == 0 {
            return Ok(());
        }
        let f = self.resolve(kind)?;
        // SAFETY: the lengths above equal the entry contract, so the C function reads at
        // most `n`, `n_p + 1` and `v_len` values and writes `out_len` values. The library
        // is loaded for as long as `self`.
        unsafe {
            match f {
                RawFn::Plain(f) => f(x.as_ptr(), p.as_ptr(), out.as_mut_ptr()),
                RawFn::Dir(f) => f(x.as_ptr(), p.as_ptr(), v.as_ptr(), out.as_mut_ptr()),
            }
        }
        Ok(())
    }
}

impl ModelEval for AotEval {
    fn n(&self) -> usize {
        self.n
    }

    fn jumps(&self, free: &[usize]) -> u8 {
        self.ir
            .as_ref()
            .map_or(0, |ir| crate::jumps::scan(ir, free))
    }

    fn kinks(&self, free: &[usize]) -> bool {
        self.ir
            .as_ref()
            .is_some_and(|ir| crate::jumps::kinks(ir, free))
    }

    fn n_p(&self) -> usize {
        self.n_p
    }

    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        self.call(kind, x, p, v, out)?;
        check_finite(kind, out)
    }

    /// The C entry writes the whole `JacP`, so no work is saved here; the columns of `cols`
    /// are copied out of it and only they are checked for a non-finite value, as for the JIT
    /// and the interpreter. (A model that calls a recursive function has no AOT library.)
    fn eval_jac_p_cols(
        &mut self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        scratch: &mut Vec<f64>,
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let (n, n_p) = (self.n, self.n_p);
        check_cols(n, n_p, cols, out)?;
        if cols.is_empty() {
            return Ok(());
        }
        scratch.resize(n * n_p, 0.0);
        self.call(&EntryKind::JacP, x, p, &[], scratch)?;
        copy_cols(n, cols, scratch, out);
        check_finite(&EntryKind::JacP, out)
    }
}
