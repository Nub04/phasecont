use crate::{DirFn, PlainFn, compile, module};
use pc_ir::dag::{Cmp, Dag, Fn1, Fn2, NodeId};
use pc_ir::eval::{eval, eval_entry};
use pc_ir::{Entry, EntryKind, Slot, lower};
use proptest::prelude::*;

/// Bitwise equality where every NaN equals every NaN.
fn same(a: f64, b: f64) -> bool {
    (a.is_nan() && b.is_nan()) || a.to_bits() == b.to_bits()
}

fn bits_list(v: &[f64]) -> String {
    v.iter()
        .map(|x| format!("{x:?}({:016x})", x.to_bits()))
        .collect::<Vec<_>>()
        .join(", ")
}

fn entry(outputs: Vec<NodeId>) -> Entry {
    Entry {
        kind: EntryKind::F,
        outputs,
    }
}

/// Compiles `outputs` as an `F` entry and compares with the interpreter on every point.
fn check_points(dag: &Dag, outputs: Vec<NodeId>, points: &[Vec<f64>], what: &str) {
    let e = entry(outputs.clone());
    let jit = compile(&[(EntryKind::F, &e)], dag).expect("compile");
    let f: PlainFn = jit.plain(&EntryKind::F).expect("plain fn");
    for x in points {
        let p = [0.5, 0.25];
        let mut want = vec![f64::NAN; outputs.len()];
        eval(dag, &outputs, x, &p, &[], &mut want);
        let mut got = vec![f64::MAX; outputs.len()];
        // SAFETY: x, p and got have the lengths the entry reads and writes.
        unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
        for (k, (a, b)) in got.iter().zip(&want).enumerate() {
            assert!(
                same(*a, *b),
                "{what}: output {k} at x=[{}]: jit {a:?} vs eval {b:?}",
                bits_list(x)
            );
        }
    }
}

fn specials() -> Vec<f64> {
    vec![
        0.0,
        -0.0,
        1.0,
        -1.0,
        0.5,
        -0.5,
        2.0,
        2.5,
        -2.5,
        3.0,
        7.25,
        10.0,
        0.1,
        -0.1,
        1e-310,
        -1e-310,
        1e-300,
        1e10,
        1e308,
        -1e308,
        f64::MAX,
        f64::MIN_POSITIVE,
        f64::EPSILON,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NAN,
    ]
}

