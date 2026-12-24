//! Next to a Hopf point both multipliers of a planar cycle are 1 to rounding, so the
//! side of 1 that one lies on is noise and no fold of cycles may be reported from it.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, start: HopfStart, opts: Options) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    continue_cycle(
        m.as_mut(),
        &CycleStart::Hopf(start),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("runs")
}

/// No warning of `b` speaks of a fold of cycles, and it has no special point.
fn no_fold(b: &Branch) {
    assert!(
        !b.warnings
            .iter()
            .any(|w| w.contains("LPC") || w.contains("fold of cycles")),
        "{:?}",
        b.warnings
    );
    assert!(b.specials.is_empty(), "{:?}", b.specials.len());
}

fn ends_at_zero_amplitude(b: &Branch) {
    assert!(
        b.warnings.iter().any(|w| w.contains("zero amplitude")),
        "{:?}",
        b.warnings
    );
}

/// The cycle of radius sqrt(b (1 - b)) from the Hopf point b = 0 to the one at b = 1.
#[test]
fn a_bubble_that_ends_at_a_second_hopf_point_has_no_fold() {
    let start = HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![0.0, 0.0],
        ntst: 20,
        ncol: 4,
    };
    let opts = Options {
        bounds: (-1.0, 2.0),
        max_steps: 200,
        hmax: 0.2,
        ..Options::default()
    };
    let src = "par b=0\nx'=b*(1-b)*x-y-x*(x*x+y*y)\ny'=x+b*(1-b)*y-y*(x*x+y*y)\ndone\n";
    let b = run(src, start, opts);
    no_fold(&b);
    ends_at_zero_amplitude(&b);
    let end = b.points.last().expect("points").alpha;
    assert!((end - 1.0).abs() < 1e-9, "{end}");
}

/// The bubble of the Selkov model, on meshes and steps that gave up to seven warnings
/// about a fold near the second Hopf point.
#[test]
fn the_selkov_bubble_has_no_fold() {
    let src = "par a=0.1, b=0.3\nx'=-x+a*y+x^2*y\ny'=b-a*y-x^2*y\ndone\n";
    for (ntst, hmax) in [(10, 0.2), (20, 0.1), (40, 0.2)] {
        let start = HopfStart {
            free: 1,
            params: vec![0.1, 0.41999190736253605],
            u0: vec![0.41999190736253605, 1.5195449958375524],
            ntst,
            ncol: 4,
        };
        let opts = Options {
            bounds: (0.0, 2.0),
            max_steps: 300,
            hmax,
            ..Options::default()
        };
        let b = run(src, start, opts);
        no_fold(&b);
        ends_at_zero_amplitude(&b);
    }
}

/// The Brusselator with both states times 1000: at the first points the multipliers are
/// within 2e-9 of 1.
#[test]
fn a_start_with_large_states_has_no_fold() {
    let src = "par a=1, b=3, s=1000\nx'=s*a-(b+1)*x+x^2*y/s^2\ny'=b*x-x^2*y/s^2\ndone\n";
    let start = HopfStart {
        free: 1,
        params: vec![1.0, 2.0, 1000.0],
        u0: vec![1000.0, 2000.0],
        ntst: 20,
        ncol: 4,
    };
    let opts = Options {
        bounds: (1.0, 3.0),
        max_steps: 30,
        ..Options::default()
    };
    no_fold(&run(src, start, opts));
}

/// A weakly attracting cycle: both multipliers are within 1.5e-8 of 1 on the whole branch,
/// and they are still known. The radius r with k al = r^4 - r^2 has a fold at
/// al = -1 / (4 k); with k = 1e6 the parameter is flat to rounding there.
#[test]
fn a_weakly_attracting_cycle_keeps_its_fold() {
    for (e, unit) in [(1e-8, 1.0), (1e-8, 1e3), (1e-7, 1.0)] {
        let r2 = format!("((x^2+y^2)/{unit}^2)");
        let pull = format!("{e}*(1e6*al+{r2}-{r2}^2)");
        let src = format!("par al=0\nx'=-y+x*{pull}\ny'=x+y*{pull}\ndone\n");
        let start = HopfStart {
            free: 0,
            params: vec![0.0],
            u0: vec![0.0, 0.0],
            ntst: 20,
            ncol: 4,
        };
        let opts = Options {
            bounds: (-5e-7, 5e-7),
            h0: 0.01 * unit,
            hmax: 0.05 * unit,
            max_steps: 200,
            ..Options::default()
        };
        let b = run(&src, start, opts);
        let folds: Vec<f64> = b
            .specials
            .iter()
            .filter(|s| s.label == "LPC")
            .map(|s| s.point.alpha)
            .collect();
        assert_eq!(folds.len(), 1, "e = {e}: {:?}", b.warnings);
        assert!((folds[0] / -2.5e-7 - 1.0).abs() < 1e-5, "{}", folds[0]);
    }
}
