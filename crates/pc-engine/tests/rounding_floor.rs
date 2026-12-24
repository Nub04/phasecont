//! Where rounding error at large states or parameters exceeds `tol_x` or `tol_f`, a Newton
//! solve that used all its iterations accepts an iterate at the rounding floor (SPEC
//! section 5).

use pc_engine::{
    Branch, EpSetup, Evaluator, ModelEval, Options, StopReason, build, continue_ep, equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn run(src: &str, params: &[f64], u0: &[f64], opts: Options) -> Branch {
    let mut m = model(src);
    let setup = EpSetup::new(0, params.to_vec(), u0.to_vec());
    let cancel = AtomicBool::new(false);
    continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

fn close(a: f64, b: f64, rel: f64) -> bool {
    (a - b).abs() <= rel * b.abs()
}

/// `x' = k - x` has the branch x = k, also where one unit in the last place of k is far
/// above `tol_x`.
#[test]
fn a_straight_line_at_large_values_reaches_its_bound() {
    for scale in [1e6, 1e9, 1e12] {
        let opts = Options {
            bounds: (scale, 3.0 * scale),
            h0: scale / 100.0,
            hmax: scale / 10.0,
            max_steps: 200,
            ..Options::default()
        };
        let src = format!("par k={scale:e}\nx'=k-x\ndone\n");
        let b = run(&src, &[scale], &[scale], opts);
        assert_eq!(b.stop, StopReason::Bounds, "{scale:e}: {:?}", b.warnings);
        assert!(
            b.points.len() < 60,
            "{scale:e}: the step must grow, {}",
            b.points.len()
        );
        let last = b.points.last().unwrap();
        assert!(
            close(last.u[0], 3.0 * scale, 1e-13),
            "{scale:e}: {}",
            last.u[0]
        );
    }
}

/// A parameter that the right-hand side does not read can grow large too.
#[test]
fn a_parameter_that_is_not_read_grows_past_the_floor_of_tol_x() {
    let opts = Options {
        bounds: (0.0, 1e8),
        h0: 1e4,
        hmax: 1e6,
        ..Options::default()
    };
    let b = run("par k=0\nx'=1-x\ny'=1-y\ndone\n", &[0.0], &[1.0, 1.0], opts);
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
}

/// Harvested logistic growth: the fold is at H = r K / 4, N = K / 2.
#[test]
fn a_fishery_in_single_fish_passes_its_fold() {
    let opts = Options {
        bounds: (-1.0, 2e6),
        max_steps: 3000,
        h0: 1e4,
        hmax: 1e5,
        ..Options::default()
    };
    let src = "par H=0, r=0.5, K=1e7\nN'=r*N*(1-N/K)-H\ndone\n";
    let b = run(src, &[0.0, 0.5, 1e7], &[1e7], opts);
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    let lp = b.specials.iter().find(|s| s.label == "LP").expect("LP");
    assert!(close(lp.point.alpha, 1.25e6, 1e-9), "{}", lp.point.alpha);
    assert!(close(lp.point.u[0], 5e6, 1e-6), "{}", lp.point.u[0]);
}

/// The SIR model in head counts: the endemic branch s = N (g + m) / beta,
/// i = m (N - s) / (g + m).
#[test]
fn an_epidemic_in_head_counts_reaches_the_bound() {
    let n = 1e7;
    let src =
        "par beta=0.5, g=0.1, m=0.01, N=1e7\ns'=m*N-beta*s*i/N-m*s\ni'=beta*s*i/N-(g+m)*i\ndone\n";
    let opts = Options {
        bounds: (0.2, 0.5),
        direction: -1.0,
        h0: 1e4,
        hmax: 1e5,
        max_steps: 2000,
        ..Options::default()
    };
    let b = run(src, &[0.5, 0.1, 0.01, n], &[2.2e6, 709090.909090909], opts);
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    let last = b.points.last().unwrap();
    let s = n * 0.11 / last.alpha;
    let i = 0.01 * (n - s) / 0.11;
    assert!(close(last.u[0], s, 1e-9), "{} {s}", last.u[0]);
    assert!(close(last.u[1], i, 1e-9), "{} {i}", last.u[1]);
}

/// The start solve from the exact equilibrium, and from a guess, at a large state.
#[test]
fn the_start_solve_accepts_an_equilibrium_at_a_large_state() {
    let src = "par K=3e6, h=480000\nx'=x*(1-x/K)-h\ndone\n";
    let mut m = model(src);
    let opts = Options {
        max_newton: 50,
        ..Options::default()
    };
    for (start, want) in [(2.4e6, 2.4e6), (3e6, 2.4e6), (1e5, 6e5)] {
        let setup = EpSetup::new(0, vec![3e6, 4.8e5], vec![start]);
        let u = equilibrium(m.as_mut(), &setup, &opts)
            .unwrap_or_else(|e| panic!("from {start}: {e:?}"));
        assert!(close(u[0], want, 1e-13), "from {start}: {}", u[0]);
    }
    let mut m = model("x'=1e7*(x^2-2)\ndone\n");
    let setup = EpSetup::new(0, vec![], vec![1.0]);
    let u = equilibrium(m.as_mut(), &setup, &opts).unwrap();
    assert!(close(u[0], 2f64.sqrt(), 1e-14), "{}", u[0]);
}

/// The branch from x = 600000 turns at h = K / 4 and ends on the bound h = 0 at x = K.
#[test]
fn a_continuation_at_a_large_state_passes_its_fold() {
    let src = "par h=480000, K=3e6\nx'=x*(1-x/K)-h\ndone\n";
    let opts = Options {
        bounds: (0.0, 8e5),
        max_steps: 400,
        h0: 1000.0,
        hmax: 1e5,
        hmin: 1e-3,
        ..Options::default()
    };
    let b = run(src, &[4.8e5, 3e6], &[6e5], opts.clone());
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    let lp = b.specials.iter().find(|s| s.label == "LP").expect("LP");
    assert!(close(lp.point.alpha, 7.5e5, 1e-9), "{}", lp.point.alpha);
    // And the start at the exact equilibrium on the upper side.
    let b = run(src, &[4.8e5, 3e6], &[2.4e6], opts);
    assert!(b.points.len() > 3, "{:?}", b.warnings);
}

/// The floor is for rounding alone: an error that the terms of the equation do not show,
/// here a large constant that cancels, still ends the run, with the warning.
#[test]
fn noise_that_the_floor_cannot_explain_still_stops_the_run() {
    let src = "par a=1, K=1e9\nx'=(K*K+a)-K*K-x\ndone\n";
    let opts = Options {
        bounds: (0.0, 1e4),
        ..Options::default()
    };
    let b = run(src, &[1.0, 1e9], &[1.0], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
}
