//! `eigenvalues`, `eigvec`, `null_right` and `null_left` against matrices whose
//! eigenvalues and eigenvectors are known in closed form (math audit tests A3, A6 to A11).
//! Matrices are written row by row and stored column-major, as the API takes them.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_linalg::{eigenvalues, eigvec, null_left, null_right};

/// Column-major storage of the row-major `rows`.
fn mat(rows: &[&[f64]]) -> (Vec<f64>, usize) {
    let n = rows.len();
    let mut a = vec![0.0; n * n];
    for (i, r) in rows.iter().enumerate() {
        assert_eq!(r.len(), n);
        for (j, v) in r.iter().enumerate() {
            a[i + n * j] = *v;
        }
    }
    (a, n)
}

/// `max_i |((A - lambda I) v)_i|` for the complex vector `v = (re, im)`.
fn residual(a: &[f64], n: usize, lam: (f64, f64), v: &(Vec<f64>, Vec<f64>)) -> f64 {
    let mut worst = 0.0_f64;
    for i in 0..n {
        let (mut r, mut m) = (0.0, 0.0);
        for j in 0..n {
            r += a[i + n * j] * v.0[j];
            m += a[i + n * j] * v.1[j];
        }
        // lambda v = (lr vr - li vi) + i (lr vi + li vr)
        r -= lam.0 * v.0[i] - lam.1 * v.1[i];
        m -= lam.0 * v.1[i] + lam.1 * v.0[i];
        worst = worst.max(r.hypot(m));
    }
    worst
}

/// `|<w, v>|` with `w` real and `v` complex: the modulus of `sum w_i v_i`.
fn overlap(w: &[f64], v: &(Vec<f64>, Vec<f64>)) -> f64 {
    let re: f64 = w.iter().zip(&v.0).map(|(a, b)| a * b).sum();
    let im: f64 = w.iter().zip(&v.1).map(|(a, b)| a * b).sum();
    re.hypot(im)
}

fn norm2(v: &(Vec<f64>, Vec<f64>)) -> f64 {
    v.0.iter().chain(&v.1).map(|x| x * x).sum::<f64>().sqrt()
}

fn assert_eigs(got: &[(f64, f64)], want: &[(f64, f64)], tol: f64, what: &str) {
    assert_eq!(got.len(), want.len(), "{what}: {got:?}");
    for (g, w) in got.iter().zip(want) {
        assert!(
            (g.0 - w.0).abs() <= tol && (g.1 - w.1).abs() <= tol,
            "{what}: got {got:?}, want {want:?}"
        );
    }
}

const R2: f64 = std::f64::consts::SQRT_2;

/// A3. `[[-2,1],[1,-2]]`: `J (1,1) = (-1,-1)` and `J (1,-1) = (-3,3)`, so the eigenvalues
/// are -1 and -3 with the eigenvectors (1,1)/sqrt 2 and (1,-1)/sqrt 2.
#[test]
fn stable_node_eigenpairs() {
    let (a, n) = mat(&[&[-2.0, 1.0], &[1.0, -2.0]]);
    assert_eigs(
        &eigenvalues(&a, n).unwrap(),
        &[(-1.0, 0.0), (-3.0, 0.0)],
        1e-12,
        "A3",
    );
    for (lam, w) in [(-1.0, [1.0, 1.0]), (-3.0, [1.0, -1.0])] {
        let v = eigvec(&a, n, (lam, 0.0)).unwrap();
        assert!(residual(&a, n, (lam, 0.0), &v) <= 1e-12, "{lam}");
        assert!((norm2(&v) - 1.0).abs() <= 1e-14);
        let o = overlap(&[w[0] / R2, w[1] / R2], &v);
        assert!((1.0 - o).abs() <= 1e-12, "{lam}: overlap {o}");
        assert!(v.1.iter().all(|x| x.abs() <= 1e-14), "{lam}: {v:?}");
    }
}

