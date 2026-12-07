//! The Metal kernel through clang's C++ front end, with a stand-in for the Metal headers.
//!
//! MSL is C++14 or C++17 with address spaces and attributes. The shim below defines
//! `metal_stdlib` so that `clang++ -fsyntax-only` parses the kernel text: `device` and
//! `thread` vanish, `constant` becomes `const`, and `metal::precise` forwards to `<cmath>`. That catches a wrong
//! type, a missing function, a bad pointer conversion or a typo in the template. It does not
//! check what only Metal's compiler knows (address-space rules, the `[[buffer]]` attributes,
//! the pragmas), so it shows nothing about whether a Mac accepts the text. A machine without
//! clang++ skips these tests with a `SKIPPED` line, and `PC_REQUIRE_GPU=clang-msl` turns that
//! skip into a failure. The hosted macOS job compiles the text with Metal itself: it sets
//! `PC_DUMP_MSL` to a folder, this file writes each kernel there as a `.metal` file, and the
//! job runs Apple's `metal` tool on them.

mod common;

use std::path::{Path, PathBuf};
use std::process::Command;

use common::*;
use pc_codegen::kernel::{Dialect, Scalar};
use pc_ensemble::Tape;
use pc_ensemble::kernel::{Integrator, Layout, kernel_source_in};

const VARIANTS: [Integrator; 2] = [Integrator::Rk4, Integrator::Dp5];
/// The variant the maps compile in.
const MAP_VARIANTS: [Integrator; 1] = [Integrator::Iter];

/// What `<metal_stdlib>` provides to this kernel, in C++.
const SHIM: &str = r#"
#include <cmath>
#include <cstring>
#include <math.h>
typedef unsigned int uint;
typedef unsigned long ulong;
namespace metal {
namespace precise {
using std::sin; using std::cos; using std::tan;
using std::asin; using std::acos; using std::atan;
using std::sinh; using std::cosh; using std::tanh;
using std::exp; using std::log; using std::log10;
using std::atan2; using std::pow; using std::fmod; using std::sqrt;
}
using std::fabs; using std::floor; using std::ceil; using std::isfinite;
template <typename T, typename F> T as_type(F f) {
    static_assert(sizeof(T) == sizeof(F), "as_type keeps the size");
    T t;
    std::memcpy(&t, &f, sizeof t);
    return t;
}
}
#define device
#define thread
#define constant const
#define kernel
"#;

/// The clang++ to use: `PC_CLANGXX` if set, else `clang++` on the path.
fn clangxx() -> String {
    std::env::var("PC_CLANGXX").unwrap_or_else(|_| "clang++".into())
}

/// Checks `src` with clang++. `Ok(None)` means clang++ is missing.
fn check(src: &str, name: &str) -> Result<Option<()>, String> {
    let dir: PathBuf = std::env::temp_dir().join(format!("pc-msl-{}-{name}", std::process::id()));
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    std::fs::write(dir.join("metal_stdlib"), SHIM).map_err(|e| e.to_string())?;
    let file = dir.join("kernel.cpp");
    std::fs::write(&file, src).map_err(|e| e.to_string())?;
    let run = Command::new(clangxx())
        .args([
            "-std=c++17",
            "-fsyntax-only",
            "-Wno-unknown-pragmas",
            "-Wno-unknown-attributes",
            // The shim includes <cmath>. On Windows that is the MSVC STL, which refuses a
            // clang older than the one it was released with; the shim needs nothing new.
            "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH",
        ])
        .arg("-I")
        .arg(&dir)
        .arg(&file)
        .output();
    let _ = std::fs::remove_dir_all(&dir);
    match run {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
        Ok(out) if out.status.success() => Ok(Some(())),
        Ok(out) => Err(String::from_utf8_lossy(&out.stderr).into_owned()),
    }
}

/// Writes `src` to `$PC_DUMP_MSL/<name>.metal` when that variable is set.
fn dump(src: &str, name: &str) {
    if let Some(dir) = std::env::var_os("PC_DUMP_MSL") {
        let dir = PathBuf::from(dir);
        std::fs::create_dir_all(&dir).expect("create the dump folder");
        std::fs::write(dir.join(format!("{name}.metal")), src).expect("write the kernel");
    }
}

