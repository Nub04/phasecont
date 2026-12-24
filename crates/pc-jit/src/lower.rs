//! Lowers the live nodes of one entry to a Cranelift function.
//!
//! Every op copies the rule in `pc_ir::eval::eval_op` (double precision) or in the `f32`
//! tape of pc-ensemble (single precision). Nodes are lowered once each in increasing id
//! order. No `fma` is emitted.

use crate::module::CallImage;
use crate::{Float, JitError};
use cranelift_codegen::ir::condcodes::{FloatCC, IntCC};
use cranelift_codegen::ir::{
    self, BlockArg, InstBuilder, MemFlagsData, StackSlotData, StackSlotKind, Type, types,
};
use cranelift_codegen::isa::TargetFrontendConfig;
use cranelift_frontend::{FunctionBuilder, FunctionBuilderContext};
use pc_ir::SPARSE_ABOVE;
use pc_ir::dag::{Cmp, Dag, Fn1, Fn2, NodeId, Op};
use pc_ir::machine::EvalError;
use pc_ir::math::table_ok;
use std::collections::{BTreeSet, HashMap};

/// The import name of the shim behind `f`, or `None` for ops lowered in line and, in
/// single precision, for the ops the `f32` tape refuses.
pub(crate) fn shim1(f: Fn1, float: Float) -> Option<&'static str> {
    if float == Float::F32 {
        return Some(match f {
            Fn1::Sin => "pc_sinf",
            Fn1::Cos => "pc_cosf",
            Fn1::Tan => "pc_tanf",
            Fn1::Asin => "pc_asinf",
            Fn1::Acos => "pc_acosf",
            Fn1::Atan => "pc_atanf",
            Fn1::Sinh => "pc_sinhf",
            Fn1::Cosh => "pc_coshf",
            Fn1::Tanh => "pc_tanhf",
            Fn1::Exp => "pc_expf",
            Fn1::Ln => "pc_lnf",
            Fn1::Log10 => "pc_log10f",
            Fn1::Floor => "pc_floorf",
            Fn1::Ceil => "pc_ceilf",
            Fn1::Erf | Fn1::Erfc | Fn1::Lgamma => return None,
            Fn1::Sqrt | Fn1::Abs | Fn1::Heav | Fn1::Sign => return None,
        });
    }
    Some(match f {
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
        Fn1::Erf => "pc_erf",
        Fn1::Erfc => "pc_erfc",
        Fn1::Lgamma => "pc_lgamma",
        Fn1::Floor => "pc_floor",
        Fn1::Ceil => "pc_ceil",
        Fn1::Sqrt | Fn1::Abs | Fn1::Heav | Fn1::Sign => return None,
    })
}

pub(crate) fn shim2(f: Fn2, float: Float) -> Option<&'static str> {
    if float == Float::F32 {
        return Some(match f {
            Fn2::Atan2 => "pc_atan2f",
            Fn2::Pow => "pc_powf",
            Fn2::Mod => "pc_modf",
            Fn2::BesselJ | Fn2::BesselY | Fn2::BesselI | Fn2::BesselIs | Fn2::Polygamma => {
                return None;
            }
            Fn2::Min | Fn2::Max => return None,
        });
    }
    Some(match f {
        Fn2::Atan2 => "pc_atan2",
        Fn2::Pow => "pc_pow",
        Fn2::Mod => "pc_mod",
        Fn2::BesselJ => "pc_besselj",
        Fn2::BesselY => "pc_bessely",
        Fn2::BesselI => "pc_besseli",
        Fn2::BesselIs => "pc_besselis",
        Fn2::Polygamma => "pc_polygamma",
        Fn2::Min | Fn2::Max => return None,
    })
}

/// Import names the live nodes call.
pub(crate) fn imports_needed(dag: &Dag, live: &[bool], float: Float) -> BTreeSet<&'static str> {
    let mut set = BTreeSet::new();
    for (i, &l) in live.iter().enumerate() {
        if !l {
            continue;
        }
        match *dag.op(NodeId(i as u32)) {
            Op::Call1(f, _) => set.extend(shim1(f, float)),
            Op::Call2(f, _, _) => set.extend(shim2(f, float)),
            // `table` refuses these in single precision.
            Op::Table(..) | Op::TableSlope(..) if float == Float::F32 => {}
            Op::Table(..) => {
                set.insert("pc_table");
            }
            Op::TableSlope(..) => {
                set.insert("pc_table_slope");
            }
            _ => {}
        }
    }
    set
}

/// Addresses of the table copies that the code reads, keyed by table id.
pub(crate) struct Tables {
    pub store: Vec<Box<[f64]>>,
    ids: HashMap<u32, Option<*const f64>>,
}

impl Tables {
    pub fn new() -> Tables {
        Tables {
            store: Vec::new(),
            ids: HashMap::new(),
        }
    }

