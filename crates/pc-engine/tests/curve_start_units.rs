//! Starts of two-parameter curves when states and time are in large or small units. The
//! rank test of the start tangent compares equations of different units, so a regular
//! start was refused (SPEC section 6, "Start tangent in any units").

use pc_engine::{
    Branch, CurveSetup, EngineError, Evaluator, ModelEval, Options, StopReason, build,
    continue_hopf_curve, continue_lp_curve, continue_map_lp_curve, continue_map_ns_curve,
    continue_map_pd_curve,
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

/// The `PD` curve of the logistic map and the `NS` curve of the delayed logistic map with
/// the states times `s`.
#[test]
fn map_curves_with_states_in_large_and_small_units() {
    let opts = Options {
        bounds: (-5.0, 5.0),
        hmax: 0.05,
        max_steps: 20,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    // Below 1e-10 the states are under the default tol_x, which then limits the accuracy.
    for s in [1e-10, 1e-9, 1e-6, 1.0, 1e6, 1e9] {
        // PD: x = s z with z = (r + 1) / (2 r) and d = z - r z (1 - z).
        let mut m = model(&format!(
            "par r=3, d=0\nx(t+1)=r*x*(1-x/{s:e})+d*{s:e}\ndone\n"
        ));
        let setup = CurveSetup::new([0, 1], vec![3.0, 0.0], vec![2.0 / 3.0 * s]);
        let br = continue_map_pd_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
            .unwrap_or_else(|e| panic!("PD, s = {s:e}: {e}"));
        assert_eq!(br.points.len(), 21, "PD, s = {s:e}: {:?}", br.stop);
        for p in &br.points {
            let (z, r, d) = (p.u[0] / s, p.u[1], p.alpha);
            assert!(
                (z - (r + 1.0) / (2.0 * r)).abs() < 1e-8,
                "s = {s:e}: z = {z}"
            );
            assert!(
                (d - z + r * z * (1.0 - z)).abs() < 1e-8,
                "s = {s:e}: d = {d}"
            );
        }
        // NS: a = 2, x = y = s (1 + d) / 2 and cos(theta) = (1 - d) / 2.
        let mut m = model(&format!(
            "par a=2, d=0\nx(t+1)=a*x*(1-y/{s:e})+d*y\ny(t+1)=x\ndone\n"
        ));
        let setup = CurveSetup::new([0, 1], vec![2.0, 0.0], vec![0.5 * s, 0.5 * s]);
        let br = continue_map_ns_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
            .unwrap_or_else(|e| panic!("NS, s = {s:e}: {e}"));
        assert_eq!(br.points.len(), 21, "NS, s = {s:e}: {:?}", br.stop);
        for p in &br.points {
            let (x, y, a, kappa, d) = (p.u[0] / s, p.u[1] / s, p.u[2], p.u[3], p.alpha);
            assert!((a - 2.0).abs() < 1e-8, "s = {s:e}: a = {a}");
            assert!((x - 0.5 * (1.0 + d)).abs() < 1e-8, "s = {s:e}: x = {x}");
            assert!((x - y).abs() < 1e-8, "s = {s:e}: y = {y}");
            assert!((kappa - 0.5 * (1.0 - d)).abs() < 1e-8, "s = {s:e}: {kappa}");
        }
    }
}

/// Map curve starts without a unique tangent stay refused in every unit: two parameters
/// that enter no equation, and a map whose pair of multipliers has the modulus 1 at every
/// parameter.
#[test]
fn a_map_start_without_a_unique_tangent_stays_refused_in_every_unit() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    for s in [1e-9, 1.0, 1e6, 1e9] {
        let mut m = model(&format!(
            "par r=3, p=0, q=0\nx(t+1)=r*x*(1-x/{s:e})\ndone\n"
        ));
        let setup = CurveSetup::new([1, 2], vec![3.0, 0.0, 0.0], vec![2.0 / 3.0 * s]);
        let e = continue_map_pd_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
            .expect_err("unused parameters")
            .to_string();
        assert!(
            e.contains(DEFICIENT) || e.contains("did not converge"),
            "PD, s = {s:e}: {e}"
        );
        let mut m = model(&format!(
            "par a=1, b=0\nx(t+1)=0.6*x-0.8*a*y\ny(t+1)=0.8*x/a+0.6*y+b*{s:e}\ndone\n"
        ));
        let setup = CurveSetup::new([0, 1], vec![1.0, 0.0], vec![0.0, 0.0]);
        let e = continue_map_ns_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
            .expect_err("a family on the circle")
            .to_string();
        assert!(e.contains(DEFICIENT), "NS, s = {s:e}: {e}");
    }
}

/// A third equation that is zero in exact arithmetic gives a line of equilibria, so no start
/// has a unique tangent. Its derivatives are zero or rounding noise: the row of a state
/// equation is not divided by itself alone, or the noise would count as an equation.
#[test]
fn a_state_equation_that_is_noise_stays_refused_in_every_unit() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    for s in [1e-6, 1e-3, 1.0, 1e3, 1e6, 1e9] {
        for t in [1.0, 1e3, 1e6] {
            let (x, y) = (format!("(x/{s:e})"), format!("(y/{s:e})"));
            // The free state can start at any value, also a tiny one.
            for z0 in [0.0, 1e-30, 1e-12, 0.7] {
                for z in [
                    format!("{x}*{y}/{y}-{x}"),
                    format!("({x}+{y})^2-{x}^2-2*{x}*{y}-{y}^2"),
                    format!("{x}*sin({y})^2+{x}*cos({y})^2-{x}"),
                ] {
                    let src = format!(
                        "par a=1.3, b=2.69\nx'={t:e}*(a-(b+1)*{x}+{x}^2*{y})*{s:e}\n\
                     y'={t:e}*(b*{x}-{x}^2*{y})*{s:e}\nz'={t:e}*({z})\ndone\n"
                    );
                    let u0 = vec![1.3 * s, 2.69 / 1.3 * s, z0];
                    let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], u0);
                    let e = hopf(&src, &setup, &opts)
                        .map(|b| b.points.len())
                        .expect_err(&format!("s = {s:e}, t = {t:e}, z0 = {z0:e}, z' = {z}"))
                        .to_string();
                    assert!(
                        e.contains(DEFICIENT)
                            || e.contains("is not on the Hopf curve")
                            || e.contains("is not a Hopf point"),
                        "s = {s:e}, t = {t:e}, z' = {z}: {e}"
                    );
                }
            }
        }
    }
}

