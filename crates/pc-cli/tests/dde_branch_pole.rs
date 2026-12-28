//! Runs `pc-cli dde-branch` on a branch of delay equilibria that passes a pole. The model is
//! x' = a/(x(t - 1) - 1) - x/2 + 0.3 y, y' = -y + 0.3 x(t - 1), with the equilibria
//! a = 0.41 x (x - 1), y = 0.3 x. A corrector on the hyperplane of a long step can reach the
//! other part of the curve, beyond x = 0.5, which is no point of the step (SPEC section 5).

mod common;

use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::Value;

#[test]
fn a_hopf_point_before_a_pole_is_not_lost_to_a_far_trial() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("dde_branch_pole");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        dir.join("pole.ode"),
        "par a=1\nx'=a/(delay(x,1)-1)-x/2+0.3*y\ny'=-y+0.3*delay(x,1)\ndone\n",
    )
    .unwrap();
    std::fs::write(
        dir.join("pole.json"),
        r#"{"model":"pole.ode","params":{},"free":"a","x0":[2.3,0.7],"n":20,"re_min":-0.5,
            "options":{"direction":-1,"h0":5,"hmax":5,"max_steps":150,"bounds":[-3,3]}}"#,
    )
    .unwrap();
    let file = dir.join("pole.json").to_string_lossy().into_owned();
    let o = run(&dir, &["dde-branch", &file]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let v: Value = serde_json::from_str(&stdout(&o)).unwrap();
    // The first Hopf point of the branch, from the characteristic equation
    // (lambda + 1/2 - b e^-lambda)(lambda + 1) = 0.09 e^-lambda with b = -0.41 x/(x - 1).
    let h = v["specials"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["label"] == "H")
        .unwrap_or_else(|| panic!("no H: {v}"));
    let num = |x: &Value| x.as_f64().unwrap();
    assert!(
        (num(&h["alpha"]) - 0.139_312_639_303_539).abs() <= 1e-8,
        "{h}"
    );
    assert!(
        (num(&h["omega"]) - 1.853_826_882_157_61).abs() <= 1e-8,
        "{h}"
    );
    assert!(
        (num(&h["x"][0]) - 1.267_975_862_335_91).abs() <= 1e-8,
        "{h}"
    );
}
