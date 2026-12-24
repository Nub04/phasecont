//! The single pass code of a large entry is kept only while its stack frame is small enough.

use crate::{CompiledModel, max_frame, module, set_max_frame};
use pc_ir::eval::try_eval_entry;
use pc_ir::{EntryKind, IrModel, lower};
use pc_ode::{MapLoader, SourceMap, load};
use std::fmt::Write as _;

/// 21 000 live nodes, above [`crate::lower::SINGLE_PASS_ABOVE`], whose single pass code takes
/// a larger frame than the backtracking code.
fn model() -> IrModel {
    let n = 3000;
    let mut src = String::from("par a=1\n");
    for i in 1..=n {
        let j = i % n + 1;
        let _ = writeln!(src, "x{i}'=sin(x{i}*a)+cos(x{j}*a)*exp(x{i})");
    }
    src.push_str("done\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    lower(&l.expanded, &l.info).expect("lower")
}

/// Compiles and runs `F` with the frame limit `limit`, checks it against the DAG evaluator and
/// returns the largest frame that the run reports.
fn frame_with(limit: Option<u32>) -> u32 {
    module::SINGLE_PASS_FRAME.with(|f| f.set(limit));
    let mut cm = CompiledModel::new(model());
    let n = cm.ir().n();
    let x: Vec<f64> = (0..n).map(|i| (i as f64 * 0.37).sin()).collect();
    let p = [1.0, 0.0];
    let mut got = vec![f64::NAN; n];
    set_max_frame(0);
    cm.call(&EntryKind::F, &x, &p, &[], &mut got).expect("call");
    module::SINGLE_PASS_FRAME.with(|f| f.set(None));
    let mut ir = model();
    let e = ir.entry(&EntryKind::F).expect("entry");
    let mut want = vec![f64::NAN; n];
    try_eval_entry(&ir.dag, &e, &x, &p, &[], &mut want).expect("dag");
    let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
    assert_eq!(bits(&got), bits(&want), "limit {limit:?}");
    max_frame()
}

#[test]
fn a_frame_over_the_limit_takes_the_backtracking_code() {
    let single = frame_with(None);
    let limit = single - 1;
    let back = frame_with(Some(limit));
    assert!(back <= limit, "{back} bytes against {single} bytes");
}
