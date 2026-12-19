//! The AOT evaluator against the JIT on every model of the corpus, bit for bit, and the
//! refusals of a missing or wrong library. The library is built with gcc; the tests print
//! a note and return when it is missing.

#[path = "../../pc-codegen/tests/common/cc_check.rs"]
mod cc_check;
mod common;

use pc_codegen::emit_c_tagged;
use pc_engine::{AotEval, EngineError, Evaluator, ModelEval, build, engine_kinds, entry_symbol};
use pc_ir::check::{Rng, draw_point};
use pc_ir::{Entry, EntryKind, IrModel, lower};
use pc_jit::CompiledModel;
use pc_ode::{FsLoader, Loaded, Severity, SourceMap, load};
use std::path::{Path, PathBuf};
use std::process::Command;

/// The flags of `crates/pc-codegen/tests/common/mod.rs`.
const FLAGS: [&str; 7] = [
    "-O2",
    "-fPIC",
    "-shared",
    "-ffp-contract=off",
    "-std=c99",
    "-Wall",
    "-Wextra",
];

/// First line of `gcc --version`, or `None` when gcc is not usable here (see
/// [`cc_check::usable`]).
fn gcc_version() -> Option<String> {
    if !cc_check::usable("gcc") {
        return None;
    }
    let o = Command::new("gcc").arg("--version").output().ok()?;
    if !o.status.success() {
        return None;
    }
    String::from_utf8_lossy(&o.stdout)
        .lines()
        .next()
        .map(|s| s.trim().to_string())
}

/// A temp folder removed on drop.
struct Temp(PathBuf);

impl Temp {
    fn new(tag: &str) -> Temp {
        let nanos = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!(
            "pc-engine-aot-{tag}-{}-{nanos}",
            std::process::id()
        ));
        std::fs::create_dir_all(&dir).expect("temp dir");
        Temp(dir)
    }
}

impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Compiles `c` to a shared library inside `tmp` and returns its path.
fn compile(tmp: &Temp, c: &str) -> Result<PathBuf, String> {
    let src = tmp.0.join("model.c");
    let so = tmp.0.join(if cfg!(windows) {
        "model.dll"
    } else {
        "model.so"
    });
    std::fs::write(&src, c).map_err(|e| format!("write c: {e}"))?;
    let out = Command::new("gcc")
        .args(FLAGS)
        .arg("-Werror")
        .arg("-o")
        .arg(&so)
        .arg(&src)
        .output()
        .map_err(|e| format!("run gcc: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "gcc failed:\n{}",
            String::from_utf8_lossy(&out.stderr)
        ));
    }
    Ok(so)
}

fn dir(rel: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join(rel)
}

/// Every `*.ode` file directly in the two corpus folders, sorted.
fn model_files() -> Vec<(String, PathBuf)> {
    let mut all = Vec::new();
    for (tag, rel) in [
        ("models", "../pc-ir/tests/models"),
        ("corpus", "../pc-ode/tests/corpus"),
    ] {
        let mut files: Vec<PathBuf> = std::fs::read_dir(dir(rel))
            .unwrap_or_else(|e| panic!("cannot read {rel}: {e}"))
            .map(|e| e.expect("directory entry").path())
            .filter(|p| p.extension().is_some_and(|e| e == "ode"))
            .collect();
        files.sort();
        for f in files {
            let name = f.file_name().and_then(|n| n.to_str()).unwrap_or("?");
            all.push((format!("{tag}/{name}"), f));
        }
    }
    all
}

fn load_path(path: &Path) -> Option<Loaded> {
    let mut map = SourceMap::new();
    let mut loader = FsLoader::new();
    let top = loader.load_top(&mut map, path).ok()?;
    let l = load(top, &mut map, &mut loader);
    l.diagnostics
        .iter()
        .all(|d| d.severity != Severity::Error)
        .then_some(l)
}

/// Builds the library for `ir` with every entry the engine uses.
fn emit_all(ir: &mut IrModel) -> (String, u64, [u8; 32]) {
    let kinds = engine_kinds();
    let entries: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).expect("entry")).collect();
    let named: Vec<(String, &Entry)> = kinds.iter().map(entry_symbol).zip(entries.iter()).collect();
    let t = emit_c_tagged(ir, &named).expect("emit");
    (t.text, t.tag, t.digest)
}

/// A tag that no emitted library is likely to carry, for the hand-written libraries.
const TAG: u64 = 0x1234_5678_9abc_def0;