    /// The address of the copy of table `id`, or `None` when it is missing or malformed.
    pub(crate) fn ptr(&mut self, dag: &Dag, id: u32) -> Option<*const f64> {
        if let Some(p) = self.ids.get(&id) {
            return *p;
        }
        let p = match dag.tables.get(id as usize) {
            Some(d) if table_ok(d) => {
                let copy: Box<[f64]> = d.clone().into_boxed_slice();
                let p = copy.as_ptr();
                self.store.push(copy);
                Some(p)
            }
            _ => None,
        };
        self.ids.insert(id, p);
        p
    }
}

pub(crate) struct Ctx<'a> {
    pub dag: &'a Dag,
    pub outputs: &'a [NodeId],
    pub live: &'a [bool],
    pub refs: &'a HashMap<&'static str, ir::FuncRef>,
    pub table_ptrs: &'a HashMap<u32, Option<*const f64>>,
    /// True for a `DirFn` signature (4 parameters).
    pub has_dir: bool,
    /// True for `JacU`, `JacP` and `Dir` entries: each output is stored as `out + 0.0`, so a
    /// zero derivative is +0. `F` and `Aux` keep the sign of their values.
    pub derivative: bool,
    pub ptr: Type,
    pub float: Float,
    pub target: TargetFrontendConfig,
    /// The call helper, for an entry that reads a recursive function.
    pub call: Option<CallLower>,
}

/// The constant `v` in the float type; single precision rounds it as `v as f32` does.
fn fconst(b: &mut FunctionBuilder, float: Float, v: f64) -> ir::Value {
    match float {
        Float::F64 => b.ins().f64const(v),
        Float::F32 => b.ins().f32const(v as f32),
    }
}

/// The NaN of the interpreter in each precision: `f64::NAN` or `f32::NAN`.
fn fnan(b: &mut FunctionBuilder, float: Float) -> ir::Value {
    match float {
        Float::F64 => b.ins().f64const(f64::NAN),
        Float::F32 => b.ins().f32const(f32::NAN),
    }
}

/// log2 of the element size, so element `k` sits at byte `k << shift`.
fn stride_shift(float: Float) -> u32 {
    match float {
        Float::F64 => 3,
        Float::F32 => 2,
    }
}

// x, p, v and out are aligned arrays of the float type that the caller guarantees, so the
// accesses cannot trap.
fn load(b: &mut FunctionBuilder, float: Float, base: ir::Value, k: u32) -> ir::Value {
    let ty = float.ty();
    let off = i64::from(k) << stride_shift(float);
    match i32::try_from(off) {
        Ok(o) => b.ins().load(ty, MemFlagsData::trusted(), base, o),
        Err(_) => {
            let a = b.ins().iadd_imm_s(base, off);
            b.ins().load(ty, MemFlagsData::trusted(), a, 0)
        }
    }
}

fn store(b: &mut FunctionBuilder, float: Float, v: ir::Value, base: ir::Value, k: usize) {
    let off = (k as i64) << stride_shift(float);
    match i32::try_from(off) {
        Ok(o) => {
            b.ins().store(MemFlagsData::trusted(), v, base, o);
        }
        Err(_) => {
            let a = b.ins().iadd_imm_s(base, off);
            b.ins().store(MemFlagsData::trusted(), v, a, 0);
        }
    }
}

/// 1.0 when the `i8` condition `c` is set, else +0.0.
///
/// Single precision builds the bits without a branch: `bmask` turns the condition into all
/// ones or all zeros, and `band` with the bits of 1.0 leaves 1.0 or +0.0, the same two
/// values the select gives.
fn b2f(b: &mut FunctionBuilder, float: Float, c: ir::Value) -> ir::Value {
    match float {
        Float::F64 => {
            let one = b.ins().f64const(1.0);
            let zero = b.ins().f64const(0.0);
            b.ins().select(c, one, zero)
        }
        Float::F32 => {
            let m = b.ins().bmask(types::I32, c);
            let k = b.ins().iconst(types::I32, i64::from(1.0f32.to_bits()));
            let bits = b.ins().band(m, k);
            b.ins().bitcast(types::F32, MemFlagsData::new(), bits)
        }
    }
}

/// The bits of `x` with the sign bit shifted out: zero exactly for +0.0 and -0.0.
fn magnitude_bits(b: &mut FunctionBuilder, x: ir::Value) -> ir::Value {
    let bits = b.ins().bitcast(types::I32, MemFlagsData::new(), x);
    b.ins().ishl_imm_u(bits, 1)
}

/// `x != 0.0` as Rust evaluates it: true for NaN (Cranelift `ne` is unordered or not equal).
/// Single precision tests the magnitude bits, which are nonzero for NaN too.
fn nonzero(b: &mut FunctionBuilder, float: Float, x: ir::Value) -> ir::Value {
    match float {
        Float::F64 => {
            let zero = b.ins().f64const(0.0);
            b.ins().fcmp(FloatCC::NotEqual, x, zero)
        }
        Float::F32 => {
            let m = magnitude_bits(b, x);
            b.ins().icmp_imm_u(IntCC::NotEqual, m, 0)
        }
    }
}

