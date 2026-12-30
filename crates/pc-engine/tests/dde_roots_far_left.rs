//! Characteristic roots with `-Re lambda tau` above 709, where `exp(-lambda tau)` overflows
//! (SPEC section 8c, "Far left of the axis").

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{LinearDde, RootOptions, RootSet, characteristic_roots};

fn run(dim: usize, a0: &[f64], a1: &[f64], re_min: f64) -> RootSet {
    let p = LinearDde {
        dim,
        a0: a0.to_vec(),
        delays: vec![(1.0, a1.to_vec())],
    };
    characteristic_roots(&p, &RootOptions { n: 40, re_min }).unwrap()
}

fn assert_listed(set: &RootSet, re: f64, im: f64, what: &str) {
    let near = set
        .roots
        .iter()
        .filter(|r| (r.re - re).hypot(r.im - im) <= 1e-9 * re.abs())
        .count();
    assert_eq!(near, 1, "{what}: {re} {im:+} i in {set:?}");
    assert!(set.roots.iter().all(|r| r.residual <= 1e-12), "{set:?}");
    assert!(
        !set.unrefined
            .iter()
            .any(|u| (u.0 - re).hypot(u.1 - im) <= 1e-6 * re.abs()),
        "{what}: {:?}",
        set.unrefined
    );
}

// `x_1' = -fast x_1 + x_2`, `x_2' = x_1 - x_2 - x_2(t - 1) / 2`. The determinant is
// `(lambda + fast)(lambda + 1 + e^-lambda / 2) - 1`, so there is a root at
// `-fast + 1 / (lambda + 1 + e^-lambda / 2)`, which is `-fast` to every digit here.
#[test]
fn a_fast_state_beside_a_delayed_one_keeps_its_root() {
    for fast in [400.0, 700.0, 709.0, 710.0, 800.0, 1500.0] {
        let a0 = [-fast, 1.0, 1.0, -1.0];
        let set = run(2, &a0, &[0.0, 0.0, 0.0, -0.5], -fast - 200.0);
        assert_listed(&set, -fast, 0.0, &format!("fast {fast}"));
    }
}

// The same with a complex pair `-800 +- 10 i` beside the delayed state.
#[test]
fn a_fast_pair_beside_a_delayed_state_keeps_its_roots() {
    #[rustfmt::skip]
    let a0 = [
        -800.0, 10.0, 1.0,
        -10.0, -800.0, 0.0,
        0.0, 1.0, -1.0,
    ];
    let mut a1 = [0.0; 9];
    a1[8] = -0.5;
    let set = run(3, &a0, &a1, -1000.0);
    assert_listed(&set, -800.0, 10.0, "pair");
    assert_listed(&set, -800.0, -10.0, "pair");
}

// The case of one fast state that no delayed term reads.
#[test]
fn a_fast_state_that_is_never_read_keeps_its_root() {
    let set = run(
        2,
        &[-800.0, 0.0, 0.0, -1.0],
        &[0.0, 0.0, 0.0, -0.5],
        -1000.0,
    );
    assert_listed(&set, -800.0, 0.0, "diagonal");
}

// At `n = 7` only the real starts from the node matrix at -0.18 lead to the pair below, by the
// run from beside the axis. On the real axis the run goes to -2e26, where `Delta` overflows and
// every step is small against `lambda`, or to whatever real value the last bits of the start
// lead it to: one unit in the last place beside, it settles at -2.82, left of `re_min`.
// `k` moves the longest delay, and with it that start, and the matrix by units in the last place.
fn long_delay_model(k: f64) -> (LinearDde, RootOptions) {
    let moved = 1.0 + k * f64::EPSILON;
    #[rustfmt::skip]
    let a0: Vec<f64> = [
        -1.8742213034676938, 1.2506874334638112, 1.2804653504981545,
        -0.611304693304455, 0.27630936819049534, 1.0,
        -1.2809695579012614, 1.25, -0.9990236682011101,
    ]
    .iter()
    .map(|v| v * moved)
    .collect();
    #[rustfmt::skip]
    let delays = vec![
        (2.296016271230892, vec![
            0.9724337985910649, 0.7116389177421105, 0.0,
            0.0, 0.0, 0.0,
            0.0, 0.009219638395118412, 0.0,
        ]),
        (36.43999959192982 * moved, vec![
            0.04108312362788369, -1.042194722166173, 0.0,
            0.0, 0.9832493562460596, 0.0,
            0.0, -1.4813650776539218, 0.0,
        ]),
        (0.01, vec![
            -0.5401969354756871, 0.0, 0.0,
            0.25, 0.0, 0.0,
            1.2973087010624016, 0.0, 0.0,
        ]),
    ];
    let p = LinearDde { dim: 3, a0, delays };
    let o = RootOptions {
        n: 7,
        re_min: -0.6352795308728176,
    };
    (p, o)
}

fn assert_pair(k: f64) {
    let (p, o) = long_delay_model(k);
    let set = characteristic_roots(&p, &o).unwrap();
    for im in [1.1760740602632758, -1.1760740602632758] {
        assert_listed(&set, -0.0234791808531554, im, &format!("pair, k {k}"));
    }
}

#[test]
fn a_real_start_that_ends_where_delta_overflows_is_run_a_second_time() {
    assert_pair(0.0);
}

#[test]
fn a_real_start_that_is_moved_by_rounding_leads_to_the_same_roots() {
    for k in -100..=100 {
        assert_pair(f64::from(k));
    }
}
