//! A Hopf curve through a zero-Hopf point. The first Lyapunov coefficient has a pole there,
//! so its sign change is no `GH` point and no warning is due (SPEC section 6, "`GH` beside
//! a zero-Hopf point").

use pc_engine::{Branch, CurveSetup, Evaluator, ModelEval, Options, build, continue_hopf_curve};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// `z' = b + z^2 + x^2 + y^2` with the pair `(x, y)`: on the curve `z = -a`, `b = -a^2`,
/// the real eigenvalue is `-2 a` and `l1 = 1 / a`, plus a multiple of `sigma`.
fn curve(sigma: f64, start: f64, hmax: f64) -> Branch {
    let src = format!(
        "par a={start}, b={b}\nz'=b+z^2+x^2+y^2\n\
         x'=a*x-y+x*z+{sigma}*x*(x^2+y^2)\ny'=x+a*y+y*z+{sigma}*y*(x^2+y^2)\ndone\n",
        b = -start * start
    );
    let setup = CurveSetup::new([1, 0], vec![start, -start * start], vec![-start, 0.0, 0.0]);
    let opts = Options {
        direction: if start < 0.0 { -1.0 } else { 1.0 },
        bounds: (-1.0, 1.0),
        hmax,
        max_steps: 200,
        ..Options::default()
    };
    let mut m = model(&src);
    continue_hopf_curve(&mut *m, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).expect("runs")
}

fn labels(br: &Branch) -> Vec<&str> {
    br.specials.iter().map(|s| s.label.as_str()).collect()
}

/// `a` must pass zero along the run, or the case tests nothing.
fn passes_zero(br: &Branch) -> bool {
    let a: Vec<f64> = br.points.iter().map(|p| p.alpha).collect();
    a.iter().any(|&z| z > 0.0) && a.iter().any(|&z| z < 0.0)
}

#[test]
fn the_pole_of_l1_at_a_zero_hopf_point_makes_no_gh_and_no_warning() {
    for start in [-0.5, -0.47, -0.31, 0.5, 0.37] {
        for hmax in [0.1, 0.05, 0.013] {
            let br = curve(0.0, start, hmax);
            let at = format!("start = {start}, hmax = {hmax}");
            assert!(passes_zero(&br), "{at}: {:?}", br.stop);
            assert_eq!(labels(&br), ["ZH"], "{at}");
            assert_eq!(br.warnings, [] as [String; 0], "{at}");
        }
    }
}

/// With the cubic term `l1 = 1 / a + 2 sigma` has a true zero at `a = -1 / (2 sigma)`
/// beside the pole, and that point is still found.
#[test]
fn a_gh_point_beside_a_zero_hopf_point_is_still_found() {
    for (sigma, start) in [(1.0, -0.8), (-1.0, 0.8), (2.0, -0.5)] {
        for hmax in [0.1, 0.05] {
            let br = curve(sigma, start, hmax);
            let at = format!("sigma = {sigma}, start = {start}, hmax = {hmax}");
            assert!(passes_zero(&br), "{at}: {:?}", br.stop);
            let mut found = labels(&br);
            found.sort_unstable();
            assert_eq!(found, ["GH", "ZH"], "{at}: {:?}", br.warnings);
            let gh = br.specials.iter().find(|s| s.label == "GH").unwrap();
            let a = gh.point.alpha;
            let l1 = gh.point.codim2[0];
            assert!(l1.abs() < 1e-6, "{at}: a = {a}, l1 = {l1}");
            assert!((a + 0.5 / sigma).abs() < 1e-6, "{at}: a = {a}");
            assert_eq!(br.warnings, [] as [String; 0], "{at}");
        }
    }
}

