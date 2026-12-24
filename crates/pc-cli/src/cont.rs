//! The `cont` command: follow the branch or curve that a problem file describes.
//!
//! The problem file is read by hand from a `serde_json::Value`, so that every error can
//! name the key that is wrong. Unknown keys are errors. The run goes through
//! `pc_engine::Run`; the result goes to stdout as one JSON object and the special points
//! go to stderr, one line each.

use std::fmt::Write as _;
use std::io::Write as _;
use std::path::Path;
use std::process::ExitCode;

use pc_engine::{EngineError, Evaluator, Point, Run, RunState, SpecialPoint, StopReason};
use pckern::error::MAP_MODEL;
use pckern::json::problem::{Mode, ignored_run_keys, map_type_runs, parse_problem, with_name_kind};
use serde_json::{Value, json};

use crate::ircmd::{Prepared, prepare};
use crate::out;
use crate::text::{escaped, to_stderr, to_stderr_lines};

/// Exit code for a bad problem file.
const BAD_PROBLEM: u8 = 2;

/// `cont`: runs the problem and prints the result. See `CONT_HELP` for the exit codes.
pub fn cont(file: &Path, problem_file: &Path, fallback: bool) -> ExitCode {
    let text = match crate::text::read_input(problem_file) {
        Ok(t) => t,
        Err(e) => {
            to_stderr(&format!(
                "pc-cli: cannot read problem file {}: {e}\n",
                problem_file.display()
            ));
            return ExitCode::from(BAD_PROBLEM);
        }
    };
    let value: Value = match serde_json::from_str(&text) {
        Ok(v) => v,
        Err(e) => {
            to_stderr(&format!(
                "pc-cli: problem file {}: invalid JSON: {e}\n",
                problem_file.display()
            ));
            return ExitCode::from(BAD_PROBLEM);
        }
    };
    crate::text::warn_repeated_keys(problem_file, &text);
    let Prepared { loaded, ir, .. } = match prepare(file) {
        Ok(p) => p,
        Err(code) => return code,
    };
    // A map takes the problems that `map_type_runs` accepts, as `run_start` does (SPEC 8u,
    // 8v, 8w). A refused model exits 1, as `CONT_HELP` says.
    if loaded.info.kind == pc_ode::ModelKind::Map && !map_type_runs(&value) {
        to_stderr(&format!("pc-cli: {}: {MAP_MODEL}\n", file.display()));
        return ExitCode::from(1);
    }
    let problem = match parse_problem(&value, &ir, Mode::Cli) {
        Ok(p) => p,
        Err(msg) => {
            let msg = with_name_kind(msg, &loaded.info.symbols);
            to_stderr(&format!(
                "pc-cli: problem file {}: {msg}\n",
                problem_file.display()
            ));
            return ExitCode::from(BAD_PROBLEM);
        }
    };
    // Names of parameters ignore case, so two keys can set one parameter.
    if let Some(Value::Object(params)) = value.get("params") {
        let params: Vec<(String, f64)> = params
            .iter()
            .filter_map(|(name, v)| Some((name.clone(), v.as_f64()?)))
            .collect();
        crate::text::warn_same_parameter(&params);
    }
    let evaluator = if fallback {
        Evaluator::Fallback
    } else {
        Evaluator::Jit
    };
    // The IR that `prepare` lowered is the one the worker would lower again, so hand it
    // over. `--fallback` builds its interpreter from the tree, so it keeps the tree. The CLI
    // never carries a delay IR, so `lower` is the right lowering for the worker too.
    let source = if fallback {
        pc_engine::ModelSource::Tree {
            model: loaded.expanded.into(),
            info: loaded.info.into(),
        }
    } else {
        pc_engine::ModelSource::Lowered {
            lowered: std::sync::Arc::new(pc_engine::Lowered::new(
                &loaded.expanded,
                &loaded.info,
                ir,
            )),
            interp: None,
        }
    };
    let notes = ignored_run_keys(&value, problem.kind);
    let mut run = Run::start(problem.into_spec(source, evaluator));
    // `join` would consume the run and with it the branches, so block on `wait`, which joins
    // the worker thread and keeps the run. The worker sets the final state last.
    run.wait();
    let state = run.poll().state;
    report(&run, &state, &notes)
}

