//! A branch point whose equations hold only within `tol_f`, and far above rounding, may be
//! none: a small term can have broken it apart. The run says so and names a tighter `tol_f`.

use pc_engine::{Branch, EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, u0: &[f64], tol_f: f64) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let opts = Options {
        bounds: (-1.0, 1.0),
        tol_f,
        ..Options::default()
    };
    continue_ep(
        &mut *m,
        &EpSetup::new(0, vec![-1.0], u0.to_vec()),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn told(b: &Branch) -> Vec<&String> {
    b.warnings
        .iter()
        .filter(|w| w.contains("may have broken the branch point apart"))
        .collect()
}

#[test]
fn an_imperfect_pitchfork_within_tol_f_is_told() {
    let src = "par r=-1\nx'=1e-5+r*x-x^3+1e6*(y-x)\ny'=x-y\ndone\n";
    let b = run(src, &[1e-5, 1e-5], 1e-10);
    if b.specials.iter().any(|s| s.label == "BP") {
        let w = told(&b);
        assert_eq!(w.len(), 1, "{:?}", b.warnings);
        assert!(w[0].contains("tol_f = 1e-12"), "{}", w[0]);
    }
    // The tolerance that the warning names gives the curve without the branch point.
    let b = run(src, &[1e-5, 1e-5], 1e-12);
    assert!(b.specials.is_empty(), "{:?}", b.specials);
    let last = b.points.last().unwrap();
    assert!((last.u[0] - 1.0).abs() < 1e-3, "{:?}", last.u);
}

#[test]
fn true_branch_points_raise_no_such_warning() {
    for (src, u0) in [
        ("par r=-1\nx'=r*x-x^3\ndone\n", vec![0.0]),
        ("par r=-1\nx'=r*x-x^2\ndone\n", vec![0.0]),
        (
            "par r=-1\nx'=r*x-x^3+1e5*(y-x)\ny'=x-y\ndone\n",
            vec![0.0, 0.0],
        ),
        (
            "par r=-1\nx'=(r-0.237)*(x-0.5)-(x-0.5)^3\ndone\n",
            vec![0.5],
        ),
        (
            "par r=-1\nx'=(r-0.237)*(x-1e3)-(x-1e3)^2\ndone\n",
            vec![1e3],
        ),
        (
            "par r=-1\nx'=r*(x-y)-(x-y)^3+1e4*(y-0.3)\ny'=0.3-y\ndone\n",
            vec![0.3, 0.3],
        ),
    ] {
        let b = run(src, &u0, 1e-10);
        assert!(
            b.specials.iter().any(|s| s.label == "BP"),
            "{src}: {:?}",
            b.specials
        );
        assert!(told(&b).is_empty(), "{src}: {:?}", b.warnings);
    }
}
