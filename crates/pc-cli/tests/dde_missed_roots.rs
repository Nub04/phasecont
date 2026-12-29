//! `dde-roots` and `dde-eq` say when the degree `n` is too small to list every root with a
//! positive real part (SPEC section 8c, "A second count"). `x' = -x(t - 20)` has six such
//! roots: `lambda = W_k(-20)/20` for `k = 0, -1, 1, -2, 2, -3`.

mod common;

use std::path::Path;

use common::{code, run, stderr, stdout};
use serde_json::Value;

fn answer(command: &str, file: &str, text: &str) -> Value {
    // A folder of its own for each call: the tests of this file run at the same time.
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"))
        .join("dde_missed_roots")
        .join(file.trim_end_matches(".json"));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("late.ode"), "par tau=20\nx'=-delay(x,tau)\ndone\n").unwrap();
    std::fs::write(dir.join(file), text).unwrap();
    let o = run(&dir, &[command, file]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    serde_json::from_str(&stdout(&o)).unwrap()
}

fn unstable(v: &Value) -> usize {
    v["roots"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r["re"].as_f64().unwrap() > 0.0)
        .count()
}

#[test]
fn a_degree_that_is_too_small_is_reported() {
    for (command, problem) in [
        (
            "dde-roots",
            r#"{"dim":1,"a0":[0],"delays":[{"tau":20,"a":[-1]}],"n":6,"re_min":-0.05}"#,
        ),
        (
            "dde-eq",
            r#"{"model":"late.ode","params":{},"x0":[0],"n":6,"re_min":-0.05}"#,
        ),
    ] {
        let v = answer(command, &format!("{command}-6.json"), problem);
        let found = unstable(&v);
        assert!(found < 6, "{command}: {v}");
        let warning = v["warnings"][0].as_str().unwrap_or_default();
        assert!(
            warning.starts_with("n = 6 is too small") && warning.contains(&format!("{found} of 6")),
            "{command}: {v}"
        );
    }
}

#[test]
fn a_complete_root_set_has_no_warnings_key() {
    for (command, problem) in [
        (
            "dde-roots",
            r#"{"dim":1,"a0":[0],"delays":[{"tau":20,"a":[-1]}],"n":40,"re_min":-0.05}"#,
        ),
        (
            "dde-eq",
            r#"{"model":"late.ode","params":{},"x0":[0],"n":40,"re_min":-0.05}"#,
        ),
    ] {
        let v = answer(command, &format!("{command}-40.json"), problem);
        assert_eq!(unstable(&v), 6, "{command}: {v}");
        assert!(v.get("warnings").is_none(), "{command}: {v}");
    }
}

#[test]
fn a_count_that_cannot_be_made_is_reported() {
    let v = answer(
        "dde-roots",
        "long.json",
        r#"{"dim":1,"a0":[0],"delays":[{"tau":1e5,"a":[-1]}],"n":20,"re_min":-1e-6}"#,
    );
    let warning = v["warnings"][0].as_str().unwrap_or_default();
    assert!(warning.contains("could not be counted"), "{v}");
}

// Here the delay is 1 and one rate is 1e5: the second count gives up at every degree, so the
// warning names the product and does not promise that a larger n helps.
#[test]
fn a_fast_rate_is_not_called_a_long_delay() {
    for n in [20, 200] {
        let problem = format!(
            r#"{{"dim":2,"a0":[-1e5,0,0,0],"delays":[{{"tau":1,"a":[0,0,0,-1.5]}}],"n":{n},"re_min":-3}}"#
        );
        let v = answer("dde-roots", &format!("fast-{n}.json"), &problem);
        let warning = v["warnings"][0].as_str().unwrap_or_default();
        assert_eq!(
            warning,
            format!(
                "the rates of the model times the longest delay are large for n = {n}, and the \
                 unstable roots could not be counted a second way, so some may be missing; \
                 check that a larger n lists the same ones (this warning can stay)"
            ),
            "{v}"
        );
    }
}

// At n = 2 one of the two starts with a positive real part ran to 1.6e33, where the matrices
// have no root, and that value was counted among the roots that were found. The pair at
// 0.0036 +- 0.17i, also listed at n = 40, is reached by a real start from beside the axis.
#[test]
fn the_second_count_counts_only_roots_as_found() {
    let v = answer(
        "dde-roots",
        "thrown.json",
        r#"{"dim":3,"a0":[-0.733316,-1.90138,0,0,-1.29376,-0.0227092,0,1.34852,-0.373184],
            "delays":[{"tau":269.439,"a":[-1.21974,0,0,0.638092,0,0,1.01683,0,0]},
                      {"tau":2.57532,"a":[0.318283,0,0,-0.588339,0,0,0.359731,0,0]}],
            "n":2,"re_min":-1.5}"#,
    );
    assert_eq!(unstable(&v), 3, "{v}");
    let warning = v["warnings"][0].as_str().unwrap_or_default();
    assert!(warning.contains("(3 of 126 found)"), "{v}");
}
