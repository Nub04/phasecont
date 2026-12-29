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

/// Why the switch to the intervals does not look at the entries in balanced units: on this
/// Hindmarsh-Rose branch, with x in units of 1e6, the balanced entries of the monodromy
/// matrix are small, but its product is lost on the way, and the trivial multiplier of the
/// product is off by up to 1. The values from the intervals keep it, which this run gets
/// because the unit lifts an entry over 2^26.
/// The multipliers of the intervals are off by the error of the mesh alone, and where that
/// lands depends on the last bits of the math library, which move the points of the branch:
/// on 100 intervals the worst distance from 1 went from 0.006 to 0.040 over 8 runs whose
/// starts were a few units in the last place and first steps a few parts in 1000 apart. The
/// run is on 150, where it stayed below 0.006 in 24 such
/// runs, and the product alone lost the multipliers of 25 points or more.
#[test]
fn a_product_that_is_lost_on_the_way_comes_from_the_intervals() {
    let src = "par I=1.3120278739074616\n\
               x'=1e6*(y-(x/1e6)^3+3*(x/1e6)^2-z+I)\ny'=1-5*(x/1e6)^2-y\n\
               z'=0.0033594801890484*(4*(x/1e6+1.6)-z)\ndone\n";
    let mut map = SourceMap::new();
    let top = map.add("hr.ode", src.to_string());
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![1.312_027_873_907_461_6],
        u0: vec![
            -1_318_175.315_768_541_3,
            -7.687_930_815_507_469,
            1.127_298_736_925_834_7,
        ],
        ntst: 150,
        ncol: 4,
    });
    let opts = Options {
        h0: 1e4,
        hmax: 1e5,
        bounds: (1.112_027_873_907_461_6, 1.949_906_750_712_602_4),
        max_steps: 60,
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
    assert!(b.points.len() > 40, "{}", b.points.len());
    for (i, p) in b.points.iter().enumerate() {
        let off = |m: &(f64, f64)| (m.0 - 1.0).hypot(m.1);
        let trivial = p.eigenvalues.iter().map(off).fold(f64::INFINITY, f64::min);
        assert!(
            !p.eigenvalues.is_empty() && trivial < 0.02,
            "point {i}: {:?}",
            p.eigenvalues
        );
    }
}

/// A forced oscillator beside the Hopf normal form that drives it, with u in units of 1e-6.
/// Its monodromy matrix is block triangular, so the multipliers are known from Liouville's
/// formula: 1 and exp(-2 al T) for the normal form, and two with the product exp(-d T) for
/// the oscillator with damping d. The entries stay below 2^26, so the values are those of
/// the product, which only holds them in units that belong to the matrix.
#[test]
fn the_units_of_a_state_leave_the_multipliers_of_the_product() {
    const D: f64 = 0.104_746_191_108_813_75;
    let src = format!(
        "par al=0\n\
         u'=1e-6*(al*(u/1e-6)-1.7918105275782958*v-(u/1e-6)*((u/1e-6)^2+v^2))\n\
         v'=1.7918105275782958*(u/1e-6)+al*v-v*((u/1e-6)^2+v^2)\n\
         x'=y\ny'=-{D}*y-x-x^3+1.9861365864826925*(u/1e-6)\ndone\n"
    );
    let mut map = SourceMap::new();
    let top = map.add("forced.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![0.0; 4],
        ntst: 100,
        ncol: 4,
    });
    let opts = Options {
        hmax: 0.4,
        bounds: (-1.0, 3.165_045_505_749_493_5),
        max_steps: 40,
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
    assert!(b.points.len() > 20, "{}", b.points.len());
    for (i, p) in b.points.iter().enumerate() {
        let period = p.u[p.u.len() - 1];
        let has = |value: f64| {
            let near = |m: &(f64, f64)| (m.0 - value).hypot(m.1) < 1e-4;
            p.eigenvalues.iter().any(near)
        };
        // The product of the two that are left after 1 and exp(-2 al T).
        let drive = pc_ir::hostmath::exp(-2.0 * p.alpha * period);
        let product = p.eigenvalues.iter().fold((1.0, 0.0), |a, b| {
            (a.0 * b.0 - a.1 * b.1, a.0 * b.1 + a.1 * b.0)
        });
        let want = drive * pc_ir::hostmath::exp(-D * period);
        assert!(
            has(1.0) && has(drive) && (product.0 - want).abs() < 1e-4,
            "point {i}, al = {}: {:?}",
            p.alpha,
            p.eigenvalues
        );
    }
}