/// A digest that no emitted library is likely to carry, for the hand-written libraries.
const DIGEST: [u8; 32] = [0x5a; 32];

/// The C text of an exported `pc_aot_tag` that returns `tag`.
fn tag_fn(tag: u64) -> String {
    format!("unsigned long long pc_aot_tag(void) {{ return 0x{tag:016x}ULL; }}\n")
}

/// The C text of an exported `pc_aot_shape` that returns `(n, n_p, n_aux)`.
fn shape_fn((n, n_p, n_aux): (usize, usize, usize)) -> String {
    format!(
        "unsigned long long pc_aot_shape(int k) {{ return k == 0 ? {n}ULL : k == 1 ? {n_p}ULL : k == 2 ? {n_aux}ULL : 0ULL; }}\n"
    )
}

/// The C text of an exported `pc_aot_digest` that returns the four big-endian words of `d`.
fn digest_fn(d: &[u8; 32]) -> String {
    let mut s = String::from("unsigned long long pc_aot_digest(int k) { return ");
    for (k, w) in d.as_chunks::<8>().0.iter().enumerate() {
        s.push_str(&format!(
            "k == {k} ? 0x{:016x}ULL : ",
            u64::from_be_bytes(*w)
        ));
    }
    s.push_str("0ULL; }\n");
    s
}

/// The three identity functions of a library that reports `tag`, `shape` and `DIGEST`.
fn ids_fn(tag: u64, shape: (usize, usize, usize)) -> String {
    format!("{}{}{}", tag_fn(tag), shape_fn(shape), digest_fn(&DIGEST))
}

/// Same bits, or both NaN.
fn same(a: f64, b: f64) -> bool {
    a.to_bits() == b.to_bits() || (a.is_nan() && b.is_nan())
}

#[test]
fn aot_matches_jit_on_the_corpus() {
    let Some(v) = gcc_version() else {
        println!("skip: no usable gcc, AOT evaluator test not run");
        return;
    };
    println!("compiler: {v}");
    println!("flags: gcc {} -Werror", FLAGS.join(" "));
    let (mut models, mut values) = (0usize, 0usize);
    for (name, path) in model_files() {
        let Some(loaded) = load_path(&path) else {
            continue;
        };
        let Ok(mut ir) = lower(&loaded.expanded, &loaded.info) else {
            continue;
        };
        let (c, tag, digest) = emit_all(&mut ir);
        let tmp = Temp::new("corpus");
        let so = compile(&tmp, &c).unwrap_or_else(|e| panic!("{name}: {e}"));
        let (n, n_p, n_aux) = (ir.n(), ir.n_p(), ir.aux.len());
        let mut aot = AotEval::open(&so, n, n_p, n_aux, tag, &digest)
            .unwrap_or_else(|e| panic!("{name}: {e}"));
        assert_eq!((aot.n(), aot.n_p()), (n, n_p), "{name}");
        let mut jit = CompiledModel::new(ir);
        let mut rng = Rng(11);
        for kind in engine_kinds() {
            let (out_len, v_len) = match &kind {
                EntryKind::F => (n, 0),
                EntryKind::Aux => (n_aux, 0),
                EntryKind::JacU => (n * n, 0),
                EntryKind::JacP => (n * n_p, 0),
                EntryKind::Dir(s) => (n, s.iter().map(|s| s.len(n, n_p)).sum()),
            };
            for _ in 0..6 {
                let (x, p) = draw_point(jit.ir(), &mut rng, 1.0);
                let v: Vec<f64> = (0..v_len).map(|_| rng.range(-1.0, 1.0)).collect();
                let mut want = vec![f64::MAX; out_len];
                jit.call(&kind, &x, &p, &v, &mut want).expect("jit call");
                let mut got = vec![f64::MIN; out_len];
                aot.call(&kind, &x, &p, &v, &mut got).expect("aot call");
                for (i, (a, b)) in got.iter().zip(&want).enumerate() {
                    values += 1;
                    assert!(
                        same(*a, *b),
                        "{name} {kind:?}[{i}]: aot {a:e} ({:#x}) jit {b:e} ({:#x}), x={x:?} p={p:?}",
                        a.to_bits(),
                        b.to_bits()
                    );
                }
                // The trait entry reports NotFinite exactly when an output is not finite.
                let mut out = vec![0.0; out_len];
                let r = aot.eval(&kind, &x, &p, &v, &mut out);
                assert_eq!(
                    r.is_err(),
                    got.iter().any(|g| !g.is_finite()),
                    "{name} {kind:?}"
                );
            }
        }
        models += 1;
    }
    assert_eq!(models, 29, "models compared");
    println!("aot evaluator: {models} models, {values} values, 0 ulp");
}

