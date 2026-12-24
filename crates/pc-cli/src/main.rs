//! Headless runner: parse models, run session JSON files, run benchmarks.

mod args;
mod cont;
mod ddebranch;
mod ddecmd;
mod ddecycle;
mod ddeeq;
mod ddehh;
mod ddehopf;
mod ddelyap;
mod ddezh;
mod dllimports;
mod ensemble;
mod fpreset;
mod gpu;
mod ircmd;
mod latexcmd;
mod licenses;
mod pe;
mod text;

use std::ffi::OsString;
use std::io::Write as _;
use std::path::Path;
use std::process::ExitCode;
use std::sync::atomic::{AtomicBool, Ordering};

use args::{Command, HELP, USAGE, parse_args};
use pc_cli::session::{ReplayOptions, Session, replay};
use pc_ode::{Expanded, FsLoader, Severity, SourceMap, load_expanded};

/// The option that lifts the limit on where `#include` and the `model` key may read.
pub(crate) const ALLOW_OUTSIDE: &str = "--allow-outside-includes";

/// Set when `--allow-outside-includes` was given.
static ALLOW_OUTSIDE_INCLUDES: AtomicBool = AtomicBool::new(false);

/// Removes `--allow-outside-includes` from the arguments (before a `--`), so it works
/// with every command, and records it. Returns the other arguments.
fn take_allow_outside(args: impl Iterator<Item = OsString>) -> Vec<OsString> {
    let mut rest = Vec::new();
    let mut plain = false;
    for arg in args {
        if !plain && arg == "--" {
            plain = true;
        }
        if !plain && arg == ALLOW_OUTSIDE {
            ALLOW_OUTSIDE_INCLUDES.store(true, Ordering::Relaxed);
        } else {
            rest.push(arg);
        }
    }
    rest
}

fn main() -> ExitCode {
    match parse_args(take_allow_outside(std::env::args_os().skip(1))) {
        Ok(Command::Help) => out(HELP, 0),

        Ok(Command::ToolHelp(text)) => out(text, 0),
        Ok(Command::Version) => out(concat!("pc-cli ", env!("CARGO_PKG_VERSION"), "\n"), 0),
        Ok(Command::Parse { file, json }) => parse(&file, json),
        Ok(Command::Ir { file }) => ircmd::ir(&file),
        Ok(Command::CheckDerivs { file, points, seed }) => ircmd::check_derivs(&file, points, seed),
        Ok(Command::EmitC { file, out }) => ircmd::emit_c(&file, out.as_deref()),
        Ok(Command::DllImports { file }) => dllimports::dll_imports(&file),
        Ok(Command::Licenses {
            targets,
            package,
            out,
            overrides,
        }) => licenses::licenses(&targets, &package, &out, overrides.as_deref()),
        Ok(Command::Latex {
            kind,
            file,
            out,
            standalone,
        }) => latexcmd::latex(kind, &file, out.as_deref(), standalone),
        Ok(Command::Cont {
            file,
            problem,
            fallback,
        }) => cont::cont(&file, &problem, fallback),
        Ok(Command::DdeRoots { file }) => ddecmd::dde_roots(&file),
        Ok(Command::DdeEq { file }) => ddeeq::dde_eq(&file),
        Ok(Command::DdeBranch { file }) => ddebranch::dde_branch(&file),
        Ok(Command::DdeHopf { file }) => ddehopf::dde_hopf(&file),
        Ok(Command::DdeCycle { file }) => ddecycle::dde_cycle(&file),
        Ok(Command::DdeLyap { file }) => ddelyap::dde_lyap(&file),
        Ok(Command::DdeZh { file }) => ddezh::dde_zh(&file),
        Ok(Command::DdeHh { file }) => ddehh::dde_hh(&file),
        Ok(Command::GpuList) => gpu::list(),
        Ok(Command::GpuSelftest {
            backend,
            device,
            precision,
        }) => gpu::selftest(backend, device, precision),
        Ok(Command::Ensemble { file, job }) => ensemble::ensemble(&file, &job),
        Ok(Command::EnsembleBench { members, cases }) => ensemble::bench(&members, &cases),
        Ok(Command::SessionReplay {
            file,
            tol,
            fallback,
        }) => session_replay(&file, tol, fallback),
        Err(e) => {
            text::to_stderr(&format!("pc-cli: {}\n", e.0));
            text::to_stderr_lines(&format!("{USAGE}\n"));
            ExitCode::from(2)
        }
    }
}