/// `x == 0.0`: true for either zero, false for NaN.
fn is_zero(b: &mut FunctionBuilder, float: Float, x: ir::Value) -> ir::Value {
    match float {
        Float::F64 => {
            let zero = b.ins().f64const(0.0);
            b.ins().fcmp(FloatCC::Equal, x, zero)
        }
        Float::F32 => {
            let m = magnitude_bits(b, x);
            b.ins().icmp_imm_u(IntCC::Equal, m, 0)
        }
    }
}

/// `+0.0` when `x == 0.0` (either zero), else `r`: the rule of `Op::ZMul` and `Op::ZDiv`,
/// with `r` the product or quotient, which is always computed.
///
/// A float `select` is a compare and a jump on x64: Cranelift lowers it to a conditional
/// move that it emits as a branch. The jump was kept on purpose. Integer-mask forms (the
/// magnitude bits through `bmask` and `band`, and a vector `fcmp` with `band`) took 145 ns
/// and 120 ns against 102 ns for the select on the fourth derivative of a two-variable
/// model, because the compare and the `band` sit on the dependency chain and a Jacobian
/// sees the same zero pattern on every call, so the jump predicts.
fn zero_guard(b: &mut FunctionBuilder, float: Float, x: ir::Value, r: ir::Value) -> ir::Value {
    let zero = fconst(b, float, 0.0);
    let x_is_zero = is_zero(b, float, x);
    b.ins().select(x_is_zero, zero, r)
}

/// The order documented on `Op::PowI`.
fn powi(b: &mut FunctionBuilder, float: Float, x: ir::Value, n: i32) -> ir::Value {
    let mut m = n.unsigned_abs();
    if m == 0 {
        return fconst(b, float, 1.0);
    }
    let mut base = x;
    let mut acc: Option<ir::Value> = None;
    loop {
        if m & 1 == 1 {
            acc = Some(match acc {
                None => base,
                Some(a) => b.ins().fmul(a, base),
            });
        }
        m >>= 1;
        if m == 0 {
            break;
        }
        base = b.ins().fmul(base, base);
    }
    let r = acc.unwrap_or(base);
    if n < 0 {
        let one = fconst(b, float, 1.0);
        b.ins().fdiv(one, r)
    } else {
        r
    }
}

/// The call helper as the code of an entry reaches it.
pub(crate) struct CallLower {
    /// The import of [`crate::module::pc_jit_call`] in this function.
    pub helper: ir::FuncRef,
    /// The address of the image that the helper reads. It lives as long as the code does.
    pub image: *const CallImage,
}

/// The values of the entry parameters and the stack slots of the calls.
struct State {
    /// For each `If`, what [`shared_by_arms`] found; empty without an `If`.
    shared: Vec<Vec<u32>>,
    x: Option<ir::Value>,
    p: Option<ir::Value>,
    v: Option<ir::Value>,
    /// The slot that every call spills its arguments to: calls run one at a time, so one slot
    /// sized for the widest call is enough.
    args: Option<ir::StackSlot>,
    /// The slot of the outputs of the `Call` node with this id.
    outs: Vec<Option<ir::StackSlot>>,
}

fn bad_call(m: String) -> JitError {
    JitError::Eval(EvalError::Malformed(m))
}

/// The value of node `id`, or an error when it has none yet.
fn need_val(vals: &[Option<ir::Value>], id: NodeId) -> Result<ir::Value, JitError> {
    vals.get(id.0 as usize).copied().flatten().ok_or_else(|| {
        bad_call(format!(
            "node {} has no value where a branch needs it",
            id.0
        ))
    })
}

/// Most DAG nodes that the code of one entry with calls may hold. A node that only some
/// paths need is lowered once in every arm that reads it, so chained `If`s can double the
/// code at each level. Past this size [`crate::CompiledModel`] evaluates the entry on the
/// DAG instead, which gives the same bits.
///
/// Compiling takes about 4 KB of memory a node: 1.4 GB at 393,000 nodes and 2.2 GB at
/// 524,000, while 786,000 nodes do not fit in 4 GB of address space. The limit is the largest
/// size measured to compile there.
pub(crate) const MAX_LOWERED: usize = 1 << 19;

/// Whether [`build`] would lower more than `limit` nodes for `outputs`. It walks as
/// [`region`] does and stops as soon as the count passes the limit.
pub(crate) fn lowers_past(dag: &Dag, outputs: &[NodeId], limit: usize) -> bool {
    let live = pc_ir::eval::live_set(dag, outputs);
    let ops = || {
        (0..dag.len())
            .filter(|&i| live[i])
            .map(|i| *dag.op(NodeId(i as u32)))
    };
    // Only an entry with calls branches, and without a branch each node is lowered once.
    if !ops().any(|o| matches!(o, Op::Call(..))) || !ops().any(|o| matches!(o, Op::If(..))) {
        return false;
    }
    let mut walk = Count {
        dag,
        shared: shared_by_arms(dag, &live),
        done: vec![false; dag.len()],
        scope: Vec::new(),
        room: limit,
    };
    !walk.region(outputs.iter().map(|o| o.0).collect())
}

