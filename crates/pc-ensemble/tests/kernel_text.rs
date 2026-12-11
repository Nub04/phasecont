//! The CUDA, OpenCL and Metal kernel text, checked without a compiler or a device.
//!
//! These tests read the text. Whether NVRTC accepts the CUDA text is checked in
//! `cuda_compile.rs`, and whether clang accepts the OpenCL text in `opencl_compile.rs`.

mod common;

use common::*;
use pc_codegen::kernel::{Dialect, KernelError, Scalar};
use pc_ensemble::StackLayout;
use pc_ensemble::Tape;
use pc_ensemble::kernel::{
    Integrator, Layout, kernel_source, kernel_source_in, kernel_source_with, private_reals,
    work_len,
};

fn source(src: &str, integrator: Integrator, scalar: Scalar, dialect: Dialect) -> String {
    let tape = Tape::build(&build_model(src)).expect("tape");
    kernel_source(&tape, integrator, scalar, dialect).expect("kernel source")
}

/// Every integrator in both precisions. The text does not depend on the kind of the model,
/// so the `iter` texts here come from the same ODE text as the others; the tests of the
/// `iter` template itself use a map.
const BOTH: [(Integrator, Scalar); 6] = [
    (Integrator::Rk4, Scalar::F32),
    (Integrator::Rk4, Scalar::F64),
    (Integrator::Dp5, Scalar::F32),
    (Integrator::Dp5, Scalar::F64),
    (Integrator::Iter, Scalar::F32),
    (Integrator::Iter, Scalar::F64),
];

#[test]
fn the_cuda_entry_is_one_guarded_thread_per_member() {
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::Cuda);
        assert_eq!(text.matches("__global__").count(), 1, "{i:?} {s:?}");
        assert!(
            text.contains("extern \"C\" __global__ void pc_ens("),
            "{i:?} {s:?}"
        );
        assert!(text.contains("blockIdx.x * blockDim.x + threadIdx.x"));
        let guard = text.find("if (m >= members)").expect("guard");
        let call = text.rfind("pc_member(rc").expect("call");
        assert!(guard < call, "the guard comes before the member call");
        // The C entry loops over members; the CUDA entry must not.
        assert!(!text.contains("for (m = 0u"), "{i:?} {s:?}");
    }
}

#[test]
fn the_cuda_text_has_no_host_only_constructs() {
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::Cuda);
        for bad in ["#include", "pc_shim_init", "static inline", "pc_tbl"] {
            assert!(!text.contains(bad), "{i:?} {s:?}: {bad}");
        }
        assert!(text.contains("__device__"), "{i:?} {s:?}");
    }
}

#[test]
fn the_scalar_type_follows_the_precision() {
    let single = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::Cuda);
    let double = source(VDP, Integrator::Rk4, Scalar::F64, Dialect::Cuda);
    assert!(single.contains("typedef float pc_real;"));
    assert!(double.contains("typedef double pc_real;"));
    assert!(!single.contains("typedef double"));
}

#[test]
fn the_model_sizes_are_macros() {
    let text = source(OSC, Integrator::Rk4, Scalar::F64, Dialect::Cuda);
    assert!(text.contains("#define PC_N 2u"));
    // RK4 keeps `t` and `y` between launches, so n + 1 values.
    assert!(text.contains("#define PC_WL 3u"));
    assert!(text.contains("#define PC_CTL 6u"));
    // DP5 also keeps `h`, `facold` and the first stage, so 2n + 3.
    let text = source(OSC, Integrator::Dp5, Scalar::F64, Dialect::Cuda);
    assert!(text.contains("#define PC_WL 7u"));
}

