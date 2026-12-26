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

// At `n = 7` only the real start at -0.18 leads to the pair below, by its second run from beside
// the axis. Its first run goes to -2e26, where `Delta` overflows and every step is small against
// `lambda`.
#[test]
fn a_real_start_that_ends_where_delta_overflows_is_run_a_second_time() {
    #[rustfmt::skip]
    let a0 = vec![
        -1.8742213034676938, 1.2506874334638112, 1.2804653504981545,
        -0.61130469330445503, 0.27630936819049534, 1.0,
        -1.2809695579012614, 1.25, -0.9990236682011101,
    ];
    #[rustfmt::skip]
    let delays = vec![
        (2.2960162712308918, vec![
            0.97243379859106494, 0.71163891774211052, 0.0,
            0.0, 0.0, 0.0,
            0.0, 0.0092196383951184124, 0.0,
        ]),
        (36.439999591929819, vec![
            0.041083123627883689, -1.0421947221661729, 0.0,
            0.0, 0.98324935624605958, 0.0,
            0.0, -1.4813650776539218, 0.0,
        ]),
        (0.01, vec![
            -0.54019693547568715, 0.0, 0.0,
            0.25, 0.0, 0.0,
            1.2973087010624016, 0.0, 0.0,
        ]),
    ];
    let p = LinearDde { dim: 3, a0, delays };
    let o = RootOptions {
        n: 7,
        re_min: -0.63527953087281763,
    };
    let set = characteristic_roots(&p, &o).unwrap();
    for im in [1.1760740602632758, -1.1760740602632758] {
        assert_listed(&set, -0.023479180853155399, im, "pair");
    }
}
