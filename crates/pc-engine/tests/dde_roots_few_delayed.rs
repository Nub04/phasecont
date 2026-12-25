//! Characteristic roots where only some states are read with a delay (SPEC section 8c,
//! "States that no delayed term reads"): only those states need history nodes.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{EngineError, LinearDde, RootOptions, RootSet, characteristic_roots};
use std::f64::consts::FRAC_PI_2;

fn run(p: &LinearDde, n: usize, re_min: f64) -> RootSet {
    characteristic_roots(p, &RootOptions { n, re_min }).unwrap()
}

/// `x_1' = -(pi/2) x_1(t - 1)` and `x_i' = -i/10 x_i + x_(i-1)` for `i = 2..=d`. The matrices
/// are lower triangular, so the roots are those of `lambda = -(pi/2) exp(-lambda)` and the
/// numbers `-i/10`.
fn cascade(d: usize) -> LinearDde {
    let mut a0 = vec![0.0; d * d];
    let mut a1 = vec![0.0; d * d];
    a1[0] = -FRAC_PI_2;
    for i in 1..d {
        a0[i * d + i] = -((i + 1) as f64) / 10.0;
        a0[i * d + i - 1] = 1.0;
    }
    LinearDde {
        dim: d,
        a0,
        delays: vec![(1.0, a1)],
    }
}

// With a node block for every state the order would be 100 (40 + 1) = 4100, above the limit.
#[test]
fn a_hundred_states_with_one_delayed_state_give_the_closed_form_roots() {
    let set = run(&cascade(100), 40, -1.05);
    let mut want: Vec<(f64, f64)> = (2..=10).map(|i| (-(i as f64) / 10.0, 0.0)).collect();
    want.extend([(0.0, FRAC_PI_2), (0.0, -FRAC_PI_2)]);
    assert_eq!(set.roots.len(), want.len(), "{:?}", set.roots);
    assert!(set.unrefined.is_empty(), "{:?}", set.unrefined);
    for (re, im) in want {
        let near = set
            .roots
            .iter()
            .filter(|r| (r.re - re).hypot(r.im - im) <= 1e-12)
            .count();
        assert_eq!(near, 1, "root {re} + {im} i in {:?}", set.roots);
    }
}

/// The ring `x_1' = -x_1 + k x_d(t - 1)`, `x_i' = -x_i + k x_(i-1)`. With `other` not 0 every
/// state gets a delayed entry of that size, which leaves the roots where they are.
fn ring(d: usize, k: f64, other: f64) -> LinearDde {
    let mut a0 = vec![0.0; d * d];
    let mut a1 = vec![0.0; d * d];
    for i in 0..d {
        a0[i * d + i] = -1.0;
        a1[i] = other;
        if i > 0 {
            a0[i * d + i - 1] = k;
        }
    }
    a1[d - 1] = k;
    LinearDde {
        dim: d,
        a0,
        delays: vec![(1.0, a1)],
    }
}

// The same roots come out with nodes for one state and with nodes for all of them.
#[test]
fn one_delayed_state_and_all_delayed_states_give_the_same_roots() {
    let (d, k) = (5, 1.3);
    for n in [20, 40] {
        let few = run(&ring(d, k, 0.0), n, -2.0);
        let all = run(&ring(d, k, 1e-300), n, -2.0);
        assert!(!few.roots.is_empty());
        assert_eq!(few.roots.len(), all.roots.len(), "n {n}");
        for (a, b) in few.roots.iter().zip(&all.roots) {
            assert!((a.re - b.re).hypot(a.im - b.im) <= 1e-12, "{a:?} {b:?}");
            // det Delta = (lambda + 1)^d - k^d exp(-lambda).
            let (mut re, mut im) = (1.0, 0.0);
            for _ in 0..d {
                (re, im) = (re * (a.re + 1.0) - im * a.im, re * a.im + im * (a.re + 1.0));
            }
            let size = k.powi(d as i32) * (-a.re).exp();
            let miss = (re - size * a.im.cos()).hypot(im + size * a.im.sin());
            assert!(miss <= 1e-10 * size, "{a:?} misses by {miss:e}");
        }
    }
}

// No state is read with a delay: the roots are the eigenvalues of A_0.
#[test]
fn without_a_delayed_state_the_roots_are_those_of_a0() {
    let p = LinearDde {
        dim: 2,
        a0: vec![-1.0, 0.0, 1.0, -0.5],
        delays: vec![(1.0, vec![0.0; 4])],
    };
    let set = run(&p, 30, -2.0);
    let re: Vec<f64> = set.roots.iter().map(|r| r.re).collect();
    assert_eq!(set.roots.len(), 2, "{:?}", set.roots);
    assert!((re[0] + 0.5).abs() <= 1e-14 && (re[1] + 1.0).abs() <= 1e-14);
}

#[test]
fn the_limit_counts_nodes_only_for_the_states_read_delayed() {
    let refused =
        |p: &LinearDde, n: usize| match characteristic_roots(p, &RootOptions { n, re_min: -1.0 }) {
            Err(EngineError::BadProblem(m)) => m,
            other => panic!("n {n}: {other:?}"),
        };
    // 100 + 3901 = 4001.
    let m = refused(&cascade(100), 3901);
    assert!(
        m.contains("at most 4000") && m.contains("use a smaller n"),
        "{m}"
    );
    assert!(m.contains("states read with a delay (1)"), "{m}");
    // Every state is read with a delay: the limit and its text stay.
    let m = refused(&ring(2, 1.0, 1.0), 2000);
    assert_eq!(m, "dim * (n + 1) must be at most 4000");
    // No state is read with a delay: n stays bounded.
    refused(&ring(2, 0.0, 0.0), usize::MAX);
}

// At n = 2 no eigenvalue of the matrix with nodes for `x` alone is near the second pair. The
// eigenvalues of the node matrix are starts too, and one of them leads Newton there.
#[test]
fn a_root_that_only_the_node_matrix_leads_to_is_kept() {
    let p = LinearDde {
        dim: 2,
        a0: vec![-0.0884065, -1.87976, -1.58106, -0.313139],
        delays: vec![(4.2351, vec![0.30178, 0.0, 1.29507, 0.0])],
    };
    let set = run(&p, 2, -0.8);
    assert_eq!(set.roots.len(), 4, "{:?}", set.roots);
    let (re, im) = (-0.17356703546994195, 1.444693372950528);
    for want in [im, -im] {
        let near = set
            .roots
            .iter()
            .filter(|r| (r.re - re).hypot(r.im - want) <= 1e-10)
            .count();
        assert_eq!(near, 1, "root {re} + {want} i in {:?}", set.roots);
    }
}
