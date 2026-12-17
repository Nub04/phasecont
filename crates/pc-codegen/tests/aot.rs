//! The AOT C text is compiled with gcc, loaded, and compared bit for bit with the JIT.

mod common;

use common::{FLAGS, build_model, compile_c, compilers, gcc_version, record_compiler, ulp_dist};
use libloading::Symbol;
use pc_codegen::emit_c;
use pc_ir::dag::{Dag, Fn1, Fn2, NodeId};
use pc_ir::eval::{eval, eval_entry};
use pc_ir::math::{MATH, MathTable};
use pc_ir::{Entry, EntryKind, IrModel, Slot};
use pc_jit::CompiledModel;

const EDGES: [f64; 13] = [
    0.0,
    -0.0,
    0.5,
    -1.3,
    2.0,
    1e-3,
    7.25,
    f64::NAN,
    -2.5,
    f64::INFINITY,
    f64::NEG_INFINITY,
    1e300,
    5e-324,
];

fn edge(k: usize) -> f64 {
    EDGES[k % EDGES.len()]
}

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
}

fn kinds_for() -> Vec<(String, EntryKind)> {
    use Slot::{Full, P, U};
    vec![
        ("f".into(), EntryKind::F),
        ("aux".into(), EntryKind::Aux),
        ("jac_u".into(), EntryKind::JacU),
        ("jac_p".into(), EntryKind::JacP),
        ("d_u".into(), EntryKind::Dir(vec![U])),
        ("d_uu".into(), EntryKind::Dir(vec![U, U])),
        ("d_fp".into(), EntryKind::Dir(vec![Full, P])),
        ("d_upf".into(), EntryKind::Dir(vec![U, P, Full])),
        ("d_uuuu".into(), EntryKind::Dir(vec![U, U, U, U])),
    ]
}

/// Compares every entry of `src` between the AOT library and the JIT. Returns the
/// maximum ulp distance seen.
fn compare_model(cc: &str, tag: &str, src: &str) -> u64 {
    // Lowering is deterministic, so a second model gives the same node ids as the one
    // whose entries feed the emitter.
    let mut ir = build_model(src);
    let mut jit = CompiledModel::new(build_model(src));
    let (n, n_p) = (ir.n(), ir.n_p());
    let kinds = kinds_for();
    let entries: Vec<Entry> = kinds
        .iter()
        .map(|(_, k)| ir.entry(k).expect("entry"))
        .collect();
    let pairs: Vec<(String, &Entry)> = kinds
        .iter()
        .map(|(nm, _)| nm.clone())
        .zip(entries.iter())
        .collect();
    let c = emit_c(&ir, &pairs).expect("emit");
    let aot = compile_c(cc, tag, &c);
    let mut rng = Lcg(7);
    let mut max_ulp = 0u64;
    let mut finite = 0usize;
    for pt in 0..24usize {
        let x: Vec<f64> = (0..n)
            .map(|i| {
                if pt < 12 {
                    edge(pt + i)
                } else {
                    rng.next() * 6.0 - 3.0
                }
            })
            .collect();
        let p: Vec<f64> = (0..=n_p)
            .map(|j| {
                if pt < 12 {
                    edge(pt * 3 + j + 1)
                } else {
                    rng.next() * 3.0 + 0.1
                }
            })
            .collect();
        for (name, kind) in &kinds {
            let len = entries
                .iter()
                .zip(&kinds)
                .find(|(_, (nm, _))| nm == name)
                .map(|(e, _)| e.outputs.len())
                .unwrap_or(0);
            let v: Vec<f64> = match kind {
                EntryKind::Dir(slots) => {
                    let total: usize = slots.iter().map(|s| s.len(n, n_p)).sum();
                    (0..total)
                        .map(|k| {
                            if pt < 12 {
                                edge(pt + 2 * k + 3)
                            } else {
                                rng.next() * 2.0 - 1.0
                            }
                        })
                        .collect()
                }
                _ => Vec::new(),
            };
            let mut want = vec![f64::MAX; len];
            jit.call(kind, &x, &p, &v, &mut want).expect("jit call");
            let mut got = vec![f64::MIN; len];
            let vv = if matches!(kind, EntryKind::Dir(_)) {
                Some(v.as_slice())
            } else {
                None
            };
            aot.call(name, &x, &p, vv, &mut got);
            for (i, (a, b)) in got.iter().zip(&want).enumerate() {
                let d = ulp_dist(*a, *b);
                finite += usize::from(a.is_finite());
                max_ulp = max_ulp.max(if d == u64::MAX { 1 << 62 } else { d });
                // A NaN matches any NaN: IEEE leaves the sign and payload of a NaN result
                // unspecified, and gcc reorders commutative operands, so which input NaN
                // (or the default NaN) wins can differ from the JIT. The strict tests below
                // compare NaN bits.
                assert!(
                    a.to_bits() == b.to_bits() || (a.is_nan() && b.is_nan() && d == 0),
                    "{tag}/{name} point {pt} out[{i}]: aot {a:e} ({:#x}) jit {b:e} ({:#x}), x={x:?} p={p:?}",
                    a.to_bits(),
                    b.to_bits()
                );
            }
        }
    }
    assert!(max_ulp <= 4, "{tag}: max ulp {max_ulp}");
    assert!(finite > 100, "{tag}: only {finite} finite values compared");
    println!("aot {cc} {tag}: max ulp {max_ulp}, {finite} finite values");
    max_ulp
}

