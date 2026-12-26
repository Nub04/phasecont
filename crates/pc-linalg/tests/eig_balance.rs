//! Eigenvalues and eigenvectors of matrices whose states are measured in units far apart.

use pc_linalg::{eigenvalues, eigvec};

/// Column-major matrix from rows.
fn mat<const N: usize>(rows: [[f64; N]; N]) -> Vec<f64> {
    (0..N * N).map(|k| rows[k % N][k / N]).collect()
}

/// `|A v - lambda v|` in the largest component, for a complex `v` of norm 1.
fn residual(a: &[f64], n: usize, lam: (f64, f64), vr: &[f64], vi: &[f64]) -> f64 {
    let mut res = 0.0_f64;
    for i in 0..n {
        let (mut ar, mut ai) = (0.0, 0.0);
        for j in 0..n {
            ar += a[i + n * j] * vr[j];
            ai += a[i + n * j] * vi[j];
        }
        let er = ar - (lam.0 * vr[i] - lam.1 * vi[i]);
        let ei = ai - (lam.0 * vi[i] + lam.1 * vr[i]);
        res = res.max(er.hypot(ei));
    }
    res
}

/// tridiag(1, -2, 1) with the states multiplied by 1, `d` and `e`.
fn tridiagonal(d: f64, e: f64) -> Vec<f64> {
    mat([[-2.0, 1.0 / d, 0.0], [d, -2.0, d / e], [0.0, e / d, -2.0]])
}

const TRIDIAGONAL: [f64; 3] = [-0.585_786_437_626_904_9, -2.0, -3.414_213_562_373_095];

#[test]
fn states_scaled_by_1e5_and_1e10_keep_the_eigenvalues() {
    for (d, e) in [(1e5, 1e10), (1e10, 1e5), (1e-8, 1e8), (1e150, 1e-150)] {
        let ev = eigenvalues(&tridiagonal(d, e), 3).unwrap();
        for (got, want) in ev.iter().zip(TRIDIAGONAL) {
            assert!(
                (got.0 - want).abs() < 1e-13 && got.1 == 0.0,
                "d={d} e={e}: {ev:?}"
            );
        }
    }
}

#[test]
fn eigenvectors_come_back_in_the_units_of_the_matrix() {
    let (d, e) = (1e5, 1e10);
    let a = tridiagonal(d, e);
    // The eigenvectors of tridiag(1, -2, 1) times the units.
    let h = std::f64::consts::FRAC_1_SQRT_2;
    let exact = [[0.5, h, 0.5], [h, 0.0, -h], [0.5, -h, 0.5]];
    for (lam, v) in TRIDIAGONAL.into_iter().zip(exact) {
        let mut want = [v[0], v[1] * d, v[2] * e];
        let norm = want.iter().map(|w| w * w).sum::<f64>().sqrt();
        want.iter_mut().for_each(|w| *w /= norm);
        let (vr, vi) = eigvec(&a, 3, (lam, 0.0)).unwrap();
        assert!(vi.iter().all(|v| *v == 0.0), "{vi:?}");
        let sign = (vr[2] * want[2]).signum();
        for (got, want) in vr.iter().zip(want) {
            // Every component to its own size, not only to the size of the largest.
            if want == 0.0 {
                assert!(got.abs() < 1e-13 * d / e, "{lam}: {vr:?}");
            } else {
                assert!(
                    (got * sign - want).abs() < 1e-13 * want.abs(),
                    "{lam}: {vr:?}"
                );
            }
        }
        let length: f64 = vr.iter().map(|v| v * v).sum();
        assert!((length - 1.0).abs() < 1e-14);
    }
}

#[test]
fn a_complex_pair_comes_back_with_its_vector() {
    // [0 -1; 1 0] with the second state in units of 1e-9, beside a slow state.
    let d = 1e9;
    let a = mat([[0.0, -d, 0.0], [1.0 / d, 0.0, 0.0], [0.0, 0.0, -3.0]]);
    let ev = eigenvalues(&a, 3).unwrap();
    assert!(
        ev[0].0.abs() < 1e-14 && (ev[0].1 - 1.0).abs() < 1e-14,
        "{ev:?}"
    );
    assert_eq!(ev[1], (ev[0].0, -ev[0].1));
    let (vr, vi) = eigvec(&a, 3, (0.0, 1.0)).unwrap();
    // v = (1, -i/d): the small component to its own size.
    assert!((vr[0] - 1.0).abs() < 1e-14 && vi[0] == 0.0, "{vr:?} {vi:?}");
    assert!((vi[1] * d + 1.0).abs() < 1e-13, "{vr:?} {vi:?}");
}