/// The state of the walk of [`lowers_past`].
struct Count<'a> {
    dag: &'a Dag,
    shared: Vec<Vec<u32>>,
    /// Lowered on the path to here.
    done: Vec<bool>,
    /// The nodes of `done` in the order they were added, so that an arm can forget its own.
    scope: Vec<u32>,
    /// How many more nodes may be lowered.
    room: usize,
}

impl Count<'_> {
    /// Counts what [`region`] lowers for the roots on `stack`; false when the room ran out.
    fn region(&mut self, mut stack: Vec<u32>) -> bool {
        let mut ifs = Vec::new();
        while let Some(i) = stack.pop() {
            if self.done.get(i as usize).is_none_or(|&d| d) {
                continue;
            }
            let Some(room) = self.room.checked_sub(1) else {
                return false;
            };
            self.room = room;
            self.done[i as usize] = true;
            self.scope.push(i);
            if let Op::If(_, a, other) = *self.dag.op(NodeId(i)) {
                ifs.push((a.0, other.0));
            }
            push_needed(self.dag, &self.shared, i, &mut stack);
        }
        // An arm reads only nodes before its `If`, and the ones of them that this region
        // lowers are all lowered by then, so the order of the `If`s does not matter.
        for (a, other) in ifs {
            for arm in [a, other] {
                let mark = self.scope.len();
                if !self.region(vec![arm]) {
                    return false;
                }
                for id in self.scope.drain(mark..) {
                    self.done[id as usize] = false;
                }
            }
        }
        true
    }
}

/// Whether node `id` is the constant 0.0 or -0.0.
fn is_zero_const(dag: &Dag, id: NodeId) -> bool {
    (id.0 as usize) < dag.len() && matches!(*dag.op(id), Op::Const(bits) if bits << 1 == 0)
}

/// Writes +0.0 into `out[0..len]`, four values a turn and then the rest.
fn clear(b: &mut FunctionBuilder, ptr: Type, out: ir::Value, len: usize) {
    let zero = b.ins().f64const(0.0);
    let turned = len / 4 * 4;
    if turned > 0 {
        let turns = b.create_block();
        let done = b.create_block();
        let at = b.append_block_param(turns, ptr);
        let end = b.ins().iadd_imm_s(out, turned as i64 * 8);
        b.ins().jump(turns, &[BlockArg::Value(out)]);
        b.switch_to_block(turns);
        for off in [0, 8, 16, 24] {
            b.ins().store(MemFlagsData::trusted(), zero, at, off);
        }
        let next = b.ins().iadd_imm_s(at, 32);
        let more = b.ins().icmp(IntCC::UnsignedLessThan, next, end);
        b.ins()
            .brif(more, turns, &[BlockArg::Value(next)], done, &[]);
        b.seal_block(turns);
        b.switch_to_block(done);
        b.seal_block(done);
    }
    for k in turned..len {
        store(b, Float::F64, zero, out, k);
    }
}

/// An entry that lowers more nodes than this is compiled with the single pass register
/// allocator. The time of the backtracking one grows with the square of the number of values
/// that are live at once: about 2 s at this size for the worst shapes measured (all states
/// live, or a sum over all states), and 17 s at 40 000 nodes, where the single pass takes
/// 0.05 s. Above this size the single pass code ran between a fifth faster and a fifth slower,
/// and in some smaller models up to 30 percent slower; those keep the backtracking one.
pub(crate) const SINGLE_PASS_ABOVE: usize = 1 << 14;

/// The single pass allocator gives a value its own stack slot, so a function with many short
/// lived values takes a far larger stack frame than under the backtracking one (1.4 MB against
/// 16 KB at 90 000 such nodes), up to 11 MB at the node limit. Above this frame the
/// backtracking code is used instead. It leaves 2 MiB of the 8 MiB of stack that the threads of
/// the engine and of the C interface have, and it is above the 4.7 MB of a chain of 16
/// `else if` levels.
pub(crate) const SINGLE_PASS_MAX_FRAME: u32 = 6 << 20;

/// Whether [`build`] would lower more than `limit` nodes for `outputs`, branches included.
pub(crate) fn lowers_more_than(dag: &Dag, outputs: &[NodeId], limit: usize) -> bool {
    let live = pc_ir::eval::live_set(dag, outputs);
    live.iter().filter(|&&l| l).count() > limit || lowers_past(dag, outputs, limit)
}