#[test]
fn the_step_scratch_is_private_to_the_thread() {
    for d in [Dialect::C, Dialect::Cuda, Dialect::OpenCl] {
        let rk4 = source(OSC, Integrator::Rk4, Scalar::F64, d);
        for decl in [
            "pc_real y[PC_N];",
            "pc_real y1[PC_N];",
            "pc_real yt[PC_N];",
            "pc_real k[4u * PC_N];",
        ] {
            assert!(rk4.contains(decl), "{d:?} rk4 {decl}");
        }
        let dp5 = source(OSC, Integrator::Dp5, Scalar::F64, d);
        assert!(dp5.contains("pc_real k[7u * PC_N];"), "{d:?} dp5");
        // The global buffer only holds what a launch hands to the next one.
        assert!(!dp5.contains("w + PC_N"), "{d:?} dp5 keeps scratch in w");
        assert!(
            !dp5.contains("w + 3u * PC_N"),
            "{d:?} dp5 keeps scratch in w"
        );
    }
}

#[test]
fn the_rk4_segment_constants_are_loaded_once_per_segment() {
    for d in [Dialect::C, Dialect::Cuda, Dialect::OpenCl, Dialect::Msl] {
        let s = if d == Dialect::Msl {
            Scalar::F32
        } else {
            Scalar::F64
        };
        let text = source(OSC, Integrator::Rk4, s, d);
        // `h / 6` is one division, written once, in the segment loader.
        assert_eq!(text.matches("/ PC_SIX").count(), 1, "{d:?}");
        let body = text.find("while (budget").expect("step loop");
        let first_stage = text.find("pc_rhs(ts, y").expect("first stage");
        let head = &text[body..first_stage];
        for load in ["seg_h[", "seg_a[", "seg_b[", "segm[", "/ PC_SIX"] {
            assert!(!head.contains(load), "{d:?}: {load} is read every step");
        }
    }
}

#[test]
fn only_an_accepted_dp5_step_takes_the_facold_power() {
    for (s, d) in [
        (Scalar::F64, Dialect::C),
        (Scalar::F64, Dialect::Cuda),
        (Scalar::F64, Dialect::OpenCl),
        (Scalar::F32, Dialect::Msl),
    ] {
        let text = source(OSC, Integrator::Dp5, s, d);
        // One use, written once, and after the accepted branch has passed the state check.
        assert_eq!(text.matches("pc_pow(facold").count(), 1, "{d:?}");
        let step = text.find("pc_dp5_step(y, y1").expect("the step call");
        let power = text.find("pc_pow(facold").expect("the facold power");
        let accept = step + text[step..].find("if (err <= PC_ONE)").expect("accept");
        let checked = accept + text[accept..].find("pc_bad_state(y1, lim)").expect("check");
        let reject = checked + text[checked..].find("} else {").expect("reject branch");
        assert!(
            checked < power && power < reject,
            "{d:?}: the power must sit inside the accepted branch"
        );
        // The error power that both outcomes need stays where it was, before the branch.
        let fac11 = text.find("fac11 = pc_pow(err").expect("fac11");
        assert!(step < fac11 && fac11 < accept, "{d:?}");
    }
}

#[test]
fn the_state_check_is_one_pass_with_the_two_pass_check_behind_it() {
    for (i, s) in BOTH {
        for d in [Dialect::C, Dialect::Cuda, Dialect::OpenCl] {
            let text = source(OSC, i, s, d);
            let start = text.find("pc_uint pc_bad_state(").expect("pc_bad_state");
            let end = start + text[start..].find("\n}\n").expect("end of pc_bad_state");
            let body = &text[start..end];
            // The first loop is the fused test, and it has no early exit.
            let fused = body.find("pc_fabs(y1[i]) <= lim").expect("fused test");
            let first_return = body.find("return").expect("a return");
            assert!(
                fused < first_return,
                "{i:?} {s:?} {d:?}: the fused test comes first"
            );
            // The failure paths keep NONFINITE ahead of BOUNDS.
            let nonfinite = body.find("PC_NONFINITE").expect("nonfinite");
            let bounds = body.find("PC_BOUNDS").expect("bounds");
            assert!(nonfinite < bounds, "{i:?} {s:?} {d:?}");
        }
    }
}

