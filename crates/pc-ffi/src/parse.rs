//! Parsing a model on its own thread and shaping the diagnostics for the C ABI.

use pc_ode::lexer::{TOO_MANY_LINES, TOO_MANY_TOKENS};
use std::sync::Arc;

use pc_ode::{FileId, MapLoader, SourceLoader, SourceMap, load_expanded};
use serde_json::{Value, json};

use crate::barrier::guarded;
use crate::error::{Error, Result};
use crate::json::diag;
use crate::model::Names;
use crate::sets;
use crate::sha256::sha256_hex;

/// Diagnostics returned across the ABI. The rest are counted in `omitted`.
pub const MAX_ABI_DIAGNOSTICS: usize = 1000;

/// The largest model text the ABI accepts, the same cap as the files that
/// `pc-cli` reads.
pub const MAX_MODEL_TEXT: usize = pc_ode::MAX_FILE_BYTES;

/// The parser and the lowering recurse on nested expressions.
const PARSE_STACK: usize = 8 * 1024 * 1024;

/// The name the model text goes by in diagnostics. MATLAB swaps in the real path.
const FILE_NAME: &str = "model.ode";

/// A loaded model without its expanded tree, which the parse thread drops (SPEC 8aj-1).
pub(crate) struct Parsed {
    pub names: Names,
    pub lowered: pc_engine::Lowered,
    /// The model text, for the fallback evaluator, which walks the expanded tree and so
    /// parses the text again.
    pub text: String,
}

/// The diagnostics come back whether or not the model loaded.
pub(crate) struct Outcome {
    pub diag: Value,
    pub result: Result<Parsed>,
}

/// Parses `text` on a thread named `pckern-parse` and waits for it.
pub(crate) fn parse_model(text: String) -> Result<Outcome> {
    let t = std::thread::Builder::new()
        .name("pckern-parse".into())
        .stack_size(PARSE_STACK)
        .spawn(move || guarded(|| Ok(parse_inline(text))))
        .map_err(|e| Error::Internal(format!("cannot start the parse thread: {e}")))?;
    t.join()
        .map_err(|_| Error::Internal("the parse thread ended without a result".into()))?
}

/// Parses `text` again on a thread named `pckern-parse` and returns `then` of the expanded
/// model and its info, for the fallback evaluator. The text loaded before, so the tree is
/// the one that load saw: the parse reads the text alone. `then` runs on the same thread,
/// whose stack fits the depth of the tree, and what it leaves of the tree is dropped there.
pub(crate) fn reparse<T: Send + 'static>(
    text: Arc<str>,
    then: impl FnOnce(pc_ode::Model, pc_ode::ModelInfo) -> T + Send + 'static,
) -> Result<T> {
    let t = std::thread::Builder::new()
        .name("pckern-parse".into())
        .stack_size(PARSE_STACK)
        .spawn(move || {
            guarded(|| {
                let mut map = SourceMap::new();
                let file = map.add(FILE_NAME, &*text);
                let loaded = load_expanded(file, &mut map, &mut MapLoader::new());
                if loaded
                    .diagnostics
                    .iter()
                    .any(|d| d.severity == pc_ode::Severity::Error)
                {
                    return Err(Error::Internal(
                        "the model text no longer parses without errors".into(),
                    ));
                }
                Ok(then(loaded.expanded, loaded.info))
            })
        })
        .map_err(|e| Error::Internal(format!("cannot start the parse thread: {e}")))?;
    t.join()
        .map_err(|_| Error::Internal("the parse thread ended without a result".into()))?
}

/// Whether the entry is the error of a lexer cap (ODE0079, ODE0080), which says why a model is
/// refused.
fn is_cap_entry(d: &Value) -> bool {
    [TOO_MANY_LINES, TOO_MANY_TOKENS]
        .iter()
        .any(|code| d["code"].as_str() == Some(code.to_string().as_str()))
}

/// Keeps the first `MAX_ABI_DIAGNOSTICS` entries and records how many were dropped. A cap error
/// past the limit takes the place of the last entry kept.
fn cap(v: &mut Value) {
    let mut omitted = 0;
    if let Some(list) = v.get_mut("diagnostics").and_then(Value::as_array_mut) {
        omitted = list.len().saturating_sub(MAX_ABI_DIAGNOSTICS);
        if omitted > 0 {
            let pinned: Vec<Value> = list
                .drain(MAX_ABI_DIAGNOSTICS..)
                .filter(is_cap_entry)
                .take(MAX_ABI_DIAGNOSTICS)
                .collect();
            list.truncate(MAX_ABI_DIAGNOSTICS - pinned.len());
            list.extend(pinned);
        }
    }
    v["omitted"] = json!(omitted);
}