#[test]
fn build_with_aot_runs_a_model() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT build test not run");
        return;
    }
    let (model, info) = common::load("lorenz");
    let mut ir = lower(&model, &info).expect("lower");
    let tmp = Temp::new("build");
    let (c, tag, digest) = emit_all(&mut ir);
    let so = compile(&tmp, &c).expect("compile");
    let mut aot = build(
        &model,
        &info,
        Evaluator::Aot {
            lib: so,
            tag,
            digest,
        },
    )
    .expect("build aot");
    let mut jit = build(&model, &info, Evaluator::Jit).expect("build jit");
    assert_eq!((aot.n(), aot.n_p()), (jit.n(), jit.n_p()));
    let x = [0.3, -0.7, 1.9];
    let p = [10.0, 28.0, 8.0 / 3.0, 0.0];
    let (mut a, mut b) = ([0.0; 3], [0.0; 3]);
    aot.eval(&EntryKind::F, &x, &p, &[], &mut a).unwrap();
    jit.eval(&EntryKind::F, &x, &p, &[], &mut b).unwrap();
    for i in 0..3 {
        assert_eq!(a[i].to_bits(), b[i].to_bits(), "F[{i}]");
    }
    // A wrong length is an error, not a read past the slice.
    let r = aot.eval(&EntryKind::F, &x[..2], &p, &[], &mut a);
    assert!(matches!(r, Err(EngineError::Model(_))), "{r:?}");
    // The library path is a plain build argument: a missing one is a model error.
    let r = build(
        &model,
        &info,
        Evaluator::Aot {
            lib: PathBuf::from("/no/such/dir/model.so"),
            tag,
            digest,
        },
    );
    assert!(matches!(r, Err(EngineError::Model(_))));
}

#[test]
fn missing_library_is_a_model_error() {
    let r = AotEval::open(Path::new("/no/such/dir/model.so"), 1, 1, 0, 0, &DIGEST);
    match r {
        Err(EngineError::Model(m)) => assert!(m.contains("model.so"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened a missing library"),
    }
}

#[test]
fn library_without_init_is_a_model_error() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT refusal test not run");
        return;
    }
    let tmp = Temp::new("noinit");
    let c = format!(
        "{}void f(const double *x, const double *p, double *out) {{ out[0] = x[0] + p[0]; }}\n",
        ids_fn(TAG, (1, 1, 0))
    );
    let so = compile(&tmp, &c).expect("compile");
    match AotEval::open(&so, 1, 1, 0, TAG, &DIGEST) {
        Err(EngineError::Model(m)) => assert!(m.contains("pc_aot_init"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened a library without pc_aot_init"),
    }
}

#[test]
fn library_without_an_entry_is_a_model_error() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT refusal test not run");
        return;
    }
    // Has pc_aot_init and f, but no jac_u.
    let tmp = Temp::new("noentry");
    let c = format!(
        "{}struct t; void pc_aot_init(const struct t *m) {{ (void)m; }}\n\
         void f(const double *x, const double *p, double *out) {{ out[0] = x[0] + p[0]; }}\n",
        ids_fn(TAG, (1, 0, 0))
    );
    let so = compile(&tmp, &c).expect("compile");
    match AotEval::open(&so, 1, 0, 0, TAG, &DIGEST) {
        Err(EngineError::Model(m)) => assert!(m.contains("jac_u"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened a library without jac_u"),
    }
}

#[test]
fn missing_directional_entry_is_an_error_at_first_use() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT refusal test not run");
        return;
    }
    let (model, info) = common::load("fold");
    let mut ir = lower(&model, &info).expect("lower");
    let kinds = [EntryKind::F, EntryKind::JacU, EntryKind::JacP];
    let entries: Vec<Entry> = kinds.iter().map(|k| ir.entry(k).unwrap()).collect();
    let named: Vec<(String, &Entry)> = kinds.iter().map(entry_symbol).zip(&entries).collect();
    let tmp = Temp::new("nodir");
    let t = emit_c_tagged(&ir, &named).expect("emit");
    let so = compile(&tmp, &t.text).expect("compile");
    let mut aot =
        AotEval::open(&so, ir.n(), ir.n_p(), ir.aux.len(), t.tag, &t.digest).expect("open");
    let kind = EntryKind::Dir(vec![pc_ir::Slot::U]);
    let mut out = [0.0];
    let r = aot.eval(&kind, &[0.5], &[1.0, 0.0], &[1.0], &mut out);
    assert!(matches!(r, Err(EngineError::Model(_))), "{r:?}");
}

