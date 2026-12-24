//! Tests that are rounding noise make no labels and no coefficients, and tests that are truly
//! small keep them (SPEC sections 6, 8v and 8x). Every floor has a model where the
//! coefficient is zero by symmetry next to one where it is small and not zero, with the
//! states measured in units of 1e-4, 1 and 1e4.

mod common;

use pc_engine::{
    Branch, CurveSetup, EpSetup, Evaluator, MapAsRoot, ModelEval, Options, SpecialPoint, build,
    continue_ep, continue_hopf_curve, continue_lp_curve, continue_map_lp_curve,
    continue_map_ns_curve, continue_map_pd_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const SIZES: [f64; 3] = [1e-4, 1.0, 1e4];
const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

fn model(src: &str, ev: &Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, ev.clone()).expect("builds")
}

#[derive(Clone, Copy)]
enum Curve {
    Hopf,
    Fold,
    MapLp,
    MapPd,
    MapNs,
}

/// Both directions of the curve through `setup`, with the second parameter in `bounds`.
fn both_directions(
    curve: Curve,
    src: &str,
    ev: &Evaluator,
    setup: &CurveSetup,
    opts: &Options,
) -> Vec<Branch> {
    let follow = match curve {
        Curve::Hopf => continue_hopf_curve,
        Curve::Fold => continue_lp_curve,
        Curve::MapLp => continue_map_lp_curve,
        Curve::MapPd => continue_map_pd_curve,
        Curve::MapNs => continue_map_ns_curve,
    };
    [1.0, -1.0]
        .iter()
        .map(|&direction| {
            let mut m = model(src, ev);
            let opts = Options {
                direction,
                ..opts.clone()
            };
            let b = follow(
                m.as_mut(),
                setup,
                &opts,
                &AtomicBool::new(false),
                &mut |_| {},
            )
            .unwrap_or_else(|e| panic!("{ev:?} direction {direction}: {e}"));
            assert!(
                b.points.len() > 5,
                "{ev:?} direction {direction}: {} points, {:?}, {:?}",
                b.points.len(),
                b.stop,
                b.warnings
            );
            b
        })
        .collect()
}

fn options(bounds: (f64, f64), hmax: f64, max_steps: usize) -> Options {
    Options {
        bounds,
        hmax,
        max_steps,
        ..Options::default()
    }
}

fn specials<'a>(runs: &'a [Branch], label: &str) -> Vec<&'a SpecialPoint> {
    runs.iter()
        .flat_map(|b| &b.specials)
        .filter(|s| s.label == label)
        .collect()
}

fn warnings(runs: &[Branch]) -> Vec<&String> {
    runs.iter().flat_map(|b| &b.warnings).collect()
}

/// Lotka-Volterra with harvesting, `h = 0`: a line of centers, so `l1 = 0` on the whole
/// Hopf curve, while its terms are not zero.
const LOTKA: &str = "par a=1.1, b=0.4, c=0.4, d=0.1, h=0, s=1\n\
    x'=a*x-b*x*y/s-h*x^2/s\ny'=-c*y+d*x*y/s\ndone\n";

/// `z' = i w z + z^2` in sheared coordinates, a holomorphic field: every term of `l1` is zero.
/// `del` adds `del (w - 3/2) z |z|^2`, whose `l1` changes sign at `w = 3/2`.
const HOLOMORPHIC: &str = "par mu=0, w=1.1, del=0, s=1\n\
    ex=x/s-0.5*y/s-2\ney=y/s-3\nr2=ex^2+ey^2\n\
    fx=mu*ex-w*ey+ex^2-ey^2+del*(w-1.5)*ex*r2\nfy=w*ex+mu*ey+2*ex*ey+del*(w-1.5)*ey*r2\n\
    x'=s*(fx+0.5*fy)\ny'=s*fy\ndone\n";

/// A linear rotation pair beside a nonlinear third state, mixed by a change of variables:
/// the second derivative is zero on the plane of the pair, so `l1 = 0`.
const LINEAR_PAIR: &str = "par mu=0, w=1.1, s=1\n\
    ex=0.9*a/s+0.2*b/s-0.3*c/s\ney=-0.1*a/s+1.1*b/s+0.2*c/s\nez=0.25*a/s-0.2*b/s+0.95*c/s\n\
    fx=mu*ex-w*ey\nfy=w*ex+mu*ey\nfz=-ez+0.7*ez^2\n\
    a'=s*(1.0027726432532347*fx-0.12014787430683918*fy+0.34195933456561922*fz)\n\
    b'=s*(0.13401109057301294*fx+0.85951940850277253*fy-0.13863216266173753*fz)\n\
    c'=s*(-0.23567467652495377*fx+0.21256931608133089*fy+0.93345656192236592*fz)\ndone\n";

