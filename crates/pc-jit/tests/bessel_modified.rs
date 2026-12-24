//! The JIT gives the same bits as the DAG `eval` for `besseli` and `besselis`, in the values,
//! the Jacobian and the second directional derivative.

use pc_ir::eval::eval;
use pc_ir::{EntryKind, Slot, lower};
use pc_jit::{DirFn, PlainFn, compile};
use pc_ode::{MapLoader, SourceMap, load};

fn same(a: f64, b: f64) -> bool {
    (a.is_nan() && b.is_nan()) || a.to_bits() == b.to_bits()
}

#[test]
fn modified_bessel_matches_eval() {
    for f in ["besseli", "besselis"] {
        let src = format!("par n=1\ninit x=1\nx'={f}(n,x)\ndone\n");
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut ir = lower(&l.expanded, &l.info).expect("lower");
        let kinds = [
            EntryKind::F,
            EntryKind::JacU,
            EntryKind::Dir(vec![Slot::U, Slot::U]),
        ];
        let es: Vec<_> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
        let pairs: Vec<_> = kinds.iter().cloned().zip(es.iter()).collect();
        let jit = compile(&pairs, &ir.dag).expect("compile");
        let f_fn: PlainFn = jit.plain(&EntryKind::F).expect("F");
        let ju: PlainFn = jit.plain(&EntryKind::JacU).expect("JacU");
        let d2: DirFn = jit.dir(&kinds[2]).expect("Dir");
        for n in [0.0, -0.0, 1.0, 2.5, -1.0, 20.0, 10000.0, 10001.0, f64::NAN] {
            for x in [
                0.0,
                -0.0,
                0.5,
                -2.0,
                39.5,
                41.0,
                700.0,
                713.5,
                714.0,
                1e19,
                9.536036000000002e18,
                1e300,
                f64::MAX,
                f64::INFINITY,
                f64::NEG_INFINITY,
                f64::NAN,
            ] {
                let (xs, p, v) = ([x], [n, 0.0], [1.0, 1.0]);
                let (mut got, mut want) = ([0.0], [0.0]);
                // SAFETY: x has 1 value, p has 2 and out has 1 element.
                unsafe { f_fn(xs.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                eval(&ir.dag, &es[0].outputs, &xs, &p, &[], &mut want);
                assert!(same(got[0], want[0]), "{f} F n={n} x={x}: {got:?} {want:?}");
                // SAFETY: as above.
                unsafe { ju(xs.as_ptr(), p.as_ptr(), got.as_mut_ptr()) };
                eval(&ir.dag, &es[1].outputs, &xs, &p, &[], &mut want);
                assert!(
                    same(got[0], want[0]),
                    "{f} JacU n={n} x={x}: {got:?} {want:?}"
                );
                // SAFETY: as above, and v holds the two directions.
                unsafe { d2(xs.as_ptr(), p.as_ptr(), v.as_ptr(), got.as_mut_ptr()) };
                eval(&ir.dag, &es[2].outputs, &xs, &p, &v, &mut want);
                assert!(
                    same(got[0], want[0]),
                    "{f} d2 n={n} x={x}: {got:?} {want:?}"
                );
            }
        }
    }
}
