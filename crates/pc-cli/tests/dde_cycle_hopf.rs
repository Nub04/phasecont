//! A delay cycle that starts at a Hopf point leaves it with growing amplitude, whatever
//! `direction` says (SPEC section 8n).

mod common;

use std::f64::consts::PI;
use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

/// Wright's equation as `x' = (4 - q) x (1 - x(t - 1))`. It has a Hopf point at
/// `q = 4 - pi/2`, and its cycles lie at `q` below it.
#[test]
fn every_direction_leaves_a_hopf_point_with_growing_amplitude() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("dde_cycle_hopf");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        dir.join("w.ode"),
        "par q=1\nx'=(4-q)*x*(1-delay(x,1))\ndone\n",
    )
    .unwrap();
    let hopf = 4.0 - PI / 2.0;
    let mut runs = Vec::new();
    for (name, direction) in [("none", None), ("up", Some(1)), ("down", Some(-1))] {
        let mut options = json!({"max_newton": 20, "bounds": [1.6, 3.2], "h0": 0.05,
            "hmax": 0.5, "max_steps": 30});
        if let Some(d) = direction {
            options["direction"] = json!(d);
        }
        let problem = json!({"model": "w.ode", "params": {"q": hopf}, "free": "q",
            "ntst": 20, "ncol": 4, "branch": true,
            "hopf": {"x0": [1.0], "omega": PI / 2.0, "eps": 0.05}, "options": options});
        let file = format!("{name}.json");
        std::fs::write(dir.join(&file), problem.to_string()).unwrap();
        let out = run(&dir, &["dde-cycle", &file]);
        assert_eq!(code(&out), 0, "{}", stderr(&out));
        let v: Value = serde_json::from_str(&stdout(&out)).unwrap();
        assert_eq!(v["specials"], json!([]), "{name}");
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
        assert!(amplitude.len() > 5, "{name}: {amplitude:?}");
        assert!(
            amplitude.windows(2).all(|w| w[1] > w[0]),
            "{name}: {amplitude:?}"
        );
        let ignored = v["warnings"]
            .as_array()
            .unwrap()
            .iter()
            .any(|w| w.as_str().unwrap().contains("direction is ignored"));
        assert_eq!(ignored, direction == Some(-1), "{name}: {}", v["warnings"]);
        runs.push(v["points"].clone());
    }
    assert_eq!(runs[0], runs[1]);
    assert_eq!(runs[0], runs[2]);
}