#[test]
fn a_first_lyapunov_coefficient_of_rounding_noise_gives_no_gh() {
    for ev in &BOTH {
        for s in SIZES {
            let what = format!("{ev:?} s = {s}");
            let lotka = CurveSetup::new(
                [4, 0],
                vec![1.1, 0.4, 0.4, 0.1, 0.0, s],
                vec![4.0 * s, 2.75 * s],
            );
            let holo = CurveSetup::new([1, 0], vec![0.0, 1.1, 0.0, s], vec![3.5 * s, 3.0 * s]);
            // The equilibrium X = Y = 0: x/s - y/(2s) = 2, y/s = 3.
            let linear = CurveSetup::new([1, 0], vec![0.0, 1.1, s], vec![0.0; 3]);
            let wide = options((-10.0, 10.0), 0.05, 60);
            for (name, src, setup, opts) in [
                ("lotka", LOTKA, &lotka, options((-10.0, 10.0), 1.0, 200)),
                ("holomorphic", HOLOMORPHIC, &holo, wide.clone()),
                ("linear pair", LINEAR_PAIR, &linear, wide),
            ] {
                let runs = both_directions(Curve::Hopf, src, ev, setup, &opts);
                let gh = specials(&runs, "GH");
                assert!(
                    gh.is_empty(),
                    "{what} {name}: {} GH labels, first at {:?}",
                    gh.len(),
                    gh.first().map(|s| (s.point.alpha, s.extras.coefficient))
                );
            }
        }
    }
}

#[test]
fn a_small_first_lyapunov_coefficient_keeps_its_gh() {
    for ev in &BOTH {
        for s in SIZES {
            for del in [1e-2, 1e-7] {
                let setup = CurveSetup::new([1, 0], vec![0.0, 1.1, del, s], vec![3.5 * s, 3.0 * s]);
                let opts = options((-10.0, 10.0), 0.05, 60);
                let runs = both_directions(Curve::Hopf, HOLOMORPHIC, ev, &setup, &opts);
                let gh = specials(&runs, "GH");
                let at: Vec<f64> = gh.iter().map(|s| s.point.u[2]).collect();
                assert!(
                    gh.len() == 1 && (at[0] - 1.5).abs() < 1e-6,
                    "{ev:?} s = {s} del = {del}: GH at w = {at:?}"
                );
            }
        }
    }
}

/// The offsets of the symmetry point at state size `s`. At `s = 1e4` only 0: the pitchfork
/// leaves `u` undetermined at the point itself, and there the rounding of an offset stops the
/// search for the point.
fn offsets(s: f64) -> Vec<f64> {
    if s > 1.0 {
        vec![0.0]
    } else {
        vec![0.0, 0.3, 0.7]
    }
}

/// A pitchfork-Hopf point about `u = s c0` with the cubic written out, so the second
/// derivative that vanishes by symmetry is computed as rounding noise. `del v^2` gives a
/// small true `b = del/s`; `sym` and `del2` set `c = G011`.
const PITCHFORK_HOPF: &str = "par mu=0, lam=-0.5, c0=0.3, k=0.7, del=0, sym=0.8, asym=0, s=1\n\
    v=u/s-c0\nex=x/s\ney=y/s\nr2=ex^2+ey^2\n\
    u'=s*(lam*v+del*v^2-((u/s)^3-3*c0*(u/s)^2+3*c0^2*(u/s)-c0^3)+sym*r2+asym*(ex^2-ey^2))\n\
    x'=s*(mu*ex-ey+k*v*ex-ex*r2)\ny'=s*(ex+mu*ey+k*v*ey-ey*r2)\ndone\n";

/// The `ZH` point of [`PITCHFORK_HOPF`] on its Hopf curve `mu = 0`, at `lam = 0`.
fn zero_hopf(ev: &Evaluator, s: f64, c0: f64, del: f64, sym: f64, asym: f64) -> Vec<Branch> {
    let setup = CurveSetup::new(
        [1, 0],
        vec![0.0, -0.5, c0, 0.7, del, sym, asym, s],
        vec![s * c0, 0.0, 0.0],
    );
    let opts = options((-1.0, 1.0), 0.07, 30);
    both_directions(Curve::Hopf, PITCHFORK_HOPF, ev, &setup, &opts)
}

#[test]
fn a_zero_hopf_coefficient_of_rounding_noise_is_refused_with_a_warning() {
    for ev in &BOTH {
        for s in SIZES {
            for c0 in offsets(s) {
                // G200 is zero by the symmetry v -> -v, then G011 by (x, y) -> (y, x).
                for (name, del, sym, asym) in [("G200", 0.0, 0.8, 0.0), ("G011", 0.4, 0.0, 0.8)] {
                    let what = format!("{ev:?} s = {s} c0 = {c0} {name}");
                    let runs = zero_hopf(ev, s, c0, del, sym, asym);
                    let zh = specials(&runs, "ZH");
                    assert_eq!(
                        zh.len(),
                        1,
                        "{what}: {:?} {:?}",
                        warnings(&runs),
                        runs.iter()
                            .map(|r| (
                                r.stop.clone(),
                                r.points.len(),
                                r.points.last().map(|p| p.u.clone())
                            ))
                            .collect::<Vec<_>>()
                    );
                    assert_eq!(zh[0].extras.coefficient, None, "{what}: {:?}", zh[0].extras);
                    let w = warnings(&runs);
                    assert!(
                        w.iter().any(|w| w.starts_with("ZH point at alpha = ")
                            && w.contains("no normal form coefficient")
                            && w.contains("G200 or G011 is zero")),
                        "{what}: {w:?}"
                    );
                }
            }
        }
    }
}

