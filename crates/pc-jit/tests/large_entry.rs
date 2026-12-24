//! A large model is compiled in time that grows with its size, not with the square, and keeps
//! the bits of the fallback interpreter.

use pc_ir::{EntryKind, Fallback, IrModel, lower};
use pc_jit::{CompiledModel, max_frame, set_max_frame};
use pc_ode::{MapLoader, SourceMap, load};
use std::fmt::Write as _;
use std::time::Instant;

fn model(src: &str) -> (IrModel, Fallback) {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let ir = lower(&l.expanded, &l.info).expect("lower");
    let fallback = Fallback::new(&l.expanded, &l.info, &ir);
    (ir, fallback)
}

/// Evaluates `kind` with both evaluators into buffers of NaN, returns the seconds of the
/// compiled call, which includes the compile, and checks the bits.
fn check(cm: &mut CompiledModel, fb: &Fallback, kind: EntryKind, len: usize) -> f64 {
    let n = cm.ir().n();
    let x: Vec<f64> = (0..n).map(|i| (i as f64 * 0.37).sin()).collect();
    let p: Vec<f64> = vec![0.5; cm.ir().n_p() + 1];
    let mut jit = vec![f64::NAN; len];
    let mut want = vec![f64::NAN; len];
    let start = Instant::now();
    cm.call(&kind, &x, &p, &[], &mut jit).expect("call");
    let took = start.elapsed().as_secs_f64();
    fb.try_eval(&kind, &x, &p, &[], &mut want)
        .expect("fallback");
    let differ = (0..len).find(|&k| jit[k].to_bits() != want[k].to_bits());
    assert_eq!(differ, None, "{kind:?}");
    took
}

#[test]
fn a_model_with_every_state_live_at_once_compiles_fast() {
    // 40 000 nodes. The backtracking register allocator needed 30 to 60 s for them in the tests.
    let n = 20_000;
    let (ir, fb) = model(&format!("x[1..{n}]'=-x[j]\ndone\n"));
    let took = check(&mut CompiledModel::new(ir), &fb, EntryKind::F, n);
    assert!(took < 15.0, "the compile took {took:.1} s");
}

#[test]
fn a_large_model_with_calls_keeps_the_bits_of_the_fallback() {
    let n = 10_000;
    let mut src = String::from("par a=0.5,b=1\n");
    for i in 1..=n {
        let j = if i == 1 { n } else { i - 1 };
        let _ = writeln!(src, "x{i}'=-b*x{i}+a*tanh(x{j})^3");
    }
    src.push_str("done\n");
    let (ir, fb) = model(&src);
    let mut cm = CompiledModel::new(ir);
    check(&mut cm, &fb, EntryKind::F, n);
    // JacP has 20 000 entries, so it is also cleared by the loop of a sparse entry.
    check(&mut cm, &fb, EntryKind::JacP, 2 * n);
}

#[test]
fn a_model_with_short_lived_values_keeps_a_small_stack_frame() {
    // 90 000 nodes of which few are live at once. The single pass register allocator gives
    // each its own stack slot, 1.4 MB of stack that a thread may not have.
    let mut src = String::new();
    for i in 1..=1000 {
        let mut e = format!("(x{i}+{i})");
        for k in 0..90 {
            e = format!("sin({e}+{k}.{i})");
        }
        let _ = writeln!(src, "x{i}'={e}");
    }
    src.push_str("done\n");
    let (ir, fb) = model(&src);
    set_max_frame(0);
    check(&mut CompiledModel::new(ir), &fb, EntryKind::F, 1000);
    assert!(max_frame() <= 1 << 20, "a frame of {} bytes", max_frame());
}