/// What [`built`] returns: the library, the tag and digest of its C text, the sizes of the
/// model, and the folder that holds the library.
type Built = (PathBuf, u64, [u8; 32], (usize, usize, usize), Temp);

/// Emits and compiles the named model of `tests/models`.
fn built(name: &str, tag: &str) -> Built {
    let (model, info) = common::load(name);
    let mut ir = lower(&model, &info).expect("lower");
    let (c, t, d) = emit_all(&mut ir);
    let tmp = Temp::new(tag);
    let so = compile(&tmp, &c).expect("compile");
    (so, t, d, (ir.n(), ir.n_p(), ir.aux.len()), tmp)
}

#[test]
fn a_library_of_another_model_is_refused_by_its_tag() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT tag test not run");
        return;
    }
    // Same n, n_p and n_aux, different C text: only the tag tells them apart.
    let (so_a, tag_a, digest_a, shape_a, _ta) = built("fold", "tag-a");
    let (so_b, tag_b, digest_b, shape_b, _tb) = built("fold_neg", "tag-b");
    assert_eq!(shape_a, shape_b);
    assert_ne!(tag_a, tag_b);
    let (n, n_p, n_aux) = shape_a;
    match AotEval::open(&so_b, n, n_p, n_aux, tag_a, &digest_a) {
        Err(EngineError::Model(m)) => {
            assert!(m.contains("pc_aot_tag"), "{m}");
            assert!(m.contains(&format!("{tag_a:#018x}")), "{m}");
            assert!(m.contains(&format!("{tag_b:#018x}")), "{m}");
        }
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened the library of another model"),
    }
    // Each library opens with its own tag.
    AotEval::open(&so_a, n, n_p, n_aux, tag_a, &digest_a).expect("open a");
    AotEval::open(&so_b, n, n_p, n_aux, tag_b, &digest_b).expect("open b");
}

#[test]
fn library_without_a_tag_symbol_is_a_model_error() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT tag test not run");
        return;
    }
    // An older library: init and f, but no pc_aot_tag. The tag check runs before init.
    let tmp = Temp::new("notag");
    let c = "struct t; void pc_aot_init(const struct t *m) { (void)m; }\n\
             void f(const double *x, const double *p, double *out) { out[0] = x[0] + p[0]; }\n";
    let so = compile(&tmp, c).expect("compile");
    match AotEval::open(&so, 1, 1, 0, TAG, &DIGEST) {
        Err(EngineError::Model(m)) => assert!(m.contains("pc_aot_tag"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened a library without pc_aot_tag"),
    }
}

#[test]
fn build_refuses_a_library_with_the_wrong_tag() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT tag test not run");
        return;
    }
    let (so, tag, digest, _, _t) = built("fold", "build-tag");
    let (model, info) = common::load("fold");
    let r = build(
        &model,
        &info,
        Evaluator::Aot {
            lib: so.clone(),
            tag: tag ^ 1,
            digest,
        },
    );
    assert!(
        matches!(r, Err(EngineError::Model(_))),
        "wrong tag accepted"
    );
    build(
        &model,
        &info,
        Evaluator::Aot {
            lib: so,
            tag,
            digest,
        },
    )
    .expect("matching tag");
}

/// The error text of a refused open; fails the test when the library opened.
fn refusal(r: Result<AotEval, EngineError>) -> String {
    match r {
        Err(EngineError::Model(m)) => m,
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("opened a library that must be refused"),
    }
}

