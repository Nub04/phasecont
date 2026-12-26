//! Session files (format versions 1 and 2) and their headless replay.
//!
//! A session file holds a model's source text and every run that produced a result: the
//! exact problem JSON, the starting point, the final status JSON and the rows. `replay`
//! loads the model through the same C ABI table that MATLAB calls, reruns every run and
//! compares the new rows with the stored ones. The MATLAB reader and writer follow the
//! layout described in `docs/SPEC.md`, section 11.
//!
//! Every array of f64 is a block `{"shape":[r,c],"f64le":"<base64>"}`: the r-by-c matrix
//! as row-major little-endian binary64 in base64 (RFC 4648). The bytes keep NaN payloads,
//! infinities and -0, so a reader sees the bits the writer had. Row blocks have one row
//! per point, so their shape is `[count, stride]`. Version 2 adds the block
//! `{"shape":[r,c],"xor1":"<base64>"}`, the lossless coding of SPEC section 8af-4, which is
//! written when it is shorter than `f64le`; a version 1 file never holds one. The problem
//! and the status are stored
//! as the exact strings the engine took and wrote, because a JSON parse and print can
//! change digits.

use std::borrow::Cow;
use std::ffi::{CStr, CString, c_char};
use std::path::Path;
use std::ptr;
use std::time::{Duration, Instant};

use pckern::{PcApiV1, pc_api_v1};
use serde_json::{Map, Value, json};

use crate::base64;

/// The `format` key of a session file.
pub const FORMAT: &str = "phasecont-session";
/// The newest version this build reads, written when a block is coded as `xor1`.
pub const VERSION: u64 = 2;
/// The version of a file with no `xor1` block, which a 1.0.0-preview reader also reads.
pub const VERSION_PLAIN: u64 = 1;

/// A matrix of f64, stored row-major.
#[derive(Debug, Clone)]
pub struct Block {
    rows: usize,
    cols: usize,
    data: Vec<f64>,
}

impl Block {
    /// A `rows`-by-`cols` matrix. Panics if `data` has another length.
    pub fn new(rows: usize, cols: usize, data: Vec<f64>) -> Self {
        assert_eq!(rows * cols, data.len(), "block data length");
        Self { rows, cols, data }
    }

    /// A 1-by-n row.
    pub fn row(data: Vec<f64>) -> Self {
        Self::new(1, data.len(), data)
    }

    pub fn rows(&self) -> usize {
        self.rows
    }

    pub fn cols(&self) -> usize {
        self.cols
    }

    pub fn data(&self) -> &[f64] {
        &self.data
    }

    /// True when the shapes agree and every value has the same bits.
    pub fn same_bits(&self, other: &Self) -> bool {
        self.rows == other.rows
            && self.cols == other.cols
            && self
                .data
                .iter()
                .zip(&other.data)
                .all(|(a, b)| a.to_bits() == b.to_bits())
    }

    /// The block as `f64le`.
    pub fn to_json(&self) -> Value {
        let mut bytes = Vec::with_capacity(self.data.len() * 8);
        for v in &self.data {
            bytes.extend_from_slice(&v.to_le_bytes());
        }
        json!({ "shape": [self.rows, self.cols], "f64le": base64::encode(&bytes) })
    }

    /// The values column-major, the order `xor1` codes them in.
    fn col_major(&self) -> Vec<f64> {
        let mut out = Vec::with_capacity(self.data.len());
        for c in 0..self.cols {
            out.extend((0..self.rows).map(|r| self.data[r * self.cols + c]));
        }
        out
    }

    /// The block as `xor1` when `compress` is set and that coding takes fewer bytes than
    /// the 8 r c of `f64le`, else as `f64le`. Sets `coded` when it writes `xor1`.
    pub fn to_json_as(&self, compress: bool, coded: &mut bool) -> Value {
        if compress && !self.data.is_empty() {
            let bytes = pckern::xor1::encode(self.rows, self.cols, &self.col_major());
            if bytes.len() < 8 * self.data.len() {
                *coded = true;
                return json!({ "shape": [self.rows, self.cols], "xor1": base64::encode(&bytes) });
            }
        }
        self.to_json()
    }

    /// Reads a block of a version 2 file. `what` names the key for the error text.
    pub fn from_json(v: &Value, what: &str) -> Result<Self, String> {
        Self::from_json_in(v, what, VERSION)
    }

    /// Reads a block of a file of this version: `xor1` is refused in version 1.
    fn from_json_in(v: &Value, what: &str, version: u64) -> Result<Self, String> {
        let obj = v
            .as_object()
            .ok_or_else(|| format!("{what}: expected an array block"))?;
        let shape = obj
            .get("shape")
            .and_then(Value::as_array)
            .filter(|a| a.len() == 2)
            .ok_or_else(|| format!("{what}: \"shape\" must be two counts, [rows,cols]"))?;
        let dim = |x: &Value| x.as_u64().and_then(|n| usize::try_from(n).ok());
        let (Some(rows), Some(cols)) = (dim(&shape[0]), dim(&shape[1])) else {
            return Err(format!("{what}: \"shape\" must hold two counts"));
        };
        if let Some(x) = obj.get("xor1") {
            if obj.contains_key("f64le") {
                return Err(format!(
                    "{what}: a block holds \"f64le\" or \"xor1\", not both"
                ));
            }
            if version < 2 {
                return Err(format!(
                    "{what}: an \"xor1\" block needs version 2, and this file is version {version}"
                ));
            }
            let text = x
                .as_str()
                .ok_or_else(|| format!("{what}: \"xor1\" must be a string"))?;
            let bytes = base64::decode(text).map_err(|e| format!("{what}: \"xor1\": {e}"))?;
            let cm = pckern::xor1::decode(rows, cols, &bytes)
                .map_err(|e| format!("{what}: \"xor1\": {e}"))?;
            let mut data = vec![0.0; cm.len()];
            for c in 0..cols {
                for r in 0..rows {
                    data[r * cols + c] = cm[c * rows + r];
                }
            }
            return Ok(Self { rows, cols, data });
        }
        let text = obj
            .get("f64le")
            .and_then(Value::as_str)
            .ok_or_else(|| format!("{what}: \"f64le\" must be a string"))?;
        let bytes = base64::decode(text).map_err(|e| format!("{what}: \"f64le\": {e}"))?;
        let want = rows.checked_mul(cols).and_then(|n| n.checked_mul(8));
        if want != Some(bytes.len()) {
            return Err(format!(
                "{what}: shape [{rows},{cols}] needs {} bytes, \"f64le\" has {}",
                want.map_or_else(|| "too many".to_owned(), |w| w.to_string()),
                bytes.len()
            ));
        }
        let data = bytes
            .as_chunks::<8>()
            .0
            .iter()
            .map(|c| f64::from_le_bytes(*c))
            .collect();
        Ok(Self { rows, cols, data })
    }
}

/// What kind of run a record is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    /// A branch or curve through `run_start`.
    Continuation,
    /// An initial value run through `run_start`, problem type `IVP`, or the iteration of a map,
    /// problem type `ITER`.
    Simulate,
    /// A Newton solve through `model_equilibrium`.
    Equilibrium,
}

impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Self::Continuation => "continuation",
            Self::Simulate => "simulate",
            Self::Equilibrium => "equilibrium",
        }
    }

    fn parse(s: &str) -> Option<Self> {
        [Self::Continuation, Self::Simulate, Self::Equilibrium]
            .into_iter()
            .find(|k| k.name() == s)
    }
}

/// The result of a Newton solve: the point and the eigenvalues as real and imaginary rows.
#[derive(Debug, Clone)]
pub struct EqResult {
    pub u: Block,
    pub eig_re: Block,
    pub eig_im: Block,
}

/// One run of a session.
#[derive(Debug, Clone)]
pub struct RunRec {
    pub kind: Kind,
    /// The problem JSON given to `run_start`, or the options JSON given to
    /// `model_equilibrium`.
    pub problem: String,
    /// The final status JSON of a run, as the engine wrote it. Empty for an equilibrium.
    pub status: String,
    /// "EP", "LP", "H", "LC", "LPC", "PD", "NS", "HOM", "IVP" or "ITER"; empty for an equilibrium.
    pub ty: String,
    /// The free parameter names.
    pub free: Vec<String>,
    /// `[ntst, ncol]` of a run of cycles or a HOM curve, else empty.
    pub grid: Vec<usize>,
    /// Number of states.
    pub n: usize,
    /// The start buffer, or the Newton guess.
    pub u0: Block,
    pub p: Block,
    /// One block per branch, `[count, stride]`.
    pub rows: Vec<Block>,
    /// One block per branch, `[specials, stride]`.
    pub specials: Vec<Block>,
    pub result: Option<EqResult>,
}

impl RunRec {
    fn to_json(&self, compress: bool, coded: &mut bool) -> Value {
        let mut b = |x: &Block| x.to_json_as(compress, coded);
        let mut o = Map::new();
        o.insert("kind".into(), json!(self.kind.name()));
        o.insert("problem".into(), json!(self.problem));
        o.insert("type".into(), json!(self.ty));
        o.insert("free".into(), json!(self.free));
        o.insert("grid".into(), json!(self.grid));
        o.insert("n".into(), json!(self.n));
        o.insert("u0".into(), b(&self.u0));
        o.insert("p".into(), b(&self.p));
        if self.kind == Kind::Equilibrium {
            if let Some(r) = &self.result {
                o.insert(
                    "result".into(),
                    json!({
                        "u": b(&r.u),
                        "eig_re": b(&r.eig_re),
                        "eig_im": b(&r.eig_im),
                    }),
                );
            }
        } else {
            o.insert("status".into(), json!(self.status));
            o.insert(
                "rows".into(),
                Value::Array(self.rows.iter().map(&mut b).collect()),
            );
            o.insert(
                "specials".into(),
                Value::Array(self.specials.iter().map(&mut b).collect()),
            );
        }
        Value::Object(o)
    }

    fn from_json(v: &Value, ctx: &str, version: u64) -> Result<Self, String> {
        let block_field = |o, key, ctx| block_field(o, key, ctx, version);
        let block_list = |o, key, ctx| block_list(o, key, ctx, version);
        let o = v
            .as_object()
            .ok_or_else(|| format!("{ctx}: expected an object"))?;
        let kind_name = str_field(o, "kind", ctx)?;
        let kind = Kind::parse(&kind_name).ok_or_else(|| {
            format!("{ctx}.kind: \"{kind_name}\" is not continuation, simulate or equilibrium")
        })?;
        let free = field(o, "free", ctx)?
            .as_array()
            .and_then(|a| a.iter().map(|x| x.as_str().map(str::to_owned)).collect())
            .ok_or_else(|| format!("{ctx}.free: expected a list of strings"))?;
        let grid = field(o, "grid", ctx)?
            .as_array()
            .and_then(|a| {
                a.iter()
                    .map(|x| x.as_u64().and_then(|n| usize::try_from(n).ok()))
                    .collect()
            })
            .ok_or_else(|| format!("{ctx}.grid: expected a list of counts"))?;
        let mut rec = Self {
            kind,
            problem: str_field(o, "problem", ctx)?,
            status: String::new(),
            ty: str_field(o, "type", ctx)?,
            free,
            grid,
            n: count_field(o, "n", ctx)?,
            u0: block_field(o, "u0", ctx)?,
            p: block_field(o, "p", ctx)?,
            rows: Vec::new(),
            specials: Vec::new(),
            result: None,
        };
        if kind == Kind::Equilibrium {
            let rctx = format!("{ctx}.result");
            let r = field(o, "result", ctx)?
                .as_object()
                .ok_or_else(|| format!("{rctx}: expected an object"))?;
            rec.result = Some(EqResult {
                u: block_field(r, "u", &rctx)?,
                eig_re: block_field(r, "eig_re", &rctx)?,
                eig_im: block_field(r, "eig_im", &rctx)?,
            });
        } else {
            rec.status = str_field(o, "status", ctx)?;
            if !matches!(
                serde_json::from_str::<Value>(&rec.status),
                Ok(Value::Object(_))
            ) {
                return Err(format!("{ctx}.status: not a JSON object"));
            }
            rec.rows = block_list(o, "rows", ctx)?;
            rec.specials = block_list(o, "specials", ctx)?;
            if rec.rows.len() != rec.specials.len() {
                return Err(format!(
                    "{ctx}: {} row blocks but {} special blocks",
                    rec.rows.len(),
                    rec.specials.len()
                ));
            }
        }
        Ok(rec)
    }
}