const MODELS: [(&str, &str); 10] = [
    (
        "trig",
        "par a=0.8\n\
         x'=sin(x)+cos(y)+tan(a*x)+asin(a*x/2)+acos(a*y/3)+atan(x)\n\
         y'=sinh(x)+cosh(y)+tanh(x*y)+atan2(y,x)\naux s=sin(a*x)\ndone\n",
    ),
    (
        "expln",
        "par a=0.8, b=1.5\n\
         x'=exp(a*x)+ln(abs(y)+1)+log10(abs(x)+2)+sqrt(abs(x*y)+1)+x^y\n\
         y'=abs(x)^b+ln(x)+sqrt(y)+exp(-y)\naux s=log10(x*b)\ndone\n",
    ),
    (
        "special",
        "par a=0.8\n\
         x'=erf(x)+erfc(a*y)+lgamma(abs(x)+1.5)\ny'=erf(x*y)-lgamma(y)+erfc(x)\ndone\n",
    ),
    (
        "bessel",
        "par a=1.2\n\
         x'=besselj(2,x)+bessely(1,abs(x)+0.5)\ny'=besselj(a,y)*bessely(0,abs(y)+0.1)\ndone\n",
    ),
    (
        "piecewise",
        "par a=0.8, b=2\n\
         x'=mod(x*7,a+1)+flr(y*3)+ceil(x*2)+abs(y)+heav(x-0.3)+sign(y-0.1)\n\
         y'=min(x,y)+max(x,b)+sign(x)+heav(y)+mod(y,-b)\naux s=sign(x)\ndone\n",
    ),
    (
        "logic",
        "par a=2, b=3\n\
         x'=if(x>y)then(x*a)else(y+b)\n\
         y'=(x>0)&(y<5)+(x<=y)|(x>=3)+(not(y))+(x==y)\n\
         aux s=if(x)then(1)else(2)\naux q=(x>y)|(a>b)\ndone\n",
    ),
    (
        "table",
        "par a=2\ntable h % 5 0 2 t^2\ntable g % 3 -1 1 a*t\n\
         x'=h(x)+g(y)\ny'=h(y*x)-g(a)\ndone\n",
    ),
    (
        "intpow",
        "par a=1.1\n\
         x'=x^2+x^3+x^5+x^7+x^16+x^17+x^(-1)+x^(-3)+x^(-7)+x^(-16)\n\
         y'=y^4+y^6+y^9+a^3*y^(-2)\naux s=x^11\ndone\n",
    ),
    (
        // Eight states that read their neighbour: JacU has 64 entries and 48 of them are
        // zero, so the C clears `out` with a loop and stores the 16 others.
        "sparse",
        "par a=1.2, b=0.4\n\
         x1'=-x1+a*sin(x2)\nx2'=-x2+a*sin(x3)\nx3'=-x3+b*x4*x4\nx4'=-x4+a*cos(x5)\n\
         x5'=-x5+b*x6\nx6'=-x6+a*exp(-x7)\nx7'=-x7+a*x8/(1+x8*x8)\nx8'=-x8+b*x1\ndone\n",
    ),
    (
        "mixed",
        "par a=1.3, b=0.7\ninit x=0.4, y=0.3\naux s=x*y+sin(a)\n\
         x'=a*sin(x*y)-x^3+exp(-y)/(1+x^2)+max(x,b*y)\n\
         y'=b*x-y+tanh(a*y)+sqrt(1+x*x)+x^20+atan2(y,x)\ndone\n",
    ),
];

