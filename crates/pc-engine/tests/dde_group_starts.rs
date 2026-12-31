//! A Hopf point that the branch labels by the floor of one group of coupled equations is a
//! start of the Hopf curve and of the coefficients (SPEC sections 8e to 8j).
//!
//! A state `y' = -K y` beside an equation does not move its roots, so every answer must be the
//! one of the model without `y`, which is the reference here. `K` is large enough that the
//! floor of the whole linearization is above the frequency.

use pc_engine::{
    DdeHopfExtras, DdeHopfSetup, DdeModel, EngineError, EpSetup, Evaluator, Options, RootOptions,
    build_dde, dde_continue_equilibrium, dde_continue_hopf, dde_continue_hopf_with, dde_hopf_hopf,
    dde_lyapunov, dde_lyapunov2, dde_zero_hopf,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

const TAU: f64 = 1000.0;
/// The refusal of a frequency below the floor.
const FLOOR: &str = "times the size";

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

fn close(a: f64, b: f64, tol: f64, what: &str) {
    assert!((a - b).abs() <= tol * b.abs(), "{what}: {a:e} and {b:e}");
}

/// `(a, b, tau)` of `x' = -b x - a x(t - tau)` with a Hopf point at `omega tau = phase`.
fn damped(omega: f64, phase: f64) -> (f64, f64, f64) {
    let a = omega / phase.sin();
    (a, -a * phase.cos(), phase / omega)
}

fn message<T>(r: Result<T, EngineError>) -> String {
    match r {
        Ok(_) => "accepted".into(),
        Err(e) => e.to_string(),
    }
}

/// The Hopf point that the branch in parameter 0 (`a`) reports, as `(a, omega)`.
fn hopf_on_the_branch(src: &str, params: &[f64], states: usize) -> (f64, f64) {
    let setup = EpSetup::new(0, params.to_vec(), vec![0.0; states]);
    let ro = RootOptions {
        n: 20,
        re_min: -0.003,
    };
    let opts = Options {
        h0: 1e-4,
        hmax: 2e-4,
        bounds: (0.0009, 0.0025),
        max_steps: 200,
        direction: 1.0,
        ..Options::default()
    };
    let b = dde_continue_equilibrium(&mut dde(src), &setup, &ro, &opts, &AtomicBool::new(false))
        .expect("branch");
    let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
    assert_eq!(labels, ["H"], "{:?}", b.warnings);
    (b.specials[0].alpha, b.specials[0].omega.expect("frequency"))
}

/// The Hopf curve in the parameters `free` from the Hopf point `(params, x, omega)`.
fn curve(src: &str, free: [usize; 2], params: &[f64], states: usize, omega: f64) -> Curve {
    let setup = DdeHopfSetup {
        free,
        params: params.to_vec(),
        x0: vec![0.0; states],
        omega,
    };
    let opts = Options {
        hmax: 50.0,
        bounds: (900.0, 1500.0),
        direction: 1.0,
        tol_x: 1e-12,
        tol_f: 1e-12,
        max_newton: 20,
        ..Options::default()
    };
    let b = dde_continue_hopf(&mut dde(src), &setup, &opts, &AtomicBool::new(false))
        .unwrap_or_else(|e| panic!("curve: {e}"));
    assert!(b.points.len() > 5, "{} points", b.points.len());
    assert!(b.specials.is_empty(), "{:?}", b.specials);
    b.points
        .iter()
        .map(|p| (p.alpha, p.omega.expect("frequency")))
        .collect()
}

/// `(parameters, omega)` of each point of a curve.
type Curve = Vec<([f64; 2], f64)>;

// ---- x' = -a x(t - 1000) (1 + x): a tau = pi / 2 and omega = a on the whole curve ----

/// The model of `dde_branch_groups.rs`, with `y' = -k y` beside it for `k > 0`.
fn wright(k: f64) -> String {
    let y = if k > 0.0 {
        format!("y'=-{k}*y\n")
    } else {
        String::new()
    };
    format!("par a=0.001, tau={TAU}\nx'=-a*delay(x,tau)*(1+x)\n{y}done\n")
}

#[test]
fn the_hopf_curve_starts_at_a_point_that_only_its_group_carries() {
    let k = 1e6;
    let (a, omega) = hopf_on_the_branch(&wright(k), &[0.001, TAU], 2);
    assert!((omega - PI / 2000.0).abs() < 1e-9, "{omega}");
    let beside = curve(&wright(k), [0, 1], &[a, TAU], 2, omega);
    let alone = curve(&wright(0.0), [0, 1], &[a, TAU], 1, omega);
    for points in [&beside, &alone] {
        assert!((points.last().unwrap().0[1] - 1500.0).abs() <= 1e-6);
        for &([a, tau], w) in points.iter() {
            close(a * tau, PI / 2.0, 1e-8, "a tau");
            close(w, a, 1e-8, "omega");
        }
    }
    close(beside[0].0[0], alone[0].0[0], 1e-8, "a at the start");
    close(beside[0].1, alone[0].1, 1e-8, "omega at the start");
}

// At `y' = -1e6 y` the matrix `Delta(0)` of the two equations has singular values `a` and
// `1e6`, a ratio below the resonance gate of the coefficients. The gate is not the floor.
#[test]
fn a_coefficient_that_another_gate_refuses_says_so() {
    let (a, omega) = hopf_on_the_branch(&wright(1e6), &[0.001, TAU], 2);
    for said in [
        message(dde_lyapunov(
            &mut dde(&wright(1e6)),
            &[0.0; 2],
            &[a, TAU],
            omega,
        )),
        message(dde_lyapunov2(
            &mut dde(&wright(1e6)),
            &[0.0; 2],
            &[a, TAU],
            omega,
        )),
    ] {
        assert!(said.contains("Delta(0) is singular"), "{said}");
    }
}

/// The warnings on the Hopf-Hopf test of the curve of `wright(k)` in `a` and `tau`.
fn hopf_hopf_warnings(k: f64) -> Vec<String> {
    let states = 1 + usize::from(k > 0.0);
    let setup = DdeHopfSetup {
        free: [0, 1],
        params: vec![PI / 2000.0, TAU],
        x0: vec![0.0; states],
        omega: PI / 2000.0,
    };
    let opts = Options {
        hmax: 50.0,
        bounds: (900.0, 1500.0),
        direction: 1.0,
        ..Options::default()
    };
    let extras = DdeHopfExtras {
        lyapunov: false,
        hh: Some(RootOptions {
            n: 20,
            re_min: -0.003,
        }),
        coefficients: false,
    };
    let stop = AtomicBool::new(false);
    let b =
        dde_continue_hopf_with(&mut dde(&wright(k)), &setup, &opts, &stop, &extras).expect("curve");
    assert!(b.points.len() > 5, "{:?}", b.warnings);
    let mut said = b.warnings;
    said.retain(|w| w.starts_with("hh"));
    said
}

#[test]
fn a_curve_below_the_floor_of_the_whole_says_that_no_hopf_hopf_point_is_looked_for() {
    let said = hopf_hopf_warnings(1e6);
    assert_eq!(said.len(), 1, "{said:?}");
    assert!(said[0].starts_with("hh_below: "), "{said:?}");
    assert!(
        said[0].contains("an HH point there is not found"),
        "{said:?}"
    );
    assert!(hopf_hopf_warnings(0.0).is_empty());
}

// ---- x' = (-b x - a x(t - tau)) (1 + x), where the frequency is below the floor and the
// coefficients are not refused by their other gates ----

const OMEGA: f64 = 0.002;
/// The floor of the whole linearization is `1e-8 K = 0.0025`, above `OMEGA`.
const K: f64 = 2.5e5;

fn hayes(k: f64, other: &str) -> String {
    let (a, b, _) = damped(OMEGA, 2.0);
    let y = if k > 0.0 {
        format!("y'=-{k}*y\n")
    } else {
        String::new()
    };
    format!("par a={a:e}, b={b:e}, tau={TAU}\nx'=(-b*x-a*delay(x,tau))*(1+x){other}{y}done\n")
}

#[test]
fn l1_and_l2_of_a_group_are_those_of_the_group_alone() {
    let (a_h, b, _) = damped(OMEGA, 2.0);
    let (a, omega) = hopf_on_the_branch(&hayes(K, "\n"), &[0.001, b, TAU], 2);
    close(a, a_h, 1e-8, "a at H");
    close(omega, OMEGA, 1e-8, "omega at H");
    let p = [a, b, TAU];
    let alone = &mut dde(&hayes(0.0, "\n"));
    let beside = &mut dde(&hayes(K, "\n"));
    let l1 = |m: &mut DdeModel, x: &[f64]| dde_lyapunov(m, x, &p, omega).expect("l1").l1;
    close(l1(beside, &[0.0; 2]), l1(alone, &[0.0]), 1e-9, "l1");
    let l2 = |m: &mut DdeModel, x: &[f64]| dde_lyapunov2(m, x, &p, omega).expect("l2").l2;
    close(l2(beside, &[0.0; 2]), l2(alone, &[0.0]), 1e-8, "l2");
}

#[test]
fn the_curve_in_a_and_tau_is_that_of_the_group_alone() {
    let (a, b, tau) = damped(OMEGA, 2.0);
    assert!((tau - TAU).abs() < 1e-12);
    let beside = curve(&hayes(K, "\n"), [0, 2], &[a, b, TAU], 2, OMEGA);
    let alone = curve(&hayes(0.0, "\n"), [0, 2], &[a, b, TAU], 1, OMEGA);
    for points in [&beside, &alone] {
        for &([a, tau], w) in points.iter() {
            assert!(
                (b + a * (w * tau).cos()).abs() <= 1e-8 * w,
                "a {a} tau {tau}"
            );
            assert!(
                (w - a * (w * tau).sin()).abs() <= 1e-8 * w,
                "a {a} tau {tau}"
            );
        }
    }
    close(beside[0].0[0], alone[0].0[0], 1e-8, "a at the start");
    close(beside[0].1, alone[0].1, 1e-8, "omega at the start");
}

#[test]
fn zero_hopf_of_a_group_is_that_of_the_group_alone() {
    // A second state with a zero root at y = 0, tied to x by quadratic terms only. Its
    // `Delta(i omega)` is eleven times `omega`, so that the null space gate of the three
    // equations does not refuse what the floor lets through.
    let other = "-a*x*y\ny'=10*(delay(y,1)-y)-y*y+x*x\n";
    // `z` here is the fast state.
    let with = |k: f64| {
        let z = if k > 0.0 {
            format!("z'=-{k}*z\n")
        } else {
            String::new()
        };
        hayes(0.0, &format!("{other}{z}"))
    };
    let (a, b, _) = damped(OMEGA, 2.0);
    let p = [a, b, TAU];
    let alone = dde_zero_hopf(&mut dde(&with(0.0)), &[0.0; 2], &p, OMEGA).expect("alone");
    let beside = dde_zero_hopf(&mut dde(&with(K)), &[0.0; 3], &p, OMEGA).expect("beside");
    for (name, u, v) in [
        ("g200", beside.g200, alone.g200),
        ("g110", beside.g110, alone.g110),
        ("g011", beside.g011, alone.g011),
        ("g300", beside.g300, alone.g300),
        ("g111", beside.g111, alone.g111),
        ("g210", beside.g210, alone.g210),
        ("g021", beside.g021, alone.g021),
    ] {
        let size = v[0].hypot(v[1]).max(1e-300);
        assert!(
            (u[0] - v[0]).hypot(u[1] - v[1]) <= 1e-9 * size,
            "{name}: {u:?} and {v:?}"
        );
    }
    assert_eq!(beside.s, alone.s);
}

#[test]
fn hopf_hopf_of_two_groups_is_that_of_the_two_alone() {
    // Both frequencies are below the floor `1e-8 K = 0.0025`, and every `Delta(i sigma)` that
    // the other gates read is above it at `omega tau = 2.9`.
    let (w1, w2) = (OMEGA, 0.0015);
    let ((a1, b1, t1), (a2, b2, t2)) = (damped(w1, 2.9), damped(w2, 2.9));
    let src = |k: f64| {
        let z = if k > 0.0 {
            format!("z'=-{k}*z\n")
        } else {
            String::new()
        };
        format!(
            "par a={a1:e}, b={b1:e}, tau={t1:e}, c={a2:e}, d={b2:e}, sig={t2:e}\n\
             x'=(-b*x-a*delay(x,tau))*(1+x)+a*delay(y,sig)^2\n\
             y'=(-d*y-c*delay(y,sig))*(1+y)+c*delay(x,tau)^2\n{z}done\n"
        )
    };
    let p = [a1, b1, t1, a2, b2, t2];
    let alone = dde_hopf_hopf(&mut dde(&src(0.0)), &[0.0; 2], &p, w1, w2).expect("alone");
    let beside = dde_hopf_hopf(&mut dde(&src(K)), &[0.0; 3], &p, w1, w2).expect("beside");
    for (name, u, v) in [
        ("g2100", beside.g2100, alone.g2100),
        ("g1011", beside.g1011, alone.g1011),
        ("g1110", beside.g1110, alone.g1110),
        ("g0021", beside.g0021, alone.g0021),
    ] {
        assert!(
            (u[0] - v[0]).hypot(u[1] - v[1]) <= 1e-9 * v[0].hypot(v[1]),
            "{name}: {u:?} and {v:?}"
        );
    }
}

#[test]
fn a_frequency_that_no_group_carries_is_refused_by_the_floor() {
    let (a, b, _) = damped(OMEGA, 2.0);
    let p = [a, b, TAU];
    // Below the floor and away from the root `i OMEGA` of the group of x, whose own floor it
    // clears.
    for omega in [OMEGA / 4.0, 2.0 * OMEGA / 5.0] {
        let said = message(dde_lyapunov(
            &mut dde(&hayes(K, "\n")),
            &[0.0; 2],
            &p,
            omega,
        ));
        assert!(said.contains(FLOOR), "{omega}: {said}");
    }
    // A coupling both ways makes one group, and only the floor of the whole holds.
    let (a_text, b_text) = (format!("{a:e}"), format!("{b:e}"));
    let both = format!(
        "par a={a_text}, b={b_text}, tau={TAU}\n\
         x'=(-b*x-a*delay(x,tau))*(1+x)+1e-6*y\ny'=-{K}*y+1e-6*x\ndone\n"
    );
    for said in [
        message(dde_lyapunov(&mut dde(&both), &[0.0; 2], &p, OMEGA)),
        message(dde_lyapunov2(&mut dde(&both), &[0.0; 2], &p, OMEGA)),
    ] {
        assert!(said.contains(FLOOR), "{said}");
    }
}

// The group of the pair reads no delayed value. Its `Delta(0)` has the singular values `OMEGA`,
// below the resonance gate beside `K`, so the answer shows that the floor let the pair through.
#[test]
fn a_group_without_a_delay_carries_its_pair() {
    let src = format!(
        "par w={OMEGA}\nx'=-w*y-x*(x^2+y^2)\ny'=w*x-y*(x^2+y^2)\n\
         z'=-delay(z,1)\nf'=-{K}*f\ndone\n"
    );
    let said = message(dde_lyapunov(&mut dde(&src), &[0.0; 4], &[OMEGA], OMEGA));
    assert!(said.contains("Delta(0) is singular"), "{said}");
}