/// A6. `-2 I`: the double eigenvalue -2 has the whole plane as eigenspace, so any unit
/// real vector is correct. `diag(1,1,2)` and `I + q q^T` (`q = (1,2,2)/3`, `|q| = 1`, so
/// `A q = 2 q` and `A w = w` for `w` orthogonal to `q`) have a repeated real eigenvalue 1
/// whose eigenvector must be real.
#[test]
fn repeated_real_eigenvalues_have_real_eigenvectors() {
    let (a, n) = mat(&[&[-2.0, 0.0], &[0.0, -2.0]]);
    assert_eigs(
        &eigenvalues(&a, n).unwrap(),
        &[(-2.0, 0.0), (-2.0, 0.0)],
        1e-14,
        "-2I",
    );
    let v = eigvec(&a, n, (-2.0, 0.0)).unwrap();
    assert!(residual(&a, n, (-2.0, 0.0), &v) <= 1e-12);
    assert!(v.1.iter().all(|x| x.abs() <= 1e-14), "{v:?}");

    let (d, n) = mat(&[&[1.0, 0.0, 0.0], &[0.0, 1.0, 0.0], &[0.0, 0.0, 2.0]]);
    let v = eigvec(&d, n, (1.0, 0.0)).unwrap();
    assert!(residual(&d, n, (1.0, 0.0), &v) <= 1e-12);
    assert!(v.1.iter().all(|x| x.abs() <= 1e-14), "diag(1,1,2): {v:?}");
    // The eigenvector of 1 has no e3 component.
    assert!(v.0[2].abs() <= 1e-12, "{v:?}");

    let q = [1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0];
    let mut r = vec![0.0; 9];
    for i in 0..3 {
        for j in 0..3 {
            r[i + 3 * j] = f64::from(u8::from(i == j)) + q[i] * q[j];
        }
    }
    assert_eigs(
        &eigenvalues(&r, 3).unwrap(),
        &[(2.0, 0.0), (1.0, 0.0), (1.0, 0.0)],
        1e-12,
        "I + q q^T",
    );
    let v = eigvec(&r, 3, (1.0, 0.0)).unwrap();
    assert!(residual(&r, 3, (1.0, 0.0), &v) <= 1e-12, "{v:?}");
    assert!(v.1.iter().all(|x| x.abs() <= 1e-14), "I + q q^T: {v:?}");
    assert!(overlap(&q, &v) <= 1e-12, "{v:?}");
    let v = eigvec(&r, 3, (2.0, 0.0)).unwrap();
    assert!(residual(&r, 3, (2.0, 0.0), &v) <= 1e-12);
    assert!((1.0 - overlap(&q, &v)).abs() <= 1e-12);
}

/// A7. The Jordan block `[[-2,1],[0,-2]]` has the eigenvalue -2 twice and the single
/// eigenvector (1,0). A defective eigenvalue moves by about `sqrt(eps) |A|`, which is
/// 3e-8, so 1e-6 leaves room. `(A + 2I) v = (v_2, 0)`, so the residual at -2 is `|v_2|`.
#[test]
fn jordan_block_eigenpair() {
    let (a, n) = mat(&[&[-2.0, 1.0], &[0.0, -2.0]]);
    assert_eigs(
        &eigenvalues(&a, n).unwrap(),
        &[(-2.0, 0.0), (-2.0, 0.0)],
        1e-6,
        "Jordan",
    );
    let v = eigvec(&a, n, (-2.0, 0.0)).unwrap();
    assert!(residual(&a, n, (-2.0, 0.0), &v) <= 1e-7, "{v:?}");
    assert!((1.0 - overlap(&[1.0, 0.0], &v)).abs() <= 1e-7, "{v:?}");
    // The zero matrix has 0, 0 and every unit vector as an eigenvector; n = 1 is trivial.
    let z = vec![0.0; 4];
    assert_eigs(&eigenvalues(&z, 2).unwrap(), &[(0.0, 0.0); 2], 0.0, "zero");
    let v = eigvec(&z, 2, (0.0, 0.0)).unwrap();
    assert!((norm2(&v) - 1.0).abs() <= 1e-14);
    assert_eigs(
        &eigenvalues(&[-3.5], 1).unwrap(),
        &[(-3.5, 0.0)],
        0.0,
        "n=1",
    );
    let v = eigvec(&[-3.5], 1, (-3.5, 0.0)).unwrap();
    assert_eq!((v.0[0].abs(), v.1[0]), (1.0, 0.0));
}