#[test]
fn aot_matches_jit_on_every_model() {
    let Some(v) = gcc_version() else {
        println!("skip: no usable gcc, AOT C test not run");
        return;
    };
    record_compiler(&v);
    println!("compiler: {v}");
    println!("flags: gcc {} -Werror", FLAGS.join(" "));
    for cc in compilers() {
        for (tag, src) in MODELS {
            compare_model(cc, tag, src);
        }
    }
}

/// Compiles `e` with every available compiler and compares each output with `eval_entry`,
/// bit for bit (NaN sign and payload included), at the given `x` and `v` values.
fn check_against_eval(tag: &str, ir: &IrModel, e: &Entry, xs: &[f64], v: &[f64]) {
    let is_dir = matches!(e.kind, EntryKind::Dir(_));
    let c = emit_c(ir, &[("ent".into(), e)]).expect("emit");
    for cc in compilers() {
        let aot = compile_c(cc, tag, &c);
        for &xv in xs {
            let mut want = vec![f64::MAX; e.outputs.len()];
            eval_entry(&ir.dag, e, &[xv], &[0.0], v, &mut want);
            let mut got = vec![f64::MIN; e.outputs.len()];
            aot.call("ent", &[xv], &[0.0], is_dir.then_some(v), &mut got);
            for (i, (a, b)) in got.iter().zip(&want).enumerate() {
                assert!(
                    a.to_bits() == b.to_bits(),
                    "{cc}/{tag} x={xv:?} out[{i}]: aot {a:e} ({:#x}) eval {b:e} ({:#x})",
                    a.to_bits(),
                    b.to_bits()
                );
            }
        }
    }
}

const XS: [f64; 8] = [0.0, -0.0, 0.25, 0.75, -3.0, 2.0, f64::NAN, f64::INFINITY];

