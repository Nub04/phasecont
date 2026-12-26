//! The scaled retry of `Lu` (SPEC section 5, "Scaled retry") on random matrices: a matrix
//! that the plain factorization takes keeps its bits, a singular one still says so, and a
//! regular one whose rows and columns differ in size is solved.

use pc_linalg::{LinalgError, Lu};

struct Rng(u64);
impl Rng {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    /// Uniform in [-1, 1).
    fn unit(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / (1u64 << 52) as f64 - 1.0
    }
    fn below(&mut self, n: u64) -> i32 {
        (self.next_u64() % n) as i32
    }
}

fn pow2(e: i32) -> f64 {
    2f64.powi(e)
}

/// A random n by n matrix with a heavy diagonal, column-major.
fn regular(n: usize, rng: &mut Rng) -> Vec<f64> {
    let mut a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
    for i in 0..n {
        a[i + n * i] += if rng.unit() > 0.0 { 1.0 } else { -1.0 } * n as f64;
    }
    a
}

/// `diag(2^row) A diag(2^col)`.
fn rescaled(a: &[f64], row: &[i32], col: &[i32]) -> Vec<f64> {
    let n = row.len();
    (0..n * n)
        .map(|k| a[k] * pow2(row[k % n]) * pow2(col[k / n]))
        .collect()
}

fn solved(lu: &Lu, b: &[f64], transpose: bool) -> Vec<f64> {
    let mut x = b.to_vec();
    if transpose {
        lu.solve_transpose(&mut x).unwrap();
    } else {
        lu.solve(&mut x).unwrap();
    }
    x
}

fn bits(v: &[f64]) -> Vec<u64> {
    v.iter().map(|x| x.to_bits()).collect()
}

fn max_abs(v: &[f64]) -> f64 {
    v.iter().fold(0.0_f64, |m, x| m.max(x.abs()))
}

#[test]
fn a_matrix_that_factors_today_gives_the_same_bits() {
    let mut rng = Rng(1);
    let mut checked = 0;
    for k in 0..600 {
        let n = 1 + k % 9;
        // Well scaled, then with rows and columns of up to 2^20 apart.
        let span = if k % 2 == 0 { 1 } else { 21 };
        let row: Vec<i32> = (0..n).map(|_| rng.below(span)).collect();
        let col: Vec<i32> = (0..n).map(|_| rng.below(span)).collect();
        let a = rescaled(&regular(n, &mut rng), &row, &col);
        let Ok(plain) = Lu::new_unscaled(&a, n) else {
            continue;
        };
        checked += 1;
        let b: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
        for lu in [
            Lu::new(&a, n).unwrap(),
            Lu::from_fn(n, |i, j| a[i + n * j]).unwrap(),
        ] {
            assert_eq!(lu.det().to_bits(), plain.det().to_bits(), "{k}");
            assert_eq!(lu.min_pivot().to_bits(), plain.min_pivot().to_bits());
            for t in [false, true] {
                assert_eq!(bits(&solved(&lu, &b, t)), bits(&solved(&plain, &b, t)));
            }
        }
    }
    assert!(checked >= 500, "{checked}");
}