#[test]
fn a_library_with_other_sizes_is_refused_before_init() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT shape test not run");
        return;
    }
    // The tag and the digest are right, the sizes are not, and the library has no
    // `pc_aot_init`: only a check that runs before init gives the shape error.
    let tmp = Temp::new("shape");
    let c = format!(
        "{}{}{}",
        tag_fn(TAG),
        shape_fn((1000, 1, 0)),
        digest_fn(&DIGEST)
    );
    let so = compile(&tmp, &c).expect("compile");
    let m = refusal(AotEval::open(&so, 1, 1, 0, TAG, &DIGEST));
    assert!(m.contains("pc_aot_shape"), "{m}");
    assert!(m.contains("(1000, 1, 0)"), "{m}");
    assert!(m.contains("(1, 1, 0)"), "{m}");
    assert!(!m.contains("pc_aot_init"), "{m}");
    // Each of the three counts is checked.
    for shape in [(1, 2, 0), (1, 1, 1)] {
        let tmp = Temp::new("shape-each");
        let c = format!("{}{}{}", tag_fn(TAG), shape_fn(shape), digest_fn(&DIGEST));
        let so = compile(&tmp, &c).expect("compile");
        let m = refusal(AotEval::open(&so, 1, 1, 0, TAG, &DIGEST));
        assert!(m.contains("pc_aot_shape"), "{shape:?}: {m}");
    }
}

#[test]
fn the_library_of_lorenz_is_not_opened_for_fold() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT shape test not run");
        return;
    }
    // Lorenz has 3 states and 3 parameters, fold has 1 and 1. The host holds the tag and
    // digest of the lorenz text, as it would after a collision with fold's cache key.
    let (so, tag, digest, lorenz, _t) = built("lorenz", "shape-lorenz");
    let (model, info) = common::load("fold");
    let fold = {
        let ir = lower(&model, &info).expect("lower");
        (ir.n(), ir.n_p(), ir.aux.len())
    };
    assert_ne!(lorenz, fold);
    let m = refusal(AotEval::open(&so, fold.0, fold.1, fold.2, tag, &digest));
    assert!(m.contains("pc_aot_shape"), "{m}");
    assert!(
        m.contains(&format!("({}, {}, {})", lorenz.0, lorenz.1, lorenz.2)),
        "{m}"
    );
    // The same library opens for the sizes it was built for.
    AotEval::open(&so, lorenz.0, lorenz.1, lorenz.2, tag, &digest).expect("open lorenz");
}

#[test]
fn two_models_of_one_size_with_one_tag_are_told_apart_by_the_digest() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT digest test not run");
        return;
    }
    // `fold` and `fold_neg` have the same sizes. Give the library of `fold_neg` the tag of
    // `fold`, as a collision of the 64-bit hash would: the tag and the sizes then agree and
    // only the digest differs.
    let (so_a, tag_a, digest_a, shape, _ta) = built("fold", "digest-a");
    let (model, info) = common::load("fold_neg");
    let mut ir = lower(&model, &info).expect("lower");
    let (c_b, tag_b, digest_b) = emit_all(&mut ir);
    assert_ne!(digest_a, digest_b);
    let old = format!("return 0x{tag_b:016x}ULL;");
    assert_eq!(c_b.matches(&old).count(), 1);
    let forged = c_b.replace(&old, &format!("return 0x{tag_a:016x}ULL;"));
    let tmp = Temp::new("digest-b");
    let so_b = compile(&tmp, &forged).expect("compile");
    let (n, n_p, n_aux) = shape;
    let m = refusal(AotEval::open(&so_b, n, n_p, n_aux, tag_a, &digest_a));
    assert!(m.contains("pc_aot_digest"), "{m}");
    assert!(m.contains(&digest_hex(&digest_a)), "{m}");
    assert!(m.contains(&digest_hex(&digest_b)), "{m}");
    // The real library of `fold` opens, and so does the forged one with its own digest.
    AotEval::open(&so_a, n, n_p, n_aux, tag_a, &digest_a).expect("open a");
    AotEval::open(&so_b, n, n_p, n_aux, tag_a, &digest_b).expect("open forged b");
}

/// `d` as 64 lower-case hex digits.
fn digest_hex(d: &[u8; 32]) -> String {
    d.iter().map(|b| format!("{b:02x}")).collect()
}

#[test]
fn a_library_one_bit_off_in_its_digest_is_refused() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT digest test not run");
        return;
    }
    let (so, tag, digest, (n, n_p, n_aux), _t) = built("fold", "digest-bit");
    for (byte, bit) in [(0, 0), (7, 3), (8, 7), (31, 7)] {
        let mut off = digest;
        off[byte] ^= 1 << bit;
        let m = refusal(AotEval::open(&so, n, n_p, n_aux, tag, &off));
        assert!(m.contains("pc_aot_digest"), "{byte}/{bit}: {m}");
    }
    AotEval::open(&so, n, n_p, n_aux, tag, &digest).expect("exact digest");
}