fn kernel(model: &str, i: Integrator) -> String {
    kernel_in(model, i, Layout::Private)
}

fn kernel_in(model: &str, i: Integrator, layout: Layout) -> String {
    let tape = Tape::build(&build_model(model)).expect("tape");
    kernel_source_in(&tape, i, Scalar::F32, Dialect::Msl, layout).expect("kernel source")
}

#[test]
fn every_model_and_integrator_parses_as_cpp_with_the_shim() {
    let odes = [DECAY, VDP, OSC, MIXED].map(|m| (m, &VARIANTS[..]));
    let maps = [LOGISTIC_MAP, HENON_MAP].map(|m| (m, &MAP_VARIANTS[..]));
    for (n, (model, variants)) in odes.into_iter().chain(maps).enumerate() {
        for &i in variants {
            // Both layouts are dumped, so the hosted macOS job compiles the global one with
            // Metal itself: the shim here removes the address spaces and cannot check them.
            for layout in [Layout::Private, Layout::Global] {
                let src = kernel_in(model, i, layout);
                let name = format!("m{n}-{i:?}-{layout:?}");
                dump(&src, &name);
                match check(&src, &name) {
                    Ok(Some(())) => {}
                    Ok(None) => {
                        skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)");
                        return;
                    }
                    Err(log) => panic!(
                        "model {n} {i:?} {layout:?} does not parse:\n{log}\n--- source ---\n{src}"
                    ),
                }
            }
        }
    }
}

#[test]
fn a_broken_kernel_is_rejected_so_the_check_means_something() {
    let mut src = kernel(VDP, Integrator::Rk4);
    src.push_str("\nkernel void broken(device float *p) { p[0] = no_such_function(1.0f); }\n");
    match check(&src, "broken") {
        Ok(Some(())) => panic!("clang++ accepted a call to an undeclared function"),
        Ok(None) => skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)"),
        Err(log) => assert!(log.contains("no_such_function"), "{log}"),
    }
}

/// Models with recursive calls (SPEC 8af-5, stage 4d).
const RECURSIVE_ODES: [&str; 3] = [
    "par k=5\nfib(n)=if(n<2)then(n)else(fib(n-1)+fib(n-2))\nx'=-x*fib(k)/8\ndone\n",
    "par k=3\nev(n,a)=if(n<1)then(a)else(od(n-1))\n\
     od(n)=if(n<1)then(0)else(ev(n-1,x))\nx'=-x*(1+ev(k,0.5))\ndone\n",
    "s(n)=if(n<1)then(0)else(1+s(n-1))\nx'=1\ny'=s(x*6000)*0\ndone\n",
];
const RECURSIVE_MAPS: [&str; 1] =
    ["par k=3\ns(n)=if(n<1)then(0)else(1+s(n-1))\nx(t+1)=s(k)*x/k/2\ndone\n"];

/// The kernels of models with recursive calls (SPEC 8af-5, stage 4d), which take the call
/// stack at buffer 12. They are dumped too, so the hosted macOS job compiles the trampoline
/// with Metal itself.
#[test]
fn every_recursive_model_and_integrator_parses_as_cpp_with_the_shim() {
    let odes = RECURSIVE_ODES.map(|m| (m, &VARIANTS[..]));
    let maps = RECURSIVE_MAPS.map(|m| (m, &MAP_VARIANTS[..]));
    for (n, (model, variants)) in odes.into_iter().chain(maps).enumerate() {
        for &i in variants {
            for layout in [Layout::Private, Layout::Global] {
                let src = kernel_in(model, i, layout);
                assert!(src.contains("[[buffer(12)]]"), "r{n} {i:?} {layout:?}");
                let name = format!("r{n}-{i:?}-{layout:?}");
                dump(&src, &name);
                match check(&src, &name) {
                    Ok(Some(())) => {}
                    Ok(None) => {
                        skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)");
                        return;
                    }
                    Err(log) => panic!(
                        "recursive model {n} {i:?} {layout:?} does not parse:\n{log}\n\
                         --- source ---\n{src}"
                    ),
                }
            }
        }
    }
}