/// The first error as `line:col: message`, or the first cap error when there is one, since it
/// says why the model is refused.
fn first_error(v: &Value) -> String {
    let list = v["diagnostics"].as_array();
    let errors = || {
        list.into_iter()
            .flatten()
            .filter(|d| d["severity"] == "error")
    };
    errors()
        .find(|d| is_cap_entry(d))
        .or_else(|| errors().next())
        .map(|d| {
            format!(
                "{}:{}: {}",
                d["line"],
                d["col"],
                d["message"].as_str().unwrap_or("error")
            )
        })
        .unwrap_or_else(|| "the model has errors".to_string())
}

/// The `@` options as (lower-case name, value) pairs in the order the names first appear, with the
/// last value winning. XPPAUT 8.5.2 ignores an option that has a blank around `=`, so the parser
/// warns about it, marks it `spaced`, and this list leaves it out. Unknown names stay. XPPAUT
/// 8.2.2 reads `nout`, and any key that starts with `nout` or `njmp`, as `njmp` (probes
/// `opt-nout-*`, `opt-njmpx*` and `opt-nout-njmpx-*`), so those keys are listed as `njmp` and
/// the last of them wins.
fn option_pairs(model: &pc_ode::Model) -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = Vec::new();
    for stmt in &model.statements {
        let pc_ode::StmtKind::Options { entries } = &stmt.kind else {
            continue;
        };
        for e in entries {
            if e.spaced {
                continue;
            }
            let key = if e.name.key().starts_with("nout") || e.name.key().starts_with("njmp") {
                "njmp"
            } else {
                e.name.key()
            };
            match out.iter_mut().find(|(k, _)| k == key) {
                Some(slot) => slot.1 = e.value.clone(),
                None => out.push((key.to_string(), e.value.clone())),
            }
        }
    }
    out
}

/// The loader of a model that comes as text: no folder to read from, and the reason says so.
struct NoFiles;

impl SourceLoader for NoFiles {
    fn load(
        &mut self,
        _from: FileId,
        _from_name: &str,
        _path: &str,
    ) -> std::result::Result<(String, String), String> {
        Err(
            "included files are not read for a model that comes as text; \
             copy the lines of the file into the model"
                .to_string(),
        )
    }
}

fn parse_inline(text: String) -> Outcome {
    let mut map = SourceMap::new();
    let file = map.add(FILE_NAME, text.as_str());
    // The ABI gets text only, so an `#include` cannot be read and is reported as an error.
    let loaded = load_expanded(file, &mut map, &mut NoFiles);
    let mut diag = diag::value(FILE_NAME, &map, &loaded);
    let errors = diag["summary"]["errors"].as_u64().unwrap_or(0);
    let first = (errors > 0).then(|| first_error(&diag));
    cap(&mut diag);
    if let Some(msg) = first {
        return Outcome {
            diag,
            result: Err(Error::Model(msg)),
        };
    }
    let mut sets = sets::read(&loaded.expanded, &map);
    drop(map);
    let result = match lower_either(&loaded.expanded, &loaded.info) {
        Ok(ir) => {
            // A delay model lists its user parameters only. The hidden delay slots come after
            // them in the IR and are not part of any buffer the caller sees (SPEC 8s).
            let n_user = ir.n_user_params;
            let names = Names {
                states: ir.state_names.clone(),
                parameters: ir.param_names[..n_user].to_vec(),
                aux: ir.aux_names.clone(),
                only: loaded.info.only.clone(),
                init: ir.init.clone(),
                par_values: ir.par_values[..n_user].to_vec(),
                autonomous: ir.autonomous,
                source_sha256: sha256_hex(text.as_bytes()),
                options: option_pairs(&loaded.expanded),
                sets: {
                    sets::spell(&mut sets, &ir.state_names, &ir.param_names[..n_user]);
                    sets
                },
            };
            let lowered = pc_engine::Lowered::new(&loaded.expanded, &loaded.info, ir);
            Ok(Parsed {
                names,
                lowered,
                text,
            })
        }
        Err(errs) => Err(Error::Model(pc_ir::join_messages(&errs))),
    };
    // The expanded tree is dropped here, on this thread, whose stack fits its depth.
    drop(loaded);
    Outcome { diag, result }
}

