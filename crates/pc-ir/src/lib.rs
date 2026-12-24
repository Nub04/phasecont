//! Expression DAG, common subexpression elimination and symbolic differentiation.
//!
//! `math` holds the scalar functions every evaluator shares (interpreter, JIT, AOT C)
//! and the `#[repr(C)]` shim table that compiled code calls through. `lower` turns a
//! checked `.ode` model into a DAG. `interp` walks the model directly with dual numbers
//! and serves as the independent f64 fallback.

// Unit tests may compute references with the std functions; engine code may not (clippy.toml).
#![cfg_attr(test, allow(clippy::disallowed_methods))]

pub mod aorpow;
mod bessel;
pub mod check;
pub mod complex;
pub mod ctlpow;
pub mod dag;
pub mod delays;
pub mod diff;
pub mod entry;
pub mod error;
pub mod eval;
pub mod hostmath;
pub mod interp;
pub mod lower;
pub mod machine;
pub mod math;
pub mod multi;

pub use delays::{DelaySlot, DelayTime};
pub use diff::{Wrt, d};
pub use entry::{Entry, EntryKind, SPARSE_ABOVE, Slot};
pub use error::{IrError, IrErrorKind, MAX_JOINED_BYTES, MAX_JOINED_ERRORS, join_messages};
pub use interp::{Dual, Fallback, Interp, Scalar, take_nesting_cut};
pub use lower::{
    IrModel, LowerStats, MAX_INLINE_WORK, MAX_TABLE_POINTS, MAX_TABLES, lower, lower_dde,
};