/// Writes `text` to stdout and returns `code`. A failed write exits 1 with a
/// message on stderr.
fn out(text: &(impl AsRef<[u8]> + ?Sized), code: u8) -> ExitCode {
    let mut stdout = std::io::stdout().lock();
    match stdout
        .write_all(text.as_ref())
        .and_then(|()| stdout.flush())
    {
        Ok(()) => ExitCode::from(code),
        Err(e) => {
            let _ = writeln!(std::io::stderr(), "pc-cli: cannot write output: {e}");
            ExitCode::from(1)
        }
    }
}

/// Replays a session file and prints the JSON report. Exit code 0 when every run passes, 1
/// when one does not, 2 when the file is not a version 1 or 2 session or its model does not load
/// or does not match the stored hash.
fn session_replay(file: &Path, tol: f64, fallback: bool) -> ExitCode {
    let session = match Session::read(file) {
        Ok(s) => s,
        Err(e) => {
            text::to_stderr(&format!("pc-cli: {e}\n"));
            return ExitCode::from(2);
        }
    };
    match replay(&session, ReplayOptions { tol, fallback }) {
        Ok(report) => {
            if report.runs.is_empty() {
                text::to_stderr("pc-cli: the session holds no runs, so nothing was replayed\n");
            }
            let mut text = serde_json::to_string_pretty(&report.to_json())
                .unwrap_or_else(|e| format!("{{\"error\":\"{e}\"}}"));
            text.push('\n');
            out(&text, u8::from(!report.pass()))
        }
        Err(e) => {
            text::to_stderr(&format!("pc-cli: {e}\n"));
            ExitCode::from(2)
        }
    }
}

/// Reads and loads `file` and its includes. Includes are limited to the folder tree of
/// `file` unless `--allow-outside-includes` was given. An unreadable file prints a
/// message on stderr and gives exit code 1 as the error.
fn load_file(file: &Path) -> Result<(SourceMap, Expanded), ExitCode> {
    load_file_in(file, file.parent().unwrap_or(Path::new("")), false)
}

/// Like [`load_file`], with the include limit set to the folder tree `root`. When
/// `check_top` is true the top file must lie under `root` too (the `model` key of a
/// problem file); otherwise the user named it and it may be anywhere.
fn load_file_in(
    file: &Path,
    root: &Path,
    check_top: bool,
) -> Result<(SourceMap, Expanded), ExitCode> {
    let mut map = SourceMap::new();
    let mut loader = FsLoader::new();
    if !ALLOW_OUTSIDE_INCLUDES.load(Ordering::Relaxed) {
        let hint = format!("; pass {ALLOW_OUTSIDE} to allow files outside it");
        let limited = loader.confine_to(root, &hint).and_then(|()| {
            if check_top {
                loader.check_inside(file)
            } else {
                Ok(())
            }
        });
        if let Err(e) = limited {
            text::to_stderr(&format!("pc-cli: cannot read {e}\n"));
            return Err(ExitCode::from(1));
        }
    }
    // The `model` key is text from a file, and opening a named pipe would wait for a writer.
    // A top file that the user names may be a pipe, such as /dev/stdin.
    if check_top && std::fs::metadata(file).is_ok_and(|m| !m.is_file()) {
        text::to_stderr(&format!(
            "pc-cli: cannot read {}: not a regular file\n",
            file.display()
        ));
        return Err(ExitCode::from(1));
    }
    // One read path for the top file and its includes: strict UTF-8, so
    // invalid bytes are a read error, never replaced.
    let top = match loader.load_top(&mut map, file) {
        Ok(id) => id,
        Err(e) => {
            text::to_stderr(&format!("pc-cli: cannot read {e}\n"));
            return Err(ExitCode::from(1));
        }
    };
    let loaded = load_expanded(top, &mut map, &mut loader);
    Ok((map, loaded))
}

fn parse(file: &Path, json: bool) -> ExitCode {
    let shown = file.to_string_lossy();
    let (map, loaded) = match load_file(file) {
        Ok(v) => v,
        Err(code) => return code,
    };
    let report = if json {
        pckern::json::diag::render(&shown, &map, &loaded)
    } else {
        text::render(&map, &loaded)
    };
    let failed = loaded
        .diagnostics
        .iter()
        .any(|d| d.severity == Severity::Error);
    out(&report, u8::from(failed))
}
