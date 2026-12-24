//! The model that a delay problem file names must be a regular file.

#![cfg(unix)]

#[allow(dead_code)]
mod common;

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("pipe_model");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn a_named_pipe_as_the_model_is_refused() {
    let dir = scratch();
    let pipe = dir.join("pipe.ode");
    if !pipe.exists() {
        assert!(
            Command::new("mkfifo")
                .arg(&pipe)
                .status()
                .unwrap()
                .success()
        );
    }
    std::fs::write(
        dir.join("problem.json"),
        r#"{"model":"pipe.ode","params":{},"x0":[0.0],"n":10,"re_min":-2}"#,
    )
    .unwrap();
    for extra in [None, Some("--allow-outside-includes")] {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pc-cli"))
            .args(["dde-eq", "problem.json"])
            .args(extra)
            .current_dir(&dir)
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let t = Instant::now();
        while child.try_wait().unwrap().is_none() {
            if t.elapsed() > Duration::from_secs(20) {
                child.kill().unwrap();
                child.wait().unwrap();
                panic!("{extra:?}: pc-cli waits for the pipe");
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let o = child.wait_with_output().unwrap();
        let err = String::from_utf8_lossy(&o.stderr);
        assert_eq!(o.status.code(), Some(1), "{extra:?}: {err}");
        assert!(err.contains("not a regular file"), "{extra:?}: {err}");
    }
}
