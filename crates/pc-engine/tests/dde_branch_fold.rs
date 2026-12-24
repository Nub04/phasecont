//! A fold of delay equilibria at which two characteristic roots are zero (SPEC section 8e).

use pc_engine::{
    DdeBranch, EpSetup, Evaluator, Options, RootOptions, build_dde, dde_continue_equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// One run along the parameter `a` of `x' = a + x - delay(x,1)^power` from `x0`.
fn run(power: u32, a: f64, x0: f64, direction: f64, hmax: f64) -> DdeBranch {
    let src = format!("par a={a}\nx'=a+x-delay(x,1)^{power}\ndone\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
    let setup = EpSetup::new(0, vec![a], vec![x0]);
    let ro = RootOptions {
        n: 20,
        re_min: -1.0,
    };
    let opts = Options {
        hmax,
        bounds: (-1.5, 1.5),
        max_steps: 2000,
        direction,
        ..Options::default()
    };
    dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false)).expect("branch")
}

fn labels(b: &DdeBranch) -> Vec<&'static str> {
    b.specials.iter().map(|s| s.label).collect()
}

// At a fold of x' = a + x - x(t - 1)^p the characteristic function is l - 1 + e^(-l), which is
// l^2 / 2 near zero: two roots are zero and none crosses the axis at a positive frequency.
#[test]
fn a_fold_with_a_double_zero_root_has_no_hopf_point() {
    for hmax in [0.1, 0.03, 0.01] {
        let b = run(2, 0.0, 1.0, -1.0, hmax);
        assert_eq!(labels(&b), ["LP"], "square, hmax {hmax}: {:?}", b.warnings);
        assert!((b.specials[0].alpha + 0.25).abs() < 1e-8);
        let said = b.warnings.iter().filter(|w| w.contains("zero root"));
        assert_eq!(said.count(), 1, "hmax {hmax}: {:?}", b.warnings);

        let b = run(3, -1.0, -1.3247, 1.0, hmax);
        assert_eq!(
            labels(&b),
            ["LP", "LP"],
            "cube, hmax {hmax}: {:?}",
            b.warnings
        );
        let fold = 2.0 / (3.0 * 3.0_f64.sqrt());
        assert!((b.specials[0].alpha - fold).abs() < 1e-8);
        assert!((b.specials[1].alpha + fold).abs() < 1e-8);
    }
}