/// The same on a map curve: `z(t+1) - z` is zero in exact arithmetic.
#[test]
fn a_map_state_equation_that_is_noise_stays_refused_in_every_unit() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    for s in [1e-6, 1e-3, 1.0, 1e3, 1e6, 1e9] {
        let (x, y) = (format!("(x/{s:e})"), format!("(y/{s:e})"));
        for z in [
            format!("({x}*0.7)*({y}+0.3)/({y}+0.3)-{x}*0.7"),
            format!("({x}+0.37)^3-{x}^3-1.11*{x}^2-0.4107*{x}-0.050653"),
            format!("1/(1/({x}*0.3))-{x}*0.3"),
        ] {
            let mut m = model(&format!(
                "par a=2, d=0\nx(t+1)=a*x*(1-y/{s:e})+d*y\ny(t+1)=x\nz(t+1)=z+{z}\ndone\n"
            ));
            let setup = CurveSetup::new([0, 1], vec![2.0, 0.0], vec![0.5 * s, 0.5 * s, 0.7]);
            let e = continue_map_ns_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
                .map(|b| b.points.len())
                .expect_err(&format!("s = {s:e}, z = {z}"))
                .to_string();
            assert!(
                e.contains(DEFICIENT) || e.contains("did not converge"),
                "s = {s:e}, z = {z}: {e}"
            );
        }
    }
}

/// The options of a run in units `s`: the steps follow the size of the states.
fn options_for(s: f64) -> Options {
    Options {
        bounds: (-50.0, 50.0),
        hmax: 0.1 * s.max(1.0),
        h0: 0.01 * s.max(1.0),
        max_steps: 20,
        ..Options::default()
    }
}

/// The Brusselator with `x` in units `s`, `y` in units `1000 s`, a third state at zero and
/// the time divided by `t`. Returns the branch and the largest relative error of its points.
fn brusselator_apart(s: f64, t: f64) -> Result<(Branch, f64), EngineError> {
    let sy = 1000.0 * s;
    let src = format!(
        "par a=1, b=2\nx'={t:e}*(a-(b+1)*(x/{s:e})+(x/{s:e})^2*(y/{sy:e}))*{s:e}\n\
         y'={t:e}*(b*(x/{s:e})-(x/{s:e})^2*(y/{sy:e}))*{sy:e}\nz'={t:e}*(-z+0*x)\ndone\n"
    );
    let setup = CurveSetup::new([1, 0], vec![1.0, 2.0], vec![s, 2.0 * sy, 0.0]);
    let br = hopf(&src, &setup, &options_for(s))?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (x, y, b, kappa, a) = (p.u[0], p.u[1], p.u[3], p.u[4], p.alpha);
        err = err
            .max((b - 1.0 - a * a).abs())
            .max((x / (s * a) - 1.0).abs())
            .max((y * a / (sy * b) - 1.0).abs())
            .max((kappa / (t * a).powi(2) - 1.0).abs());
    }
    Ok((br, err))
}

/// The `NS` curve of the delayed logistic map with `x` in units `s` and `y` in units `1/s`.
fn delayed_logistic_apart(s: f64) -> Result<(Branch, f64), EngineError> {
    let is = 1.0 / s;
    let mut m = model(&format!(
        "par a=2, d=0\nx(t+1)=(a*(x/{s:e})*(1-y/{is:e})+d*(y/{is:e}))*{s:e}\n\
         y(t+1)=(x/{s:e})*{is:e}\ndone\n"
    ));
    let setup = CurveSetup::new([0, 1], vec![2.0, 0.0], vec![0.5 * s, 0.5 * is]);
    let cancel = AtomicBool::new(false);
    let br = continue_map_ns_curve(&mut *m, &setup, &options_for(s), &cancel, &mut |_| {})?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (x, y, a, kappa, d) = (p.u[0] / s, p.u[1] * s, p.u[2], p.u[3], p.alpha);
        err = err
            .max((a - 2.0).abs())
            .max((x - 0.5 * (1.0 + d)).abs())
            .max((y - 0.5 * (1.0 + d)).abs())
            .max((kappa - 0.5 * (1.0 - d)).abs());
    }
    Ok((br, err))
}