/// Builds the body of one entry into `func`, whose signature is already set.
pub(crate) fn build(
    func: &mut ir::Function,
    fbc: &mut FunctionBuilderContext,
    c: Ctx,
) -> Result<(), JitError> {
    let mut b = FunctionBuilder::new(func, fbc);
    let block = b.create_block();
    b.append_block_params_for_function_params(block);
    b.switch_to_block(block);
    b.seal_block(block);
    let params: Vec<ir::Value> = b.block_params(block).to_vec();
    let at = |i: usize| params.get(i).copied();
    let (x, p) = (at(0), at(1));
    let (v, out) = if c.has_dir {
        (at(2), at(3))
    } else {
        (None, at(2))
    };
    let fl = c.float;
    let mut vals: Vec<Option<ir::Value>> = vec![None; c.dag.len()];
    let mut st = State {
        x,
        p,
        v,
        args: None,
        outs: Vec::new(),
        shared: Vec::new(),
    };
    let mut branches = false;
    if c.call.is_some() {
        // Only an entry with calls needs these, so the others keep their code as it was.
        let mut widest = 0;
        for (i, &l) in c.live.iter().enumerate() {
            if !l {
                continue;
            }
            match *c.dag.op(NodeId(i as u32)) {
                Op::Call(u, _) => {
                    widest = widest.max(c.dag.unit(u).map_or(0, |u| u.arity));
                }
                Op::If(..) => branches = true,
                _ => {}
            }
        }
        if widest > 0 {
            let data = StackSlotData::new(StackSlotKind::ExplicitSlot, widest * 8, 3);
            st.args = Some(b.create_sized_stack_slot(data));
        }
        st.outs = vec![None; c.dag.len()];
    }

    if branches {
        st.shared = shared_by_arms(c.dag, c.live);
        let mut scope = Vec::new();
        region(&mut b, &c, &mut st, &mut vals, &mut scope, c.outputs)?;
    } else {
        for i in 0..c.dag.len() {
            if !c.live.get(i).copied().unwrap_or(false) {
                continue;
            }
            let r = lower_node(&mut b, &c, &mut st, &vals, i)?;
            if let Some(slot) = vals.get_mut(i) {
                *slot = Some(r);
            }
        }
    }

    if let Some(out) = out {
        // The Jacobian of a large sparse model is nearly all zeros. A store for each of them
        // took gigabytes to compile, so `out` is cleared by a loop instead.
        let sparse = c.derivative && fl == Float::F64 && c.outputs.len() > SPARSE_ABOVE;
        if sparse {
            clear(&mut b, c.ptr, out, c.outputs.len());
        }
        for (k, o) in c.outputs.iter().enumerate() {
            // A zero of either sign is stored as +0, which `out` already holds.
            if sparse && is_zero_const(c.dag, *o) {
                continue;
            }
            let r = match vals.get(o.0 as usize).copied().flatten() {
                Some(v) => v,
                // An output id outside the DAG reads as NaN; an output of a node in the DAG
                // that was never lowered is a bug in an entry with calls.
                None if c.call.is_some() && (o.0 as usize) < c.dag.len() => {
                    return Err(bad_call(format!("output node {} was not lowered", o.0)));
                }
                None => fnan(&mut b, fl),
            };
            // The `+ 0.0` has to be a node of the function, not of the DAG: `Dag::add` folds
            // it away. Cranelift keeps an `fadd` with a zero, since `-0.0 + 0.0` is `+0.0`.
            let r = if c.derivative {
                let zero = fconst(&mut b, fl, 0.0);
                b.ins().fadd(r, zero)
            } else {
                r
            };
            store(&mut b, fl, r, out, k);
        }
    }
    b.ins().return_(&[]);
    b.finalize(c.target);
    Ok(())
}

fn call_shim(
    b: &mut FunctionBuilder,
    c: &Ctx,
    name: &str,
    args: &[ir::Value],
) -> Result<ir::Value, JitError> {
    let Some(&f) = c.refs.get(name) else {
        return Err(JitError::MissingImport(name.to_string()));
    };
    let call = b.ins().call(f, args);
    match b.inst_results(call).first() {
        Some(&r) => Ok(r),
        None => Err(JitError::Cranelift(format!("{name} returned no value"))),
    }
}

