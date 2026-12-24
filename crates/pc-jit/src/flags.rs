//! Cranelift settings and the host ISA.

use crate::{JitError, cl};
use cranelift_codegen::isa::OwnedTargetIsa;
use cranelift_codegen::settings::{self, Configurable};

/// The host ISA with the flags from spike S2. Nothing here enables a fused multiply-add.
pub(crate) fn host_isa(single_pass: bool) -> Result<OwnedTargetIsa, JitError> {
    let mut fb = settings::builder();
    let mut flags = vec![
        ("opt_level", "speed"),
        ("use_colocated_libcalls", "false"),
        // Windows grows the stack through a guard page, so frames over 4 KiB need
        // probes. Nothing provides __cranelift_probestack, so probe inline.
        ("enable_probestack", "true"),
        ("probestack_strategy", "inline"),
    ];
    // is_pic is an x86_64 setting here; other hosts keep Cranelift's default.
    if cfg!(target_arch = "x86_64") {
        flags.push(("is_pic", "true"));
    }
    // Cranelift checks its own IR by default, which takes about a tenth of a one-step run.
    // The check does not change the code, so only debug builds, and so the tests, keep it.
    if !cfg!(debug_assertions) {
        flags.push(("enable_verifier", "false"));
    }
    // For a large function: see [`crate::lower::SINGLE_PASS_ABOVE`].
    if single_pass {
        flags.push(("regalloc_algorithm", "single_pass"));
    }
    for (k, v) in flags {
        cl(k, fb.set(k, v))?;
    }
    let isa = cl("host ISA", cranelift_native::builder())?;
    cl("ISA flags", isa.finish(settings::Flags::new(fb)))
}

/// The target triple and the ISA flags that `host_isa` picks on this machine, one string.
/// Code and frame sizes are only comparable between hosts with the same fingerprint.
pub fn host_fingerprint() -> Result<String, JitError> {
    let isa = host_isa(false)?;
    let mut s = isa.triple().to_string();
    for v in isa.isa_flags() {
        s.push(' ');
        s.push_str(&v.to_string());
    }
    Ok(s)
}
