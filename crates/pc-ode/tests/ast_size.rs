//! The parser keeps one `Stmt` per statement, full-line comments included, so
//! the size of `Stmt` sets the memory of a long file. A 16 MiB file of bare
//! `#` lines has 8 million of them. The large fields of `StmtKind` are boxed
//! for this reason. A load near the token limit holds one `Expr` per name,
//! number and operator, so the sizes of `Expr`, `Ident` and `Token` set its
//! memory too. Run with `--nocapture` to print them.

use pc_ode::Token;
use pc_ode::ast::{Comment, Entry, Expr, Ident, Index, Stmt, StmtKind, Value};
use pc_ode::span::Span;
use std::mem::size_of;

#[test]
fn a_statement_stays_small() {
    let sizes = [
        ("Span", size_of::<Span>()),
        ("Token", size_of::<Token>()),
        ("Index", size_of::<Index>()),
        ("Ident", size_of::<Ident>()),
        ("Expr", size_of::<Expr>()),
        ("Value", size_of::<Value>()),
        ("Entry", size_of::<Entry>()),
        ("Comment", size_of::<Comment>()),
        ("StmtKind", size_of::<StmtKind>()),
        ("Stmt", size_of::<Stmt>()),
    ];
    for (name, size) in sizes {
        println!("size_of {name:9} {size:4} B");
    }
    // Ceilings at the sizes of 2026-12-06 (u32 spans, boxed index forms and call names, name
    // and number tokens without their key or value).
    for (name, size, ceiling) in [
        ("Stmt", size_of::<Stmt>(), 176),
        ("Expr", size_of::<Expr>(), 64),
        ("Ident", size_of::<Ident>(), 56),
        ("Token", size_of::<Token>(), 16),
    ] {
        assert!(size <= ceiling, "{name} is {size} bytes, over {ceiling}");
    }
}