#[test]
fn the_bound_the_kernel_reads_is_capped_at_the_largest_finite_value() {
    use pc_ensemble::abi::pack;
    use pc_ensemble::job::validate;
    use pc_ensemble::{Method, Precision};
    let m = build_model(OSC);
    let tape = Tape::build(&m).expect("tape");
    for (bounds, want64, want32) in [
        (f64::INFINITY, f64::MAX, f32::MAX),
        (1e300, 1e300, f32::MAX),
        (50.0, 50.0, 50.0),
    ] {
        let mut j = job(
            &m,
            1,
            &[1.0, 0.0],
            &[],
            1.0,
            Method::Rk4 { dt: 0.1 },
            Precision::Double,
        );
        j.bounds = bounds;
        let checked = validate(&j).expect("validate");
        assert_eq!(
            pack::<f64>(&j, &checked, &tape).rc[1].to_bits(),
            want64.to_bits()
        );
        assert_eq!(
            pack::<f32>(&j, &checked, &tape).rc[1].to_bits(),
            want32.to_bits()
        );
    }
}

#[test]
fn every_kernel_buffer_pointer_is_restrict_qualified() {
    // Seven buffers in the entry and the same seven in `pc_member`, in every dialect and for
    // both integrators. The scalars that follow them take no qualifier.
    for dialect in [Dialect::Cuda, Dialect::OpenCl, Dialect::C] {
        for (i, s) in BOTH {
            let text = source(VDP, i, s, dialect);
            assert_eq!(
                text.matches("*PC_RESTRICT ").count(),
                14,
                "{dialect:?} {i:?} {s:?}"
            );
            for name in ["rc", "segm", "x0", "par", "out"] {
                let want = format!("*PC_RESTRICT {name}");
                assert_eq!(text.matches(&want).count(), 2, "{name} {dialect:?}");
            }
            for name in ["work", "ctl", "w", "c"] {
                let want = format!("*PC_RESTRICT {name},");
                assert_eq!(text.matches(&want).count(), 1, "{name} {dialect:?}");
            }
            assert!(!text.contains("PC_RESTRICT pc_ulong members"));
        }
    }
}

#[test]
fn the_restrict_keyword_reaches_only_the_gpu_dialects() {
    let cuda = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::Cuda);
    assert!(cuda.contains("#define PC_RESTRICT __restrict__"));
    let cl = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::OpenCl);
    assert!(cl.contains("#define PC_RESTRICT restrict"));
    let c = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::C);
    assert!(c.contains("#define PC_RESTRICT\n"));
    let msl = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::Msl);
    assert!(msl.contains("#define PC_RESTRICT\n"));
}

#[test]
fn the_dp5_tables_live_in_constant_memory() {
    let text = source(VDP, Integrator::Dp5, Scalar::F64, Dialect::Cuda);
    assert!(text.contains("#define PC_CONSTANT __constant__"));
    for table in ["pc_cn", "pc_am", "pc_em"] {
        assert!(
            text.contains(&format!("PC_CONSTANT pc_real {table}[")),
            "{table}"
        );
    }
}

#[test]
fn the_same_model_gives_the_same_text() {
    for (i, s) in BOTH {
        assert_eq!(
            source(MIXED, i, s, Dialect::Cuda),
            source(MIXED, i, s, Dialect::Cuda)
        );
    }
}

#[test]
fn the_opencl_entry_is_one_guarded_work_item_per_member() {
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::OpenCl);
        assert_eq!(text.matches("__kernel").count(), 1, "{i:?} {s:?}");
        assert!(text.contains("__kernel void pc_ens("), "{i:?} {s:?}");
        assert!(text.contains("get_global_id(0)"), "{i:?} {s:?}");
        let guard = text.find("if (m >= members)").expect("guard");
        let call = text.rfind("pc_member(rc").expect("call");
        assert!(guard < call, "the guard comes before the member call");
        assert!(!text.contains("for (m = 0u"), "{i:?} {s:?}");
    }
}

#[test]
fn the_opencl_text_rounds_every_operation() {
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::OpenCl);
        assert!(
            text.contains("#pragma OPENCL FP_CONTRACT OFF"),
            "{i:?} {s:?}"
        );
        assert!(!text.contains("fast_relaxed"), "{i:?} {s:?}");
    }
}

