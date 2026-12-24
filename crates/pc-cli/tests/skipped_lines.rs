//! A `bdry`, `options` or `hom_bcs` line adds nothing to the equations, so
//! `pc-cli` runs the model without it, after a warning.

mod common;

use std::fs;
use std::path::PathBuf;

use common::{code, run, stderr, stdout};

const PLAIN: &str = "par a=1\nx'=-a*x\ninit x=1\ndone\n";
const LINES: &str = "par a=1\nx'=-a*x\nbdry x-1\nbndry x'\nb x\noptions saved.opt\nhom_bcs 1\n\
                     init x=1\ndone\n";

#[test]
fn a_model_with_boundary_options_and_hom_bcs_lines_runs_as_without_them() {
    let dir = temp_dir("skipped_lines");
    fs::write(dir.join("plain.ode"), PLAIN).unwrap();
    fs::write(dir.join("lines.ode"), LINES).unwrap();
    let ivp = r#"{"type":"IVP","tspan":[0,20]}"#;
    fs::write(dir.join("ivp.json"), ivp).unwrap();

    let parse = run(&dir, &["parse", "lines.ode"]);
    assert_eq!(code(&parse), 0, "{}", stderr(&parse));
    let text = stdout(&parse) + &stderr(&parse);
    for code in ["ODE0029", "ODE0034", "ODE0035"] {
        assert!(text.contains(code), "{code}: {text}");
    }
    for command in ["ir", "emit-c"] {
        let with = run(&dir, &[command, "lines.ode"]);
        let without = run(&dir, &[command, "plain.ode"]);
        assert_eq!(code(&with), 0, "{command}: {}", stderr(&with));
        assert_eq!(stdout(&with), stdout(&without), "{command}");
    }
    let with = run(&dir, &["cont", "lines.ode", "ivp.json"]);
    let without = run(&dir, &["cont", "plain.ode", "ivp.json"]);
    assert_eq!(code(&with), 0, "{}", stderr(&with));
    assert_eq!(code(&without), 0, "{}", stderr(&without));
    assert_eq!(stdout(&with), stdout(&without));
}

/// An empty folder under the one cargo gives the tests.
fn temp_dir(name: &str) -> PathBuf {
    let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(name);
    fs::create_dir_all(&dir).expect("cannot make the test folder");
    dir
}

/// The other unsupported statements may change the equations and stay
/// refused.
#[test]
fn a_statement_that_may_change_the_equations_is_still_refused() {
    let dir = temp_dir("still_refused");
    for (name, line) in [
        ("special", "special s=conv(1,5,3,0,x)"),
        ("export", "export {x} {y}"),
        ("volterra", "volt y=int{x}"),
        ("dae", "0=x-y"),
    ] {
        let file = format!("{name}.ode");
        fs::write(dir.join(&file), format!("x'=-x\n{line}\ndone\n")).unwrap();
        let out = run(&dir, &["ir", &file]);
        assert_eq!(code(&out), 1, "{name}: {}", stderr(&out));
        assert!(
            stderr(&out).contains("unsupported statement"),
            "{name}: {}",
            stderr(&out)
        );
    }
}
