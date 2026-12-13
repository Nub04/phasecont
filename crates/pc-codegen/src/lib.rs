//! Emitters for C, CUDA C, OpenCL C and Metal Shading Language code.

mod c;
pub mod kernel;
pub mod sha256;

pub use c::{CNameError, EmittedC, c_ident, emit_c, emit_c_tagged, fnv1a64};

#[cfg(test)]
mod c_tests;
