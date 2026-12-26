//! Characteristic roots that no delayed term reads (SPEC section 8c, "Roots that no delayed
//! term reads"): where `A_0 v = lambda v` and `A_j v = 0` for every `j`, `lambda` is a root
//! whatever the delays are, and it is taken from `A_0`.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{LinearDde, RootOptions, RootSet, characteristic_roots};

fn run(dim: usize, a0: &[f64], a1: &[f64], tau: f64, re_min: f64) -> RootSet {
    let p = LinearDde {
        dim,
        a0: a0.to_vec(),
        delays: vec![(tau, a1.to_vec())],
    };
    characteristic_roots(&p, &RootOptions { n: 40, re_min }).unwrap()
}

/// The root `want` is listed `times` times, no other value is listed within `0.05` of it and
/// no start at it is unrefined.
fn assert_root(set: &RootSet, want: f64, times: usize, what: &str) {
    let near: Vec<_> = set
        .roots
        .iter()
        .filter(|r| (r.re - want).hypot(r.im) <= 0.05)
        .collect();
    assert_eq!(near.len(), times, "{what}: near {want}: {near:?}");
    for r in near {
        assert!(
            (r.re - want).hypot(r.im) <= 1e-13 * want.abs(),
            "{what}: {r:?} is not {want}"
        );
        assert!(r.residual <= 1e-12, "{what}: {r:?}");
    }
    assert!(
        !set.unrefined
            .iter()
            .any(|u| (u.0 - want).hypot(u.1) <= 1e-9),
        "{what}: {:?}",
        set.unrefined
    );
}

/// `count` equal units `x_i' = a x_i + b (x_1 + .. + x_count)(t - tau)`.
fn equal_units(count: usize, a: f64, b: f64) -> (Vec<f64>, Vec<f64>) {
    let mut a0 = vec![0.0; count * count];
    for i in 0..count {
        a0[i * count + i] = a;
    }
    (a0, vec![b; count * count])
}

// The difference of two units is not read by the delayed sum, so `a` is a root. Delta holds
// entries of the size exp(-a tau) there.
#[test]
fn the_difference_mode_of_equal_units_is_listed_at_every_delay() {
    for tau in [1.0, 30.0, 100.0, 600.0, 2000.0] {
        for count in [2, 3, 4] {
            let (a0, a1) = equal_units(count, -1.0, 0.5);
            let set = run(count, &a0, &a1, tau, -1.5);
            assert_root(&set, -1.0, count - 1, &format!("{count} units, tau {tau}"));
        }
    }
}

// The same with a state in another unit: the powers of two change no entry but its exponent.
#[test]
fn the_units_of_the_states_do_not_change_the_answer() {
    let (a0, mut a1) = equal_units(2, -1.0, 0.5);
    let k = 2.0_f64.powi(40);
    a1[1] *= k;
    a1[2] /= k;
    let set = run(2, &a0, &a1, 600.0, -1.5);
    assert_root(&set, -1.0, 1, "units 2^40");
}

// The delayed term reads `-3w x_1 + w x_2 + w x_3 + w x_4` with `3w` rounded, so it reads the
// mode (1, 1, 1, 1) by one rounding only. `A_0` has that eigenvector and no other one among the
// states that the term does not read.
#[test]
fn a_mode_that_is_read_by_one_rounding_only_counts() {
    let w = 0.7;
    assert!(-2.1 + w + w + w != 0.0);
    #[rustfmt::skip]
    let a0 = [
        -3.0, 2.0, 0.0, 0.0,
        0.0, -4.0, 3.0, 0.0,
        0.0, 0.0, -6.0, 5.0,
        7.0, 0.0, 0.0, -8.0,
    ];
    let mut a1 = vec![0.0; 16];
    a1[..4].copy_from_slice(&[-2.1, w, w, w]);
    let set = run(4, &a0, &a1, 600.0, -1.02);
    assert_root(&set, -1.0, 1, "rounded delay row");
}