#[test]
fn a_small_zero_hopf_coefficient_is_reported() {
    for ev in &BOTH {
        for s in SIZES {
            for c0 in offsets(s) {
                let what = format!("{ev:?} s = {s} c0 = {c0}");
                let runs = zero_hopf(ev, s, c0, 1e-7, 0.8, 0.0);
                let zh = specials(&runs, "ZH");
                assert_eq!(
                    zh.len(),
                    1,
                    "{what}: {:?} {:?}",
                    warnings(&runs),
                    runs.iter()
                        .map(|r| (
                            r.stop.clone(),
                            r.points.len(),
                            r.points.last().map(|p| p.u.clone())
                        ))
                        .collect::<Vec<_>>()
                );
                let b = zh[0].extras.coefficient.expect("b");
                assert!((b / (1e-7 / s) - 1.0).abs() < 1e-5, "{what}: b = {b:e}");
                // G011 is the second derivative of 0.8 (X^2 + Y^2) on the unit eigenvector.
                let c = zh[0].extras.coefficient2.expect("c");
                assert!((c * s / 1.6 - 1.0).abs() < 1e-5, "{what}: c = {c:e}");
                let runs = zero_hopf(ev, s, c0, 0.4, 1e-7, 0.8);
                let zh = specials(&runs, "ZH");
                assert_eq!(
                    zh.len(),
                    1,
                    "{what}: {:?} {:?}",
                    warnings(&runs),
                    runs.iter()
                        .map(|r| (
                            r.stop.clone(),
                            r.points.len(),
                            r.points.last().map(|p| p.u.clone())
                        ))
                        .collect::<Vec<_>>()
                );
                let c = zh[0].extras.coefficient2.expect("c");
                assert!((c * s / 2e-7 - 1.0).abs() < 1e-5, "{what}: c = {c:e}");
            }
        }
    }
}

/// The same zero-Hopf point found on a fold curve: `G011 = 0` by symmetry.
#[test]
fn a_fold_curve_refuses_a_zero_hopf_coefficient_of_rounding_noise_too() {
    const SRC: &str = "par b1=0, mu=-0.3, c0=0.3, asym=0.8, s=1\n\
        v=u/s-c0\nex=x/s\ney=y/s\nr2=ex^2+ey^2\n\
        u'=s*(b1+(u/s)^2-2*c0*(u/s)+c0^2+asym*(ex^2-ey^2))\n\
        x'=s*(mu*ex-ey+v*ex-ex*r2)\ny'=s*(ex+mu*ey+v*ey-ey*r2)\ndone\n";
    for ev in &BOTH {
        for s in SIZES {
            let what = format!("{ev:?} s = {s}");
            let setup = CurveSetup::new(
                [0, 1],
                vec![0.0, -0.3, 0.3, 0.8, s],
                vec![0.3 * s, 0.0, 0.0],
            );
            let opts = options((-1.0, 1.0), 0.07, 30);
            let runs = both_directions(Curve::Fold, SRC, ev, &setup, &opts);
            let zh = specials(&runs, "ZH");
            assert_eq!(
                zh.len(),
                1,
                "{what}: {:?} {:?}",
                warnings(&runs),
                runs.iter()
                    .map(|r| (
                        r.stop.clone(),
                        r.points.len(),
                        r.points.last().map(|p| (
                            p.alpha,
                            p.u.clone(),
                            p.eigenvalues.clone(),
                            p.codim2.clone()
                        ))
                    ))
                    .collect::<Vec<_>>()
            );
            assert_eq!(zh[0].extras.coefficient, None, "{what}: {:?}", zh[0].extras);
            let w = warnings(&runs);
            assert!(
                w.iter().any(|w| w.contains("G200 or G011 is zero")),
                "{what}: {w:?}"
            );
        }
    }
}

