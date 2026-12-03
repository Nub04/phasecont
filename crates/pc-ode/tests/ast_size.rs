//! The parser keeps one `Stmt` per statement, full-line comments included, so
//! the size of `Stmt` sets the memory of a long file. A 16 MiB file of bare
//! `#` lines has 8 million of them. The large fields of `StmtKind` are boxed
//! for this reason; 248 bytes is the size with them boxed.

use pc_ode::ast::{Expr, Ident, Stmt, StmtKind, Value};
use std::mem::size_of;

#[test]
fn a_statement_stays_small() {
    eprintln!(
        "Stmt {} StmtKind {} Ident {} Value {} Expr {}",
        size_of::<Stmt>(),
        size_of::<StmtKind>(),
        size_of::<Ident>(),
        size_of::<Value>(),
        size_of::<Expr>()
    );
    assert!(
        size_of::<Stmt>() <= 248,
        "Stmt is {} bytes",
        size_of::<Stmt>()
    );
}
