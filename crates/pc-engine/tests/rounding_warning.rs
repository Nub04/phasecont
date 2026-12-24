//! A run that ends with `step_too_small` where states or parameters are large says that the
//! absolute tolerances may be below the rounding error there (SPEC section 5).

use pc_engine::{
    Branch, CurveSetup, CycleStart, EpSetup, Evaluator, HopfStart, ModelEval, Options, StopReason,
    build, continue_cycle, continue_ep, continue_hopf_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn ep(src: &str, free_value: &[f64], u0: &[f64], opts: Options) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, free_value.to_vec(), u0.to_vec());
    continue_ep(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn names_tolerances(b: &Branch) -> bool {
    b.warnings
        .iter()
        .any(|w| w.contains("TolX = 1e-10") && w.contains("TolF = 1e-10"))
}

/// Cancellation of constants that the terms of the equation do not show: the noise of the
/// right-hand side is far above the rounding floor, at every step length.
const CANCELS: &str = "par a=1, K=1e9\nx'=(K*K+a)-K*K-x\ndone\n";

#[test]
fn a_large_branch_that_stops_names_the_tolerances() {
    let opts = Options {
        bounds: (0.0, 1e4),
        ..Options::default()
    };
    let b = ep(CANCELS, &[1.0, 1e9], &[1.0], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall);
    assert!(names_tolerances(&b), "{:?}", b.warnings);
    let n = b.warnings.iter().filter(|w| w.contains("TolX")).count();
    assert_eq!(n, 1, "{:?}", b.warnings);
}

/// The large value may be a parameter that is not free.
#[test]
fn a_large_fixed_parameter_counts() {
    let src = "par al=1, K=1e9\nx'=(K*K+al)-K*K-x\ny'=x-y\ndone\n";
    let opts = Options {
        bounds: (0.0, 1e4),
        ..Options::default()
    };
    let b = ep(src, &[1.0, 1e9], &[1.0, 1.0], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(names_tolerances(&b), "{:?}", b.warnings);
}

/// A run that stops for another reason with small values does not blame the tolerances.
#[test]
fn a_small_branch_that_stops_does_not_name_them() {
    let opts = Options {
        hmin: 0.02,
        ..Options::default()
    };
    let b = ep("par a=1\nx'=a-x\ndone\n", &[1.0], &[1.0], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall);
    assert!(
        !b.warnings.iter().any(|w| w.contains("TolX")),
        "{:?}",
        b.warnings
    );
}

/// A large branch that reaches its bound gets no warning.
#[test]
fn a_large_branch_that_ends_normally_is_silent() {
    let opts = Options {
        bounds: (1e6, 1.5e6),
        h0: 1e4,
        hmax: 1e5,
        ..Options::default()
    };
    let b = ep("par k=1e6\nx'=k-x\ndone\n", &[1e6], &[1e6], opts);
    assert_eq!(b.stop, StopReason::Bounds);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The Brusselator in units of `s`, with `a = s`: its Hopf point is at `b = 2`.
fn brusselator(s: f64, extra: &str) -> String {
    let k = 1.0 / (s * s);
    format!("par a={s}, b=2{extra}\nx'=a-(b+1)*x+{k:e}*x^2*y\ny'=b*x-{k:e}*x^2*y\ndone\n")
}

/// A two-parameter curve says it too. `K*K` hides the last digits of `a`: the numbers there are
/// 128 apart. The first `a` is the last one that rounds to `s`, so the start is exact, and the
/// smallest step along the curve moves the right-hand side by 128.
#[test]
fn a_large_hopf_curve_that_stops_names_the_tolerances() {
    let s = 1048576.0;
    let src = brusselator(s, ", K=1e9").replace("x'=a-", "x'=((K*K+a)-K*K)-");
    let mut m = model(&src);
    let setup = CurveSetup::new([1, 0], vec![s + 64.0, 2.0, 1e9], vec![s, 2.0 * s]);
    let opts = Options {
        h0: 1e4,
        hmax: s,
        max_steps: 30,
        ..Options::default()
    };
    let b = continue_hopf_curve(
        m.as_mut(),
        &setup,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap();
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(names_tolerances(&b), "{:?}", b.warnings);
}

fn not_finite(b: &Branch) -> bool {
    b.warnings
        .iter()
        .any(|w| w.contains("not a finite number (NaN or infinity) just past the last point"))
}

/// Where the right-hand side is NaN beside the last point, the tolerances are not to blame.
#[test]
fn a_large_branch_that_stops_at_a_nan_does_not_name_the_tolerances() {
    let src = "par al=0, c=1e6\nx'=al+1e-30*sqrt(c-al)-x\ndone\n";
    let opts = Options {
        bounds: (0.0, 2e6),
        h0: 1e3,
        hmax: 1e5,
        ..Options::default()
    };
    let b = ep(src, &[0.9e6, 1e6], &[0.9e6], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(!names_tolerances(&b), "{:?}", b.warnings);
    assert!(not_finite(&b), "{:?}", b.warnings);
}

/// With small values nothing is added to what the run said before.
#[test]
fn a_small_branch_that_stops_at_a_nan_gets_no_warning() {
    let src = "par al=0\nx'=al+1e-30*sqrt(1-al)-x\ndone\n";
    let opts = Options {
        bounds: (0.0, 2.0),
        ..Options::default()
    };
    let b = ep(src, &[0.5], &[0.5], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

/// A branch of cycles from the Hopf point of the Brusselator at states of 1e4, stopped by
/// `term`, which is 0 up to b = 2.0001. The equations do not use `big`: it lifts the largest
/// value past the threshold, since a Hopf start at states that large fails before the first
/// point.
fn large_cycle_branch(term: &str) -> Branch {
    let s = 1e4;
    let src = brusselator(s, ", big=1e7, K=1e9").replace("x'=a-", &format!("x'={term}+a-"));
    let mut m = model(&src);
    let start = CycleStart::Hopf(HopfStart {
        free: 1,
        params: vec![s, 2.0, 1e7, 1e9],
        u0: vec![s, 2.0 * s],
        ntst: 20,
        ncol: 4,
    });
    let opts = Options {
        h0: 100.0,
        hmax: s,
        max_steps: 30,
        bounds: (1.0, 4.0),
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

/// So does a branch of cycles. Beyond b = 2.0001 the last digits of `K*K + x` are lost,
/// which no step length avoids.
#[test]
fn a_large_cycle_branch_that_stops_names_the_tolerances() {
    let b = large_cycle_branch("heav(b-2.0001)*(((K*K+x)-K*K)-x)");
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(names_tolerances(&b), "{:?}", b.warnings);
}

#[test]
fn a_large_cycle_branch_that_stops_at_a_nan_does_not_name_them() {
    let b = large_cycle_branch("1e-30*sqrt(2.0001-b)");
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(!names_tolerances(&b), "{:?}", b.warnings);
    assert!(not_finite(&b), "{:?}", b.warnings);
}

/// A branch that ends at the edge of the domain of the model, here of `sqrt`, says that the
/// model has no value there. Where rounding stops a run, the text leaves room for such an edge.
#[test]
fn the_end_of_the_domain_is_not_put_down_to_rounding() {
    let src = "par r=1, k=1000000\nx'=r-sqrt(x)\ny'=k*(x-y)\ndone\n";
    let opts = Options {
        bounds: (-2.0, 2.0),
        direction: -1.0,
        hmax: 0.1,
        ..Options::default()
    };
    let b = ep(src, &[1.0, 1e6], &[1.0, 1.0], opts);
    assert_eq!(b.stop, StopReason::StepTooSmall, "{:?}", b.warnings);
    assert!(!names_tolerances(&b), "{:?}", b.warnings);
    assert!(not_finite(&b), "{:?}", b.warnings);

    let opts = Options {
        bounds: (0.0, 1e4),
        ..Options::default()
    };
    let b = ep(CANCELS, &[1.0, 1e9], &[1.0], opts);
    let room = "if the branch does not end at the edge of the model's domain";
    assert!(
        b.warnings.iter().any(|w| w.contains(room)),
        "{:?}",
        b.warnings
    );
}
