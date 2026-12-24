//! The Jacobian of a large sparse model is compiled without a store for each of its zeros,
//! and gives the bits of the fallback interpreter.

use pc_ir::{EntryKind, Fallback, IrModel, SPARSE_ABOVE, lower};
use pc_jit::{CompiledModel, compile};
use pc_ode::{MapLoader, SourceMap, load};
use std::fmt::Write as _;

/// A ring of `n` states, so `2n` entries of the Jacobian are not zero.
fn ring(n: usize) -> (IrModel, Fallback) {
    let mut src = String::from("par a=0.5,b=1\n");
    for i in 1..=n {
        let j = if i == 1 { n } else { i - 1 };
        let _ = writeln!(src, "x{i}'=-b*x{i}+a*tanh(x{j})");
    }
    src.push_str("done\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let ir = lower(&l.expanded, &l.info).expect("lower");
    let fallback = Fallback::new(&l.expanded, &l.info, &ir);
    (ir, fallback)
}

#[test]
fn a_large_sparse_jacobian_is_small_code_with_the_bits_of_the_fallback() {
    let n = 203;
    assert!(n * n > SPARSE_ABOVE);
    let (mut ir, fb) = ring(n);
    let e = ir.entry(&EntryKind::JacU).expect("entry");
    let code = compile(&[(EntryKind::JacU, &e)], &ir.dag)
        .expect("compile")
        .code_size();
    // About 100 bytes of code for each state; a store for each of the n^2 entries took
    // about 500 000 bytes.
    assert!(code < 100_000, "{code} bytes of code");

    let x: Vec<f64> = (0..n).map(|i| (i as f64 * 0.37).sin()).collect();
    let p = [0.5, 1.0, 0.0];
    let mut jit = vec![f64::NAN; n * n];
    CompiledModel::new(ir)
        .call(&EntryKind::JacU, &x, &p, &[], &mut jit)
        .expect("call");
    let mut want = vec![f64::NAN; n * n];
    fb.try_eval(&EntryKind::JacU, &x, &p, &[], &mut want)
        .expect("fallback");
    let differ = (0..n * n).find(|&k| jit[k].to_bits() != want[k].to_bits());
    assert_eq!(differ, None);
    assert_eq!(jit.iter().filter(|v| **v != 0.0).count(), 2 * n);
}
