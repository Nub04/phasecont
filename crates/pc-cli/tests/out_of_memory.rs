//! A run that needs more memory for its rows than there is ends with an error and keeps the
//! rows it has, instead of ending the process. The run is thinned, so that the printed JSON
//! stays small. Linux only: the limit on the address space comes from `ulimit -v`.
#![cfg(target_os = "linux")]

use std::fmt::Write as _;
use std::process::Command;

#[test]
fn an_ivp_run_that_fills_memory_ends_with_an_error() {
    let dir = std::env::temp_dir().join(format!("pc-cli-oom-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    // 100 states, so one row is 808 bytes and the limit is reached after few steps.
    let mut ode = String::new();
    for i in 0..100 {
        writeln!(ode, "x{i}'=1").expect("string write");
    }
    ode.push_str("done\n");
    std::fs::write(dir.join("ramp.ode"), ode).expect("model file");
    std::fs::write(
        dir.join("run.json"),
        r#"{"type":"IVP","tspan":[0,1e300],"thin":1e-3,"options":{"max_steps":2000000000,"hmax":1}}"#,
    )
    .expect("problem file");
    let out = Command::new("bash")
        .args(["-c", "ulimit -v 400000; exec \"$0\" cont ramp.ode run.json"])
        .arg(env!("CARGO_BIN_EXE_pc-cli"))
        .current_dir(&dir)
        .output()
        .expect("cannot run bash");
    for f in ["ramp.ode", "run.json"] {
        let _ = std::fs::remove_file(dir.join(f));
    }
    let _ = std::fs::remove_dir(&dir);
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert_eq!(out.status.code(), Some(0), "{:?} {stderr}", out.status);
    assert!(stderr.contains("not enough memory"), "{stderr}");
    let json: serde_json::Value = serde_json::from_slice(&out.stdout).expect("JSON output");
    let branch = &json["branches"][0];
    assert_eq!(branch["stop"], "error");
    let points = branch["points"].as_array().expect("points");
    assert!(points.len() >= 2, "{} points", points.len());
}

/// Without `thin` every row is printed. The JSON is then larger than the memory that is
/// left when the run ends, so it must be written as it is made.
#[test]
fn an_unthinned_run_that_fills_memory_is_still_printed() {
    let dir = std::env::temp_dir().join(format!("pc-cli-oom-full-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    let mut ode = String::new();
    for i in 0..100 {
        writeln!(ode, "x{i}'=1").expect("string write");
    }
    ode.push_str("done\n");
    std::fs::write(dir.join("ramp.ode"), ode).expect("model file");
    std::fs::write(
        dir.join("run.json"),
        r#"{"type":"IVP","tspan":[0,1e300],"options":{"max_steps":2000000000,"hmax":1}}"#,
    )
    .expect("problem file");
    let out = Command::new("bash")
        .args(["-c", "ulimit -v 200000; exec \"$0\" cont ramp.ode run.json"])
        .arg(env!("CARGO_BIN_EXE_pc-cli"))
        .current_dir(&dir)
        .output()
        .expect("cannot run bash");
    for f in ["ramp.ode", "run.json"] {
        let _ = std::fs::remove_file(dir.join(f));
    }
    let _ = std::fs::remove_dir(&dir);
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert_eq!(out.status.code(), Some(0), "{:?} {stderr}", out.status);
    assert!(stderr.contains("not enough memory"), "{stderr}");
    // Not parsed: the whole text as a JSON value would take gigabytes here.
    let text = String::from_utf8(out.stdout).expect("UTF-8");
    assert!(text.starts_with("{\"branches\":[{\"points\":[{\"alpha\":0.0,"));
    let end = &text[text.len().saturating_sub(400)..];
    assert!(end.contains("\"specials\":[],\"stop\":\"error\","), "{end}");
    assert!(end.ends_with("]}]}\n"), "{end}");
}

/// A branch of delay equilibria solves the roots of its points on several threads. Under a
/// limit on the address space it takes fewer of them, so that a branch which fits on one
/// thread still ends well.
#[test]
fn a_delay_branch_under_a_memory_limit_solves_its_points_on_fewer_threads() {
    let dir = std::env::temp_dir().join(format!("pc-cli-oom-dde-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    // A ring of 8 delayed states with 24 nodes: matrices of order 200.
    let mut ode = String::from("par a=2.0, b=1.2, tau=1.0\n");
    for i in 0..8 {
        let p = (i + 7) % 8;
        writeln!(
            ode,
            "x{i}'=-x{i}+a*tanh(delay(x{p},tau))-b*tanh(delay(x{i},tau))"
        )
        .expect("string write");
    }
    ode.push_str("done\n");
    std::fs::write(dir.join("ring.ode"), ode).expect("model file");
    std::fs::write(
        dir.join("run.json"),
        r#"{"model":"ring.ode","params":{"a":0.2},"free":"a","x0":[0,0,0,0,0,0,0,0],"n":24,"re_min":-1.0,
            "options":{"hmax":0.05,"bounds":[0.1,2.5],"max_steps":30,"direction":1}}"#,
    )
    .expect("problem file");
    let run = |limit: &str| {
        Command::new("bash")
            .args([
                "-c",
                &format!("ulimit -c 0 -v {limit}; exec \"$0\" dde-branch run.json"),
            ])
            .arg(env!("CARGO_BIN_EXE_pc-cli"))
            // As many threads as a machine with 14 cores takes.
            .env("RAYON_NUM_THREADS", "14")
            .current_dir(&dir)
            .output()
            .expect("cannot run bash")
    };
    let free = run("unlimited");
    assert_eq!(free.status.code(), Some(0), "{:?}", free.status);
    for limit in ["100000", "200000", "450000"] {
        let out = run(limit);
        let stderr = String::from_utf8_lossy(&out.stderr);
        assert_eq!(
            out.status.code(),
            Some(0),
            "{limit}: {:?} {stderr}",
            out.status
        );
        assert!(out.stdout == free.stdout, "{limit}: another result");
    }
    for f in ["ring.ode", "run.json"] {
        let _ = std::fs::remove_file(dir.join(f));
    }
    let _ = std::fs::remove_dir(&dir);
}
