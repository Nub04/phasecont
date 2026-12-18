//! A `Lowered` model keeps the compiled entries of its JIT builds, so a second run on the same
//! model skips Cranelift. The results must have the bits of a run that compiles for itself,
//! whatever ran before it on the model.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    Branch, EpSetup, Evaluator, Lowered, ModelEval, Options, build, build_dde, continue_ep,
};
use pc_ir::{EntryKind, lower, lower_dde};
use pc_ode::{FsLoader, Model, ModelInfo, Severity, SourceMap, load};
use std::path::Path;
use std::sync::atomic::AtomicBool;

fn loaded(path: &Path) -> (Model, ModelInfo) {
    let mut map = SourceMap::new();
    let mut loader = FsLoader::new();
    let top = loader.load_top(&mut map, path).unwrap();
    let l = load(top, &mut map, &mut loader);
    assert!(l.diagnostics.iter().all(|d| d.severity != Severity::Error));
    (l.expanded, l.info)
}

fn morris_lecar() -> (Model, ModelInfo) {
    loaded(&Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/models/morris_lecar.ode"))
}

const ML_P: [f64; 13] = [
    100.0, 0.04, 20.0, 2.0, 8.0, 4.4, -60.0, -84.0, 120.0, -1.2, 18.0, 2.0, 30.0,
];

fn fnv(h: &mut u64, x: f64) {
    for b in x.to_bits().to_le_bytes() {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
}

/// A hash of every value of the branch, the tangent and the special points included.
fn hash(br: &Branch) -> u64 {
    let mut h = 0xCBF2_9CE4_8422_2325u64;
    for p in &br.points {
        p.u.iter()
            .chain(&p.tangent)
            .chain(&p.tests)
            .chain(&p.codim2)
            .for_each(|&v| fnv(&mut h, v));
        fnv(&mut h, p.alpha);
        fnv(&mut h, p.h);
        for (re, im) in &p.eigenvalues {
            fnv(&mut h, *re);
            fnv(&mut h, *im);
        }
    }
    for s in &br.specials {
        fnv(&mut h, s.point.alpha);
        s.point.u.iter().for_each(|&v| fnv(&mut h, v));
        s.label.bytes().for_each(|b| fnv(&mut h, f64::from(b)));
    }
    h
}

/// An equilibrium branch of Morris-Lecar in parameter `free`, long enough to meet a fold and a
/// Hopf point, so that it asks for `F`, `JacU`, `JacP` and the directional entries of the
/// normal forms.
fn ep(model: &mut dyn ModelEval, free: usize) -> Branch {
    let cancel = AtomicBool::new(false);
    let opts = Options {
        max_steps: 400,
        ..Options::default()
    };
    continue_ep(
        model,
        &EpSetup::new(free, ML_P.to_vec(), vec![-20.0, 0.1]),
        &opts,
        &cancel,
        &mut |_| {},
    )
    .expect("the run")
}

fn lowered_ml() -> Lowered {
    let (m, i) = morris_lecar();
    let ir = lower(&m, &i).expect("lowers");
    Lowered::new(&m, &i, ir)
}

#[test]
fn the_second_run_on_a_lowered_model_compiles_nothing() {
    let (m, i) = morris_lecar();
    let want = hash(&ep(&mut *build(&m, &i, Evaluator::Jit).unwrap(), 0));
    let lowered = lowered_ml();
    let cache = lowered.jit_cache();
    assert_eq!(cache.compiles(), 0);
    let mut first = lowered.build(None, Evaluator::Jit, true).unwrap();
    assert_eq!(hash(&ep(&mut *first, 0)), want);
    let after_first = cache.compiles();
    assert!(after_first >= 3, "F, JacU and JacP at least: {after_first}");
    for round in 0..3 {
        let mut again = lowered.build(None, Evaluator::Jit, true).unwrap();
        assert_eq!(hash(&ep(&mut *again, 0)), want, "round {round}");
        assert_eq!(cache.compiles(), after_first, "round {round}");
    }
}

#[test]
fn the_bits_do_not_depend_on_what_ran_on_the_model_before() {
    // Parameter 1 first on one model, after parameter 0 on another: the entries of the second
    // come from the cache and from a compile of their own, and the branches must agree.
    let (m, i) = morris_lecar();
    let want0 = hash(&ep(&mut *build(&m, &i, Evaluator::Jit).unwrap(), 0));
    let want1 = hash(&ep(&mut *build(&m, &i, Evaluator::Jit).unwrap(), 1));
    let a = lowered_ml();
    let b = lowered_ml();
    let run = |l: &Lowered, free: usize| {
        let mut ev = l.build(None, Evaluator::Jit, true).unwrap();
        hash(&ep(&mut *ev, free))
    };
    assert_eq!(run(&a, 0), want0);
    assert_eq!(run(&a, 1), want1);
    assert_eq!(run(&b, 1), want1);
    assert_eq!(run(&b, 0), want0);
    assert_eq!(run(&a, 0), want0);
}

#[test]
fn two_lowered_models_do_not_share_code() {
    let a = lowered_ml();
    let b = lowered_ml();
    let mut ev = a.build(None, Evaluator::Jit, true).unwrap();
    ep(&mut *ev, 0);
    assert!(a.jit_cache().compiles() > 0);
    assert_eq!(b.jit_cache().compiles(), 0);
}

#[test]
fn a_tree_build_and_a_fallback_build_leave_the_cache_alone() {
    let lowered = lowered_ml();
    let (m, i) = morris_lecar();
    ep(&mut *build(&m, &i, Evaluator::Jit).unwrap(), 0);
    assert_eq!(lowered.jit_cache().compiles(), 0);
    // A fallback build needs the interpreter, which this test does not build; the build refuses
    // and compiles nothing.
    assert!(lowered.build(None, Evaluator::Fallback, true).is_err());
    assert_eq!(lowered.jit_cache().compiles(), 0);
}

#[test]
fn a_delay_model_shares_its_entries_too() {
    let src = "par r=1.5, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut pc_ode::MapLoader::new());
    let ir = lower_dde(&l.expanded, &l.info).expect("lowers");
    let n_p = ir.n_p();
    let lowered = Lowered::new(&l.expanded, &l.info, ir);
    let eval_f = |ev: &mut dyn ModelEval| {
        let mut out = [f64::NAN];
        let mut p = vec![0.5; n_p];
        p.push(0.0);
        ev.eval(&EntryKind::F, &[0.75], &p, &[], &mut out).unwrap();
        out[0].to_bits()
    };
    let mut first = lowered.build_dde(None, Evaluator::Jit).unwrap();
    let want = eval_f(&mut *first.eval);
    assert_eq!(lowered.jit_cache().compiles(), 1);
    let mut second = lowered.build_dde(None, Evaluator::Jit).unwrap();
    assert_eq!(eval_f(&mut *second.eval), want);
    assert_eq!(lowered.jit_cache().compiles(), 1);
    // The tree path of the same model gives the same bits.
    let mut tree = build_dde(&l.expanded, &l.info, Evaluator::Jit).unwrap();
    assert_eq!(eval_f(&mut *tree.eval), want);
}

#[test]
fn every_kind_has_the_same_bits_from_the_cache_and_from_a_compile_of_its_own() {
    use pc_ir::Slot;
    let (m, i) = morris_lecar();
    let (n, n_p) = (2usize, 13usize);
    let kinds = [
        EntryKind::F,
        EntryKind::Aux,
        EntryKind::JacU,
        EntryKind::JacP,
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::P, Slot::U]),
        EntryKind::Dir(vec![Slot::Full, Slot::Full]),
        EntryKind::Dir(vec![Slot::U, Slot::P, Slot::Full]),
    ];
    let len = |k: &EntryKind| match k {
        EntryKind::F => (n, 0),
        EntryKind::Aux => (0, 0),
        EntryKind::JacU => (n * n, 0),
        EntryKind::JacP => (n * n_p, 0),
        EntryKind::Dir(s) => (n, s.iter().map(|s| s.len(n, n_p)).sum()),
    };
    let mut p = ML_P.to_vec();
    p.push(0.0);
    let bits = |ev: &mut dyn ModelEval, k: &EntryKind| {
        let (out_len, v_len) = len(k);
        let v: Vec<f64> = (0..v_len).map(|j| 0.1 + 0.07 * j as f64).collect();
        let mut out = vec![f64::NAN; out_len];
        ev.eval(k, &[-18.5, 0.21], &p, &v, &mut out).unwrap();
        out.iter().map(|x| x.to_bits()).collect::<Vec<_>>()
    };
    let mut own = build(&m, &i, Evaluator::Jit).unwrap();
    let want: Vec<_> = kinds.iter().map(|k| bits(&mut *own, k)).collect();
    let lowered = lowered_ml();
    // The first build fills the cache from the end of the list, the next two read it in
    // different orders.
    let mut a = lowered.build(None, Evaluator::Jit, true).unwrap();
    for k in kinds.iter().rev() {
        bits(&mut *a, k);
    }
    let compiled = lowered.jit_cache().compiles();
    assert_eq!(compiled, kinds.len());
    for order in [[0, 1, 2, 3, 4, 5, 6, 7], [7, 3, 5, 1, 6, 2, 4, 0]] {
        let mut b = lowered.build(None, Evaluator::Jit, true).unwrap();
        for &j in &order {
            assert_eq!(bits(&mut *b, &kinds[j]), want[j], "{:?}", kinds[j]);
        }
    }
    assert_eq!(lowered.jit_cache().compiles(), compiled);
}
