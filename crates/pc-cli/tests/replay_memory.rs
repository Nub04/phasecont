//! A replay whose rows do not fit in the memory twice (in the engine and in the copy that
//! is compared) reports that run as failed, instead of ending the process. Linux only: the
//! limit on the address space comes from `ulimit -v`.
#![cfg(target_os = "linux")]

use std::fmt::Write as _;
use std::process::Command;

use pc_cli::session::{Block, Engine, Evaluator, Kind, ModelRec, RunRec, Session};

#[test]
fn a_replay_that_fills_memory_ends_with_a_message() {
    // 100 states, so one row is 808 bytes and the limit is reached after few steps.
    let mut ode = String::new();
    for i in 0..100 {
        writeln!(ode, "x{i}'=1").expect("string write");
    }
    ode.push_str("done\n");
    let engine = Engine::load().unwrap();
    let sha256 = engine
        .model(&ode, Evaluator::Jit)
        .unwrap()
        .sha256()
        .to_owned();
    let (engine_name, engine_version) = engine.version();
    let run = RunRec {
        kind: Kind::Simulate,
        problem: r#"{"type":"IVP","tspan":[0,1e300],"options":{"max_steps":2000000000,"hmax":1}}"#
            .to_owned(),
        status: r#"{"state":"done","kind":"IVP","n":100,"stride":101,"branches":[{"stop":"Error","points":1,"specials":[],"warnings":[]}]}"#.to_owned(),
        ty: "IVP".to_owned(),
        free: Vec::new(),
        grid: Vec::new(),
        n: 100,
        u0: Block::row(vec![0.0; 100]),
        p: Block::row(Vec::new()),
        rows: vec![Block::new(1, 101, vec![0.0; 101])],
        specials: vec![Block::new(0, 101, Vec::new())],
        result: None,
    };
    let session = Session {
        created: "2026-11-01T00:00:00Z".to_owned(),
        engine_name,
        engine_version,
        platform: "rust-test".to_owned(),
        matlab: "none".to_owned(),
        model: ModelRec {
            name: "ramp.ode".to_owned(),
            source: ode,
            sha256,
            evaluator: "jit".to_owned(),
        },
        runs: vec![run],
        items: Vec::new(),
    };
    let dir = std::env::temp_dir().join(format!("pc-cli-oom-replay-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    std::fs::write(dir.join("big.pcsession.json"), session.to_text()).expect("session file");
    let out = Command::new("bash")
        .args([
            "-c",
            "ulimit -v 400000; exec \"$0\" session replay big.pcsession.json",
        ])
        .arg(env!("CARGO_BIN_EXE_pc-cli"))
        .current_dir(&dir)
        .output()
        .expect("cannot run bash");
    let _ = std::fs::remove_file(dir.join("big.pcsession.json"));
    let _ = std::fs::remove_dir(&dir);
    let stdout = String::from_utf8_lossy(&out.stdout);
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert_eq!(out.status.code(), Some(1), "{:?} {stderr}", out.status);
    assert!(stdout.contains("not enough memory"), "{stdout} {stderr}");
}
