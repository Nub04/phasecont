//! Delay Hopf curves under other units of time and of the states (SPEC section 8f).
//!
//! Each model has one reference run with rates and states of order 1. The same model with
//! the unit of time `1/al`, or with a state in units of `1/c`, must give the same curve:
//! the same special points in the free parameters.

use pc_engine::{
    DdeHopfBranch, DdeHopfSetup, Evaluator, Options, StopReason, build_dde,
    dde_continue_hopf_with_lyapunov,
};
use pc_ode::{MapLoader, Severity, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// A Hopf curve: the model text, the start, the frequency in units of `al`, the unit of
/// each state, the bounds of the second free parameter and the `GH` point.
struct Case {
    ode: fn(f64, [f64; 2]) -> String,
    x0: fn([f64; 2]) -> Vec<f64>,
    params: &'static [f64],
    omega: f64,
    bounds: (f64, f64),
    gh: [f64; 2],
}

/// A scalar delay equation with a cubic term, beside a second state that follows it.
const CUBIC: Case = Case {
    ode: |al, c| {
        format!(
            "par a=1.5708, b=0.1, k=1\n\
             x'={al:e}*(-a*delay(x,{:e})*(1+x/{:e})+b*x^3/{:e}^2)\n\
             y'={al:e}*(-y+k*x*{:e}/{:e})\ndone\n",
            1.0 / al,
            c[0],
            c[0],
            c[1],
            c[0]
        )
    },
    x0: |c| vec![0.001 * c[0], 0.001 * c[1]],
    params: &[std::f64::consts::FRAC_PI_2, 0.1, 1.0],
    omega: std::f64::consts::FRAC_PI_2,
    bounds: (-1.0, 1.0),
    gh: [std::f64::consts::FRAC_PI_2, 0.38876],
};

/// A laser with delayed optoelectronic feedback: two states of different rates.
const LASER: Case = Case {
    ode: |al, c| {
        format!(
            "par eta=0.6135362059164208, p=1\n\
             s'={:e}*(n/{:e})*s\n\
             n'={:e}*(p-n/{:e}-(1+2*n/{:e})*(s+eta*delay(s,{:e}))/{:e})\ndone\n",
            2.0 * al,
            c[1],
            0.01 * al * c[1],
            c[1],
            c[1],
            40.0 / al,
            c[0]
        )
    },
    x0: |c| vec![0.6197 * c[0], 0.0],
    params: &[0.6135362059164208, 1.0],
    omega: 0.0714015197525457,
    bounds: (0.3, 3.0),
    gh: [0.731177, 1.59509],
};

fn run(case: &Case, al: f64, c: [f64; 2]) -> Result<DdeHopfBranch, String> {
    let text = (case.ode)(al, c);
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &text);
    let l = load(top, &mut map, &mut MapLoader::new());
    let errs: Vec<_> = l
        .diagnostics
        .iter()
        .filter(|d| d.severity == Severity::Error)
        .collect();
    assert!(errs.is_empty(), "check errors in {text}: {errs:?}");
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Fallback).map_err(|e| e.to_string())?;
    // The first free parameter of the laser is `eta`, of the cubic model `a`.
    let s = DdeHopfSetup {
        free: [0, 1],
        params: case.params.to_vec(),
        x0: (case.x0)(c),
        omega: case.omega * al,
    };
    let big = c[0].max(c[1]).max(1.0);
    let o = Options {
        h0: 0.01 * big,
        hmin: 1e-9 * big,
        hmax: 0.05 * big,
        bounds: case.bounds,
        max_steps: 600,
        tol_x: 1e-9 * big,
        tol_f: 1e-9 * al * big,
        ..Options::default()
    };
    dde_continue_hopf_with_lyapunov(&mut m, &s, &o, &AtomicBool::new(false))
        .map_err(|e| e.to_string())
}