#[test]
fn a_library_without_the_shape_or_digest_symbols_is_refused() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT symbol test not run");
        return;
    }
    let init = "struct t; void pc_aot_init(const struct t *m) { (void)m; }\n\
                void f(const double *x, const double *p, double *out) { out[0] = x[0] + p[0]; }\n\
                void jac_u(const double *x, const double *p, double *out) { out[0] = 1.0; (void)x; (void)p; }\n";
    // The library of the release before these checks: tag, init and entries.
    let tmp = Temp::new("noshape");
    let so = compile(&tmp, &format!("{}{init}", tag_fn(TAG))).expect("compile");
    let m = refusal(AotEval::open(&so, 1, 0, 0, TAG, &DIGEST));
    assert!(m.contains("pc_aot_shape"), "{m}");
    // Tag and sizes, no digest.
    let tmp = Temp::new("nodigest");
    let c = format!("{}{}{init}", tag_fn(TAG), shape_fn((1, 0, 0)));
    let so = compile(&tmp, &c).expect("compile");
    let m = refusal(AotEval::open(&so, 1, 0, 0, TAG, &DIGEST));
    assert!(m.contains("pc_aot_digest"), "{m}");
    // All three, with the right values, opens.
    let tmp = Temp::new("complete");
    let c = format!("{}{init}", ids_fn(TAG, (1, 0, 0)));
    let so = compile(&tmp, &c).expect("compile");
    AotEval::open(&so, 1, 0, 0, TAG, &DIGEST).expect("complete library");
}

#[test]
fn build_refuses_a_library_with_the_wrong_digest() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT digest test not run");
        return;
    }
    let (so, tag, digest, _, _t) = built("fold", "build-digest");
    let (model, info) = common::load("fold");
    let mut off = digest;
    off[31] ^= 1;
    let r = build(
        &model,
        &info,
        Evaluator::Aot {
            lib: so.clone(),
            tag,
            digest: off,
        },
    );
    match r {
        Err(EngineError::Model(m)) => assert!(m.contains("pc_aot_digest"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("wrong digest accepted"),
    }
    // A library of the right text but of a model with other sizes is refused by `build`
    // too: lorenz's library, lorenz's tag and digest, fold's model.
    let (lso, ltag, ldigest, _, _lt) = built("lorenz", "build-shape");
    let r = build(
        &model,
        &info,
        Evaluator::Aot {
            lib: lso,
            tag: ltag,
            digest: ldigest,
        },
    );
    match r {
        Err(EngineError::Model(m)) => assert!(m.contains("pc_aot_shape"), "{m}"),
        Err(e) => panic!("wrong error {e:?}"),
        Ok(_) => panic!("a library with other sizes was accepted"),
    }
    build(
        &model,
        &info,
        Evaluator::Aot {
            lib: so,
            tag,
            digest,
        },
    )
    .expect("matching digest");
}

/// One map curve case: model name, curve kind, start and bounds.
type MapCase = (
    &'static str,
    fn(pc_engine::CurveSetup) -> pc_engine::RunKind,
    pc_engine::CurveSetup,
    (f64, f64),
);

/// Runs `kind` from `setup` on the map `name` at iterate 2 with `ev` to its end.
fn map_curve2(
    name: &str,
    ev: Evaluator,
    kind: fn(pc_engine::CurveSetup) -> pc_engine::RunKind,
    setup: pc_engine::CurveSetup,
    bounds: (f64, f64),
) -> Vec<pc_engine::Point> {
    use pc_engine::{Options, Run, RunSpec, RunState};
    let (m, info) = common::load(name);
    let opts = Options {
        bounds,
        ..Options::default()
    };
    let mut spec = RunSpec::curve(m, info, ev, kind(setup), opts);
    spec.iterate = 2;
    let run = Run::start(spec);
    let t0 = std::time::Instant::now();
    while run.poll().state == RunState::Running {
        assert!(
            t0.elapsed() < std::time::Duration::from_secs(60),
            "timed out"
        );
        std::thread::sleep(std::time::Duration::from_millis(2));
    }
    assert_eq!(run.poll().state, RunState::Done, "{name}");
    assert_eq!(run.iterate(0), Some(2), "{name}");
    run.points(0, 0, usize::MAX)
}

/// The curves of a map at iterate 2 ask for the directional derivative of the whole map
/// (`Dir([Full])`), so an AOT library must hold that entry. Each curve matches the JIT bit
/// for bit.
#[test]
fn map_curves_at_iterate_2_run_on_aot() {
    use pc_engine::{CurveSetup, RunKind};
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT map curve test not run");
        return;
    }
    let cases: [MapCase; 2] = [
        (
            "map_cusp_cp",
            RunKind::MapLpCurve,
            CurveSetup::new([0, 1], vec![0.25, 0.75], vec![-0.5, 0.0]),
            (-1.0, 1.0),
        ),
        (
            "map_ch",
            RunKind::MapNsCurve,
            CurveSetup::new([0, 1], vec![0.0, -0.5], vec![0.0, 0.0]),
            (-1.0, 1.0),
        ),
    ];
    for (name, kind, setup, bounds) in cases {
        let (so, tag, digest, _, _tmp) = built(name, &format!("map2-{name}"));
        let aot = map_curve2(
            name,
            Evaluator::Aot {
                lib: so,
                tag,
                digest,
            },
            kind,
            setup.clone(),
            bounds,
        );
        let jit = map_curve2(name, Evaluator::Jit, kind, setup, bounds);
        assert!(aot.len() > 5, "{name}: {} points", aot.len());
        assert_eq!(aot.len(), jit.len(), "{name} points");
        for (i, (a, b)) in aot.iter().zip(&jit).enumerate() {
            assert!(same(a.alpha, b.alpha), "{name} point {i} alpha");
            for (k, (x, y)) in a.u.iter().zip(&b.u).enumerate() {
                assert!(same(*x, *y), "{name} point {i} u[{k}]");
            }
        }
    }
}