/// A small deterministic generator for sample points.
struct Lcg(u64);
impl Lcg {
    fn next(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
    fn range(&mut self, lo: f64, hi: f64) -> f64 {
        lo + (hi - lo) * self.next()
    }
}

const FN1: [Fn1; 21] = [
    Fn1::Sin,
    Fn1::Cos,
    Fn1::Tan,
    Fn1::Asin,
    Fn1::Acos,
    Fn1::Atan,
    Fn1::Sinh,
    Fn1::Cosh,
    Fn1::Tanh,
    Fn1::Exp,
    Fn1::Ln,
    Fn1::Log10,
    Fn1::Sqrt,
    Fn1::Abs,
    Fn1::Erf,
    Fn1::Erfc,
    Fn1::Lgamma,
    Fn1::Floor,
    Fn1::Ceil,
    Fn1::Heav,
    Fn1::Sign,
];

const FN2: [Fn2; 8] = [
    Fn2::Atan2,
    Fn2::Pow,
    Fn2::Mod,
    Fn2::BesselJ,
    Fn2::BesselY,
    Fn2::Polygamma,
    Fn2::Min,
    Fn2::Max,
];

#[test]
fn every_fn1_matches_eval_on_edge_values_and_random_points() {
    let mut dag = Dag::new(1000);
    let x = dag.var(0);
    let outs: Vec<NodeId> = FN1.iter().map(|&f| dag.call1(f, x)).collect();
    let mut pts: Vec<Vec<f64>> = specials().into_iter().map(|v| vec![v]).collect();
    let mut r = Lcg(1);
    for _ in 0..2000 {
        let s = [1.0, 10.0, 100.0][(r.next() * 3.0) as usize];
        pts.push(vec![r.range(-s, s)]);
    }
    for (f, o) in FN1.iter().zip(&outs) {
        check_points(&dag, vec![*o], &pts, &format!("{f:?}"));
    }
    check_points(&dag, outs, &pts, "all Fn1 in one entry");
}

#[test]
fn heav_and_sign_edge_values() {
    let mut dag = Dag::new(100);
    let x = dag.var(0);
    let h = dag.call1(Fn1::Heav, x);
    let s = dag.call1(Fn1::Sign, x);
    let e = entry(vec![h, s]);
    let jit = compile(&[(EntryKind::F, &e)], &dag).expect("compile");
    let f = jit.plain(&EntryKind::F).expect("fn");
    let run = |x: f64| {
        let mut out = [9.0; 2];
        // SAFETY: lengths match the entry.
        unsafe { f(&x, [0.0].as_ptr(), out.as_mut_ptr()) };
        out
    };
    let [h0, s0] = run(0.0);
    assert_eq!((h0.to_bits(), s0.to_bits()), (1.0f64.to_bits(), 0));
    let [hn, sn] = run(-0.0);
    assert_eq!((hn.to_bits(), sn.to_bits()), (1.0f64.to_bits(), 0));
    let [hnan, snan] = run(f64::NAN);
    assert_eq!(hnan.to_bits(), 0);
    assert_eq!(snan.to_bits(), f64::NAN.to_bits());
    assert_eq!(run(-3.0), [0.0, -1.0]);
    assert_eq!(run(f64::INFINITY), [1.0, 1.0]);
    assert_eq!(run(f64::NEG_INFINITY), [0.0, -1.0]);
}

#[test]
fn every_fn2_matches_eval() {
    let mut dag = Dag::new(1000);
    let (a, b) = (dag.var(0), dag.var(1));
    // Bessel and polygamma take an order; keep it small so libm stays fast.
    let orders = [0.0, -0.0, 1.0, 2.0, 3.0, -1.0, 0.5, 5.0, f64::NAN, 2.9];
    let sp = specials();
    for &f in &FN2 {
        let o = dag.call2(f, a, b);
        let small = matches!(f, Fn2::BesselJ | Fn2::BesselY | Fn2::Polygamma);
        let firsts: &[f64] = if small { &orders } else { &sp };
        let mut pts = Vec::new();
        for &u in firsts {
            for &v in &sp {
                pts.push(vec![u, v]);
            }
        }
        let mut r = Lcg(7);
        for _ in 0..500 {
            let u = if small {
                (r.next() * 6.0).floor()
            } else {
                r.range(-20.0, 20.0)
            };
            pts.push(vec![u, r.range(-20.0, 20.0)]);
        }
        check_points(&dag, vec![o], &pts, &format!("{f:?}"));
    }
}

#[test]
fn powi_for_every_exponent() {
    let mut dag = Dag::new(1000);
    let x = dag.var(0);
    let mut outs = Vec::new();
    for n in -16..=16 {
        if n == 0 || n == 1 {
            continue;
        }
        outs.push(dag.powi(x, n));
    }
    let mut pts: Vec<Vec<f64>> = specials().into_iter().map(|v| vec![v]).collect();
    let mut r = Lcg(3);
    for _ in 0..1000 {
        pts.push(vec![r.range(-3.0, 3.0)]);
    }
    for o in &outs {
        check_points(&dag, vec![*o], &pts, &format!("{:?}", dag.op(*o)));
    }
}

#[test]
fn arithmetic_matches_eval() {
    let mut dag = Dag::new(1000);
    let (a, b) = (dag.var(0), dag.var(1));
    let outs = vec![
        dag.neg(a),
        dag.add(a, b),
        dag.sub(a, b),
        dag.mul(a, b),
        dag.div(a, b),
    ];
    let sp = specials();
    let mut pts = Vec::new();
    for &u in &sp {
        for &v in &sp {
            pts.push(vec![u, v]);
        }
    }
    check_points(&dag, outs, &pts, "arithmetic");
}

#[test]
fn comparisons_and_logic_with_nan_and_signed_zero() {
    let mut dag = Dag::new(1000);
    let (a, b, c) = (dag.var(0), dag.var(1), dag.var(2));
    let mut outs = Vec::new();
    for k in [Cmp::Lt, Cmp::Le, Cmp::Gt, Cmp::Ge, Cmp::Eq] {
        outs.push(dag.cmp(k, a, b));
    }
    outs.push(dag.and(a, b));
    outs.push(dag.or(a, b));
    outs.push(dag.not(a));
    outs.push(dag.select(c, a, b));
    outs.push(dag.select(a, b, c));
    let vals = [
        f64::NAN,
        0.0,
        -0.0,
        1.0,
        -1.0,
        f64::INFINITY,
        f64::NEG_INFINITY,
        1e-310,
    ];
    let mut pts = Vec::new();
    for &u in &vals {
        for &v in &vals {
            for &w in &vals {
                pts.push(vec![u, v, w]);
            }
        }
    }
    check_points(&dag, outs.clone(), &pts, "cmp/logic/select");
    for o in outs {
        check_points(&dag, vec![o], &pts, &format!("{:?}", dag.op(o)));
    }
}

/// `ZMul(t, p)` is +0 when `t` is zero of either sign and `t * p` otherwise, so a NaN `t`
/// gives NaN and a zero `t` hides an infinite or NaN `p`. The JIT gives the evaluator's bits.
#[test]
fn zmul_matches_eval_over_special_values() {
    let mut dag = Dag::new(1000);
    let (a, b) = (dag.var(0), dag.var(1));
    let z = dag.zmul(a, b);
    let vals = [
        f64::NAN,
        0.0,
        -0.0,
        1.0,
        -1.0,
        2.5,
        f64::INFINITY,
        f64::NEG_INFINITY,
        1e-310,
        1e308,
    ];
    let mut pts = Vec::new();
    for &u in &vals {
        for &v in &vals {
            pts.push(vec![u, v]);
        }
    }
    check_points(&dag, vec![z], &pts, "zmul");
    // The hand-written meaning, independent of the evaluator.
    let e = entry(vec![z]);
    let jit = compile(&[(EntryKind::F, &e)], &dag).expect("compile");
    let f: PlainFn = jit.plain(&EntryKind::F).expect("F entry");
    let call = |x: f64, y: f64| -> f64 {
        let xs = [x, y];
        let ps = [0.5, 0.25];
        let mut out = [f64::NAN];
        // SAFETY: the entry reads two variables and writes one output.
        unsafe { f(xs.as_ptr(), ps.as_ptr(), out.as_mut_ptr()) };
        out[0]
    };
    assert_eq!(call(0.0, f64::INFINITY).to_bits(), 0.0f64.to_bits());
    assert_eq!(call(-0.0, f64::NAN).to_bits(), 0.0f64.to_bits());
    assert!(call(f64::NAN, 1.0).is_nan());
    assert_eq!(call(2.0, 3.0), 6.0);
    assert_eq!(call(1e-310, f64::INFINITY), f64::INFINITY);
}

/// `ZDiv(n, d)` is +0 when `n` is zero of either sign and `n / d` otherwise.
#[test]
fn zdiv_matches_eval_over_special_values() {
    let mut dag = Dag::new(1000);
    let (a, b) = (dag.var(0), dag.var(1));
    let z = dag.zdiv(a, b);
    let vals = [
        f64::NAN,
        0.0,
        -0.0,
        1.0,
        -1.0,
        2.5,
        f64::INFINITY,
        f64::NEG_INFINITY,
        1e-310,
        1e308,
    ];
    let mut pts = Vec::new();
    for &u in &vals {
        for &v in &vals {
            pts.push(vec![u, v]);
        }
    }
    check_points(&dag, vec![z], &pts, "zdiv");
    // The hand-written meaning, independent of the evaluator.
    let e = entry(vec![z]);
    let jit = compile(&[(EntryKind::F, &e)], &dag).expect("compile");
    let f: PlainFn = jit.plain(&EntryKind::F).expect("F entry");
    let call = |x: f64, y: f64| -> f64 {
        let xs = [x, y];
        let ps = [0.5, 0.25];
        let mut out = [f64::NAN];
        // SAFETY: the entry reads two variables and writes one output.
        unsafe { f(xs.as_ptr(), ps.as_ptr(), out.as_mut_ptr()) };
        out[0]
    };
    assert_eq!(call(0.0, 0.0).to_bits(), 0.0f64.to_bits());
    assert_eq!(call(-0.0, -0.0).to_bits(), 0.0f64.to_bits());
    assert_eq!(call(-0.0, 2.0).to_bits(), 0.0f64.to_bits());
    assert!(call(f64::NAN, 1.0).is_nan());
    assert_eq!(call(6.0, 3.0), 2.0);
    assert_eq!(call(1.0, 0.0), f64::INFINITY);
    assert_eq!(call(1e-310, 1e-310), 1.0);
}

/// The single-precision JIT gives the hand-written `ZMul` and `ZDiv` bits over the whole
/// grid of special values, including the f32 subnormal 1e-40, which is not zero.
#[test]
fn zmul_and_zdiv_in_single_precision_follow_their_rule_bit_for_bit() {
    use crate::{PlainFnF32, compile_f32};
    let mut dag = Dag::new(1000);
    let (a, b) = (dag.var(0), dag.var(1));
    let (zm, zd) = (dag.zmul(a, b), dag.zdiv(a, b));
    let e = entry(vec![zm, zd]);
    let jit = compile_f32(&[(EntryKind::F, &e)], &dag).expect("compile");
    let f: PlainFnF32 = jit.plain_f32(&EntryKind::F).expect("F entry");
    let vals = [
        f32::NAN,
        0.0,
        -0.0,
        1.0,
        -1.0,
        2.5,
        f32::INFINITY,
        f32::NEG_INFINITY,
        1e-40,
        -1e-40,
        3e38,
    ];
    for &t in &vals {
        for &p in &vals {
            let (xs, ps) = ([t, p], [0.5f32, 0.25]);
            let mut out = [f32::MAX; 2];
            // SAFETY: the entry reads two variables and writes two outputs.
            unsafe { f(xs.as_ptr(), ps.as_ptr(), out.as_mut_ptr()) };
            let want = if t == 0.0 {
                [0.0f32, 0.0]
            } else {
                [t * p, t / p]
            };
            for k in 0..2 {
                let ok =
                    (out[k].is_nan() && want[k].is_nan()) || out[k].to_bits() == want[k].to_bits();
                assert!(
                    ok,
                    "op {k} at ({t:?}, {p:?}): {:?} vs {:?}",
                    out[k], want[k]
                );
            }
        }
    }
}
#[test]
fn tables_survive_dropping_the_dag() {
    let mut dag = Dag::new(100);
    let t = dag.add_table(vec![5.0, -1.0, 1.0, 0.0, 1.0, 4.0, 9.0, 16.0]);
    let bad_short = dag.add_table(vec![5.0, 0.0, 1.0]);
    let bad_empty = dag.add_table(vec![]);
    let bad_n = dag.add_table(vec![1.0, 0.0, 1.0, 0.0]);
    let bad_nan = dag.add_table(vec![f64::NAN, 0.0, 1.0, 0.0, 1.0]);
    let x = dag.var(0);
    let outs = vec![
        dag.table(t, x),
        dag.table_slope(t, x),
        dag.table(bad_short, x),
        dag.table_slope(bad_empty, x),
        dag.table(77, x),
        dag.table(bad_n, x),
        dag.table_slope(bad_nan, x),
    ];
    let e = entry(outs.clone());
    let pts: Vec<f64> = vec![
        -2.0,
        -1.0,
        -0.7,
        0.0,
        0.3,
        0.5,
        1.0,
        1.4,
        f64::NAN,
        f64::INFINITY,
        -0.0,
    ];
    let want: Vec<Vec<f64>> = pts
        .iter()
        .map(|&v| {
            let mut w = vec![0.0; outs.len()];
            eval(&dag, &outs, &[v], &[0.0], &[], &mut w);
            w
        })
        .collect();
    let jit = compile(&[(EntryKind::F, &e)], &dag).expect("compile");
    drop(dag);
    // Overwrite freed memory so a stale pointer would show.
    let junk: Vec<Vec<f64>> = (0..64).map(|_| vec![f64::NAN; 16]).collect();
    let f = jit.plain(&EntryKind::F).expect("fn");
    for (v, w) in pts.iter().zip(&want) {
        let mut got = vec![0.0; outs.len()];
        // SAFETY: lengths match the entry.
        unsafe { f(v, [0.0].as_ptr(), got.as_mut_ptr()) };
        for k in 0..got.len() {
            assert!(
                same(got[k], w[k]),
                "x={v:?} out {k}: {} vs {}",
                got[k],
                w[k]
            );
        }
    }
    drop(junk);
    // Malformed blocks give NaN from both evaluators (outputs 2 and up).
    for w in &want {
        assert!((2..outs.len()).all(|k| w[k].is_nan()), "{w:?}");
    }
}

#[test]
fn empty_and_out_of_range_outputs() {
    let mut dag = Dag::new(100);
    let x = dag.var(0);
    let d = dag.dir(0);
    let k = dag.konst(2.5);
    let e0 = entry(vec![]);
    let e1 = entry(vec![k, x, d, NodeId(9999), x]);
    let jit = compile(&[(EntryKind::Aux, &e0), (EntryKind::F, &e1)], &dag).expect("compile");
    let f0 = jit.plain(&EntryKind::Aux).expect("aux");
    let mut out = [7.0; 2];
    // SAFETY: the empty entry writes nothing.
    unsafe { f0([1.0].as_ptr(), [0.0].as_ptr(), out.as_mut_ptr()) };
    assert_eq!(out, [7.0, 7.0]);
    let f1 = jit.plain(&EntryKind::F).expect("f");
    let mut out = [0.0; 5];
    // SAFETY: lengths match.
    unsafe { f1([4.0].as_ptr(), [0.0].as_ptr(), out.as_mut_ptr()) };
    assert_eq!(out[0], 2.5);
    assert_eq!(out[1], 4.0);
    assert!(out[2].is_nan(), "Dir in a plain entry reads as NaN");
    assert!(out[3].is_nan());
    assert_eq!(out[4], 4.0);
    // Wrong accessor kinds give None.
    assert!(jit.dir(&EntryKind::F).is_none());
    assert!(jit.plain(&EntryKind::JacU).is_none());
    assert!(jit.plain(&EntryKind::Dir(vec![Slot::U])).is_none());
}

#[test]
fn a_frame_over_4096_bytes_runs() {
    // 1500 products stay live until the final sum, so most spill to the stack.
    let mut dag = Dag::new(10_000);
    let x = dag.var(0);
    let prods: Vec<NodeId> = (1..=1500)
        .map(|i| {
            let c = dag.konst(i as f64 + 0.5);
            dag.mul(x, c)
        })
        .collect();
    let mut acc = prods[0];
    for &p in &prods[1..] {
        acc = dag.add(acc, p);
    }
    // Add the products again in reverse so all of them are live late.
    for &p in prods.iter().rev() {
        acc = dag.sub(acc, p);
    }
    let pts: Vec<Vec<f64>> = [0.3, -1.7, 2.0, f64::NAN, 1e200]
        .iter()
        .map(|&v| vec![v])
        .collect();
    module::MAX_FRAME.with(|m| m.set(0));
    check_points(&dag, vec![acc], &pts, "large frame");
    let frame = crate::max_frame();
    assert!(frame > 4096, "frame is only {frame} bytes");
}

#[test]
fn frame_belongs_to_the_compiled_entries() {
    // A big model first, then a small one: the small one's frame must not inherit the big
    // one's, which `max_frame` (a high-water mark per thread) would give.
    let mut big = Dag::new(10_000);
    let x = big.var(0);
    let prods: Vec<NodeId> = (1..=1500)
        .map(|i| {
            let c = big.konst(i as f64 + 0.5);
            big.mul(x, c)
        })
        .collect();
    let mut acc = prods[0];
    for &p in &prods[1..] {
        acc = big.add(acc, p);
    }
    for &p in prods.iter().rev() {
        acc = big.sub(acc, p);
    }
    let e = entry(vec![acc]);
    let large = compile(&[(EntryKind::F, &e)], &big).expect("compile");
    assert!(
        large.frame() > 4096,
        "frame is only {} bytes",
        large.frame()
    );

    let mut small = Dag::new(10);
    let y = small.var(0);
    let two = small.konst(2.0);
    let out = small.mul(y, two);
    let e = entry(vec![out]);
    let tiny = compile(&[(EntryKind::F, &e)], &small).expect("compile");
    assert!(tiny.frame() < 256, "frame is {} bytes", tiny.frame());
    assert!(crate::max_frame() >= large.frame());
}
#[test]
fn a_forced_error_after_module_creation_frees_the_module() {
    let dag = Dag::new(10);
    let before = module::FREED.with(|c| c.get());
    module::FAIL_AFTER_NEW.with(|f| f.set(true));
    let r = compile(&[], &dag);
    module::FAIL_AFTER_NEW.with(|f| f.set(false));
    assert!(r.is_err());
    assert_eq!(module::FREED.with(|c| c.get()), before + 1);
    let ok = compile(&[], &dag).expect("compile");
    drop(ok);
    assert_eq!(module::FREED.with(|c| c.get()), before + 2);
}

fn build_model(src: &str) -> lower::IrModel {
    use pc_ode::{MapLoader, Severity, SourceMap, load};
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    match pc_ir::lower(&l.expanded, &l.info) {
        Ok(m) => m,
        Err(e) => panic!("lower failed: {e:?}"),
    }
}

#[test]
fn model_entries_match_eval() {
    let src = "par a=1.3, b=0.7\ninit x=0.4, y=0.3\n\
        aux s=x*y+sin(a)\n\
        x'=a*sin(x*y)-x^3+exp(-y)/(1+x^2)+max(x,b*y)\n\
        y'=b*x-y+tanh(a*y)+sqrt(1+x*x)+x^20+atan2(y,x)\ndone\n";
    let mut ir = build_model(src);
    let (n, n_p) = (ir.n(), ir.n_p());
    let dir_kinds = [
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::Full, Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::P, Slot::Full]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U, Slot::U, Slot::U]),
    ];
    let mut kinds = vec![
        EntryKind::F,
        EntryKind::Aux,
        EntryKind::JacU,
        EntryKind::JacP,
    ];
    kinds.extend(dir_kinds);
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
    let jit = compile(&pairs, &ir.dag).expect("compile");
    let mut r = Lcg(42);
    for _ in 0..50 {
        let x: Vec<f64> = (0..n).map(|_| r.range(-2.0, 2.0)).collect();
        let p: Vec<f64> = (0..=n_p).map(|_| r.range(0.1, 2.0)).collect();
        for (kind, e) in &pairs {
            let mut want = vec![f64::NAN; e.outputs.len()];
            let mut got = vec![f64::MAX; e.outputs.len()];
            if let EntryKind::Dir(slots) = kind {
                let len: usize = slots.iter().map(|s| s.len(n, n_p)).sum();
                let v: Vec<f64> = (0..len).map(|_| r.range(-1.0, 1.0)).collect();
                eval_entry(&ir.dag, e, &x, &p, &v, &mut want);
                let f: DirFn = jit.dir(kind).expect("dir fn");
                // SAFETY: x has n, p has n_p + 1, v has len and got has n values.
                unsafe { f(x.as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
            } else {
                eval_entry(&ir.dag, e, &x, &p, &[], &mut want);
                let f: PlainFn = jit.plain(kind).expect("plain fn");
                // SAFETY: lengths follow the entry contract.
                unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
            }
            for (k, (a, b)) in got.iter().zip(&want).enumerate() {
                assert!(same(*a, *b), "{kind:?} out {k}: {a:?} vs {b:?}");
            }
        }
    }
}

/// The raw DAG gives -0 for `-(max(x,0)^2)` differentiated at x = 0 (the folds see a static
/// zero, the clamp is active at run time). A derivative entry of the JIT stores `out + 0.0`,
/// so it gives +0, as `eval_entry` does. This also shows that Cranelift keeps the `fadd`. `F`
/// keeps the -0 of its value.
#[test]
fn a_derivative_entry_stores_plus_zero_and_f_keeps_minus_zero() {
    let mut ir = build_model("par a=1\ninit x=0\nx'=-(max(x,0)^2)\ndone\n");
    let kinds = [
        EntryKind::F,
        EntryKind::JacU,
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U]),
    ];
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
    let jit = compile(&pairs, &ir.dag).expect("compile");
    let (x, p) = ([0.0], [1.0, 0.0]);
    let mut raw_minus_zeros = 0;
    for (kind, e) in &pairs {
        let v = vec![1.0; kind_len(kind)];
        let mut raw = [f64::MAX];
        eval(&ir.dag, &e.outputs, &x, &p, &v, &mut raw);
        let mut want = [f64::MAX];
        eval_entry(&ir.dag, e, &x, &p, &v, &mut want);
        let mut got = [f64::MAX];
        if matches!(kind, EntryKind::Dir(_)) {
            let f: DirFn = jit.dir(kind).expect("dir fn");
            // SAFETY: x has 1 value, p has 2, v has one value per slot and got has 1.
            unsafe { f(x.as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
        } else {
            let f: PlainFn = jit.plain(kind).expect("plain fn");
            // SAFETY: lengths follow the entry contract.
            unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
        }
        assert_eq!(got[0].to_bits(), want[0].to_bits(), "{kind:?}");
        if *kind == EntryKind::F {
            assert_eq!(got[0].to_bits(), (-0.0f64).to_bits(), "F");
        } else {
            assert_eq!(got[0].to_bits(), 0.0f64.to_bits(), "{kind:?}");
            if raw[0].to_bits() == (-0.0f64).to_bits() {
                raw_minus_zeros += 1;
            }
        }
    }
    // The raw DAG gives -0 for at least one derivative entry, so the +0 above is the store.
    assert!(raw_minus_zeros >= 1, "the raw DAG gave no -0");
}

/// A clamped factor times a factor that is infinite inside `exp` (so the model value is
/// finite): the product terms of the derivatives are `ZMul`, and the JIT gives the same bits
/// as `eval_entry` on each entry kind, with both operand orders, where the clamp is active.
/// No output is NaN, which is what a plain product of a zero tangent and an infinity gave.
#[test]
fn guarded_product_terms_match_eval_bit_for_bit() {
    let m = "max(a-x-10,0)";
    let cl = "max(1-x,2)";
    let forms = [
        format!("exp(-{cl}*(1/{m}))"),
        format!("exp(-(1/{m})*{cl})"),
        format!("exp({cl}*ln({m}))"),
        format!("exp(ln({m})*{cl})"),
        format!("exp(-{cl}*max(1-y,2)*(1/{m}))"),
    ];
    let kinds = [
        EntryKind::JacU,
        EntryKind::JacP,
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::Full, Slot::U, Slot::U]),
    ];
    let dirs = [
        [1.0, 0.0, -0.5, 0.25, 2.0, 1.0, 0.0],
        [0.0, 1.0, 1.0, 0.0, -1.0, 0.5, 2.0],
    ];
    let points = [([0.0, 0.0], [1.0, 0.0]), ([0.3, 0.2], [1.0, 0.0])];
    let mut zmuls = 0;
    for rhs in &forms {
        let src = format!("par a=1\ninit x=0, y=0\nx'=-x+{rhs}\ny'=-y+x\ndone\n");
        let mut ir = build_model(&src);
        let (n, n_p) = (ir.n(), ir.n_p());
        let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
        let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
        let jit = compile(&pairs, &ir.dag).expect("compile");
        zmuls += (0..ir.dag.len())
            .filter(|&i| matches!(ir.dag.op(NodeId(i as u32)), pc_ir::dag::Op::ZMul(..)))
            .count();
        for (kind, e) in &pairs {
            let len: usize = match kind {
                EntryKind::Dir(slots) => slots.iter().map(|s| s.len(n, n_p)).sum(),
                _ => 0,
            };
            for (x, p) in points {
                for dir in dirs.iter().take(if len == 0 { 1 } else { 2 }) {
                    let v = &dir[..len];
                    let mut want = vec![f64::NAN; e.outputs.len()];
                    eval_entry(&ir.dag, e, &x, &p, v, &mut want);
                    let mut got = vec![f64::MAX; e.outputs.len()];
                    if matches!(kind, EntryKind::Dir(_)) {
                        let f: DirFn = jit.dir(kind).expect("dir fn");
                        // SAFETY: x has n, p has n_p + 1, v has len and got has n values.
                        unsafe { f(x.as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
                    } else {
                        let f: PlainFn = jit.plain(kind).expect("plain fn");
                        // SAFETY: lengths follow the entry contract.
                        unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                    }
                    for (k, (a, b)) in got.iter().zip(&want).enumerate() {
                        assert!(
                            a.to_bits() == b.to_bits(),
                            "{rhs} {kind:?} x={x:?} out {k}: jit {a:?} vs dag {b:?}"
                        );
                        assert!(!a.is_nan(), "{rhs} {kind:?} x={x:?} out {k} is NaN");
                    }
                }
            }
        }
    }
    // The check would pass vacuously on models whose derivatives hold no guard.
    assert!(zmuls > 0, "no derivative holds a ZMul");
}

/// `exp` of a power of `1/m` and `cosh` of `1/m`, where the clamp `m` is 0: the argument is
/// infinite and has a zero tangent at run time. The fallback skips that tangent, so every
/// derivative entry is +0. The JIT gives the fallback's bits and no NaN.
#[test]
fn a_zero_tangent_into_a_call_of_an_infinite_argument_gives_the_fallback_values() {
    use pc_ir::Fallback;
    use pc_ode::{MapLoader, Severity, SourceMap, load};
    let m = "max(a-x-10,0)";
    let forms = [format!("exp(-(1/{m})^2)"), format!("cosh(1/{m})")];
    let kinds = [
        EntryKind::JacU,
        EntryKind::JacP,
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::Full, Slot::U]),
    ];
    let points = [
        ([0.0], [1.0, 0.0]),
        ([0.3], [1.0, 0.0]),
        ([-0.4], [0.5, 0.0]),
    ];
    let dirs = [[1.0, 1.0, 1.0, 1.0], [1.0, 0.0, -0.5, 2.0]];
    let mut compared = 0;
    for rhs in &forms {
        let src = format!("par a=1\ninit x=0\nx'={rhs}\ndone\n");
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        assert!(
            l.diagnostics.iter().all(|d| d.severity != Severity::Error),
            "{:?}",
            l.diagnostics
        );
        let mut ir = lower(&l.expanded, &l.info).expect("lower");
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        let (n, n_p) = (ir.n(), ir.n_p());
        let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
        let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
        let jit = compile(&pairs, &ir.dag).expect("compile");
        for (kind, e) in &pairs {
            let len: usize = match kind {
                EntryKind::Dir(slots) => slots.iter().map(|s| s.len(n, n_p)).sum(),
                _ => 0,
            };
            for (x, p) in points {
                for dir in dirs.iter().take(if len == 0 { 1 } else { 2 }) {
                    let v = &dir[..len];
                    let mut want = vec![f64::NAN; e.outputs.len()];
                    fb.eval(kind, &x, &p, v, &mut want);
                    let mut got = vec![f64::MAX; e.outputs.len()];
                    if matches!(kind, EntryKind::Dir(_)) {
                        let f: DirFn = jit.dir(kind).expect("dir fn");
                        // SAFETY: x has n, p has n_p + 1, v has len and got has one value.
                        unsafe { f(x.as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
                    } else {
                        let f: PlainFn = jit.plain(kind).expect("plain fn");
                        // SAFETY: lengths follow the entry contract.
                        unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                    }
                    for (k, (a, b)) in got.iter().zip(&want).enumerate() {
                        compared += 1;
                        assert_eq!(b.to_bits(), 0.0f64.to_bits(), "fallback {rhs} {kind:?}");
                        assert!(
                            same(*a, *b),
                            "{rhs} {kind:?} x={x:?} out {k}: jit {a:?} vs fallback {b:?}"
                        );
                    }
                }
            }
        }
    }
    // Two forms, eight entries, three points; the direction entries run two directions.
    assert_eq!(compared, 84, "values compared");
}

fn kind_len(kind: &EntryKind) -> usize {
    match kind {
        EntryKind::Dir(slots) => slots.len(),
        _ => 0,
    }
}

/// `x' = besselj(n, x)` and `bessely` with `par n` at the order cap. The JIT matches the DAG
/// `eval` bit for bit at orders 10000 and -10000 (and at the cap minus one), and gives NaN at
/// 10001 and -10001. The x-derivative needs `n + 1` or `n - 1`, so it is NaN at the cap.
#[test]
fn bessel_order_cap_matches_eval() {
    for f in ["besselj", "bessely"] {
        let src = format!("par n=1\ninit x=1\nx'={f}(n,x)\ndone\n");
        let mut ir = build_model(&src);
        let kinds = [EntryKind::F, EntryKind::JacU];
        let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
        let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
        let jit = compile(&pairs, &ir.dag).expect("compile");
        let f_fn: PlainFn = jit.plain(&EntryKind::F).expect("F");
        let ju: PlainFn = jit.plain(&EntryKind::JacU).expect("JacU");
        for n in [9999.0, 10000.0, 10001.0, -10000.0, -10001.0] {
            for x in [9990.0, 10000.0, 12000.0] {
                let p = [n, 0.0];
                let xs = [x];
                let (mut got, mut want) = ([0.0], [0.0]);
                // SAFETY: x has 1 value, p has 2 and out has 1 element.
                unsafe { f_fn(xs.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                eval(&ir.dag, &es[0].outputs, &xs, &p, &[], &mut want);
                assert!(
                    same(got[0], want[0]),
                    "{f} F n={n} x={x}: {got:?} vs {want:?}"
                );
                let capped = n.abs() > 10000.0;
                assert_eq!(got[0].is_nan(), capped, "{f} F n={n} x={x}: {got:?}");
                // SAFETY: as above.
                unsafe { ju(xs.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                eval_entry(&ir.dag, &es[1], &xs, &p, &[], &mut want);
                assert!(
                    same(got[0], want[0]),
                    "{f} JacU n={n} x={x}: {got:?} vs {want:?}"
                );
                // n + 1 or n - 1 is past the cap at n = 10000 and n = -10000.
                assert_eq!(got[0].is_nan(), n.abs() >= 10000.0, "{f} JacU n={n} x={x}");
            }
        }
    }
}

// ---- random expressions ----

#[derive(Clone, Debug)]
enum Ex {
    Var(u32),
    Param(u32),
    Const(f64),
    Neg(Box<Ex>),
    Bin(u8, Box<Ex>, Box<Ex>),
    Un(usize, Box<Ex>),
    Two(usize, Box<Ex>, Box<Ex>),
    Pow(i32, Box<Ex>),
    Cmp(u8, Box<Ex>, Box<Ex>),
    Logic(u8, Box<Ex>, Box<Ex>),
    Not(Box<Ex>),
    Sel(Box<Ex>, Box<Ex>, Box<Ex>),
}

fn ex_strategy() -> impl Strategy<Value = Ex> {
    let consts = prop_oneof![
        Just(0.0),
        Just(-0.0),
        Just(1.0),
        Just(-1.0),
        Just(2.0),
        Just(0.5),
        Just(f64::NAN),
        Just(f64::INFINITY),
        -10.0..10.0f64,
    ];
    let leaf = prop_oneof![
        (0u32..3).prop_map(Ex::Var),
        (0u32..3).prop_map(Ex::Param),
        consts.prop_map(Ex::Const),
    ];
    leaf.prop_recursive(6, 64, 3, |inner| {
        let b = || inner.clone().prop_map(Box::new);
        prop_oneof![
            b().prop_map(Ex::Neg),
            (0u8..4, b(), b()).prop_map(|(o, l, r)| Ex::Bin(o, l, r)),
            (0usize..FN1.len(), b()).prop_map(|(f, a)| Ex::Un(f, a)),
            // Bessel and polygamma stay out of the random pool; their grids are above.
            (0usize..3, b(), b()).prop_map(|(f, l, r)| Ex::Two(f, l, r)),
            (-16i32..=16, b()).prop_map(|(n, a)| Ex::Pow(n, a)),
            (0u8..5, b(), b()).prop_map(|(o, l, r)| Ex::Cmp(o, l, r)),
            (0u8..2, b(), b()).prop_map(|(o, l, r)| Ex::Logic(o, l, r)),
            b().prop_map(Ex::Not),
            (b(), b(), b()).prop_map(|(c, l, r)| Ex::Sel(c, l, r)),
        ]
    })
}

fn build_ex(dag: &mut Dag, e: &Ex) -> NodeId {
    match e {
        Ex::Var(i) => dag.var(*i),
        Ex::Param(j) => dag.param(*j),
        Ex::Const(c) => dag.konst(*c),
        Ex::Neg(a) => {
            let a = build_ex(dag, a);
            dag.neg(a)
        }
        Ex::Bin(o, l, r) => {
            let (l, r) = (build_ex(dag, l), build_ex(dag, r));
            match o {
                0 => dag.add(l, r),
                1 => dag.sub(l, r),
                2 => dag.mul(l, r),
                _ => dag.div(l, r),
            }
        }
        Ex::Un(f, a) => {
            let a = build_ex(dag, a);
            dag.call1(FN1[*f], a)
        }
        Ex::Two(f, l, r) => {
            let (l, r) = (build_ex(dag, l), build_ex(dag, r));
            let f = [Fn2::Min, Fn2::Max, Fn2::Pow][*f % 3];
            dag.call2(f, l, r)
        }
        Ex::Pow(n, a) => {
            let a = build_ex(dag, a);
            dag.powi(a, *n)
        }
        Ex::Cmp(o, l, r) => {
            let (l, r) = (build_ex(dag, l), build_ex(dag, r));
            let c = [Cmp::Lt, Cmp::Le, Cmp::Gt, Cmp::Ge, Cmp::Eq][*o as usize % 5];
            dag.cmp(c, l, r)
        }
        Ex::Logic(o, l, r) => {
            let (l, r) = (build_ex(dag, l), build_ex(dag, r));
            if *o == 0 { dag.and(l, r) } else { dag.or(l, r) }
        }
        Ex::Not(a) => {
            let a = build_ex(dag, a);
            dag.not(a)
        }
        Ex::Sel(c, l, r) => {
            let (c, l, r) = (build_ex(dag, c), build_ex(dag, l), build_ex(dag, r));
            dag.select(c, l, r)
        }
    }
}

fn point() -> impl Strategy<Value = f64> {
    prop_oneof![
        Just(0.0),
        Just(-0.0),
        Just(f64::NAN),
        Just(f64::INFINITY),
        Just(f64::NEG_INFINITY),
        -5.0..5.0f64,
        -1e3..1e3f64,
    ]
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(150))]

    #[test]
    fn random_expressions_match_eval(
        e in ex_strategy(),
        pts in proptest::collection::vec(proptest::collection::vec(point(), 3), 8),
    ) {
        let mut dag = Dag::new(100_000);
        let o = build_ex(&mut dag, &e);
        let en = entry(vec![o]);
        let jit = compile(&[(EntryKind::F, &en)], &dag).expect("compile");
        let f = jit.plain(&EntryKind::F).expect("fn");
        for x in &pts {
            let p = [x[2], x[0], 0.75];
            let mut want = [0.0];
            eval(&dag, &[o], x, &p, &[], &mut want);
            let mut got = [1.0];
            // SAFETY: x has 3, p has 3 and out has 1 element.
            unsafe { f(x.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
            prop_assert!(same(got[0], want[0]), "{:?} at {:?}: jit {:?} vs eval {:?}", e, x, got[0], want[0]);
        }
    }
}

// ---- CompiledModel ----

mod compiled {
    use crate::{CompiledModel, EntryFn, JitError, module};
    use pc_ir::check::{close, scale, ulp};
    use pc_ir::{EntryKind, Fallback, Slot};
    use pc_ode::{MapLoader, Severity, SourceMap, load};

    use super::Lcg;

    fn setup(src: &str) -> (CompiledModel, Fallback) {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        assert!(
            l.diagnostics.iter().all(|d| d.severity != Severity::Error),
            "{:?}",
            l.diagnostics
        );
        let ir = match pc_ir::lower(&l.expanded, &l.info) {
            Ok(m) => m,
            Err(e) => panic!("lower failed: {e:?}"),
        };
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        (CompiledModel::new(ir), fb)
    }

    const SIMPLE: &str = "par a=1.3, b=0.7\ninit x=0.4, y=0.3\naux s=x*y+a\n\
        x'=a*x*y-x^3+b*y^2-x\ny'=x^2*y-y^4+a*b*x\ndone\n";
    /// Nonautonomous with parameters and a trig/exp mix.
    const NONAUTO: &str = "par a=1.3, b=0.7, w=2\ninit x=0.4, y=0.3\naux s=x*y+sin(a*t)\n\
        x'=a*sin(w*t)*x-x^3+b*y^2+exp(-y)/(1+x^2)\ny'=b*cos(t)-y+tanh(a*y)+x*y\ndone\n";
    /// Aux and a lookup table.
    const TABLES: &str = "par a=2, c=0.5\ntable h % 5 -2 2 t^2+sin(t)\ninit x=0.5, y=0.2\n\
        aux s=h(x)+c*y\nx'=-a*x+h(y)+c\ny'=x-y^3+h(x)*c\ndone\n";

    fn ulp_close(a: f64, b: f64) -> bool {
        (a.is_nan() && b.is_nan()) || a == b || (a - b).abs() <= 4.0 * ulp(a.abs().max(b.abs()))
    }

    fn all_kinds() -> Vec<EntryKind> {
        let mut k = vec![
            EntryKind::F,
            EntryKind::Aux,
            EntryKind::JacU,
            EntryKind::JacP,
            EntryKind::Dir(vec![Slot::U]),
            EntryKind::Dir(vec![Slot::U, Slot::U]),
            EntryKind::Dir(vec![Slot::Full, Slot::P]),
            EntryKind::Dir(vec![Slot::U, Slot::P, Slot::Full]),
            EntryKind::Dir(vec![Slot::P, Slot::U, Slot::U, Slot::Full]),
            EntryKind::Dir(vec![Slot::U; 5]),
        ];
        k.shrink_to_fit();
        k
    }

    fn vs_fallback(src: &str, seed: u64) {
        let (mut cm, fb) = setup(src);
        let (n, n_p) = (cm.ir().n(), cm.ir().n_p());
        let mut r = Lcg(seed);
        for _ in 0..8 {
            let x: Vec<f64> = (0..n).map(|_| r.range(-1.5, 1.5)).collect();
            let mut p: Vec<f64> = (0..n_p).map(|_| r.range(0.3, 2.0)).collect();
            p.push(r.range(0.0, 2.0));
            for kind in all_kinds() {
                if matches!(kind, EntryKind::Aux) && cm.ir().aux.is_empty() {
                    continue;
                }
                let len = match &kind {
                    EntryKind::Dir(s) => s.iter().map(|s| s.len(n, n_p)).sum(),
                    _ => 0,
                };
                let v: Vec<f64> = (0..len).map(|_| r.range(-1.0, 1.0)).collect();
                let out_len = cm.ir.entry(&kind).expect("entry").outputs.len();
                let mut got = vec![f64::MAX; out_len];
                let mut want = vec![f64::NAN; out_len];
                cm.call(&kind, &x, &p, &v, &mut got).expect("call");
                fb.eval(&kind, &x, &p, &v, &mut want);
                let s = scale(&want);
                for (k, (a, b)) in got.iter().zip(&want).enumerate() {
                    let ok = if matches!(kind, EntryKind::F) {
                        ulp_close(*a, *b)
                    } else {
                        close(*a, *b, s)
                    };
                    assert!(
                        ok,
                        "{kind:?} out {k} at x={x:?} p={p:?}: jit {a:?} vs fb {b:?}"
                    );
                }
            }
        }
    }

    #[test]
    fn jit_matches_fallback_on_a_simple_model() {
        vs_fallback(SIMPLE, 1);
    }

    #[test]
    fn jit_matches_fallback_on_a_nonautonomous_model() {
        vs_fallback(NONAUTO, 2);
    }

    #[test]
    fn jit_matches_fallback_with_aux_and_tables() {
        vs_fallback(TABLES, 3);
    }

    /// Formals named `argK` bind by name: `f(a,b)` of `f(arg2,arg1)=arg1-arg2` is b - a, and an
    /// undeclared `argK` stays positional next to a declared one.
    const ARG_FORMALS: &str = "par a=5, b=3\ninit x=0.4, y=0.3\n\
        f(arg2,arg1)=arg1-arg2\ng(u,arg3)=u*10+arg3\nh(arg2,v,w)=arg1*100+arg2*10+arg3\n\
        x'=f(a,b)\ny'=g(a,b)+h(1,2,3)\naux s=f(x,y)\ndone\n";

    #[test]
    fn jit_binds_declared_arg_formals_by_name() {
        let (mut cm, fb) = setup(ARG_FORMALS);
        let (x, p) = ([0.4, 0.3], [5.0, 3.0, 0.0]);
        let mut got = [f64::MAX; 2];
        cm.call(&EntryKind::F, &x, &p, &[], &mut got).expect("call");
        // x' = 3 - 5; y' = 5 * 10 + 3 + 113.
        assert_eq!(got, [-2.0, 166.0]);
        let mut want = [f64::NAN; 2];
        fb.eval(&EntryKind::F, &x, &p, &[], &mut want);
        assert_eq!(got, want);
        let mut aux = [f64::MAX];
        cm.call(&EntryKind::Aux, &x, &p, &[], &mut aux)
            .expect("call");
        assert_eq!(aux, [0.3 - 0.4]);
        vs_fallback(ARG_FORMALS, 4);
    }

    /// Models whose clamp is active at every sample point: the argument of the root or the
    /// fractional power is the constant-zero branch of a `max` or `heav`, so its tangent is zero
    /// at run time while the partial of the outer function is infinite at the value 0.
    const CLAMPED: [(&str, &str); 6] = [
        (
            "sqrt of max",
            "par a=1\ninit x=0\nx'=-x+sqrt(max(a-x-10,0))\ndone\n",
        ),
        (
            "fractional power of max",
            "par a=1\ninit x=0\nx'=-x+max(a-x-10,0)^0.5\ndone\n",
        ),
        (
            "sqrt of heav times u",
            "par a=1\ninit x=0\nx'=-x+sqrt(heav(a-x-10)*(a-x-10))\ndone\n",
        ),
        (
            "user function",
            "par a=1\ninit x=0\ng(u)=sqrt(max(u,0))\nx'=-x+g(a-x-10)\ndone\n",
        ),
        (
            "two states and a parameter",
            "par a=1, b=2\ninit x=0, y=0\nx'=-x+sqrt(max(a-x-10,0))\ny'=-y+b*x\ndone\n",
        ),
        (
            "asin at the end of its domain",
            "par a=1\ninit x=0\nx'=-x+asin(1-max(a-x-10,0))\ndone\n",
        ),
    ];

    #[test]
    fn jit_matches_fallback_where_a_clamp_makes_the_tangent_zero() {
        for (seed, (what, src)) in CLAMPED.iter().enumerate() {
            eprintln!("model: {what}");
            vs_fallback(src, 100 + seed as u64);
        }
    }

    #[test]
    fn the_jacobian_at_a_clamp_is_finite_and_exact() {
        let (mut cm, _) = setup(CLAMPED[0].1);
        let mut out = [f64::NAN];
        cm.call(&EntryKind::JacU, &[0.0], &[1.0, 0.0], &[], &mut out)
            .expect("JacU");
        assert_eq!(out[0].to_bits(), (-1.0f64).to_bits(), "{out:?}");
        cm.call(&EntryKind::JacP, &[0.0], &[1.0, 0.0], &[], &mut out)
            .expect("JacP");
        assert_eq!(out[0].to_bits(), 0.0f64.to_bits(), "{out:?}");
    }

    #[test]
    fn the_second_request_returns_the_same_pointer() {
        let (mut cm, _) = setup(SIMPLE);
        let a = cm.entry(&EntryKind::F).expect("F");
        let sets = cm.sets.len();
        let b = cm.entry(&EntryKind::F).expect("F again");
        assert_eq!(a, b);
        assert!(matches!(a, EntryFn::Plain(_)));
        assert_eq!(cm.sets.len(), sets, "no recompilation");
        let d = EntryKind::Dir(vec![Slot::U, Slot::P]);
        let c = cm.entry(&d).expect("Dir");
        assert!(matches!(c, EntryFn::Dir(_)));
        assert_eq!(c, cm.entry(&d).expect("Dir again"));
    }

    #[test]
    fn many_kinds_get_distinct_functions() {
        let (mut cm, _) = setup(SIMPLE);
        let kinds = all_kinds();
        let mut fns = Vec::new();
        for k in &kinds {
            fns.push(cm.entry(k).expect("entry"));
        }
        assert_eq!(cm.sets.len(), kinds.len());
        for i in 0..fns.len() {
            for j in i + 1..fns.len() {
                assert_ne!(fns[i], fns[j], "{:?} vs {:?}", kinds[i], kinds[j]);
            }
        }
        for (k, f) in kinds.iter().zip(&fns) {
            assert_eq!(*f, cm.entry(k).expect("again"));
        }
    }

    #[test]
    fn the_plain_kinds_keep_their_own_function_in_any_request_order() {
        let (x, p) = ([0.4, 0.3], [1.3, 0.7, 0.0]);
        let plain = [
            (EntryKind::F, 2),
            (EntryKind::Aux, 1),
            (EntryKind::JacU, 4),
            (EntryKind::JacP, 4),
        ];
        let run = |cm: &mut CompiledModel, order: &[usize]| {
            let mut got = vec![Vec::new(); plain.len()];
            for &i in order {
                let mut out = vec![0.0; plain[i].1];
                cm.call(&plain[i].0, &x, &p, &[], &mut out).expect("call");
                got[i] = out.iter().map(|v| v.to_bits()).collect::<Vec<_>>();
            }
            got
        };
        let (mut a, _) = setup(SIMPLE);
        let (mut b, _) = setup(SIMPLE);
        let forward = run(&mut a, &[0, 1, 2, 3]);
        let backward = run(&mut b, &[3, 2, 1, 0]);
        assert_eq!(forward, backward);
        // A repeat after all four are cached gives the same bits again.
        assert_eq!(run(&mut b, &[2, 0, 3, 1]), forward);
        assert_eq!(b.sets.len(), 4);
    }

    #[test]
    fn dropping_the_model_frees_every_module() {
        let before = module::FREED.with(|c| c.get());
        let (mut cm, _) = setup(SIMPLE);
        let kinds = all_kinds();
        for k in &kinds {
            cm.entry(k).expect("entry");
        }
        assert_eq!(module::FREED.with(|c| c.get()), before);
        drop(cm);
        assert_eq!(module::FREED.with(|c| c.get()), before + kinds.len());
    }

    #[test]
    fn a_failed_compile_keeps_the_cache() {
        let (mut cm, _) = setup(SIMPLE);
        let f = cm.entry(&EntryKind::F).expect("F");
        let before = module::FREED.with(|c| c.get());
        module::FAIL_AFTER_NEW.with(|x| x.set(true));
        let r = cm.entry(&EntryKind::JacU);
        module::FAIL_AFTER_NEW.with(|x| x.set(false));
        assert!(matches!(r, Err(JitError::Cranelift(_))));
        assert_eq!(module::FREED.with(|c| c.get()), before + 1);
        assert_eq!(cm.entry(&EntryKind::F).expect("F"), f);
        assert_eq!(cm.sets.len(), 1);
        // The failed kind compiles later, and the old function still works.
        cm.entry(&EntryKind::JacU).expect("retry");
        let mut out = [0.0; 2];
        cm.call(&EntryKind::F, &[0.4, 0.3], &[1.3, 0.7, 0.0], &[], &mut out)
            .expect("call");
        assert!(out.iter().all(|v| v.is_finite()));
    }

    #[test]
    fn an_ir_error_is_reported_and_leaves_the_cache() {
        let (mut cm, _) = setup(SIMPLE);
        cm.entry(&EntryKind::F).expect("F");
        let r = cm.entry(&EntryKind::Dir(vec![]));
        assert!(matches!(r, Err(JitError::Ir(_))), "{r:?}");
        assert_eq!(cm.sets.len(), 1);
    }

    #[test]
    fn call_checks_every_length() {
        let (mut cm, _) = setup(SIMPLE);
        let (x, p) = ([0.4, 0.3], [1.3, 0.7, 0.0]);
        let mut out = [0.0; 2];
        let bad = |r: Result<(), JitError>, name: &str, msg: &str| match r {
            Err(JitError::BadLength(m)) => {
                assert!(m.starts_with(name) && m.contains(msg), "{m}");
            }
            other => panic!("expected BadLength({name}), got {other:?}"),
        };
        let f = EntryKind::F;
        bad(
            cm.call(&f, &x[..1], &p, &[], &mut out),
            "x",
            "has 1 values, expected 2",
        );
        bad(
            cm.call(&f, &x, &p[..2], &[], &mut out),
            "p",
            "has 2 values, expected 3",
        );
        bad(
            cm.call(&f, &x, &p, &[1.0], &mut out),
            "v",
            "has 1 values, expected 0",
        );
        bad(
            cm.call(&f, &x, &p, &[], &mut out[..1]),
            "out",
            "has 1 values, expected 2",
        );
        // Dir [U, P] needs v of 2 + 2 = 4.
        let d = EntryKind::Dir(vec![Slot::U, Slot::P]);
        bad(
            cm.call(&d, &x, &p, &[0.0; 3], &mut out),
            "v",
            "has 3 values, expected 4",
        );
        bad(
            cm.call(&d, &x, &p, &[], &mut out),
            "v",
            "has 0 values, expected 4",
        );
        bad(
            cm.call(&d, &x, &p, &[0.0; 4], &mut out[..0]),
            "out",
            "has 0 values, expected 2",
        );
        cm.call(&d, &x, &p, &[0.0; 4], &mut out)
            .expect("Dir happy path");
        assert_eq!(out, [0.0, 0.0]);
        cm.call(&f, &x, &p, &[], &mut out).expect("F happy path");
        assert!(out[0] != 0.0 || out[1] != 0.0);
    }
}

#[test]
fn bessel_derivative_with_truncated_orders_matches_eval_and_finite_differences() {
    let src = "par a=0.5\nx'=besselj(a,x)+bessely(-1.5,x+3)+besselj(0.9,x)\ndone\n";
    let mut ir = build_model(src);
    let kinds = [
        EntryKind::F,
        EntryKind::JacU,
        EntryKind::Dir(vec![Slot::U, Slot::U]),
    ];
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let pairs: Vec<(EntryKind, &Entry)> = kinds.iter().cloned().zip(es.iter()).collect();
    let jit = compile(&pairs, &ir.dag).expect("compile");
    let f: PlainFn = jit.plain(&EntryKind::F).expect("F");
    let ju: PlainFn = jit.plain(&EntryKind::JacU).expect("JacU");
    let d2: DirFn = jit.dir(&kinds[2]).expect("Dir");
    for a in [0.5, -0.5, 0.9, -0.9, 1.5, -1.5, 2.0, 0.0] {
        for x in [0.7, 1.3, 2.9] {
            let p = [a, 0.0];
            let (mut got, mut want) = ([0.0], [0.0]);
            // SAFETY: x has 1 value, p has 2 and out has 1.
            unsafe { ju([x].as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
            eval_entry(&ir.dag, &es[1], &[x], &p, &[], &mut want);
            assert!(
                same(got[0], want[0]),
                "JacU a={a} x={x}: {got:?} vs {want:?}"
            );
            let h = 1e-5;
            let at = |x: f64| {
                let mut o = [0.0];
                // SAFETY: as above.
                unsafe { f([x].as_ptr(), p.as_ptr(), o.as_mut_ptr()) };
                o[0]
            };
            let fd = (at(x + h) - at(x - h)) / (2.0 * h);
            assert!(
                (got[0] - fd).abs() <= 1e-7 * fd.abs().max(1.0),
                "JacU a={a} x={x}: jit {} vs fd {fd}",
                got[0]
            );
            let v = [1.0, 1.0];
            // SAFETY: v has the packed length of two U slots.
            unsafe { d2([x].as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
            eval_entry(&ir.dag, &es[2], &[x], &p, &v, &mut want);
            assert!(
                same(got[0], want[0]),
                "Dir a={a} x={x}: {got:?} vs {want:?}"
            );
        }
    }
}

/// The call helper: what it counts, how it fails and what it leaves for the caller.
mod call_helper {
    use crate::{CompiledModel, JitError, module};
    use pc_ir::EntryKind;
    use pc_ir::machine::EvalError;
    use pc_ode::{MapLoader, SourceMap, load};

    fn model(src: &str) -> CompiledModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        CompiledModel::new(pc_ir::lower(&l.expanded, &l.info).expect("lowers"))
    }

    const SUM: &str = "par k=3\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\nx'=sum(k)\ndone\n";
    /// The call sits in one arm only; the other arm is a constant.
    const GUARDED: &str =
        "par k=3\nf(n)=if(n<1)then(0)else(n+f(n-1))\nx'=if(k<0)then(5)else(f(k))\ndone\n";

    fn run_f(m: &mut CompiledModel, k: f64) -> Result<f64, JitError> {
        let mut out = [f64::NAN];
        m.call(&EntryKind::F, &[0.0], &[k, 0.0], &[], &mut out)?;
        Ok(out[0])
    }

    #[test]
    fn one_call_in_the_entry_is_one_helper_call() {
        let mut m = model(SUM);
        module::HELPER_CALLS.with(|c| c.set(0));
        assert_eq!(run_f(&mut m, 10.0).unwrap(), 55.0);
        assert_eq!(module::HELPER_CALLS.with(|c| c.get()), 1);
    }

    #[test]
    fn the_untaken_arm_makes_no_helper_call() {
        let mut m = model(GUARDED);
        module::HELPER_CALLS.with(|c| c.set(0));
        assert_eq!(run_f(&mut m, -1.0).unwrap(), 5.0);
        assert_eq!(module::HELPER_CALLS.with(|c| c.get()), 0);
        assert_eq!(run_f(&mut m, 4.0).unwrap(), 10.0);
        assert_eq!(module::HELPER_CALLS.with(|c| c.get()), 1);
    }

    #[test]
    fn a_panic_in_the_helper_is_an_error_not_an_abort() {
        let mut m = model(SUM);
        module::PANIC_IN_HELPER.with(|f| f.set(true));
        match run_f(&mut m, 5.0) {
            Err(JitError::Eval(EvalError::Malformed(t))) => {
                assert!(t.contains("panic") && t.contains("forced"), "{t}")
            }
            other => panic!("{other:?}"),
        }
        // The hook fired once; the next call runs and the flag is clear.
        assert_eq!(run_f(&mut m, 5.0).unwrap(), 15.0);
    }

    #[test]
    fn an_error_does_not_leak_into_the_next_call_or_the_next_model() {
        let mut a = model(SUM);
        assert!(matches!(
            run_f(&mut a, 1_000_000.0),
            Err(JitError::Eval(EvalError::Depth { .. }))
        ));
        let mut b = model(SUM);
        assert_eq!(run_f(&mut b, 4.0).unwrap(), 10.0);
        assert_eq!(run_f(&mut a, 4.0).unwrap(), 10.0);
    }

    #[test]
    fn a_model_without_calls_neither_sets_nor_reads_the_flag() {
        let mut m = model("par a=1\nx'=a*x\ndone\n");
        let mut out = [f64::NAN];
        m.call(&EntryKind::F, &[2.0], &[3.0, 0.0], &[], &mut out)
            .unwrap();
        assert_eq!(out[0], 6.0);
        assert!(module::take_call_error().is_none());
    }

    /// A formal in the main scope of an entry has no value. The machine calls it malformed, and
    /// the JIT must say so too and not put a NaN in the code.
    #[test]
    fn a_formal_in_an_entry_is_an_error_not_a_nan() {
        use crate::{Dims, compile_with_calls};
        use pc_ir::Entry;
        use pc_ir::dag::Dag;
        let mut dag = Dag::new(1000);
        let u = dag.add_unit("g", 1, 1);
        let a = dag.arg(0);
        let one = dag.konst(1.0);
        let body = dag.add(a, one);
        assert!(dag.set_body(u, &[body]));
        let two = dag.konst(2.0);
        let c = dag.call(u, &[two]);
        // The stray formal sits next to a live call, so the entry takes the call lowering.
        let stray = dag.arg(0);
        let out = dag.add(stray, c);
        let entry = Entry {
            kind: EntryKind::F,
            outputs: vec![out],
        };
        let dims = Dims { n: 1, n_p: 0 };
        match compile_with_calls(&[(EntryKind::F, &entry)], &dag, dims) {
            Err(JitError::Eval(EvalError::Malformed(t))) => assert!(t.contains("formal"), "{t}"),
            Err(e) => panic!("{e}"),
            Ok(_) => panic!("compiled a formal outside a body"),
        }
        // The same DAG without the stray formal compiles.
        let entry = Entry {
            kind: EntryKind::F,
            outputs: vec![c],
        };
        assert!(compile_with_calls(&[(EntryKind::F, &entry)], &dag, dims).is_ok());
    }
}

/// Entries that models of one lowered model share through an [`crate::EntryCache`]: each kind
/// is compiled once, a hit has the bits of a compile of its own, the code outlives whoever
/// compiled it, and nothing that a call leaves behind crosses threads.
mod shared_cache {
    use crate::{CompiledModel, EntryCache, JitError, module};
    use pc_ir::machine::EvalError;
    use pc_ir::{EntryKind, IrModel, Slot, lower};
    use pc_ode::{MapLoader, SourceMap, load};
    use std::sync::{Arc, Barrier};

    fn ir(src: &str) -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        lower(&l.expanded, &l.info).expect("lowers")
    }

    const SIMPLE: &str = "par a=1.3, b=0.7\ninit x=0.4, y=0.3\naux s=x*y+a\n\
        x'=a*x*y-x^3+b*y^2-x\ny'=x^2*y-y^4+a*b*x\ndone\n";
    const SUM: &str = "par k=3\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\nx'=sum(k)\ndone\n";

    fn kinds() -> Vec<EntryKind> {
        vec![
            EntryKind::F,
            EntryKind::Aux,
            EntryKind::JacU,
            EntryKind::JacP,
            EntryKind::Dir(vec![Slot::U]),
            EntryKind::Dir(vec![Slot::U, Slot::U]),
            EntryKind::Dir(vec![Slot::Full, Slot::P]),
            EntryKind::Dir(vec![Slot::U, Slot::P, Slot::Full]),
        ]
    }

    /// Output length and `v` length of a kind of the SIMPLE model (n = 2, n_p = 2, n_aux = 1).
    fn lens(kind: &EntryKind) -> (usize, usize) {
        match kind {
            EntryKind::F => (2, 0),
            EntryKind::Aux => (1, 0),
            EntryKind::JacU => (4, 0),
            EntryKind::JacP => (4, 0),
            EntryKind::Dir(s) => (2, s.iter().map(|s| s.len(2, 2)).sum()),
        }
    }

    /// The bits of `kind` at a fixed point.
    fn bits(cm: &mut CompiledModel, kind: &EntryKind) -> Vec<u64> {
        let (out_len, v_len) = lens(kind);
        let v: Vec<f64> = (0..v_len).map(|i| 0.25 + 0.5 * i as f64).collect();
        let mut out = vec![f64::NAN; out_len];
        cm.call(kind, &[0.4, 0.3], &[1.3, 0.7, 0.0], &v, &mut out)
            .expect("call");
        out.iter().map(|x| x.to_bits()).collect()
    }

    fn fresh_bits(kind: &EntryKind) -> Vec<u64> {
        bits(&mut CompiledModel::new(ir(SIMPLE)), kind)
    }

    #[test]
    fn each_kind_compiles_once_for_every_model_of_a_cache() {
        let cache = Arc::new(EntryCache::new());
        let base = ir(SIMPLE);
        for round in 0..3 {
            let mut cm = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
            for k in kinds() {
                cm.entry(&k).expect("entry");
            }
            assert_eq!(cache.compiles(), kinds().len(), "round {round}");
            assert_eq!(cache.len(), kinds().len());
        }
    }

    #[test]
    fn a_hit_has_the_bits_of_a_compile_of_its_own_in_any_request_order() {
        let ks = kinds();
        let want: Vec<Vec<u64>> = ks.iter().map(fresh_bits).collect();
        let cache = Arc::new(EntryCache::new());
        let base = ir(SIMPLE);
        let n = ks.len();
        let forward: Vec<usize> = (0..n).collect();
        let backward: Vec<usize> = (0..n).rev().collect();
        let rotated: Vec<usize> = (0..n).map(|i| (i + n / 2) % n).collect();
        // The first model fills the cache in one order, the next ones read it in others.
        for order in [&forward, &backward, &rotated, &forward] {
            let mut cm = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
            for &i in order {
                assert_eq!(bits(&mut cm, &ks[i]), want[i], "{:?}", ks[i]);
            }
        }
        // A cache that was filled in the opposite order gives the same bits.
        let other = Arc::new(EntryCache::new());
        let mut cm = CompiledModel::with_cache(base.clone(), Arc::clone(&other));
        for &i in &backward {
            bits(&mut cm, &ks[i]);
        }
        let mut cm = CompiledModel::with_cache(base, other);
        for &i in &forward {
            assert_eq!(bits(&mut cm, &ks[i]), want[i], "{:?}", ks[i]);
        }
    }

    #[test]
    fn the_code_outlives_the_model_that_compiled_it_and_the_cache() {
        let cache = Arc::new(EntryCache::new());
        let base = ir(SIMPLE);
        let freed = module::FREED.with(|c| c.get());
        let mut a = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
        for k in kinds() {
            a.entry(&k).expect("entry");
        }
        let mut b = CompiledModel::with_cache(base, Arc::clone(&cache));
        let ks = kinds();
        let want: Vec<Vec<u64>> = ks.iter().map(|k| bits(&mut b, k)).collect();
        drop(a);
        drop(cache);
        // The model that compiled it and the cache are gone; `b` still holds the code.
        assert_eq!(module::FREED.with(|c| c.get()), freed);
        for (k, w) in ks.iter().zip(&want) {
            assert_eq!(&bits(&mut b, k), w);
        }
        drop(b);
        assert_eq!(module::FREED.with(|c| c.get()), freed + ks.len());
    }

    #[test]
    fn a_failed_compile_caches_nothing_and_the_next_request_compiles() {
        let cache = Arc::new(EntryCache::new());
        let mut cm = CompiledModel::with_cache(ir(SIMPLE), Arc::clone(&cache));
        module::FAIL_AFTER_NEW.with(|x| x.set(true));
        let r = cm.entry(&EntryKind::F);
        module::FAIL_AFTER_NEW.with(|x| x.set(false));
        assert!(matches!(r, Err(JitError::Cranelift(_))));
        assert_eq!((cache.len(), cache.compiles()), (0, 0));
        cm.entry(&EntryKind::F).expect("retry");
        assert_eq!((cache.len(), cache.compiles()), (1, 1));
        // An error of the IR is not cached either.
        assert!(matches!(
            cm.entry(&EntryKind::Dir(vec![])),
            Err(JitError::Ir(_))
        ));
        assert_eq!((cache.len(), cache.compiles()), (1, 1));
    }

    #[test]
    fn a_cache_keeps_a_bounded_number_of_entries() {
        let slots = [Slot::U, Slot::P, Slot::Full];
        let mut many = Vec::new();
        for &a in &slots {
            many.push(EntryKind::Dir(vec![a]));
            for &b in &slots {
                many.push(EntryKind::Dir(vec![a, b]));
                for &c in &slots {
                    many.push(EntryKind::Dir(vec![a, b, c]));
                }
            }
        }
        assert!(many.len() > crate::MAX_CACHED);
        let cache = Arc::new(EntryCache::new());
        let base = ir(SIMPLE);
        let mut a = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
        let want: Vec<Vec<u64>> = many.iter().map(|k| bits(&mut a, k)).collect();
        assert_eq!(cache.len(), crate::MAX_CACHED);
        assert_eq!(cache.compiles(), many.len());
        // The kinds that did not fit compile again for the next model; the others hit.
        let mut b = CompiledModel::with_cache(base, Arc::clone(&cache));
        for (k, w) in many.iter().zip(&want) {
            assert_eq!(&bits(&mut b, k), w, "{k:?}");
        }
        assert_eq!(
            cache.compiles(),
            many.len() + (many.len() - crate::MAX_CACHED)
        );
        assert_eq!(cache.len(), crate::MAX_CACHED);
    }

    #[test]
    fn a_hit_counts_in_the_frame_mark_of_the_thread_that_reads_it() {
        // Many products stay live to the end, so the entry spills to a frame of some size.
        let mut base = ir("init x=0.3\nx'=x\ndone\n");
        let x = base.dag.var(0);
        let prods: Vec<_> = (1..=1500)
            .map(|i| {
                let c = base.dag.konst(f64::from(i) + 0.5);
                base.dag.mul(x, c)
            })
            .collect();
        let mut acc = prods[0];
        for &p in &prods[1..] {
            acc = base.dag.add(acc, p);
        }
        for &p in prods.iter().rev() {
            acc = base.dag.sub(acc, p);
        }
        base.f[0] = acc;
        let cache = Arc::new(EntryCache::new());
        let mut a = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
        let ks = vec![EntryKind::F];
        for k in &ks {
            a.entry(k).expect("entry");
        }
        // On a fresh thread the mark starts at 0. After the same requests it is what a
        // compile on that thread would have left, whether the thread compiled or hit.
        let own = {
            let base = base.clone();
            let ks = ks.clone();
            std::thread::spawn(move || {
                let mut cm = CompiledModel::new(base);
                for k in &ks {
                    cm.entry(k).expect("entry");
                }
                crate::max_frame()
            })
            .join()
            .unwrap()
        };
        let hit = std::thread::spawn(move || {
            assert_eq!(crate::max_frame(), 0);
            let mut cm = CompiledModel::with_cache(base, cache);
            for k in &ks {
                cm.entry(k).expect("entry");
            }
            crate::max_frame()
        })
        .join()
        .unwrap();
        assert!(own > 0);
        assert_eq!(hit, own);
    }

    #[test]
    fn models_on_many_threads_share_one_compile_and_agree() {
        let ks = kinds();
        let want: Vec<Vec<u64>> = ks.iter().map(fresh_bits).collect();
        let cache = Arc::new(EntryCache::new());
        let base = ir(SIMPLE);
        let start = Arc::new(Barrier::new(8));
        let workers: Vec<_> = (0..8)
            .map(|t| {
                let (cache, base, start) = (Arc::clone(&cache), base.clone(), Arc::clone(&start));
                let (ks, want) = (ks.clone(), want.clone());
                std::thread::spawn(move || {
                    start.wait();
                    for round in 0..40 {
                        let mut cm = CompiledModel::with_cache(base.clone(), Arc::clone(&cache));
                        // Each thread walks the kinds from its own offset.
                        for j in 0..ks.len() {
                            let i = (j + t + round) % ks.len();
                            assert_eq!(bits(&mut cm, &ks[i]), want[i], "{:?}", ks[i]);
                        }
                    }
                })
            })
            .collect();
        for w in workers {
            w.join().unwrap();
        }
        assert_eq!(cache.compiles(), ks.len());
    }

    fn run_f(m: &mut CompiledModel, k: f64) -> Result<f64, JitError> {
        let mut out = [f64::NAN];
        m.call(&EntryKind::F, &[0.0], &[k, 0.0], &[], &mut out)?;
        Ok(out[0])
    }

    #[test]
    fn a_call_error_stays_on_the_thread_that_met_it() {
        let cache = Arc::new(EntryCache::new());
        let base = ir(SUM);
        let start = Arc::new(Barrier::new(2));
        let over = Arc::new(std::sync::atomic::AtomicBool::new(false));
        // One thread runs into the cap on active calls on every call (a few calls, since each
        // one recurses a million deep), the other never does and keeps calling until the first
        // is done, on the same compiled code.
        let bad = {
            let (cache, base, start, over) = (
                Arc::clone(&cache),
                base.clone(),
                Arc::clone(&start),
                Arc::clone(&over),
            );
            std::thread::spawn(move || {
                let mut cm = CompiledModel::with_cache(base, cache);
                start.wait();
                for _ in 0..4 {
                    match run_f(&mut cm, 1_000_000.0) {
                        Err(JitError::Eval(EvalError::Depth { .. })) => {}
                        other => panic!("bad thread: {other:?}"),
                    }
                }
                over.store(true, std::sync::atomic::Ordering::Release);
            })
        };
        let good = {
            let (cache, base, start, over) = (Arc::clone(&cache), base, start, over);
            std::thread::spawn(move || {
                let mut cm = CompiledModel::with_cache(base, cache);
                start.wait();
                let mut calls = 0;
                while calls < 300 || !over.load(std::sync::atomic::Ordering::Acquire) {
                    assert_eq!(run_f(&mut cm, 4.0).unwrap(), 10.0);
                    calls += 1;
                }
            })
        };
        bad.join().unwrap();
        good.join().unwrap();
        assert_eq!(cache.compiles(), 1);
    }

    #[test]
    fn the_shared_types_are_send_and_sync() {
        fn both<T: Send + Sync>() {}
        both::<EntryCache>();
    }
}

/// A recursive `halve` and `levels` `if`s in a row, each with both arms reading the one
/// before it.
fn if_ladder(levels: usize) -> String {
    let mut s = String::from("halve(z,c)=if(z>1.5)then(halve(z/2,c+1))else(c)\npar a=2\n");
    s.push_str("s0=halve(u+4,0)\n");
    for i in 1..=levels {
        let j = i - 1;
        s.push_str(&format!("s{i}=if(u>{i})then(s{j}+1)else(s{j})\n"));
    }
    s.push_str(&format!("u'=s{levels}-a*u\ndone\n"));
    s
}

/// The machine code of `F` and `JacU` of the ladder, in bytes.
fn ladder_code(levels: usize) -> u32 {
    use pc_ode::{MapLoader, SourceMap, load};
    let mut map = SourceMap::new();
    let top = map.add("t.ode", if_ladder(levels));
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = lower(&l.expanded, &l.info).expect("lower");
    let entries: Vec<(EntryKind, Entry)> = [EntryKind::F, EntryKind::JacU]
        .into_iter()
        .map(|k| (k.clone(), m.entry(&k).expect("entry")))
        .collect();
    let refs: Vec<(EntryKind, &Entry)> = entries.iter().map(|(k, e)| (k.clone(), e)).collect();
    let dims = crate::Dims {
        n: m.n(),
        n_p: m.n_p(),
    };
    crate::compile_as(&refs, &m.dag, crate::Float::F64, Some(dims))
        .expect("compile")
        .code_size()
}

/// Each `if` of the ladder needs the one before it on both arms, so its code is shared and
/// the size grows with the number of levels, not with 2 to that number.
#[test]
fn chained_ifs_of_a_recursive_model_compile_to_linear_code() {
    let (short, long) = (ladder_code(7), ladder_code(14));
    assert!(long < 3 * short, "{short} bytes at 7 levels, {long} at 14");
}

/// A model keeps each directional kind that it has compiled and finds it again by its slots,
/// among kinds that differ in one slot, in the order of the slots or in their number.
#[test]
fn a_model_finds_each_directional_entry_again() {
    let src = "par a=1.5\ninit x=0, y=0\nx'=a*x*y+sin(y)\ny'=x*x-a*y\ndone\n";
    let mut ir = build_model(src);
    let (n, n_p) = (ir.n(), ir.n_p());
    let mut kinds = Vec::new();
    for first in [Slot::U, Slot::P, Slot::Full] {
        kinds.push(EntryKind::Dir(vec![first]));
        for second in [Slot::U, Slot::P, Slot::Full] {
            kinds.push(EntryKind::Dir(vec![first, second]));
        }
    }
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let mut model = crate::CompiledModel::new(build_model(src));
    let first: Vec<crate::EntryFn> = kinds
        .iter()
        .map(|k| model.entry(k).expect("compile"))
        .collect();
    for (i, a) in first.iter().enumerate() {
        for b in &first[i + 1..] {
            assert_ne!(a, b);
        }
    }
    let (x, p) = ([0.3, -1.2], [1.5, 0.0]);
    // Last to first, so that the order of the search is not the order of the requests.
    for ((kind, e), f) in kinds.iter().zip(&es).zip(&first).rev() {
        assert_eq!(model.entry(kind).expect("kept"), *f, "{kind:?}");
        let EntryKind::Dir(slots) = kind else {
            unreachable!("only directional kinds were listed");
        };
        let len: usize = slots.iter().map(|s| s.len(n, n_p)).sum();
        let v: Vec<f64> = (0..len).map(|i| 0.25 * i as f64 - 1.0).collect();
        let mut want = vec![f64::NAN; n];
        eval_entry(&ir.dag, e, &x, &p, &v, &mut want);
        let mut got = vec![f64::NAN; n];
        model.call(kind, &x, &p, &v, &mut got).expect("call");
        assert_eq!(bits_list(&got), bits_list(&want), "{kind:?}");
    }
}