/// The regular part of `l1` can be large against the pole over the step that holds the
/// zero-Hopf point: the true zero of `l1` then lies in another step, is found there, and no
/// warning is due at the pole.
#[test]
fn a_large_regular_part_of_l1_leaves_no_warning_at_the_pole() {
    for sigma in [1.0, 2.0, 4.0, 8.0] {
        for hmax in [0.1, 0.05, 0.02] {
            let br = curve(sigma, -0.8, hmax);
            let at = format!("sigma = {sigma}, hmax = {hmax}");
            assert!(passes_zero(&br), "{at}: {:?}", br.stop);
            assert!(labels(&br).contains(&"ZH"), "{at}: {:?}", labels(&br));
            assert_eq!(br.warnings, [] as [String; 0], "{at}");
        }
    }
}

/// A `GH` point in the same step as the `ZH` point: `l1` has the pole and the zero there and
/// keeps its sign, so the zero is found on `l1 det A`, which is continuous.
#[test]
fn a_gh_point_in_the_step_of_the_zero_hopf_point_is_found() {
    for (sigma, start) in [(50.0, -0.5), (-50.0, 0.5), (200.0, -0.47), (200.0, 0.37)] {
        for hmax in [0.1, 0.05, 0.013] {
            let br = curve(sigma, start, hmax);
            let at = format!("sigma = {sigma}, start = {start}, hmax = {hmax}");
            assert!(passes_zero(&br), "{at}: {:?}", br.stop);
            let mut found = labels(&br);
            found.sort_unstable();
            assert_eq!(found, ["GH", "ZH"], "{at}: {:?}", br.warnings);
            let gh = br.specials.iter().find(|s| s.label == "GH").unwrap();
            let zh = br.specials.iter().find(|s| s.label == "ZH").unwrap();
            let (a, l1) = (gh.point.alpha, gh.point.codim2[0]);
            assert!((a + 0.5 / sigma).abs() < 1e-8, "{at}: a = {a}");
            assert!(l1.abs() < 1e-6, "{at}: a = {a}, l1 = {l1}");
            assert!(gh.extras.coefficient.is_some(), "{at}: no l2");
            assert!(
                gh.index == zh.index || gh.index.abs_diff(zh.index) == 1,
                "{at}"
            );
            // The specials stand in the order of the curve.
            let order: Vec<f64> = br.specials.iter().map(|s| s.point.alpha).collect();
            let up = start < 0.0;
            assert!(
                order.windows(2).all(|w| (w[0] < w[1]) == up),
                "{at}: {order:?}"
            );
            assert_eq!(br.warnings, [] as [String; 0], "{at}");
        }
    }
}

/// Where the real direction does not act on the pair, `l1` has no pole at the `ZH` point and
/// keeps its sign through it: `det A` changes sign there, `l1` does not, and no `GH` point is
/// made of that.
#[test]
fn a_zero_hopf_point_without_a_pole_makes_no_gh() {
    // z' does not see the pair, or sees it in a form that B(q, conj q) takes to zero.
    for drive in ["", "+x^2-y^2", "+x*y"] {
        for sigma in [1.0, -1.0, 50.0] {
            for hmax in [0.1, 0.05, 0.013] {
                let src = format!(
                    "par a=-0.8, b=-0.64\nz'=b+z^2{drive}\n\
                     x'=a*x-y+x*z+({sigma})*x*(x^2+y^2)\ny'=x+a*y+y*z+({sigma})*y*(x^2+y^2)\ndone\n"
                );
                let setup = CurveSetup::new([1, 0], vec![-0.8, -0.64], vec![0.8, 0.0, 0.0]);
                let opts = Options {
                    direction: -1.0,
                    bounds: (-1.0, 1.0),
                    hmax,
                    max_steps: 200,
                    ..Options::default()
                };
                let br = continue_hopf_curve(
                    &mut *model(&src),
                    &setup,
                    &opts,
                    &AtomicBool::new(false),
                    &mut |_| {},
                )
                .expect("runs");
                let at = format!("drive = {drive:?}, sigma = {sigma}, hmax = {hmax}");
                assert!(passes_zero(&br), "{at}: {:?}", br.stop);
                assert_eq!(labels(&br), ["ZH"], "{at}: {:?}", br.warnings);
                assert!(
                    br.warnings.iter().all(|w| !w.contains("GH")),
                    "{at}: {:?}",
                    br.warnings
                );
            }
        }
    }
}