/// A start that the plain rank test refuses and the test in the units of each equation takes
/// can still be followed badly, because `tol_x` and `tol_f` are absolute. Such a run is
/// refused or it says so and names the units. A run that is right says nothing.
#[test]
fn a_start_in_units_far_from_one_is_right_or_names_the_units() {
    let names_units = |br: &Branch| br.warnings.iter().any(|w| w.contains("units"));
    let bad = [
        ("s=1 t=1e-6", brusselator_apart(1.0, 1e-6)),
        ("s=1e-12 t=1e-3", brusselator_apart(1e-12, 1e-3)),
        ("s=1e12 t=1", brusselator_apart(1e12, 1.0)),
        ("map s=1e-12", delayed_logistic_apart(1e-12)),
    ];
    for (name, run) in bad {
        if let Ok((br, err)) = run {
            assert!(
                (br.points.len() == 21 && err < 1e-6) || names_units(&br),
                "{name}: {} points, {:?}, error {err:e}, {:?}",
                br.points.len(),
                br.stop,
                br.warnings
            );
        }
    }
    let good = [
        ("s=1 t=1", brusselator_apart(1.0, 1.0)),
        ("s=1e3 t=1e3", brusselator_apart(1e3, 1e3)),
        ("s=1e6 t=1", brusselator_apart(1e6, 1.0)),
        ("s=1e9 t=1e9", brusselator_apart(1e9, 1e9)),
        ("map s=1", delayed_logistic_apart(1.0)),
        ("map s=1e3", delayed_logistic_apart(1e3)),
    ];
    for (name, run) in good {
        let (br, err) = run.unwrap_or_else(|e| panic!("{name}: {e}"));
        assert_eq!(br.points.len(), 21, "{name}: {:?}", br.stop);
        assert!(err < 1e-8, "{name}: error {err:e}");
        assert!(br.warnings.is_empty(), "{name}: {:?}", br.warnings);
    }
}

