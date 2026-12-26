//! Characteristic roots in a unit of time in which every rate is near `2^-560`: the square of
//! a rate is below the smallest number of a double (SPEC section 8c, "Size of the numbers").

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeMissed, LinearDde, RootOptions, RootSet, characteristic_roots, dde_missed_unstable_roots,
};

/// The model with every matrix times `k` and every delay divided by `k`: the roots are those
/// of the model at `k = 1` times `k`.
fn run(k: f64) -> RootSet {
    let times = |a: [f64; 4]| a.map(|v| v * k).to_vec();
    let p = LinearDde {
        dim: 2,
        a0: times([-1.0, 0.5, 0.25, -2.0]),
        delays: vec![
            (1.0 / k, times([0.0, -1.5, 1.0, 0.0])),
            (0.5 / k, times([0.3, 0.0, 0.1, -0.2])),
        ],
    };
    let o = RootOptions {
        n: 30,
        re_min: -3.0 * k,
    };
    characteristic_roots(&p, &o).unwrap()
}

#[test]
fn another_unit_of_time_gives_the_same_roots() {
    let base = run(1.0);
    assert!(base.roots.len() >= 3, "{base:?}");
    for exponent in [-300, -520, -560, -900, 560] {
        let k = 2.0_f64.powi(exponent);
        let set = run(k);
        assert_eq!(set.roots.len(), base.roots.len(), "2^{exponent}: {set:?}");
        for (a, b) in set.roots.iter().zip(&base.roots) {
            let miss = (a.re / k - b.re).hypot(a.im / k - b.im);
            assert!(miss <= 1e-9, "2^{exponent}: {a:?} against {b:?}");
            assert!(a.residual <= 1e-12, "2^{exponent}: {a:?}");
        }
        assert_eq!(set.unrefined.len(), base.unrefined.len(), "2^{exponent}");
    }
}

// The second count of the roots right of the axis, which a small degree asks for:
// `x' = -x(t - 30)` has ten of them, more than degree 6 lists.
#[test]
fn the_second_count_is_the_same_in_another_unit_of_time() {
    let count = |k: f64| {
        let p = LinearDde {
            dim: 1,
            a0: vec![0.0],
            delays: vec![(30.0 / k, vec![-k])],
        };
        let o = RootOptions {
            n: 6,
            re_min: -0.05 * k,
        };
        let set = characteristic_roots(&p, &o).unwrap();
        dde_missed_unstable_roots(&p, &o, &set)
    };
    let base = count(1.0);
    assert!(matches!(base, Some(DdeMissed::Count { .. })), "{base:?}");
    for exponent in [-300, -560, 560] {
        assert_eq!(count(2.0_f64.powi(exponent)), base, "2^{exponent}");
    }
}
