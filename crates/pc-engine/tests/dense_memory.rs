//! A dense matrix that cannot be reserved is an error with the size in it, not an abort.

use pc_engine::{
    EngineError, EpSetup, ModelEval, Options, continue_ep, equilibrium, equilibrium_degenerate,
};
use pc_ir::EntryKind;
use std::sync::atomic::AtomicBool;

/// A model with `n` states. Its Jacobian cannot be reserved, so no entry is ever evaluated.
struct Huge(usize);

impl ModelEval for Huge {
    fn n(&self) -> usize {
        self.0
    }
    fn n_p(&self) -> usize {
        1
    }
    fn eval(
        &mut self,
        _kind: &EntryKind,
        _x: &[f64],
        _p: &[f64],
        _v: &[f64],
        _out: &mut [f64],
    ) -> Result<(), EngineError> {
        panic!("no entry can run before its output is reserved")
    }
}

/// `n * n` doubles here are 128 TiB, more than the address space.
const N: usize = 1 << 22;

fn named(e: EngineError) {
    let text = e.to_string();
    assert!(matches!(e, EngineError::BadProblem(_)), "{text}");
    assert!(text.contains("4194304 by 4194304"), "{text}");
    assert!(text.contains("140737488355328 bytes"), "{text}");
    assert!(text.contains("memory"), "{text}");
}

#[test]
fn an_equilibrium_run_names_the_size() {
    let setup = EpSetup::new(0, vec![0.0], vec![0.0; N]);
    let cancel = AtomicBool::new(false);
    let r = continue_ep(
        &mut Huge(N),
        &setup,
        &Options::default(),
        &cancel,
        &mut |_| {},
    );
    named(r.map(|_| ()).unwrap_err());
}

#[test]
fn the_single_solves_name_the_size() {
    let setup = EpSetup::new(0, vec![0.0], vec![0.0; N]);
    let o = Options::default();
    named(equilibrium(&mut Huge(N), &setup, &o).unwrap_err());
    named(equilibrium_degenerate(&mut Huge(N), &setup, &o).unwrap_err());
}
