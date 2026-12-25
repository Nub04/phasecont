//! `ensemble --bench` with more members than memory ends with a message, not with an abort.

// The address space limit is set with the shell's `ulimit -v`.
#![cfg(target_os = "linux")]

use std::process::Command;

#[test]
fn a_benchmark_too_large_for_memory_says_what_it_needs() {
    // The starting states of 100000000 members: 40 and 2 values of 8 bytes each, under a
    // limit of about 1.4 GB.
    for (case, gigabytes) in [("l96-40", "32.0 GB"), ("vdp-rk4", "1.6 GB")] {
        let out = Command::new("sh")
            .args(["-c", "ulimit -v 1400000 && exec \"$0\" \"$@\""])
            .arg(env!("CARGO_BIN_EXE_pc-cli"))
            .args([
                "ensemble",
                "--bench",
                "--members",
                "100000000",
                "--case",
                case,
            ])
            .env("RAYON_NUM_THREADS", "2")
            .output()
            .unwrap();
        let stderr = String::from_utf8_lossy(&out.stderr);
        assert_eq!(
            out.status.code(),
            Some(1),
            "{case}: {:?} {stderr}",
            out.status
        );
        for want in ["100000000 members", case, gigabytes, "--members"] {
            assert!(stderr.contains(want), "{case}: {want}: {stderr}");
        }
        assert!(out.stdout.is_empty(), "{case}");
    }
}