/// What is wrong with the curve of `case` in these units; empty when nothing is.
fn check(name: &str, case: &Case, al: f64, c: [f64; 2]) -> Option<String> {
    let at = format!("{name} al {al:e} states {:e} {:e}", c[0], c[1]);
    let b = match run(case, al, c) {
        Ok(b) => b,
        Err(e) => return Some(format!("{at}: {e}")),
    };
    let gh: Vec<_> = b
        .specials
        .iter()
        .filter(|s| s.label == "GH")
        .map(|s| s.alpha)
        .collect();
    let near = |a: f64, b: f64| (a - b).abs() <= 1e-4 * b.abs();
    let right = gh.len() == 1 && near(gh[0][0], case.gh[0]) && near(gh[0][1], case.gh[1]);
    (b.stop != StopReason::Bounds || !right).then(|| {
        format!(
            "{at}: stop {:?} after {} points, GH {gh:?}",
            b.stop,
            b.points.len()
        )
    })
}

fn all(cases: &[(&str, &Case, f64, [f64; 2])]) {
    let bad: Vec<String> = cases
        .iter()
        .filter_map(|(name, case, al, c)| check(name, case, *al, *c))
        .collect();
    assert!(bad.is_empty(), "{}", bad.join("\n"));
}

#[test]
fn the_reference_curves() {
    all(&[
        ("cubic", &CUBIC, 1.0, [1.0, 1.0]),
        ("laser", &LASER, 1.0, [1.0, 1.0]),
    ]);
}

#[test]
fn a_hopf_curve_starts_and_runs_in_a_slow_unit_of_time() {
    all(&[
        ("cubic", &CUBIC, 3e-5, [1.0, 1.0]),
        ("cubic", &CUBIC, 1e-6, [1.0, 1.0]),
        ("laser", &LASER, 1e-2, [1.0, 1.0]),
        ("laser", &LASER, 3e-3, [1.0, 1.0]),
        ("laser", &LASER, 1e-3, [1.0, 1.0]),
        ("laser", &LASER, 1e-4, [1.0, 1.0]),
    ]);
}

#[test]
fn a_hopf_curve_starts_for_small_states() {
    all(&[("cubic", &CUBIC, 1.0, [1e-6, 1e-6])]);
}

#[test]
fn a_hopf_curve_starts_beside_a_state_in_large_units() {
    all(&[("laser", &LASER, 1.0, [1.0, 1e6])]);
}

/// Hutchinson's equation in the unit of time `1/al`: the curve is `r tau = pi/2`.
#[test]
fn every_point_of_a_very_slow_curve_is_on_it() {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", "par r=1.5, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n");
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Fallback).expect("model");
    let mut bad = Vec::new();
    for al in [1e-4, 1e-5, 1e-6] {
        let s = DdeHopfSetup {
            free: [0, 1],
            params: vec![1.57 * al, 1.0 / al],
            x0: vec![1.001],
            omega: 1.57 * al,
        };
        let big = 1.0 / al;
        let o = Options {
            h0: 0.01 * big,
            hmin: 1e-8 * big,
            hmax: 0.05 * big,
            bounds: (0.5 / al, 3.0 / al),
            tol_x: 1e-12 * big,
            tol_f: 1e-12 * big,
            max_newton: 20,
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        match dde_continue_hopf_with_lyapunov(&mut m, &s, &o, &cancel) {
            Ok(b) => {
                let worst = b.points.iter().fold(0.0_f64, |w, p| {
                    w.max((p.alpha[0] * p.alpha[1] / std::f64::consts::FRAC_PI_2 - 1.0).abs())
                });
                if b.stop != StopReason::Bounds || worst > 1e-8 {
                    bad.push(format!(
                        "al {al:e}: stop {:?}, r tau off by {worst:e}",
                        b.stop
                    ));
                }
            }
            Err(e) => bad.push(format!("al {al:e}: {e}")),
        }
    }
    assert!(bad.is_empty(), "{}", bad.join("\n"));
}

// A moderately slow curve that the system as it is can run is not scaled, so it keeps its
// points: the scaled system takes longer steps and has far fewer of them.
#[test]
fn a_curve_that_the_system_as_it_is_can_run_keeps_its_points() {
    for al in [0.1, 0.03] {
        let b = run(&LASER, al, [1.0, 1.0]).expect("curve");
        assert_eq!(b.stop, StopReason::Bounds, "al {al}");
        assert!(b.points.len() > 100, "al {al}: {} points", b.points.len());
    }
}