fn call1(b: &mut FunctionBuilder, c: &Ctx, f: Fn1, x: ir::Value) -> Result<ir::Value, JitError> {
    let fl = c.float;
    Ok(match f {
        Fn1::Sqrt => b.ins().sqrt(x),
        Fn1::Abs => b.ins().fabs(x),
        // 1 when x >= 0, else 0 (NaN gives 0).
        Fn1::Heav => {
            let zero = fconst(b, fl, 0.0);
            let t = b.ins().fcmp(FloatCC::GreaterThanOrEqual, x, zero);
            b2f(b, fl, t)
        }
        // 1, -1, +0.0 for either zero, and the canonical NaN for NaN, as math::sign.
        Fn1::Sign => {
            let zero = fconst(b, fl, 0.0);
            let one = fconst(b, fl, 1.0);
            let minus = fconst(b, fl, -1.0);
            let nan = fnan(b, fl);
            let is_zero = b.ins().fcmp(FloatCC::Equal, x, zero);
            let neg = b.ins().fcmp(FloatCC::LessThan, x, zero);
            let pos = b.ins().fcmp(FloatCC::GreaterThan, x, zero);
            let rest = b.ins().select(is_zero, zero, nan);
            let rest = b.ins().select(neg, minus, rest);
            b.ins().select(pos, one, rest)
        }
        other => match shim1(other, fl) {
            Some(name) => call_shim(b, c, name, &[x])?,
            None => return Err(JitError::MissingImport(format!("{other:?} in {fl:?}"))),
        },
    })
}

fn call2(
    b: &mut FunctionBuilder,
    c: &Ctx,
    f: Fn2,
    x: ir::Value,
    y: ir::Value,
) -> Result<ir::Value, JitError> {
    Ok(match f {
        // x < y ? x : y
        Fn2::Min => {
            let t = b.ins().fcmp(FloatCC::LessThan, x, y);
            b.ins().select(t, x, y)
        }
        // x > y ? x : y
        Fn2::Max => {
            let t = b.ins().fcmp(FloatCC::GreaterThan, x, y);
            b.ins().select(t, x, y)
        }
        other => match shim2(other, c.float) {
            Some(name) => call_shim(b, c, name, &[x, y])?,
            None => {
                return Err(JitError::MissingImport(format!(
                    "{other:?} in {:?}",
                    c.float
                )));
            }
        },
    })
}

fn table(
    b: &mut FunctionBuilder,
    c: &Ctx,
    name: &str,
    id: u32,
    x: ir::Value,
) -> Result<ir::Value, JitError> {
    // The `f32` tape refuses tables, so there is no single precision rule to follow.
    if c.float == Float::F32 {
        return Err(JitError::MissingImport(format!("{name} in F32")));
    }
    match c.table_ptrs.get(&id).copied().flatten() {
        Some(ptr) => {
            let addr = b.ins().iconst(c.ptr, ptr as usize as i64);
            call_shim(b, c, name, &[addr, x])
        }
        // A missing or malformed table reads as NaN, like the interpreter.
        None => Ok(b.ins().f64const(f64::NAN)),
    }
}

/// The operands that node `i` needs on every path: all of them, and for an `If` its condition
/// and what `shared` holds for it.
fn push_needed(dag: &Dag, shared: &[Vec<u32>], i: u32, stack: &mut Vec<u32>) {
    match *dag.op(NodeId(i)) {
        // The rest of the arms waits for the branch.
        Op::If(cond, _, _) => {
            stack.push(cond.0);
            stack.extend(shared.get(i as usize).into_iter().flatten());
        }
        ref op => dag.operands(op, &mut |ch| stack.push(ch.0)),
    }
}

/// For each live `If`, the nodes that both arms need on every path, given by the ones of them
/// that the other arm reaches first. They are emitted before the branch: every path evaluates
/// them anyway, and an arm that emitted its own copy would double the code at each level of
/// chained `If`s.
fn shared_by_arms(dag: &Dag, live: &[bool]) -> Vec<Vec<u32>> {
    let n = dag.len();
    let mut shared: Vec<Vec<u32>> = vec![Vec::new(); n];
    // The last walk that reached each node. `If`s come after their operands, so the lists of
    // nested ones are ready.
    let mut mark = vec![0usize; n];
    let mut stack = Vec::new();
    for i in 0..n {
        let Op::If(_, a, other) = *dag.op(NodeId(i as u32)) else {
            continue;
        };
        if !live.get(i).copied().unwrap_or(false) {
            continue;
        }
        let (first, second) = (2 * i + 1, 2 * i + 2);
        stack.push(a.0);
        while let Some(k) = stack.pop() {
            if (k as usize) < n && mark[k as usize] != first {
                mark[k as usize] = first;
                push_needed(dag, &shared, k, &mut stack);
            }
        }
        let mut both = Vec::new();
        stack.push(other.0);
        while let Some(k) = stack.pop() {
            if (k as usize) >= n || mark[k as usize] == second {
                continue;
            }
            if mark[k as usize] == first {
                both.push(k);
                mark[k as usize] = second;
            } else {
                mark[k as usize] = second;
                push_needed(dag, &shared, k, &mut stack);
            }
        }
        shared[i] = both;
    }
    shared
}

