//! `pc-cli latex`: render a figure or a table from a JSON document.

use std::path::Path;
use std::process::ExitCode;

use pc_latex::{Kind, render_value};
use serde_json::Value;

use crate::out;
use crate::text::to_stderr;

fn fail(message: &str) -> ExitCode {
    to_stderr(&format!("pc-cli: {message}\n"));
    ExitCode::from(1)
}

/// Whether the two paths name one file, by any spelling or link. A path that does not exist
/// names no file.
#[cfg(unix)]
fn same_file(a: &Path, b: &Path) -> bool {
    use std::os::unix::fs::MetadataExt;
    let id = |p| std::fs::metadata(p).map(|m| (m.dev(), m.ino())).ok();
    id(a).is_some_and(|a| id(b) == Some(a))
}

/// As above, but a second hard link is not seen: the standard library gives no file index here.
#[cfg(not(unix))]
fn same_file(a: &Path, b: &Path) -> bool {
    std::fs::canonicalize(a).is_ok_and(|a| std::fs::canonicalize(b).is_ok_and(|b| a == b))
}

/// The exit code 2 with a message when `output` is the file `input`. An output that does not
/// exist yet is not the input.
pub(crate) fn refuse_overwrite(input: &Path, output: &Path) -> Option<ExitCode> {
    if !same_file(input, output) {
        return None;
    }
    to_stderr(&format!(
        "pc-cli: the output {} is the input file, which would be lost; give another name\n",
        output.display()
    ));
    Some(ExitCode::from(2))
}

/// The exit code 2 with a message when `output` is `part`, a file that the input model includes.
pub(crate) fn refuse_overwrite_include(part: &Path, output: &Path) -> Option<ExitCode> {
    if !same_file(part, output) {
        return None;
    }
    to_stderr(&format!(
        "pc-cli: the output {} is a file that the model includes, which would be lost; give another name\n",
        output.display()
    ));
    Some(ExitCode::from(2))
}

/// Renders `file` as `kind`. `standalone` sets the document's `standalone` key. Nothing
/// is written unless the whole render succeeds.
pub fn latex(kind: Kind, file: &Path, target: Option<&Path>, standalone: bool) -> ExitCode {
    let text = match crate::text::read_input(file) {
        Ok(t) => t,
        Err(e) => return fail(&format!("cannot read {}: {e}", file.display())),
    };
    let mut doc: Value = match serde_json::from_str(&text) {
        Ok(v) => v,
        Err(e) => {
            return fail(&format!(
                "badInput: invalid JSON in {}: {e}",
                file.display()
            ));
        }
    };
    crate::text::warn_repeated_keys(file, &text);
    if standalone {
        match doc.as_object_mut() {
            Some(obj) => {
                obj.insert("standalone".to_string(), Value::Bool(true));
            }
            None => return fail("badInput: the document must be a JSON object"),
        }
    }
    let rendered = match render_value(kind, &doc) {
        Ok(r) => r,
        Err(e) => return fail(&format!("{}: {e}", e.kind().as_str())),
    };
    let Some(target) = target else {
        if !rendered.data_files.is_empty() {
            return fail("external data needs --out, so the data files have a folder to go to");
        }
        return out(&rendered.tex, 0);
    };
    // The renderer allows only `A-Za-z0-9_-` in the base name, so a data file name
    // cannot leave the folder of the output file.
    let dir = match target.parent() {
        Some(p) if !p.as_os_str().is_empty() => p,
        _ => Path::new("."),
    };
    let outputs = rendered.data_files.iter().map(|(name, _)| dir.join(name));
    for path in outputs.chain([target.to_path_buf()]) {
        if let Some(code) = refuse_overwrite(file, &path) {
            return code;
        }
    }
    for (name, content) in &rendered.data_files {
        let path = dir.join(name);
        if let Err(e) = std::fs::write(&path, content) {
            return fail(&format!("cannot write {}: {e}", path.display()));
        }
    }
    match std::fs::write(target, &rendered.tex) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => fail(&format!("cannot write {}: {e}", target.display())),
    }
}