/// Badly scaled regular matrices: `diag(2^row) A diag(2^col)` with a well-scaled `A`, in
/// the three forms that the engine meets. The solution, the transposed solution and the
/// determinant are those of `A` with the scales taken out.
#[test]
fn a_badly_scaled_regular_matrix_is_solved() {
    let mut rng = Rng(2);
    let (mut refused_today, mut checked) = (0, 0);
    for k in 0..900 {
        let n = 2 + k % 7;
        let (row, col): (Vec<i32>, Vec<i32>) = match k % 3 {
            // Rates of very different size: rows only.
            0 => {
                let row = (0..n).map(|_| rng.below(61) - 20).collect();
                (row, vec![0; n])
            }
            // Columns only, all of them large.
            1 => {
                let col = (0..n).map(|_| rng.below(61)).collect();
                (vec![0; n], col)
            }
            // Variables in different units: D^-1 A D with two units.
            _ => {
                let u = 24 + rng.below(14);
                let d: Vec<i32> = (0..n).map(|i| if i % 2 == 0 { 0 } else { u }).collect();
                (d.iter().map(|&e| -e).collect(), d)
            }
        };
        let a0 = regular(n, &mut rng);
        let a = rescaled(&a0, &row, &col);
        if Lu::new_unscaled(&a, n).is_err() {
            refused_today += 1;
        }
        let lu = Lu::new(&a, n).unwrap_or_else(|e| panic!("{k}: {e} {row:?} {col:?}"));
        let lu0 = Lu::new_unscaled(&a0, n).unwrap();
        checked += 1;
        let b0: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
        // A x = R b0 has x = C^-1 x0.
        let b: Vec<f64> = b0.iter().zip(&row).map(|(&v, &e)| v * pow2(e)).collect();
        let x = solved(&lu, &b, false);
        let back: Vec<f64> = x.iter().zip(&col).map(|(&v, &e)| v * pow2(e)).collect();
        let x0 = solved(&lu0, &b0, false);
        for i in 0..n {
            assert!(
                (back[i] - x0[i]).abs() <= 1e-9 * max_abs(&x0),
                "{k} solve {i}: {} {}",
                back[i],
                x0[i]
            );
        }
        // A^T y = C b0 has y = R^-1 y0.
        let b: Vec<f64> = b0.iter().zip(&col).map(|(&v, &e)| v * pow2(e)).collect();
        let y = solved(&lu, &b, true);
        let back: Vec<f64> = y.iter().zip(&row).map(|(&v, &e)| v * pow2(e)).collect();
        let y0 = solved(&lu0, &b0, true);
        for i in 0..n {
            assert!(
                (back[i] - y0[i]).abs() <= 1e-9 * max_abs(&y0),
                "{k} transpose {i}: {} {}",
                back[i],
                y0[i]
            );
        }
        let want = lu0.det() * pow2(row.iter().chain(&col).sum());
        assert!(
            (lu.det() - want).abs() <= 1e-9 * want.abs(),
            "{k} det: {} {want}",
            lu.det()
        );
        assert!(lu.min_pivot() > 0.0);
    }
    assert_eq!(checked, 900);
    assert!(refused_today >= 200, "only {refused_today} need the retry");
}

#[test]
fn a_matrix_that_is_singular_by_structure_still_says_so() {
    let mut rng = Rng(3);
    let mut refused = 0;
    for k in 0..400 {
        let n = 2 + k % 7;
        let mut a = regular(n, &mut rng);
        let (p, q) = (k % n, (k + 1) % n);
        match k % 4 {
            0 => (0..n).for_each(|j| a[p + n * j] = 0.0),
            1 => (0..n).for_each(|i| a[i + n * p] = 0.0),
            2 => (0..n).for_each(|j| a[p + n * j] = 4.0 * a[q + n * j]),
            _ => (0..n).for_each(|i| a[i + n * p] = 0.5 * a[i + n * q]),
        }
        let row: Vec<i32> = (0..n).map(|_| rng.below(61) - 30).collect();
        let col: Vec<i32> = (0..n).map(|_| rng.below(31)).collect();
        // Where rounding leaves a pivot of a matrix of proportional rows above the plain
        // threshold (which is relative to the largest pivot, so with rows far apart it
        // happens), nothing changes. The retry runs only where that test refuses, and
        // then refuses too.
        for m in [a.clone(), rescaled(&a, &row, &col)] {
            if Lu::new_unscaled(&m, n).is_ok() {
                assert!(k % 4 >= 2, "an exact zero pivot: {k}");
                continue;
            }
            refused += 1;
            assert_eq!(Lu::new(&m, n).err(), Some(LinalgError::Singular), "{k}");
        }
    }
    assert!(refused >= 550, "{refused}");
}

#[test]
fn a_matrix_that_is_singular_up_to_rounding_still_says_so() {
    let mut rng = Rng(4);
    let mut refused = 0;
    for k in 0..900 {
        let n = 2 + k % 7;
        // Rank n - 1: the product of an n by n-1 and an n-1 by n matrix.
        let b: Vec<f64> = (0..n * (n - 1)).map(|_| rng.unit()).collect();
        let c: Vec<f64> = (0..(n - 1) * n).map(|_| rng.unit()).collect();
        let a: Vec<f64> = (0..n * n)
            .map(|p| {
                (0..n - 1)
                    .map(|l| b[p % n + n * l] * c[l + (n - 1) * (p / n)])
                    .sum()
            })
            .collect();
        let span = [1, 11, 31][k % 3];
        let row: Vec<i32> = (0..n).map(|_| rng.below(span)).collect();
        let col: Vec<i32> = (0..n).map(|_| rng.below(span)).collect();
        let m = rescaled(&a, &row, &col);
        // Where rounding left a pivot above the plain threshold, nothing changes.
        if Lu::new_unscaled(&m, n).is_ok() {
            assert!(Lu::new(&m, n).is_ok());
            continue;
        }
        refused += 1;
        assert_eq!(Lu::new(&m, n).err(), Some(LinalgError::Singular), "{k}");
    }
    assert!(refused >= 600, "{refused}");
}