/// Hand-built DAG: table data with infinities, -0.0 and a negative NaN that the lookups
/// read, a malformed table, a missing table, bit-exact constants (NaN payload, -0.0,
/// subnormal) and an out-of-range output id. Everything is compared bit for bit.
#[test]
fn awkward_constants_and_tables_match_eval() {
    let mut ir = build_model("x'=-x\ndone\n");
    let dag: &mut Dag = &mut ir.dag;
    let t_inf = dag.add_table(vec![
        3.0,
        0.0,
        1.0,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NAN,
    ]);
    // The second node is a NaN with the sign bit set; the lookup at x in [0.5, 1] reads it.
    let neg_nan = f64::from_bits(0xfff8_0000_0000_0000);
    let t_nan = dag.add_table(vec![3.0, 0.0, 1.0, -0.0, 1.0, neg_nan]);
    let t_zero = dag.add_table(vec![2.0, 0.0, 1.0, -0.0, -0.0]);
    let t_bad = dag.add_table(vec![1.0, 0.0, 1.0, 5.0]);
    let t_short = dag.add_table(vec![4.0, 0.0, 1.0, 1.0]);
    let x = dag.var(0);
    let mut outs: Vec<NodeId> = vec![dag.table(t_inf, x), dag.table_slope(t_inf, x)];
    outs.push(dag.table(t_nan, x));
    outs.push(dag.table_slope(t_nan, x));
    outs.push(dag.table(t_zero, x));
    outs.push(dag.table_slope(t_zero, x));
    outs.push(dag.table(t_bad, x));
    outs.push(dag.table(t_short, x));
    outs.push(dag.table(99, x));
    outs.push(dag.konst(-0.0));
    outs.push(dag.konst(f64::from_bits(0x7ff8_0000_dead_beef)));
    outs.push(dag.konst(f64::from_bits(1)));
    outs.push(dag.konst(f64::NEG_INFINITY));
    outs.push(dag.konst(1.0 / 3.0));
    let nx = dag.neg(x);
    let ax = dag.call1(Fn1::Abs, nx);
    outs.push(ax);
    let sg = dag.call1(Fn1::Sign, x);
    outs.push(sg);
    let mn = dag.call2(Fn2::Min, x, nx);
    outs.push(mn);
    outs.push(NodeId(u32::MAX));
    let e = Entry {
        kind: EntryKind::F,
        outputs: outs,
    };
    check_against_eval("awk", &ir, &e, &XS, &[]);
    // The negative NaN really reaches an output (guards against a vacuous check).
    let mut out = vec![0.0; e.outputs.len()];
    eval(&ir.dag, &e.outputs, &[0.75], &[0.0], &[], &mut out);
    assert_eq!(out[2].to_bits(), 0xfff8_0000_0000_0000);
}

/// `ZMul` in the AOT C: a zero multiplier gives +0 although the factor is infinite or NaN.
#[test]
fn a_zero_multiplier_hides_a_non_finite_factor_in_aot() {
    let mut ir = build_model("x'=-x\ndone\n");
    let dag: &mut Dag = &mut ir.dag;
    let x = dag.var(0);
    let one = dag.konst(1.0);
    let inv = dag.div(one, x);
    let lg = dag.call1(Fn1::Ln, x);
    let outs = vec![dag.zmul(x, inv), dag.zmul(x, lg)];
    let e = Entry {
        kind: EntryKind::F,
        outputs: outs,
    };
    check_against_eval("zmul", &ir, &e, &XS, &[]);
    let mut out = vec![f64::NAN; e.outputs.len()];
    eval(&ir.dag, &e.outputs, &[0.0], &[0.0], &[], &mut out);
    assert_eq!(out[0].to_bits(), 0.0f64.to_bits());
    assert_eq!(out[1].to_bits(), 0.0f64.to_bits());
}

/// `ZDiv` in the AOT C: a zero numerator gives +0 although the denominator is zero.
#[test]
fn a_zero_numerator_hides_a_zero_denominator_in_aot() {
    let mut ir = build_model("x'=-x\ndone\n");
    let dag: &mut Dag = &mut ir.dag;
    let x = dag.var(0);
    let zero = dag.konst(0.0);
    let outs = vec![dag.zdiv(x, x), dag.zdiv(x, zero)];
    let e = Entry {
        kind: EntryKind::F,
        outputs: outs,
    };
    check_against_eval("zdiv", &ir, &e, &XS, &[]);
    let mut out = vec![f64::NAN; e.outputs.len()];
    eval(&ir.dag, &e.outputs, &[0.0], &[0.0], &[], &mut out);
    assert_eq!(out[0].to_bits(), 0.0f64.to_bits());
    assert_eq!(out[1].to_bits(), 0.0f64.to_bits());
}

