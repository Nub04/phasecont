//! `cont` says once that an IVP run ignores a key it does not use.

mod common;

use std::fs;
use std::path::Path;

use common::{code, run, stderr, stdout};

#[test]
fn an_ignored_key_is_a_warning_of_the_branch() {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join("ignored-keys");
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("m.ode"), "x'=-x\ninit x=1\ndone\n").unwrap();
    fs::write(
        dir.join("p.json"),
        r#"{"type":"IVP","tspan":[0,1],"bpc":true}"#,
    )
    .unwrap();
    let o = run(&dir, &["cont", "m.ode", "p.json"]);
    assert_eq!(code(&o), 0, "{}", stderr(&o));
    let said = "the key \"bpc\" is ignored";
    assert_eq!(stderr(&o).matches(said).count(), 1, "{}", stderr(&o));
    assert!(stderr(&o).contains("branch 0 warning: "), "{}", stderr(&o));
    assert_eq!(
        stdout(&o).matches("is ignored").count(),
        1,
        "{}",
        stdout(&o)
    );
}