/// The NS special of a map branch, with the delayed logistic pair (NS at `r = 2` with
/// `theta = pi/3`) beside a block whose pair sits on the unit circle all the time.
#[test]
fn an_ns_coefficient_is_that_of_the_pair_that_crosses() {
    let blocks = [
        (
            "(cos(2.3)*u-sin(2.3)*v)*(49*(1/49))",
            "(sin(2.3)*u+cos(2.3)*v)*(49*(1/49))",
        ),
        (
            "(cos(1)*u-sin(1)*v)*((0.1+0.2)/0.3)",
            "(sin(1)*u+cos(1)*v)*((0.1+0.2)/0.3)",
        ),
        ("0.6*u-0.8*v", "0.8*u+0.6*v"),
    ];
    for ev in &BOTH {
        for s in SIZES {
            for (fu, fv) in blocks {
                let what = format!("{ev:?} s = {s} u' = {fu}");
                let src = format!(
                    "par r=1.5, s=1\nx(t+1)=r*x*(1-y/s)\ny(t+1)=x\nu(t+1)={fu}\nv(t+1)={fv}\ndone\n"
                );
                let mut inner = model(&src, ev);
                let mut g = MapAsRoot::new(inner.as_mut());
                let third = s / 3.0;
                let setup = EpSetup::new(0, vec![1.5, s], vec![third, third, 0.0, 0.0]);
                let opts = options((1.2, 2.4), 0.05 * s.max(1.0), 2000);
                let b = continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {})
                    .unwrap();
                let ns: Vec<&SpecialPoint> =
                    b.specials.iter().filter(|p| p.label == "NS").collect();
                assert_eq!(
                    ns.len(),
                    1,
                    "{what}: {:?} {:?} {} points {:?} {:?}",
                    b.warnings,
                    b.stop,
                    b.points.len(),
                    b.points.last().map(|p| (p.alpha, p.u.clone())),
                    b.specials
                        .iter()
                        .map(|s| (s.label.clone(), s.point.alpha))
                        .collect::<Vec<_>>()
                );
                let theta = ns[0]
                    .extras
                    .values
                    .iter()
                    .find(|v| v.0 == "theta")
                    .map(|v| v.1)
                    .expect("theta");
                assert!(
                    (theta - std::f64::consts::FRAC_PI_3).abs() < 1e-6,
                    "{what}: theta = {theta}"
                );
                let d = ns[0].extras.coefficient.expect("d");
                assert!((d * s * s + 1.0).abs() < 1e-5, "{what}: d = {d:e}");
            }
        }
    }
}

/// The column of codim-2 test `i` on every point of the runs.
fn column(runs: &[Branch], i: usize) -> impl Iterator<Item = f64> + '_ {
    runs.iter()
        .flat_map(move |b| b.points.iter().map(move |p| p.codim2[i]))
}

const CH: usize = 7;

/// `z' = z^2 + c`: holomorphic, so `c1 = 0` on the whole NS curve, the main cardioid.
const QUADRATIC: &str = "par a=0, b=0, s=1\nex=x/s\ney=y/s\n\
    x(t+1)=s*(ex^2-ey^2+a)\ny(t+1)=s*(2*ex*ey+b)\ndone\n";

/// `z' = (1+a) e^(i th) z / (1+z)`: linearizable by a Moebius change, so `c1 = 0`.
const MOEBIUS_NS: &str = "par a=0, th=0.3, s=1\nex=x/s\ney=y/s\n\
    den=(1+ex)^2+ey^2\nww=ex+ex^2+ey^2\n\
    x(t+1)=s*(1+a)*(cos(th)*ww-sin(th)*ey)/den\ny(t+1)=s*(1+a)*(sin(th)*ww+cos(th)*ey)/den\ndone\n";

/// A linear rotation pair on the unit circle beside a nonlinear state, mixed by a change of
/// variables: the second derivative is zero on the plane of the pair.
const LINEAR_NS: &str = "par a=0, th=1, s=1\n\
    ex=0.9*p/s+0.2*q/s-0.3*r/s\ney=-0.1*p/s+1.1*q/s+0.2*r/s\nez=0.25*p/s-0.2*q/s+0.95*r/s\n\
    fx=(1+a)*(cos(th)*ex-sin(th)*ey)\nfy=(1+a)*(sin(th)*ex+cos(th)*ey)\nfz=0.4*ez+0.7*ez^2\n\
    p(t+1)=s*(1.0027726432532347*fx-0.12014787430683918*fy+0.34195933456561922*fz)\n\
    q(t+1)=s*(0.13401109057301294*fx+0.85951940850277253*fy-0.13863216266173753*fz)\n\
    r(t+1)=s*(-0.23567467652495377*fx+0.21256931608133089*fy+0.93345656192236592*fz)\ndone\n";

