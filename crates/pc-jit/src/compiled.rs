//! Lazy compilation of model entries, cached per model.

use crate::lower::{MAX_LOWERED, lowers_past};
use crate::module::{MAX_FRAME, clear_call_error, take_call_error};
use crate::{Dims, DirFn, JitEntries, JitError, PlainFn, compile_with_calls};
use pc_ir::dag::Dag;
use pc_ir::eval::try_eval_entry;
use pc_ir::{Entry, EntryKind, IrModel};
use std::collections::HashMap;
use std::marker::PhantomData;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

/// A compiled entry point. The pointer is valid only while the [`CompiledModel`] that
/// returned it is alive.
#[derive(Clone, Copy)]
pub enum EntryFn {
    Plain(PlainFn),
    Dir(DirFn),
}

impl EntryFn {
    fn addr(&self) -> usize {
        match self {
            EntryFn::Plain(f) => *f as usize,
            EntryFn::Dir(f) => *f as usize,
        }
    }
}

impl std::fmt::Debug for EntryFn {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EntryFn::Plain(_) => write!(f, "Plain({:#x})", self.addr()),
            EntryFn::Dir(_) => write!(f, "Dir({:#x})", self.addr()),
        }
    }
}

impl PartialEq for EntryFn {
    fn eq(&self, other: &Self) -> bool {
        std::mem::discriminant(self) == std::mem::discriminant(other) && self.addr() == other.addr()
    }
}

/// The most entries that one [`EntryCache`] keeps. A model has four plain kinds and the
/// directional kinds of the normal forms, which are few; the bound keeps the code and the call
/// snapshots of a model that asks for many different directions from piling up.
pub const MAX_CACHED: usize = 16;

/// One compiled entry with the code that it runs, kept alive by the value.
pub(crate) struct Shared {
    /// Dropping this frees the code pages and the table copies. It is never read through a
    /// shared reference: everything that a caller needs is copied out below.
    _code: JitEntries,
    hit: Hit,
    /// The stack frame of the entry, in bytes (see [`JitEntries::frame`]).
    frame: u32,
}

// SAFETY: a `Shared` is a `JitEntries` that nothing reads through a reference, plus plain
// data, so what the auto traits cannot see is whether the `JitEntries` may move to another
// thread and whether the code it holds may run on several threads at once.
//
// Send: the module is a `JITModule`, which cranelift-jit 0.137 builds from `Send` parts (its
// memory provider and symbol lookups are bound by `Send`, and the one raw pointer type
// inside is wrapped for `Send` by the crate). `free_memory` unmaps anonymous pages, which any
// thread may do. The fields that stop the auto trait are raw addresses of code and tables
// that the value itself owns, so they stay valid wherever the value goes. The images of the
// call helper are `Arc`s of a DAG that is never written.
//
// Sync: no `&JitEntries` is ever formed from a `&Shared`, so the `RefCell` inside the module
// is never touched from two threads. The code that the pointer in `hit` names reads its
// inputs, the model's table copies and the call images, all read only after the compile, and
// it writes only the output array of its caller and its own stack frame. The helper that it
// calls for recursive functions keeps its error and its buffers in thread locals, so a call
// on one thread cannot show an error to a call on another.
unsafe impl Send for Shared {}
unsafe impl Sync for Shared {}

/// What an [`EntryCache`] slot holds: an entry of a kind, or the entry of `JacP` that holds
/// only a set of parameter columns, in the order requested.
#[derive(Clone, PartialEq, Eq, Hash)]
enum Key {
    Kind(EntryKind),
    JacPCols(Vec<usize>),
}

/// Compiled entries of one lowered model, kept for every [`CompiledModel`] built from it, so
/// that a second run of the same model finds the code of the first and skips Cranelift.
///
/// An entry is published after its compile succeeded and never changes. A compile that fails
/// leaves nothing here. Each kind is compiled once: the compile runs under the lock, and a
/// thread that wants the same kind waits for it. A model drops its share of the code with
/// itself, and the code is freed when the last model and the cache have dropped theirs, so a
/// run that is still going when its model handle is freed keeps its code.
///
/// Every model of one cache must have been lowered from the same IR, since the entries are
/// found by kind alone.
#[derive(Default)]
pub struct EntryCache {
    slots: Mutex<HashMap<Key, Arc<Shared>>>,
    compiles: AtomicUsize,
}

impl EntryCache {
    pub fn new() -> EntryCache {
        EntryCache::default()
    }

    /// The number of compiles that this cache has run and that succeeded, entries that did
    /// not fit under [`MAX_CACHED`] included.
    pub fn compiles(&self) -> usize {
        self.compiles.load(Ordering::Relaxed)
    }

