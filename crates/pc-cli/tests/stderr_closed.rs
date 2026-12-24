//! Error messages do not stop the program when stderr cannot be written, and no control
//! character of an argument or a path reaches the terminal.

#![cfg(target_os = "linux")]

#[allow(dead_code)]
mod common;

use std::fs::File;
use std::path::Path;
use std::process::{Command, Stdio};

use common::{code, run, stderr};

fn scratch() -> &'static Path {
    Path::new(env!("CARGO_TARGET_TMPDIR"))
}

const CASES: [(&[&str], i32); 5] = [
    (&["nope"], 2),
    (&["licenses", "--bogus"], 2),
    (&["dll-imports", "no_such_file.dll"], 1),
    (&["gpu", "nope"], 2),
    (
        &[
            "gpu",
            "selftest",
            "--backend",
            "cuda",
            "--device",
            "99",
            "--precision",
            "double",
        ],
        3,
    ),
];

#[test]
fn a_full_stderr_keeps_the_exit_code() {
    for (args, want) in CASES {
        let full = File::options().write(true).open("/dev/full").unwrap();
        let status = Command::new(env!("CARGO_BIN_EXE_pc-cli"))
            .args(args)
            .current_dir(scratch())
            .stdout(Stdio::null())
            .stderr(Stdio::from(full))
            .status()
            .unwrap();
        assert_eq!(status.code(), Some(want), "{args:?}");
    }
}

#[test]
fn control_characters_of_arguments_are_escaped() {
    let cases: [&[&str]; 3] = [
        &["--\u{1b}[31mX"],
        &["dll-imports", "no\u{1b}[31m.dll"],
        &["parse", "a.ode", "--\u{1b}]0;t\u{7}"],
    ];
    for args in cases {
        let o = run(scratch(), args);
        assert_ne!(code(&o), 0, "{args:?}");
        let err = stderr(&o);
        assert!(
            !err.chars().any(|c| c.is_control() && c != '\n'),
            "{args:?}: {err:?}"
        );
        assert!(err.contains("\\u{1b}"), "{args:?}: {err:?}");
    }
}
