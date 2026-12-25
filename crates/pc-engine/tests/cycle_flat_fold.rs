//! A fold of cycles of a planar model where the parameter is flat to rounding: the tangent
//! test cannot place it, the determinant of the monodromy matrix can.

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

/// The canard of the FitzHugh-Nagumo model on 40 intervals. The fold at the end of the flat
/// part is at alpha = 0.3241785225 on 200 intervals, where the tangent test finds it, with
/// the coefficient 1.129845. A point placed from the multiplier gets no coefficient: on this
/// mesh the normal form there was -1.23, wrong in size and in sign.
#[test]
fn a_fold_on_the_flat_part_of_a_canard_is_located() {
    let src = "par i=0.331281, a=0.7, b=0.8, tau=12.5\nv'=v-v^3/3-w+i\nw'=(v+a-b*w)/tau\ndone\n";
    let start = HopfStart {
        free: 0,
        params: vec![0.33128133745474575, 0.7, 0.8, 12.5],
        u0: vec![-0.9674709297958259, -0.3343386622447825],
        ntst: 40,
        ncol: 4,
    };
    let opts = Options {
        bounds: (0.0, 2.0),
        max_steps: 480,
        hmax: 0.1,
        ..Options::default()
    };
    let b = run(src, start, opts);
    assert!(
        !b.warnings.iter().any(|w| w.contains("fold of cycles")),
        "{:?}",
        b.warnings
    );
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    assert_eq!(folds.len(), 1, "{:?}", b.warnings);
    let fold = folds[0];
    assert!(
        (fold.point.alpha - 0.3241785225).abs() < 1e-7,
        "{}",
        fold.point.alpha
    );
    assert_eq!(fold.extras.coefficient, None, "{:?}", b.warnings);
    assert_eq!(fold.extras.normalization, None);
    assert!(
        b.warnings
            .iter()
            .any(|w| w.starts_with("LPC point at alpha = 0.324")
                && w.contains("no normal form coefficient")
                && w.contains("run with NTST 80 or more")),
        "{:?}",
        b.warnings
    );
    // The fold is where the multiplier that is not 1 passes 1.
    let off = fold
        .point
        .eigenvalues
        .iter()
        .map(|m| (m.0 - 1.0).hypot(m.1))
        .fold(0.0, f64::max);
    assert!(off < 1e-3, "{:?}", fold.point.eigenvalues);
    // Specials stay in the order of the branch.
    assert!(b.specials.windows(2).all(|w| w[0].index <= w[1].index));
}

/// A reversible center: every orbit at mu = 0 is periodic, so the branch is vertical and
/// has no fold. D = 1 there, and on a mesh what is computed for D - 1 passes 0 by the error
/// of the discretization. No LPC point may come from that.
#[test]
fn the_error_of_the_mesh_around_one_places_no_fold() {
    let src = "par mu=-0.3\nx'=y\ny'=-x+x*y+mu*y\ndone\n";
    for (ntst, ncol) in [(10, 4), (40, 4)] {
        let start = HopfStart {
            free: 0,
            params: vec![0.0],
            u0: vec![0.0, 0.0],
            ntst,
            ncol,
        };
        let opts = Options {
            bounds: (-1.0, 1.0),
            max_steps: 100,
            hmax: 0.1,
            ..Options::default()
        };
        let b = run(src, start, opts);
        assert!(b.specials.is_empty(), "{ntst}: {:?}", b.specials.len());
    }
}
