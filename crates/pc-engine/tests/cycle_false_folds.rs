//! LPC points that a coarse mesh makes on a canard. At a fold of cycles of a planar model the
//! multiplier that is not 1 passes 1, so a sign change of the test where that multiplier
//! stays far from 1 on the same side comes from the mesh.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, start: HopfStart, bounds: (f64, f64), hmax: f64, max_steps: usize) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let opts = Options {
        bounds,
        max_steps,
        hmax,
        ..Options::default()
    };
    continue_cycle(
        m.as_mut(),
        &CycleStart::Hopf(start),
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("runs")
}

/// The van der Pol canard with a supercritical Hopf point has no fold of cycles: its cycles
/// are stable all along. On 40 intervals LPC points were listed where the multiplier that
/// passes 1 at a fold was below 1e-100.
#[test]
fn a_canard_without_a_fold_gets_no_lpc() {
    let src = "par a=1.2, eps=0.01\nx'=(y-(x^3/3-x))/eps\ny'=a-x\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![1.0, 0.01],
        u0: vec![1.0, -2.0 / 3.0],
        ntst: 40,
        ncol: 4,
    };
    let b = run(src, start, (0.0, 1.2), 0.1, 200);
    let folds = b.specials.iter().filter(|s| s.label == "LPC").count();
    assert_eq!(folds, 0, "{:?}", b.warnings);
    let said = b
        .warnings
        .iter()
        .filter(|w| w.starts_with("no LPC point is placed where"));
    assert_eq!(said.count(), 1, "{:?}", b.warnings);
}

/// Next to a homoclinic orbit the parameter stands still and changes its direction by
/// rounding, up to 3e-8 here, while the period grows. The mesh is fine enough and there is no
/// fold, so there is nothing to say.
#[test]
fn a_parameter_that_stands_still_beside_a_homoclinic_orbit_gets_no_fold_warning() {
    let src = "par b=0.5, mu=1\nx'=y\ny'=-mu+x^2+(b+x)*y\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![1.0, 1.0],
        u0: vec![-1.0, 0.0],
        ntst: 30,
        ncol: 4,
    };
    let b = run(src, start, (0.0, 2.0), 0.5, 400);
    let alphas: Vec<f64> = b.points.iter().map(|p| p.alpha).collect();
    let back = alphas
        .windows(3)
        .filter(|w| (w[1] - w[0]) * (w[2] - w[1]) < 0.0);
    assert!(
        back.count() > 0,
        "the parameter never changes its direction"
    );
    assert!(b.specials.iter().all(|s| s.label != "LPC"));
    assert!(
        b.warnings
            .iter()
            .all(|w| !w.contains("no LPC point is placed")),
        "{:?}",
        b.warnings
    );
}

/// The fold of the FitzHugh-Nagumo canard in its usual time on 20 intervals: the multiplier
/// is 0.32 and 0.20 at the two ends of the step, too near 1 to drop the point. It stays,
/// and the warning says that it may be false. On this mesh the last bits of the math library
/// decide whether the test changes sign there at all. On Windows on ARM it does not, and a
/// warning on the count of multipliers says that a point may be missing.
#[test]
fn a_fold_whose_multiplier_is_not_far_from_one_stays_with_a_warning() {
    let src = "par i=0.331281, a=0.7, b=0.8, tau=12.5\nv'=v-v^3/3-w+i\nw'=(v+a-b*w)/tau\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![0.3312813374547458, 0.7, 0.8, 12.5],
        u0: vec![-0.967470929795828, -0.3343386622447825],
        ntst: 20,
        ncol: 4,
    };
    let b = run(src, start, (0.0, 2.0), 0.1, 480);
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    let said = |start: &str, part: &str| {
        let mut all = b.warnings.iter();
        all.any(|w| w.starts_with(start) && w.contains(part))
    };
    if let [fold] = folds[..] {
        assert!((fold.point.alpha - 0.324168).abs() < 1e-5);
        assert!(
            said(
                "LPC point at alpha = 0.324",
                "this LPC point may itself be false"
            ),
            "{:?}",
            b.warnings
        );
    } else {
        let arm = cfg!(all(windows, target_arch = "aarch64"));
        assert!(arm && folds.is_empty(), "{:?}", b.warnings);
        assert!(
            said("the number of multipliers outside", "one may be missing"),
            "{:?}",
            b.warnings
        );
    }
    assert!(said("at ", "the mesh is too coarse"), "{:?}", b.warnings);
}

/// The Lotka-Volterra center at mu = 0: every orbit around it is closed, so the branch is
/// vertical and has no fold. On 20 intervals an LPC point is listed at mu = 3e-9.
#[test]
fn an_lpc_on_a_vertical_branch_says_that_it_is_vertical() {
    let src = "par mu=-0.3\nx'=x*(1-y+mu*(1-x))\ny'=y*(x-1)\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![1.0, 1.0],
        ntst: 20,
        ncol: 4,
    };
    let b = run(src, start, (-1.0, 1.0), 0.5, 30);
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    assert_eq!(folds.len(), 1, "{:?}", b.warnings);
    assert!(folds[0].point.alpha.abs() < 1e-7);
    assert!(
        b.warnings
            .iter()
            .any(|w| w.starts_with("LPC point at alpha = ") && w.contains("vertical")),
        "{:?}",
        b.warnings
    );
}

/// The fold of the Bautin form r' = r (mu + r^2 - r^4) at mu = -1/4, with mu = 1e8 p. In this
/// unit the parameter moves by 2.5e-9 up to the fold. The multiplier leaves 1 on the way,
/// which it does not on a family of closed orbits, so the branch is not vertical there.
#[test]
fn a_fold_in_a_parameter_of_a_small_unit_is_not_called_vertical() {
    let src = "par p=0\nmu=100000000*p\nr2=x*x+y*y\ng=mu+r2-r2*r2\nx'=x*g-y\ny'=y*g+x\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![0.0, 0.0],
        ntst: 40,
        ncol: 4,
    };
    let b = run(src, start, (-6e-8, 1e-8), 0.2, 60);
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    assert_eq!(folds.len(), 1, "{:?}", b.warnings);
    assert!((folds[0].point.alpha + 2.5e-9).abs() < 1e-11);
    assert!(
        !b.warnings.iter().any(|w| w.contains("vertical")),
        "{:?}",
        b.warnings
    );
}