#[test]
fn ch_is_not_defined_where_c1_is_rounding_noise() {
    let z = (0.5 * 1f64.cos(), 0.5 * 1f64.sin());
    let c = (z.0 - (z.0 * z.0 - z.1 * z.1), z.1 - 2.0 * z.0 * z.1);
    for ev in &BOTH {
        for s in SIZES {
            let cardioid = CurveSetup::new([0, 1], vec![c.0, c.1, s], vec![s * z.0, s * z.1]);
            let moebius = CurveSetup::new([0, 1], vec![0.0, 0.3, s], vec![0.0, 0.0]);
            let linear = CurveSetup::new([0, 1], vec![0.0, 1.0, s], vec![0.0; 3]);
            for (name, src, setup, opts) in [
                (
                    "cardioid",
                    QUADRATIC,
                    &cardioid,
                    options((-2.0, 2.0), 0.02, 150),
                ),
                (
                    "moebius",
                    MOEBIUS_NS,
                    &moebius,
                    options((0.2, 3.0), 0.05, 200),
                ),
                ("linear", LINEAR_NS, &linear, options((0.2, 3.0), 0.05, 200)),
            ] {
                let what = format!("{ev:?} s = {s} {name}");
                let runs = both_directions(Curve::MapNs, src, ev, setup, &opts);
                assert!(
                    specials(&runs, "CH").is_empty(),
                    "{what}: {} CH labels",
                    specials(&runs, "CH").len()
                );
                let shown: Vec<f64> = column(&runs, CH).filter(|v| !v.is_nan()).collect();
                assert!(
                    shown.is_empty(),
                    "{what}: CH values {:?}",
                    &shown[..shown.len().min(5)]
                );
            }
        }
    }
}

#[test]
fn a_small_c1_keeps_its_ch() {
    const SRC: &str = "par a1=0, a2=-0.5, del=0, s=1\nex=x/s\ney=y/s\nr2=ex^2+ey^2\n\
        gx=ex+ex^2-ey^2+del*r2*(a2*ex-ey)\ngy=ey+2*ex*ey+del*r2*(a2*ey+ex)\n\
        x(t+1)=s*(1+a1)*(cos(1)*gx-sin(1)*gy)\ny(t+1)=s*(1+a1)*(sin(1)*gx+cos(1)*gy)\ndone\n";
    for ev in &BOTH {
        for s in SIZES {
            for del in [1e-2, 1e-7] {
                let what = format!("{ev:?} s = {s} del = {del}");
                let setup = CurveSetup::new([0, 1], vec![0.0, -0.5, del, s], vec![0.0, 0.0]);
                let opts = options((-1.0, 1.0), 0.05, 200);
                let runs = both_directions(Curve::MapNs, SRC, ev, &setup, &opts);
                let ch = specials(&runs, "CH");
                assert!(
                    ch.len() == 1 && ch[0].point.alpha.abs() < 1e-6,
                    "{what}: CH at {:?}",
                    ch.iter().map(|s| s.point.alpha).collect::<Vec<_>>()
                );
            }
        }
    }
}

/// `u' = -(1+a) u / (1+b u)` is its own inverse at `a = 0`: the flip coefficient is zero on
/// the whole PD curve.
const MOEBIUS_PD: &str = "par a=0, b=0.3, s=1\n\
    u=(0.8*y1/s+0.2*y2/s)/0.94\nv=(-0.3*y1/s+1.1*y2/s)/0.94\n\
    f=-(1+a)*u/(1+b*u)\ng=0.4*v+u*u\n\
    y1(t+1)=s*(1.1*f-0.2*g)\ny2(t+1)=s*(0.3*f+0.8*g)\ndone\n";

/// A flip with `b = del a2`: the quadratic and cubic terms cancel up to `del`.
const SMALL_FLIP: &str = "par a1=0, a2=-0.5, del=0, s=1\nex=x/s\n\
    x(t+1)=s*(-(1+a1)*ex+ex^2+(del*a2-1)*ex^3)\ny(t+1)=y/2\ndone\n";

#[test]
fn gpd_from_rounding_noise_gives_no_label_and_a_small_one_stays() {
    for ev in &BOTH {
        for s in SIZES {
            let setup = CurveSetup::new([0, 1], vec![0.0, 0.3, s], vec![0.0, 0.0]);
            let opts = options((0.1, 2.0), 0.02, 200);
            let runs = both_directions(Curve::MapPd, MOEBIUS_PD, ev, &setup, &opts);
            let gpd = specials(&runs, "GPD");
            assert!(gpd.is_empty(), "{ev:?} s = {s}: {} GPD labels", gpd.len());
            for del in [1e-2, 1e-7] {
                let setup = CurveSetup::new([0, 1], vec![0.0, -0.5, del, s], vec![0.0, 0.0]);
                let opts = options((-1.0, 1.0), 0.05, 100);
                let runs = both_directions(Curve::MapPd, SMALL_FLIP, ev, &setup, &opts);
                let gpd = specials(&runs, "GPD");
                assert!(
                    gpd.len() == 1 && gpd[0].point.alpha.abs() < 1e-6,
                    "{ev:?} s = {s} del = {del}: GPD at {:?}",
                    gpd.iter().map(|s| s.point.alpha).collect::<Vec<_>>()
                );
            }
        }
    }
}

/// A fold whose critical direction is linear, mixed with a second state: the cusp
/// coefficient is zero on the whole curve `a = b = 0`.
const LINEAR_FOLD: &str = "par a=0, b=0, s=1\n\
    uu=(y1/s-0.3*y2/s)/1.06\nww=(0.2*y1/s+y2/s)/1.06\n\
    f=uu+a+b*uu\ng=0.5*ww+ww^2\n\
    y1(t+1)=s*(f+0.3*g)\ny2(t+1)=s*(-0.2*f+g)\ndone\n";