/// A8. `[[1,1],[1,1]]` has the eigenvalues 2 and 0, with (1,1)/sqrt 2 and (1,-1)/sqrt 2.
/// The right and left null vectors of the singular matrix are (1,-1)/sqrt 2 up to sign
/// (the matrix is symmetric). `[[0,0],[0,-1]]` has the eigenvalues 0 and -1.
#[test]
fn zero_eigenvalue_and_null_vectors() {
    let (a, n) = mat(&[&[1.0, 1.0], &[1.0, 1.0]]);
    assert_eigs(
        &eigenvalues(&a, n).unwrap(),
        &[(2.0, 0.0), (0.0, 0.0)],
        1e-12,
        "A8 ii",
    );
    let v = eigvec(&a, n, (0.0, 0.0)).unwrap();
    assert!(residual(&a, n, (0.0, 0.0), &v) <= 1e-12);
    assert!((1.0 - overlap(&[1.0 / R2, -1.0 / R2], &v)).abs() <= 1e-12);
    for vec in [
        null_right(&a, n, n, 1).unwrap(),
        null_left(&a, n, n, 1).unwrap(),
    ] {
        let q = &vec[0];
        assert!((q.iter().map(|x| x * x).sum::<f64>() - 1.0).abs() <= 1e-14);
        let res = (a[0] * q[0] + a[2] * q[1])
            .abs()
            .max((a[1] * q[0] + a[3] * q[1]).abs());
        assert!(res <= 1e-12, "{q:?}");
        assert!((1.0 - ((q[0] - q[1]) / R2).abs()).abs() <= 1e-12, "{q:?}");
    }
    let (b, n) = mat(&[&[0.0, 0.0], &[0.0, -1.0]]);
    assert_eigs(
        &eigenvalues(&b, n).unwrap(),
        &[(0.0, 0.0), (-1.0, 0.0)],
        1e-14,
        "A8 i",
    );
}

/// Rotation by `theta` about the axis `(1,1,1)/sqrt 3` (Rodrigues), column-major.
fn rotation(theta: f64) -> Vec<f64> {
    let k = [1.0 / 3.0_f64.sqrt(); 3];
    let (c, s) = (theta.cos(), theta.sin());
    let kx = [[0.0, -k[2], k[1]], [k[2], 0.0, -k[0]], [-k[1], k[0], 0.0]];
    let mut r = vec![0.0; 9];
    for i in 0..3 {
        for j in 0..3 {
            r[i + 3 * j] = c * f64::from(u8::from(i == j)) + s * kx[i][j] + (1.0 - c) * k[i] * k[j];
        }
    }
    r
}

fn matmul(a: &[f64], b: &[f64], n: usize) -> Vec<f64> {
    let mut c = vec![0.0; n * n];
    for i in 0..n {
        for j in 0..n {
            c[i + n * j] = (0..n).map(|k| a[i + n * k] * b[k + n * j]).sum();
        }
    }
    c
}

fn transpose(a: &[f64], n: usize) -> Vec<f64> {
    let mut t = vec![0.0; n * n];
    for i in 0..n {
        for j in 0..n {
            t[j + n * i] = a[i + n * j];
        }
    }
    t
}

/// A9. `[[-1,-2,0],[2,-1,0],[0,0,3]]` has the block eigenvalues -1 +- 2i (for the
/// vector (1,-i,0): row 1 gives -1 + 2i = (-1+2i) * 1 and row 2 gives 2 + i = (-1+2i)(-i))
/// and the real eigenvalue 3 with e3. The order is real part descending, then imaginary
/// part descending. A rotation `Q J Q^T` has the same eigenvalues.
#[test]
fn three_by_three_with_a_complex_pair() {
    let (a, n) = mat(&[&[-1.0, -2.0, 0.0], &[2.0, -1.0, 0.0], &[0.0, 0.0, 3.0]]);
    let want = [(3.0, 0.0), (-1.0, 2.0), (-1.0, -2.0)];
    assert_eigs(&eigenvalues(&a, n).unwrap(), &want, 1e-12, "A9");
    let q = rotation(0.7);
    let b = matmul(&matmul(&q, &a, 3), &transpose(&q, 3), 3);
    assert_eigs(&eigenvalues(&b, 3).unwrap(), &want, 1e-12, "Q J Q^T");
    // The eigenvector of -1 + 2i of J is (1,-i,0)/sqrt 2 up to a complex phase: the
    // modulus of <w, v> is 1, with w = (1, -i, 0)/sqrt 2 (conjugate on the left).
    let v = eigvec(&a, n, (-1.0, 2.0)).unwrap();
    assert!(residual(&a, n, (-1.0, 2.0), &v) <= 1e-12, "{v:?}");
    let (mut re, mut im) = (0.0, 0.0);
    // conj(w) = (1, i, 0)/sqrt 2: (1)(vr + i vi) + (i)(vr2 + i vi2)
    re += v.0[0] - v.1[1];
    im += v.1[0] + v.0[1];
    assert!((1.0 - re.hypot(im) / R2).abs() <= 1e-12, "{v:?}");
    let v = eigvec(&b, 3, (3.0, 0.0)).unwrap();
    assert!(residual(&b, 3, (3.0, 0.0), &v) <= 1e-12);
    // Q e3 is the third column of Q.
    let e3 = [q[6], q[7], q[8]];
    assert!((1.0 - overlap(&e3, &v)).abs() <= 1e-12, "{v:?}");
}

