//! Starts of two-parameter curves when states and time are in large or small units. The
//! rank test of the start tangent compares equations of different units, so a regular
//! start was refused (SPEC section 6, "Start tangent in any units").

use pc_engine::{
    Branch, CurveSetup, EngineError, Evaluator, ModelEval, Options, build, continue_hopf_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const DEFICIENT: &str = "the curve Jacobian is rank deficient at the start";

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn hopf(src: &str, setup: &CurveSetup, opts: &Options) -> Result<Branch, EngineError> {
    let mut m = model(src);
    continue_hopf_curve(&mut *m, setup, opts, &AtomicBool::new(false), &mut |_| {})
}

/// The Brusselator with both states times `s` and the time divided by `t`: the `H` curve is
/// `b = 1 + a^2` with the equilibrium `(s a, s b / a)` and `omega = t a`.
#[test]
fn the_brusselator_hopf_curve_with_states_and_time_in_large_units() {
    let opts = Options {
        bounds: (0.0, 5.0),
        hmax: 0.2,
        max_steps: 30,
        ..Options::default()
    };
    for s in [1.0, 1e3, 1e6] {
        for t in [1.0, 1e3, 1e6] {
            let src = format!(
                "par a=1, b=2\nx'={t:e}*(a-(b+1)*(x/{s:e})+(x/{s:e})^2*(y/{s:e}))*{s:e}\n\
                 y'={t:e}*(b*(x/{s:e})-(x/{s:e})^2*(y/{s:e}))*{s:e}\ndone\n"
            );
            // Free b, then a; b is in Point.u and a is Point.alpha.
            let setup = CurveSetup::new([1, 0], vec![1.0, 2.0], vec![s, 2.0 * s]);
            let br =
                hopf(&src, &setup, &opts).unwrap_or_else(|e| panic!("s = {s:e}, t = {t:e}: {e}"));
            assert_eq!(br.points.len(), 31, "s = {s:e}, t = {t:e}: {:?}", br.stop);
            for p in &br.points {
                let (x, y, b, kappa, a) = (p.u[0], p.u[1], p.u[2], p.u[3], p.alpha);
                let at = format!("s = {s:e}, t = {t:e}, a = {a}");
                assert!((b - 1.0 - a * a).abs() < 1e-8, "{at}: b = {b}");
                assert!((x / (s * a) - 1.0).abs() < 1e-8, "{at}: x = {x}");
                assert!((y * a / (s * b) - 1.0).abs() < 1e-8, "{at}: y = {y}");
                assert!(
                    (kappa / (t * a).powi(2) - 1.0).abs() < 1e-8,
                    "{at}: {kappa}"
                );
            }
            // The first tangent points to increasing x, so to increasing a.
            assert!(
                br.points.last().unwrap().alpha > 1.0,
                "s = {s:e}, t = {t:e}"
            );
        }
    }
}

/// Starts that have no unique tangent stay refused in every unit: two parameters that enter
/// no equation, and families of centers, where the trace is zero at every equilibrium so
/// that one equation of the curve holds identically. Its row in the Jacobian is zero or
/// rounding noise, and no unit of measure makes it an equation.
#[test]
fn a_start_without_a_unique_tangent_stays_refused_in_every_unit() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    for s in [1.0, 1e3, 1e6] {
        for t in [1.0, 1e3, 1e6] {
            let unused = format!(
                "par mu=0, p=0, q=0\nx'={t:e}*(mu*x-y-x*(x^2+y^2))\n\
                 y'={t:e}*(x+mu*y-y*(x^2+y^2))\ndone\n"
            );
            let center =
                format!("par a=1, b=3\nx'={t:e}*(0.3*x-a*y)\ny'={t:e}*(b*x-0.3*y)\ndone\n");
            let lotka_volterra = format!(
                "par a=1.25, b=0.5, c=1, d=1\nx'={t:e}*(a*x-b*x*(y/{s:e}))\n\
                 y'={t:e}*(c*(x/{s:e})*y-d*y)\ndone\n"
            );
            for (name, src, free, p, u) in [
                (
                    "unused",
                    &unused,
                    [1, 2],
                    vec![0.0, 0.0, 0.0],
                    vec![0.0, 0.0],
                ),
                ("center", &center, [0, 1], vec![1.0, 3.0], vec![0.0, 0.0]),
                (
                    "Lotka-Volterra",
                    &lotka_volterra,
                    [0, 2],
                    vec![1.25, 0.5, 1.0, 1.0],
                    vec![s, 2.5 * s],
                ),
            ] {
                let setup = CurveSetup::new(free, p, u);
                let e = hopf(src, &setup, &opts).expect_err(name).to_string();
                // At large units the rounding of the start can exceed tol_f, which is
                // refused before the tangent is sought.
                assert!(
                    e.contains(DEFICIENT) || e.contains("is not on the Hopf curve"),
                    "{name}, s = {s:e}, t = {t:e}: {e}"
                );
            }
        }
    }
}
