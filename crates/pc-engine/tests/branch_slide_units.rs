//! The pitchfork of `branch_slide.rs` with the state or the parameter in other units. A step
//! that lands on the straight branch must be seen however small the state is against the
//! parameter (SPEC section 5, "A step onto the other branch").

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{Branch, EpSetup, Evaluator, Options, StopReason, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

/// `x' = r x - x^3` with the state `y = x / s` and the parameter `rho = r / q`, beside
/// `others` states that move with rho, from the upper half downwards in rho.
fn run(s: f64, q: f64, others: usize, hmax: f64, sign: f64, tol: f64) -> (Branch, f64) {
    let extra: String = (0..others)
        .map(|i| format!("z{i}'={q:?}*rho-z{i}\n"))
        .collect();
    let src = format!("par rho=1\ny'={q:?}*rho*y-({s:?})^2*y^3\n{extra}done\n");
    let mut map = SourceMap::new();
    let top = map.add("t.ode", &src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let y0 = sign * q.sqrt() / s;
    let mut u = vec![y0];
    u.extend(std::iter::repeat_n(q, others));
    let o = Options {
        bounds: (-1.0, 1.5),
        hmax,
        h0: hmax / 10.0,
        hmin: 1e-9,
        max_steps: 4000,
        direction: -1.0,
        tol_x: tol,
        tol_f: tol,
        ..Options::default()
    };
    let setup = EpSetup::new(0, vec![1.0], u);
    let b = continue_ep(m.as_mut(), &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
    (b, y0)
}

/// The default TolX and TolF.
const TOL: f64 = 1e-10;

const STEPS: [f64; 12] = [
    0.01, 0.02, 0.03, 0.05, 0.07, 0.1, 0.117, 0.12, 0.15, 0.2, 0.25, 0.3,
];

/// What a run that must follow the curved branch got wrong, if anything.
fn not_followed(b: &Branch, s: f64, q: f64, y0: f64) -> Option<String> {
    let found = b
        .specials
        .iter()
        .any(|p| p.label == "BP" && p.point.alpha.abs() <= 1e-6 && p.point.u[0].abs() * s <= 1e-3);
    let on_curve = b.points.iter().all(|p| {
        let y = p.u[0] * s;
        (q * p.alpha - y * y).abs() <= 1e-7 * q
    });
    let other_half = b.points[b.points.len() - 1].u[0] * y0 < 0.0;
    (!(found && on_curve && other_half && b.warnings.is_empty())).then(|| {
        format!(
            "found {found}, on curve {on_curve}, other half {other_half}, {:?}",
            b.warnings
        )
    })
}

fn check(cases: &[(f64, f64, usize)]) {
    let mut bad = Vec::new();
    for &(s, q, others) in cases {
        for hmax in STEPS {
            for sign in [-1.0, 1.0] {
                let (b, y0) = run(s, q, others, hmax, sign, TOL);
                if let Some(what) = not_followed(&b, s, q, y0) {
                    bad.push((s, q, others, hmax, sign, what));
                }
            }
        }
    }
    let shown: Vec<_> = bad.iter().take(6).collect();
    assert!(bad.is_empty(), "{} runs: {shown:#?}", bad.len());
}

// The state is 30, 100 and 1000 times smaller than the parameter, or the parameter 100 and
// 1e6 times larger than the state.
#[test]
fn a_pitchfork_with_a_small_state_is_followed() {
    check(&[
        (30.0, 1.0, 0),
        (100.0, 1.0, 0),
        (1000.0, 1.0, 0),
        (1.0, 1e-2, 0),
        (1.0, 1e-6, 0),
    ]);
}

#[test]
fn a_small_state_that_turns_beside_many_that_do_not_is_followed() {
    check(&[(100.0, 1.0, 40), (1.0, 1e-2, 40)]);
}

// Where the whole turn of the branch is shorter than Hmin the run cannot follow it. It then
// says so, or ends with a step that is too small. TolX and TolF are in the units of the state: at the defaults the two branches are
// closer than the tolerances long before the branch point, and no run can tell them apart.
#[test]
fn a_pitchfork_that_the_steps_cannot_follow_is_not_passed_in_silence() {
    let mut bad = Vec::new();
    for s in [1e6, 1e9] {
        for hmax in STEPS {
            for sign in [-1.0, 1.0] {
                let (b, y0) = run(s, 1.0, 0, hmax, sign, TOL / s);
                if not_followed(&b, s, 1.0, y0).is_some()
                    && b.warnings.is_empty()
                    && b.stop != StopReason::StepTooSmall
                {
                    bad.push((s, hmax, sign));
                }
            }
        }
    }
    assert!(bad.is_empty(), "{} runs: {bad:?}", bad.len());
}

// A chain of Brusselator cells rests at x_i = 1 while B grows. The rounding noise of those
// states is no unit: measured in it, noise would look like a turn and stop the run.
#[test]
fn a_chain_with_resting_states_is_not_stopped() {
    let n = 5;
    let mut src = String::from("par B=0.5, du=0.05, dv=0.4\n");
    for i in 1..=n {
        let (l, r) = (if i > 1 { i - 1 } else { i }, if i < n { i + 1 } else { i });
        src += &format!(
            "x{i}'=1-(B+1)*x{i}+x{i}^2*y{i}+du*(x{l}-2*x{i}+x{r})\n\
             y{i}'=B*x{i}-x{i}^2*y{i}+dv*(y{l}-2*y{i}+y{r})\n"
        );
    }
    src += "done\n";
    for hmax in [0.01, 0.03] {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", src.clone());
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
        let o = Options {
            bounds: (0.5, 8.0),
            hmax,
            max_steps: 100_000,
            ..Options::default()
        };
        let u: Vec<f64> = (0..n).flat_map(|_| [1.0, 0.5]).collect();
        let setup = EpSetup::new(0, vec![0.5, 0.05, 0.4], u);
        let b = continue_ep(m.as_mut(), &setup, &o, &AtomicBool::new(false), &mut |_| {}).unwrap();
        let hopf = b.specials.iter().filter(|p| p.label == "H").count();
        assert!(
            b.stop == StopReason::Bounds && hopf == 3 && b.warnings.is_empty(),
            "hmax {hmax}: {:?}, {hopf} H, {:?}",
            b.stop,
            b.warnings
        );
    }
}
