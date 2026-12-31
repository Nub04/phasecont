//! Only `arg1` to `arg9` name an argument by position. A name such as `arg01` or `arg10` is an
//! ordinary name in a function body too: the checker, the lowering, the interpreter and the
//! delay reader read it as what the model declares.

use pc_ir::{Interp, IrModel, lower, lower_dde, machine};
use pc_ode::{MapLoader, Severity, SourceMap, load};

fn loaded(src: &str) -> pc_ode::Loaded {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    l
}

fn lowered_f(ir: &IrModel, x: f64, p: &[f64]) -> f64 {
    let mut out = [f64::NAN];
    machine::try_eval(&ir.dag, &ir.f, &[x], p, &[], &mut out).expect("evaluates");
    out[0]
}

fn model(name: &str) -> String {
    format!("par {name}=5\nf(u)=u+{name}\nx'=f(x)\ndone\n")
}

fn lowering_reads_the_parameter(name: &str) {
    let l = loaded(&model(name));
    let ir = lower(&l.expanded, &l.info).expect("lowers");
    assert_eq!(lowered_f(&ir, 2.0, &[5.0, 0.0]), 7.0, "{name}");
}

fn interpreter_reads_the_parameter(name: &str) {
    let l = loaded(&model(name));
    let ir = lower(&l.expanded, &l.info).expect("lowers");
    let it = Interp::new(&l.expanded, &l.info, &ir);
    let mut out = [f64::NAN];
    it.try_eval(&[2.0_f64], &[5.0, 0.0], &mut out, &mut [])
        .expect("evaluates");
    assert_eq!(out[0], 7.0, "{name}");
}

/// The delay reader takes `name` as the delay time inside a function body.
fn delay_time_is_the_parameter(name: &str) {
    let l = loaded(&format!(
        "par {name}=1\nf(u)=u+delay(x,{name})\nx'=-f(x)\ndone\n"
    ));
    let ir = lower_dde(&l.expanded, &l.info);
    assert!(ir.is_ok(), "{name}: {:?}", ir.err());
}

/// The delay reader takes `name` as the delayed state inside a function body.
fn delayed_name_is_the_state(name: &str) {
    let l = loaded(&format!(
        "par tau=1\nf(u)=u+delay({name},tau)\n{name}'=-f({name})\ndone\n"
    ));
    let ir = lower_dde(&l.expanded, &l.info);
    assert!(ir.is_ok(), "{name}: {:?}", ir.err());
}

macro_rules! cases {
    ($($module:ident => $name:literal),* $(,)?) => {$(
        mod $module {
            #[test]
            fn lowering() {
                super::lowering_reads_the_parameter($name);
            }

            #[test]
            fn interpreter() {
                super::interpreter_reads_the_parameter($name);
            }

            #[test]
            fn delay_time() {
                super::delay_time_is_the_parameter($name);
            }

            #[test]
            fn delayed_state() {
                super::delayed_name_is_the_state($name);
            }
        }
    )*};
}

cases! {
    control => "q",
    arg01 => "arg01",
    arg001 => "arg001",
    arg00 => "arg00",
    arg10 => "arg10",
    arg010 => "arg010",
}
