//! Bit pins for the PD and NS curves of cycles: every point, special point and stop reason
//! of six runs hashed with FNV-1a over the debug text (shortest round-trip floats) and over
//! the bits of u, alpha, the multipliers and the codim-2 tests. The hashes were recorded on
//! the tree before PD and NS curves kept the factorization of N across `state_jacobian` and
//! `accept`, and again for 1.1.1, whose repair of the coefficients moves only the values of
//! the codim-2 tests (by at most 2.4e-18, all of them 0 in theory). They are compared on
//! Linux only and not when `CI` is set, since the runners give other last bits (as in
//! `hopf_curve_pin.rs`); elsewhere the run prints.

#![allow(clippy::disallowed_methods)]

mod common;

use common::load;
use pc_engine::{
    Branch, CycleCurveStart, Evaluator, Options, build, continue_ns_curve, continue_pd_curve,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

fn fnv(h: &mut u64, bytes: &[u8]) {
    for b in bytes {
        *h ^= u64::from(*b);
        *h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
}

fn hash(b: &Branch) -> u64 {
    let mut h = 0xcbf2_9ce4_8422_2325_u64;
    fnv(&mut h, format!("{b:?}").as_bytes());
    for p in b.points.iter().chain(b.specials.iter().map(|s| &s.point)) {
        for v in p.u.iter().chain(&p.tangent).chain(&p.codim2) {
            fnv(&mut h, &v.to_bits().to_le_bytes());
        }
        fnv(&mut h, &p.alpha.to_bits().to_le_bytes());
        for (re, im) in &p.eigenvalues {
            fnv(&mut h, &re.to_bits().to_le_bytes());
            fnv(&mut h, &im.to_bits().to_le_bytes());
        }
    }
    h
}

fn opts(bounds: (f64, f64), direction: f64, mesh_adapt: usize) -> Options {
    Options {
        max_newton: 15,
        hmax: 0.05,
        bounds,
        direction,
        mesh_adapt,
        ..Options::default()
    }
}

fn pd_start(a1: f64, a2: f64, ntst: usize, ncol: usize) -> CycleCurveStart {
    let pts = ntst * ncol + 1;
    let orbit = (0..pts)
        .flat_map(|k| {
            let t = 2.0 * PI * k as f64 / (pts - 1) as f64;
            [t.cos(), t.sin(), 0.0]
        })
        .collect();
    CycleCurveStart {
        free: [0, 1],
        params: vec![a1, a2, -1.0],
        orbit,
        period: 2.0 * PI / (1.0 + a2),
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    }
}

fn ns_start(al: f64, be: f64, w2: f64, e: f64, ntst: usize, ncol: usize) -> CycleCurveStart {
    let pts = ntst * ncol + 1;
    let r = al.sqrt();
    let orbit = (0..pts)
        .flat_map(|k| {
            let t = 2.0 * PI * k as f64 / (pts - 1) as f64;
            [r * t.cos(), r * t.sin(), 0.0, 0.0]
        })
        .collect();
    CycleCurveStart {
        free: [1, 0],
        params: vec![al, be, 0.5, w2, e],
        orbit,
        period: 2.0 * PI,
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    }
}

fn run(pd: bool, start: &CycleCurveStart, o: &Options) -> u64 {
    let (model, info) = load(if pd { "pd_twist" } else { "ns4" });
    let mut m = build(&model, &info, Evaluator::Jit).unwrap();
    let cancel = AtomicBool::new(false);
    let r = if pd {
        continue_pd_curve(m.as_mut(), start, o, &cancel, &mut |_| ())
    } else {
        continue_ns_curve(m.as_mut(), start, o, &cancel, &mut |_| ())
    };
    match r {
        Ok(b) => {
            println!(
                "run pd={pd}: {} points, {} specials, {:?}",
                b.points.len(),
                b.specials.len(),
                b.stop
            );
            hash(&b)
        }
        Err(e) => {
            println!("run pd={pd}: error {e:?}");
            let mut h = 0xcbf2_9ce4_8422_2325_u64;
            fnv(&mut h, format!("{e:?}").as_bytes());
            h
        }
    }
}

#[test]
fn pd_and_ns_curves_keep_their_bits() {
    let got = [
        run(true, &pd_start(0.04, 0.2, 40, 4), &opts((0.1, 0.5), 1.0, 0)),
        run(true, &pd_start(0.04, 0.2, 40, 4), &opts((0.1, 0.5), 1.0, 3)),
        run(
            true,
            &pd_start(0.06, 0.2, 20, 4),
            &opts((0.1, 0.5), -1.0, 0),
        ),
        run(
            false,
            &ns_start(0.2, -0.1, 0.2, 0.5, 40, 4),
            &opts((0.12, 0.5), 1.0, 0),
        ),
        run(
            false,
            &ns_start(0.06, -0.03, 0.2, 0.5, 40, 4),
            &opts((0.05, 0.5), 1.0, 0),
        ),
        run(
            false,
            &ns_start(0.2, -0.1, 0.2, 0.5, 40, 4),
            &opts((0.12, 0.5), 1.0, 3),
        ),
    ];
    println!("PINS {got:016x?}");
    #[cfg(target_os = "linux")]
    {
        const WANT: [u64; 6] = [
            0xd3b01c6df8e0b3ee,
            0xe3b3fa3ad3044425,
            0xe09973aaf94e3427,
            0x7329f4606e543243,
            0xee1cd88dd2f0ce61,
            0x02b456fe69de8667,
        ];
        if std::env::var_os("CI").is_none() {
            assert_eq!(got, WANT);
        }
    }
}

/// Wall time of a PD and an NS run, for `--ignored --nocapture` in release builds.
#[test]
#[ignore]
fn time_pd_and_ns_curves() {
    for (pd, start, o) in [
        (true, pd_start(0.04, 0.2, 80, 4), opts((0.1, 0.5), 1.0, 0)),
        (
            false,
            ns_start(0.2, -0.1, 0.2, 0.5, 80, 4),
            opts((0.12, 0.5), 1.0, 0),
        ),
    ] {
        let mut best = f64::MAX;
        for _ in 0..7 {
            let t = std::time::Instant::now();
            run(pd, &start, &o);
            best = best.min(t.elapsed().as_secs_f64());
        }
        println!("TIME pd={pd} best of 7: {:.4} s", best);
    }
}