#[test]
fn the_opencl_text_asks_for_fp64_only_in_double() {
    let single = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::OpenCl);
    let double = source(VDP, Integrator::Rk4, Scalar::F64, Dialect::OpenCl);
    assert!(!single.contains("cl_khr_fp64"));
    assert!(double.contains("cl_khr_fp64"));
    assert!(single.contains("typedef float pc_real;"));
    assert!(double.contains("typedef double pc_real;"));
}

#[test]
fn the_opencl_text_has_no_host_only_constructs() {
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::OpenCl);
        for bad in ["#include", "pc_shim_init", "static inline", "pc_tbl"] {
            assert!(!text.contains(bad), "{i:?} {s:?}: {bad}");
        }
    }
}

#[test]
fn the_opencl_dp5_tables_live_in_constant_memory() {
    let text = source(VDP, Integrator::Dp5, Scalar::F64, Dialect::OpenCl);
    assert!(text.contains("#define PC_CONSTANT __constant"));
    for table in ["pc_cn", "pc_am", "pc_em"] {
        assert!(
            text.contains(&format!("PC_CONSTANT pc_real {table}[")),
            "{table}"
        );
    }
}

const SINGLE: [Integrator; 3] = [Integrator::Rk4, Integrator::Dp5, Integrator::Iter];

#[test]
fn the_msl_entry_is_one_guarded_thread_per_member() {
    for i in SINGLE {
        let text = source(VDP, i, Scalar::F32, Dialect::Msl);
        assert_eq!(text.matches("kernel void").count(), 1, "{i:?}");
        assert!(text.contains("kernel void pc_ens("), "{i:?}");
        assert!(text.contains("uint gid [[thread_position_in_grid]]"));
        let guard = text.find("if (m >= members)").expect("guard");
        let call = text.rfind("pc_member(rc").expect("call");
        assert!(guard < call, "the guard comes before the member call");
        assert!(!text.contains("for (m = 0u"), "{i:?}");
    }
}

#[test]
fn the_msl_buffers_sit_at_the_indices_the_host_binds() {
    let text = source(VDP, Integrator::Rk4, Scalar::F32, Dialect::Msl);
    for (k, name) in [
        "rc",
        "segm",
        "x0",
        "par",
        "work",
        "out",
        "ctl",
        "members",
        "steps",
        "max_steps",
        "ns",
        "pstride",
    ]
    .into_iter()
    .enumerate()
    {
        let want = format!("{name} [[buffer({k})]]");
        assert!(text.contains(&want), "missing {want}");
    }
    // The zero of the rounded products; 12 and 13 hold the call stack when there is one.
    assert!(text.contains("constant pc_uint &pc_z [[buffer(14)]]"));
    assert_eq!(text.matches("[[buffer(").count(), 13);
}

#[test]
fn the_msl_text_turns_off_fast_math_and_contraction() {
    for i in SINGLE {
        let text = source(DECAY, i, Scalar::F32, Dialect::Msl);
        let start = text.find("kernel void pc_ens(").expect("entry");
        for pragma in [
            "#pragma METAL fp math_mode(safe)",
            "#pragma METAL fp contract(off)",
        ] {
            let at = text
                .find(pragma)
                .unwrap_or_else(|| panic!("missing {pragma}"));
            assert!(at < start, "{pragma} comes before the code it governs");
        }
    }
}

#[test]
fn the_msl_text_uses_the_precise_math_functions() {
    let text = source(MIXED, Integrator::Dp5, Scalar::F32, Dialect::Msl);
    for name in ["sin", "cos", "exp", "tanh", "pow"] {
        assert!(
            text.contains(&format!("#define pc_{name} metal::precise::{name}")),
            "{name}"
        );
    }
    assert!(text.contains("#define PC_CONSTANT constant"));
    for table in ["pc_cn", "pc_am", "pc_em"] {
        assert!(
            text.contains(&format!("PC_CONSTANT pc_real {table}[")),
            "{table}"
        );
    }
}

#[test]
fn msl_has_no_double_whatever_the_integrator() {
    let tape = Tape::build(&build_model(DECAY)).expect("tape");
    for i in SINGLE {
        let e = kernel_source(&tape, i, Scalar::F64, Dialect::Msl).unwrap_err();
        assert_eq!(e, KernelError::NoDouble, "{i:?}");
    }
}

