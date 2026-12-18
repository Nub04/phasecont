//! `import`: turns SBML text or a MATLAB function into `.ode` text.
//!
//! The importers read text and never run it. The work happens on a thread with its own stack,
//! like the parser, because the expression readers recurse. The result is a JSON string:
//!
//! ```text
//! {"ok":true,"ode":"...","warnings":["..."]}
//! {"ok":false,"error":{"id":"phasecont:import:syntax","kind":"syntax","message":"...",
//!                      "line":3,"col":9,"file":"sat.m"}}   (line and col only when known, file
//!                                                          only inside one of the user's own files)
//! ```
//!
//! A failed import returns `PC_ERR_MODEL` with the second form, so MATLAB can raise the error
//! with the importer's own id. Bad arguments and panics use the usual codes and set no string.

use pc_import::{
    CaptureMeta, CapturedAsParams, FunctionInput, FunctionSource, ImportError, Imported, SourceKind,
};
use serde_json::{Map, Value, json};

use crate::barrier::guarded;
use crate::error::{Error, Result, bad_arg};

/// `bytes` is SBML (XML, UTF-8). `opts_json` must be NULL or `{}`.
pub const FORMAT_SBML: u32 = 1;
/// `bytes` is the text of `func2str(h)` or of a function file. `opts_json` is described in
/// `pckern.h`.
pub const FORMAT_MATLAB: u32 = 2;

/// Longest options text a MATLAB import takes: the texts of the user's own functions travel in it.
const MAX_OPTIONS: usize = 8 << 20;

/// The importers recurse on nested expressions and nested XML.
const IMPORT_STACK: usize = 8 * 1024 * 1024;

/// The largest input the ABI accepts, before the importer applies its own limit.
pub const MAX_INPUT: usize = 17 * 1024 * 1024;

/// What an import produced: the JSON the caller gets and whether it is an import failure.
pub(crate) struct Outcome {
    pub json: String,
    /// The message for `last_error` when the import failed.
    pub failure: Option<String>,
}

/// Refuses an input over [`MAX_INPUT`], so the caller can check before it copies.
pub(crate) fn check_size(len: usize) -> Result<()> {
    if len > MAX_INPUT {
        Err(bad_arg("import input is over 17 MiB"))
    } else {
        Ok(())
    }
}

/// Runs the import for `format` on a thread named `pckern-import` and waits for it.
///
/// The input is owned, so the caller copies it on its own thread first: the worker never
/// reads memory that MATLAB owns (CLAUDE.md rule 7), as `parse_model` does for model text.
pub(crate) fn run(format: u32, bytes: Vec<u8>, opts: Option<String>) -> Result<Outcome> {
    check_size(bytes.len())?;
    std::thread::scope(|s| {
        let handle = std::thread::Builder::new()
            .name("pckern-import".into())
            .stack_size(IMPORT_STACK)
            .spawn_scoped(s, move || {
                guarded(|| import(format, &bytes, opts.as_deref()))
            })
            .map_err(|e| Error::Internal(format!("cannot start the import thread: {e}")))?;
        handle
            .join()
            .map_err(|_| Error::Internal("the import thread ended without a result".into()))?
    })
}

fn import(format: u32, bytes: &[u8], opts: Option<&str>) -> Result<Outcome> {
    let result = match format {
        FORMAT_SBML => {
            no_options(opts)?;
            pc_import::from_sbml(bytes)
        }
        FORMAT_MATLAB => {
            let text = std::str::from_utf8(bytes)
                .map_err(|_| bad_arg("the MATLAB text is not valid UTF-8"))?;
            let req = Request::parse(opts)?;
            pc_import::from_function(&req.input(text))
        }
        other => {
            return Err(bad_arg(format!(
                "import: format must be 1 (SBML) or 2 (MATLAB), got {other}"
            )));
        }
    };
    Ok(match result {
        Ok(Imported { ode, warnings }) => Outcome {
            json: json!({ "ok": true, "ode": ode, "warnings": warnings }).to_string(),
            failure: None,
        },
        Err(e) => Outcome {
            json: failure_json(&e),
            failure: Some(e.to_string()),
        },
    })
}

fn failure_json(e: &ImportError) -> String {
    let mut err = Map::new();
    err.insert("id".into(), json!(e.error_id()));
    err.insert("kind".into(), json!(e.kind.id()));
    err.insert("message".into(), json!(e.message));
    if let (Some(line), Some(col)) = (e.line, e.col) {
        err.insert("line".into(), json!(line));
        err.insert("col".into(), json!(col));
    }
    if let Some(file) = &e.file {
        err.insert("file".into(), json!(file));
    }
    json!({ "ok": false, "error": Value::Object(err) }).to_string()
}