/// A derivative entry of the AOT C stores `out + 0.0`: the derivative of `-(max(x,0)^2)` at
/// x = 0 is -0 in the raw DAG and +0 in the C, as in the JIT. `F` keeps its -0.
#[test]
fn a_derivative_entry_stores_plus_zero_in_aot() {
    let mut ir = build_model("x'=-(max(x,0)^2)\ndone\n");
    let kinds = [
        EntryKind::F,
        EntryKind::JacU,
        EntryKind::Dir(vec![Slot::U, Slot::U]),
    ];
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let named: Vec<(String, &Entry)> = es
        .iter()
        .enumerate()
        .map(|(i, e)| (format!("ent{i}"), e))
        .collect();
    let c = emit_c(&ir, &named).expect("emit");
    assert!(c.contains(" + 0.0;"), "no normalized store in the C");
    let ccs = compilers();
    if ccs.is_empty() {
        println!("skip: no usable gcc or clang, AOT +0 store test not compiled");
        return;
    }
    let mut raw_minus_zeros = 0;
    for cc in ccs {
        let aot = compile_c(cc, "plus_zero", &c);
        for (i, e) in es.iter().enumerate() {
            let is_dir = matches!(e.kind, EntryKind::Dir(_));
            let v = [1.0, 1.0];
            let mut raw = [f64::MAX];
            eval(&ir.dag, &e.outputs, &[0.0], &[0.0], &v, &mut raw);
            let mut got = [f64::MIN];
            aot.call(
                &format!("ent{i}"),
                &[0.0],
                &[0.0],
                is_dir.then_some(&v[..]),
                &mut got,
            );
            let want = if e.kind == EntryKind::F {
                (-0.0f64).to_bits()
            } else {
                0.0f64.to_bits()
            };
            assert_eq!(got[0].to_bits(), want, "{cc} {:?}", e.kind);
            if e.kind != EntryKind::F && raw[0].to_bits() == (-0.0f64).to_bits() {
                raw_minus_zeros += 1;
            }
        }
    }
    // The raw DAG gives -0 for a derivative entry, so the +0 above comes from the store.
    assert!(raw_minus_zeros >= 1, "the raw DAG gave no -0");
}

/// `exp` of a power of `1/m` and `cosh` of `1/m`, where the clamp `m` is 0: the argument is
/// infinite and its tangent is a zero at run time, so the fallback gives +0 for every
/// derivative entry (the test `a_zero_tangent_into_a_call_of_a_non_finite_argument_gives_the_fallback_derivatives`
/// in pc-ir shows that). The AOT C gives +0 and no NaN.
#[test]
fn a_zero_tangent_into_a_call_of_an_infinite_argument_gives_plus_zero_in_aot() {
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
    let ccs = compilers();
    if ccs.is_empty() {
        println!("skip: no usable gcc or clang, AOT zero-tangent test not compiled");
        return;
    }
    let mut compared = 0;
    for rhs in &forms {
        let mut ir = build_model(&format!("par a=1\ninit x=0\nx'={rhs}\ndone\n"));
        let (n, n_p) = (ir.n(), ir.n_p());
        let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
        let named: Vec<(String, &Entry)> = es
            .iter()
            .enumerate()
            .map(|(i, e)| (format!("ent{i}"), e))
            .collect();
        let c = emit_c(&ir, &named).expect("emit");
        for cc in &ccs {
            let aot = compile_c(cc, "zero_tangent_call", &c);
            for (i, e) in es.iter().enumerate() {
                let len: usize = match &e.kind {
                    EntryKind::Dir(slots) => slots.iter().map(|s| s.len(n, n_p)).sum(),
                    _ => 0,
                };
                let is_dir = matches!(e.kind, EntryKind::Dir(_));
                for (x, p) in points {
                    for v in [[1.0, 1.0, 1.0, 1.0], [1.0, 0.0, -0.5, 2.0]] {
                        let v = &v[..len];
                        let mut got = vec![f64::MIN; e.outputs.len()];
                        aot.call(&format!("ent{i}"), &x, &p, is_dir.then_some(v), &mut got);
                        for (k, a) in got.iter().enumerate() {
                            compared += 1;
                            assert_eq!(
                                a.to_bits(),
                                0.0f64.to_bits(),
                                "{cc} {rhs} {:?} x={x:?} out {k}: aot {a:?}, want +0",
                                e.kind
                            );
                        }
                    }
                }
            }
        }
    }
    // 2 forms, 8 entries of one output each, 3 points and 2 directions per compiler. A
    // runner may have only one compiler (the Windows CI job has gcc alone).
    assert_eq!(compared, 96 * ccs.len(), "values compared");
}