/// An EP branch of a map at iterate 2 refines its LP points with the directional
/// derivative of the whole map (`Dir([Full])`). On an AOT library without that entry the
/// branch still ran, but the refinement failed into a warning. The branch, its special
/// points and its warnings match the JIT.
#[test]
fn map_ep_branch_at_iterate_2_refines_on_aot() {
    use pc_engine::{EpSetup, Options, Run, RunSpec, RunState};
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT map EP test not run");
        return;
    }
    let name = "map_cusp_cp";
    let (so, tag, digest, _, _tmp) = built(name, "map2-ep");
    let branch = |ev: Evaluator| {
        let (m, info) = common::load(name);
        let opts = Options {
            bounds: (-1.0, 1.0),
            ..Options::default()
        };
        // a1 from 0 at a2 = 0.75: the fixed points x = +-0.5 at a1 = -+0.25 are LP points.
        let setup = EpSetup::new(0, vec![0.0, 0.75], vec![0.0, 0.0]);
        let mut spec = RunSpec::new(m, info, ev, setup, opts);
        spec.iterate = 2;
        let run = Run::start(spec);
        let t0 = std::time::Instant::now();
        while run.poll().state == RunState::Running {
            assert!(
                t0.elapsed() < std::time::Duration::from_secs(60),
                "timed out"
            );
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        assert_eq!(run.poll().state, RunState::Done);
        assert_eq!(run.iterate(0), Some(2));
        (run.specials(0), run.warnings(0))
    };
    let (aot, aot_warn) = branch(Evaluator::Aot {
        lib: so,
        tag,
        digest,
    });
    let (jit, jit_warn) = branch(Evaluator::Jit);
    assert!(aot_warn.is_empty(), "{aot_warn:?}");
    assert!(jit_warn.is_empty(), "{jit_warn:?}");
    let lp = jit.iter().filter(|s| s.label == "LP").count();
    assert!(lp >= 1, "no LP point on the JIT branch: {jit:?}");
    assert_eq!(aot.len(), jit.len(), "special points");
    for (a, b) in aot.iter().zip(&jit) {
        assert_eq!(a.label, b.label);
        assert!(same(a.point.alpha, b.point.alpha), "{} alpha", a.label);
        for (k, (x, y)) in a.point.u.iter().zip(&b.point.u).enumerate() {
            assert!(same(*x, *y), "{} u[{k}]", a.label);
        }
    }
}

/// Same points, bit for bit, with NaN equal to NaN.
fn same_points(a: &pc_engine::Branch, b: &pc_engine::Branch, what: &str) {
    assert_eq!(a.stop, b.stop, "{what}");
    assert_eq!(a.points.len(), b.points.len(), "{what}");
    for (i, (p, q)) in a.points.iter().zip(&b.points).enumerate() {
        assert!(same(p.alpha, q.alpha), "{what} row {i}: t");
        assert_eq!(p.u.len(), q.u.len(), "{what} row {i}");
        for (k, (x, y)) in p.u.iter().zip(&q.u).enumerate() {
            assert!(same(*x, *y), "{what} row {i}[{k}]: {x:e} vs {y:e}");
        }
    }
}

