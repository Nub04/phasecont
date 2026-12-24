//! The warning of Floquet multipliers whose history of the delay equation is too coarse
//! (SPEC section 8m).
//!
//! The model is `x' = -x + c delay(x, tau)` (in units `s` of a second state) beside the
//! Stuart-Landau pair, whose cycle `(cos t, sin t)` has the period `2 pi`. The variational
//! equation of `x` does not read the pair, so the multipliers of `x` are `e^(2 pi l)` for the
//! roots `l = -1 + c e^(-l tau)`.

use pc_engine::{
    DdeCycleSetup, DdeCycleStart, DdeFloquet, DdeFloquetOptions, DdeModel, Evaluator, Options,
    build_dde, dde_continue_cycle_floquet, dde_floquet_multipliers,
};
use pc_ode::{MapLoader, Severity, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

const PAIR: &str = "y1'=y1-y2-y1*(y1^2+y2^2)\ny2'=y1+y2-y2*(y1^2+y2^2)\ndone\n";
const NTST: usize = 10;
const NCOL: usize = 6;

/// `x' = -x + c delay(x, tau)`.
fn scalar(c: f64, tau: f64) -> String {
    format!("par c={c}, tau={tau}\nx'=-x+c*delay(x,tau)\n{PAIR}")
}

/// A loop of the gain `c` through a delayed second state, whose unit is `1/k`.
fn two_state_loop(c: f64, tau: f64, k: f64) -> String {
    format!("par c={c}, tau={tau}\nx'=-x+c*{k:e}*delay(z,tau)\nz'=c/{k:e}*x-z\n{PAIR}")
}

fn model(text: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", text);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    build_dde(&l.expanded, &l.info, Evaluator::Fallback).expect("model")
}

/// The orbit with the states before the pair at 0.
fn orbit(before: usize) -> DdeCycleStart {
    let mut profile = Vec::new();
    for q in 0..=NTST * NCOL {
        let t = 2.0 * PI * q as f64 / (NTST * NCOL) as f64;
        profile.extend(std::iter::repeat_n(0.0, before));
        profile.extend([t.cos(), t.sin()]);
    }
    DdeCycleStart {
        profile,
        period: 2.0 * PI,
    }
}

fn setup(c: f64, tau: f64) -> DdeCycleSetup {
    DdeCycleSetup {
        params: vec![c, tau],
        free: 0,
        ntst: NTST,
        ncol: NCOL,
    }
}

fn multipliers(text: &str, c: f64, tau: f64, before: usize, nhist: usize) -> DdeFloquet {
    let mut m = model(text);
    let options = DdeFloquetOptions { nhist, count: 6 };
    let cancel = AtomicBool::new(false);
    dde_floquet_multipliers(&mut m, &setup(c, tau), &orbit(before), &options, &cancel)
        .expect("multipliers")
}

#[test]
fn a_coarse_history_of_a_strong_delay_term_is_said() {
    let (c, tau) = (3.134, 7.213);
    let said = multipliers(&scalar(c, tau), c, tau, 1, 8)
        .warning
        .expect("no warning");
    assert!(said.contains("NHist = 8"), "{said}");
    assert!(said.contains("at least 16"), "{said}");
    // 12 points are past the bound itself, and the coefficients do not fall off yet.
    assert!(
        multipliers(&scalar(c, tau), c, tau, 1, 12)
            .warning
            .is_some()
    );
    assert_eq!(multipliers(&scalar(c, tau), c, tau, 1, 32).warning, None);
}

#[test]
fn the_warning_does_not_depend_on_the_units_of_the_states() {
    for (c, tau, nhist, said) in [(3.134, 7.213, 8, true), (1.5, 7.213, 8, false)] {
        for k in [1.0, 1e6, 1e-6] {
            let text = two_state_loop(c, tau, k);
            let found = multipliers(&text, c, tau, 2, nhist).warning;
            assert_eq!(found.is_some(), said, "c {c}, unit {k:e}: {found:?}");
        }
    }
}

#[test]
fn a_fast_part_without_delay_does_not_count() {
    // The pair turns once in 2 pi, which over a delay of 20 is more than 8 points follow,
    // but no delay term reads it.
    let (c, tau) = (0.1, 20.0);
    assert_eq!(multipliers(&scalar(c, tau), c, tau, 1, 8).warning, None);
}

#[test]
fn a_branch_says_it_once() {
    let (c, tau) = (3.134, 7.213);
    for (nhist, said) in [(8, 1), (32, 0)] {
        let mut m = model(&scalar(c, tau));
        let options = Options {
            h0: 0.01,
            hmin: 1e-4,
            hmax: 0.01,
            max_steps: 3,
            bounds: (3.0, 3.3),
            ..Options::default()
        };
        let floquet = DdeFloquetOptions { nhist, count: 4 };
        let branch = dde_continue_cycle_floquet(
            &mut m,
            &setup(c, tau),
            &orbit(1),
            &options,
            Some(&floquet),
            &AtomicBool::new(false),
        )
        .expect("branch");
        let found = branch
            .warnings
            .iter()
            .filter(|w| w.contains("delay terms are strong"))
            .count();
        assert_eq!(found, said, "NHist {nhist}: {:?}", branch.warnings);
    }
}
