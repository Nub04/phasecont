//! Helpers shared by the integration tests that run the `pc-cli` binary.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::Mutex;

/// Runs the binary in `dir` with `args`.
pub fn run(dir: &Path, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_pc-cli"))
        .args(args)
        .current_dir(dir)
        .output()
        .expect("cannot run pc-cli")
}

pub fn stdout(o: &Output) -> String {
    String::from_utf8(o.stdout.clone()).expect("stdout is UTF-8")
}

pub fn stderr(o: &Output) -> String {
    String::from_utf8(o.stderr.clone()).expect("stderr is UTF-8")
}

pub fn code(o: &Output) -> i32 {
    o.status.code().expect("pc-cli was killed by a signal")
}

/// Writes `text` to a file called `name` in `dir`, which tests that run in parallel share,
/// and returns its path. The text goes to a file of its own first and is renamed over `name`,
/// so that a reader never sees a half-written file. A file this process already wrote with the
/// same text is left alone: on Windows, replacing a file that another test's run has open can
/// make that run resolve it outside the folder and refuse it.
#[allow(dead_code)] // not every test file that has this module calls it
pub fn write_shared(dir: &Path, name: &str, text: &str) -> String {
    static WRITTEN: Mutex<BTreeMap<PathBuf, String>> = Mutex::new(BTreeMap::new());
    let path = dir.join(name);
    let mut written = WRITTEN.lock().unwrap_or_else(|e| e.into_inner());
    if written.get(&path).map(String::as_str) != Some(text) {
        let tmp = dir.join(format!("{name}.{:?}.tmp", std::thread::current().id()));
        std::fs::write(&tmp, text).unwrap();
        std::fs::rename(&tmp, &path).unwrap();
        written.insert(path.clone(), text.to_string());
    }
    path.to_string_lossy().into_owned()
}