/// The model of a session.
#[derive(Debug, Clone)]
pub struct ModelRec {
    /// A file name, never a path.
    pub name: String,
    /// The exact text passed to `model_from_ode`.
    pub source: String,
    /// SHA-256 of the source bytes, 64 lower-case hex digits.
    pub sha256: String,
    /// "jit", "fallback" or "aot".
    pub evaluator: String,
}

/// An object the user held: run and branch, both counted from 1. An equilibrium has
/// branch 0.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Item {
    pub run: usize,
    pub branch: usize,
}

/// A session file.
#[derive(Debug, Clone)]
pub struct Session {
    pub created: String,
    pub engine_name: String,
    pub engine_version: String,
    pub platform: String,
    pub matlab: String,
    pub model: ModelRec,
    pub runs: Vec<RunRec>,
    pub items: Vec<Item>,
}

fn field<'a>(o: &'a Map<String, Value>, key: &str, ctx: &str) -> Result<&'a Value, String> {
    o.get(key)
        .ok_or_else(|| format!("{ctx}: missing \"{key}\""))
}

fn str_field(o: &Map<String, Value>, key: &str, ctx: &str) -> Result<String, String> {
    field(o, key, ctx)?
        .as_str()
        .map(str::to_owned)
        .ok_or_else(|| format!("{ctx}.{key}: expected a string"))
}

fn count_field(o: &Map<String, Value>, key: &str, ctx: &str) -> Result<usize, String> {
    field(o, key, ctx)?
        .as_u64()
        .and_then(|n| usize::try_from(n).ok())
        .ok_or_else(|| format!("{ctx}.{key}: expected a count"))
}

fn block_field(
    o: &Map<String, Value>,
    key: &str,
    ctx: &str,
    version: u64,
) -> Result<Block, String> {
    Block::from_json_in(field(o, key, ctx)?, &format!("{ctx}.{key}"), version)
}

fn block_list(
    o: &Map<String, Value>,
    key: &str,
    ctx: &str,
    version: u64,
) -> Result<Vec<Block>, String> {
    field(o, key, ctx)?
        .as_array()
        .ok_or_else(|| format!("{ctx}.{key}: expected a list"))?
        .iter()
        .enumerate()
        .map(|(i, v)| Block::from_json_in(v, &format!("{ctx}.{key}[{i}]"), version))
        .collect()
}

impl Session {
    /// The file as JSON, with every block that `xor1` makes shorter coded as `xor1`.
    pub fn to_json(&self) -> Value {
        self.to_json_as(true)
    }

    /// The file as JSON. With `compress` off every block is `f64le` and the version is 1,
    /// which a 1.0.0-preview reader reads. With it on the version is 2 only when a block
    /// was coded as `xor1`.
    pub fn to_json_as(&self, compress: bool) -> Value {
        let mut coded = false;
        let runs = self
            .runs
            .iter()
            .map(|r| r.to_json(compress, &mut coded))
            .collect::<Vec<_>>();
        json!({
            "format": FORMAT,
            "version": if coded { VERSION } else { VERSION_PLAIN },
            "created": self.created,
            "engine": { "name": self.engine_name, "version": self.engine_version },
            "platform": self.platform,
            "matlab": self.matlab,
            "precision": "f64",
            "model": {
                "name": self.model.name,
                "source": self.model.source,
                "sha256": self.model.sha256,
                "evaluator": self.model.evaluator,
            },
            "runs": runs,
            "items": self
                .items
                .iter()
                .map(|i| json!({ "run": i.run, "branch": i.branch }))
                .collect::<Vec<_>>(),
        })
    }

    /// The file text: indented JSON and a final newline.
    pub fn to_text(&self) -> String {
        let mut s = serde_json::to_string_pretty(&self.to_json()).unwrap_or_default();
        s.push('\n');
        s
    }

    /// Reads a session. Every error names the key that is wrong.
    pub fn parse(text: &str) -> Result<Self, String> {
        let v: Value = serde_json::from_str(text).map_err(|e| format!("not valid JSON: {e}"))?;
        let o = v
            .as_object()
            .ok_or_else(|| "a session file holds one JSON object".to_owned())?;
        if o.get("format").and_then(Value::as_str) != Some(FORMAT) {
            return Err(format!("\"format\" must be \"{FORMAT}\""));
        }
        let version = field(o, "version", "session")?
            .as_u64()
            .ok_or_else(|| "version: expected a count".to_owned())?;
        if !(VERSION_PLAIN..=VERSION).contains(&version) {
            return Err(format!(
                "unsupported session version {version}; this build reads versions \
                 {VERSION_PLAIN} and {VERSION}"
            ));
        }
        if str_field(o, "precision", "session")? != "f64" {
            return Err("precision: only \"f64\" is supported".to_owned());
        }
        let obj = |key: &str| {
            field(o, key, "session")?
                .as_object()
                .ok_or_else(|| format!("{key}: expected an object"))
        };
        let engine = obj("engine")?;
        let model = obj("model")?;
        let runs = field(o, "runs", "session")?
            .as_array()
            .ok_or_else(|| "runs: expected a list".to_owned())?
            .iter()
            .enumerate()
            .map(|(i, r)| RunRec::from_json(r, &format!("runs[{i}]"), version))
            .collect::<Result<Vec<_>, _>>()?;
        let items = field(o, "items", "session")?
            .as_array()
            .ok_or_else(|| "items: expected a list".to_owned())?
            .iter()
            .enumerate()
            .map(|(i, v)| {
                let ctx = format!("items[{i}]");
                let io = v
                    .as_object()
                    .ok_or_else(|| format!("{ctx}: expected an object"))?;
                let item = Item {
                    run: count_field(io, "run", &ctx)?,
                    branch: count_field(io, "branch", &ctx)?,
                };
                check_item(item, &runs).map_err(|e| format!("{ctx}: {e}"))?;
                Ok(item)
            })
            .collect::<Result<Vec<_>, String>>()?;
        // The same set the MATLAB reader accepts. A recorded "aot" replays on the JIT.
        let evaluator = str_field(model, "evaluator", "model")?;
        if !matches!(evaluator.as_str(), "jit" | "fallback" | "aot") {
            return Err(format!(
                "model.evaluator is \"{evaluator}\"; it must be \"jit\", \"fallback\" or \"aot\""
            ));
        }
        Ok(Self {
            created: str_field(o, "created", "session")?,
            engine_name: str_field(engine, "name", "engine")?,
            engine_version: str_field(engine, "version", "engine")?,
            platform: str_field(o, "platform", "session")?,
            matlab: str_field(o, "matlab", "session")?,
            model: ModelRec {
                name: str_field(model, "name", "model")?,
                source: str_field(model, "source", "model")?,
                sha256: str_field(model, "sha256", "model")?,
                evaluator,
            },
            runs,
            items,
        })
    }

    pub fn read(path: &Path) -> Result<Self, String> {
        let text = std::fs::read_to_string(path)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        // Some editors write a byte order mark first.
        Self::parse(text.strip_prefix('\u{feff}').unwrap_or(&text))
    }
}

fn check_item(item: Item, runs: &[RunRec]) -> Result<(), String> {
    let Some(run) = item.run.checked_sub(1).and_then(|i| runs.get(i)) else {
        return Err(format!("run {} does not exist", item.run));
    };
    let ok = if run.kind == Kind::Equilibrium {
        item.branch == 0
    } else {
        (1..=run.rows.len()).contains(&item.branch)
    };
    if ok {
        Ok(())
    } else {
        Err(format!(
            "branch {} does not exist in run {}",
            item.branch, item.run
        ))
    }
}

// ---------------------------------------------------------------------------------------
// The engine through the C ABI table.

/// Which evaluator compiles the model.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Evaluator {
    Jit,
    Fallback,
}

impl Evaluator {
    pub fn name(self) -> &'static str {
        match self {
            Self::Jit => "jit",
            Self::Fallback => "fallback",
        }
    }
}

/// The function table of `pckern`, the library MATLAB loads.
pub struct Engine {
    api: &'static PcApiV1,
}

/// A model handle, freed on drop.
pub struct ModelHandle<'a> {
    engine: &'a Engine,
    id: u64,
    info: Value,
}

/// A run handle, freed on drop. Freeing a running run cancels it.
struct RunHandle<'a> {
    engine: &'a Engine,
    id: u64,
}

impl Drop for ModelHandle<'_> {
    fn drop(&mut self) {
        (self.engine.api.free_handle)(self.id);
    }
}

impl Drop for RunHandle<'_> {
    fn drop(&mut self) {
        (self.engine.api.free_handle)(self.id);
    }
}

/// What a finished run holds.
pub struct Executed {
    /// The final status JSON as the engine wrote it.
    pub status: String,
    pub rows: Vec<Block>,
    pub specials: Vec<Block>,
}

impl Engine {
    pub fn load() -> Result<Self, String> {
        let p = pc_api_v1();
        if p.is_null() {
            return Err("the engine did not start".to_owned());
        }
        Ok(Self {
            api: unsafe { &*p },
        })
    }

    /// The name and the version from `version()`, for example `("pckern", "0.1.0")`.
    pub fn version(&self) -> (String, String) {
        let p = (self.api.version)();
        let text = if p.is_null() {
            String::new()
        } else {
            unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
        };
        let mut words = text.split_whitespace();
        let name = words.next().unwrap_or("pckern").to_owned();
        let version = words.next().unwrap_or("unknown").to_owned();
        (name, version)
    }

    fn last_error(&self) -> String {
        let p = (self.api.last_error)();
        if p.is_null() {
            return "unknown engine error".to_owned();
        }
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }

    fn check(&self, rc: i32) -> Result<(), String> {
        if rc == 0 {
            Ok(())
        } else {
            Err(self.last_error())
        }
    }

    /// Copies an engine string and frees it.
    fn take_string(&self, p: *mut c_char) -> Option<String> {
        if p.is_null() {
            return None;
        }
        let text = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
        unsafe { (self.api.free_string)(p) };
        Some(text)
    }