/// A10. A symmetric matrix `R diag(-1e6, -1e-6) R^T` has these eigenvalues; rounding of
/// the entries moves them by at most `eps * 1e6 = 2e-10`. The triangular matrix
/// `[[-1e6, 1], [0, -1e-6]]` has its diagonal as eigenvalues, and for -1e-6 the
/// eigenvector `(1, 1e6 - 1e-6)/norm`, i.e. (1e-6, 1) normalized.
#[test]
fn stiff_spread() {
    let (c, s) = (30.0_f64.to_radians().cos(), 30.0_f64.to_radians().sin());
    let (d1, d2) = (-1e6, -1e-6);
    let (p, q, r) = (
        c * c * d1 + s * s * d2,
        c * s * (d1 - d2),
        s * s * d1 + c * c * d2,
    );
    let sym = vec![p, q, q, r];
    let ev = eigenvalues(&sym, 2).unwrap();
    assert!((ev[0].0 - d2).abs() <= 1e-9 && ev[0].1 == 0.0, "{ev:?}");
    assert!(
        (ev[1].0 - d1).abs() <= 1e-9 * 1e6 && ev[1].1 == 0.0,
        "{ev:?}"
    );
    let v = eigvec(&sym, 2, (d2, 0.0)).unwrap();
    assert!(residual(&sym, 2, (d2, 0.0), &v) <= 1e-12 * 1e6, "{v:?}");

    let (t, n) = mat(&[&[-1e6, 1.0], &[0.0, -1e-6]]);
    let ev = eigenvalues(&t, n).unwrap();
    assert!(
        (ev[0].0 + 1e-6).abs() <= 1e-9 && (ev[1].0 + 1e6).abs() <= 1e-3,
        "{ev:?}"
    );
    let v = eigvec(&t, n, (-1e-6, 0.0)).unwrap();
    assert!(residual(&t, n, (-1e-6, 0.0), &v) <= 1e-12 * 1e6, "{v:?}");
    let w = [1.0 / (1.0 + 1e12_f64).sqrt(), 1e6 / (1.0 + 1e12_f64).sqrt()];
    assert!((1.0 - overlap(&w, &v)).abs() <= 1e-9, "{v:?}");
}

/// A11. `[[0,1],[1,0]]` has the eigenvalue -1 with (1,-1)/sqrt 2 up to sign. Equal real
/// parts are ordered by the imaginary part, descending, and a repeated real eigenvalue is
/// listed twice. The documented order (real part descending) is what callers search by.
#[test]
fn ties_and_order() {
    let (a, n) = mat(&[&[0.0, 1.0], &[1.0, 0.0]]);
    let v = eigvec(&a, n, (-1.0, 0.0)).unwrap();
    assert!(residual(&a, n, (-1.0, 0.0), &v) <= 1e-12);
    assert!((norm2(&v) - 1.0).abs() <= 1e-14);
    assert!((1.0 - overlap(&[1.0 / R2, -1.0 / R2], &v)).abs() <= 1e-12);
    let (b, n) = mat(&[&[-1.0, -3.0], &[3.0, -1.0]]);
    assert_eigs(
        &eigenvalues(&b, n).unwrap(),
        &[(-1.0, 3.0), (-1.0, -3.0)],
        1e-12,
        "equal real parts",
    );
    let (c, n) = mat(&[&[0.0, -1.0], &[1.0, 0.0]]);
    let ev = eigenvalues(&c, n).unwrap();
    assert_eq!((ev[0].0, ev[0].1), (0.0, 1.0));
    assert_eq!((ev[1].0, ev[1].1), (0.0, -1.0));
    let (d, n) = mat(&[&[1.0, 0.0], &[0.0, 1.0]]);
    assert_eq!(eigenvalues(&d, n).unwrap(), vec![(1.0, 0.0), (1.0, 0.0)]);
}
