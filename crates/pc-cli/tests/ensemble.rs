//! Runs `pc-cli ensemble` on job files and on bad job files, and `ensemble --bench`.
//!
//! The expected values are closed forms: decay `x' = -a x` gives `x(t) = x0 exp(-a t)`.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use std::path::{Path, PathBuf};

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

const DECAY: &str = "par a=1\nx'=-a*x\ndone\n";
const LOGISTIC_MAP: &str = include_str!("../../pc-ode/tests/corpus/logistic_map.ode");

fn scratch() -> PathBuf {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("ensemble");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Writes the model and the job under `name` and returns their paths.
fn files(name: &str, model: &str, job: &Value) -> (String, String) {
    let dir = scratch();
    let m = dir.join(format!("{name}.ode"));
    let j = dir.join(format!("{name}.job.json"));
    std::fs::write(&m, model).unwrap();
    std::fs::write(&j, serde_json::to_string_pretty(job).unwrap()).unwrap();
    (
        m.to_string_lossy().into_owned(),
        j.to_string_lossy().into_owned(),
    )
}

/// A complete job for the decay model: two members, `a = 2`, the state at t = 1.
fn decay_job() -> Value {
    json!({
        "backend": "cpu",
        "precision": "double",
        "t0": 0.0,
        "t1": 1.0,
        "method": {"type": "rk4", "dt": 0.001},
        "x0": [[1.0], [2.0]],
        "params": {"shared": [2.0]},
        "output": "final",
        "bounds": null,
        "max_steps": 1_000_000
    })
}

fn run_job(name: &str, model: &str, job: &Value) -> std::process::Output {
    let (m, j) = files(name, model, job);
    run(&scratch(), &["ensemble", &m, &j])
}

fn ok(name: &str, model: &str, job: &Value) -> Value {
    let o = run_job(name, model, job);
    assert_eq!(code(&o), 0, "{name}: {}", stderr(&o));
    serde_json::from_str(&stdout(&o)).unwrap()
}

fn num(v: &Value) -> f64 {
    v.as_f64().unwrap_or_else(|| panic!("not a number: {v}"))
}

#[test]
fn a_decay_ensemble_matches_the_closed_form() {
    let v = ok("decay", DECAY, &decay_job());
    assert_eq!(v["members"], 2);
    assert_eq!(v["n"], 1);
    assert_eq!(v["times"], json!([1.0]));
    assert_eq!(v["status"], json!(["ok", "ok"]));
    let want = (-2.0f64).exp();
    for (m, x0) in [1.0, 2.0].into_iter().enumerate() {
        let got = num(&v["states"][m][0][0]);
        assert!((got - x0 * want).abs() < 1e-9, "member {m}: {got}");
        assert_eq!(num(&v["t_reached"][m]), 1.0);
        assert_eq!(num(&v["accepted"][m]), 1000.0);
        assert_eq!(num(&v["rejected"][m]), 0.0);
    }
    let l = &v["label"];
    assert_eq!(l["backend"], "cpu");
    assert_eq!(l["precision"], "double");
    assert_eq!(l["single_precision"], false);
    assert!(l["device"].as_str().unwrap().contains("rayon"));
    assert!(l["driver"].as_str().unwrap().starts_with("pc-ensemble"));
}

#[test]
fn single_precision_is_labeled_and_less_exact() {
    let mut job = decay_job();
    job["precision"] = json!("single");
    let v = ok("decay_single", DECAY, &job);
    assert_eq!(v["label"]["precision"], "single");
    assert_eq!(v["label"]["single_precision"], true);
    let got = num(&v["states"][0][0][0]);
    let want = (-2.0f64).exp();
    let err = (got - want).abs();
    assert!(err < 1e-5, "{err}");
    assert!(err > 1e-10, "single precision should not reach {err}");
}

#[test]
fn samples_and_per_member_parameters() {
    let mut job = decay_job();
    job["output"] = json!({"samples": [0.5, 1.0]});
    job["params"] = json!({"per_member": [[1.0], [3.0]]});
    let v = ok("decay_samples", DECAY, &job);
    assert_eq!(v["times"], json!([0.5, 1.0]));
    for (m, a) in [1.0f64, 3.0].into_iter().enumerate() {
        let x0 = [1.0, 2.0][m];
        for (s, t) in [0.5f64, 1.0].into_iter().enumerate() {
            let got = num(&v["states"][m][s][0]);
            assert!((got - x0 * (-a * t).exp()).abs() < 1e-9, "{m} {s}: {got}");
        }
    }
}

#[test]
fn the_adaptive_method_runs_with_an_unbounded_step() {
    let mut job = decay_job();
    job["method"] = json!({"type": "dp5", "rtol": 1e-9, "atol": 1e-11, "hmax": null});
    let v = ok("decay_dp5", DECAY, &job);
    let want = 2.0 * (-2.0f64).exp();
    assert!((num(&v["states"][1][0][0]) - want).abs() < 1e-8);
    assert!(num(&v["accepted"][0]) < 100.0);
}

#[test]
fn the_iter_method_runs_a_map_and_prints_the_states_of_a_hand_loop() {
    // x(k+1) = r x(k) (1 - x(k)) with r = 2.5 from 0.1, the product in the order the model
    // file writes it, so the printed states match bit for bit.
    let mut job = decay_job();
    job["t1"] = json!(50.0);
    job["method"] = json!({"type": "iter"});
    job["x0"] = json!([[0.1]]);
    job["params"] = json!({"shared": [2.5]});
    job["output"] = json!({"samples": [10.0, 20.0, 50.0]});
    job["max_steps"] = json!(50);
    let v = ok("logistic_iter", LOGISTIC_MAP, &job);
    assert_eq!(v["times"], json!([10.0, 20.0, 50.0]));
    assert_eq!(v["status"], json!(["ok"]));
    assert_eq!(num(&v["t_reached"][0]), 50.0);
    assert_eq!(num(&v["accepted"][0]), 50.0);
    assert_eq!(num(&v["rejected"][0]), 0.0);
    let r = 2.5f64;
    let mut x = 0.1f64;
    let mut want = Vec::new();
    for k in 1..=50 {
        x = r * x * (1.0 - x);
        if [10, 20, 50].contains(&k) {
            want.push(x);
        }
    }
    for (s, w) in want.into_iter().enumerate() {
        let got = num(&v["states"][0][s][0]);
        assert_eq!(
            got.to_bits(),
            w.to_bits(),
            "sample {s}: {got:e} against {w:e}"
        );
    }
}

#[test]
fn rk4_on_a_map_is_refused_with_the_iter_hint() {
    let o = run_job("logistic_rk4", LOGISTIC_MAP, &decay_job());
    assert_ne!(code(&o), 0);
    assert!(
        stderr(&o).contains("run a map with method iter"),
        "{}",
        stderr(&o)
    );
}

#[test]
fn a_member_that_does_not_finish_is_reported_and_the_run_still_exits_zero() {
    // ln(-1) is NaN: the first member ends nonfinite and its state prints as null.
    let mut job = decay_job();
    job["x0"] = json!([[-1.0], [2.0]]);
    let v = ok("nan", "x'=ln(x)\ndone\n", &{
        let mut j = job;
        j["params"] = json!({"shared": []});
        j
    });
    assert_eq!(v["status"], json!(["nonfinite", "ok"]));
    assert!(v["states"][0][0][0].is_null(), "{}", v["states"]);
    assert!(v["states"][1][0][0].is_number());
}

#[test]
fn a_member_past_the_frame_cap_is_named_recursion_depth() {
    let mut job = decay_job();
    job["params"] = json!({"per_member": [[1.0], [2e6]]});
    let model = "par k=1\ns(n)=if(n<1)then(0)else(1+s(n-1))\nx'=-s(k)*x\ndone\n";
    let v = ok("deep", model, &job);
    assert_eq!(v["status"], json!(["ok", "recursion_depth"]));
    assert!(v["states"][1][0][0].is_null(), "{}", v["states"]);
}

#[test]
fn a_missing_key_is_named() {
    for key in [
        "backend",
        "precision",
        "t0",
        "t1",
        "method",
        "x0",
        "params",
        "output",
        "bounds",
        "max_steps",
    ] {
        let mut job = decay_job();
        job.as_object_mut().unwrap().remove(key);
        let o = run_job(&format!("missing_{key}"), DECAY, &job);
        assert_eq!(code(&o), 2, "{key}");
        assert!(stderr(&o).contains(key), "{key}: {}", stderr(&o));
        assert_eq!(stdout(&o), "", "{key}");
    }
}

#[test]
fn an_unknown_key_is_named() {
    let mut job = decay_job();
    job["rtol"] = json!(1e-6);
    let o = run_job("unknown_key", DECAY, &job);
    assert_eq!(code(&o), 2);
    assert!(stderr(&o).contains("rtol"), "{}", stderr(&o));
}

#[test]
fn wrong_values_name_their_key() {
    let cases: [(&str, Value); 9] = [
        ("precision", json!("half")),
        ("backend", json!("hip")),
        ("t0", json!("zero")),
        ("method", json!({"type": "euler", "dt": 0.1})),
        ("x0", json!([1.0, 2.0])),
        ("x0", json!([[1.0, 2.0]])),
        ("params", json!({"shared": [1.0], "per_member": [[1.0]]})),
        ("output", json!("everything")),
        ("max_steps", json!(-1)),
    ];
    for (i, (key, bad)) in cases.into_iter().enumerate() {
        let mut job = decay_job();
        job[key] = bad;
        let o = run_job(&format!("wrong_{i}"), DECAY, &job);
        assert_eq!(code(&o), 2, "{key}: {}", stderr(&o));
        assert!(stderr(&o).contains(key), "{key}: {}", stderr(&o));
    }
}

#[test]
fn a_job_file_that_is_not_json_is_a_usage_error() {
    let dir = scratch();
    let m = dir.join("notjson.ode");
    let j = dir.join("notjson.job.json");
    std::fs::write(&m, DECAY).unwrap();
    std::fs::write(&j, "{ not json").unwrap();
    let o = run(
        &dir,
        &["ensemble", &m.to_string_lossy(), &j.to_string_lossy()],
    );
    assert_eq!(code(&o), 2);
    assert!(stderr(&o).contains("invalid JSON"), "{}", stderr(&o));
    let o = run(
        &dir,
        &["ensemble", &m.to_string_lossy(), "no-such-file.json"],
    );
    assert_eq!(code(&o), 2);
    assert!(stderr(&o).contains("no-such-file.json"), "{}", stderr(&o));
}

#[test]
fn a_backend_that_cannot_run_has_no_device() {
    // Pick a GPU backend that is not usable in this process: not built, or built but with no
    // driver or device. A machine where every backend works skips this part, loudly.
    let list = pc_ensemble::device::list_devices();
    let down = list.backends.iter().find(|(b, s)| {
        *b != pc_ensemble::device::Backend::Cpu
            && *s != pc_ensemble::device::BackendState::Available
    });
    if let Some((backend, _)) = down {
        let mut job = decay_job();
        job["backend"] = json!(backend.name());
        let o = run_job("down", DECAY, &job);
        assert_eq!(code(&o), 3);
        assert!(stderr(&o).contains(backend.name()), "{}", stderr(&o));
        assert_eq!(stdout(&o), "");
    } else {
        eprintln!("SKIPPED: every GPU backend works here, so none can be missing");
    }
    let mut job = decay_job();
    job["device"] = json!(5);
    let o = run_job("device5", DECAY, &job);
    assert_eq!(code(&o), 3);
}

#[test]
fn the_engine_rejects_a_tolerance_single_precision_cannot_resolve() {
    let mut job = decay_job();
    job["precision"] = json!("single");
    job["method"] = json!({"type": "dp5", "rtol": 1e-12, "atol": 1e-14, "hmax": null});
    let o = run_job("tight", DECAY, &job);
    assert_eq!(code(&o), 1);
    assert!(stderr(&o).contains("tolerance too tight"), "{}", stderr(&o));
    assert_eq!(stdout(&o), "");
}

#[test]
fn a_model_that_does_not_load_exits_one() {
    let o = run_job("badmodel", "x'=", &decay_job());
    assert_eq!(code(&o), 1);
}

#[test]
fn the_bench_labels_every_row() {
    let o = run(&scratch(), &["ensemble", "--bench", "--members", "10,20"]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
    // Without --case every case runs, and the report lists them in order with a title.
    let names = ["vdp-rk4", "vdp-dp5", "l96-8", "l96-40"];
    let cases = v["cases"].as_array().unwrap();
    assert_eq!(cases.len(), names.len(), "{v}");
    for (c, name) in cases.iter().zip(names) {
        assert_eq!(c["name"], name, "{v}");
        assert!(!c["title"].as_str().unwrap().is_empty(), "{c}");
    }
    assert!(cases[0]["title"].as_str().unwrap().contains("van der Pol"));
    assert!(
        cases[3]["title"]
            .as_str()
            .unwrap()
            .contains("Lorenz-96 (40 states")
    );
    let all = v["rows"].as_array().unwrap();
    // Every row names its case and backend, and a row the device cannot run says why.
    for r in all {
        assert!(names.contains(&r["case"].as_str().unwrap()), "{r}");
        assert!(r["backend"].is_string() && r["device"].is_string(), "{r}");
        assert!(r["precision"].is_string(), "{r}");
        // The CPU skips only vdp-dp5 in single precision, whose rtol is below that floor.
        if r.get("skipped").is_some() && r["backend"] == "cpu" {
            assert_eq!(r["case"], "vdp-dp5", "{r}");
            assert_eq!(r["precision"], "single", "{r}");
            assert!(
                r["skipped"]
                    .as_str()
                    .unwrap()
                    .contains("double precision only")
            );
        }
    }
    // Per case: the CPU device, both precisions, two sizes, less vdp-dp5 in single
    // precision, which is one skipped row. A macOS build adds Metal rows.
    let cpu: Vec<&Value> = all.iter().filter(|r| r["backend"] == "cpu").collect();
    let skipped = cpu.iter().filter(|r| r.get("skipped").is_some()).count();
    assert_eq!(skipped, 1, "{v}");
    let rows: Vec<&Value> = cpu
        .into_iter()
        .filter(|r| r.get("skipped").is_none())
        .collect();
    assert_eq!(rows.len(), 4 * names.len() - 2, "{v}");
    for r in rows {
        assert!(["single", "double"].contains(&r["precision"].as_str().unwrap()));
        let members = r["members"].as_u64().unwrap();
        assert!([10, 20].contains(&members));
        assert!(num(&r["seconds"]) > 0.0);
        assert!(num(&r["member_steps_per_second"]) > 0.0);
        assert!(r["device"].as_str().unwrap().contains("rayon"));
        // The RK4 cases take 1000 steps of 0.01 from t = 0 to t = 10 per member.
        if r["case"] != "vdp-dp5" {
            let steps = r["member_steps"].as_u64().unwrap();
            assert!((1000 * members..=1001 * members).contains(&steps), "{r}");
        }
    }
    assert_eq!(v["repeats"], 3);
}

/// Every timed row carries a hash of the result bits, so an A/B of two builds also shows
/// whether a change kept the bits. A second bench run gives the same hashes.
#[test]
fn bench_rows_carry_a_hash_of_the_result_bits() {
    let bench = || {
        let o = run(
            &scratch(),
            &[
                "ensemble",
                "--bench",
                "--members",
                "10",
                "--case",
                "vdp-rk4,vdp-dp5",
            ],
        );
        assert_eq!(code(&o), 0, "{}", stderr(&o));
        let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
        v["rows"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|r| r["backend"] == "cpu" && r.get("skipped").is_none())
            .map(|r| {
                let bits = r["bits"].as_str().unwrap_or_else(|| panic!("{r}"));
                assert_eq!(bits.len(), 16, "{r}");
                assert!(bits.chars().all(|c| c.is_ascii_hexdigit()), "{r}");
                (
                    r["case"].to_string(),
                    r["precision"].to_string(),
                    bits.to_owned(),
                )
            })
            .collect::<Vec<_>>()
    };
    let first = bench();
    assert_eq!(first.len(), 3);
    // Single and double precision give different bits.
    assert_ne!(first[0].2, first[1].2, "{first:?}");
    assert_eq!(first, bench());
}

#[test]
fn the_bench_runs_only_the_cases_asked_for() {
    let o = run(
        &scratch(),
        &[
            "ensemble",
            "--bench",
            "--members",
            "10",
            "--case",
            "l96-8,vdp-dp5",
        ],
    );
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
    let cases: Vec<&str> = v["cases"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| c["name"].as_str().unwrap())
        .collect();
    assert_eq!(cases, ["l96-8", "vdp-dp5"]);
    let cpu: Vec<&str> = v["rows"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r["backend"] == "cpu")
        .map(|r| r["case"].as_str().unwrap())
        .collect();
    assert_eq!(cpu, ["l96-8", "l96-8", "vdp-dp5", "vdp-dp5"], "{v}");
}

#[test]
fn bad_bench_arguments_are_usage_errors() {
    for args in [
        &["ensemble", "--bench", "--members", "0"][..],
        &["ensemble", "--bench", "--members", "10,x"],
        &["ensemble", "--bench", "--members", ""],
        &["ensemble", "--members", "10"],
        &["ensemble", "--bench", "--case", "nope"],
        &["ensemble", "--bench", "--case", ""],
        &["ensemble", "--case", "vdp-rk4"],
        &["ensemble", "--bench", "a.ode"],
        &["ensemble", "a.ode"],
        &["ensemble"],
    ] {
        let o = run(&scratch(), args);
        assert_eq!(code(&o), 2, "{args:?}: {}", stderr(&o));
    }
}

#[test]
fn the_math_key_defaults_to_exact_and_is_labeled() {
    let v = ok("math_default", DECAY, &decay_job());
    assert_eq!(v["label"]["math"], "exact");
    let mut job = decay_job();
    job["math"] = json!("exact");
    let v = ok("math_exact", DECAY, &job);
    assert_eq!(v["label"]["math"], "exact");
}

#[test]
fn a_wrong_math_value_names_the_key() {
    for (i, bad) in [json!("fast"), json!(null), json!(true)]
        .into_iter()
        .enumerate()
    {
        let mut job = decay_job();
        job["math"] = bad;
        let o = run_job(&format!("math_bad_{i}"), DECAY, &job);
        assert_eq!(code(&o), 2, "{}", stderr(&o));
        assert!(stderr(&o).contains("math"), "{}", stderr(&o));
        assert_eq!(stdout(&o), "");
    }
}

#[test]
fn fma_off_cuda_double_is_a_bad_job_before_any_device_lookup() {
    // Exit 2 (bad job), not 3 (no device): the tier is checked before the device is looked up,
    // so the cuda single case gives the same answer on a machine with no CUDA.
    for (i, (backend, precision)) in [("cpu", "double"), ("opencl", "double"), ("cuda", "single")]
        .into_iter()
        .enumerate()
    {
        let mut job = decay_job();
        job["backend"] = json!(backend);
        job["precision"] = json!(precision);
        job["math"] = json!("fma");
        let o = run_job(&format!("math_fma_{i}"), DECAY, &job);
        assert_eq!(code(&o), 2, "{backend} {precision}: {}", stderr(&o));
        // Text only the tier check writes, not the parser's "math must be exact or fma".
        let want = format!("runs only on cuda in double precision, not on {backend}");
        assert!(stderr(&o).contains(&want), "{}", stderr(&o));
        assert_eq!(stdout(&o), "");
    }
}

#[test]
fn fma_on_cuda_double_is_accepted() {
    // With a CUDA device the run is labeled fma; without one it fails at the device lookup
    // (exit 3), never as a bad job.
    let mut job = decay_job();
    job["backend"] = json!("cuda");
    job["math"] = json!("fma");
    let o = run_job("math_fma_cuda", DECAY, &job);
    let has_cuda = pc_ensemble::device::list_devices()
        .devices
        .iter()
        .any(|d| d.backend == pc_ensemble::device::Backend::Cuda);
    if has_cuda {
        assert_eq!(code(&o), 0, "{}", stderr(&o));
        let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
        assert_eq!(v["label"]["math"], "fma");
        assert_eq!(v["label"]["backend"], "cuda");
    } else {
        assert_eq!(code(&o), 3, "{}", stderr(&o));
        eprintln!("SKIPPED: no CUDA device, so only the exit code was checked");
    }
}

#[test]
fn a_compiled_run_prints_what_the_interpreter_prints() {
    // A run of 8 members stays on the interpreter tape, and the same 8 members among enough
    // others are compiled (see `repays_a_compile`). Each member does not depend on the others,
    // so its lines must be the same text in both.
    let vdp = "par mu=1.5\nx'=y\ny'=mu*(1-x*x)*y-x+0.1*sin(t)\ndone\n";
    let starts: [[f64; 2]; 8] = [
        [2.0, 0.0],
        [-0.0, 0.0],
        [1e-320, -1e-320],
        [1e30, 1e30],
        [3e38, -3e38],
        [40.0, 0.0],
        [0.1, -3.0],
        [-1.7, 0.4],
    ];
    let rk4 = json!({"type": "rk4", "dt": 0.01});
    let dp5 = json!({"type": "dp5", "rtol": 1e-4, "atol": 1e-7, "hmax": null});
    let iter = json!({"type": "iter"});
    for (name, model, method, precision, t1, many) in [
        ("jit-rk4", vdp, &rk4, "double", 3.0, 600),
        ("jit-rk4s", vdp, &rk4, "single", 3.0, 600),
        ("jit-dp5", vdp, &dp5, "double", 3.0, 1400),
        ("jit-iter", LOGISTIC_MAP, &iter, "double", 300.0, 600),
    ] {
        let n = if model == vdp { 2 } else { 1 };
        let job = |members: usize| {
            let x0: Vec<Vec<f64>> = (0..members).map(|m| starts[m % 8][..n].to_vec()).collect();
            let shared = if model == vdp {
                json!([1.5])
            } else {
                json!([3.7])
            };
            json!({
                "backend": "cpu",
                "precision": precision,
                "t0": 0.0,
                "t1": t1,
                "method": method,
                "x0": x0,
                "params": {"shared": shared},
                "output": "final",
                "bounds": null,
                "max_steps": 1_000_000
            })
        };
        let few = ok(&format!("{name}-few"), model, &job(8));
        let lots = ok(&format!("{name}-many"), model, &job(many));
        for key in ["status", "states", "t_reached", "accepted", "rejected"] {
            for m in 0..8 {
                assert_eq!(
                    lots[key][m].to_string(),
                    few[key][m].to_string(),
                    "{name} {key} of member {m}"
                );
            }
        }
    }
}