/// Most bytes of the JSON that are held before they go to stdout. A run that ended for lack of
/// memory has no room for the whole text.
const HELD: usize = 1 << 16;

/// Points of a continuation branch that are copied out of the run at a time.
const POINTS_AT_A_TIME: usize = 64;

/// Sends `text` to stdout and empties it once it holds [`HELD`] bytes. The first write error is
/// kept, and nothing is written after it.
fn spill(text: &mut Vec<u8>, failed: &mut Option<std::io::Error>) {
    if text.len() >= HELD {
        if failed.is_none() {
            *failed = std::io::stdout().lock().write_all(text).err();
        }
        text.clear();
    }
}

/// Prints the branches and the special points and picks the exit code.
///
/// The lines of stderr come first. The JSON is then written into a buffer that goes to stdout
/// piece by piece. A `serde_json::Value` per point would allocate eight map keys for each of the
/// points, which takes longer than the run itself on a small model. The keys come out in
/// alphabetical order, as `json!` printed them.
fn report(run: &Run, state: &RunState, notes: &[String]) -> ExitCode {
    // `notes`, warnings about the problem text, follow those of the first branch.
    let warnings_of = |b: usize| {
        let mut w = run.warnings(b);
        if b == 0 {
            w.extend_from_slice(notes);
        }
        w
    };
    let counts = run.poll().points;
    let mut err = String::new();
    for b in 0..counts.len() {
        let _ = writeln!(err, "branch {b}");
        for s in &run.specials(b) {
            let _ = writeln!(err, "{}", special_line(s));
        }
        for w in &warnings_of(b) {
            let _ = writeln!(err, "branch {b} warning: {}", escaped(w));
        }
        if let Some(StopReason::Error(e)) = &run.stop(b)
            && *e != EngineError::Cancelled
        {
            let _ = writeln!(err, "branch {b} stopped: {}", escaped(&e.to_string()));
        }
    }
    let code = match state {
        RunState::Done => 0,
        RunState::Failed(e) => {
            let _ = writeln!(err, "pc-cli: run failed: {}", escaped(&e.to_string()));
            1
        }
        RunState::Cancelled => {
            let _ = writeln!(err, "pc-cli: run cancelled");
            1
        }
        RunState::Panicked { message, location } => {
            let _ = writeln!(
                err,
                "pc-cli: engine panic at {}: {}",
                escaped(location),
                escaped(message)
            );
            1
        }
        RunState::Running => {
            let _ = writeln!(err, "pc-cli: run did not finish");
            1
        }
    };
    to_stderr_lines(&err);
    let mut text: Vec<u8> = Vec::with_capacity(2 * HELD);
    let mut failed = None;
    text.extend_from_slice(b"{\"branches\":[");
    for (b, &n) in counts.iter().enumerate() {
        if b > 0 {
            text.push(b',');
        }
        text.push(b'{');
        // A map EP or map curve run gives the k of F^k of each branch (SPEC 8y).
        if let Some(k) = run.iterate(b) {
            let _ = write!(text, "\"iterate\":{k},");
        }
        text.extend_from_slice(b"\"points\":[");
        if let Some(stride) = run.row_stride(b) {
            write_rows(&mut text, &mut failed, run, b, n, stride);
        } else {
            for start in (0..n).step_by(POINTS_AT_A_TIME) {
                let block = run.points(b, start, POINTS_AT_A_TIME.min(n - start));
                for (i, p) in block.iter().enumerate() {
                    if start + i > 0 {
                        text.push(b',');
                    }
                    write_point(&mut text, p);
                    spill(&mut text, &mut failed);
                }
            }
        }
        let specials = run.specials(b);
        let stop = run.stop(b);
        let warnings = warnings_of(b);
        // A panic leaves the placeholder stop on the branch it cut short.
        let cut_short =
            b + 1 == counts.len() && matches!(state, RunState::Panicked { .. } | RunState::Running);
        let stop_text = if cut_short {
            "error"
        } else {
            stop.as_ref().map_or("none", stop_name)
        };
        text.extend_from_slice(b"],\"specials\":");
        let specials_json: Vec<Value> = specials.iter().map(special_json).collect();
        let _ = serde_json::to_writer(&mut text, &specials_json);
        text.extend_from_slice(b",\"stop\":");
        let _ = serde_json::to_writer(&mut text, stop_text);
        text.extend_from_slice(b",\"warnings\":");
        let _ = serde_json::to_writer(&mut text, &warnings);
        text.push(b'}');
        spill(&mut text, &mut failed);
    }
    text.extend_from_slice(b"]}\n");
    if let Some(e) = failed {
        to_stderr(&format!("pc-cli: cannot write output: {e}\n"));
        return ExitCode::from(1);
    }
    out(&text, code)
}