    /// Parses and compiles a model from its source text.
    pub fn model(&self, source: &str, evaluator: Evaluator) -> Result<ModelHandle<'_>, String> {
        let mut id = 0u64;
        let rc = unsafe {
            (self.api.model_from_ode)(
                source.as_ptr().cast(),
                source.len(),
                &mut id,
                ptr::null_mut(),
            )
        };
        self.check(rc)?;
        let mut handle = ModelHandle {
            engine: self,
            id,
            info: Value::Null,
        };
        let opts = CString::new(format!("{{\"evaluator\":\"{}\"}}", evaluator.name()))
            .map_err(|e| e.to_string())?;
        self.check(unsafe { (self.api.model_compile)(id, opts.as_ptr()) })?;
        let mut s: *mut c_char = ptr::null_mut();
        let rc = unsafe { (self.api.model_info)(id, &mut s) };
        let text = self.take_string(s);
        self.check(rc)?;
        let text = text.ok_or_else(|| "model_info returned no text".to_owned())?;
        handle.info = serde_json::from_str(&text).map_err(|e| format!("model_info: {e}"))?;
        Ok(handle)
    }

    fn poll(&self, run: u64) -> Result<String, String> {
        let mut s: *mut c_char = ptr::null_mut();
        let rc = unsafe { (self.api.run_poll)(run, &mut s) };
        let text = self.take_string(s);
        self.check(rc)?;
        text.ok_or_else(|| "run_poll returned no status".to_owned())
    }

    fn copy(
        &self,
        run: u64,
        branch: usize,
        what: u32,
        count: usize,
        stride: usize,
    ) -> Result<Block, String> {
        // The engine holds these rows already, so a second copy of them may not fit.
        let mut buf = Vec::new();
        count
            .checked_mul(stride)
            .filter(|&n| {
                buf.try_reserve_exact(n)
                    .map(|()| buf.resize(n, f64::NAN))
                    .is_ok()
            })
            .ok_or_else(|| {
                format!("not enough memory to compare {count} rows of {stride} numbers")
            })?;
        let mut got = 0usize;
        let branch = u32::try_from(branch).map_err(|_| "too many branches".to_owned())?;
        let rc = unsafe {
            (self.api.run_copy)(
                run,
                branch,
                what,
                0,
                count,
                buf.as_mut_ptr(),
                buf.len(),
                &mut got,
            )
        };
        self.check(rc)?;
        if got != count {
            return Err(format!("run_copy gave {got} rows, expected {count}"));
        }
        Ok(Block::new(count, stride, buf))
    }
}

impl ModelHandle<'_> {
    /// The `model_info` JSON.
    pub fn info(&self) -> &Value {
        &self.info
    }

    /// SHA-256 of the source text as the engine computed it.
    pub fn sha256(&self) -> &str {
        self.info["source_sha256"].as_str().unwrap_or("")
    }

    /// Starts a run, waits for the worker and copies the rows of every branch.
    pub fn run(&self, problem: &str, u0: &[f64], p: &[f64]) -> Result<Executed, String> {
        let e = self.engine;
        let c = CString::new(problem).map_err(|_| "the problem JSON holds a NUL byte")?;
        let mut id = 0u64;
        let rc = unsafe {
            (e.api.run_start)(
                self.id,
                c.as_ptr(),
                u0.as_ptr(),
                u0.len(),
                p.as_ptr(),
                p.len(),
                &mut id,
            )
        };
        e.check(rc)?;
        let run = RunHandle { engine: e, id };
        let status = loop {
            let text = e.poll(run.id)?;
            let v: Value = serde_json::from_str(&text).map_err(|e| format!("status: {e}"))?;
            if v["state"] != "running" {
                break (text, v);
            }
            std::thread::sleep(Duration::from_millis(2));
        };
        let (text, v) = status;
        let stride = v["stride"]
            .as_u64()
            .and_then(|s| usize::try_from(s).ok())
            .ok_or("status: missing stride")?;
        let branches = v["branches"].as_array().ok_or("status: missing branches")?;
        let mut rows = Vec::new();
        let mut specials = Vec::new();
        for (b, br) in branches.iter().enumerate() {
            let points = br["points"].as_u64().ok_or("status: missing points")?;
            let nsp = br["specials"].as_array().map_or(0, Vec::len);
            let points = usize::try_from(points).map_err(|_| "status: points too large")?;
            rows.push(e.copy(run.id, b, 0, points, stride)?);
            specials.push(e.copy(run.id, b, 1, nsp, stride)?);
        }
        Ok(Executed {
            status: text,
            rows,
            specials,
        })
    }

    /// Newton's method from `u0`. `opts` is the options JSON of `model_equilibrium`.
    pub fn equilibrium(&self, opts: &str, u0: &[f64], p: &[f64]) -> Result<EqResult, String> {
        let e = self.engine;
        let n = u0.len();
        let c = CString::new(opts).map_err(|_| "the options JSON holds a NUL byte")?;
        let mut u = vec![f64::NAN; n];
        let mut eig = vec![f64::NAN; 2 * n];
        let rc = unsafe {
            (e.api.model_equilibrium)(
                self.id,
                u0.as_ptr(),
                n,
                p.as_ptr(),
                p.len(),
                c.as_ptr(),
                u.as_mut_ptr(),
                n,
                eig.as_mut_ptr(),
                2 * n,
            )
        };
        e.check(rc)?;
        let im = eig.split_off(n);
        Ok(EqResult {
            u: Block::row(u),
            eig_re: Block::row(eig),
            eig_im: Block::row(im),
        })
    }
}

// ---------------------------------------------------------------------------------------
// Replay.

/// How a replay compares.
#[derive(Debug, Clone, Copy)]
pub struct ReplayOptions {
    /// Largest `|a - b| / max(1, |b|)` that still passes.
    pub tol: f64,
    /// Compile with the f64 fallback evaluator instead of the recorded one.
    pub fallback: bool,
}

/// The comparison of one run.
#[derive(Debug, Clone)]
pub struct RunReport {
    /// Position in the session, from 1.
    pub index: usize,
    pub kind: Kind,
    pub ty: String,
    pub pass: bool,
    /// Every value has the same bits, and the coefficients and warnings agree.
    pub identical: bool,
    /// Largest `|a - b| / max(1, |b|)` over all values, infinite when a value is NaN in only
    /// one run or an infinity differs.
    pub max_rel_diff: f64,
    /// Block shapes agree, so the row counts do too.
    pub rows_match: bool,
    /// The special points have the same labels and indexes.
    pub labels_match: bool,
    /// The runs ended in the same state and for the same reason.
    pub stop_match: bool,
    /// `"values"`, or `"orbits"` when a run of cycles failed on values only and was
    /// compared again without its phase.
    pub comparison: &'static str,
    pub seconds: f64,
    pub message: String,
}

#[derive(Debug, Clone)]
pub struct Report {
    pub tol: f64,
    pub engine: String,
    pub evaluator: &'static str,
    pub runs: Vec<RunReport>,
}

impl Report {
    pub fn pass(&self) -> bool {
        // A file without runs replays nothing, so it is not a pass.
        !self.runs.is_empty() && self.runs.iter().all(|r| r.pass)
    }

    pub fn to_json(&self) -> Value {
        let num = |x: f64| if x.is_finite() { json!(x) } else { Value::Null };
        json!({
            "pass": self.pass(),
            "tol": self.tol,
            "engine": self.engine,
            "evaluator": self.evaluator,
            "runs": self.runs.iter().map(|r| json!({
                "index": r.index,
                "kind": r.kind.name(),
                "type": r.ty,
                "pass": r.pass,
                "identical": r.identical,
                "max_rel_diff": num(r.max_rel_diff),
                "rows_match": r.rows_match,
                "labels_match": r.labels_match,
                "stop_match": r.stop_match,
                "comparison": r.comparison,
                "seconds": r.seconds,
                "message": r.message,
            })).collect::<Vec<_>>(),
        })
    }
}

/// Running comparison of stored blocks with replayed ones.
struct Acc {
    identical: bool,
    max_rel: f64,
    shapes: bool,
    notes: Vec<String>,
}

impl Acc {
    fn new() -> Self {
        Self {
            identical: true,
            max_rel: 0.0,
            shapes: true,
            notes: Vec::new(),
        }
    }

    /// Compares one block. `stored` is the reference, `new` the replayed one.
    fn add(&mut self, what: &str, stored: &Block, new: &Block) {
        if (stored.rows, stored.cols) != (new.rows, new.cols) {
            self.shapes = false;
            self.identical = false;
            self.notes.push(format!(
                "{what}: stored [{},{}], replayed [{},{}]",
                stored.rows, stored.cols, new.rows, new.cols
            ));
            return;
        }
        let mut reported = false;
        for (&b, &a) in stored.data.iter().zip(&new.data) {
            if a.to_bits() == b.to_bits() {
                continue;
            }
            self.identical = false;
            let d = if a.is_nan() && b.is_nan() {
                0.0
            } else if a.is_nan() || b.is_nan() || a.is_infinite() || b.is_infinite() {
                if a == b { 0.0 } else { f64::INFINITY }
            } else {
                (a - b).abs() / b.abs().max(1.0)
            };
            if d.is_infinite() && !reported {
                reported = true;
                self.notes
                    .push(format!("{what}: a value is {b} stored and {a} replayed"));
            }
            self.max_rel = self.max_rel.max(d);
        }
    }
}

struct StatusCheck {
    structure: bool,
    labels: bool,
    stops: bool,
    /// The coefficients and warnings agree.
    details: bool,
}

/// A run that was cancelled holds the first points of its branch, and the rerun goes on to the
/// end: cuts the rerun down to what the file holds, so that the two compare. A branch that
/// stopped for another reason before the cancel stays whole. The last stored point of a
/// cancelled branch can come from a step that the cancel cut short, so it may differ, and so
/// may a special point found at it or left unrefined. Returns how many stored points are
/// compared and a note for each last point that is not.
fn cut_to_stored(
    stored: &Value,
    rec: &RunRec,
    status: &mut Value,
    new: &mut Executed,
    tol: f64,
) -> (usize, Vec<String>) {
    let (mut compared, mut notes) = (0, Vec::new());
    let empty = Vec::new();
    let branches = stored["branches"].as_array().unwrap_or(&empty);
    status["state"] = stored["state"].clone();
    if let Some(fresh) = status["branches"].as_array_mut() {
        fresh.truncate(branches.len());
    }
    new.rows.truncate(branches.len());
    new.specials.truncate(branches.len());
    for (b, (old, rows)) in branches.iter().zip(&rec.rows).enumerate() {
        let n = rows.rows();
        let cols = rows.cols();
        compared += n;
        if old["stop"] != "Cancelled"
            || new
                .rows
                .get(b)
                .is_none_or(|r| r.rows() < n || r.cols() != cols)
        {
            continue;
        }
        let mut data = new.rows[b].data()[..n * cols].to_vec();
        if n > 0 {
            let last = (n - 1) * cols;
            let mut acc = Acc::new();
            acc.add(
                "",
                &Block::row(rows.data()[last..].to_vec()),
                &Block::row(data[last..].to_vec()),
            );
            if acc.max_rel > tol {
                data[last..].copy_from_slice(&rows.data()[last..]);
                compared -= 1;
                notes.push(format!(
                    "branch {}: the last stored point differs and is not compared, as a \
                     cancel can cut its step short",
                    b + 1
                ));
            }
        }
        new.rows[b] = Block::new(n, cols, data);
        cut_specials(old, &rec.specials, status, new, b, n);
        let branch = &mut status["branches"][b];
        branch["points"] = json!(n);
        branch["stop"] = old["stop"].clone();
        branch["warnings"] = old["warnings"].clone();
    }
    (compared, notes)
}