/// Emits the nodes that `roots` need on every path, in id order, and gives each its value in
/// `vals`. Nodes already in `vals` are reused. An `If` is emitted as a branch, so the nodes
/// that only an arm needs are emitted inside that arm and a call in the untaken arm never
/// runs. `scope` lists the nodes emitted here, so that an arm can forget its own.
fn region(
    b: &mut FunctionBuilder,
    c: &Ctx,
    st: &mut State,
    vals: &mut Vec<Option<ir::Value>>,
    scope: &mut Vec<u32>,
    roots: &[NodeId],
) -> Result<(), JitError> {
    let n = c.dag.len();
    let mut stack: Vec<u32> = roots.iter().map(|r| r.0).collect();
    let mut seen = std::collections::HashSet::new();
    let mut order = Vec::new();
    while let Some(i) = stack.pop() {
        if i as usize >= n || vals[i as usize].is_some() || !seen.insert(i) {
            continue;
        }
        order.push(i);
        push_needed(c.dag, &st.shared, i, &mut stack);
    }
    order.sort_unstable();
    for i in order {
        let r = match *c.dag.op(NodeId(i)) {
            Op::If(cond, a, other) => branch(b, c, st, vals, scope, cond, a, other)?,
            _ => lower_node(b, c, st, vals, i as usize)?,
        };
        vals[i as usize] = Some(r);
        scope.push(i);
    }
    Ok(())
}

/// `cond != 0 ? a : other` as two blocks that meet in a third, whose parameter is the value.
/// A NaN condition takes `a`, like `nonzero` and the frame machine.
#[allow(clippy::too_many_arguments)]
fn branch(
    b: &mut FunctionBuilder,
    c: &Ctx,
    st: &mut State,
    vals: &mut Vec<Option<ir::Value>>,
    scope: &mut Vec<u32>,
    cond: NodeId,
    a: NodeId,
    other: NodeId,
) -> Result<ir::Value, JitError> {
    let fl = c.float;
    let cv = need_val(vals, cond)?;
    let t = nonzero(b, fl, cv);
    let (then_block, else_block, merge) = (b.create_block(), b.create_block(), b.create_block());
    b.append_block_param(merge, fl.ty());
    b.ins().brif(t, then_block, &[], else_block, &[]);
    for (block, arm) in [(then_block, a), (else_block, other)] {
        b.switch_to_block(block);
        b.seal_block(block);
        let mark = scope.len();
        region(b, c, st, vals, scope, &[arm])?;
        let v = need_val(vals, arm)?;
        b.ins().jump(merge, &[BlockArg::Value(v)]);
        // What this arm emitted does not dominate the code after the merge.
        for id in scope.drain(mark..) {
            vals[id as usize] = None;
            st.outs[id as usize] = None;
        }
    }
    b.switch_to_block(merge);
    b.seal_block(merge);
    Ok(b.block_params(merge)[0])
}

