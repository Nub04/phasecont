//! The segment that a table lookup takes at a node (crates/pc-ode/docs/language.md: the
//! slope at an interior node is the slope of the segment to the right).

use pc_ir::math::{table, table_slope};

/// A block of `npts` points of t^2 on `[lo, hi]`, so that every segment has its own slope.
fn squares(npts: usize, lo: f64, hi: f64) -> Vec<f64> {
    let dx = (hi - lo) / (npts - 1) as f64;
    let mut block = vec![npts as f64, lo, hi];
    block.extend((0..npts).map(|i| {
        let t = lo + i as f64 * dx;
        t * t
    }));
    block
}

fn slope_of(block: &[f64], i: usize) -> f64 {
    let dx = (block[2] - block[1]) / (block[0] - 1.0);
    (block[4 + i] - block[3 + i]) / dx
}

fn value_of(block: &[f64], i: usize, x: f64) -> f64 {
    let dx = (block[2] - block[1]) / (block[0] - 1.0);
    let xi = block[1] + i as f64 * dx;
    block[3 + i] + (x - xi) * (block[4 + i] - block[3 + i]) / dx
}

#[test]
fn node_7_of_15_points_on_0_to_9_takes_the_right_segment() {
    let t = squares(15, 0.0, 9.0);
    assert_eq!(table_slope(&t, 4.5), slope_of(&t, 7));
    assert!((table_slope(&t, 4.5) - 9.642857142857142).abs() < 1e-12);
    assert!((table(&t, 4.5) - 20.25).abs() < 1e-13);
}

#[test]
fn every_node_that_is_a_float_takes_the_segment_to_the_right() {
    let mut nodes = 0;
    for width in 1..=40_u32 {
        for npts in 2..=64_usize {
            let t = squares(npts, 0.0, f64::from(width));
            let n = (npts - 1) as f64;
            for k in 0..npts {
                let kw = (k as u32 * width) as f64;
                let x = kw / n;
                // Only where x is the node itself and not its rounding.
                if libm::fma(x, n, -kw) != 0.0 {
                    continue;
                }
                nodes += 1;
                let i = k.min(npts - 2);
                assert_eq!(
                    table_slope(&t, x).to_bits(),
                    slope_of(&t, i).to_bits(),
                    "npts={npts} hi={width} node {k}"
                );
            }
        }
    }
    assert!(nodes > 10_000, "{nodes}");
}

#[test]
fn a_float_just_under_a_node_keeps_the_left_segment() {
    // 0.3, 0.6 and 0.7 as floats lie below 3/10, 6/10 and 7/10.
    let t = squares(11, 0.0, 1.0);
    for (x, i) in [(0.3, 2), (0.6, 5), (0.7, 6)] {
        assert_eq!(
            table_slope(&t, x).to_bits(),
            slope_of(&t, i).to_bits(),
            "{x}"
        );
    }
}

/// `v` as an integer times 2^e.
fn parts(v: f64) -> (i128, i32) {
    let b = v.to_bits();
    let exp = ((b >> 52) & 0x7ff) as i32;
    let frac = i128::from(b & ((1 << 52) - 1));
    let m = if exp == 0 { frac } else { frac | (1 << 52) };
    (if v < 0.0 { -m } else { m }, exp.max(1) - 1075)
}

/// Whether `n (x - lo) >= k (hi - lo)` in integers, or `None` where they do not fit.
fn at_or_above(x: f64, lo: f64, hi: f64, n: i128, k: i128) -> Option<bool> {
    let v = [parts(x), parts(lo), parts(hi)];
    let low = v.iter().filter(|p| p.0 != 0).map(|p| p.1).min()?;
    let mut w = [0_i128; 3];
    for (w, (m, e)) in w.iter_mut().zip(v) {
        if m != 0 {
            if e - low > 60 {
                return None;
            }
            *w = m << (e - low);
        }
    }
    Some(n * (w[0] - w[1]) >= k * (w[2] - w[1]))
}

/// A float `steps` floats away from `x`.
fn floats_away(mut x: f64, steps: i32) -> f64 {
    for _ in 0..steps.abs() {
        x = if steps > 0 {
            x.next_up()
        } else {
            x.next_down()
        };
    }
    x
}

#[test]
fn at_the_nodes_the_segment_is_that_of_the_exact_comparison() {
    let ends = [
        (0.0, 1.0),
        (0.0, 9.0),
        (-3.0, 7.5),
        (0.1, 1.0),
        (-0.7, 0.3),
        (1e-3, 1e3),
        (5.0, 5.1),
        (-100.0, -1.0 / 3.0),
    ];
    let (mut checked, mut moved) = (0, 0);
    for npts in 2..=64_usize {
        for (lo, hi) in ends {
            let t = squares(npts, lo, hi);
            let n = (npts - 1) as f64;
            for node in 0..npts {
                let near = lo + node as f64 * (hi - lo) / n;
                for steps in -4..=4 {
                    let x = floats_away(near, steps);
                    let (v, s, i) = by_quotient(&t, x);
                    let Some(up) = at_or_above(x, lo, hi, npts as i128 - 1, i as i128 + 1) else {
                        continue;
                    };
                    checked += 1;
                    let (v, s) = if up && i < npts - 2 {
                        moved += 1;
                        (value_of(&t, i + 1, x), slope_of(&t, i + 1))
                    } else {
                        (v, s)
                    };
                    assert_eq!(table_slope(&t, x).to_bits(), s.to_bits(), "{npts} {x:e}");
                    assert_eq!(table(&t, x).to_bits(), v.to_bits(), "{npts} {x:e}");
                }
            }
        }
    }
    assert!(checked > 100_000 && moved > 100, "{checked} {moved}");
}