/// The bordered matrices of a continuation `[[A, b], [c^T, 0]]`: regular although A has
/// rank n - 1, singular when the border does not reach the left null vector.
#[test]
fn bordered_matrices_with_rates_of_very_different_size() {
    let mut rng = Rng(5);
    for k in 0..300 {
        let n = 3 + k % 5;
        // A = diag(rates) with one zero rate, so e_z is both null vectors.
        let z = k % (n - 1);
        let mut a = vec![0.0; n * n];
        let mut rate = vec![0.0; n - 1];
        for (i, r) in rate.iter_mut().enumerate() {
            *r = (1.0 + rng.unit().abs()) * pow2(if i == (z + 1) % (n - 1) { 60 } else { 0 });
            if i == z {
                *r = 0.0;
            }
            a[i + n * i] = *r;
        }
        // Border row and column: generic.
        for i in 0..n - 1 {
            a[i + n * (n - 1)] = 1.0 + rng.unit().abs();
            a[n - 1 + n * i] = 1.0 + rng.unit().abs();
        }
        let lu = Lu::new(&a, n).unwrap_or_else(|e| panic!("{k}: {e}"));
        let x: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
        let b: Vec<f64> = (0..n)
            .map(|i| (0..n).map(|j| a[i + n * j] * x[j]).sum())
            .collect();
        let got = solved(&lu, &b, false);
        for i in 0..n {
            assert!(
                (got[i] - x[i]).abs() <= 1e-9,
                "{k} {i}: {} {}",
                got[i],
                x[i]
            );
        }
        // Without the border entry of row z that row is zero: singular.
        a[z + n * (n - 1)] = 0.0;
        assert_eq!(Lu::new(&a, n).err(), Some(LinalgError::Singular), "{k}");
    }
}

/// A row that is rounding noise, as at a branch point met to rounding, is not scaled up,
/// whatever the other rows are.
#[test]
fn a_noise_row_at_a_branch_point_stays_singular() {
    // Row-major here; `col` turns it into the column-major input.
    let col = |r: [[f64; 3]; 3]| (0..9).map(|k| r[k % 3][k / 3]).collect::<Vec<f64>>();
    let t = 1.0 / 3f64.sqrt();
    for noise in [1e-17, 3e-15, 1e-14] {
        for rate in [1.0, 1e3, 1e16, 1e40] {
            for m in [
                col([
                    [noise, 0.0, 2.0 * noise],
                    [0.0, -rate, 0.0],
                    [0.0, 0.0, 1.0],
                ]),
                col([[noise, 2.0 * noise, noise], [3.0, -rate, 5.0], [t, t, t]]),
            ] {
                // A row of size 1 and noise of 1e-14 are not singular to the plain test.
                if Lu::new_unscaled(&m, 3).is_ok() {
                    continue;
                }
                assert_eq!(
                    Lu::new(&m, 3).err(),
                    Some(LinalgError::Singular),
                    "noise {noise:e} rate {rate:e}"
                );
            }
        }
        assert_eq!(
            Lu::new(&[noise * 1e-2, 0.0, 0.0, 1.0], 2).err(),
            Some(LinalgError::Singular)
        );
    }
}