/// The aux columns of an IVP and of an ITER run (SPEC section 10, round E) come out of an
/// AOT library bit for bit as they do from the JIT, NaN entries included.
#[test]
fn aux_columns_of_ivp_and_iter_runs_match_between_aot_and_jit() {
    use pc_engine::{IterSetup, IvpOptions, IvpSetup, build_allowing_t, integrate, iterate};
    use std::sync::atomic::AtomicBool;
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT aux column test not run");
        return;
    }
    let stop = AtomicBool::new(false);
    for name in ["ivp_aux", "map_aux"] {
        let (model, info) = common::load(name);
        let mut ir = lower(&model, &info).expect("lower");
        let n_aux = ir.aux.len();
        assert_eq!(n_aux, 3, "{name}");
        let tmp = Temp::new("aux_cols");
        let (c, tag, digest) = emit_all(&mut ir);
        let so = compile(&tmp, &c).expect("compile");
        let mut aot = build_allowing_t(
            &model,
            &info,
            Evaluator::Aot {
                lib: so,
                tag,
                digest,
            },
        )
        .expect("aot");
        let mut jit = build_allowing_t(&model, &info, Evaluator::Jit).expect("jit");
        if name == "ivp_aux" {
            let s = IvpSetup {
                x0: vec![1.0, 0.0],
                params: vec![0.1],
                t0: 0.0,
                t1: 6.0,
                n_aux,
            };
            let opts = IvpOptions::default();
            let a = integrate(&mut *aot, &s, &opts, &stop, &mut |_| {}).unwrap();
            let j = integrate(&mut *jit, &s, &opts, &stop, &mut |_| {}).unwrap();
            assert!(a.points.iter().all(|p| p.u.len() == 2 + n_aux));
            // ln(x) is NaN once x is negative, so the run holds NaN aux entries.
            assert!(a.points.iter().any(|p| p.u[2 + 2].is_nan()));
            same_points(&a, &j, name);
        } else {
            let s = IterSetup {
                x0: vec![0.1],
                params: vec![2.5],
                n0: 0,
                n1: 12,
                n_aux,
            };
            let a = iterate(&mut *aot, &s, &stop, &mut |_| {}).unwrap();
            let j = iterate(&mut *jit, &s, &stop, &mut |_| {}).unwrap();
            assert!(a.points.iter().all(|p| p.u.len() == 1 + n_aux));
            assert!(a.points.iter().any(|p| p.u[1 + 2].is_nan()));
            same_points(&a, &j, name);
        }
    }
}

/// The AOT library writes the whole `JacP`, and a request for columns checks only the columns
/// it asked for, so a non-finite value in another column is not an error, as for the JIT.
#[test]
fn aot_columns_check_only_the_columns_asked_for() {
    if gcc_version().is_none() {
        println!("skip: no usable gcc, AOT column test not run");
        return;
    }
    let src = "par a=1,b=0\ninit x=0\nx'=-a*x+sqrt(b)\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut pc_ode::MapLoader::new());
    let mut ir = lower(&l.expanded, &l.info).expect("lower");
    let tmp = Temp::new("cols");
    let (c, tag, digest) = emit_all(&mut ir);
    let so = compile(&tmp, &c).expect("compile");
    let which = Evaluator::Aot {
        lib: so,
        tag,
        digest,
    };
    let mut aot = build(&l.expanded, &l.info, which).expect("build aot");
    let mut jit = build(&l.expanded, &l.info, Evaluator::Jit).expect("build jit");
    let p = [1.0, 0.0, 0.0];
    for m in [&mut *aot, &mut *jit] {
        let mut all = [0.0; 2];
        let whole = m.eval(&EntryKind::JacP, &[0.5], &p, &[], &mut all);
        assert!(matches!(whole, Err(EngineError::NotFinite(_))), "{whole:?}");
        let mut scratch = Vec::new();
        let mut col = [0.0];
        m.eval_jac_p_cols(&[0], &[0.5], &p, &mut scratch, &mut col)
            .expect("the finite column");
        assert_eq!(col[0].to_bits(), (-0.5f64).to_bits());
        let bad = m.eval_jac_p_cols(&[1], &[0.5], &p, &mut scratch, &mut col);
        assert!(matches!(bad, Err(EngineError::NotFinite(_))), "{bad:?}");
    }
}