fn no_options(opts: Option<&str>) -> Result<()> {
    let Some(text) = opts else { return Ok(()) };
    let v: Value = serde_json::from_str(text)
        .map_err(|e| bad_arg(format!("options: not valid JSON ({e})")))?;
    match v.as_object() {
        Some(m) if m.is_empty() => Ok(()),
        Some(m) => {
            let key = m.keys().next().map_or("", String::as_str);
            Err(bad_arg(format!("{key}: SBML import takes no options")))
        }
        None => Err(bad_arg("options: expected a JSON object")),
    }
}

/// The options of a MATLAB import. Every key is optional here; what the model needs and does not
/// get (initial values, parameter values) is an import error, never a default.
#[derive(Default)]
struct Request {
    captures: Vec<(String, Vec<f64>)>,
    state_names: Option<Vec<String>>,
    params: Vec<(String, f64)>,
    init: Vec<f64>,
    title: Option<String>,
    capture_meta: Vec<CaptureMeta>,
    entry: Option<String>,
    functions: Vec<FunctionSource>,
    captured_as_params: CapturedAsParams,
}

impl Request {
    fn parse(opts: Option<&str>) -> Result<Request> {
        let mut out = Request::default();
        let Some(text) = opts else { return Ok(out) };
        if text.len() > MAX_OPTIONS {
            return Err(bad_arg(format!("options: longer than {MAX_OPTIONS} bytes")));
        }
        let v: Value = serde_json::from_str(text)
            .map_err(|e| bad_arg(format!("options: not valid JSON ({e})")))?;
        let map = v
            .as_object()
            .ok_or_else(|| bad_arg("options: expected a JSON object"))?;
        for (key, val) in map {
            match key.as_str() {
                "captures" => {
                    let (caps, meta) = captures(val)?;
                    out.captures = caps;
                    out.capture_meta = meta;
                }
                "entry" => {
                    out.entry = Some(
                        val.as_str()
                            .ok_or_else(|| bad_arg("entry: expected a string"))?
                            .to_string(),
                    );
                }
                "captured_as_params" => out.captured_as_params = captured_as_params(val)?,
                "functions" => {
                    for item in list(val) {
                        out.functions.push(function_source(item)?);
                    }
                }
                "params" => {
                    for item in list(val) {
                        let (name, v) = named(item, "params")?;
                        let x = number(v)
                            .ok_or_else(|| bad_arg(format!("params: `{name}` is not a number")))?;
                        out.params.push((name, x));
                    }
                }
                "state_names" => {
                    let mut names = Vec::new();
                    for item in list(val) {
                        let s = item
                            .as_str()
                            .ok_or_else(|| bad_arg("state_names: expected strings"))?;
                        names.push(s.to_string());
                    }
                    out.state_names = Some(names);
                }
                "init" => out.init = numbers(val, "init")?,
                "title" => {
                    out.title = Some(
                        val.as_str()
                            .ok_or_else(|| bad_arg("title: expected a string"))?
                            .to_string(),
                    );
                }
                other => {
                    return Err(bad_arg(format!(
                        "{other}: unknown key; the keys are \"captures\", \"params\", \
                         \"state_names\", \"init\", \"title\", \"entry\", \
                         \"captured_as_params\" and \"functions\""
                    )));
                }
            }
        }
        Ok(out)
    }

    fn input<'a>(&'a self, text: &'a str) -> FunctionInput<'a> {
        FunctionInput {
            text,
            captures: &self.captures,
            state_names: self.state_names.as_deref(),
            params: &self.params,
            init: &self.init,
            title: self.title.as_deref(),
            capture_meta: &self.capture_meta,
            entry: self.entry.as_deref(),
            functions: &self.functions,
            captured_as_params: self.captured_as_params.clone(),
        }
    }
}

/// The captured variables of a request: `{"name", "value"}` with an optional `"orient"`
/// (`"row"` or `"col"`) and `"class"` (`"double"` or `"logical"`).
type Captures = (Vec<(String, Vec<f64>)>, Vec<CaptureMeta>);

fn captures(val: &Value) -> Result<Captures> {
    let mut caps = Vec::new();
    let mut meta = Vec::new();
    for item in list(val) {
        let obj = item
            .as_object()
            .ok_or_else(|| bad_arg("captures: expected objects with \"name\" and \"value\""))?;
        if let Some(k) = obj
            .keys()
            .find(|k| !matches!(k.as_str(), "name" | "value" | "orient" | "class"))
        {
            return Err(bad_arg(format!("captures: unknown key `{k}`")));
        }
        let (name, v) = named_in(obj, "captures")?;
        let row = match obj.get("orient").map(Value::as_str) {
            None => false,
            Some(Some("row")) => true,
            Some(Some("col")) => false,
            Some(_) => {
                return Err(bad_arg(format!(
                    "captures: the orient of `{name}` must be \"row\" or \"col\""
                )));
            }
        };
        let logical = match obj.get("class").map(Value::as_str) {
            None | Some(Some("double")) => false,
            Some(Some("logical")) => true,
            Some(_) => {
                return Err(bad_arg(format!(
                    "captures: the class of `{name}` must be \"double\" or \"logical\""
                )));
            }
        };
        caps.push((name.clone(), numbers(v, "captures")?));
        meta.push(CaptureMeta { name, row, logical });
    }
    Ok((caps, meta))
}