    /// The number of entries kept.
    pub fn len(&self) -> usize {
        self.lock().len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    fn lock(&self) -> MutexGuard<'_, HashMap<Key, Arc<Shared>>> {
        // An entry goes in only after its compile returned, so a thread that panicked inside
        // the lock left the map as it was.
        self.slots.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// The entry of `kind`: the kept one, or the result of `compile`, kept when there is room.
    fn get_or_compile(
        &self,
        key: Key,
        compile: impl FnOnce() -> Result<Shared, JitError>,
    ) -> Result<Arc<Shared>, JitError> {
        let mut slots = self.lock();
        if let Some(s) = slots.get(&key) {
            return Ok(Arc::clone(s));
        }
        let s = Arc::new(compile()?);
        self.compiles.fetch_add(1, Ordering::Relaxed);
        if slots.len() < MAX_CACHED {
            slots.insert(key, Arc::clone(&s));
        }
        Ok(s)
    }
}

impl std::fmt::Debug for EntryCache {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("EntryCache")
            .field("entries", &self.len())
            .field("compiles", &self.compiles())
            .finish()
    }
}

/// A model with its entries compiled on first use. Each kind gets its own
/// [`JitEntries`]; dropping the model frees all of them, except the ones that an
/// [`EntryCache`] still holds or another model of the cache still runs.
pub struct CompiledModel {
    pub(crate) ir: IrModel,
    pub(crate) sets: Vec<Arc<Shared>>,
    cache: Option<Arc<EntryCache>>,
    /// The function, the output length and whether the code calls recursive functions, of F,
    /// Aux, JacU and JacP, by [`plain_slot`]. A model evaluates these in its inner loops, so
    /// they are found by index.
    plain: [Option<Hit>; 4],
    /// The same for each directional kind, in the order of their first use. A model asks for a
    /// few of them, so a search by equality costs less than hashing the slots of a kind.
    dirs: Vec<(EntryKind, Hit)>,
    /// The column-set entries of `JacP` by the requested columns. `None` marks a set whose code
    /// calls recursive functions, which reads the whole entry as before.
    jac_p_cols: Vec<(Vec<usize>, Option<Hit>)>,
    /// The entries whose code would be too large ([`lowers_past`]): they are evaluated on the
    /// DAG.
    walked: HashMap<EntryKind, Entry>,
    /// Keeps the model on the thread that built it, as when it alone owned its code.
    _local: PhantomData<*const ()>,
}

/// A compiled entry: its function, its output length and whether its code calls the helper
/// of recursive functions, which can leave an error for [`CompiledModel::call`] to read.
type Hit = (EntryFn, usize, bool);

/// Index of a plain kind in `CompiledModel::plain`, `None` for a directional kind.
fn plain_slot(kind: &EntryKind) -> Option<usize> {
    match kind {
        EntryKind::F => Some(0),
        EntryKind::Aux => Some(1),
        EntryKind::JacU => Some(2),
        EntryKind::JacP => Some(3),
        EntryKind::Dir(_) => None,
    }
}

/// Compiles the entry `e` of `kind` into a value that owns its code.
fn compile_entry(kind: &EntryKind, e: &Entry, dag: &Dag, dims: Dims) -> Result<Shared, JitError> {
    let set = compile_with_calls(&[(kind.clone(), e)], dag, dims)?;
    let f = match kind {
        EntryKind::Dir(_) => set.dir(kind).map(EntryFn::Dir),
        _ => set.plain(kind).map(EntryFn::Plain),
    };
    let Some(f) = f else {
        return Err(JitError::Cranelift("compiled entry missing".into()));
    };
    let hit = (f, e.outputs.len(), set.has_calls());
    let frame = set.frame();
    Ok(Shared {
        _code: set,
        hit,
        frame,
    })
}

impl CompiledModel {
    pub fn new(ir: IrModel) -> CompiledModel {
        CompiledModel {
            ir,
            sets: Vec::new(),
            cache: None,
            plain: [None; 4],
            dirs: Vec::new(),
            jac_p_cols: Vec::new(),
            walked: HashMap::new(),
            _local: PhantomData,
        }
    }

    /// Like [`CompiledModel::new`], with the entries shared through `cache`: an entry that
    /// the cache holds is not compiled again, and one that this model compiles goes into the
    /// cache for the next model. The model still builds each entry's expression on its own
    /// copy of the IR in the order of its requests, so a request fails or succeeds as it does
    /// without a cache. `ir` must be the IR that every other model of `cache` was built from.
    pub fn with_cache(ir: IrModel, cache: Arc<EntryCache>) -> CompiledModel {
        CompiledModel {
            cache: Some(cache),
            ..CompiledModel::new(ir)
        }
    }