/// A state that is zero up to rounding, as at an equilibrium in the origin, has no size of its
/// own: it gives no warning about units on a curve that is right. The start of this model is
/// one that only the second rank test takes, because of its large nonlinear terms.
#[test]
fn states_that_are_zero_to_rounding_give_no_warning_about_units() {
    let src = "par b1=0, b2=-0.5, k=1e7\np1=4*z1+3*z2\np2=z1+z2\nq=p2-k*p1^2\nr2=p1^2+q^2\n\
               g1=b1*p1-q+b2*p1*r2+p1*r2^2\ng2=p1+b1*q+b2*q*r2+q*r2^2+2*k*p1*g1\n\
               z1'=g1-3*g2\nz2'=-g1+4*g2\ndone\n";
    let setup = CurveSetup::new([1, 0], vec![0.0, -0.52, 1e7], vec![0.0, 0.0]);
    let opts = Options {
        hmax: 0.05,
        max_steps: 60,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    let br = hopf(src, &setup, &opts).unwrap_or_else(|e| panic!("{e}"));
    assert_eq!(br.points.len(), 61, "{:?}", br.stop);
    for p in &br.points {
        assert!(p.u[0].abs() < 1e-12 && p.u[1].abs() < 1e-12, "{:?}", p.u);
        assert!((p.u[3] - 1.0).abs() < 1e-8, "{:?}", p.u);
    }
    assert!(
        br.warnings.iter().all(|w| !w.contains("units")),
        "{:?}",
        br.warnings
    );
}

/// A parameter or a state that is zero along the whole curve is computed as a few units of
/// rounding of the others when the equations are mixed. It has no size of its own then, and
/// gives no warning about units.
#[test]
fn unknowns_that_are_zero_along_a_mixed_map_curve_give_no_warning_about_units() {
    let opts = Options {
        bounds: (-1.0, 1.0),
        hmax: 0.05,
        max_steps: 400,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    // PD: the curve is a = 0 for every b, with the fixed point in the origin.
    let src = "par a=0, b=0\n\
               z1=0+(1.1410008355420118)*y1+(0.47066780233668115)*y2+(-0.44699671225491)*y3+(-0.05061479059628811)*y4\n\
               z2=0+(-0.06459783404068556)*y1+(0.9179555784564385)*y2+(-0.17427948617679773)*y3+(-0.13196741819695762)*y4\n\
               z3=0+(-0.305724826041484)*y1+(-0.19760555288239837)*y2+(0.8920070616692205)*y3+(-0.19337693310963594)*y4\n\
               z4=0+(-0.42724972659006116)*y1+(0.11872104913017384)*y2+(0.4727063601323427)*y3+(1.3888586710589785)*y4\n\
               g1=-z1+z2\n\
               g2=a*z1+(-1+b)*z2+z1^3-z1^2*z2\n\
               g3=0.5*z3\n\
               g4=-0.3*z4\n\
               y1(t+1)=0+(0.972)*g1+(-0.423)*g2+(0.379)*g3+(0.048)*g4\n\
               y2(t+1)=0+(0.166)*g1+(1.033)*g2+(0.214)*g3+(0.134)*g4\n\
               y3(t+1)=0+(0.402)*g1+(0.034)*g2+(1.229)*g3+(0.189)*g4\n\
               y4(t+1)=0+(0.148)*g1+(-0.23)*g2+(-0.32)*g3+(0.659)*g4\n\
               init y1=0\n\
               done\n";
    let setup = CurveSetup::new([0, 1], vec![0.0, -0.8], vec![0.0; 4]);
    let pd = continue_map_pd_curve(&mut *model(src), &setup, &opts, &cancel, &mut |_| {})
        .unwrap_or_else(|e| panic!("PD: {e}"));
    // LP: a = 0 for every b, and here the states come out as rounding.
    let src = "par a=0, b=0\n\
               z1=0+(0.7869984537423557)*y1+(-0.38845418005880733)*y2+(-0.04946832037396751)*y3+(0.09742238945232297)*y4\n\
               z2=0+(0.03090200549795751)*y1+(0.9870483265487215)*y2+(-0.029898770025023787)*y3+(0.12096881704867211)*y4\n\
               z3=0+(-0.3750541527633686)*y1+(0.9472558065157503)*y2+(2.0571966115069222)*y3+(-0.6115722283588442)*y4\n\
               z4=0+(0.6968577533193516)*y1+(-1.073380715108066)*y2+(-1.2396691976364156)*y3+(1.790747070367339)*y4\n\
               g1=z1+a*(1+b)+z1^2\n\
               g2=0.4*z2\n\
               g3=0.5*z3\n\
               g4=-0.3*z4\n\
               y1(t+1)=0+(1.339)*g1+(0.433)*g2+(-0.029)*g3+(-0.112)*g4\n\
               y2(t+1)=0+(0.015)*g1+(0.966)*g2+(-0.032)*g3+(-0.077)*g4\n\
               y3(t+1)=0+(0.107)*g1+(-0.307)*g2+(0.621)*g3+(0.227)*g4\n\
               y4(t+1)=0+(-0.438)*g1+(0.198)*g2+(0.422)*g3+(0.7130000000000001)*g4\n\
               init y1=0\n\
               done\n";
    let setup = CurveSetup::new([0, 1], vec![0.0, 0.5], vec![0.0; 4]);
    let lp = continue_map_lp_curve(&mut *model(src), &setup, &opts, &cancel, &mut |_| {})
        .unwrap_or_else(|e| panic!("LP: {e}"));
    for (name, br) in [("PD", &pd), ("LP", &lp)] {
        assert_eq!(br.stop, StopReason::Bounds, "{name}");
        for p in &br.points {
            assert!(
                p.u[..5].iter().all(|v| v.abs() < 1e-14),
                "{name}: {:?}",
                p.u
            );
        }
        assert_eq!(units_warnings(br), 0, "{name}: {:?}", br.warnings);
    }
}

/// A curve that stops at its first point says so in the singular.
#[test]
fn a_curve_that_stops_at_its_first_point_is_said_in_the_singular() {
    let (br, _) = delayed_logistic_apart(1e-12).unwrap_or_else(|e| panic!("{e}"));
    assert_eq!(br.points.len(), 1, "{:?}", br.stop);
    assert!(
        br.warnings.iter().any(|w| w.contains("first point")),
        "{:?}",
        br.warnings
    );
}

/// The largest relative error of the points of the predator-prey Hopf curve
/// `m = (K - 1) / (K + 1)` of Rosenzweig and MacArthur, states in units `s`, time divided by `t`.
fn predator_prey(s: f64, t: f64) -> Result<(Branch, f64), EngineError> {
    let src = format!(
        "par K=3, m=0.5\nx'={t:e}*((x/{s:e})*(1-(x/{s:e})/K)-(x/{s:e})*(y/{s:e})/(1+x/{s:e}))*{s:e}\n\
         y'={t:e}*((y/{s:e})*((x/{s:e})/(1+x/{s:e})-m))*{s:e}\ndone\n"
    );
    let y = (1.0 - 1.0 / 3.0) * 2.0;
    let setup = CurveSetup::new([0, 1], vec![3.0, 0.5], vec![s, y * s]);
    let br = hopf(&src, &setup, &options_for(s))?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (x, y, k, kappa, m) = (p.u[0] / s, p.u[1] / s, p.u[2], p.u[3], p.alpha);
        err = err
            .max(((k - 1.0) / (k + 1.0) / m - 1.0).abs())
            .max((x - m / (1.0 - m)).abs())
            .max((y - (1.0 - m / (1.0 - m) / k) * (1.0 + m / (1.0 - m))).abs())
            .max((kappa / (t * t * m * y / ((1.0 + x) * (1.0 + x))) - 1.0).abs());
    }
    Ok((br, err))
}

/// The fold curve `a = b^2 / 4` of `x' = a + b x + x^2`, `x` in units `s`, time divided by `t`.
fn fold_curve(s: f64, t: f64, opts: &Options) -> Result<(Branch, f64), EngineError> {
    let mut m = model(&format!(
        "par a=-0.25, b=1\nx'={t:e}*(a+b*(x/{s:e})+(x/{s:e})^2)*{s:e}\ny'=-{t:e}*(y-x)\ndone\n"
    ));
    let setup = CurveSetup::new([0, 1], vec![0.25, 1.0], vec![-0.5 * s, -0.5 * s]);
    let cancel = AtomicBool::new(false);
    let br = continue_lp_curve(&mut *m, &setup, opts, &cancel, &mut |_| {})?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (x, a, b) = (p.u[0] / s, p.u[2], p.alpha);
        err = err.max((a - b * b / 4.0).abs()).max((x + b / 2.0).abs());
    }
    Ok((br, err))
}