/// The reals that a kernel declares as private arrays inside `pc_member`, per state.
fn declared_private_reals(text: &str) -> usize {
    let member = &text[text.find("PC_FN void pc_member(").expect("pc_member")..];
    member
        .lines()
        .take_while(|l| !l.contains("PC_IN pc_real *seg_a") && !l.contains("PC_IN pc_real *times"))
        .filter_map(|l| {
            let l = l.trim();
            let (_, rest) = l.strip_prefix("pc_real ")?.split_once('[')?;
            let size = rest.strip_suffix("];")?;
            Some(match size {
                "PC_N" => 1,
                other => other
                    .strip_suffix("u * PC_N")
                    .and_then(|k| k.parse().ok())
                    .unwrap_or_else(|| panic!("unreadable array size {other:?}")),
            })
        })
        .sum()
}

#[test]
fn the_private_size_formula_matches_the_arrays_in_the_kernel_text() {
    use pc_ensemble::kernel::private_reals;
    for (i, s) in BOTH {
        let text = source(VDP, i, s, Dialect::Cuda);
        let per_state = declared_private_reals(&text);
        assert!(per_state > 0, "{i:?} {s:?}: no private arrays found");
        let n = Tape::build(&build_model(VDP)).expect("tape").n;
        assert_eq!(private_reals(n, i), per_state * n, "{i:?} {s:?}");
    }
    assert_eq!(private_reals(10, Integrator::Rk4), 70);
    assert_eq!(private_reals(10, Integrator::Dp5), 100);
    assert_eq!(private_reals(10, Integrator::Iter), 20);
}

fn global(src: &str, integrator: Integrator, scalar: Scalar, dialect: Dialect) -> String {
    let tape = Tape::build(&build_model(src)).expect("tape");
    kernel_source_in(&tape, integrator, scalar, dialect, Layout::Global).expect("global kernel")
}

const GLOBAL_DIALECTS: [Dialect; 4] = [Dialect::C, Dialect::Cuda, Dialect::OpenCl, Dialect::Msl];

/// The scalars a dialect can run: Metal has no double.
fn has(d: Dialect, s: Scalar) -> bool {
    !(d == Dialect::Msl && s == Scalar::F64)
}

/// What a global-layout text adds after the prelude: the scratch qualifier becomes global.
const SCR_GLOBAL: &str = "#undef PC_SCR\n#define PC_SCR PC_GLOBAL\n";

#[test]
fn the_private_text_is_what_kernel_source_gives() {
    let tape = Tape::build(&build_model(VDP)).expect("tape");
    for (i, s) in BOTH {
        for d in [Dialect::C, Dialect::Cuda, Dialect::OpenCl] {
            let a = kernel_source(&tape, i, s, d).unwrap();
            let b = kernel_source_in(&tape, i, s, d, Layout::Private).unwrap();
            assert_eq!(a, b, "{i:?} {s:?} {d:?}");
            assert!(!a.contains("PC_PERSIST"), "{i:?} {s:?} {d:?}");
        }
    }
}