/// The special points of the cut branch `b` of `n` points: for each stored one the point of
/// the rerun with its label and index, or the stored one where the cancel excuses it; a point
/// that the rerun finds before the last stored point and the file lacks stays, and so fails.
fn cut_specials(
    old: &Value,
    stored: &[Block],
    status: &mut Value,
    new: &mut Executed,
    b: usize,
    n: usize,
) {
    let (Some(was), Some(rows)) = (old["specials"].as_array(), stored.get(b)) else {
        return;
    };
    let fresh = status["branches"][b]["specials"].as_array();
    let (Some(fresh), Some(new_rows)) = (fresh, new.specials.get(b)) else {
        return;
    };
    let cols = new_rows.cols();
    if rows.rows() != was.len() || new_rows.rows() != fresh.len() || rows.cols() != cols {
        return;
    }
    let row = |block: &Block, k: usize| block.data()[k * cols..(k + 1) * cols].to_vec();
    let same = |x: &Value, y: &Value| x["label"] == y["label"] && x["index"] == y["index"];
    // Found at the last stored point, or past it.
    let late = |x: &Value| {
        x["index"]
            .as_u64()
            .is_some_and(|i| i.saturating_add(1) >= n as u64)
    };
    let (mut list, mut data) = (Vec::new(), Vec::new());
    for (k, s) in was.iter().enumerate() {
        match fresh.iter().position(|f| same(f, s)) {
            Some(j) if fresh[j]["refined"] == s["refined"] => {
                list.push(fresh[j].clone());
                data.extend(row(new_rows, j));
            }
            found => {
                // The rerun drops an unrefined BP that is no branch point.
                if found.is_some() || late(s) || (s["label"] == "BP" && s["refined"] == false) {
                    list.push(s.clone());
                    data.extend(row(rows, k));
                }
            }
        }
    }
    for (j, f) in fresh.iter().enumerate() {
        if !late(f) && !was.iter().any(|s| same(f, s)) {
            list.push(f.clone());
            data.extend(row(new_rows, j));
        }
    }
    new.specials[b] = Block::new(list.len(), cols, data);
    status["branches"][b]["specials"] = Value::Array(list);
}

/// Two values of a status, numbers by their value: `1` is `1.0`, as MATLAB reads them.
fn same_value(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => x.as_f64() == y.as_f64(),
        (Value::Array(x), Value::Array(y)) => {
            x.len() == y.len() && x.iter().zip(y).all(|(x, y)| same_value(x, y))
        }
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len()
                && x.iter()
                    .all(|(k, v)| y.get(k).is_some_and(|w| same_value(v, w)))
        }
        _ => a == b,
    }
}

/// What a branch says about its special points and its run apart from labels, indexes and the
/// numbers of the blocks: the coefficients of each special point and the warnings. A value the
/// file does not store (absent or null) is not compared.
fn detail_differences(stored: &Value, new: &Value) -> Vec<String> {
    const SHOWN: usize = 3;
    let changed = |was: &Value, is: &Value| !was.is_null() && !same_value(was, is);
    let mut out = Vec::new();
    let specials = stored["specials"].as_array().into_iter().flatten();
    let fresh = new["specials"].as_array().into_iter().flatten();
    for (k, (s, n)) in specials.zip(fresh).enumerate() {
        let mut names: Vec<&str> = [
            "coefficient",
            "coefficient2",
            "omega",
            "normalization",
            "refined",
        ]
        .into_iter()
        .filter(|&key| changed(&s[key], &n[key]))
        .collect();
        if let Some(map) = s["coefficients"].as_object() {
            names.extend(
                map.iter()
                    .filter(|&(name, was)| changed(was, &n["coefficients"][name.as_str()]))
                    .map(|(name, _)| name.as_str()),
            );
        }
        if !names.is_empty() {
            out.push(format!(
                "special point {} ({}): {} {}",
                k + 1,
                s["label"].as_str().unwrap_or("?"),
                names.join(", "),
                if names.len() == 1 {
                    "differs"
                } else {
                    "differ"
                }
            ));
        }
    }
    if out.len() > SHOWN {
        let more = out.len() - SHOWN;
        out.truncate(SHOWN);
        out.push(format!("{more} more special points differ"));
    }
    if changed(&stored["warnings"], &new["warnings"]) {
        out.push("warnings differ".to_owned());
    }
    out
}

/// Compares what the status JSON of two runs says apart from the numbers of the blocks.
fn compare_status(stored: &Value, new: &Value, notes: &mut Vec<String>) -> StatusCheck {
    let same = |key: &str| stored[key] == new[key];
    let empty = Vec::new();
    let sb = stored["branches"].as_array().unwrap_or(&empty);
    let nb = new["branches"].as_array().unwrap_or(&empty);
    let mut structure = same("kind") && same("n") && same("stride") && sb.len() == nb.len();
    let mut labels = true;
    let mut details = true;
    let mut stops = same("state");
    if !same("state") {
        notes.push(format!(
            "state: \"{}\" stored, \"{}\" replayed",
            stored["state"].as_str().unwrap_or("?"),
            new["state"].as_str().unwrap_or("?")
        ));
    }
    for (i, (s, n)) in sb.iter().zip(nb).enumerate() {
        if s["points"] != n["points"] {
            structure = false;
            notes.push(format!(
                "branch {}: {} points stored, {} replayed",
                i + 1,
                s["points"],
                n["points"]
            ));
        }
        if s["stop"] != n["stop"] {
            stops = false;
            notes.push(format!(
                "branch {}: stop {} stored, {} replayed",
                i + 1,
                s["stop"],
                n["stop"]
            ));
        }
        let key = |v: &Value| -> Vec<(Value, Value)> {
            v["specials"]
                .as_array()
                .unwrap_or(&empty)
                .iter()
                .map(|x| (x["label"].clone(), x["index"].clone()))
                .collect()
        };
        if key(s) != key(n) {
            labels = false;
            notes.push(format!("branch {}: special points differ", i + 1));
        } else {
            for what in detail_differences(s, n) {
                details = false;
                notes.push(format!("branch {}: {what}", i + 1));
            }
        }
    }
    StatusCheck {
        structure,
        labels,
        stops,
        details,
    }
}

/// The problem text that a replay sends to the engine for a run record (SPEC 8af-2). A run of
/// 1.0.0 that was thinned has the key `thin` and no key `thin_rule`; it was thinned with the
/// split rule that 1.0.1 calls rule 1, and the engine keeps other rows with its own default, so
/// this adds `,"thin_rule":1` before the last `}`. The stored text is not changed, and any
/// other problem, or a text that is not a JSON object, comes back as it is.
pub fn replay_problem(problem: &str) -> Cow<'_, str> {
    let Ok(Value::Object(map)) = serde_json::from_str::<Value>(problem) else {
        return Cow::Borrowed(problem);
    };
    if !map.contains_key("thin") || map.contains_key("thin_rule") {
        return Cow::Borrowed(problem);
    }
    let Some(last) = problem.rfind('}') else {
        return Cow::Borrowed(problem);
    };
    Cow::Owned(format!(
        "{},\"thin_rule\":1{}",
        &problem[..last],
        &problem[last..]
    ))
}

/// What does not fit between a run record and what it is replayed with. The replay sends the
/// stored problem text, the start and the parameters to the engine; `type`, `free`, `grid`
/// and `n` are not sent, so a damaged one would pass unless it is checked here. A problem
/// text that is not a JSON object is left to the engine.
fn misfit(rec: &RunRec, states: Option<u64>) -> Option<String> {
    if let Some(n) = states
        && rec.n as u64 != n
    {
        return Some(format!("n is {} but the model has {n} states", rec.n));
    }
    let Ok(Value::Object(problem)) = serde_json::from_str::<Value>(&rec.problem) else {
        return None;
    };
    // The options of an equilibrium solve have no type, free parameter or mesh.
    let of_run = |key: &str| problem.get(key).filter(|_| rec.kind != Kind::Equilibrium);
    let ty = of_run("type").and_then(Value::as_str).unwrap_or("");
    if (rec.kind == Kind::Equilibrium || !ty.is_empty()) && rec.ty != ty {
        return Some(format!(
            "type is \"{}\" but the stored problem is of type \"{ty}\"",
            rec.ty
        ));
    }
    let free: Vec<&str> = match of_run("free") {
        Some(Value::String(s)) => vec![s],
        Some(Value::Array(a)) => a.iter().filter_map(Value::as_str).collect(),
        _ => Vec::new(),
    };
    if rec.free != free {
        return Some(format!(
            "free is {:?} but the stored problem continues {free:?}",
            rec.free
        ));
    }
    let count = |key: &str| of_run(key).and_then(Value::as_f64);
    // A delay cycle also stores the number of multipliers of a row and, after it, 1 when the
    // rows end with the adapted mesh.
    let delay_cycle = ty == "LC" && problem.contains_key("omega");
    let fits = match (count("ntst"), count("ncol")) {
        (Some(ntst), Some(ncol)) => {
            let multipliers = problem
                .get("floquet")
                .and_then(|f| f["count"].as_f64())
                .unwrap_or(0.0);
            rec.grid.len() >= 2
                && rec.grid.len() <= if delay_cycle { 4 } else { 2 }
                && rec.grid[0] as f64 == ntst
                && rec.grid[1] as f64 == ncol
                && rec
                    .grid
                    .get(2)
                    .map_or(!delay_cycle || multipliers == 0.0, |&g| {
                        g as f64 == multipliers
                    })
                && rec.grid.get(3).is_none_or(|&g| g == 1)
        }
        _ => rec.grid.is_empty(),
    };
    (!fits).then(|| {
        format!(
            "grid is {:?}, which is not the mesh of the stored problem",
            rec.grid
        )
    })
}

// ---------------------------------------------------------------------------------------
// Comparison without phase. Another platform or engine can give the orbits of a run of
// cycles or HOM orbits with another phase and mesh, so a run that fails on values only is
// compared again by parameters, periods, multipliers and the orbits as curves (as
// phasecont.internal.replayOrbits does it).

/// Limits of the comparison without phase: parameters and periods, multipliers, orbits.
const ORBIT_LIMITS: [f64; 3] = [1e-3, 1e-2, 1e-3];

/// The columns of a row of a cycle or HOM run.
struct OrbitRow {
    n: usize,
    ncol: usize,
    /// Length of the orbit, `n (ntst ncol + 1)`, stored from column 1.
    states: usize,
    /// Parameters, the saddle of a HOM curve and the period.
    values: Vec<usize>,
    /// First column of the real parts and number of multipliers (or saddle eigenvalues);
    /// the imaginary parts follow the real parts.
    multipliers: (usize, usize),
    /// Column of the first of the `ntst + 1` mesh values, `None` for a uniform mesh.
    mesh: Option<usize>,
}

