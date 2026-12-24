//! The emitted C calls `pc_math->besseli` and `pc_math->besselis` and gives the same bits as
//! `eval`. Skipped when gcc is not on PATH.

#[path = "common/mod.rs"]
mod common;

use common::{build_model, compile_c, compilers, gcc_version};
use pc_codegen::emit_c;
use pc_ir::eval::eval;
use pc_ir::{Entry, EntryKind};

#[test]
fn modified_bessel_matches_eval_in_aot() {
    let src = "par n=1\ninit x=1\nx'=besseli(n,x)+2*besselis(n,x+1)\ndone\n";
    let mut ir = build_model(src);
    let kinds = [EntryKind::F, EntryKind::JacU];
    let es: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let named: Vec<(String, &Entry)> = ["f", "ju"]
        .iter()
        .zip(&es)
        .map(|(n, e)| (n.to_string(), e))
        .collect();
    let c = emit_c(&ir, &named).expect("emit");
    assert!(c.contains("pc_math->besseli(") && c.contains("pc_math->besselis("));
    assert!(c.contains("(*besseli)(") && c.contains("(*besselis)("));
    // A file that does not call them keeps the table it had.
    let mut other = build_model("x'=besselj(1,x)\ndone\n");
    let e = other.entry(&EntryKind::F).expect("entry");
    let text = emit_c(&other, &[("f".to_string(), &e)]).expect("emit");
    assert!(!text.contains("besseli") && !text.contains("besselis"));
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT C test not run");
        return;
    }
    for cc in compilers() {
        let aot = compile_c(cc, "bessel_modified", &c);
        for n in [0.0, 1.0, 2.5, -1.0, 7.0, 10001.0] {
            for x in [
                -3.0,
                0.0,
                0.5,
                40.0,
                700.0,
                1e4,
                -9.536036000000002e18,
                1e300,
            ] {
                let p = [n, 0.0];
                for (name, e) in [("f", &es[0]), ("ju", &es[1])] {
                    let mut want = [f64::MAX];
                    eval(&ir.dag, &e.outputs, &[x], &p, &[], &mut want);
                    let mut got = [f64::MIN];
                    aot.call(name, &[x], &p, None, &mut got);
                    assert!(
                        got[0].to_bits() == want[0].to_bits()
                            || (got[0].is_nan() && want[0].is_nan()),
                        "{cc} {name} n={n} x={x}: aot {:?} eval {:?}",
                        got[0],
                        want[0]
                    );
                }
            }
        }
    }
}