fn units_warnings(br: &Branch) -> usize {
    br.warnings.iter().filter(|w| w.contains("units")).count()
}

/// The plain rank test takes these starts, and `tol_x` and `tol_f` are too coarse for them
/// all the same: the curve is wrong, so it says so, once.
#[test]
fn a_wrong_curve_from_a_plain_start_in_far_units_names_the_units() {
    for (name, run) in [
        ("predator-prey s=1e-12 t=1e-6", predator_prey(1e-12, 1e-6)),
        ("Brusselator s=1e-9 t=1e-6", brusselator_apart(1e-9, 1e-6)),
        (
            "fold s=1e-12 t=1e-9",
            fold_curve(1e-12, 1e-9, &options_for(1e-12)),
        ),
        (
            "fold s=1e-9 t=1e-9",
            fold_curve(1e-9, 1e-9, &options_for(1e-9)),
        ),
        (
            "fold s=1e-12 t=1e-12",
            fold_curve(1e-12, 1e-12, &options_for(1e-12)),
        ),
        (
            "fold s=1e-12 t=1e-6",
            fold_curve(1e-12, 1e-6, &options_for(1e-12)),
        ),
        (
            "fold s=1e-12 t=1e-3",
            fold_curve(1e-12, 1e-3, &options_for(1e-12)),
        ),
        (
            "fold s=1e-9 t=1e-12",
            fold_curve(1e-9, 1e-12, &options_for(1e-9)),
        ),
        (
            "fold s=1e-9 t=1e-6",
            fold_curve(1e-9, 1e-6, &options_for(1e-9)),
        ),
    ] {
        // Rounding drives these runs, so one may end in an error or come out right elsewhere.
        if let Ok((br, err)) = run {
            let right = br.points.len() == 21 && err < 1e-6;
            assert!(
                right || units_warnings(&br) == 1,
                "{name}: error {err:e}, {:?}",
                br.warnings
            );
        }
    }
}

/// Curves that are right say nothing: in other units, on a model with one state, whose fold
/// function has nothing but rounding in its matrix, and at tolerances that a caller has made
/// coarse for a model in units near 1.
#[test]
fn a_right_curve_says_nothing_about_units() {
    for s in [1.0, 1e3, 1e6] {
        for t in [1e-3, 1.0, 1e3] {
            let (br, err) = fold_curve(s, t, &options_for(s)).unwrap_or_else(|e| panic!("{e}"));
            assert!(err < 1e-8, "fold s={s:e} t={t:e}: error {err:e}");
            assert_eq!(br.warnings, Vec::<String>::new(), "fold s={s:e} t={t:e}");
        }
    }
    let (br, err) = predator_prey(1.0, 1.0).unwrap_or_else(|e| panic!("{e}"));
    assert!(err < 1e-8, "predator-prey: error {err:e}");
    assert_eq!(br.warnings, Vec::<String>::new());
    // One state: the fold curve of the cusp normal form, a = -2 v^3, b = 3 v^2.
    let cancel = AtomicBool::new(false);
    for t in [1e-6, 1.0, 1e6] {
        let mut m = model(&format!("par a=2, b=3\nx'={t:e}*(a+b*x-x^3)\ndone\n"));
        let setup = CurveSetup::new([0, 1], vec![2.0, 3.0], vec![-1.0]);
        let opts = Options {
            bounds: (-1.0, 4.0),
            max_steps: 200,
            ..Options::default()
        };
        let br = continue_lp_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})
            .unwrap_or_else(|e| panic!("cusp t={t:e}: {e}"));
        assert_eq!(units_warnings(&br), 0, "cusp t={t:e}: {:?}", br.warnings);
    }
    let coarse = Options {
        tol_x: 1e-6,
        tol_f: 1e-6,
        ..options_for(1.0)
    };
    let (br, _) = fold_curve(1.0, 1.0, &coarse).unwrap_or_else(|e| panic!("{e}"));
    assert_eq!(
        units_warnings(&br),
        0,
        "coarse tolerances: {:?}",
        br.warnings
    );
}

