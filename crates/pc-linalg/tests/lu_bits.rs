//! Bit pins for the dense LU: det, min pivot, solve and transpose solve hashed per size.
//! The constants were captured before the packed-storage change on the development
//! machine. As in `pc-engine/tests/hopf_curve_pin.rs`, they are not compared when `CI` is
//! set: faer picks its matrix product kernels by CPU, so other runners give other last bits.
//! The `bits` job of ci.yml compares these hashes with the last release on each runner.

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
    fn unit(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / (1u64 << 52) as f64 - 1.0
    }
}

fn fnv(h: &mut u64, x: f64) {
    for b in x.to_bits().to_le_bytes() {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
}

const SIZES: [usize; 19] = [
    1, 2, 3, 4, 5, 8, 15, 16, 17, 31, 63, 64, 65, 100, 127, 129, 200, 300, 450,
];

fn matrix(n: usize) -> Vec<f64> {
    let mut rng = Rng(0x1234_5678 ^ n as u64);
    let mut a: Vec<f64> = (0..n * n).map(|_| rng.unit()).collect();
    // Small diagonal entries force row swaps.
    for j in 0..n {
        a[n * j + j] *= 1e-3;
    }
    a
}

fn hash_for(n: usize) -> u64 {
    let a = matrix(n);
    let lu = Lu::new(&a, n).unwrap();
    let mut h = 0xCBF2_9CE4_8422_2325u64;
    fnv(&mut h, lu.det());
    fnv(&mut h, lu.min_pivot());
    let mut rng = Rng(77 + n as u64);
    for _ in 0..2 {
        let mut b: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
        lu.solve(&mut b).unwrap();
        b.iter().for_each(|&x| fnv(&mut h, x));
        let mut c: Vec<f64> = (0..n).map(|_| rng.unit()).collect();
        lu.solve_transpose(&mut c).unwrap();
        c.iter().for_each(|&x| fnv(&mut h, x));
    }
    h
}

const PINS: [u64; 19] = [
    0xa76d452617c15a96,
    0x44006c3aa6216a3b,
    0x8b80396759d15f8f,
    0xb9bd5e077691dc45,
    0x46d0d9aa43be6e5b,
    0xd25a10bb9e086ce4,
    0x26b112d3cb27fc41,
    0x22bfdf45d720908c,
    0x0a9e84f65abf2a14,
    0x0397e695bddb486f,
    0x6dc27b897e65be38,
    0x6d2c900cf678349c,
    0xdf00766875c7507e,
    0x0c8f6ee3b8290b79,
    0x11b7bf97fbe51239,
    0x1a430ecfccc5ae65,
    0x79a3d590d0387c7a,
    0xdba9c4112cd3bab4,
    0x6242043c2b13983f,
];

#[test]
fn lu_bits_match_base() {
    let got: Vec<u64> = SIZES.iter().map(|&n| hash_for(n)).collect();
    if std::env::var("PIN_PRINT").is_ok() {
        println!("PINS = {got:#018x?}");
    }
    if std::env::var_os("CI").is_some() {
        eprintln!("PINS {got:#018x?} not compared on CI");
        return;
    }
    assert_eq!(got, PINS.to_vec());
}

#[test]
fn error_variants_and_order() {
    assert_eq!(Lu::new(&[1.0; 3], 2).err(), Some(LinalgError::BadShape));
    let mut a = matrix(200);
    a[5] = f64::NAN;
    assert_eq!(Lu::new(&a, 200).err(), Some(LinalgError::NotFinite));
    let n = 5;
    let r: Vec<f64> = (0..n * n).map(|k| ((k % n) + 1) as f64).collect();
    assert_eq!(Lu::new(&r, n).err(), Some(LinalgError::Singular));
    let l0 = Lu::new(&[], 0).unwrap();
    assert_eq!(l0.det(), 1.0);
    assert_eq!(l0.min_pivot(), f64::INFINITY);
    let mut e: [f64; 0] = [];
    l0.solve(&mut e).unwrap();
}