/// The first `n` rows of the flat branch `b` of an IVP or ITER run (SPEC 8af-1) as point
/// objects, with the keys of [`write_point`] less `h`. They are read a block at a time so the
/// run is not copied whole.
fn write_rows(
    text: &mut Vec<u8>,
    failed: &mut Option<std::io::Error>,
    run: &Run,
    b: usize,
    n: usize,
    stride: usize,
) {
    const BLOCK: usize = 4096;
    let mut buf = vec![0.0; BLOCK.min(n) * stride];
    let mut start = 0;
    while start < n {
        let count = BLOCK.min(n - start);
        let got = match run.copy_rows(b, start, count, &mut buf[..count * stride]) {
            Ok(got) => got,
            Err(_) => break,
        };
        for row in buf[..got * stride].chunks_exact(stride) {
            if start > 0 {
                text.push(b',');
            }
            start += 1;
            text.extend_from_slice(b"{\"alpha\":");
            let _ = serde_json::to_writer(&mut *text, &row[0]);
            text.extend_from_slice(
                b",\"codim2\":[],\"eigenvalues\":[],\"mesh\":[],\"newton_iters\":0,\
                  \"tests\":[null,null,null],\"u\":",
            );
            let _ = serde_json::to_writer(&mut *text, &row[1..]);
            text.push(b'}');
            spill(text, failed);
        }
        if got < count {
            break;
        }
    }
}

/// One point as a JSON object with the keys in alphabetical order.
fn write_point(text: &mut Vec<u8>, p: &Point) {
    text.extend_from_slice(b"{\"alpha\":");
    let _ = serde_json::to_writer(&mut *text, &p.alpha);
    text.extend_from_slice(b",\"codim2\":");
    let _ = serde_json::to_writer(&mut *text, &p.codim2);
    text.extend_from_slice(b",\"eigenvalues\":");
    let _ = serde_json::to_writer(&mut *text, &p.eigenvalues);
    text.extend_from_slice(b",\"h\":");
    let _ = serde_json::to_writer(&mut *text, &p.h);
    text.extend_from_slice(b",\"mesh\":");
    let _ = serde_json::to_writer(&mut *text, &p.mesh);
    text.extend_from_slice(b",\"newton_iters\":");
    let _ = serde_json::to_writer(&mut *text, &p.newton_iters);
    text.extend_from_slice(b",\"tests\":");
    let _ = serde_json::to_writer(&mut *text, &p.tests);
    text.extend_from_slice(b",\"u\":");
    let _ = serde_json::to_writer(&mut *text, &p.u);
    text.push(b'}');
}

