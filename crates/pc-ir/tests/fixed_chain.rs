//! A long chain of fixed quantities is not a nested formula, and a map with a
//! `delay` says what to write instead.

use pc_ir::{IrError, IrModel, lower};
use pc_ode::{FileId, MapLoader, SourceMap, load};

fn lowered(src: &str) -> Result<IrModel, Vec<IrError>> {
    let mut map = SourceMap::new();
    let file: FileId = map.add("m.ode", src);
    let l = load(file, &mut map, &mut MapLoader::new());
    lower(&l.expanded, &l.info)
}

/// `w1=x+1`, `w2=w1+1`, ... and `x'=-wN`.
fn chain(n: usize, kind: &str) -> String {
    let mut src = format!("{kind}w1=x+1\n");
    for i in 2..=n {
        src.push_str(&format!("{kind}w{i}=w{}+1\n", i - 1));
    }
    src.push_str(&format!("x'=-w{n}\ndone\n"));
    src
}

#[test]
fn a_long_chain_of_fixed_quantities_loads() {
    for (n, kind) in [(600, ""), (5000, ""), (2000, "!")] {
        // A derived parameter cannot read a state, so its chain starts at a number.
        let src = if kind == "!" {
            chain(n, kind).replacen("!w1=x+1", "!w1=1", 1)
        } else {
            chain(n, kind)
        };
        let ir = lowered(&src).unwrap_or_else(|e| panic!("{n} {kind}: {:?}", &e[..1]));
        let mut out = [f64::NAN];
        let p: Vec<f64> = vec![0.0; ir.param_names.len() + 1];
        pc_ir::machine::try_eval(&ir.dag, &ir.f, &[0.5], &p, &[], &mut out).expect("evaluates");
        let base = if kind == "!" { 0.0 } else { 0.5 };
        assert_eq!(out[0], -(base + n as f64), "{n} {kind}");
    }
}

#[test]
fn a_chain_of_functions_keeps_the_depth_error() {
    // Functions that call functions still nest, and keep their limit.
    let mut src = String::from("f0(u)=u+1\n");
    for i in 1..1200 {
        src.push_str(&format!("f{i}(u)=f{}(u)+1\n", i - 1));
    }
    src.push_str("x'=-f1199(x)\ndone\n");
    let errors = lowered(&src).map(|_| ()).expect_err("too deep");
    assert!(
        errors[0].message.contains("nested too deeply"),
        "{errors:?}"
    );
}

#[test]
fn a_delay_in_a_map_names_the_lag_variable() {
    let errors = lowered("x(t+1)=delay(x,1)\ndone\n")
        .map(|_| ())
        .expect_err("no delay in a map");
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0].message.contains("y(t+1)=x"),
        "{}",
        errors[0].message
    );
}