/// The layout of the rows of `rec`, or `None` when it is not a run of cycles.
fn orbit_row(kind: &str, rec: &RunRec) -> Option<OrbitRow> {
    let (ntst, ncol) = (*rec.grid.first()?, *rec.grid.get(1)?);
    let n = rec.n;
    let states = n * (ntst * ncol + 1);
    let t = 1 + states;
    // A delay cycle: [alpha, u, T, h, iters, mu_re, mu_im, trivial_error, ...]. A run without
    // Floquet stores no number of multipliers; its rows are the only ones this short.
    let short = rec.rows.first().is_some_and(|b| b.cols() == states + 5);
    let (values, multipliers, mesh) = if rec.grid.len() > 2 || short {
        // An adapted mesh ends the row.
        let adapted = rec.grid.get(3) == Some(&1);
        let cols = rec.rows.first()?.cols();
        let mesh = adapted.then(|| cols - (ntst + 1));
        let count = rec.grid.get(2).copied().unwrap_or(0);
        (vec![0, t], (t + 3, count), mesh)
    } else {
        let (values, mesh) = match kind {
            "LC" => (vec![0, t], t + 1),
            "LPC" | "PD" => (vec![0, t, t + 1], t + 2),
            "NS" => (vec![0, t, t + 1, t + 2], t + 3),
            "HOM" => {
                let mut v = vec![0, t];
                v.extend(t + 1..t + n + 2);
                (v, t + n + 2)
            }
            _ => return None,
        };
        (values, (mesh + ntst + 1, n), Some(mesh))
    };
    matches!(kind, "LC" | "LPC" | "PD" | "NS" | "HOM").then_some(OrbitRow {
        n,
        ncol,
        states,
        values,
        multipliers,
        mesh,
    })
}

/// A NaN as infinity: `f64::max` would pass over it.
fn unequal(d: f64) -> f64 {
    if d.is_nan() { f64::INFINITY } else { d }
}

/// `|a - b|` over the size of the stored value `b`, 0 for the same value or two NaN and
/// infinite where one of them is not finite.
/// Below 1 the size is that of `column`, the largest value of the same stored quantity, so
/// that a small quantity is not compared as if it were of size 1. `floor` keeps the size
/// away from the noise about zero; it is at most 1.
fn relative(a: f64, b: f64, column: f64, floor: f64) -> f64 {
    if a == b || (a.is_nan() && b.is_nan()) {
        0.0
    } else {
        unequal((a - b).abs() / b.abs().max(column.min(1.0)).max(floor))
    }
}

/// The largest relative distance of the multipliers of one row from those of the other,
/// each taken once. NaN entries (not computed) are left out.
fn set_distance(a: &[f64], b: &[f64], first: usize, count: usize, floor: f64) -> f64 {
    let pairs = |row: &[f64]| -> Vec<(f64, f64)> {
        (first..first + count)
            .map(|j| (row[j], row[j + count]))
            .filter(|(re, im)| !re.is_nan() && !im.is_nan())
            .collect()
    };
    let (mut left, right) = (pairs(a), pairs(b));
    if left.len() != right.len() {
        return f64::INFINITY;
    }
    // The eigenvalues of a saddle have the unit of 1 over time, so below 1 the size is
    // that of the largest one of the row. A cycle holds the multiplier 1.
    let row = right.iter().fold(0.0, |m, x| f64::max(m, x.0.hypot(x.1)));
    let mut worst = 0.0f64;
    for (re, im) in right {
        let scale = re.hypot(im).max(row.min(1.0)).max(floor);
        let near = left
            .iter()
            .map(|x| {
                if *x == (re, im) {
                    0.0
                } else {
                    unequal((x.0 - re).hypot(x.1 - im) / scale)
                }
            })
            .enumerate()
            .min_by(|x, y| x.1.total_cmp(&y.1));
        if let Some((i, d)) = near {
            worst = worst.max(d);
            left.swap_remove(i);
        }
    }
    worst
}

/// The collocation polynomials of an orbit, four points per mesh point, each state divided
/// by `scale`.
fn curve(u: &[f64], n: usize, ncol: usize, scale: &[f64]) -> Vec<f64> {
    const SUB: usize = 4;
    // Lagrange weights of the ncol + 1 points of an interval at SUB * ncol places.
    let weights: Vec<f64> = (0..SUB * ncol)
        .flat_map(|s| {
            let t = s as f64 / SUB as f64;
            (0..=ncol).map(move |k| {
                (0..=ncol)
                    .filter(|&j| j != k)
                    .map(|j| (t - j as f64) / (k as f64 - j as f64))
                    .product::<f64>()
            })
        })
        .collect();
    let ntst = (u.len() / n - 1) / ncol;
    let mut out = Vec::with_capacity((ntst * ncol * SUB + 1) * n);
    for i in 0..ntst {
        for w in weights.chunks_exact(ncol + 1) {
            for c in 0..n {
                let v: f64 = w
                    .iter()
                    .enumerate()
                    .map(|(k, w)| w * u[(i * ncol + k) * n + c])
                    .sum();
                out.push(v / scale[c]);
            }
        }
    }
    let last = &u[ntst * ncol * n..];
    out.extend(last.iter().zip(scale).map(|(v, s)| v / s));
    out
}

/// The square of the distance of `p` from the segment from `a` to `b`.
fn to_segment(p: &[f64], a: &[f64], b: &[f64]) -> f64 {
    let (mut ee, mut pe) = (0.0, 0.0);
    for ((&p, &a), &b) in p.iter().zip(a).zip(b) {
        ee += (b - a) * (b - a);
        pe += (p - a) * (b - a);
    }
    let s = if ee > 0.0 {
        (pe / ee).clamp(0.0, 1.0)
    } else {
        0.0
    };
    p.iter()
        .zip(a)
        .zip(b)
        .map(|((&p, &a), &b)| {
            let d = p - a - s * (b - a);
            d * d
        })
        .sum()
}

/// The largest distance of a mesh point of the orbit `u` from the curve `line`. The search
/// for a point starts at the segment of the point before and stops at one within `near`.
fn to_curve(u: &[f64], line: &[f64], n: usize, scale: &[f64], near: f64) -> f64 {
    let segments = line.len() / n - 1;
    let (mut worst, mut at) = (0.0f64, 0);
    let mut p = vec![0.0; n];
    for node in u.chunks_exact(n) {
        for ((p, v), s) in p.iter_mut().zip(node).zip(scale) {
            *p = v / s;
        }
        let mut best = f64::INFINITY;
        for step in 0..segments {
            let k = (at + step) % segments;
            let d = to_segment(&p, &line[k * n..k * n + n], &line[k * n + n..k * n + 2 * n]);
            if d < best {
                best = d;
                if d <= near * near {
                    at = k;
                    break;
                }
            }
        }
        worst = worst.max(best);
    }
    worst.sqrt()
}

/// The time mean and the root mean square of each state over one period, by Simpson's rule
/// on the points of [`curve`] and the interval widths of `mesh`.
fn moments(line: &[f64], n: usize, mesh: &[f64]) -> Vec<f64> {
    let ntst = mesh.len() - 1;
    // Points of `line` per mesh interval, an even number.
    let m = (line.len() / n - 1) / ntst;
    let mut sum = vec![0.0; 2 * n];
    for i in 0..ntst {
        let h = (mesh[i + 1] - mesh[i]) / (3 * m) as f64;
        for s in 0..=m {
            let w = h * if s == 0 || s == m {
                1.0
            } else if s & 1 == 1 {
                4.0
            } else {
                2.0
            };
            for c in 0..n {
                let v = line[(i * m + s) * n + c];
                sum[c] += w * v;
                sum[n + c] += w * v * v;
            }
        }
    }
    sum[n..].iter_mut().for_each(|v| *v = v.max(0.0).sqrt());
    sum
}

/// The largest difference between two orbits, each a pair of the states and the mesh: the
/// distance of the orbits as curves, both ways, and the differences of the mean and the root
/// mean square of each state, which also fail a changed orbit of one state. Each state is
/// scaled by its largest size in `stored`, at least `floor`.
fn orbit_difference(
    new: (&[f64], &[f64]),
    stored: (&[f64], &[f64]),
    n: usize,
    ncol: usize,
    near: f64,
    floor: f64,
) -> f64 {
    let ((new, new_mesh), (stored, stored_mesh)) = (new, stored);
    let scale: Vec<f64> = (0..n)
        .map(|c| {
            stored
                .iter()
                .skip(c)
                .step_by(n)
                .fold(floor, |m, v| f64::max(m, v.abs()))
        })
        .collect();
    let (old, fresh) = (curve(stored, n, ncol, &scale), curve(new, n, ncol, &scale));
    let ahead = to_curve(new, &old, n, &scale, near);
    let back = to_curve(stored, &fresh, n, &scale, near);
    moments(&fresh, n, new_mesh)
        .iter()
        .zip(moments(&old, n, stored_mesh))
        .fold(ahead.max(back), |m, (a, b)| m.max(unequal((a - b).abs())))
}