/// A cusp with `CP = -6 del x`.
const SMALL_CUSP: &str = "par a1=0, a2=0, del=1, s=1\nex=x/s\n\
    x(t+1)=s*(ex+a1+a2*ex-del*ex^3)\ny(t+1)=y/2\ndone\n";

#[test]
fn cp_from_rounding_noise_gives_no_label_and_a_small_one_stays() {
    for ev in &BOTH {
        for s in SIZES {
            // U = 0.5, W = 0: y1 = 0.5 s, y2 = -0.1 s.
            let setup = CurveSetup::new([0, 1], vec![0.0, 0.0, s], vec![0.5 * s, -0.1 * s]);
            let opts = options((-1.0, 1.0), 0.02 * s, 40);
            let runs = both_directions(Curve::MapLp, LINEAR_FOLD, ev, &setup, &opts);
            assert!(specials(&runs, "CP").is_empty(), "{ev:?} s = {s}");
            for del in [1e-2, 1e-7] {
                let x = -0.5;
                let setup = CurveSetup::new(
                    [0, 1],
                    vec![-2.0 * del * x * x * x, 3.0 * del * x * x, del, s],
                    vec![s * x, 0.0],
                );
                let opts = options((-1.0, 1.0), 0.05 * s.max(1.0), 100);
                let runs = both_directions(Curve::MapLp, SMALL_CUSP, ev, &setup, &opts);
                let cp = specials(&runs, "CP");
                assert!(
                    cp.len() == 1 && cp[0].point.u[0].abs() < 1e-6 * s,
                    "{ev:?} s = {s} del = {del}: CP at {:?}",
                    cp.iter().map(|s| s.point.u[0]).collect::<Vec<_>>()
                );
            }
        }
    }
}

/// A fold beside a rotation by the angle `b`, whose pair product is 1 for every `b`; `del`
/// takes the pair through the circle at `b = 0.6`.
const FOLD_ROTATION: &str = "par a=0.25, b=0.75, del=0, s=1\nuu=u/s\nk=1+del*(b-0.6)\n\
    u(t+1)=s*(uu+a+b*uu-uu^3)\ny(t+1)=k*(cos(b)*y-sin(b)*w)\nw(t+1)=k*(sin(b)*y+cos(b)*w)\ndone\n";

/// A fold beside a multiplier -1, mixed by a change of variables.
const FOLD_FLIP: &str = "par a=0.25, b=0.75, del=0, s=1\n\
    uu=(y1/s-0.3*y2/s)/1.06\nww=(0.2*y1/s+y2/s)/1.06\n\
    f=uu+a+b*uu-uu^3\ng=-(1+del*(b-0.6))*ww+ww^2\n\
    y1(t+1)=s*(f+0.3*g)\ny2(t+1)=s*(-0.2*f+g)\ndone\n";

/// A flip beside a rotation by the angle `a2`.
const FLIP_ROTATION: &str = "par a1=0, a2=0.75, del=0, s=1\nex=x/s\nk=1+del*(a2-0.6)\n\
    x(t+1)=s*(-(1+a1)*ex+ex^2)\ny(t+1)=k*(cos(a2)*y-sin(a2)*w)\nw(t+1)=k*(sin(a2)*y+cos(a2)*w)\n\
    done\n";

/// An NS curve beside a second rotation by the angle `a2`, mixed by a change of variables.
const NS_ROTATION: &str = "par a=0, a2=0.75, del=0, s=1\npp=p/s\nqq=q/s\n\
    k=1+del*(a2-0.6)\ng=1+a-(pp^2+qq^2)\nuu=(y-0.3*w)/0.94\nww=(w-0.2*y)/0.94\n\
    f=k*(cos(a2)*uu-sin(a2)*ww)\nh=k*(sin(a2)*uu+cos(a2)*ww)\n\
    p(t+1)=s*g*(cos(1)*pp-sin(1)*qq)\nq(t+1)=s*g*(sin(1)*pp+cos(1)*qq)\n\
    y(t+1)=f+0.3*h\nw(t+1)=0.2*f+h\ndone\n";

/// A label, its curve, the model, the setup for a `del` and the name in messages.
type Case<'a> = (
    &'a str,
    Curve,
    &'a str,
    &'a dyn Fn(f64) -> CurveSetup,
    &'a str,
);

