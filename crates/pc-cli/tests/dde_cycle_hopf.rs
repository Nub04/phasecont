//! A delay cycle that starts at a Hopf point leaves it with growing amplitude, whatever
//! `direction` says (SPEC section 8n). A direction of -1 gets a warning only when the branch
//! leaves with an increasing parameter.

mod common;

use std::f64::consts::PI;
use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

/// Runs `model` from its Hopf point at `free = hopf` without a direction and with 1 and -1.
/// Every run has a growing amplitude and the same points. `warns` says whether -1 warns.
fn check(tag: &str, model: &str, free: &str, hopf: f64, bounds: [f64; 2], warns: bool) {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("dde_cycle_hopf_{tag}"));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("m.ode"), model).unwrap();
    let mut runs = Vec::new();
    for (name, direction) in [("none", None), ("up", Some(1)), ("down", Some(-1))] {
        let mut options = json!({"max_newton": 20, "bounds": bounds, "h0": 0.05,
            "hmax": 0.5, "max_steps": 30});
        if let Some(d) = direction {
            options["direction"] = json!(d);
        }
        let problem = json!({"model": "m.ode", "params": {free: hopf}, "free": free,
            "ntst": 20, "ncol": 4, "branch": true,
            "hopf": {"x0": [1.0], "omega": PI / 2.0, "eps": 0.05}, "options": options});
        let file = format!("{name}.json");
        std::fs::write(dir.join(&file), problem.to_string()).unwrap();
        let out = run(&dir, &["dde-cycle", &file]);
        assert_eq!(code(&out), 0, "{}", stderr(&out));
        let v: Value = serde_json::from_str(&stdout(&out)).unwrap();
        assert_eq!(v["specials"], json!([]), "{tag} {name}");
        let points = v["points"].as_array().unwrap();
        let amplitude: Vec<f64> = points
            .iter()
            .map(|p| {
                let u = p["profile"].as_array().unwrap().iter();
                let u = u.map(|x| x.as_f64().unwrap());
                let (lo, hi) = u.fold((f64::MAX, f64::MIN), |(l, h), x| (l.min(x), h.max(x)));
                hi - lo
            })
            .collect();
        assert!(amplitude.len() > 5, "{tag} {name}: {amplitude:?}");
        assert!(
            amplitude.windows(2).all(|w| w[1] > w[0]),
            "{tag} {name}: {amplitude:?}"
        );
        let ignored = v["warnings"]
            .as_array()
            .unwrap()
            .iter()
            .any(|w| w.as_str().unwrap().contains("direction is ignored"));
        let want = warns && direction == Some(-1);
        assert_eq!(ignored, want, "{tag} {name}: {}", v["warnings"]);
        runs.push(v["points"].clone());
    }
    assert_eq!(runs[0], runs[1]);
    assert_eq!(runs[0], runs[2]);
}

/// Wright's equation as `x' = (4 - q) x (1 - x(t - 1))`. It has a Hopf point at
/// `q = 4 - pi/2`, and its cycles lie at `q` below it: a direction of -1 is the way the
/// branch leaves, so nothing is ignored.
#[test]
fn a_branch_toward_smaller_values_takes_direction_minus_one_without_a_warning() {
    let model = "par q=1\nx'=(4-q)*x*(1-delay(x,1))\ndone\n";
    check("down", model, "q", 4.0 - PI / 2.0, [1.6, 3.2], false);
}

/// Wright's equation as `x' = r x (1 - x(t - 1))`: the cycles lie at `r` above the Hopf point
/// `r = pi/2`, so a direction of -1 cannot be followed.
#[test]
fn a_branch_toward_larger_values_warns_at_direction_minus_one() {
    let model = "par r=1\nx'=r*x*(1-delay(x,1))\ndone\n";
    check("up", model, "r", PI / 2.0, [1.4, 2.4], true);
}