/// Lowers an ODE model, or a delay model when `lower` refuses a `delay(...)` call. `lower_dde`
/// refuses a model without one, so a text lowers one way at most. When both fail, the errors
/// are those of `lower_dde` if `lower` saw a delay call and those of `lower` otherwise.
fn lower_either(
    model: &pc_ode::Model,
    info: &pc_ode::ModelInfo,
) -> std::result::Result<pc_ir::IrModel, Vec<pc_ir::IrError>> {
    let errs = match pc_ir::lower(model, info) {
        Ok(ir) => return Ok(ir),
        Err(errs) => errs,
    };
    if !errs.iter().any(|e| e.kind == pc_ir::IrErrorKind::Delay) {
        return Err(errs);
    }
    pc_ir::lower_dde(model, info)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cap_keeps_the_first_entries_and_counts_the_rest() {
        let mut v =
            json!({"diagnostics": (0..1200).collect::<Vec<_>>(), "summary": {"errors": 1200}});
        cap(&mut v);
        assert_eq!(v["diagnostics"].as_array().unwrap().len(), 1000);
        assert_eq!(v["diagnostics"][999], 999);
        assert_eq!(v["omitted"], 200);
        assert_eq!(v["summary"]["errors"], 1200);
        let mut v = json!({"diagnostics": [1, 2]});
        cap(&mut v);
        assert_eq!(v["omitted"], 0);
    }

    #[test]
    fn cap_keeps_a_cap_error_past_the_limit() {
        let mut list: Vec<Value> = (0..1200)
            .map(|i| json!({"code": "ODE0012", "severity": "error", "line": i}))
            .collect();
        list.push(json!({"code": "ODE0080", "severity": "error", "line": 1200}));
        let mut v = json!({"diagnostics": list});
        cap(&mut v);
        let kept = v["diagnostics"].as_array().unwrap();
        assert_eq!(kept.len(), 1000);
        assert_eq!(kept[998]["line"], 998);
        assert_eq!(kept[999]["code"], "ODE0080");
        assert_eq!(v["omitted"], 201);
    }

    #[test]
    fn the_error_raised_is_a_cap_error_when_there_is_one() {
        let v = json!({"diagnostics": [
            {"code": "ODE0040", "severity": "error", "line": 2, "col": 5, "message": "dup"},
            {"code": "ODE0079", "severity": "error", "line": 9, "col": 1, "message": "lines"},
        ]});
        assert_eq!(first_error(&v), "9:1: lines");
    }

    #[test]
    fn a_model_over_the_line_cap_says_so_after_many_other_errors() {
        // Every `par a=(` line is a syntax error: 100000 errors come before
        // the cap, more than the ABI list holds.
        let text = "par a=(\n".repeat(pc_ode::MAX_LINES) + "x'=-x\n";
        let o = parse_model(text).unwrap();
        let msg = o.result.err().unwrap().to_string();
        assert!(msg.contains("100000 lines"), "{msg}");
        let list = o.diag["diagnostics"].as_array().unwrap();
        assert_eq!(list.len(), MAX_ABI_DIAGNOSTICS);
        assert!(list.iter().any(|d| d["code"] == "ODE0079"));
    }

    #[test]
    fn an_include_is_refused_with_the_true_reason() {
        let o = parse_model("#include other.ode\nx'=-x\ndone\n".into()).unwrap();
        let msg = o.result.err().unwrap().to_string();
        assert!(msg.contains("comes as text"), "{msg}");
        assert!(!msg.contains("no such file"), "{msg}");
    }

    #[test]
    fn a_good_model_keeps_its_names() {
        let o = parse_model("par a=2\ninit x=3\nx'=-a*x\ndone\n".into()).unwrap();
        let p = o.result.unwrap();
        assert_eq!(p.names.states, ["x"]);
        assert_eq!(p.names.parameters, ["a"]);
        assert_eq!(p.names.par_values, [2.0]);
        assert_eq!(p.names.init, [3.0]);
        assert!(p.names.autonomous);
    }

    #[test]
    fn an_error_names_its_position() {
        let o = parse_model("x'=-x\nfoo(\ndone\n".into()).unwrap();
        let msg = o.result.err().unwrap().to_string();
        let first = &o.diag["diagnostics"][0];
        assert!(
            msg.starts_with(&format!("{}:{}: ", first["line"], first["col"])),
            "{msg}"
        );
    }
}