#[test]
fn the_global_text_keeps_the_scratch_in_the_work_slice() {
    let tape = Tape::build(&build_model(VDP)).expect("tape");
    let n = tape.n;
    for (i, s) in BOTH {
        for d in GLOBAL_DIALECTS {
            if !has(d, s) {
                continue;
            }
            let text = global(VDP, i, s, d);
            // The persist words come first, the scratch after them, so `t` stays at offset 0.
            assert!(
                text.contains(&format!("#define PC_PERSIST {}u\n", work_len(n, i))),
                "{i:?} {s:?} {d:?}"
            );
            assert!(
                text.contains(&format!(
                    "#define PC_WL {}u\n",
                    Layout::Global.work_len(n, i)
                )),
                "{i:?} {s:?} {d:?}"
            );
            let decls: &[&str] = match i {
                Integrator::Iter => &[
                    "PC_GLOBAL pc_real *y = w + PC_PERSIST;",
                    "PC_GLOBAL pc_real *y1 = y + PC_N;",
                ],
                Integrator::Rk4 | Integrator::Dp5 => &[
                    "PC_GLOBAL pc_real *y = w + PC_PERSIST;",
                    "PC_GLOBAL pc_real *y1 = y + PC_N;",
                    "PC_GLOBAL pc_real *yt = y1 + PC_N;",
                    "PC_GLOBAL pc_real *k = yt + PC_N;",
                ],
            };
            for decl in decls {
                assert!(text.contains(decl), "{i:?} {s:?} {d:?}: {decl}");
            }
            if i == Integrator::Iter {
                assert!(!text.contains("*yt"), "{s:?} {d:?}");
                assert!(!text.contains("*k ="), "{s:?} {d:?}");
            }
            assert_eq!(declared_private_reals(&text), 0, "{i:?} {s:?} {d:?}");
            // Every use of the scratch still goes through the same loads and stores.
            assert!(text.contains("w[0] = t;"), "{i:?} {s:?} {d:?}");
            // The scratch qualifier turns global before the first function that takes scratch.
            let at = text.find(SCR_GLOBAL).expect("the qualifier switch");
            assert_eq!(text.matches(SCR_GLOBAL).count(), 1, "{i:?} {s:?} {d:?}");
            assert!(
                at < text.find("PC_FN void pc_rhs(").unwrap(),
                "{i:?} {s:?} {d:?}"
            );
            let private = source(VDP, i, s, d);
            assert!(!private.contains("#undef PC_SCR"), "{i:?} {s:?} {d:?}");
        }
    }
}

#[test]
fn the_global_text_differs_from_the_private_text_only_in_the_array_lines() {
    // Turn the global text back into the private text. If the two layouts shared nothing but
    // these lines, the operations and their order are the same and so are the bits.
    let tape = Tape::build(&build_model(VDP)).expect("tape");
    let n = tape.n;
    for (i, s) in BOTH {
        for d in GLOBAL_DIALECTS {
            if !has(d, s) {
                continue;
            }
            let private = source(VDP, i, s, d);
            let mut back = global(VDP, i, s, d);
            assert_eq!(back.matches(SCR_GLOBAL).count(), 1, "{i:?} {s:?} {d:?}");
            back = back.replace(SCR_GLOBAL, "");
            back = back.replace(&format!("#define PC_PERSIST {}u\n", work_len(n, i)), "");
            back = back.replace(
                &format!("#define PC_WL {}u\n", Layout::Global.work_len(n, i)),
                &format!("#define PC_WL {}u\n", work_len(n, i)),
            );
            let k = match i {
                Integrator::Rk4 => "4u",
                Integrator::Dp5 => "7u",
                Integrator::Iter => "",
            };
            let pairs = [
                (
                    "PC_GLOBAL pc_real *y = w + PC_PERSIST;",
                    "pc_real y[PC_N];".to_string(),
                ),
                (
                    "PC_GLOBAL pc_real *y1 = y + PC_N;",
                    "pc_real y1[PC_N];".to_string(),
                ),
                (
                    "PC_GLOBAL pc_real *yt = y1 + PC_N;",
                    "pc_real yt[PC_N];".to_string(),
                ),
                (
                    "PC_GLOBAL pc_real *k = yt + PC_N;",
                    format!("pc_real k[{k} * PC_N];"),
                ),
            ];
            // The map method keeps only `y` and `y1`.
            let used = if i == Integrator::Iter { 2 } else { 4 };
            for (from, to) in pairs.into_iter().take(used) {
                assert_eq!(back.matches(from).count(), 1, "{i:?} {s:?} {d:?}: {from}");
                back = back.replace(from, &to);
            }
            assert_eq!(back, private, "{i:?} {s:?} {d:?}");
        }
    }
}

#[test]
fn the_global_layout_exists_in_every_dialect() {
    let tape = Tape::build(&build_model(VDP)).expect("tape");
    for i in SINGLE {
        for d in GLOBAL_DIALECTS {
            let text = kernel_source_in(&tape, i, Scalar::F32, d, Layout::Global)
                .unwrap_or_else(|e| panic!("{i:?} {d:?}: {e:?}"));
            assert!(text.contains(SCR_GLOBAL), "{i:?} {d:?}");
        }
    }
}

