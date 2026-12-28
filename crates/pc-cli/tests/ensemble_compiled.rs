//! `pc-cli ensemble` compiles the model of a large CPU run. A compiled run prints the same
//! text as a run on the interpreter tape.

mod common;

use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

const LOGISTIC_MAP: &str = include_str!("../../pc-ode/tests/corpus/logistic_map.ode");

/// Runs the job on the model and returns what a run without an error prints.
fn ok(name: &str, model: &str, job: &Value) -> Value {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("ensemble_compiled");
    std::fs::create_dir_all(&dir).unwrap();
    let m = dir.join(format!("{name}.ode"));
    let j = dir.join(format!("{name}.job.json"));
    std::fs::write(&m, model).unwrap();
    std::fs::write(&j, job.to_string()).unwrap();
    let (m, j) = (m.to_string_lossy(), j.to_string_lossy());
    let o = run(&dir, &["ensemble", &m, &j]);
    assert_eq!(code(&o), 0, "{name}: {}", stderr(&o));
    serde_json::from_str(&stdout(&o)).unwrap()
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
