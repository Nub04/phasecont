//! Characteristic roots when the states or the unit of time differ widely in size, and
//! multiple roots (SPEC section 8c).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{LinearDde, RootOptions, RootSet, characteristic_roots};

fn dde(dim: usize, a0: &[f64], delays: &[(f64, &[f64])]) -> LinearDde {
    LinearDde {
        dim,
        a0: a0.to_vec(),
        delays: delays.iter().map(|(t, a)| (*t, a.to_vec())).collect(),
    }
}

fn run(p: &LinearDde, n: usize, re_min: f64) -> RootSet {
    characteristic_roots(p, &RootOptions { n, re_min }).unwrap()
}

fn unstable(s: &RootSet) -> usize {
    s.roots.iter().filter(|r| r.re > 0.0).count()
}

/// Every root of `got` is within `tol (1 + |root|)` of one of `want`, after the division by
/// `unit`, and the two have the same number.
fn same(got: &RootSet, unit: f64, want: &[(f64, f64)], tol: f64, what: &str) {
    assert!(got.unrefined.is_empty(), "{what}: {:?}", got.unrefined);
    let mut left = want.to_vec();
    for r in &got.roots {
        let z = (r.re / unit, r.im / unit);
        let at = left
            .iter()
            .position(|w| (w.0 - z.0).hypot(w.1 - z.1) <= tol * (1.0 + w.0.hypot(w.1)))
            .unwrap_or_else(|| panic!("{what}: root {z:?} is not in {want:?}"));
        left.swap_remove(at);
    }
    assert!(left.is_empty(), "{what}: missing {left:?}");
}

fn roots_of(s: &RootSet) -> Vec<(f64, f64)> {
    s.roots.iter().map(|r| (r.re, r.im)).collect()
}

/// `y' = k x - y`, `x' = -a x(t - 1)`: the roots are those of `lambda = -a exp(-lambda)`
/// and `-1`, for every `k`.
fn one_way(k: f64, a: f64) -> LinearDde {
    dde(2, &[0.0, 0.0, k, -1.0], &[(1.0, &[-a, 0.0, 0.0, 0.0])])
}

#[test]
fn a_large_one_way_coupling_keeps_every_root() {
    for a in [1.0, 3.0] {
        let want = run(&one_way(1.0, a), 30, -2.0);
        assert!(want.unrefined.is_empty());
        for k in [1e3, 1e4, 2e4, 1e5, 1e6, 1e9] {
            let got = run(&one_way(k, a), 30, -2.0);
            same(
                &got,
                1.0,
                &roots_of(&want),
                1e-10,
                &format!("a {a}, k {k:e}"),
            );
        }
    }
}

#[test]
fn states_of_very_different_size_keep_the_unstable_pair() {
    // x' = -x - K a y(t - 1), y' = x / K: det Delta = l^2 + l + a exp(-l) for every K. The
    // pair below is from Newton's method on that equation, in an independent program.
    let want = [
        (0.343_634_628_684_3, 1.151_955_950_680_4),
        (0.343_634_628_684_3, -1.151_955_950_680_4),
    ];
    for k in [1.0, 1e3, 5e3, 1e4, 1e5, 1e6, 1e9, 1e-9] {
        let p = dde(
            2,
            &[-1.0, 0.0, 1.0 / k, 0.0],
            &[(1.0, &[0.0, -3.0 * k, 0.0, 0.0])],
        );
        let got = run(&p, 30, -0.1);
        same(&got, 1.0, &want, 1e-9, &format!("K {k:e}"));
        assert_eq!(unstable(&got), 2, "K {k:e}");
    }
}

