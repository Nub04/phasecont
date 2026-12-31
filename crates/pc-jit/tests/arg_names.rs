//! A parameter named like a position with more digits (`arg01`, `arg10`) is read as the
//! parameter by compiled code.

use pc_ir::{EntryKind, lower};
use pc_jit::CompiledModel;
use pc_ode::{MapLoader, Severity, SourceMap, load};

fn compiled_code_reads_the_parameter(name: &str) {
    let src = format!("par {name}=5\nf(u)=u+{name}\nx'=f(x)\ndone\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.iter().all(|d| d.severity != Severity::Error));
    let ir = lower(&l.expanded, &l.info).expect("lowers");
    let mut cm = CompiledModel::new(ir);
    assert!(cm.entry(&EntryKind::F).is_ok(), "{name}: F is compiled");
    let mut out = [f64::NAN];
    cm.call(&EntryKind::F, &[2.0], &[5.0, 0.0], &[], &mut out)
        .expect("evaluates");
    assert_eq!(out[0], 7.0, "{name}");
}

#[test]
fn control() {
    compiled_code_reads_the_parameter("q");
}

#[test]
fn arg01() {
    compiled_code_reads_the_parameter("arg01");
}

#[test]
fn arg001() {
    compiled_code_reads_the_parameter("arg001");
}

#[test]
fn arg00() {
    compiled_code_reads_the_parameter("arg00");
}

#[test]
fn arg10() {
    compiled_code_reads_the_parameter("arg10");
}

#[test]
fn arg010() {
    compiled_code_reads_the_parameter("arg010");
}
