//! The cycle normal form coefficients, pinned bit for bit. The values were taken from the
//! code before the Condenser of each shape was kept between solves, so a change that
//! alters a single bit of a coefficient fails here. They were taken again for 1.1.1, whose
//! repair of the coefficients moves them by at most 7.2e-15 of their size. Run with
//! `PIN_PRINT=1 --nocapture` to print the bits instead of checking them. When `CI` is set
//! the names and sizes are still checked but the bits only print, since the runners give
//! other last bits (as in `hopf_curve_pin.rs`).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

mod common;

use common::load;
use pc_engine::{
    Branch, CycleBifurcation, CycleSetup, CycleStart, Evaluator, ModelEval, Options, Point, build,
    continue_cycle, lc_point_normal_form,
};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

const NCOL: usize = 4;

fn model_of(name: &str) -> Box<dyn ModelEval> {
    let (model, info) = load(name);
    build(&model, &info, Evaluator::Jit).unwrap()
}

fn run(m: &mut dyn ModelEval, setup: CycleSetup, opts: &Options, label: &str) -> Point {
    let cancel = AtomicBool::new(false);
    let b: Branch =
        continue_cycle(m, &CycleStart::Orbit(setup), opts, &cancel, &mut |_| ()).unwrap();
    let found: Vec<_> = b.specials.iter().filter(|s| s.label == label).collect();
    assert_eq!(found.len(), 1);
    found[0].point.clone()
}

fn lpc_point(m: &mut dyn ModelEval, shear: f64, ntst: usize) -> Point {
    let s0 = 1.0 - 0.5_f64.sqrt();
    let (omega, r) = (1.0 + s0, s0.sqrt());
    let period = 2.0 * PI / omega;
    let nm = ntst * NCOL;
    let mut orbit: Vec<f64> = (0..=nm)
        .flat_map(|k| {
            let a = omega * period * k as f64 / nm as f64;
            [r * a.cos(), r * a.sin()]
        })
        .collect();
    for p in orbit.as_chunks_mut::<2>().0 {
        p[0] += shear * p[1];
    }
    let setup = CycleSetup::new(0, vec![-0.5], ntst, NCOL, orbit, period);
    let opts = Options {
        direction: -1.0,
        max_newton: 15,
        hmax: 0.2,
        bounds: (-3.0, 0.5),
        ..Options::default()
    };
    run(m, setup, &opts, "LPC")
}

fn ring_point(m: &mut dyn ModelEval, ntst: usize, label: &str) -> Point {
    let r = 0.2_f64.sqrt();
    let nm = ntst * NCOL;
    let orbit = (0..=nm)
        .flat_map(|k| {
            let a = 2.0 * PI * k as f64 / nm as f64;
            [r * a.cos(), r * a.sin(), 0.0, 0.0]
        })
        .collect();
    let setup = CycleSetup::new(0, vec![0.2], ntst, NCOL, orbit, PI);
    let opts = Options {
        direction: 1.0,
        max_newton: 15,
        hmax: 0.03,
        bounds: (0.05, 0.4),
        ..Options::default()
    };
    run(m, setup, &opts, label)
}