/// The value of live node `i`, whose operands are in `vals`.
fn lower_node(
    b: &mut FunctionBuilder,
    c: &Ctx,
    st: &mut State,
    vals: &[Option<ir::Value>],
    i: usize,
) -> Result<ir::Value, JitError> {
    let fl = c.float;
    let (x, p, v) = (st.x, st.p, st.v);
    if c.call.is_some() {
        // An operand without a value would be read as a NaN below; in an entry with calls that
        // is a lowering bug, so say so.
        let mut missing = None;
        c.dag.operands(c.dag.op(NodeId(i as u32)), &mut |ch| {
            if vals.get(ch.0 as usize).copied().flatten().is_none() {
                missing = Some(ch.0);
            }
        });
        if let Some(m) = missing {
            return Err(bad_call(format!(
                "node {i} was lowered before its operand {m}"
            )));
        }
    }
    let arg = |b: &mut FunctionBuilder, vals: &[Option<ir::Value>], id: NodeId| match vals
        .get(id.0 as usize)
        .copied()
        .flatten()
    {
        Some(v) => v,
        None => fnan(b, fl),
    };
    let leaf = |b: &mut FunctionBuilder, base: Option<ir::Value>, k: u32| match base {
        Some(base) => load(b, fl, base, k),
        None => fnan(b, fl),
    };
    Ok(match *c.dag.op(NodeId(i as u32)) {
        Op::Const(bits) => fconst(b, fl, f64::from_bits(bits)),
        Op::Var(k) => leaf(b, x, k),
        Op::Param(k) => leaf(b, p, k),
        Op::Dir(k) => leaf(b, v, k),
        // A formal outside a body, an `If` outside a branching region and a call in an entry
        // compiled without the helper cannot be lowered. The machine reports the first as
        // malformed; none of them may become a quiet NaN in the code.
        Op::Arg(k) => {
            return Err(bad_call(format!("formal {k} outside a body")));
        }
        Op::If(..) => {
            return Err(bad_call("an If outside a branching region".into()));
        }
        Op::Call(u, l) => {
            let Some(cl) = c.call.as_ref() else {
                return Err(bad_call(
                    "a call in an entry compiled without the helper".into(),
                ));
            };
            let unit = c
                .dag
                .unit(u)
                .ok_or_else(|| bad_call(format!("call of unit {u}, which does not exist")))?;
            let argv = c.dag.args(l);
            if argv.len() != unit.arity as usize {
                return Err(bad_call(format!(
                    "call of {} with {} arguments, expected {}",
                    unit.name,
                    argv.len(),
                    unit.arity
                )));
            }
            let spill = match st.args {
                Some(s) => b.ins().stack_addr(c.ptr, s, 0),
                None => b.ins().iconst(c.ptr, 8),
            };
            for (k, &a) in argv.iter().enumerate() {
                let a = arg(b, vals, a);
                store(b, fl, a, spill, k);
            }
            let data = StackSlotData::new(StackSlotKind::ExplicitSlot, unit.nout * 8, 3);
            let slot = b.create_sized_stack_slot(data);
            let outs = b.ins().stack_addr(c.ptr, slot, 0);
            let image = b.ins().iconst(c.ptr, cl.image as usize as i64);
            let unit_id = b.ins().iconst(types::I32, i64::from(u));
            // A plain entry has no `v`; the helper reads none of it then.
            let none = b.ins().iconst(c.ptr, 8);
            let (x, p, v) = (x.unwrap_or(none), p.unwrap_or(none), v.unwrap_or(none));
            b.ins()
                .call(cl.helper, &[image, unit_id, spill, x, p, v, outs]);
            if let Some(s) = st.outs.get_mut(i) {
                *s = Some(slot);
            }
            load(b, fl, outs, 0)
        }
        Op::Out(call, j) => {
            let Some(slot) = st.outs.get(call.0 as usize).copied().flatten() else {
                return Err(bad_call(format!(
                    "output {j} of a call that was not lowered before it"
                )));
            };
            if let Op::Call(u, _) = *c.dag.op(call)
                && c.dag.unit(u).is_none_or(|u| j >= u.nout)
            {
                return Err(bad_call(format!("output {j} of unit {u}")));
            }
            let outs = b.ins().stack_addr(c.ptr, slot, 0);
            load(b, fl, outs, j)
        }
        Op::Neg(a) => {
            let a = arg(b, vals, a);
            b.ins().fneg(a)
        }
        Op::Add(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            b.ins().fadd(l, r)
        }
        Op::Sub(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            b.ins().fsub(l, r)
        }
        Op::Mul(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            b.ins().fmul(l, r)
        }
        // `t == 0` gives +0 whatever `p` is, else `t * p`; see `Op::ZMul`.
        Op::ZMul(t, p) => {
            let (t, p) = (arg(b, vals, t), arg(b, vals, p));
            let prod = b.ins().fmul(t, p);
            zero_guard(b, fl, t, prod)
        }
        Op::Div(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            b.ins().fdiv(l, r)
        }
        // `n == 0` gives +0 whatever `d` is, else `n / d`; see `Op::ZDiv`.
        Op::ZDiv(n, d) => {
            let (n, d) = (arg(b, vals, n), arg(b, vals, d));
            let quot = b.ins().fdiv(n, d);
            zero_guard(b, fl, n, quot)
        }
        Op::PowI(a, n) => {
            let a = arg(b, vals, a);
            powi(b, fl, a, n)
        }
        Op::Call1(f, a) => {
            let a = arg(b, vals, a);
            call1(b, c, f, a)?
        }
        Op::Call2(f, l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            call2(b, c, f, l, r)?
        }
        Op::Cmp(k, l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            let cc = match k {
                Cmp::Lt => FloatCC::LessThan,
                Cmp::Le => FloatCC::LessThanOrEqual,
                Cmp::Gt => FloatCC::GreaterThan,
                Cmp::Ge => FloatCC::GreaterThanOrEqual,
                Cmp::Eq => FloatCC::Equal,
            };
            let t = b.ins().fcmp(cc, l, r);
            b2f(b, fl, t)
        }
        Op::And(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            let (l, r) = (nonzero(b, fl, l), nonzero(b, fl, r));
            let t = b.ins().band(l, r);
            b2f(b, fl, t)
        }
        Op::Or(l, r) => {
            let (l, r) = (arg(b, vals, l), arg(b, vals, r));
            let (l, r) = (nonzero(b, fl, l), nonzero(b, fl, r));
            let t = b.ins().bor(l, r);
            b2f(b, fl, t)
        }
        Op::Not(a) => {
            let a = arg(b, vals, a);
            let t = is_zero(b, fl, a);
            b2f(b, fl, t)
        }
        Op::Select(k, l, r) => {
            let (k, l, r) = (arg(b, vals, k), arg(b, vals, l), arg(b, vals, r));
            let t = nonzero(b, fl, k);
            b.ins().select(t, l, r)
        }
        Op::Table(id, a) => {
            let a = arg(b, vals, a);
            table(b, c, "pc_table", id, a)?
        }
        Op::TableSlope(id, a) => {
            let a = arg(b, vals, a);
            table(b, c, "pc_table_slope", id, a)?
        }
    })
}