#[test]
fn every_function_that_takes_scratch_uses_the_scratch_qualifier() {
    // OpenCL C 1.2 and Metal have no generic address space, so a function that takes scratch
    // arrays must name them with `PC_SCR` and never with `PC_PRIV`. The only `PC_PRIV` left
    // after the prelude is the one that `PC_SCR` starts from.
    let tape = Tape::build(&build_model(VDP)).expect("tape");
    for (i, s) in BOTH {
        for d in GLOBAL_DIALECTS {
            if !has(d, s) {
                continue;
            }
            let prelude = pc_codegen::kernel::prelude(d, s).unwrap();
            for layout in [Layout::Private, Layout::Global] {
                let text = kernel_source_in(&tape, i, s, d, layout).unwrap();
                assert_eq!(
                    text.matches("PC_PRIV").count(),
                    prelude.matches("PC_PRIV").count(),
                    "{i:?} {s:?} {d:?} {layout:?}"
                );
            }
        }
    }
    let rk4 = source(VDP, Integrator::Rk4, Scalar::F64, Dialect::OpenCl);
    assert!(rk4.contains("pc_bad_state(PC_SCR pc_real *y1, pc_real lim)"));
    let dp5 = source(VDP, Integrator::Dp5, Scalar::F64, Dialect::OpenCl);
    assert!(dp5.contains("pc_bad_state(PC_SCR pc_real *y1, pc_real lim)"));
    assert!(dp5.contains("PC_SCR pc_real *y, PC_SCR pc_real *yt, PC_SCR pc_real *k"));
    assert!(dp5.contains("pc_dp5_step(PC_SCR pc_real *y, PC_SCR pc_real *y1, PC_SCR pc_real *yt,"));
}

#[test]
fn the_global_size_formula_counts_the_arrays_the_text_points_to() {
    // The scratch behind the four pointers is `private_reals`, in units of the state size.
    for n in [1, 2, 40, 6000] {
        assert_eq!(Layout::Global.work_len(n, Integrator::Rk4), 8 * n + 1);
        assert_eq!(Layout::Global.work_len(n, Integrator::Dp5), 12 * n + 3);
        assert_eq!(Layout::Global.work_len(n, Integrator::Iter), 3 * n + 1);
        for i in SINGLE {
            assert_eq!(
                Layout::Global.work_len(n, i),
                work_len(n, i) + private_reals(n, i)
            );
        }
    }
}

/// The body of the step loop of a kernel text: from `while (budget` to the write-back.
fn step_loop(text: &str) -> &str {
    let start = text.find("while (budget").expect("step loop");
    let end = start + text[start..].find("    w[0] = t;").expect("write-back");
    &text[start..end]
}

#[test]
fn the_iter_kernel_evaluates_the_map_once_per_iterate() {
    // SPEC 8aa, acceptance test 3: one `pc_rhs` call in the loop, no stage vectors and
    // `PC_WL` n + 1 in the private layout.
    let map = "par a=1.4,b=0.3\nx(t+1)=1-a*x^2+y\ny(t+1)=b*x\ndone\n";
    for d in GLOBAL_DIALECTS {
        for s in [Scalar::F32, Scalar::F64] {
            if !has(d, s) {
                continue;
            }
            let text = source(map, Integrator::Iter, s, d);
            let body = step_loop(&text);
            assert_eq!(body.matches("pc_rhs(").count(), 1, "{s:?} {d:?}");
            // Metal passes the zero of the rounded products down (`ProductForm::Rounded`).
            let call = match d {
                Dialect::Msl => "pc_rhs(ts, y, par, y1, pc_z);",
                _ => "pc_rhs(ts, y, par, y1);",
            };
            assert!(body.contains(call), "{s:?} {d:?}");
            assert_eq!(text.matches("pc_rhs(ts").count(), 1, "{s:?} {d:?}");
            for absent in [
                "pc_real yt[",
                "pc_real k[",
                "pc_dp5_step",
                "PC_SIX",
                "seg_h",
            ] {
                assert!(!text.contains(absent), "{s:?} {d:?}: {absent}");
            }
            assert!(text.contains("pc_real y[PC_N];"), "{s:?} {d:?}");
            assert!(text.contains("pc_real y1[PC_N];"), "{s:?} {d:?}");
            assert!(text.contains("#define PC_WL 3u\n"), "{s:?} {d:?}");
            assert_eq!(declared_private_reals(&text), 2, "{s:?} {d:?}");
            // The time inside F is the number of the iterate, and it is a sum, never a product.
            assert!(
                body.contains("pc_real ts = sa + (pc_real)ii;"),
                "{s:?} {d:?}"
            );
            let g = global(map, Integrator::Iter, s, d);
            assert!(g.contains("#define PC_WL 7u\n"), "{s:?} {d:?}");
            assert!(g.contains("#define PC_PERSIST 3u\n"), "{s:?} {d:?}");
        }
    }
}