/// Compares the rows and specials of a rerun without their phase. The blocks have the same
/// shapes. An empty result means that they agree within the limits.
fn compare_orbits(layout: &OrbitRow, stored: &[&Block], new: &[&Block], tol: f64) -> Vec<String> {
    let limits = ORBIT_LIMITS.map(|l| l.max(tol));
    // A difference of `tol` passes the comparison of the values, so about zero the size of a
    // quantity is not taken below `tol` over the limit.
    let floors = limits.map(|l| (tol / l).min(1.0));
    // The largest stored size of each of `layout.values`.
    let columns: Vec<f64> = layout
        .values
        .iter()
        .map(|&j| {
            stored
                .iter()
                .flat_map(|s| s.data.chunks_exact(s.cols.max(1)))
                .fold(0.0, |m, row| f64::max(m, row[j].abs()))
        })
        .collect();
    let mut worst = [0.0f64; 3];
    for (s, n) in stored.iter().zip(new) {
        let cols = s.cols.max(1);
        for (y, x) in s.data.chunks_exact(cols).zip(n.data.chunks_exact(cols)) {
            for (&j, &column) in layout.values.iter().zip(&columns) {
                worst[0] = worst[0].max(relative(x[j], y[j], column, floors[0]));
            }
            let (first, count) = layout.multipliers;
            worst[1] = worst[1].max(set_distance(x, y, first, count, floors[1]));
            let (u, w) = (&x[1..=layout.states], &y[1..=layout.states]);
            let ntst = (layout.states / layout.n - 1) / layout.ncol;
            let uniform: Vec<f64>;
            let (h, k) = match layout.mesh {
                Some(m) => (&x[m..=m + ntst], &y[m..=m + ntst]),
                None => {
                    uniform = (0..=ntst).map(|i| i as f64 / ntst as f64).collect();
                    (&uniform[..], &uniform[..])
                }
            };
            if u.iter()
                .chain(h)
                .zip(w.iter().chain(k))
                .any(|(a, b)| a.to_bits() != b.to_bits())
            {
                let near = 0.1 * limits[2];
                let (n, ncol, floor) = (layout.n, layout.ncol, floors[2]);
                let d = orbit_difference((u, h), (w, k), n, ncol, near, floor);
                worst[2] = worst[2].max(d);
            }
        }
    }
    ["parameters and periods", "multipliers", "orbits"]
        .iter()
        .zip(worst.iter().zip(&limits))
        .filter(|(_, (w, l))| *w > *l || w.is_nan())
        .map(|(what, (w, l))| format!("the {what} differ by {w:.3e}, at most {l:.1e}"))
        .collect()
}
fn replay_run(model: &ModelHandle<'_>, rec: &RunRec, index: usize, tol: f64) -> RunReport {
    let t0 = Instant::now();
    let mut report = RunReport {
        index,
        kind: rec.kind,
        ty: rec.ty.clone(),
        pass: false,
        identical: false,
        max_rel_diff: f64::INFINITY,
        rows_match: false,
        labels_match: false,
        stop_match: false,
        comparison: "values",
        seconds: 0.0,
        message: String::new(),
    };
    if let Some(what) = misfit(rec, model.info()["n"].as_u64()) {
        report.message = what;
        return report;
    }
    let mut acc = Acc::new();
    let mut notes = Vec::new();
    // The rerun of a continuation, for the comparison without phase.
    let mut rerun = None;
    // The number of stored points a cancelled run compares.
    let mut cancelled = None;
    let (labels, stops, structure, details) = if let Some(stored) = &rec.result {
        match model.equilibrium(&rec.problem, rec.u0.data(), rec.p.data()) {
            Ok(new) => {
                acc.add("result.u", &stored.u, &new.u);
                acc.add("result.eig_re", &stored.eig_re, &new.eig_re);
                acc.add("result.eig_im", &stored.eig_im, &new.eig_im);
                (true, true, true, true)
            }
            Err(e) => {
                report.message = format!("replay failed: {e}");
                report.seconds = t0.elapsed().as_secs_f64();
                return report;
            }
        }
    } else {
        match model.run(&replay_problem(&rec.problem), rec.u0.data(), rec.p.data()) {
            Ok(mut new) => {
                let stored_status: Value = serde_json::from_str(&rec.status).unwrap_or(Value::Null);
                let mut new_status: Value =
                    serde_json::from_str(&new.status).unwrap_or(Value::Null);
                if stored_status["state"] == "cancelled" {
                    let (compared, late) =
                        cut_to_stored(&stored_status, rec, &mut new_status, &mut new, tol);
                    cancelled = Some((compared, late.is_empty()));
                    notes.push(match compared {
                        0 => "cancelled run: no stored points to compare".to_owned(),
                        n => format!("cancelled run: {n} stored points compared"),
                    });
                    notes.extend(late);
                }
                let c = compare_status(&stored_status, &new_status, &mut notes);
                if rec.rows.len() != new.rows.len() {
                    notes.push(format!(
                        "{} branches stored, {} replayed",
                        rec.rows.len(),
                        new.rows.len()
                    ));
                }
                for (b, (s, n)) in rec.rows.iter().zip(&new.rows).enumerate() {
                    acc.add(&format!("rows[{}]", b + 1), s, n);
                }
                for (b, (s, n)) in rec.specials.iter().zip(&new.specials).enumerate() {
                    acc.add(&format!("specials[{}]", b + 1), s, n);
                }
                let kind = stored_status["kind"].as_str().unwrap_or("").to_owned();
                let same_shapes = c.structure && rec.rows.len() == new.rows.len();
                rerun = Some((kind, new));
                (c.labels, c.stops, same_shapes, c.details)
            }
            Err(e) => {
                report.message = format!("replay failed: {e}");
                report.seconds = t0.elapsed().as_secs_f64();
                return report;
            }
        }
    };
    report.seconds = t0.elapsed().as_secs_f64();
    report.identical = acc.identical && structure && labels && stops && details;
    report.max_rel_diff = acc.max_rel;
    report.rows_match = acc.shapes && structure;
    report.labels_match = labels;
    report.stop_match = stops;
    let within = acc.max_rel <= tol;
    if !within && acc.max_rel.is_finite() {
        acc.notes.push(format!(
            "largest relative difference {:.3e} exceeds tol {tol:.3e}",
            acc.max_rel
        ));
    }
    notes.append(&mut acc.notes);
    report.message = notes.join("; ");
    report.pass = report.rows_match && labels && stops && within;
    if !report.pass
        && report.rows_match
        && labels
        && stops
        && acc.max_rel.is_finite()
        && let Some((kind, new)) = &rerun
        && let Some(layout) = orbit_row(kind, rec)
    {
        let stored: Vec<&Block> = rec.rows.iter().chain(&rec.specials).collect();
        let fresh: Vec<&Block> = new.rows.iter().chain(&new.specials).collect();
        report.comparison = "orbits";
        let differs = compare_orbits(&layout, &stored, &fresh, tol);
        report.pass = differs.is_empty();
        if differs.is_empty() {
            // The last note is the one on `tol` above, which does not fail this run.
            notes.pop();
            notes.push(format!(
                "passed on the comparison without phase; the largest relative difference of \
                 the values is {:.3e}, over tol {tol:.3e}",
                acc.max_rel
            ));
            report.message = notes.join("; ");
        } else {
            report.message = format!("{}; without phase {}", report.message, differs.join("; "));
        }
    }
    if let Some((compared, last_compared)) = cancelled {
        // With nothing stored nothing was compared.
        report.identical &= last_compared && compared > 0;
        report.pass &= compared > 0;
    }
    report
}