/// (name, kind, ntst, bits of the coefficient, bits of the second coefficient or 0).
type Row = (&'static str, CycleBifurcation, usize, u64, u64);

#[test]
fn coefficients_match_the_pinned_bits() {
    let cases: Vec<(&str, CycleBifurcation, usize, f64)> = vec![
        ("cyc_lpc", CycleBifurcation::Lpc, 20, 0.0),
        ("cyc_lpc", CycleBifurcation::Lpc, 40, 0.0),
        ("cyc_lpc_lin", CycleBifurcation::Lpc, 30, 0.7),
        ("cyc_pd", CycleBifurcation::Pd, 20, 0.0),
        ("cyc_pd", CycleBifurcation::Pd, 40, 0.0),
        ("cyc_pd_shear", CycleBifurcation::Pd, 30, 0.0),
        ("cyc_pd_phase", CycleBifurcation::Pd, 25, 0.0),
        ("cyc_ns", CycleBifurcation::Ns, 20, 0.0),
        ("cyc_ns", CycleBifurcation::Ns, 40, 0.0),
        ("cyc_ns_shear", CycleBifurcation::Ns, 30, 0.0),
        ("cyc_ns_radial", CycleBifurcation::Ns, 25, 0.0),
        ("cyc_ns_phase", CycleBifurcation::Ns, 35, 0.0),
    ];
    let mut got: Vec<Row> = Vec::new();
    for (name, kind, ntst, shear) in cases {
        let mut m = model_of(name);
        let pt = match kind {
            CycleBifurcation::Lpc => lpc_point(m.as_mut(), shear, ntst),
            CycleBifurcation::Pd => ring_point(m.as_mut(), ntst, "PD"),
            CycleBifurcation::Ns => ring_point(m.as_mut(), ntst, "NS"),
        };
        let nf = lc_point_normal_form(m.as_mut(), kind, 0, &[0.0], &pt, NCOL).unwrap();
        got.push((
            name,
            kind,
            ntst,
            nf.coefficient.to_bits(),
            nf.coefficient2.map_or(0, f64::to_bits),
        ));
    }
    if std::env::var_os("PIN_PRINT").is_some() {
        for (name, _, ntst, a, b) in &got {
            println!("PIN {name} {ntst} {a:#018x} {b:#018x}");
        }
        return;
    }
    let pinned: &[(&str, usize, u64, u64)] = &[
        ("cyc_lpc", 20, 0xc010000000000006, 0),
        ("cyc_lpc", 40, 0xc010000000000010, 0),
        ("cyc_lpc_lin", 30, 0xc01000000000000b, 0),
        ("cyc_pd", 20, 0xbfd45f306dc8c635, 0),
        ("cyc_pd", 40, 0xbfd45f306dc9c79d, 0),
        ("cyc_pd_shear", 30, 0xbfd45f306dc9c399, 0),
        ("cyc_pd_phase", 25, 0xbfd45f306dc99d45, 0),
        ("cyc_ns", 20, 0xbfe45f306dc8c63b, 0xbfd45f306dc8c63b),
        ("cyc_ns", 40, 0xbfe45f306dc9c7a2, 0xbfd45f306dc9c7a4),
        ("cyc_ns_shear", 30, 0xbfe45f306dc9c187, 0xbfd45f306dc9c188),
        ("cyc_ns_radial", 25, 0xbfe45f306dc9b09f, 0xbfd45f306dc9b0a0),
        ("cyc_ns_phase", 35, 0xbfe45f306dc9c6f6, 0xbfd45f306dc9c6fb),
    ];
    assert_eq!(pinned.len(), got.len(), "pins not filled in");
    let ci = std::env::var_os("CI").is_some();
    for ((name, _, ntst, a, b), (pn, pt, pa, pb)) in got.iter().zip(pinned) {
        assert_eq!((name, ntst), (pn, pt));
        if ci {
            eprintln!("PIN {name} {ntst} {a:#018x} {b:#018x} not compared on CI");
            continue;
        }
        assert_eq!(a, pa, "{name} ntst {ntst}: coefficient bits");
        assert_eq!(b, pb, "{name} ntst {ntst}: second coefficient bits");
    }
}

/// Timing loop, run only on request: `PIN_TIME=1 --ignored --nocapture`.
#[test]
#[ignore]
fn time_normal_forms() {
    let cases = [
        ("cyc_lpc", CycleBifurcation::Lpc, 40),
        ("cyc_pd", CycleBifurcation::Pd, 40),
        ("cyc_ns", CycleBifurcation::Ns, 40),
    ];
    for (name, kind, ntst) in cases {
        let mut m = model_of(name);
        let pt = match kind {
            CycleBifurcation::Lpc => lpc_point(m.as_mut(), 0.0, ntst),
            CycleBifurcation::Pd => ring_point(m.as_mut(), ntst, "PD"),
            CycleBifurcation::Ns => ring_point(m.as_mut(), ntst, "NS"),
        };
        let reps = 300;
        let mut best = f64::MAX;
        for _ in 0..7 {
            let t = std::time::Instant::now();
            for _ in 0..reps {
                lc_point_normal_form(m.as_mut(), kind, 0, &[0.0], &pt, NCOL).unwrap();
            }
            best = best.min(t.elapsed().as_secs_f64() / reps as f64);
        }
        println!("TIME {name} ntst {ntst}: {:.1} us per call", best * 1e6);
    }
}