/// A malformed or missing table lowers to NaN and its argument stays dead, so the C has
/// no unused variable (the tests compile with -Werror).
#[test]
fn bad_table_argument_is_not_emitted() {
    let mut ir = build_model("x'=-x\ndone\n");
    let dag: &mut Dag = &mut ir.dag;
    let t_bad = dag.add_table(vec![1.0, 0.0, 1.0, 5.0]);
    let x = dag.var(0);
    let s = dag.call1(Fn1::Sin, x);
    let c = dag.call1(Fn1::Cos, x);
    let outs = vec![dag.table(t_bad, s), dag.table_slope(99, c)];
    let e = Entry {
        kind: EntryKind::F,
        outputs: outs,
    };
    let text = emit_c(&ir, &[("ent".into(), &e)]).expect("emit");
    assert!(!text.contains("pc_math->sin"), "{text}");
    assert!(!text.contains("pc_math->cos"), "{text}");
    check_against_eval("badtab", &ir, &e, &XS, &[]);
}

/// Leaves outside the entry's arrays read as NaN, and a `Dir` leaf in a plain entry
/// does not need a `v` parameter.
#[test]
fn out_of_range_leaves_are_nan() {
    let mut ir = build_model("x'=-x\ndone\n");
    let dag: &mut Dag = &mut ir.dag;
    let x = dag.var(0);
    let outs = vec![
        x,
        dag.var(5),
        dag.param(0),
        dag.param(9),
        dag.dir(0),
        dag.dir(3),
    ];
    let plain = Entry {
        kind: EntryKind::F,
        outputs: outs.clone(),
    };
    check_against_eval("leaf_plain", &ir, &plain, &XS, &[]);
    let dir = Entry {
        kind: EntryKind::Dir(vec![Slot::U]),
        outputs: outs,
    };
    check_against_eval("leaf_dir", &ir, &dir, &XS, &[2.5]);
}

/// `x' = besselj(n, x)` and `bessely` with `par n` at the order cap, compiled with every
/// available compiler. The emitted C calls `pc_math->besselj` and `pc_math->bessely`, which
/// `pc_aot_init` fills from `pc_ir::math::MATH`, so the cap applies there as well. The
/// results match `eval` bit for bit at orders 10000 and -10000, and are NaN at 10001 and
/// -10001. Skipped when gcc is not on PATH.
#[test]
fn bessel_order_cap_matches_eval_in_aot() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT Bessel cap test not run");
        return;
    }
    const ORDERS: [f64; 4] = [10000.0, -10000.0, 10001.0, -10001.0];
    const XS: [f64; 3] = [9990.0, 10000.0, 12000.0];
    for f in ["besselj", "bessely"] {
        let src = format!("par n=1\ninit x=1\nx'={f}(n,x)\ndone\n");
        let mut ir = build_model(&src);
        let e: Entry = ir.entry(&EntryKind::F).expect("entry");
        let c = emit_c(&ir, &[("ent".to_string(), &e)]).expect("emit");
        for cc in compilers() {
            let aot = compile_c(cc, &format!("bessel_cap_{f}"), &c);
            for n in ORDERS {
                for x in XS {
                    let p = [n, 0.0];
                    let mut want = [f64::MAX];
                    eval(&ir.dag, &e.outputs, &[x], &p, &[], &mut want);
                    let mut got = [f64::MIN];
                    aot.call("ent", &[x], &p, None, &mut got);
                    assert_eq!(
                        got[0].to_bits(),
                        want[0].to_bits(),
                        "{cc}/{f} n={n} x={x}: aot {:?} eval {:?}",
                        got[0],
                        want[0]
                    );
                    assert_eq!(got[0].is_nan(), n.abs() > 10000.0, "{cc}/{f} n={n} x={x}");
                }
            }
        }
    }
}