/// A `pc_real` with sums, differences and quotients but no product, in C++. A product of
/// two reals, or of a real and a float, calls a deleted operator and does not compile.
const REAL_WITHOUT_PRODUCT: &str = r#"struct pc_real {
    float v;
    pc_real() = default;
    pc_real(float x) : v(x) {}
    operator float() const { return v; }
};
inline pc_real operator-(pc_real a) { return -a.v; }
#define PC_ARITH(op) \
    inline pc_real operator op(pc_real a, pc_real b) { return a.v op b.v; } \
    inline pc_real operator op(pc_real a, float b) { return a.v op b; } \
    inline pc_real operator op(float a, pc_real b) { return a op b.v; }
PC_ARITH(+)
PC_ARITH(-)
PC_ARITH(/)
#undef PC_ARITH
pc_real operator*(pc_real, pc_real) = delete;
pc_real operator*(pc_real, float) = delete;
pc_real operator*(float, pc_real) = delete;
"#;

/// `src` with `pc_real` replaced by [`REAL_WITHOUT_PRODUCT`]: the real constants of the
/// prelude and the results of its math functions become `pc_real` too, so that no product
/// of reals escapes as a product of floats, and `pc_mul` multiplies the floats inside.
fn without_real_products(src: &str) -> String {
    let mut out = String::with_capacity(src.len() + 4096);
    let (mut typedefs, mut muls) = (0, 0);
    for line in src.lines() {
        if line == "typedef float pc_real;" {
            out.push_str(REAL_WITHOUT_PRODUCT);
            typedefs += 1;
            continue;
        }
        if line == "    return as_type<pc_real>(as_type<pc_uint>(a * b) | z);" {
            out.push_str("    return as_type<pc_real>(as_type<pc_uint>(a.v * b.v) | z);\n");
            muls += 1;
            continue;
        }
        if let Some((name, value)) = line
            .strip_prefix("#define ")
            .and_then(|r| r.split_once(' '))
        {
            let path = |v: &str| {
                v.chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == ':')
            };
            let real = |v: &str| {
                matches!(v, "INFINITY" | "NAN")
                    || (v.ends_with('f') && v.starts_with(|c: char| c.is_ascii_digit() || c == '-'))
            };
            if name.starts_with("pc_") && !name.contains('(') && path(value) {
                out.push_str(&format!(
                    "#define {name}(...) pc_real({value}(__VA_ARGS__))\n"
                ));
                continue;
            }
            if name.starts_with("PC_") && real(value) {
                out.push_str(&format!("#define {name} pc_real({value})\n"));
                continue;
            }
        }
        out.push_str(line);
        out.push('\n');
    }
    assert_eq!((typedefs, muls), (1, 1), "the prelude changed:\n{src}");
    out
}

/// Every product of reals in a Metal kernel goes through `pc_mul`, so that Metal cannot fuse
/// it into the add after it (SPEC 13, products in Metal). Integer products of indices stay.
#[test]
fn no_product_of_reals_is_left_outside_pc_mul() {
    let odes = [DECAY, VDP, OSC, MIXED]
        .into_iter()
        .chain(RECURSIVE_ODES)
        .map(|m| (m, &VARIANTS[..]));
    let maps = [LOGISTIC_MAP, HENON_MAP]
        .into_iter()
        .chain(RECURSIVE_MAPS)
        .map(|m| (m, &MAP_VARIANTS[..]));
    for (n, (model, variants)) in odes.chain(maps).enumerate() {
        for &i in variants {
            for layout in [Layout::Private, Layout::Global] {
                let src = without_real_products(&kernel_in(model, i, layout));
                let name = format!("p{n}-{i:?}-{layout:?}");
                match check(&src, &name) {
                    Ok(Some(())) => {}
                    Ok(None) => {
                        skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)");
                        return;
                    }
                    Err(log) => panic!(
                        "model {n} {i:?} {layout:?} has a product outside pc_mul:\n{log}\n\
                         --- source ---\n{src}"
                    ),
                }
            }
        }
    }
}

#[test]
fn a_product_outside_pc_mul_is_rejected_so_the_check_means_something() {
    let src = without_real_products(&kernel(VDP, Integrator::Rk4));
    for (n, bad) in [
        "(a + b) * (a - b)",
        "pc_sqrt(a) * pc_fabs(b)",
        "a * PC_HALF",
    ]
    .into_iter()
    .enumerate()
    {
        let src =
            format!("{src}\nPC_FN pc_real pc_bad(pc_real a, pc_real b) {{ return {bad}; }}\n");
        match check(&src, &format!("bad{n}")) {
            Ok(Some(())) => panic!("clang++ accepted the product {bad}"),
            Ok(None) => {
                skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)");
                return;
            }
            Err(log) => assert!(log.contains("pc_bad"), "{bad}: {log}"),
        }
    }
}

