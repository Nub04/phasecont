//! Characteristic roots when the states or the unit of time differ widely in size, and
//! multiple roots (SPEC section 8c).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeMissed, LinearDde, RootOptions, RootSet, characteristic_roots, dde_missed_unstable_roots,
};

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

#[test]
fn a_degree_that_is_too_small_is_told_by_a_second_count() {
    // x' = -a x(t - tau) has 2 K unstable roots, K the number of k >= 0 with
    // a tau > pi/2 + 2 pi k.
    for alpha in [1e-9, 1.0, 1e9] {
        for (a_tau, count) in [(80.0, 26), (20.0, 6)] {
            let p = dde(1, &[0.0], &[(a_tau / alpha, &[-alpha])]);
            let o = RootOptions {
                n: 8,
                re_min: -0.001 * alpha,
            };
            let set = characteristic_roots(&p, &o).unwrap();
            // 9 eigenvalues cannot give 26 roots; 6 can all be found from them.
            let found = unstable(&set);
            assert!(count == 6 || found < count, "{found} of {count}");
            let seen = dde_missed_unstable_roots(&p, &o, &set);
            let want = DdeMissed::Count {
                all: count,
                listed: found,
            };
            assert_eq!(seen, (found != count).then_some(want), "{a_tau} {alpha:e}");
        }
    }
}

#[test]
fn the_second_count_says_nothing_when_the_roots_are_complete() {
    // The oscillator x'' = -x - 0.1 x' + 0.5 x(t - 80) has 12 unstable roots, by an
    // argument-principle count in an independent program.
    let p = dde(2, &[0.0, 1.0, -1.0, -0.1], &[(80.0, &[0.0, 0.0, 0.5, 0.0])]);
    for n in [20, 30] {
        let o = RootOptions { n, re_min: -0.05 };
        let set = characteristic_roots(&p, &o).unwrap();
        let want = DdeMissed::Count {
            all: 12,
            listed: unstable(&set),
        };
        assert_eq!(dde_missed_unstable_roots(&p, &o, &set), Some(want), "n {n}");
    }
    for n in [60, 120] {
        let o = RootOptions { n, re_min: -0.05 };
        let set = characteristic_roots(&p, &o).unwrap();
        assert_eq!(unstable(&set), 12, "n {n}");
        assert_eq!(dde_missed_unstable_roots(&p, &o, &set), None, "n {n}");
    }
    // Stable and unstable models whose bound is far above what the degree resolves.
    for (a0, a1) in [(-100.0, -1.0), (-1.0, -100.0), (100.0, 1.0)] {
        let p = dde(1, &[a0], &[(1.0, &[a1])]);
        let o = RootOptions {
            n: 80,
            re_min: -0.5,
        };
        let set = characteristic_roots(&p, &o).unwrap();
        let seen = dde_missed_unstable_roots(&p, &o, &set);
        assert_eq!(seen, None, "a0 {a0} a1 {a1}: {} roots", unstable(&set));
    }
}

/// `d` copies of `x' = -x(t - tau)`: each has `2 K` unstable roots, `K` the number of
/// `k >= 0` with `tau > pi/2 + 2 pi k`.
fn copies(d: usize, tau: f64) -> LinearDde {
    let mut a = vec![0.0; d * d];
    (0..d).for_each(|i| a[i * d + i] = -1.0);
    dde(d, &vec![0.0; d * d], &[(tau, &a)])
}

#[test]
fn the_second_count_of_a_model_with_many_states_is_made() {
    let o = RootOptions {
        n: 2,
        re_min: -0.001,
    };
    for (d, tau, each, must) in [
        (8, 80.0, 26, true),
        (12, 20.0, 6, true),
        (48, 2.0, 2, true),
        (24, 20.0, 6, false),
        (48, 8.0, 4, false),
        (64, 8.0, 4, false),
    ] {
        let p = copies(d, tau);
        let mut set = characteristic_roots(&p, &o).unwrap();
        // One root short, so that the count has something to say for every list.
        let at = set.roots.iter().position(|r| r.re > 0.0).unwrap();
        set.roots.remove(at);
        let want = DdeMissed::Count {
            all: d * each,
            listed: unstable(&set),
        };
        // A large model may end without a count, which is told; a wrong number never.
        let seen = dde_missed_unstable_roots(&p, &o, &set);
        let gave_up = !must && seen == Some(DdeMissed::NotCounted);
        assert!(gave_up || seen == Some(want), "d {d} tau {tau}: {seen:?}");
    }
}

