//! The coefficient of a fold of cycles of a planar model on a coarse mesh. The multiplier
//! that passes 1 at a fold is computed there anyway, so it says how far the coefficient can
//! be trusted.

use pc_engine::{
    Branch, CycleStart, Evaluator, HopfStart, ModelEval, Options, build, continue_cycle,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn run(src: &str, params: &[f64], u0: [f64; 2], max_steps: usize, ntst: usize) -> Branch {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m: Box<dyn ModelEval> = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = HopfStart {
        free: 0,
        params: params.to_vec(),
        u0: u0.to_vec(),
        ntst,
        ncol: 4,
    };
    let opts = Options {
        bounds: (params[0] - 0.4, params[0] + 1.6),
        max_steps,
        hmax: 0.1,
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

/// FitzHugh-Nagumo in its fast time. On 40 intervals the coefficients of the two folds were
/// -3989 and -1070 where 200 intervals give 1129.8, and the multiplier that is 1 at a fold
/// was 0.35 and 5e-9 there.
#[test]
fn a_fold_whose_multiplier_is_far_from_one_gets_no_coefficient() {
    let src = "par i=0.331281, a=0.7, b=0.8, tau=12.5\nv'=1000*(v-v^3/3-w+i)\n\
               w'=1000*(v+a-b*w)/tau\ndone\n";
    let b = run(
        src,
        &[0.3312813374547458, 0.7, 0.8, 12.5],
        [-0.967470929795828, -0.3343386622447825],
        150,
        40,
    );
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    assert_eq!(folds.len(), 2, "{:?}", b.warnings);
    for fold in folds {
        assert_eq!(fold.extras.coefficient, None, "{:?}", b.warnings);
        assert_eq!(fold.extras.normalization, None);
    }
    let said = b
        .warnings
        .iter()
        .filter(|w| {
            w.starts_with("LPC point at alpha = ")
                && w.contains("no normal form coefficient")
                && w.contains("increase NTST or NCOL")
        })
        .count();
    assert_eq!(said, 2, "{:?}", b.warnings);
}

/// The same model with tau = 5, where 40 intervals give both coefficients to 5 digits.
#[test]
fn a_fold_whose_multiplier_is_one_keeps_its_coefficient() {
    let src = "par i=0.389247, a=0.7, b=0.8, tau=5\nv'=v-v^3/3-w+i\nw'=(v+a-b*w)/tau\ndone\n";
    let b = run(
        src,
        &[0.3892469763346809, 0.7, 0.8, 5.0],
        [-0.916515138991168, -0.27064392373896],
        400,
        40,
    );
    let folds: Vec<_> = b.specials.iter().filter(|s| s.label == "LPC").collect();
    assert_eq!(folds.len(), 2, "{:?}", b.warnings);
    for fold in folds {
        let c = fold.extras.coefficient.expect("a coefficient");
        assert!((c - 0.594037).abs() < 1e-4, "{c}");
    }
}

/// The same model with its parameter counted from -100000, where the last place of the
/// parameter is 1.5e-11. On 80 intervals the mesh is not what is wrong, so the warning names
/// the parameter too.
#[test]
fn a_parameter_far_from_zero_is_named_beside_the_mesh() {
    let src = "par p=0, a=0.7, b=0.8, tau=12.5\nv'=v-v^3/3-w+(p-100000)\n\
               w'=(v+a-b*w)/tau\ndone\n";
    let b = run(
        src,
        &[100000.33128133746, 0.7, 0.8, 12.5],
        [-0.967470929795828, -0.3343386622447825],
        480,
        80,
    );
    let said = b
        .warnings
        .iter()
        .filter(|w| w.contains("no normal form coefficient"))
        .collect::<Vec<_>>();
    assert_eq!(said.len(), 1, "{:?}", b.warnings);
    assert!(said[0].contains("a parameter far from 0"), "{}", said[0]);
}