#[test]
fn a_multiplier_that_sits_gives_no_label_and_one_that_crosses_slowly_does() {
    for ev in &BOTH {
        for s in SIZES {
            // The fold at U = -0.5 has b = 3 U^2 = 0.75 and a = U^3 - ... = 0.25.
            let rot =
                |del| CurveSetup::new([0, 1], vec![0.25, 0.75, del, s], vec![-0.5 * s, 0.0, 0.0]);
            let flip =
                |del| CurveSetup::new([0, 1], vec![0.25, 0.75, del, s], vec![-0.5 * s, 0.1 * s]);
            let pd = |del| CurveSetup::new([0, 1], vec![0.0, 0.75, del, s], vec![0.0; 3]);
            let ns = |del| CurveSetup::new([0, 1], vec![0.0, 0.75, del, s], vec![0.0; 4]);
            let cases: [Case; 4] = [
                (
                    "LPNS",
                    Curve::MapLp,
                    FOLD_ROTATION,
                    &rot,
                    "LP curve beside a rotation",
                ),
                ("LPPD", Curve::MapLp, FOLD_FLIP, &flip, "LP curve beside -1"),
                (
                    "PDNS",
                    Curve::MapPd,
                    FLIP_ROTATION,
                    &pd,
                    "PD curve beside a rotation",
                ),
                (
                    "NSNS",
                    Curve::MapNs,
                    NS_ROTATION,
                    &ns,
                    "NS curve beside a rotation",
                ),
            ];
            for (label, curve, src, setup, name) in cases {
                let what = format!("{ev:?} s = {s} {name}");
                // The states move with `b` on the fold, so the steps grow with `s`.
                let opts = options((0.1, 1.2), 0.02 * s.max(1.0), 200);
                let runs = both_directions(curve, src, ev, &setup(0.0), &opts);
                let got = specials(&runs, label);
                assert!(got.is_empty(), "{what}: {} {label} labels", got.len());
                let runs = both_directions(curve, src, ev, &setup(1e-7), &opts);
                let got = specials(&runs, label);
                assert!(
                    got.len() == 1 && (got[0].point.alpha - 0.6).abs() < 1e-5,
                    "{what}: {label} at {:?}",
                    got.iter().map(|s| s.point.alpha).collect::<Vec<_>>()
                );
            }
        }
    }
}

/// Two decoupled rotations with radial damping, at a double Neimark-Sacker point for
/// `a = b = 0`.
const TWO_PAIRS: &str = "par a=0, b=0, s=1\npp=p/s\nqq=q/s\nrr=m/s\ntt=o/s\n\
    g1=1+a-(pp^2+qq^2)\ng3=1+b-(rr^2+tt^2)\n\
    p(t+1)=s*g1*(cos(1)*pp-sin(1)*qq)\nq(t+1)=s*g1*(sin(1)*pp+cos(1)*qq)\n\
    m(t+1)=s*g3*(cos(2)*rr-sin(2)*tt)\no(t+1)=s*g3*(sin(2)*rr+cos(2)*tt)\ndone\n";

#[test]
fn an_ns_curve_that_starts_on_two_pairs_says_so() {
    for ev in &BOTH {
        for s in SIZES {
            for (a, b, both) in [(0.0, 0.0, true), (0.0, 0.1, false), (0.1, 0.0, false)] {
                let what = format!("{ev:?} s = {s} a = {a} b = {b}");
                let setup = CurveSetup::new([0, 1], vec![a, b, s], vec![0.0; 4]);
                let opts = options((-0.3, 0.3), 0.05, 20);
                let runs = both_directions(Curve::MapNs, TWO_PAIRS, ev, &setup, &opts);
                for run in &runs {
                    let w: Vec<&String> = run
                        .warnings
                        .iter()
                        .filter(|w| w.contains("two complex pairs"))
                        .collect();
                    if both {
                        assert_eq!(w.len(), 1, "{what}: {:?}", run.warnings);
                        let kappa = run.points[0].u[5];
                        let followed = if (kappa - 1f64.cos()).abs() < 1e-6 {
                            1
                        } else {
                            2
                        };
                        let other = 3 - followed;
                        assert!(
                            w[0].contains(&format!("{followed} rad"))
                                && w[0].contains(&format!("{other} rad")),
                            "{what}: {}",
                            w[0]
                        );
                    } else {
                        assert!(w.is_empty(), "{what}: {w:?}");
                    }
                }
            }
        }
    }
}

#[test]
fn an_ns_point_at_the_start_of_a_run_has_the_coefficient_of_its_own_pair() {
    // The pair (1+a) e^(1.1 i) is on the circle at the start a = 0, beside 0.95 e^(1.6 i).
    let src = include_str!("models/map_ns4.ode");
    for ev in &BOTH {
        for direction in [1.0, -1.0] {
            let mut inner = model(src, ev);
            let mut g = MapAsRoot::new(inner.as_mut());
            let setup = EpSetup::new(0, vec![0.0, -0.4, 1.1, 0.95, 1.6, 0.9, 0.3], vec![0.0; 4]);
            let opts = Options {
                direction,
                ..options((-2.0, 2.0), 0.2, 20)
            };
            let b =
                continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
            let ns = b
                .specials
                .iter()
                .find(|p| p.label == "NS" && p.index == 0)
                .unwrap_or_else(|| panic!("{ev:?} {direction}: no NS at the start"));
            let theta = ns.extras.values.iter().find(|v| v.0 == "theta");
            assert!(
                theta.is_some_and(|t| (t.1 - 1.1).abs() < 1e-9),
                "{ev:?} {direction}: {theta:?}, {:?}",
                ns.extras.coefficient
            );
        }
    }
}