/// Every unit from 1e-12 to 1e12: a third state whose equation is zero in exact arithmetic
/// is refused, also where the rounding of its derivatives, which is that of terms of the size
/// `t / s`, stands above the rank test.
#[test]
fn a_noise_equation_is_refused_from_tiny_states_to_large_rates() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    let units = [1e-12, 1e-9, 1e-6, 1e-3, 1.0, 1e3, 1e6, 1e9, 1e12];
    let mut taken = Vec::new();
    for s in units {
        for t in units {
            let (x, y) = (format!("(x/{s:e})"), format!("(y/{s:e})"));
            for z0 in [0.0, 1e-30, 0.7] {
                for z in [
                    format!("{x}*{y}/{y}-{x}"),
                    format!("({x}+{y})^2-{x}^2-2*{x}*{y}-{y}^2"),
                    format!("exp(3*ln({x}+0.3))-({x}+0.3)^3"),
                    format!("{x}*sin({y})^2+{x}*cos({y})^2-{x}"),
                ] {
                    let src = format!(
                        "par a=1.3, b=2.69\nx'={t:e}*(a-(b+1)*{x}+{x}^2*{y})*{s:e}\n\
                         y'={t:e}*(b*{x}-{x}^2*{y})*{s:e}\nz'={t:e}*({z})\ndone\n"
                    );
                    let u0 = vec![1.3 * s, 2.69 / 1.3 * s, z0];
                    let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], u0);
                    if let Ok(br) = hopf(&src, &setup, &opts) {
                        taken.push(format!(
                            "s = {s:e}, t = {t:e}, z0 = {z0:e}, z' = {z}: {} points",
                            br.points.len()
                        ));
                    }
                }
            }
        }
    }
    assert!(taken.is_empty(), "{taken:#?}");
}

/// A kink of the model at the start, where the derivative jumps, is no rounding noise.
#[test]
fn a_kink_at_the_start_is_not_taken_for_noise() {
    let opts = Options {
        max_steps: 10,
        bounds: (-1.0, 1.0),
        ..Options::default()
    };
    for z in [
        "abs(z-1)-3*(z-1)",
        "heav(z-1)*(z-1)-0.5*(z-1)",
        "max(z,1)-1-3*(z-1)",
    ] {
        let src = format!(
            "par mu=0, nu=0\nx'=(mu-nu)*x-y-x*(x^2+y^2)\ny'=x+(mu-nu)*y-y*(x^2+y^2)\nz'={z}\ndone\n"
        );
        let setup = CurveSetup::new([0, 1], vec![0.0, 0.0], vec![0.0, 0.0, 1.0]);
        let br = hopf(&src, &setup, &opts).unwrap_or_else(|e| panic!("z' = {z}: {e}"));
        assert_eq!(br.points.len(), 11, "z' = {z}: {:?}", br.stop);
    }
}

/// A derivative that nearly vanishes at the start, beside one that does not, is no noise:
/// also where the state of the equation is tiny, so that its own derivative counts for
/// little in the size of the row.
#[test]
fn an_equation_with_a_derivative_that_nearly_vanishes_is_not_taken_for_noise() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    for z in [
        "-z+(x-1.3)^2",
        "-z+(x-1.3)*(y-2.69/1.3)",
        "-2*z+(x-1.3)^3",
        "(x-1.3)^2+b-2.69-z",
    ] {
        for z0 in [0.0, 1e-30, 1e-17, 1e-12] {
            let src =
                format!("par a=1.3, b=2.69\nx'=a-(b+1)*x+x^2*y\ny'=b*x-x^2*y\nz'={z}\ndone\n");
            let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], vec![1.3, 2.69 / 1.3, z0]);
            let br =
                hopf(&src, &setup, &opts).unwrap_or_else(|e| panic!("z' = {z}, z0 = {z0:e}: {e}"));
            assert_eq!(br.points.len(), 11, "z' = {z}, z0 = {z0:e}: {:?}", br.stop);
        }
    }
}

/// An equation whose state derivatives all nearly vanish at the start is still one where
/// its parameter enters it: a zero-Hopf point, at which `z'` depends on `x` only to second
/// order. The curve stays at `x = 1.3`, `b = 2.69`, and the second free parameter runs.
#[test]
fn an_equation_that_only_its_parameter_holds_at_the_start_is_not_taken_for_noise() {
    let opts = Options {
        max_steps: 10,
        ..Options::default()
    };
    let src = "par a=1.3, b=2.69\nx'=a-(b+1)*x+x^2*y+(z-1)\ny'=b*x-x^2*y\n\
               z'=(b-2.69)+(x-1.3)^2\ndone\n";
    let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], vec![1.3, 2.69 / 1.3, 1.0]);
    let br = hopf(src, &setup, &opts).unwrap_or_else(|e| panic!("{e}"));
    assert_eq!(br.points.len(), 11, "{:?}", br.stop);
}

/// The states of `fold_curve` in units of their own: `x` in units `sx`, `y` in units `sy`.
fn fold_apart(sx: f64, sy: f64, t: f64) -> Result<(Branch, f64), EngineError> {
    let mut m = model(&format!(
        "par a=0.25, b=1\nx'={t:e}*(a+b*(x/{sx:e})+(x/{sx:e})^2)*{sx:e}\n\
         y'=-{t:e}*((y/{sy:e})-(x/{sx:e}))*{sy:e}\ndone\n"
    ));
    let setup = CurveSetup::new([0, 1], vec![0.25, 1.0], vec![-0.5 * sx, -0.5 * sy]);
    let big = sx.max(sy).max(1.0);
    let opts = Options {
        bounds: (-50.0, 50.0),
        hmax: 0.1 * big,
        h0: 0.01 * big,
        max_steps: 20,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let br = continue_lp_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (x, a, b) = (p.u[0] / sx, p.u[2], p.alpha);
        err = err
            .max((a - b * b / 4.0).abs() / (b * b / 4.0).max(1.0))
            .max((x + b / 2.0).abs() / (b / 2.0).abs().max(1.0));
    }
    Ok((br, err))
}