#[test]
fn the_iter_kernel_keeps_no_dp5_constants() {
    let map = "par r=2.5\nx(t+1)=r*x*(1-x)\ndone\n";
    for d in [Dialect::Cuda, Dialect::OpenCl] {
        let text = source(map, Integrator::Iter, Scalar::F64, d);
        for table in ["pc_cn", "pc_am", "pc_em", "pc_hinit"] {
            assert!(!text.contains(table), "{d:?}: {table}");
        }
    }
}

#[test]
fn the_three_flags_share_control_word_one() {
    for d in [Dialect::C, Dialect::Cuda, Dialect::OpenCl, Dialect::Msl] {
        let s = if d == Dialect::Msl {
            Scalar::F32
        } else {
            Scalar::F64
        };
        for i in [Integrator::Rk4, Integrator::Iter, Integrator::Dp5] {
            let text = source(VDP, i, s, d);
            assert!(text.contains("pc_uint fl = c[1];"), "{d:?} {i:?}");
            assert!(text.contains("(fl & 1u)"), "{d:?} {i:?}");
            // Words 6 and 7 are gone.
            assert!(
                !text.contains("c[6]") && !text.contains("c[7]"),
                "{d:?} {i:?}"
            );
        }
        let dp5 = source(VDP, Integrator::Dp5, s, d);
        assert!(dp5.contains("(fl >> 1) & 1u"), "{d:?}");
        assert!(dp5.contains("(fl >> 2) & 1u"), "{d:?}");
        assert!(
            dp5.contains("c[1] = 1u | (reject << 1) | (nan_err << 2);"),
            "{d:?}"
        );
    }
}

const SUM: &str = "par n=0\ns(m)=if(m<1)then(0)else(1+s(m-1))\nx'=-x*(1+s(n))/(1+n)\ndone\n";

#[test]
fn the_key_kernel_takes_its_scratch_from_a_buffer_only_under_the_global_layout() {
    let tape = Tape::build(&build_model(SUM)).expect("tape");
    let text = |layout| {
        kernel_source_with(
            &tape,
            Integrator::Rk4,
            Scalar::F64,
            Dialect::Cuda,
            layout,
            StackLayout::Auto,
        )
        .expect("kernel source")
    };
    let private = text(Layout::Private);
    assert!(private.contains("pc_real y[PC_N];\n    pc_real k[PC_N];\n"));
    assert!(private.contains("pc_ulong pstride, pc_real t0)\n"));
    assert!(!private.contains("*PC_RESTRICT yk"));
    let global = text(Layout::Global);
    let keys = &global[global.find("void pc_keys(").expect("key kernel")..];
    assert!(keys.contains("pc_ulong pstride, pc_real t0,\n"));
    assert!(keys.contains("PC_GLOBAL pc_real *PC_RESTRICT yk)"));
    assert!(keys.contains("PC_GLOBAL pc_real *y = yk + i * (2u * PC_N);"));
    assert!(keys.contains("PC_GLOBAL pc_real *k = y + PC_N;"));
    assert!(!keys.contains("pc_real y[PC_N]") && !keys.contains("pc_real k[PC_N]"));
}