    pub fn ir(&self) -> &IrModel {
        &self.ir
    }

    /// Compiles `kind` on the first request and returns the cached function afterwards.
    ///
    /// The returned [`EntryFn`] carries no lifetime: it is valid only while this
    /// `CompiledModel` is alive, and calling it afterwards is undefined behavior. A
    /// failed request leaves the cache as it was.
    ///
    /// An entry of a model that calls recursive functions reports a failed call (the cap on
    /// active calls, say) only through [`CompiledModel::call`], which reads the error after the
    /// entry returns. A caller that runs the raw function must not use its output of such a
    /// model, so use `call` for it.
    pub fn entry(&mut self, kind: &EntryKind) -> Result<EntryFn, JitError> {
        match self.entry_with_len(kind)? {
            Some((f, _, _)) => Ok(f),
            None => Err(JitError::Cranelift(
                "the code of this entry is too large to compile; only call evaluates it".into(),
            )),
        }
    }

    /// The compiled entry of `kind`, or `None` for one that is evaluated on the DAG.
    fn entry_with_len(&mut self, kind: &EntryKind) -> Result<Option<Hit>, JitError> {
        let slot = plain_slot(kind);
        let cached = match slot {
            Some(i) => self.plain[i],
            None => self
                .dirs
                .iter()
                .find(|(k, _)| k == kind)
                .map(|&(_, hit)| hit),
        };
        if cached.is_some() || (!self.walked.is_empty() && self.walked.contains_key(kind)) {
            return Ok(cached);
        }
        let e = self.ir.entry(kind).map_err(JitError::Ir)?;
        if lowers_past(&self.ir.dag, &e.outputs, MAX_LOWERED) {
            self.walked.insert(kind.clone(), e);
            return Ok(None);
        }
        let dims = Dims {
            n: self.ir.n(),
            n_p: self.ir.n_p(),
        };
        let shared = match self.cache.as_ref().map(Arc::clone) {
            None => Arc::new(compile_entry(kind, &e, &self.ir.dag, dims)?),
            Some(cache) => cache.get_or_compile(Key::Kind(kind.clone()), || {
                compile_entry(kind, &e, &self.ir.dag, dims)
            })?,
        };
        // A compile on this thread leaves its frame in the mark; so does a hit, as if this
        // thread had compiled the entry.
        MAX_FRAME.with(|m| m.set(m.get().max(shared.frame)));
        let hit = shared.hit;
        self.sets.push(shared);
        match slot {
            Some(i) => self.plain[i] = Some(hit),
            None => {
                self.dirs.push((kind.clone(), hit));
            }
        }
        Ok(Some(hit))
    }

    /// Runs one entry after checking every length. `p` has n_p + 1 values (time last);
    /// `v` is empty for plain kinds and has the packed slot length for `Dir`.
    pub fn call(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), JitError> {
        let (n, n_p) = (self.ir.n(), self.ir.n_p());
        let hit = self.entry_with_len(kind)?;
        let v_len = match kind {
            EntryKind::Dir(slots) => slots.iter().map(|s| s.len(n, n_p)).sum(),
            _ => 0,
        };
        let Some((f, out_len, calls)) = hit else {
            return self.call_walked(kind, v_len, x, p, v, out);
        };
        check_lengths(n, n_p, v_len, out_len, x, p, v, out)?;
        // SAFETY: `f` came from a JitEntries in `self.sets`, which lives as long as
        // `self`, and the lengths were checked above.
        unsafe { invoke(f, calls, x, p, v, out) }
    }

    /// [`CompiledModel::call`] for an entry that is evaluated on the DAG. It is kept out of
    /// `call`, which models run in their inner loops.
    #[cold]
    #[inline(never)]
    fn call_walked(
        &self,
        kind: &EntryKind,
        v_len: usize,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), JitError> {
        let e = &self.walked[kind];
        check_lengths(
            self.ir.n(),
            self.ir.n_p(),
            v_len,
            e.outputs.len(),
            x,
            p,
            v,
            out,
        )?;
        try_eval_entry(&self.ir.dag, e, x, p, v, out)
            .map(drop)
            .map_err(JitError::Eval)
    }