/// A stable name for each stop reason.
pub(crate) fn stop_name(s: &StopReason) -> &'static str {
    match s {
        StopReason::End => "end",
        StopReason::MaxSteps => "max_steps",
        StopReason::Bounds => "bounds",
        StopReason::StepTooSmall => "step_too_small",
        StopReason::Singular => "singular",
        StopReason::Cancelled | StopReason::Error(EngineError::Cancelled) => "cancelled",
        StopReason::Error(_) => "error",
    }
}

fn special_json(s: &SpecialPoint) -> Value {
    json!({
        "label": s.label,
        "index": s.index,
        "u": s.point.u,
        "alpha": s.point.alpha,
        "eigenvalues": s.point.eigenvalues,
        "mesh": s.point.mesh,
        "coefficient": s.extras.coefficient,
        "coefficient2": s.extras.coefficient2,
        "coefficients": s.extras.values.iter().map(|(k, v)| (k.clone(), json!(v))).collect::<serde_json::Map<_, _>>(),
        "omega": s.extras.omega,
        "normalization": s.extras.normalization,
        "refined": s.extras.refined,
    })
}

/// `%e` as C prints it: six decimals and an exponent with a sign and two digits.
fn fmt_e(x: f64) -> String {
    if !x.is_finite() {
        return x.to_string();
    }
    let s = format!("{x:.6e}");
    match s.split_once('e') {
        Some((mant, exp)) => {
            let exp: i32 = exp.parse().unwrap_or(0);
            let sign = if exp < 0 { '-' } else { '+' };
            format!("{mant}e{sign}{:02}", exp.abs())
        }
        None => s,
    }
}

/// One stderr line, for example `LP  index 57  a=  1.000000e+00  free=0.000000e+00`.
/// Fields that the point does not have are left out.
fn special_line(s: &SpecialPoint) -> String {
    let mut line = format!("{:<2}  index {}", s.label, s.index);
    if let Some(c) = s.extras.coefficient {
        let name = match s.label.as_str() {
            "LP" => "a",
            "H" => "l1",
            _ => "coef",
        };
        let _ = write!(line, "  {name}={:>14}", fmt_e(c));
    }
    if let Some(w) = s.extras.omega {
        let _ = write!(line, "  omega= {}", fmt_e(w));
    }
    let _ = write!(line, "  free={}", fmt_e(s.point.alpha));
    line
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exponent_format_follows_c() {
        assert_eq!(fmt_e(1.0), "1.000000e+00");
        assert_eq!(fmt_e(-2.5e-3), "-2.500000e-03");
        assert_eq!(fmt_e(0.0), "0.000000e+00");
        assert_eq!(fmt_e(1.5e120), "1.500000e+120");
        assert_eq!(fmt_e(f64::NAN), "NaN");
    }

    #[test]
    fn stderr_line_layout() {
        use pc_engine::{Extras, Point};
        let point = Point {
            u: vec![0.0],
            alpha: 0.0,
            tangent: vec![],
            eigenvalues: vec![],
            tests: [f64::NAN; 3],
            codim2: Vec::new(),
            h: 0.0,
            newton_iters: 0,
            mesh: Vec::new(),
        };
        let lp = SpecialPoint {
            label: "LP".into(),
            index: 57,
            point: point.clone(),
            extras: Extras {
                coefficient: Some(1.0),
                ..Extras::default()
            },
        };
        assert_eq!(
            special_line(&lp),
            "LP  index 57  a=  1.000000e+00  free=0.000000e+00"
        );
        let h = SpecialPoint {
            label: "H".into(),
            index: 3,
            point: point.clone(),
            extras: Extras {
                coefficient: Some(-2.0),
                omega: Some(1.0),
                ..Extras::default()
            },
        };
        assert_eq!(
            special_line(&h),
            "H   index 3  l1= -2.000000e+00  omega= 1.000000e+00  free=0.000000e+00"
        );
        let bp = SpecialPoint {
            label: "BP".into(),
            index: 9,
            point,
            extras: Extras::default(),
        };
        assert_eq!(special_line(&bp), "BP  index 9  free=0.000000e+00");
    }
}