fn captured_as_params(val: &Value) -> Result<CapturedAsParams> {
    match val {
        Value::Null | Value::Bool(false) => Ok(CapturedAsParams::No),
        Value::Bool(true) => Ok(CapturedAsParams::All),
        Value::String(s) => Ok(CapturedAsParams::Names(vec![s.clone()])),
        Value::Array(a) => {
            let mut names = Vec::with_capacity(a.len());
            for x in a {
                let s = x
                    .as_str()
                    .ok_or_else(|| bad_arg("captured_as_params: expected true, false or names"))?;
                names.push(s.to_string());
            }
            Ok(CapturedAsParams::Names(names))
        }
        _ => Err(bad_arg("captured_as_params: expected true, false or names")),
    }
}

/// One of the user's own functions: `{"name", "kind", "file", "text", "captures", "target"}`.
fn function_source(item: &Value) -> Result<FunctionSource> {
    let obj = item
        .as_object()
        .ok_or_else(|| bad_arg("functions: expected objects"))?;
    let mut out = FunctionSource::default();
    let mut kind: Option<&str> = None;
    for (key, val) in obj {
        let string = |what: &str| {
            val.as_str()
                .map(str::to_string)
                .ok_or_else(|| bad_arg(format!("functions: {what} must be a string")))
        };
        match key.as_str() {
            "name" => out.name = string("name")?,
            "kind" => kind = val.as_str(),
            "file" => out.file = string("file")?,
            "text" => out.text = string("text")?,
            "target" => out.target = string("target")?,
            "captures" => {
                let (caps, meta) = captures(val)?;
                out.captures = caps;
                out.capture_meta = meta;
            }
            other => return Err(bad_arg(format!("functions: unknown key `{other}`"))),
        }
    }
    if out.name.is_empty() {
        return Err(bad_arg("functions: an entry has no \"name\""));
    }
    out.kind = match kind {
        Some("file") => SourceKind::File,
        Some("anonymous") => SourceKind::Anonymous,
        Some("alias") => SourceKind::Alias,
        _ => {
            return Err(bad_arg(format!(
                "functions: the kind of `{}` must be \"file\", \"anonymous\" or \"alias\"",
                out.name
            )));
        }
    };
    let has_text = !out.text.is_empty();
    if out.kind == SourceKind::Alias {
        if out.target.is_empty() {
            return Err(bad_arg(format!(
                "functions: the alias `{}` has no \"target\"",
                out.name
            )));
        }
    } else if !has_text {
        return Err(bad_arg(format!(
            "functions: `{}` has no \"text\"",
            out.name
        )));
    }
    Ok(out)
}

/// An array as its items. `jsonencode` writes a one-element list as the bare item, so a lone
/// value counts as a list of one. `null` counts as an empty list.
fn list(v: &Value) -> Vec<&Value> {
    match v {
        Value::Array(a) => a.iter().collect(),
        Value::Null => Vec::new(),
        other => vec![other],
    }
}

/// An object `{"name": ..., "value": ...}`.
fn named<'a>(item: &'a Value, what: &str) -> Result<(String, &'a Value)> {
    let obj = item.as_object().ok_or_else(|| {
        bad_arg(format!(
            "{what}: expected objects with \"name\" and \"value\""
        ))
    })?;
    if let Some(k) = obj.keys().find(|k| *k != "name" && *k != "value") {
        return Err(bad_arg(format!("{what}: unknown key `{k}`")));
    }
    named_in(obj, what)
}

fn named_in<'a>(obj: &'a Map<String, Value>, what: &str) -> Result<(String, &'a Value)> {
    let name = obj
        .get("name")
        .and_then(Value::as_str)
        .ok_or_else(|| bad_arg(format!("{what}: an entry has no string \"name\"")))?;
    let value = obj
        .get("value")
        .ok_or_else(|| bad_arg(format!("{what}: `{name}` has no \"value\"")))?;
    Ok((name.to_string(), value))
}

/// A finite number. `jsonencode` writes NaN and Inf as `null`, which is not a number here.
fn number(v: &Value) -> Option<f64> {
    v.as_f64().filter(|x| x.is_finite())
}

fn numbers(v: &Value, what: &str) -> Result<Vec<f64>> {
    list(v)
        .into_iter()
        .map(|x| number(x).ok_or_else(|| bad_arg(format!("{what}: expected finite numbers"))))
        .collect()
}
