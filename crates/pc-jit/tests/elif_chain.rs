//! An else-if chain in a model with a recursive call, where the code of each level holds the
//! level before it twice. Above a size the entry is not compiled and is evaluated on the DAG,
//! which gives the bits of compiled code.

use pc_ir::eval::try_eval_entry;
use pc_ir::{EntryKind, Slot, lower};
use pc_jit::CompiledModel;
use pc_ode::{MapLoader, Severity, SourceMap, load};

fn chain(levels: usize) -> String {
    let mut s = String::from("halve(z,c)=if(z>1.5)then(halve(z/2,c+1))else(c)\npar a=2\n");
    s.push_str("s0=halve(u+4,0)*u*u\n");
    for i in 1..=levels {
        let j = i - 1;
        s.push_str(&format!(
            "s{i}=if(u>{i})then(s{j})else(if(u>0)then(s{j})else(0))\n"
        ));
    }
    s.push_str(&format!("u'=s{levels}-a*u\ndone\n"));
    s
}

/// Every entry of the chain against the DAG evaluator, bit for bit. `compiled` says whether
/// F, JacU and the second derivative have compiled code. JacP does not read the chain.
fn check(levels: usize, compiled: bool) {
    let src = chain(levels);
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.iter().all(|d| d.severity != Severity::Error));
    let mut ir = lower(&l.expanded, &l.info).expect("lowers");
    let kinds = [
        EntryKind::F,
        EntryKind::JacU,
        EntryKind::JacP,
        EntryKind::Dir(vec![Slot::U, Slot::U]),
    ];
    let entries: Vec<_> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let mut cm = CompiledModel::new(ir);
    for kind in &kinds {
        let code = compiled || *kind == EntryKind::JacP;
        assert_eq!(cm.entry(kind).is_ok(), code, "{levels} levels, {kind:?}");
    }
    for u in [-1.0, 0.5, 2.5, 30.0] {
        for (kind, entry) in kinds.iter().zip(&entries) {
            let v = match kind {
                EntryKind::Dir(slots) => vec![1.0; slots.len()],
                _ => Vec::new(),
            };
            let p = [2.0, 0.0];
            let mut got = vec![f64::NAN; entry.outputs.len()];
            cm.call(kind, &[u], &p, &v, &mut got).expect("evaluates");
            let mut want = vec![f64::NAN; entry.outputs.len()];
            try_eval_entry(&cm.ir().dag, entry, &[u], &p, &v, &mut want).expect("dag");
            let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
            assert_eq!(bits(&got), bits(&want), "{levels} levels, {kind:?}, u={u}");
        }
    }
}

/// A short chain is compiled, and the two evaluators agree on it.
#[test]
fn a_short_chain_is_compiled() {
    check(6, true);
}

/// Forty levels would be about 10^12 instructions.
#[test]
fn a_long_chain_loads_and_runs() {
    check(40, false);
}