unsafe extern "C" fn fake_sin(_: f64) -> f64 {
    42.0
}

/// `pc_math` is per library: two copies of the same model keep the tables they were given,
/// and calling `pc_aot_init` again with the same table leaves the entries as they were.
#[test]
fn each_library_keeps_its_own_math_table() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT C test not run");
        return;
    }
    let mut ir = build_model("x'=sin(x)\ndone\n");
    let e = ir.entry(&EntryKind::F).expect("entry");
    let c = emit_c(&ir, &[("f".into(), &e)]).expect("emit");
    assert!(c.contains("if (pc_math != m) pc_math = m;"), "{c}");
    let fake = MathTable {
        sin: fake_sin,
        ..MATH
    };
    let a = compile_c("gcc", "table_a", &c);
    let b = compile_c("gcc", "table_b", &c);
    let init = |aot: &common::Aot, t: &MathTable| {
        // SAFETY: pc_aot_init takes the table pointer and stores it; `fake` and MATH
        // outlive both libraries.
        unsafe {
            let f: Symbol<unsafe extern "C" fn(*const MathTable)> =
                aot.lib.get(b"pc_aot_init").expect("pc_aot_init");
            f(t);
        }
    };
    init(&b, &fake);
    // SAFETY: MATH.sin is a plain f64 function.
    let want = unsafe { (MATH.sin)(0.5) };
    for _ in 0..2 {
        let (mut ya, mut yb) = ([0.0], [0.0]);
        a.call("f", &[0.5], &[0.0], None, &mut ya);
        b.call("f", &[0.5], &[0.0], None, &mut yb);
        assert_eq!(ya[0].to_bits(), want.to_bits());
        assert_eq!(yb[0], 42.0);
        init(&a, &MATH);
        init(&b, &fake);
    }
}

/// A Jacobian with many zero entries clears `out` with a loop and stores only the others. The
/// text is shorter than one store per entry, the zeros come out as +0.0, and the values equal
/// `eval`. (On 42d9577b the C holds one `out[k] = ...;` statement for each of the 64 entries,
/// so the loop and the store count below fail.)
#[test]
fn zero_entries_of_a_jacobian_are_cleared_by_a_loop() {
    let src = MODELS
        .iter()
        .find(|(tag, _)| *tag == "sparse")
        .expect("sparse model")
        .1;
    let mut ir = build_model(src);
    let e = ir.entry(&EntryKind::JacU).expect("entry");
    let c = emit_c(&ir, &[("jac".into(), &e)]).expect("emit");
    assert!(c.contains("for (int i = 0; i < 64; i++) out[i] = 0.0;"));
    assert_eq!(c.matches("    out[").count(), 16, "stores in the C");
    let ccs = compilers();
    if ccs.is_empty() {
        println!("skip: no usable gcc or clang, AOT sparse test not compiled");
        return;
    }
    let x: Vec<f64> = (1..=8).map(|i| 0.1 * f64::from(i)).collect();
    let p = [1.2, 0.4];
    let mut want = vec![f64::MAX; 64];
    eval(&ir.dag, &e.outputs, &x, &p, &[], &mut want);
    for cc in ccs {
        let aot = compile_c(cc, "sparse_clear", &c);
        // Start from NaN, so a skipped store would show.
        let mut got = vec![f64::NAN; 64];
        aot.call("jac", &x, &p, None, &mut got);
        for k in 0..64 {
            let w = if want[k] == 0.0 { 0.0 } else { want[k] };
            assert_eq!(got[k].to_bits(), w.to_bits(), "{cc} out[{k}]");
        }
    }
}