/// The Brusselator with two linear states behind it, `z = x` and `w = z y`, each state in a
/// unit of its own and the time divided by `t`. The curve is `b = 1 + a^2`, `kappa = t^2 a^2`.
fn brusselator_chain(s: [f64; 4], t: f64) -> Result<(Branch, f64), EngineError> {
    let [sx, sy, sz, sw] = s;
    let src = format!(
        "par a=1.3, b=2.69\n\
         x'={t:e}*(a-(b+1)*(x/{sx:e})+(x/{sx:e})^2*(y/{sy:e}))*{sx:e}\n\
         y'={t:e}*(b*(x/{sx:e})-(x/{sx:e})^2*(y/{sy:e}))*{sy:e}\n\
         z'={t:e}*((x/{sx:e})-(z/{sz:e}))*{sz:e}\n\
         w'={t:e}*(2*((z/{sz:e})*(y/{sy:e})-(w/{sw:e})))*{sw:e}\ndone\n"
    );
    let u0 = vec![1.3 * sx, 2.69 / 1.3 * sy, 1.3 * sz, 2.69 * sw];
    let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], u0);
    let big = s.iter().fold(1.0_f64, |big, s| big.max(*s));
    let opts = Options {
        bounds: (-50.0, 50.0),
        hmax: 0.1 * big,
        h0: 0.01 * big,
        max_steps: 20,
        ..Options::default()
    };
    let br = hopf(&src, &setup, &opts)?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (b, kappa, a) = (p.u[4], p.u[5], p.alpha);
        err = err
            .max((b - 1.0 - a * a).abs() / (1.0 + a * a))
            .max((p.u[0] / sx - a).abs() / a.abs().max(1.0))
            .max((kappa / (t * a).powi(2) - 1.0).abs());
    }
    Ok((br, err))
}

/// Two singular values are zero to rounding at the start, so their order is an accident, and
/// here the first of the two border vectors gives equations that are dependent to rounding.
#[test]
fn a_start_that_one_border_vector_refuses_is_taken_with_the_other() {
    for (s, t) in [
        ([1e-2, 1e2, 1.0, 1.0], 1e-2),
        ([1e-2, 1e2, 1.0, 1.0], 1e-3),
        ([1e-3, 1e3, 1.0, 1.0], 1.0),
    ] {
        let (br, err) = brusselator_chain(s, t).unwrap_or_else(|e| panic!("{s:?}, t={t:e}: {e}"));
        assert_eq!(br.points.len(), 21, "{s:?}, t={t:e}: {:?}", br.stop);
        assert!(err < 1e-8, "{s:?}, t={t:e}: error {err:e}");
    }
    // The NS curve a = 2 of the delayed logistic map, with a third state behind it.
    let mut m = model(
        "par a=2, d=0\n\
         x(t+1)=(a*(x/1e4)*(1-y/1e-2)+d*(y/1e-2))*1e4\n\
         y(t+1)=(x/1e4)*1e-2\n\
         z(t+1)=((x/1e4)+0.5*(z/1e2))*1e2\ndone\n",
    );
    let setup = CurveSetup::new([0, 1], vec![2.0, 0.0], vec![0.5e4, 0.5e-2, 1e2]);
    let opts = Options {
        bounds: (-5.0, 5.0),
        hmax: 0.05,
        max_steps: 20,
        ..Options::default()
    };
    let br = continue_map_ns_curve(&mut *m, &setup, &opts, &AtomicBool::new(false), &mut |_| {})
        .expect("NS");
    assert_eq!(br.points.len(), 21);
    for p in &br.points {
        assert!((p.u[3] - 2.0).abs() < 1e-8, "a = {}", p.u[3]);
        assert!((p.u[4] - 0.5 * (1.0 - p.alpha)).abs() < 1e-8);
    }
}