    /// The columns `cols` of `JacP` into `out` (n values each, in the order of `cols`),
    /// compiling one entry that holds only those columns. A set whose code calls recursive
    /// functions evaluates the whole entry into `scratch` instead, so that its errors and
    /// frame are those of [`CompiledModel::call`].
    pub fn call_jac_p_cols(
        &mut self,
        cols: &[usize],
        x: &[f64],
        p: &[f64],
        scratch: &mut Vec<f64>,
        out: &mut [f64],
    ) -> Result<(), JitError> {
        let (n, n_p) = (self.ir.n(), self.ir.n_p());
        if let Some(c) = cols.iter().find(|&&c| c >= n_p) {
            return Err(JitError::BadLength(format!(
                "column {c} is out of range for {n_p} parameters"
            )));
        }
        if out.len() != n * cols.len() {
            return Err(JitError::BadLength(format!(
                "out has {} values, expected {}",
                out.len(),
                n * cols.len()
            )));
        }
        if cols.is_empty() {
            return Ok(());
        }
        let hit = match self.jac_p_cols.iter().find(|(c, _)| c == cols) {
            Some((_, h)) => *h,
            None => self.compile_jac_p_cols(cols)?,
        };
        match hit {
            Some((f, out_len, calls)) => {
                check_lengths(n, n_p, 0, out_len, x, p, &[], out)?;
                // SAFETY: as in `call`, with the code in `self.sets`.
                unsafe { invoke(f, calls, x, p, &[], out) }
            }
            None => {
                scratch.resize(n * n_p, 0.0);
                self.call(&EntryKind::JacP, x, p, &[], scratch)?;
                for (k, &c) in cols.iter().enumerate() {
                    out[k * n..(k + 1) * n].copy_from_slice(&scratch[c * n..(c + 1) * n]);
                }
                Ok(())
            }
        }
    }

    fn compile_jac_p_cols(&mut self, cols: &[usize]) -> Result<Option<Hit>, JitError> {
        // The whole entry is built first, as a request for it would, so that the DAG and its
        // limits are those of a run that asks for `JacP`.
        let e = self.ir.entry(&EntryKind::JacP).map_err(JitError::Ir)?;
        let n = self.ir.n();
        let dims = Dims {
            n,
            n_p: self.ir.n_p(),
        };
        let sub = Entry {
            kind: EntryKind::JacP,
            outputs: cols
                .iter()
                .flat_map(|&c| e.outputs[c * n..(c + 1) * n].iter().copied())
                .collect(),
        };
        if lowers_past(&self.ir.dag, &sub.outputs, MAX_LOWERED) {
            self.jac_p_cols.push((cols.to_vec(), None));
            return Ok(None);
        }
        let shared = match self.cache.as_ref().map(Arc::clone) {
            None => Arc::new(compile_entry(&EntryKind::JacP, &sub, &self.ir.dag, dims)?),
            Some(cache) => cache.get_or_compile(Key::JacPCols(cols.to_vec()), || {
                compile_entry(&EntryKind::JacP, &sub, &self.ir.dag, dims)
            })?,
        };
        let hit = (!shared.hit.2).then_some(shared.hit);
        if hit.is_some() {
            MAX_FRAME.with(|m| m.set(m.get().max(shared.frame)));
            self.sets.push(shared);
        }
        self.jac_p_cols.push((cols.to_vec(), hit));
        Ok(hit)
    }
}

/// Checks the lengths of the arguments of an entry.
#[allow(clippy::too_many_arguments)]
fn check_lengths(
    n: usize,
    n_p: usize,
    v_len: usize,
    out_len: usize,
    x: &[f64],
    p: &[f64],
    v: &[f64],
    out: &[f64],
) -> Result<(), JitError> {
    for (name, got, want) in [
        ("x", x.len(), n),
        ("p", p.len(), n_p + 1),
        ("v", v.len(), v_len),
        ("out", out.len(), out_len),
    ] {
        if got != want {
            return Err(JitError::BadLength(format!(
                "{name} has {got} values, expected {want}"
            )));
        }
    }
    Ok(())
}

/// Runs the compiled function `f` and reads the error that the recursive-call helper left.
///
/// # Safety
/// `f` must be live and the lengths must have passed [`check_lengths`] for its entry.
unsafe fn invoke(
    f: EntryFn,
    calls: bool,
    x: &[f64],
    p: &[f64],
    v: &[f64],
    out: &mut [f64],
) -> Result<(), JitError> {
    if calls {
        clear_call_error();
    }
    // SAFETY: the caller gives live code and checked lengths, and `out` is a unique borrow,
    // so it cannot alias x, p or v.
    unsafe {
        match f {
            EntryFn::Plain(f) => f(x.as_ptr(), p.as_ptr(), out.as_mut_ptr()),
            EntryFn::Dir(f) => f(x.as_ptr(), p.as_ptr(), v.as_ptr(), out.as_mut_ptr()),
        }
    }
    // The helper cannot return an error through the entry, so it left it for here.
    match calls.then(take_call_error).flatten() {
        Some(e) => Err(JitError::Eval(e)),
        None => Ok(()),
    }
}