/// Reruns every run of the session and compares. An error means the session cannot be
/// replayed at all: the model does not parse, or its source does not hash to the recorded
/// SHA-256.
pub fn replay(session: &Session, opts: ReplayOptions) -> Result<Report, String> {
    let engine = Engine::load()?;
    let evaluator = if opts.fallback || session.model.evaluator == "fallback" {
        Evaluator::Fallback
    } else {
        // An "aot" library path belongs to the machine that recorded it.
        Evaluator::Jit
    };
    let model = engine
        .model(&session.model.source, evaluator)
        .map_err(|e| format!("the model does not load: {e}"))?;
    if model.sha256() != session.model.sha256 {
        return Err(format!(
            "hash mismatch: the model source hashes to {} but the file records {}",
            model.sha256(),
            session.model.sha256
        ));
    }
    let (name, version) = engine.version();
    let runs = session
        .runs
        .iter()
        .enumerate()
        .map(|(i, rec)| replay_run(&model, rec, i + 1, opts.tol))
        .collect();
    Ok(Report {
        tol: opts.tol,
        engine: format!("{name} {version}"),
        evaluator: evaluator.name(),
        runs,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_number_written_without_its_point_is_the_same_number() {
        // Another JSON writer may store 1.0 as 1; phasecont.session.replay
        // compares doubles.
        let stored = json!({"specials": [{"label": "H", "coefficient": 1,
            "omega": 2, "coefficients": {"a": -1, "b": [3]}}], "warnings": []});
        let new = json!({"specials": [{"label": "H", "coefficient": 1.0,
            "omega": 2.0, "coefficients": {"a": -1.0, "b": [3.0]}}], "warnings": []});
        assert_eq!(detail_differences(&stored, &new), Vec::<String>::new());
        let other = json!({"specials": [{"label": "H", "coefficient": 1.5,
            "omega": 2.0, "coefficients": {"a": -1.0, "b": [4.0]}}], "warnings": []});
        assert_eq!(
            detail_differences(&stored, &other),
            vec!["special point 1 (H): coefficient, b differ".to_owned()]
        );
    }

    const SPECIAL: [f64; 10] = [
        f64::NAN,
        f64::INFINITY,
        f64::NEG_INFINITY,
        -0.0,
        0.0,
        5e-324,
        // The largest subnormal, then the smallest normal.
        f64::from_bits(0x000f_ffff_ffff_ffff),
        f64::MAX,
        f64::MIN_POSITIVE,
        std::f64::consts::PI,
    ];

    fn sample_run(kind: Kind) -> RunRec {
        let eq = kind == Kind::Equilibrium;
        RunRec {
            kind,
            problem: if eq {
                r#"{"max_newton":50}"#.to_owned()
            } else {
                r#"{"type":"EP","free":"a"}"#.to_owned()
            },
            status: if eq {
                String::new()
            } else {
                r#"{"state":"done","branches":[]}"#.to_owned()
            },
            ty: if eq { String::new() } else { "EP".to_owned() },
            free: if eq { vec![] } else { vec!["a".to_owned()] },
            grid: vec![],
            n: 2,
            u0: Block::row(vec![0.5, -0.0]),
            p: Block::row(vec![1.0]),
            rows: if eq {
                vec![]
            } else {
                vec![Block::new(2, 5, SPECIAL.to_vec()), Block::new(0, 5, vec![])]
            },
            specials: if eq {
                vec![]
            } else {
                vec![Block::new(0, 5, vec![]), Block::new(0, 5, vec![])]
            },
            result: eq.then(|| EqResult {
                u: Block::row(vec![1.0, 2.0]),
                eig_re: Block::row(vec![-1.0, -2.0]),
                eig_im: Block::row(vec![0.0, 0.5]),
            }),
        }
    }

    fn sample() -> Session {
        Session {
            created: "2026-11-01T00:00:00Z".to_owned(),
            engine_name: "pckern".to_owned(),
            engine_version: "0.1.0".to_owned(),
            platform: "glnxa64".to_owned(),
            matlab: "2026b".to_owned(),
            model: ModelRec {
                name: "m.ode".to_owned(),
                source: "x'=-x\ndone\n".to_owned(),
                sha256: "0".repeat(64),
                evaluator: "jit".to_owned(),
            },
            runs: vec![
                sample_run(Kind::Continuation),
                sample_run(Kind::Equilibrium),
            ],
            items: vec![Item { run: 1, branch: 2 }, Item { run: 2, branch: 0 }],
        }
    }

    #[test]
    fn a_block_keeps_every_bit() {
        let b = Block::new(2, 5, SPECIAL.to_vec());
        let back = Block::from_json(&b.to_json(), "b").unwrap();
        assert!(back.same_bits(&b));
        assert_eq!((back.rows(), back.cols()), (2, 5));
    }

    #[test]
    fn block_bytes_are_row_major_little_endian() {
        let b = Block::new(2, 3, vec![1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
        let v = b.to_json();
        let bytes = base64::decode(v["f64le"].as_str().unwrap()).unwrap();
        let first = f64::from_le_bytes(bytes[8..16].try_into().unwrap());
        assert_eq!(first, 2.0, "the second value of the first row comes second");
        assert_eq!(v["shape"], json!([2, 3]));
    }

    #[test]
    fn empty_blocks_keep_their_shape() {
        for (r, c) in [(0, 4), (3, 0), (0, 0)] {
            let b = Block::new(r, c, vec![]);
            let v = b.to_json();
            assert_eq!(v["f64le"], "");
            let back = Block::from_json(&v, "b").unwrap();
            assert_eq!((back.rows(), back.cols()), (r, c));
        }
    }

    #[test]
    fn bad_blocks_are_errors_that_name_the_key() {
        let bad = [
            json!(3),
            json!({"shape":[1,2,3],"f64le":""}),
            json!({"shape":[-1,2],"f64le":""}),
            json!({"shape":[1.5,2],"f64le":""}),
            json!({"shape":[1,1]}),
            json!({"shape":[1,1],"f64le":7}),
            json!({"shape":[1,1],"f64le":"AAAA"}),
            json!({"shape":[1,1],"f64le":"AAAAAAAAAAA"}),
            json!({"shape":[usize::MAX,2],"f64le":""}),
        ];
        for v in bad {
            let e = Block::from_json(&v, "runs[0].u0").unwrap_err();
            assert!(e.starts_with("runs[0].u0"), "{e}");
        }
    }

    #[test]
    fn a_session_round_trips() {
        let s = sample();
        let back = Session::parse(&s.to_text()).unwrap();
        assert_eq!(back.created, s.created);
        assert_eq!(back.model.source, s.model.source);
        assert_eq!(back.items, s.items);
        assert_eq!(back.runs.len(), 2);
        let (a, b) = (&back.runs[0], &s.runs[0]);
        assert_eq!(a.kind, Kind::Continuation);
        assert_eq!(a.problem, b.problem);
        assert_eq!(a.status, b.status);
        assert_eq!(a.free, b.free);
        assert!(a.u0.same_bits(&b.u0));
        assert!(a.rows[0].same_bits(&b.rows[0]));
        assert_eq!(a.rows[1].rows(), 0);
        let (ra, rb) = (
            back.runs[1].result.as_ref().unwrap(),
            s.runs[1].result.as_ref().unwrap(),
        );
        assert!(ra.eig_im.same_bits(&rb.eig_im));
        // The text is stable: writing what was read gives the same bytes.
        assert_eq!(back.to_text(), s.to_text());
    }

    #[test]
    fn xor1_blocks_keep_every_bit_and_code_column_by_column() {
        // Distinct columns, so a row-major and a column-major reading differ.
        let b = Block::new(2, 3, vec![1.0, 10.0, 100.0, 2.0, 20.0, 200.0]);
        let mut coded = false;
        let v = b.to_json_as(true, &mut coded);
        assert!(coded && v.get("f64le").is_none());
        let bytes = base64::decode(v["xor1"].as_str().unwrap()).unwrap();
        let cm = [1.0, 2.0, 10.0, 20.0, 100.0, 200.0];
        assert_eq!(bytes, pckern::xor1::encode(2, 3, &cm));
        let back = Block::from_json(&v, "b").unwrap();
        assert!(back.same_bits(&b));

        let s = Block::new(2, 5, SPECIAL.to_vec());
        let mut coded = false;
        let v = s.to_json_as(true, &mut coded);
        assert!(Block::from_json(&v, "b").unwrap().same_bits(&s));
    }

    #[test]
    fn the_shared_xor1_fixture_is_what_both_sides_write() {
        // tests/+fixtures/xor1_block.json holds the 2-by-3 block with rows
        // [1 10 100] and [2 20 200]. SessionTest reads and writes the same
        // file from MATLAB, so a change of orientation on either side fails.
        let path = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../tests/+fixtures/xor1_block.json"
        );
        let text = std::fs::read_to_string(path).unwrap();
        let v: Value = serde_json::from_str(&text).unwrap();
        let b = Block::new(2, 3, vec![1.0, 10.0, 100.0, 2.0, 20.0, 200.0]);
        assert!(Block::from_json(&v, "fixture").unwrap().same_bits(&b));
        let mut coded = false;
        assert_eq!(b.to_json_as(true, &mut coded), v);
        assert!(coded);
    }

    #[test]
    fn f64le_is_kept_when_xor1_is_not_shorter() {
        let mut coded = false;
        for b in [
            Block::new(0, 3, vec![]),
            // Nine bytes each: the residuals have no zero byte at either end.
            Block::row(vec![f64::from_bits(0x0102_0304_0506_0708)]),
        ] {
            let v = b.to_json_as(true, &mut coded);
            assert!(v.get("f64le").is_some(), "{v}");
        }
        assert!(!coded);
        let v = Block::row(vec![1.0]).to_json_as(false, &mut coded);
        assert!(v.get("f64le").is_some() && !coded);
    }

    #[test]
    fn the_version_says_whether_a_block_is_xor1() {
        let s = sample();
        let on = s.to_json();
        assert_eq!(on["version"], 2);
        assert!(on.to_string().contains("\"xor1\""));
        let off = s.to_json_as(false);
        assert_eq!(off["version"], 1);
        assert!(!off.to_string().contains("\"xor1\""));
        for v in [on, off] {
            let back = Session::parse(&v.to_string()).unwrap();
            assert!(back.runs[0].rows[0].same_bits(&s.runs[0].rows[0]));
            assert!(back.runs[0].p.same_bits(&s.runs[0].p));
        }
        // Compression on, but nothing shrinks: the file stays version 1.
        let mut plain = sample();
        let odd = Block::row(vec![f64::from_bits(0x0102_0304_0506_0708)]);
        for r in &mut plain.runs {
            r.u0 = odd.clone();
            r.p = odd.clone();
            r.rows.clear();
            r.specials.clear();
            if let Some(e) = &mut r.result {
                e.u = odd.clone();
                e.eig_re = odd.clone();
                e.eig_im = odd.clone();
            }
        }
        plain.items = vec![Item { run: 2, branch: 0 }];
        assert_eq!(plain.to_json()["version"], 1);
    }

    #[test]
    fn xor1_is_refused_in_version_1_and_when_malformed() {
        let mut v = sample().to_json();
        assert_eq!(v["version"], 2);
        v["version"] = json!(1);
        let e = Session::parse(&v.to_string()).unwrap_err();
        assert!(e.contains("needs version 2"), "{e}");

        let bad = [
            json!({"shape":[1,1],"xor1":"gA==","f64le":"AAAAAAAAAAA="}),
            json!({"shape":[1,1],"xor1":7}),
            json!({"shape":[1,1],"xor1":"gIA="}),
            json!({"shape":[2,1],"xor1":"gA=="}),
            json!({"shape":[1,1],"xor1":"BgA="}),
            json!({"shape":[usize::MAX,2],"xor1":"gA=="}),
        ];
        for v in bad {
            let e = Block::from_json(&v, "runs[0].u0").unwrap_err();
            assert!(e.starts_with("runs[0].u0"), "{e}");
        }
    }

    #[test]
    fn the_fixture_session_round_trips_compressed() {
        let path = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../tests/+fixtures/ml_small.pcsession.json"
        );
        let s = Session::read(Path::new(path)).unwrap();
        let back = Session::parse(&s.to_text()).unwrap();
        let blocks = |x: &Session| {
            x.runs
                .iter()
                .flat_map(|r| {
                    let mut v = vec![r.u0.clone(), r.p.clone()];
                    v.extend(r.rows.iter().cloned());
                    v.extend(r.specials.iter().cloned());
                    if let Some(e) = &r.result {
                        v.extend([e.u.clone(), e.eig_re.clone(), e.eig_im.clone()]);
                    }
                    v
                })
                .collect::<Vec<_>>()
        };
        let (a, b) = (blocks(&s), blocks(&back));
        assert_eq!(a.len(), b.len());
        assert!(a.iter().zip(&b).all(|(x, y)| x.same_bits(y)));
    }

    #[test]
    fn the_version_2_fixture_is_the_compressed_version_1_fixture() {
        // SPEC 8af-4: tests/+fixtures/ml_small_v2.pcsession.json is what the writer makes of
        // ml_small.pcsession.json with compression on. It is the file a 1.0.0-preview reader
        // refuses, and both readers here read it to the same bits as the version 1 file.
        let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/+fixtures/");
        let v1 = Session::read(&Path::new(dir).join("ml_small.pcsession.json")).unwrap();
        let text =
            std::fs::read_to_string(Path::new(dir).join("ml_small_v2.pcsession.json")).unwrap();
        assert_eq!(v1.to_text(), text);
        let v: Value = serde_json::from_str(&text).unwrap();
        assert_eq!(v["version"], Value::from(VERSION));
        assert!(text.contains("\"xor1\""));
        let v2 = Session::parse(&text).unwrap();
        assert_eq!(v2.to_json_as(false), v1.to_json_as(false));
    }

    #[test]
    fn the_file_has_the_documented_keys() {
        let v = sample().to_json_as(false);
        assert_eq!(v["format"], "phasecont-session");
        assert_eq!(v["version"], 1);
        assert_eq!(v["precision"], "f64");
        for key in [
            "created", "engine", "platform", "matlab", "model", "runs", "items",
        ] {
            assert!(v.get(key).is_some(), "{key}");
        }
        let eq = &v["runs"][1];
        assert!(eq.get("result").is_some() && eq.get("rows").is_none());
        assert!(v["runs"][0].get("rows").is_some() && v["runs"][0].get("result").is_none());
    }

    #[test]
    fn reading_refuses_what_it_does_not_know() {
        let edit = |f: &dyn Fn(&mut Value)| {
            let mut v = sample().to_json();
            f(&mut v);
            Session::parse(&v.to_string()).unwrap_err()
        };
        assert!(edit(&|v| v["version"] = json!(3)).contains("version 3"));
        assert!(edit(&|v| v["version"] = json!(0)).contains("version 0"));
        assert!(edit(&|v| v["format"] = json!("other")).contains("format"));
        assert!(edit(&|v| v["precision"] = json!("f32")).contains("precision"));
        assert!(
            edit(&|v| {
                v.as_object_mut().unwrap().remove("model");
            })
            .contains("model")
        );
        assert!(edit(&|v| v["runs"][0]["kind"] = json!("walk")).contains("runs[0].kind"));
        assert!(edit(&|v| v["runs"][0]["status"] = json!("[1]")).contains("runs[0].status"));
        assert!(edit(&|v| v["items"][0]["run"] = json!(9)).contains("items[0]"));
        assert!(edit(&|v| v["items"][0]["branch"] = json!(3)).contains("items[0]"));
        assert!(edit(&|v| v["items"][1]["branch"] = json!(1)).contains("items[1]"));
        assert!(edit(&|v| v["model"]["evaluator"] = json!("jlt")).contains("model.evaluator"));
        for ev in ["jit", "fallback", "aot"] {
            let mut v = sample().to_json();
            v["model"]["evaluator"] = json!(ev);
            assert!(Session::parse(&v.to_string()).is_ok(), "{ev}");
        }
        assert!(Session::parse("[]").is_err());
        assert!(Session::parse("{").unwrap_err().contains("not valid JSON"));
    }

    #[test]
    fn comparison_uses_a_relative_difference_with_a_floor_of_one() {
        let stored = Block::row(vec![1000.0, 1e-12, f64::NAN, f64::INFINITY]);
        let new = Block::row(vec![
            1000.0 + 1e-6,
            5e-12,
            f64::from_bits(f64::NAN.to_bits() ^ 1),
            f64::INFINITY,
        ]);
        let mut acc = Acc::new();
        acc.add("x", &stored, &new);
        assert!(!acc.identical);
        // 1e-6 / 1000 = 1e-9 beats the 4e-12 of the small value, which has floor 1.
        assert!((acc.max_rel - 1e-9).abs() < 1e-12, "{}", acc.max_rel);
        assert!(acc.shapes && acc.notes.is_empty(), "{:?}", acc.notes);
    }

    #[test]
    fn comparison_rejects_shape_nan_and_infinity_differences() {
        let mut acc = Acc::new();
        acc.add("a", &Block::row(vec![1.0]), &Block::row(vec![1.0, 2.0]));
        assert!(!acc.shapes);

        let mut acc = Acc::new();
        acc.add("b", &Block::row(vec![1.0]), &Block::row(vec![f64::NAN]));
        assert!(acc.max_rel.is_infinite());

        let mut acc = Acc::new();
        acc.add(
            "c",
            &Block::row(vec![f64::INFINITY]),
            &Block::row(vec![f64::NEG_INFINITY]),
        );
        assert!(acc.max_rel.is_infinite());

        let mut acc = Acc::new();
        acc.add("d", &Block::row(vec![0.0]), &Block::row(vec![-0.0]));
        assert!(!acc.identical && acc.max_rel == 0.0);
    }

    /// A row of a cycle run with 2 states on 10 intervals of 4: the unit circle started at
    /// `phase`, with the multipliers `mu`.
    fn cycle_row(phase: f64, mu: [f64; 2]) -> Vec<f64> {
        let mut row = vec![0.5];
        for k in 0..=40 {
            let a = phase + std::f64::consts::TAU * f64::from(k) / 40.0;
            row.extend([a.cos(), a.sin()]);
        }
        row.push(6.25);
        row.extend((0..=10).map(|i| f64::from(i) / 10.0));
        row.extend([mu[0], mu[1], 0.0, 0.0, 0.1, 0.2, 0.3, 0.01, 2.0]);
        row
    }

    #[test]
    fn another_phase_of_the_same_orbit_agrees() {
        let layout = OrbitRow {
            n: 2,
            ncol: 4,
            states: 82,
            values: vec![0, 83],
            multipliers: (95, 2),
            mesh: Some(84),
        };
        let differs = |row: Vec<f64>| {
            let stored = Block::new(1, 104, cycle_row(0.0, [1.0, 0.25]));
            compare_orbits(&layout, &[&stored], &[&Block::new(1, 104, row)], 1e-8)
        };
        // Started elsewhere, the multipliers in the other order, other step and tests.
        let mut other = cycle_row(0.4, [0.25, 1.0]);
        other[101] = 7.0;
        assert_eq!(differs(other), Vec::<String>::new());
        let mut moved = cycle_row(0.4, [1.0, 0.25]);
        moved[0] += 0.01;
        assert!(differs(moved)[0].starts_with("the parameters and periods differ"));
        let grown = differs(cycle_row(0.4, [1.0, 0.35]));
        assert!(grown[0].starts_with("the multipliers differ"), "{grown:?}");
        let mut bent = cycle_row(0.4, [1.0, 0.25]);
        bent[1 + 2 * 7 + 1] *= 1.02; // y at the top of the circle, so off the curve
        assert!(differs(bent)[0].starts_with("the orbits differ"));
    }

    #[test]
    fn small_quantities_are_compared_at_their_own_size() {
        // The same orbit and parameter in units 1e4 times as large: a change of one half of
        // the size fails as it does at size 1.
        let layout = OrbitRow {
            n: 2,
            ncol: 4,
            states: 82,
            values: vec![0, 83],
            multipliers: (95, 2),
            mesh: Some(84),
        };
        let small = |phase: f64, mu: [f64; 2]| {
            let mut row = cycle_row(phase, mu);
            row[..83].iter_mut().for_each(|v| *v *= 1e-4);
            row
        };
        let differs = |new: Vec<f64>| {
            let stored = Block::new(1, 104, small(0.0, [2e-4, -1e-4]));
            compare_orbits(&layout, &[&stored], &[&Block::new(1, 104, new)], 1e-8)
        };
        assert_eq!(differs(small(0.4, [-1e-4, 2e-4])), Vec::<String>::new());
        let only = |new: Vec<f64>, what: &str| {
            let said = differs(new);
            assert!(
                said.len() == 1 && said[0].starts_with(what),
                "{what}: {said:?}"
            );
        };
        let mut moved = small(0.4, [2e-4, -1e-4]);
        moved[0] *= 1.5;
        only(moved, "the parameters and periods differ");
        let mut bent = small(0.4, [2e-4, -1e-4]);
        bent[1 + 2 * 7 + 1] *= 1.5;
        only(bent, "the orbits differ");
        // The eigenvalues of a saddle have the unit of 1 over time.
        only(small(0.4, [3e-4, -1e-4]), "the multipliers differ");
    }

    #[test]
    fn a_value_that_is_not_finite_differs() {
        // A damaged file: the largest difference must not pass over a NaN.
        let layout = OrbitRow {
            n: 2,
            ncol: 4,
            states: 82,
            values: vec![0, 83],
            multipliers: (95, 2),
            mesh: Some(84),
        };
        let good = cycle_row(0.0, [1.0, 0.25]);
        let parts = [
            (0, "the parameters and periods differ"),
            (83, "the parameters and periods differ"),
            (1 + 2 * 7, "the orbits differ"),
            (84 + 3, "the orbits differ"),
            (95, "the multipliers differ"),
        ];
        for bad in [f64::NAN, f64::INFINITY] {
            for (at, what) in parts {
                let mut old = good.clone();
                old[at] = bad;
                for (stored, new) in [(&old, &good), (&good, &old)] {
                    let said = compare_orbits(
                        &layout,
                        &[&Block::new(1, 104, stored.clone())],
                        &[&Block::new(1, 104, new.clone())],
                        1e-8,
                    );
                    assert!(
                        said.iter().any(|s| s.starts_with(what)),
                        "{bad} at {at}: {said:?}"
                    );
                }
                let same = Block::new(1, 104, old);
                assert_eq!(
                    compare_orbits(&layout, &[&same], &[&same], 1e-8),
                    Vec::<String>::new(),
                    "{bad} at {at}"
                );
            }
        }
    }

    #[test]
    fn a_changed_orbit_of_one_state_fails() {
        // One state: the orbit as a curve is only the range of the values, so its mean and
        // root mean square over the period are compared too.
        let layout = OrbitRow {
            n: 1,
            ncol: 4,
            states: 41,
            values: vec![0, 42],
            multipliers: (54, 1),
            mesh: Some(43),
        };
        let row = |phase: f64| {
            let mut row = vec![0.5];
            row.extend(
                (0..=40).map(|k| (phase + std::f64::consts::TAU * f64::from(k) / 40.0).cos()),
            );
            row.push(6.25);
            row.extend((0..=10).map(|i| f64::from(i) / 10.0));
            row.extend([0.5, 0.0, 0.01, 2.0]);
            row
        };
        let differs = |new: Vec<f64>| {
            let stored = Block::new(1, 58, row(0.0));
            compare_orbits(&layout, &[&stored], &[&Block::new(1, 58, new)], 1e-8)
        };
        assert_eq!(differs(row(0.4)), Vec::<String>::new());
        let only = |new: Vec<f64>| {
            let said = differs(new);
            assert!(
                said.len() == 1 && said[0].starts_with("the orbits differ"),
                "{said:?}"
            );
        };
        // One point of the orbit moved inside its range.
        let mut inside = row(0.0);
        inside[1 + 5] = -0.5;
        only(inside);
        // A mesh point moved, the values as they were.
        let mut meshed = row(0.0);
        meshed[43 + 2] = 0.29;
        only(meshed);
    }

    #[test]
    fn a_delay_cycle_without_multipliers_is_compared_by_its_orbit() {
        // Rows [alpha, u, T, h, iters, trivial_error] of one state on 3 intervals of 2.
        let row = |alpha: f64| {
            let mut v = vec![alpha];
            v.extend((0..7).map(|i| (std::f64::consts::TAU * f64::from(i) / 6.0).cos()));
            v.extend([6.5, 0.01, 3.0, f64::NAN]);
            v
        };
        let stored = Block::new(1, 12, row(0.5));
        let rec = RunRec {
            ty: "LC".into(),
            n: 1,
            grid: vec![3, 2],
            rows: vec![Block::new(1, 12, row(0.5))],
            ..sample_run(Kind::Continuation)
        };
        let layout = orbit_row("LC", &rec).expect("a cycle run");
        assert_eq!(layout.multipliers.1, 0);
        let differs =
            |alpha| compare_orbits(&layout, &[&stored], &[&Block::new(1, 12, row(alpha))], 1e-8);
        assert_eq!(differs(0.5), Vec::<String>::new());
        assert!(differs(0.6)[0].starts_with("the parameters and periods differ"));
    }

    #[test]
    fn status_comparison_names_the_difference() {
        let a: Value = serde_json::from_str(
            r#"{"state":"done","kind":"EP","n":2,"stride":5,"branches":[{"points":3,"stop":"Bounds",
            "specials":[{"label":"H","index":1}]}]}"#,
        )
        .unwrap();
        let mut b = a.clone();
        let mut notes = Vec::new();
        let c = compare_status(&a, &b, &mut notes);
        assert!(c.structure && c.labels && c.stops && notes.is_empty());

        b["branches"][0]["stop"] = json!("MaxSteps");
        b["branches"][0]["specials"][0]["label"] = json!("LP");
        b["branches"][0]["points"] = json!(4);
        let c = compare_status(&a, &b, &mut notes);
        assert!(!c.structure && !c.labels && !c.stops);
        assert_eq!(notes.len(), 3, "{notes:?}");
    }

    #[test]
    fn a_thinned_run_of_1_0_0_replays_with_thin_rule_one_added_to_the_text() {
        // The text of 1.0.0 has the thin key and no thin_rule key.
        let old = r#"{"type":"IVP","tspan":[0,10],"options":{"rtol":1e-6},"thin":0.001}"#;
        let new = replay_problem(old);
        assert_eq!(
            new,
            r#"{"type":"IVP","tspan":[0,10],"options":{"rtol":1e-6},"thin":0.001,"thin_rule":1}"#
        );
        // The rest is byte for byte, and the result parses.
        let v: Value = serde_json::from_str(&new).unwrap();
        assert_eq!(v["thin_rule"], 1);
        assert_eq!(v["thin"], 0.001);
        // A trailing newline stays after the brace.
        assert_eq!(
            replay_problem("{\"thin\":0.5}\n"),
            "{\"thin\":0.5,\"thin_rule\":1}\n"
        );
    }

    #[test]
    fn every_other_problem_replays_as_stored() {
        for text in [
            // A thin_rule entry says what it means, whatever its value.
            r#"{"type":"IVP","tspan":[0,10],"thin":0.001,"thin_rule":2}"#,
            r#"{"type":"IVP","tspan":[0,10],"thin":0.001,"thin_rule":1}"#,
            r#"{"type":"IVP","tspan":[0,10],"thin":0.001,"thin_rule":3}"#,
            // No thin entry.
            r#"{"type":"IVP","tspan":[0,10]}"#,
            r#"{"type":"EP","free":"a"}"#,
            // Not a JSON object.
            "[1,2]",
            "not json",
            "",
        ] {
            assert!(
                matches!(replay_problem(text), Cow::Borrowed(t) if t == text),
                "{text}"
            );
        }
    }
}