/// The unit of a state does not decide whether a coefficient is noise. `y` and `z` are
/// measured in units of `1/s`, so `b = 1` and `c = 2 s^2`.
#[test]
fn the_units_of_the_states_do_not_decide_a_zero_hopf_coefficient() {
    const SRC: &str = "par b1=0, mu=-0.3, s=1\nx'=b1+x^2+s^2*(y^2+z^2)\n\
        y'=mu*y-z+x*y\nz'=y+mu*z+x*z\ndone\n";
    for ev in &BOTH {
        for s in [1e-7, 1.0, 1e7] {
            let what = format!("{ev:?} s = {s}");
            let setup = CurveSetup::new([1, 0], vec![-0.25, 0.5, s], vec![-0.5, 0.0, 0.0]);
            let opts = options((-1.0, 1.0), 0.05, 40);
            let runs = both_directions(Curve::Hopf, SRC, ev, &setup, &opts);
            let zh = specials(&runs, "ZH");
            assert_eq!(zh.len(), 1, "{what}: {:?}", warnings(&runs));
            let b = zh[0].extras.coefficient;
            let c = zh[0].extras.coefficient2;
            assert!(
                b.is_some_and(|b| (b - 1.0).abs() < 1e-9)
                    && c.is_some_and(|c| (c / (2.0 * s * s) - 1.0).abs() < 1e-9),
                "{what}: b = {b:?}, c = {c:?}, {:?}",
                warnings(&runs)
            );
        }
    }
}

/// A Bautin point beside a state `z` that follows the pair and is measured in small units,
/// so its values are about `q` times those of the pair. `l1 = 2 b2` and `l2 = 4`.
#[test]
fn a_slaved_state_in_small_units_keeps_the_gh() {
    const SRC: &str = "par b1=0, b2=-0.5, k=0.7, q=1\nx1=u\nx2=v-k*u^2\nr2=x1^2+x2^2\n\
        f1=b1*x1-x2+b2*x1*r2+x1*r2^2\nf2=x1+b1*x2+b2*x2*r2+x2*r2^2\n\
        u'=f1\nv'=f2+2*k*x1*f1\nz'=-z+q*u^2\ndone\n";
    for ev in &BOTH {
        for q in [1.0, 1e12] {
            let setup = CurveSetup::new([1, 0], vec![0.0, -0.012345, 0.7, q], vec![0.0; 3]);
            let opts = options((-1.0, 1.0), 0.05, 60);
            let runs = both_directions(Curve::Hopf, SRC, ev, &setup, &opts);
            let gh = specials(&runs, "GH");
            assert!(
                gh.len() == 1 && gh[0].point.u[3].abs() < 1e-8,
                "{ev:?} q = {q}: GH at b2 = {:?}",
                gh.iter().map(|s| s.point.u[3]).collect::<Vec<_>>()
            );
        }
    }
}

/// The same for CH on an NS curve and for GPD on a PD curve of a map.
#[test]
fn a_slaved_state_in_small_units_keeps_the_ch_and_the_gpd() {
    const NS: &str = "par a1=0, a2=-0.5, del=0.01, q=1\nr2=x^2+y^2\n\
        gx=x+x^2-y^2+del*r2*(a2*x-y)\ngy=y+2*x*y+del*r2*(a2*y+x)\n\
        x(t+1)=(1+a1)*(cos(1)*gx-sin(1)*gy)\ny(t+1)=(1+a1)*(sin(1)*gx+cos(1)*gy)\n\
        z(t+1)=0.5*z+q*x^2\ndone\n";
    const PD: &str = "par a1=0, a2=-0.5, del=0.01, q=1\n\
        x(t+1)=-(1+a1)*x+x^2+(del*a2-1)*x^3\ny(t+1)=y/2\nz(t+1)=0.5*z+q*x^2\ndone\n";
    for ev in &BOTH {
        for q in [1.0, 1e12] {
            for (label, curve, src) in [("CH", Curve::MapNs, NS), ("GPD", Curve::MapPd, PD)] {
                let setup = CurveSetup::new([0, 1], vec![0.0, -0.5, 0.01, q], vec![0.0; 3]);
                let opts = options((-1.0, 1.0), 0.05, 100);
                let runs = both_directions(curve, src, ev, &setup, &opts);
                let found = specials(&runs, label);
                assert!(
                    found.len() == 1 && found[0].point.alpha.abs() < 1e-6,
                    "{ev:?} q = {q}: {label} at {:?}, {:?}",
                    found.iter().map(|s| s.point.alpha).collect::<Vec<_>>(),
                    warnings(&runs)
                );
            }
        }
    }
}