#[test]
fn a_node_whose_distance_from_the_left_end_rounds_takes_the_right_segment() {
    // Both are nodes of the two ends as floats, and x - lo rounds.
    for (npts, lo, hi, x, i) in [
        (34, 0.1, 1.0, 0.181_818_181_818_181_82, 3),
        (10, -0.7, 0.3, 0.077_777_777_777_777_78, 7),
    ] {
        let t = squares(npts, lo, hi);
        assert_eq!(
            table_slope(&t, x).to_bits(),
            slope_of(&t, i).to_bits(),
            "{x}"
        );
    }
    // One float below node 15 (5.75), where x - lo rounds up to the node.
    let t = squares(19, -3.0, 7.5);
    let x = 5.749_999_999_999_999;
    assert!(x < 5.75);
    assert_eq!(table_slope(&t, x).to_bits(), slope_of(&t, 14).to_bits());
}

#[test]
fn ranges_near_the_limits_of_a_double_take_the_exact_segment_too() {
    // There the products of the exact comparison overflow, or their errors are no doubles.
    let (mut checked, mut moved) = (0, 0);
    for (npts, lo, hi) in [
        (101_usize, 0.0, 1.0e307),
        (15, 0.0, 1.0e308),
        (101, -5.0e307, 5.0e307),
        (15, 0.0, 1.0e-300),
        (101, 1.0e-300, 2.0e-300),
        (15, 0.0, 1.0e-320),
    ] {
        let mut t = vec![npts as f64, lo, hi];
        t.extend((0..npts).map(|i| (i * i) as f64));
        let n = (npts - 1) as f64;
        for node in 0..npts {
            let near = lo + node as f64 * ((hi - lo) / n);
            for steps in -4..=4 {
                let x = floats_away(near, steps);
                let (v, s, i) = by_quotient(&t, x);
                let Some(up) = at_or_above(x, lo, hi, npts as i128 - 1, i as i128 + 1) else {
                    continue;
                };
                // A table whose step is no normal number has lost its digits already.
                if !((hi - lo) / n).is_normal() {
                    continue;
                }
                checked += 1;
                let (v, s) = if up && i < npts - 2 {
                    moved += 1;
                    (value_of(&t, i + 1, x), slope_of(&t, i + 1))
                } else {
                    (v, s)
                };
                assert_eq!(table_slope(&t, x).to_bits(), s.to_bits(), "{hi:e} {x:e}");
                assert_eq!(table(&t, x).to_bits(), v.to_bits(), "{hi:e} {x:e}");
            }
        }
    }
    assert!(checked > 2000 && moved > 0, "{checked} {moved}");
}

#[test]
fn an_end_far_smaller_than_the_other_does_not_hide_a_node() {
    // Node 7 of 15 points on [-1e-300, 9] lies below 4.5 by half of 1e-300.
    let t = squares(15, -1.0e-300, 9.0);
    assert_eq!(table_slope(&t, 4.5).to_bits(), slope_of(&t, 7).to_bits());
}

/// The lookup as it was before the node rule: the segment of the rounded quotient.
fn by_quotient(block: &[f64], x: f64) -> (f64, f64, usize) {
    let npts = block[0] as usize;
    let (lo, hi) = (block[1], block[2]);
    let dx = (hi - lo) / (npts - 1) as f64;
    let i = ((x - lo) / dx).floor().clamp(0.0, (npts - 2) as f64) as usize;
    let xi = lo + i as f64 * dx;
    let (y0, y1) = (block[3 + i], block[4 + i]);
    (y0 + (x - xi) * (y1 - y0) / dx, (y1 - y0) / dx, i)
}

#[test]
fn away_from_the_nodes_every_bit_stays() {
    let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
    let mut unit = move || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 11) as f64 * (1.0 / (1_u64 << 53) as f64)
    };
    for npts in [2_usize, 3, 11, 15, 101, 1000] {
        for (lo, hi) in [(0.0, 1.0), (0.0, 9.0), (-3.0, 7.5), (1e-3, 1e3)] {
            let t = squares(npts, lo, hi);
            for _ in 0..2000 {
                let x = lo - 1.0 + unit() * (hi - lo + 2.0);
                let pos = (x - lo) / (hi - lo) * (npts - 1) as f64;
                if (pos - pos.round()).abs() < 1e-9 {
                    continue;
                }
                let (v, s, _) = by_quotient(&t, x);
                assert_eq!(table(&t, x).to_bits(), v.to_bits(), "x={x}");
                assert_eq!(table_slope(&t, x).to_bits(), s.to_bits(), "x={x}");
            }
        }
    }
    for x in [f64::INFINITY, f64::NEG_INFINITY, -1e308, 1e308] {
        let t = squares(11, 0.0, 1.0);
        let (v, s, _) = by_quotient(&t, x);
        assert_eq!(table(&t, x).to_bits(), v.to_bits(), "x={x}");
        assert_eq!(table_slope(&t, x).to_bits(), s.to_bits(), "x={x}");
    }
}

#[test]
fn a_table_whose_ends_run_backwards_keeps_the_segment_of_the_quotient() {
    for npts in [3_usize, 15, 101] {
        for (lo, hi) in [(9.0, 0.0), (1.0, -0.7)] {
            let t = squares(npts, lo, hi);
            let n = (npts - 1) as f64;
            for node in 0..npts {
                let near = lo + node as f64 * (hi - lo) / n;
                for steps in -4..=4 {
                    let x = floats_away(near, steps);
                    let (v, s, _) = by_quotient(&t, x);
                    assert_eq!(table_slope(&t, x).to_bits(), s.to_bits(), "{x:e}");
                    assert_eq!(table(&t, x).to_bits(), v.to_bits(), "{x:e}");
                }
            }
        }
    }
}