/// The case study of James, Langou and Lowery, "On matrix balancing and eigenvector
/// computation" (arXiv:1401.5766), section 3: balancing that leaves the diagonal out of
/// the row and column norms scales this matrix until the eigenvector of 4 loses all
/// accuracy. Its values and vectors are those of the matrix as it stands.
#[test]
fn a_nearly_triangular_matrix_is_not_balanced_into_a_worse_one() {
    let a = mat([
        [1.0, 1.0, 0.0, 0.0],
        [0.0, 2.0, 1.0, 0.0],
        [0.0, 0.0, 3.0, 1.0],
        [1e-32, 0.0, 0.0, 4.0],
    ]);
    let ev = eigenvalues(&a, 4).unwrap();
    for (got, want) in ev.iter().zip([4.0, 3.0, 2.0, 1.0]) {
        assert!((got.0 - want).abs() < 1e-14 && got.1 == 0.0, "{ev:?}");
    }
    let (vr, vi) = eigvec(&a, 4, (4.0, 0.0)).unwrap();
    assert!(residual(&a, 4, (4.0, 0.0), &vr, &vi) < 1e-14, "{vr:?}");
    // (1, 3, 6, 6) / sqrt(82).
    let s = 82.0_f64.sqrt();
    for (got, want) in vr.iter().zip([1.0, 3.0, 6.0, 6.0]) {
        assert!((got - want / s).abs() < 1e-14, "{vr:?}");
    }
}

#[test]
fn a_hessenberg_matrix_with_noise_under_a_large_entry_keeps_its_vectors() {
    // Upper Hessenberg, one large coupling and rounding noise below the diagonal.
    let a = mat([
        [1.0, 1e6, 1.0, 1.0],
        [1e-22, 2.0, 1.0, 1.0],
        [0.0, 1e-22, 3.0, 1.0],
        [0.0, 0.0, 1e-22, 4.0],
    ]);
    let ev = eigenvalues(&a, 4).unwrap();
    for (got, want) in ev.iter().zip([4.0, 3.0, 2.0, 1.0]) {
        assert!((got.0 - want).abs() < 1e-9 && got.1 == 0.0, "{ev:?}");
    }
    for lam in ev {
        let (vr, vi) = eigvec(&a, 4, lam).unwrap();
        let res = residual(&a, 4, lam, &vr, &vi);
        assert!(res < 1e-15 * 1e6, "{lam:?}: {res}");
    }
}

#[test]
fn a_zero_row_or_column_and_huge_entries_do_not_break_it() {
    // Upper triangular with a zero column: a column of zeros is left as it is.
    let a = mat([[0.0, 1e200], [0.0, 1.0]]);
    let ev = eigenvalues(&a, 2).unwrap();
    assert_eq!((ev[0], ev[1]), ((1.0, 0.0), (0.0, 0.0)));
    let a = mat([[0.0, 1e300], [1e-300, 0.0]]);
    let ev = eigenvalues(&a, 2).unwrap();
    assert!(
        (ev[0].0 - 1.0).abs() < 1e-14 && (ev[1].0 + 1.0).abs() < 1e-14,
        "{ev:?}"
    );
    let (vr, vi) = eigvec(&a, 2, (1.0, 0.0)).unwrap();
    assert!((vr[0] - 1.0).abs() < 1e-14 && vi[0] == 0.0, "{vr:?}");
    assert!((vr[1] * 1e300 - 1.0).abs() < 1e-13, "{vr:?}");
}

/// Every eigenvector leaves a residual no larger than rounding of the largest entry.
fn check_residuals(a: &[f64], n: usize) {
    let size = a.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
    for lam in eigenvalues(a, n).unwrap() {
        let (vr, vi) = eigvec(a, n, lam).unwrap();
        let res = residual(a, n, lam, &vr, &vi);
        assert!(res < 1e-12 * size, "{lam:?}: residual {res}, {vr:?}");
    }
}

/// Rates from 1e-6 to 1e5 with three couplings. No state acts on the second or the fourth
/// alone, so balancing can shrink the coupling of the fourth without bound, and the vectors
/// scaled back from that carry the rounding of the balanced matrix times that factor.
#[test]
fn a_decoupled_state_does_not_spoil_the_eigenvectors() {
    check_residuals(
        &mat([
            [-1.0495058870571404e-06, 0.0, -0.921_844_177_278_619_4, 0.0],
            [0.0, -41_506.190_347_140_15, 0.0, 0.0],
            [-39.008_430_126_984_21, 0.0, -127.629_301_333_570_54, 0.0],
            [
                0.0,
                -163_465.143_770_299_42,
                -0.097_628_395_732_138_93,
                -6.659_074_132_476_728e-6,
            ],
        ]),
        4,
    );
}

/// Column-major matrix of `block` (3 by 3) with one more state at index `at`, whose diagonal
/// entry is `rate` and which nothing couples to the others.
fn beside(block: &[f64], at: usize, rate: f64) -> Vec<f64> {
    let old = |i: usize| i - usize::from(i > at);
    (0..16)
        .map(|k| match (k % 4, k / 4) {
            (i, j) if i == at && j == at => rate,
            (i, j) if i == at || j == at => 0.0,
            (i, j) => block[old(i) + 3 * old(j)],
        })
        .collect()
}

