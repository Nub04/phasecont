//! A fold of cycles at which all orbits have the same period has no coefficient `b`.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

/// The cycles of radius r with r^4 - r^2 = al / 1000, turning at 1.3 + t r^2: a fold at
/// al = -250, where b = -(1.3 + t / 2) / t (SPEC 8a, test 1). The model holds y times
/// `unit`, as a state in another unit.
fn run(t: f64, unit: f64) -> Branch {
    let y = format!("(y/{unit})");
    let r2 = format!("(x^2+{y}^2)");
    let turn = format!("(w+{t}*{r2})");
    let src = format!(
        "par al=0, w=1.3\n\
         x'=(al/1000)*x-{turn}*{y}+x*{r2}-x*{r2}^2\n\
         y'={unit}*({turn}*x+(al/1000)*{y}+{y}*{r2}-{y}*{r2}^2)\ndone\n"
    );
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0, 1.3],
        u0: vec![0.0, 0.0],
        ntst: 25,
        ncol: 4,
    });
    let opts = Options {
        bounds: (-600.0, 300.0),
        hmax: 50.0 * unit.max(1.0),
        max_steps: 400,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("runs")
}

fn fold(b: &Branch) -> Option<f64> {
    let lpc = b.specials.iter().find(|s| s.label == "LPC").expect("LPC");
    assert!(
        (lpc.point.alpha + 250.0).abs() < 1e-3,
        "{}",
        lpc.point.alpha
    );
    lpc.extras.coefficient
}

#[test]
fn an_isochronous_fold_has_no_coefficient_and_says_so() {
    let b = run(0.0, 1.0);
    assert_eq!(fold(&b), None, "{:?}", b.warnings);
    assert!(
        b.warnings
            .iter()
            .any(|w| w.contains("no normal form coefficient") && w.contains("same period")),
        "{:?}",
        b.warnings
    );
}

/// A large coefficient is not refused: the period changes only slowly with the radius.
#[test]
fn a_nearly_isochronous_fold_keeps_its_coefficient() {
    for t in [1.0, 1e-3, 1e-6] {
        let b = fold(&run(t, 1.0)).expect("a coefficient");
        let exact = -(1.3 + t / 2.0) / t;
        assert!(((b - exact) / exact).abs() < 1e-6, "t = {t}: {b} {exact}");
    }
}

/// Nearer to a family with one period the adjoint is less accurate, but the coefficient
/// still has its leading digits and is kept.
#[test]
fn a_fold_very_near_one_period_keeps_its_leading_digits() {
    let t = 2e-12;
    let b = fold(&run(t, 1.0)).expect("a coefficient");
    let exact = -(1.3 + t / 2.0) / t;
    assert!(((b - exact) / exact).abs() < 0.1, "{b} {exact}");
}

/// The unit of one state does not decide which fold has a coefficient.
#[test]
fn the_unit_of_a_state_does_not_change_the_answer() {
    for unit in [0.3, 2.5, 5.0] {
        let b = run(0.0, unit);
        assert_eq!(fold(&b), None, "unit = {unit}: {:?}", b.warnings);
        let t = 1e-6;
        let b = fold(&run(t, unit)).expect("a coefficient");
        let exact = -(1.3 + t / 2.0) / t;
        assert!(
            ((b - exact) / exact).abs() < 1e-6,
            "unit = {unit}: {b} {exact}"
        );
    }
}