#[cfg(test)]
mod delay_grid {
    use super::*;

    /// A delay cycle with multipliers stores their number in the grid. Without it the rows
    /// would be read as those of an ODE, past their end.
    #[test]
    fn a_delay_cycle_with_multipliers_needs_their_count_in_the_grid() {
        let rec = |floquet: &str, grid: &[usize]| RunRec {
            kind: Kind::Continuation,
            problem: format!(
                r#"{{"type":"LC","free":"tau","ntst":10,"ncol":3,"omega":1.5,"eps":0.05{floquet}}}"#
            ),
            status: String::new(),
            ty: "LC".to_owned(),
            free: vec!["tau".to_owned()],
            grid: grid.to_vec(),
            n: 1,
            u0: Block::row(vec![1.0]),
            p: Block::row(vec![1.0]),
            rows: vec![],
            specials: vec![],
            result: None,
        };
        let four = r#","floquet":{"nhist":8,"count":4}"#;
        let what = misfit(&rec(four, &[10, 3]), Some(1)).expect("refused");
        assert!(what.starts_with("grid is [10, 3]"), "{what}");
        for (floquet, grid) in [
            (four, &[10, 3, 4][..]),
            (four, &[10, 3, 4, 1][..]),
            ("", &[10, 3][..]),
            ("", &[10, 3, 0][..]),
        ] {
            assert_eq!(
                misfit(&rec(floquet, grid), Some(1)),
                None,
                "{floquet} {grid:?}"
            );
        }
    }
}
