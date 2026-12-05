use super::*;
use proptest::prelude::*;

fn evals() -> u64 {
    FOLD_EVALS.with(std::cell::Cell::get)
}

#[test]
fn a_repeated_constant_call_is_evaluated_once() {
    let mut d = Dag::new(1000);
    let n = d.konst(9999.0);
    let x = d.konst(2.5);
    let before = evals();
    let a = d.call2(Fn2::BesselJ, n, x);
    let b = d.call2(Fn2::BesselJ, n, x);
    assert_eq!(a, b);
    assert_eq!(evals() - before, 1);
    assert_eq!(
        d.cval(a).map(f64::to_bits),
        Some(crate::math::besselj(9999.0, 2.5).to_bits())
    );
    // Another operand is another op.
    let m = d.konst(2.0);
    let c = d.call2(Fn2::BesselJ, m, x);
    assert_eq!(evals() - before, 2);
    assert_ne!(a, c);
}

#[test]
fn table_lookups_are_not_kept() {
    // Lowering moves the tables of a graph out and back, so a lookup is evaluated with
    // the tables the graph holds now.
    let mut d = Dag::new(1000);
    d.add_table(vec![2.0, 0.0, 1.0, 0.0, 10.0]);
    let x = d.konst(0.5);
    let a = d.table(0, x);
    assert_eq!(d.cval(a), Some(5.0));
    d.tables[0] = vec![2.0, 0.0, 1.0, 0.0, 20.0];
    let b = d.table(0, x);
    assert_eq!(d.cval(b), Some(10.0));
    let s = d.table_slope(0, x);
    assert_eq!(d.cval(s), Some(20.0));
}

#[test]
fn a_restore_drops_the_kept_folds_past_it() {
    let mut d = Dag::new(1000);
    let n = d.konst(3.0);
    let cp = d.checkpoint();
    let x = d.konst(1.25);
    let a = d.call2(Fn2::BesselJ, n, x);
    d.restore(&cp);
    let x = d.konst(1.25);
    let b = d.call2(Fn2::BesselJ, n, x);
    assert!((b.0 as usize) < d.len());
    assert_eq!(d.cval(b), Some(crate::math::besselj(3.0, 1.25)));
    let _ = a;
}

/// Builds a graph from `steps`, each an op code and two picks among the nodes so far,
/// starting from a few constants and one variable. Returns the ops of every node.
fn build(steps: &[(u8, u16, u16)], keep: bool) -> Vec<String> {
    FOLD_CACHE_OFF.with(|c| c.set(!keep));
    let mut d = Dag::new(100_000);
    let mut ids = vec![
        d.konst(0.5),
        d.konst(-2.0),
        d.konst(9999.0),
        d.konst(3.0),
        d.var(0),
    ];
    for &(op, i, j) in steps {
        let a = ids[i as usize % ids.len()];
        let b = ids[j as usize % ids.len()];
        let n = match op % 10 {
            0 => d.add(a, b),
            1 => d.mul(a, b),
            2 => d.sub(a, b),
            3 => d.div(a, b),
            4 => d.call2(Fn2::BesselJ, a, b),
            5 => d.call2(Fn2::BesselY, a, b),
            6 => d.call1(Fn1::Sin, a),
            7 => d.call1(Fn1::Exp, b),
            8 => d.neg(a),
            _ => d.cmp(Cmp::Lt, a, b),
        };
        ids.push(n);
    }
    FOLD_CACHE_OFF.with(|c| c.set(false));
    (0..d.len())
        .map(|k| format!("{:?}", d.op(NodeId(k as u32))))
        .collect()
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]
    /// The graph built with the fold cache is the graph built without it, node for node.
    #[test]
    fn the_fold_cache_changes_no_node(
        steps in prop::collection::vec((0u8..10, 0u16..64, 0u16..64), 1..120),
    ) {
        prop_assert_eq!(build(&steps, true), build(&steps, false));
    }
}