#[test]
fn another_unit_of_time_gives_the_same_roots() {
    // x' = -2 x(t - 1) in the unit alpha.
    let at = |alpha: f64| dde(1, &[0.0], &[(1.0 / alpha, &[-2.0 * alpha])]);
    let want = run(&at(1.0), 30, -3.0);
    assert_eq!(unstable(&want), 2);
    assert!(want.roots.len() >= 10);
    for alpha in [1e-12, 1e-9, 1e-6, 1e-3, 1e3, 1e6, 1e9, 1e12] {
        let got = run(&at(alpha), 30, -3.0 * alpha);
        same(
            &got,
            alpha,
            &roots_of(&want),
            1e-9,
            &format!("unit {alpha:e}"),
        );
    }
}

#[test]
fn a_delay_near_zero_keeps_the_roots_of_the_equation_without_it() {
    for tau in [1e-9, 1e-12, 1e-18, 1e-100] {
        let got = run(&dde(1, &[0.0], &[(tau, &[-1.5])]), 20, -5.0);
        same(&got, 1.0, &[(-1.5, 0.0)], 1e-8, &format!("tau {tau:e}"));
    }
    // x' = y, y' = -4 x - 0.1 y(t - tau).
    let w = (4.0_f64 - 0.0025).sqrt();
    let got = run(
        &dde(
            2,
            &[0.0, 1.0, -4.0, 0.0],
            &[(1e-15, &[0.0, 0.0, 0.0, -0.1])],
        ),
        20,
        -5.0,
    );
    same(&got, 1.0, &[(-0.05, w), (-0.05, -w)], 1e-9, "oscillator");
}

#[test]
fn matrices_that_are_zero_have_the_root_zero() {
    let got = run(&dde(1, &[0.0], &[(1.0, &[0.0])]), 20, -1.0);
    same(&got, 1.0, &[(0.0, 0.0)], 0.0, "one state");
    let got = run(&dde(2, &[0.0; 4], &[(1.0, &[0.0; 4])]), 20, -1.0);
    same(&got, 1.0, &[(0.0, 0.0), (0.0, 0.0)], 0.0, "two states");
}

#[test]
fn equal_units_count_every_root_twice() {
    // x' = -b x(t - 1) and the same for y, with b = 2 above pi/2: one unstable pair each.
    let one = run(&dde(1, &[0.0], &[(1.0, &[-2.0])]), 30, -1.0);
    let two = run(
        &dde(2, &[0.0; 4], &[(1.0, &[-2.0, 0.0, 0.0, -2.0])]),
        30,
        -1.0,
    );
    let want: Vec<(f64, f64)> = roots_of(&one).into_iter().chain(roots_of(&one)).collect();
    same(&two, 1.0, &want, 1e-9, "twins");
    assert_eq!(unstable(&two), 4);
    // The same with y driven by x, a Jordan block: the roots keep the multiplicity 2.
    let jordan = run(
        &dde(2, &[0.0; 4], &[(1.0, &[-2.0, 0.0, 1.0, -2.0])]),
        30,
        -1.0,
    );
    assert_eq!(unstable(&jordan), 4, "{:?}", jordan.roots);
}

#[test]
fn a_ring_of_three_units_counts_its_double_roots() {
    // x_i' = -x_i - b (x_j(t - 1) + x_k(t - 1)): the coupling has the eigenvalues 2 once and
    // -1 twice, so the roots are those of l = -1 - 2 b exp(-l) once and of
    // l = -1 + b exp(-l) twice.
    let b = 2.5;
    let ring = dde(
        3,
        &[-1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0],
        &[(1.0, &[0.0, -b, -b, -b, 0.0, -b, -b, -b, 0.0])],
    );
    let single = run(&dde(1, &[-1.0], &[(1.0, &[-2.0 * b])]), 30, -1.0);
    let double = run(&dde(1, &[-1.0], &[(1.0, &[b])]), 30, -1.0);
    let mut want = roots_of(&single);
    want.extend(roots_of(&double));
    want.extend(roots_of(&double));
    assert!(unstable(&double) > 0);
    same(&run(&ring, 30, -1.0), 1.0, &want, 1e-9, "ring");
}