/// The `.ode` files of the corpus folders that `tests/recursion_baseline.rs` pins, in a
/// fixed order.
fn corpus() -> Vec<PathBuf> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("..");
    let mut v = Vec::new();
    for dir in [
        "pc-ode/tests/corpus",
        "pc-ir/tests/models",
        "pc-engine/tests/models",
        "pc-ensemble/tests/models",
    ] {
        let d = root.join(dir);
        let mut here: Vec<PathBuf> = std::fs::read_dir(&d)
            .unwrap_or_else(|e| panic!("{}: {e}", d.display()))
            .map(|e| e.expect("dir entry").path())
            .filter(|p| p.extension().is_some_and(|x| x == "ode"))
            .collect();
        here.sort();
        v.extend(here);
    }
    v
}

/// The tape of the model at `path`, or `None` when it does not load, lower or build.
fn corpus_tape(path: &Path) -> Option<Tape> {
    use pc_ode::{FsLoader, Severity, SourceMap, load};
    let mut map = SourceMap::new();
    let top = FsLoader::new().load_top(&mut map, path).ok()?;
    let l = load(top, &mut map, &mut FsLoader::new());
    if l.diagnostics.iter().any(|d| d.severity == Severity::Error) {
        return None;
    }
    let m = pc_ir::lower(&l.expanded, &l.info).ok()?;
    Tape::build(&m).ok()
}

/// The structural check of `no_product_of_reals_is_left_outside_pc_mul` on every model of
/// the corpus whose tape builds, call tapes included: every integrator whose Metal text
/// builds, in both layouts. The models run on all threads, since each check is one clang++.
#[test]
fn no_corpus_model_has_a_product_outside_pc_mul() {
    let mut jobs: Vec<(String, String)> = Vec::new();
    let mut models = 0;
    for path in corpus() {
        let Some(tape) = corpus_tape(&path) else {
            continue;
        };
        models += 1;
        let stem = path
            .file_stem()
            .expect("stem")
            .to_string_lossy()
            .into_owned();
        for i in [Integrator::Rk4, Integrator::Dp5, Integrator::Iter] {
            for layout in [Layout::Private, Layout::Global] {
                if let Ok(src) = kernel_source_in(&tape, i, Scalar::F32, Dialect::Msl, layout) {
                    jobs.push((format!("c{}-{stem}-{i:?}-{layout:?}", jobs.len()), src));
                }
            }
        }
    }
    // The corpus has well over a hundred models; a sudden drop means the loader broke and
    // the check would pass on nothing.
    assert!(models >= 100, "only {models} corpus models built a tape");
    let threads = std::thread::available_parallelism()
        .map_or(1, |n| n.get())
        .min(8);
    let chunk = jobs.len().div_ceil(threads);
    let failures: Vec<String> = std::thread::scope(|s| {
        let handles: Vec<_> = jobs
            .chunks(chunk)
            .map(|part| {
                s.spawn(move || {
                    let mut bad = Vec::new();
                    for (name, src) in part {
                        match check(&without_real_products(src), name) {
                            Ok(Some(())) => {}
                            Ok(None) => return Err(()),
                            Err(log) => bad.push(format!("{name}:\n{log}")),
                        }
                    }
                    Ok(bad)
                })
            })
            .collect();
        let mut all = Vec::new();
        for h in handles {
            match h.join().expect("check thread") {
                Ok(bad) => all.extend(bad),
                Err(()) => return None,
            }
        }
        Some(all)
    })
    .unwrap_or_else(|| {
        skip_gpu("clang-msl", "clang++ is not installed (set PC_CLANGXX)");
        Vec::new()
    });
    assert!(
        failures.is_empty(),
        "{} of {} kernels have a product outside pc_mul:\n{}",
        failures.len(),
        jobs.len(),
        failures.join("\n")
    );
    eprintln!("checked {} kernels of {models} corpus models", jobs.len());
}
