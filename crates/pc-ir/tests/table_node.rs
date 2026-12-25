//! The segment that a table lookup takes at a node (docs/language.md: the slope at an
//! interior node is the slope of the segment to the right).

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
                if x.mul_add(n, -kw) != 0.0 {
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