/// The largest entry of the matrix is the rate of a fast state, on the diagonal. The other
/// states are measured in units far apart, and their eigenvalues must not depend on it.
#[test]
fn a_fast_state_beside_badly_scaled_ones_keeps_their_eigenvalues() {
    let (d, e) = (1e5, 1e10);
    let h = std::f64::consts::FRAC_1_SQRT_2;
    let exact = [[0.5, h, 0.5], [h, 0.0, -h], [0.5, -h, 0.5]];
    for at in 0..4 {
        let a = beside(&tridiagonal(d, e), at, -1e12);
        let ev = eigenvalues(&a, 4).unwrap();
        for (got, want) in ev.iter().zip(TRIDIAGONAL.into_iter().chain([-1e12])) {
            assert!(
                (got.0 - want).abs() <= 1e-13 * want.abs() && got.1 == 0.0,
                "fast state {at}: {ev:?}"
            );
        }
        // Each eigenvalue comes with its own vector, in the units of the matrix.
        for (lam, v) in ev.iter().zip(exact) {
            let mut want = vec![v[0], v[1] * d, v[2] * e];
            want.insert(at, 0.0);
            let norm = want.iter().map(|w| w * w).sum::<f64>().sqrt();
            want.iter_mut().for_each(|w| *w /= norm);
            let (vr, vi) = eigvec(&a, 4, *lam).unwrap();
            let sign = (vr.iter().zip(&want).map(|(g, w)| g * w).sum::<f64>()).signum();
            for (got, want) in vr.iter().zip(&want) {
                assert!(
                    (got * sign - want).abs() <= 1e-12 * want.abs().max(d / e),
                    "fast state {at}, {lam:?}: {vr:?}"
                );
            }
            assert!(vi.iter().all(|v| *v == 0.0), "{vi:?}");
        }
    }
}

/// A fast state that reads one of them, or that one of them reads, and nothing back: with the
/// matrix solved whole these gave 13 +- 26i and -32, so a stable point read unstable.
#[test]
fn a_fast_state_coupled_one_way_leaves_the_slow_eigenvalues() {
    let slow = tridiagonal(1e5, 1e10);
    for k in [3, 12] {
        let mut a = beside(&slow, 3, -1e12);
        a[k] = 1.0;
        let ev = eigenvalues(&a, 4).unwrap();
        for (got, want) in ev.iter().zip(TRIDIAGONAL.into_iter().chain([-1e12])) {
            assert!(
                (got.0 - want).abs() <= 1e-13 * want.abs() && got.1 == 0.0,
                "entry {k}: {ev:?}"
            );
        }
        for lam in ev {
            let (vr, vi) = eigvec(&a, 4, lam).unwrap();
            let res = residual(&a, 4, lam, &vr, &vi);
            assert!(res < 1e-15 * 1e12, "entry {k}, {lam:?}: {res}");
        }
    }
}

/// The same with the fast state coupled weakly both ways, so that the matrix does not fall
/// apart. The values were computed in quadruple precision.
#[test]
fn a_weakly_coupled_fast_state_keeps_the_slow_eigenvalues() {
    let (d, e) = (1e5, 1e10);
    let first = mat([
        [-1e12, 1.0, 0.5 / d, 0.0],
        [1.0, -2.0, 1.0 / d, 0.0],
        [0.5 * d, d, -2.0, d / e],
        [0.0, 0.0, e / d, -2.0],
    ]);
    let last = mat([
        [-2.0, 1.0 / d, 0.0, 1.0],
        [d, -2.0, d / e, 0.5 * d],
        [0.0, e / d, -2.0, 0.0],
        [1.0, 0.5 / d, 0.0, -1e12],
    ]);
    let want = [
        -0.585_786_437_626_176_3,
        -1.999_999_999_999_5,
        -3.414_213_562_373_073_6,
        -1e12,
    ];
    for a in [first, last] {
        let ev = eigenvalues(&a, 4).unwrap();
        for (got, want) in ev.iter().zip(want) {
            assert!(
                (got.0 - want).abs() <= 1e-13 * want.abs() && got.1 == 0.0,
                "{ev:?}"
            );
        }
        for lam in ev {
            let (vr, vi) = eigvec(&a, 4, lam).unwrap();
            let res = residual(&a, 4, lam, &vr, &vi);
            assert!(res < 1e-15 * 1e12, "{lam:?}: {res}");
        }
    }
}

/// A matrix that falls apart into blocks: a chain in which no state is read back. The
/// eigenvalues of such a matrix are its diagonal, whatever the couplings are.
#[test]
fn states_that_nothing_reads_back_have_their_rates_as_eigenvalues() {
    for a in [
        mat([[-1.0, 0.0, 0.0], [1e8, -1e-5, 0.0], [1.0, 1.0, -1e12]]),
        mat([[-1e12, 1.0, 1.0], [0.0, -1e-5, 1e8], [0.0, 0.0, -1.0]]),
    ] {
        let ev = eigenvalues(&a, 3).unwrap();
        assert_eq!(ev, [(-1e-5, 0.0), (-1.0, 0.0), (-1e12, 0.0)]);
        check_residuals(&a, 3);
    }
}