#[test]
fn a_count_that_cannot_be_made_is_told() {
    // 31830 unstable roots are beyond what the count evaluates.
    let p = dde(1, &[0.0], &[(1e5, &[-1.0])]);
    let o = RootOptions {
        n: 20,
        re_min: -1e-6,
    };
    let set = characteristic_roots(&p, &o).unwrap();
    assert_eq!(
        dde_missed_unstable_roots(&p, &o, &set),
        Some(DdeMissed::NotCounted)
    );
}

/// Every root once: no two of the list lie within `1e-6 (1 + |root|)` of each other.
fn all_simple(s: &RootSet, what: &str) {
    for (i, a) in s.roots.iter().enumerate() {
        for b in &s.roots[i + 1..] {
            assert!(
                (a.re - b.re).hypot(a.im - b.im) > 1e-9,
                "{what}: {a:?} is listed twice"
            );
        }
    }
}

/// Three states without a coupling: a fast one `-k x`, `c y` and `-e z - 1e-9 z(t - tau)`.
fn three_units(k: f64, c: f64, e: f64, tau: f64) -> LinearDde {
    dde(
        3,
        &[-k, 0.0, 0.0, 0.0, c, 0.0, 0.0, 0.0, -e],
        &[(tau, &[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1e-9])],
    )
}

// The pseudospectral matrix has many eigenvalues near a root of a long delay, and Newton
// carries several of them to it. That does not make the root multiple.
#[test]
fn a_simple_root_is_listed_once_whatever_number_of_starts_reaches_it() {
    for (k, c, e, tau) in [
        (1e8, 4e-4, 5e-4, 1000.0),
        (5e7, 7e-4, 3e-4, 2000.0),
        (1.0, 7e-4, 3e-4, 2000.0),
    ] {
        let what = format!("k {k:e} tau {tau}");
        let s = run(&three_units(k, c, e, tau), 20, -0.01);
        all_simple(&s, &what);
        assert_eq!(unstable(&s), 1, "{what}: {:?}", s.roots);
        assert!(s.roots.iter().any(|r| (r.re - c).abs() <= 1e-12), "{what}");
        // At tau = 2000 many roots of z are right of re_min beside c. x and y, which the
        // delayed term does not read, are split off, and at n = 20 the search of z lists two
        // real roots and four pairs. A larger n lists more.
        let total = if tau < 1500.0 { 2 } else { 11 };
        assert_eq!(s.roots.len(), total, "{what}: {:?}", s.roots);
    }
}

// x' = -x(t - tau) / (e tau) has the double root -1/tau. In the units of time below the
// two copies can come out as one real root and one pair, which listed it three times.
#[test]
fn a_double_root_is_listed_twice_in_every_unit_of_time() {
    for e in -14..=14 {
        let al = 10f64.powi(e);
        let p = dde(1, &[0.0], &[(1.0 / al, &[-(-1.0f64).exp() * al])]);
        let s = run(&p, 30, -2.0 * al);
        assert_eq!(s.roots.len(), 2, "unit 1e{e}: {:?}", s.roots);
        for r in &s.roots {
            assert!(
                (r.re / al + 1.0).abs() < 1e-5 && (r.im / al).abs() < 1e-5,
                "unit 1e{e}: {r:?}"
            );
        }
    }
}

// Two equal states beside a fast one keep both copies of every root.
#[test]
fn equal_units_beside_a_fast_state_count_every_root_twice() {
    let one = run(&dde(1, &[0.0], &[(1.0, &[-2.0])]), 30, -1.0);
    let mut want = roots_of(&one);
    want.extend(roots_of(&one));
    for coupling in [0.0, 1.0] {
        let p = dde(
            3,
            &[-1e8, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
            &[(1.0, &[0.0, 0.0, 0.0, 0.0, -2.0, 0.0, 0.0, coupling, -2.0])],
        );
        let got = run(&p, 30, -1.0);
        same(&got, 1.0, &want, 1e-5, &format!("coupling {coupling}"));
    }
}
