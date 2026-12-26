//! The multipliers of a cycle do not depend on the units of the states (SPEC §7): the Lorenz
//! system from its Hopf point with x in units of 1e-6, so that the matrices of the intervals
//! have entries six orders of magnitude apart.

use pc_engine::{CycleStart, Evaluator, HopfStart, Options, Point, build, continue_cycle};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// The end of the cycle branch, on the lower bound of rho.
const END: f64 = 17.229_717_831_178_135;

/// The multiplier of the cycle at `END` beside the trivial one, from the product of the
/// interval matrices in 128-bit arithmetic.
const MU_AT_END: f64 = 18.446_793_85;

/// The last point of the branch of x = unit X, with the states of `extra` added.
fn end(unit: f64, extra: &str) -> Point {
    let src = format!(
        "par rho=28.872460988824471\nx'={unit:e}*(10.412112080428935*(y-x/{unit:e}))\n\
         y'=x/{unit:e}*(rho-z)-y\nz'=x/{unit:e}*y-3.3627048565615878*z\n{extra}done\n"
    );
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let q = 9.681_263_343_770_969;
    let mut u0 = vec![q * unit, q, 27.872_460_988_824_47];
    u0.resize(3 + extra.lines().count(), q);
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![28.872_460_988_824_47],
        u0,
        ntst: 30,
        ncol: 4,
    });
    let opts = Options {
        bounds: (END, 31.872_460_988_824_47),
        // The arclength holds the states in their units.
        h0: 0.01 * unit.max(1.0),
        hmax: unit.max(1.0),
        max_steps: 80,
        ..Options::default()
    };
    let b = continue_cycle(
        m.as_mut(),
        &start,
        &opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .expect("the start is found");
    let p = b.points.last().expect("a point").clone();
    assert!((p.alpha - END).abs() < 1e-9, "rho = {}", p.alpha);
    p
}

/// Whether the multipliers of `p` hold 1 and `MU_AT_END`.
fn right(p: &Point) -> bool {
    let has = |value: f64, off: f64| {
        p.eigenvalues
            .iter()
            .any(|m| (m.0 - value).hypot(m.1) <= off)
    };
    has(1.0, 1e-6) && has(MU_AT_END, 1e-5)
}

#[test]
fn a_state_in_small_units_leaves_the_multipliers() {
    for unit in [1.0, 1e-6, 1e6] {
        let p = end(unit, "");
        assert!(right(&p), "unit {unit:e}: {:?}", p.eigenvalues);
    }
}

/// The same beside a state with the multiplier exp(30 T) = 6e19, which the monodromy matrix
/// cannot hold beside the others, so they come from the intervals.
#[test]
fn a_state_in_small_units_leaves_the_multipliers_beside_a_large_one() {
    for unit in [1.0, 1e-6, 1e6] {
        let p = end(unit, &format!("w'=30*(w-x/{unit:e})\n"));
        assert!(right(&p), "unit {unit:e}: {:?}", p.eigenvalues);
        assert!(
            p.eigenvalues.iter().any(|m| m.0 > 1e19),
            "unit {unit:e}: {:?}",
            p.eigenvalues
        );
    }
}
