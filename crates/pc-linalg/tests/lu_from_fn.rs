//! `Lu::from_fn` gives the same bits as `Lu::new` and the same errors in the same order.

use pc_linalg::{LinalgError, Lu};

fn matrix(n: usize) -> Vec<f64> {
    let mut s = 0x1234_5678u64 ^ n as u64;
    (0..n * n)
        .map(|k| {
            s = s.wrapping_add(0x9E37_79B9_7F4A_7C15);
            let mut z = s;
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            z ^= z >> 31;
            let v = (z >> 11) as f64 / (1u64 << 52) as f64 - 1.0;
            if k % (n + 1) == 0 { v * 1e-3 } else { v }
        })
        .collect()
}

#[test]
fn from_fn_matches_new() {
    for n in [1usize, 5, 64, 129, 200] {
        let a = matrix(n);
        let x = Lu::new(&a, n).unwrap();
        let y = Lu::from_fn(n, |i, j| a[i + n * j]).unwrap();
        assert_eq!(x.det().to_bits(), y.det().to_bits());
        assert_eq!(x.min_pivot().to_bits(), y.min_pivot().to_bits());
        let mut b: Vec<f64> = (0..n).map(|i| i as f64 + 0.5).collect();
        let mut c = b.clone();
        x.solve(&mut b).unwrap();
        y.solve(&mut c).unwrap();
        assert!(b.iter().zip(&c).all(|(p, q)| p.to_bits() == q.to_bits()));
        let mut b: Vec<f64> = (0..n).map(|i| 1.0 / (i as f64 + 1.0)).collect();
        let mut c = b.clone();
        x.solve_transpose(&mut b).unwrap();
        y.solve_transpose(&mut c).unwrap();
        assert!(b.iter().zip(&c).all(|(p, q)| p.to_bits() == q.to_bits()));
    }
}

#[test]
fn from_fn_errors() {
    assert_eq!(
        Lu::from_fn(200, |i, j| if i == 3 && j == 7 { f64::NAN } else { 1.0 }).err(),
        Some(LinalgError::NotFinite)
    );
    assert_eq!(
        Lu::from_fn(5, |i, _| (i + 1) as f64).err(),
        Some(LinalgError::Singular)
    );
    let z = Lu::from_fn(0, |_, _| 1.0).unwrap();
    assert_eq!(z.det(), 1.0);
    assert_eq!(z.min_pivot(), f64::INFINITY);
}