// Only the transposed matrices have such a mode: `(1, -1) A_1 = 0` and
// `(1, -1) A_0 = -(1, -1)`, while `A_0` moves the null vector of `A_1`.
#[test]
fn a_row_mode_that_no_delayed_term_writes_is_listed() {
    let a0 = [-1.0, 0.3, 0.0, -0.7];
    let a1 = [0.5, 0.2, 0.5, 0.2];
    for tau in [30.0, 600.0] {
        let set = run(2, &a0, &a1, tau, -1.02);
        assert_root(&set, -1.0, 1, &format!("tau {tau}"));
    }
}

// A chain that no delayed term reads: its roots are the diagonal of `A_0`, a double one twice.
#[test]
fn a_chain_that_is_never_read_gives_the_diagonal_of_a0() {
    #[rustfmt::skip]
    let a0 = [
        -0.5, 0.0, 0.0, 0.0,
        1.0, -2.0, 0.0, 0.0,
        0.0, 1.0, -2.0, 0.0,
        0.0, 0.0, 1.0, -3.0,
    ];
    let mut a1 = vec![0.0; 16];
    a1[0] = -0.25;
    let set = run(4, &a0, &a1, 500.0, -3.5);
    assert_root(&set, -2.0, 2, "double");
    assert_root(&set, -3.0, 1, "single");
}

// The mode is coupled into the states that are read, but nothing comes back: it is a root all
// the same, and the two read states keep their roots.
#[test]
fn the_other_roots_are_those_of_the_system_without_the_mode() {
    let (a0, a1) = equal_units(2, -1.0, 0.25);
    let set = run(2, &a0, &a1, 1.0, -3.0);
    // The sum of the units obeys x' = -x + 0.5 x(t - 1).
    let sum = run(1, &[-1.0], &[0.5], 1.0, -3.0);
    assert_eq!(set.roots.len(), sum.roots.len() + 1, "{:?}", set.roots);
    for r in &sum.roots {
        assert!(
            set.roots
                .iter()
                .any(|s| (s.re - r.re).hypot(s.im - r.im) <= 1e-12),
            "{r:?} is missing in {:?}",
            set.roots
        );
    }
}

// A root of the part that is never read has its residual in that part. Here the part is one
// cycle with a multiple eigenvalue -1, once in like units, once with the states in units that
// differ by 2^40, and once beside a read state with a rate of 1e9.
#[test]
fn a_root_of_a_part_that_is_never_read_has_a_small_residual() {
    let small = |set: &RootSet, times: usize, what: &str| {
        let near: Vec<_> = set
            .roots
            .iter()
            .filter(|r| (r.re + 1.0).hypot(r.im) <= 1e-3)
            .collect();
        assert_eq!(near.len(), times, "{what}: {near:?}");
        for r in near {
            assert!(r.residual <= 1e-12, "{what}: {r:?}");
        }
    };
    for (power, fast) in [(0, 1.0), (40, 1.0), (0, 1e9)] {
        let u = 2.0_f64.powi(2 * power);
        // x'' + 2 x' + x = 0, and y' = -fast y - 0.5 fast y(t - 1) beside it.
        #[rustfmt::skip]
        let a0 = [
            0.0, u, 0.0,
            -1.0 / u, -2.0, 0.0,
            0.0, 0.0, -fast,
        ];
        let mut a1 = vec![0.0; 9];
        a1[8] = -0.5 * fast;
        let set = run(3, &a0, &a1, 1.0, -1.5);
        small(&set, 2, &format!("double, units 2^{power}, fast {fast:e}"));
    }
    // The companion matrix of (lambda + 1)^3.
    #[rustfmt::skip]
    let a0 = [
        0.0, 1.0, 0.0, 0.0,
        0.0, 0.0, 1.0, 0.0,
        -1.0, -3.0, -3.0, 0.0,
        0.0, 0.0, 0.0, -1.0,
    ];
    let mut a1 = vec![0.0; 16];
    a1[15] = -0.5;
    let set = run(4, &a0, &a1, 1.0, -1.5);
    small(&set, 3, "triple");
}
