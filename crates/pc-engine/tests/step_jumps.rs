//! A step stays on its branch (SPEC section 5): a corrected point that is far from the
//! predictor, an alpha that moves against the tangent and a branch point that is none all
//! halve the step.

use pc_engine::{Branch, EpSetup, Evaluator, Options, StopReason, build, continue_ep};
use pc_ir::hostmath::powf;
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, params: &[f64], u0: &[f64], opts: Options) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, params.to_vec(), u0.to_vec());
    let cancel = AtomicBool::new(false);
    continue_ep(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

fn bounds(lo: f64, hi: f64) -> Options {
    Options {
        bounds: (lo, hi),
        ..Options::default()
    }
}

fn labels(b: &Branch) -> Vec<(&str, f64)> {
    b.specials
        .iter()
        .map(|s| (s.label.as_str(), s.point.alpha))
        .collect()
}

/// The longest distance between two neighbors in (u, alpha), in units of the step length.
fn longest(b: &Branch) -> f64 {
    b.points
        .windows(2)
        .map(|w| {
            let d2 = w[1]
                .u
                .iter()
                .zip(&w[0].u)
                .map(|(a, b)| (a - b) * (a - b))
                .sum::<f64>()
                + (w[1].alpha - w[0].alpha).powi(2);
            d2.sqrt() / w[1].h.abs()
        })
        .fold(0.0, f64::max)
}

/// The root of d + a x - x^3 next to `x`.
fn root(d: f64, a: f64, mut x: f64) -> f64 {
    for _ in 0..60 {
        x -= (d + a * x - x * x * x) / (a - 3.0 * x * x);
    }
    x
}

const IMPERFECT: &str = "par a=-1, d=1e-3\nx'=d+a*x-x^3\ndone\n";

/// Neither piece of the imperfect pitchfork has a branch point, and a run stays on the
/// piece that it starts on.
#[test]
fn an_imperfect_pitchfork_keeps_its_branch() {
    for d in [1e-2, 1e-3, 1e-4, 1e-6, -1e-3, -1e-6] {
        // The connected piece, from a = -1 to a = 1.
        let x0 = root(d, -1.0, d);
        let b = run(IMPERFECT, &[-1.0, d], &[x0], bounds(-1.5, 1.0));

        let want = root(d, 1.0, d.signum());
        let last = b.points.last().unwrap();
        assert_eq!(b.stop, StopReason::Bounds, "d {d}: {:?}", b.warnings);
        assert!(
            (last.u[0] - want).abs() < 1e-8,
            "d {d}: {} {want}",
            last.u[0]
        );
        assert!(labels(&b).is_empty(), "d {d}: {:?}", labels(&b));
        // The other piece: from the far root down to its fold and back on the middle one.
        let x1 = root(d, 1.0, -d.signum());
        let opts = Options {
            direction: -1.0,
            ..bounds(-1.5, 1.0)
        };
        let b = run(IMPERFECT, &[1.0, d], &[x1], opts);
        let want = root(d, 1.0, -d);
        let last = b.points.last().unwrap();
        assert!(
            (last.u[0] - want).abs() < 1e-8,
            "d {d}: {} {want}",
            last.u[0]
        );
        let l = labels(&b);
        assert!(l.len() == 1 && l[0].0 == "LP", "d {d}: {l:?}");
        let fold = 3.0 * powf(d.abs() / 2.0, 2.0 / 3.0);
        assert!((l[0].1 - fold).abs() < 1e-8, "d {d}: {l:?} {fold}");
    }
}

/// With a slightly broken symmetry the toggle switch has no branch point, and the run
/// ends on the node that it started on.
#[test]
fn a_broken_toggle_switch_keeps_its_node() {
    const SRC: &str = "par a=1, e=1e-4\nu'=a*(1+e)/(1+v^2)-u\nv'=a/(1+u^2)-v\ndone\n";
    for e in [1e-3, 1e-4, 1e-5] {
        let b = run(SRC, &[1.0, e], &[0.68, 0.68], bounds(0.5, 4.0));
        let last = b.points.last().unwrap();
        assert_eq!(b.stop, StopReason::Bounds, "e {e}: {:?}", b.warnings);
        assert!(last.u[0] > 3.7 && last.u[1] < 0.28, "e {e}: {:?}", last.u);
        assert!(labels(&b).is_empty(), "e {e}: {:?}", labels(&b));
    }
}

/// The branch points that exist stay, refined, and the run goes through them.
#[test]
fn true_branch_points_stay() {
    for (src, params, u0, lo, hi, at) in [
        (
            "par a=-0.5\nx'=a*x-x^3\ndone\n",
            vec![-0.5],
            vec![0.0],
            -0.5,
            0.5,
            0.0,
        ),
        (
            "par a=-0.5\nx'=a*x-x^2\ndone\n",
            vec![-0.5],
            vec![0.0],
            -0.5,
            0.5,
            0.0,
        ),
        (
            "par a=0.5\nx'=(a-1)*(x-1000)-(x-1000)^3\ndone\n",
            vec![0.5],
            vec![1000.0],
            0.5,
            1.5,
            1.0,
        ),
        (
            "par a=1, e=0\nu'=a*(1+e)/(1+v^2)-u\nv'=a/(1+u^2)-v\ndone\n",
            vec![1.0, 0.0],
            vec![0.68, 0.68],
            0.5,
            4.0,
            2.0,
        ),
    ] {
        let b = run(src, &params, &u0, bounds(lo, hi));
        let bp: Vec<_> = b.specials.iter().filter(|s| s.label == "BP").collect();
        assert_eq!(bp.len(), 1, "{src}: {:?} {:?}", labels(&b), b.warnings);
        assert!(bp[0].extras.refined, "{src}: {:?}", b.warnings);
        assert!(
            (bp[0].point.alpha - at).abs() < 1e-8,
            "{src}: {}",
            bp[0].point.alpha
        );
        assert_eq!(b.stop, StopReason::Bounds, "{src}: {:?}", b.warnings);
        assert!(b.warnings.is_empty(), "{src}: {:?}", b.warnings);
    }
}

/// `x' = b + 1.2 x - x^3` with x scaled by 0.003 has two folds that one step of the
/// default length can pass.
#[test]
fn a_narrow_s_curve_keeps_both_folds() {
    const SRC: &str = "par b=-1.5, a=1.2\nx'=0.003*b+a*x-x^3/(0.003*0.003)\ndone\n";
    let b = run(
        SRC,
        &[-1.5, 1.2],
        &[-0.004459006661692398],
        bounds(-1.5, 1.5),
    );
    two_folds(&b, 2.0 * powf(0.4, 1.5), 1e-8);
}

/// Close to a cusp the two folds lie within one step.
#[test]
fn a_cusp_keeps_both_folds() {
    const SRC: &str = "par b=-1.5, a=0.003\nx'=b+a*x-x^3\ndone\n";
    let b = run(
        SRC,
        &[-1.5, 0.003],
        &[-1.1455878228486103],
        bounds(-1.5, 1.5),
    );
    two_folds(&b, 2.0 * powf(0.001, 1.5), 1e-10);
}

/// Two folds at alpha = +-at, in the order of a run that goes up, and no other point.
fn two_folds(b: &Branch, at: f64, tol: f64) {
    let l = labels(b);
    assert!(
        l.len() == 2 && l.iter().all(|s| s.0 == "LP"),
        "{l:?} {:?}",
        b.warnings
    );
    assert!(
        (l[0].1 - at).abs() < tol && (l[1].1 + at).abs() < tol,
        "{l:?} {at}"
    );
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
}

/// The equilibria of `x' = a - sqrt(x^2 + 1e-6)` turn at a = 0.001 and go on at
/// x = -sqrt(a^2 - 1e-6). No step may pass a long way along the other side.
#[test]
fn a_sharp_fold_takes_no_long_step() {
    const SRC: &str = "par a=1\nx'=a-sqrt(x*x+1e-6)\ndone\n";
    for hi in [1.0, 2.0, 1e9] {
        let opts = Options {
            direction: -1.0,
            max_steps: 200,
            ..bounds(-1.0, hi)
        };
        let b = run(SRC, &[1.0], &[1.0], opts);
        assert!(longest(&b) < 1.5, "hi {hi}: {} h", longest(&b));
        let l = labels(&b);
        assert!(
            l.len() == 1 && l[0].0 == "LP",
            "hi {hi}: {l:?} {:?}",
            b.stop
        );
        assert!((l[0].1 - 0.001).abs() < 1e-8, "hi {hi}: {l:?}");
        let last = b.points.last().unwrap();
        let want = -(last.alpha * last.alpha - 1e-6).sqrt();
        assert!(
            (last.u[0] - want).abs() < 1e-8,
            "hi {hi}: {} {want}",
            last.u[0]
        );
        if hi < 1e8 {
            assert_eq!(b.stop, StopReason::Bounds, "hi {hi}: {:?}", b.warnings);
            assert!((last.alpha - hi).abs() < 1e-10, "hi {hi}: {}", last.alpha);
        }
    }
}

/// A right-hand side that jumps has no step short enough. The run goes past the jump with
/// a warning instead of ending there.
#[test]
fn a_jump_in_the_model_is_passed_with_a_warning() {
    let b = run(
        "par a=-1\nx'=a-x+2*heav(x)\ndone\n",
        &[-1.0],
        &[-1.0],
        bounds(-1.0, 1.0),
    );
    assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("may have changed branch")),
        "{:?}",
        b.warnings
    );
}