/// With states in units of their own a coupling of two states is far larger than any rate, so
/// it must not count as one in the sizes by which the points are judged.
#[test]
fn a_wrong_curve_with_states_in_units_of_their_own_names_the_units() {
    for (name, run) in [
        ("fold x 1e-12, y 1e3, t=1e-6", fold_apart(1e-12, 1e3, 1e-6)),
        (
            "fold x 1e-12, y 1e-3, t=1e-3",
            fold_apart(1e-12, 1e-3, 1e-3),
        ),
        ("fold x 1e-6, y 1e3, t=1e-12", fold_apart(1e-6, 1e3, 1e-12)),
        (
            "chain 1e3 1e-3 1e-3 1e3, t=1e-6",
            brusselator_chain([1e3, 1e-3, 1e-3, 1e3], 1e-6),
        ),
        (
            "chain 1e-6 1e6 1e-3 1e-3, t=1e-3",
            brusselator_chain([1e-6, 1e6, 1e-3, 1e-3], 1e-3),
        ),
        (
            "chain 1e4 1e-3 1e5 1e-3, t=1e-1",
            brusselator_chain([1e4, 1e-3, 1e5, 1e-3], 1e-1),
        ),
    ] {
        // Rounding drives these runs, so one may end in an error or come out right elsewhere.
        if let Ok((br, err)) = run {
            let right = br.points.len() == 21 && err < 1e-6;
            assert!(
                right || units_warnings(&br) == 1,
                "{name}: error {err:e}, {:?}",
                br.warnings
            );
        }
    }
    // The same runs in units near 1 are right and say nothing.
    for (br, err) in [
        fold_apart(1.0, 1.0, 1.0),
        fold_apart(1e-2, 1e2, 1.0),
        brusselator_chain([1.0, 1.0, 1.0, 1.0], 1.0),
        brusselator_chain([1e-2, 1e2, 1.0, 1.0], 1e-2),
    ]
    .map(|run| run.unwrap_or_else(|e| panic!("{e}")))
    {
        assert!(err < 1e-8, "error {err:e}");
        assert_eq!(br.warnings, Vec::<String>::new());
    }
}

/// A fold curve with `x` in units `sx`, `y` in units `sy` and the time divided by `t`. With
/// `rest` not 0 the state rests at `rest` and the curve is `a = b^2 / 2`, else it is
/// `a = b^2 / 4` through the origin.
fn fold_below_tol_x(sx: f64, sy: f64, t: f64, rest: f64) -> Result<(Branch, f64), EngineError> {
    let z = format!("((x/{sx:e})-{rest:e})");
    let shift = if rest == 0.0 { "" } else { "-b^2/4" };
    let mut m = model(&format!(
        "par a=0, b=0\nx'={t:e}*(a{shift}+b*{z}+{z}^2)*{sx:e}\n\
         y'=-{t:e}*((y/{sy:e})-{z})*{sy:e}\ndone\n"
    ));
    let (a, b, div) = if rest == 0.0 {
        (0.0, 0.0, 4.0)
    } else {
        (0.5, 1.0, 2.0)
    };
    let u0 = vec![(rest - b / 2.0) * sx, -b / 2.0 * sy];
    let setup = CurveSetup::new([0, 1], vec![a, b], u0);
    let big = sx.max(sy).max(1.0);
    let opts = Options {
        bounds: (-50.0, 50.0),
        hmax: 0.1 * big,
        h0: 0.01 * big,
        max_steps: 20,
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let br = continue_lp_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {})?;
    let mut err = 0.0_f64;
    for p in &br.points {
        let (a, b) = (p.u[2], p.alpha);
        err = err
            .max((a - b * b / div).abs() / (b * b / div).max(1.0))
            .max((p.u[0] / sx - rest + b / 2.0).abs() / (b / 2.0).abs().max(1.0));
    }
    Ok((br, err))
}

/// A state smaller than `tol_x` leaves the curve free to run off in a parameter, without a
/// miss that stands out against the terms of an equation.
#[test]
fn a_curve_off_in_a_parameter_names_the_units() {
    for (name, run) in [
        (
            "cusp in the origin",
            fold_below_tol_x(1e-12, 1e6, 1e-3, 0.0),
        ),
        ("x rests at 1e6", fold_below_tol_x(1e-12, 1.0, 1e-3, 1e6)),
        (
            "x rests at 1e6, both small",
            fold_below_tol_x(1e-12, 1e-12, 1e-3, 1e6),
        ),
    ] {
        if let Ok((br, err)) = run {
            let right = br.points.len() == 21 && err < 1e-6;
            assert!(
                right || units_warnings(&br) == 1,
                "{name}: error {err:e}, {:?}",
                br.warnings
            );
        }
    }
    // The same runs in units near 1 are right and say nothing.
    for (br, err) in [
        fold_below_tol_x(1.0, 1.0, 1.0, 0.0),
        fold_below_tol_x(1e-2, 1e2, 1.0, 0.0),
    ]
    .map(|run| run.unwrap_or_else(|e| panic!("{e}")))
    {
        assert!(err < 1e-8, "error {err:e}");
        assert_eq!(br.warnings, Vec::<String>::new());
    }
}

/// With looser tolerances a point may be that much further off its curve, which says nothing
/// about the units of the model.
#[test]
fn a_start_within_loose_tolerances_is_not_said_to_be_off() {
    let src = "par a=1.3, b=2.69\nx'=a-(b+1)*x+x^2*y\ny'=b*x-x^2*y\ndone\n";
    for tol in [1e-6, 1e-4] {
        let opts = Options {
            max_steps: 10,
            tol_x: tol,
            tol_f: tol,
            ..Options::default()
        };
        let setup = CurveSetup::new([1, 0], vec![1.3, 2.69], vec![1.3 + 3e-7, 2.69 / 1.3]);
        let br = hopf(src, &setup, &opts).unwrap_or_else(|e| panic!("tol = {tol:e}: {e}"));
        assert_eq!(br.warnings, Vec::<String>::new(), "tol = {tol:e}");
    }
}
