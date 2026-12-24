//! A delay cycle branch does not depend on the unit of the state (SPEC section 8n): the
//! delayed logistic equation with `x` in units of a millionth reaches the same bound with the
//! same orbit.

mod common;

use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::{Value, json};

/// The end of the branch from the Hopf point at `r = pi/2` with `x` in units of `u`: the
/// reason of the stop, `r`, the period and the largest state over `u`.
fn end(u: f64) -> (String, f64, f64, f64) {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("dde_cycle_units");
    std::fs::create_dir_all(&dir).unwrap();
    let model = format!("par r=1\nx'=r*x*(1-delay(x,1)*{:e})\ndone\n", 1.0 / u);
    std::fs::write(dir.join(format!("{u:e}.ode")), model).unwrap();
    let problem = json!({
        "model": format!("{u:e}.ode"),
        "params": { "r": std::f64::consts::FRAC_PI_2 },
        "free": "r",
        "ntst": 40,
        "ncol": 4,
        "branch": true,
        "hopf": { "x0": [u], "omega": std::f64::consts::FRAC_PI_2, "eps": 0.02 * u },
        "options": { "max_newton": 20, "bounds": [1.3, 3.2], "h0": 0.05, "hmax": 1.0, "max_steps": 150 },
    });
    let file = format!("{u:e}.json");
    std::fs::write(dir.join(&file), problem.to_string()).unwrap();
    let o = run(&dir, &["dde-cycle", &file]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
    let p = v["points"].as_array().unwrap().last().unwrap();
    let top = p["profile"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x.as_f64().unwrap())
        .fold(0.0_f64, f64::max);
    (
        v["stop"].as_str().unwrap().to_owned(),
        p["alpha"].as_f64().unwrap(),
        p["period"].as_f64().unwrap(),
        top / u,
    )
}

#[test]
fn the_branch_reaches_its_bound_in_small_units_of_the_state() {
    let (stop, r, period, top) = end(1.0);
    assert_eq!(stop, "bounds");
    assert!((r - 3.2).abs() < 1e-9, "r {r}");
    for u in [1e-6, 1e-7] {
        let (stop, ru, pu, tu) = end(u);
        assert_eq!(stop, "bounds", "unit {u:e}");
        assert!((ru - 3.2).abs() < 1e-9, "unit {u:e}: r {ru}");
        assert!(
            (pu / period - 1.0).abs() < 1e-5,
            "unit {u:e}: T {pu}, {period}"
        );
        assert!((tu / top - 1.0).abs() < 1e-5, "unit {u:e}: top {tu}, {top}");
    }
}