/// Matrices from the runs that failed, with their determinants and solutions in closed
/// form.
#[test]
fn the_matrices_of_the_failing_runs() {
    let col3 = |r: [[f64; 3]; 3]| (0..9).map(|k| r[k % 3][k / 3]).collect::<Vec<f64>>();
    // x' = mu - x, y' = -e(y - mu): the tangent solve on the line x = y = mu.
    // e^36, the rate exp(40 mu) at mu = 0.9.
    for e in [4311231547115195.0, 1e16, 1e20] {
        let m = col3([[-1.0, 0.0, 1.0], [0.0, -e, e], [1.0, 1.0, 1.0]]);
        assert_eq!(Lu::new_unscaled(&m, 3).err(), Some(LinalgError::Singular));
        let lu = Lu::new(&m, 3).unwrap();
        // det = 3 e, solution (1/3, 1/3, 1/3) of the right-hand side (0, 0, 1).
        assert!((lu.det() / (3.0 * e) - 1.0).abs() < 1e-14, "{}", lu.det());
        for v in solved(&lu, &[0.0, 0.0, 1.0], false) {
            assert!((v - 1.0 / 3.0).abs() < 1e-15, "{v}");
        }
    }
    // The thresholds do not scale with the matrix. The first of these matrices times
    // 2^60 is solved; times 2^-60 two of its rows are below 2^-40 and it stays
    // singular.
    let m = col3([[-1.0, 0.0, 1.0], [0.0, -1e16, 1e16], [1.0, 1.0, 1.0]]);
    let up: Vec<f64> = m.iter().map(|v| v * pow2(60)).collect();
    let lu = Lu::new(&up, 3).unwrap();
    assert!(
        (lu.det() / (3e16 * pow2(180)) - 1.0).abs() < 1e-14,
        "{}",
        lu.det()
    );
    let down: Vec<f64> = m.iter().map(|v| v * pow2(-60)).collect();
    assert_eq!(Lu::new(&down, 3).err(), Some(LinalgError::Singular));
    // x' = (mu-1)x - x^2, y' = -1e20 y at x = y = 0, mu = 0.2: det = (mu-1)(-1e20).
    let m = col3([[-0.8, 0.0, 0.0], [0.0, -1e20, 0.0], [0.0, 0.0, 1.0]]);
    let lu = Lu::new(&m, 3).unwrap();
    assert!((lu.det() / 0.8e20 - 1.0).abs() < 1e-15);
    // The smallest pivot of the unscaled matrix, not of the scaled one.
    assert!((lu.min_pivot() - 0.8).abs() < 1e-15, "{}", lu.min_pivot());
    // A swap with unequal row scales: rows (1e-3, 1) and (1e20, 2e20).
    let lu = Lu::new(&[1e-3, 1e20, 1.0, 2e20], 2).unwrap();
    assert!((lu.min_pivot() - 0.998).abs() < 1e-12, "{}", lu.min_pivot());
    assert!((lu.det() / -0.998e20 - 1.0).abs() < 1e-12, "{}", lu.det());
    // The Hopf normal form with y in units of 1/a: det = mu^2 + 1 for every a.
    let lu = Lu::new(&[0.0, 1e-8, -1e8, 0.0], 2).unwrap();
    assert!((lu.det() - 1.0).abs() < 1e-15, "{}", lu.det());
}

/// The limit of the retry: a row below 2^-40 of its own size is not scaled up, so a model
/// with one rate 1e-16 beside a rate 1 is refused as before.
#[test]
fn a_row_at_rounding_level_is_not_scaled_up() {
    let col3 = |r: [[f64; 3]; 3]| (0..9).map(|k| r[k % 3][k / 3]).collect::<Vec<f64>>();
    let m = col3([[-1.0, 0.0, 1.0], [0.0, -1e-16, 1e-16], [1.0, 1.0, 1.0]]);
    assert_eq!(Lu::new(&m, 3).err(), Some(LinalgError::Singular));
}

/// Matrices of rank n-1, the product of an n by n-1 and an n-1 by n matrix, with rows and
/// columns in units from 1e-9 to 1e9. Where the plain factorization refuses one, the scaled
/// retry does too.
#[test]
fn the_retry_takes_no_rank_deficient_matrix_in_units_far_apart() {
    let mut rng = Rng(9);
    let (mut refused, mut taken) = (0, Vec::new());
    for k in 0..1000 {
        let n = 2 + k % 7;
        let left: Vec<f64> = (0..n * (n - 1)).map(|_| rng.unit()).collect();
        let right: Vec<f64> = (0..(n - 1) * n).map(|_| rng.unit()).collect();
        let row: Vec<f64> = (0..n).map(|_| 10f64.powi(rng.below(19) - 9)).collect();
        let col: Vec<f64> = (0..n).map(|_| 10f64.powi(rng.below(19) - 9)).collect();
        let a: Vec<f64> = (0..n * n)
            .map(|e| {
                let (i, j) = (e % n, e / n);
                let v: f64 = (0..n - 1)
                    .map(|m| left[i + n * m] * right[m + (n - 1) * j])
                    .sum();
                row[i] * v * col[j]
            })
            .collect();
        if Lu::new_unscaled(&a, n).is_err() {
            refused += 1;
            if Lu::new(&a, n).is_ok() {
                taken.push((k, n));
            }
        }
    }
    assert!(refused > 800, "{refused}");
    assert!(
        taken.is_empty(),
        "{} of {refused} taken: {taken:?}",
        taken.len()
    );
}
