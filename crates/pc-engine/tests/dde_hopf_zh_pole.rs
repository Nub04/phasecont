//! A delay Hopf curve with a `GH` point in the same step as a zero-Hopf point (SPEC section
//! 8g-2, "Poles").

use pc_engine::{
    DdeHopfBranch, DdeHopfSetup, DdeModel, Evaluator, Options, build_dde,
    dde_continue_hopf_with_lyapunov,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// `z' = b + (2 z - delay(z, 1))^2 + x^2 + y^2` beside the pair `(x, y)`: on the curve
/// `z = -a`, `b = -a^2`, the real root passes zero at `a = 0` and `l1` is a positive multiple
/// of `1 / a + 2 sigma`.
fn curve(sigma: f64, start: f64, hmax: f64) -> DdeHopfBranch {
    let src = format!(
        "par a={start}, b={b}\nz'=b+(2*z-delay(z,1))^2+x^2+y^2\n\
         x'=a*x-y+x*z+{sigma}*x*(x^2+y^2)\ny'=x+a*y+y*z+{sigma}*y*(x^2+y^2)\ndone\n",
        b = -start * start
    );
    let setup = DdeHopfSetup {
        free: [1, 0],
        params: vec![start, -start * start],
        x0: vec![-start, 0.0, 0.0],
        omega: 1.0,
    };
    let opts = Options {
        direction: if start < 0.0 { 1.0 } else { -1.0 },
        bounds: (-1.0, 1.0),
        hmax,
        max_steps: 200,
        ..Options::default()
    };
    dde_continue_hopf_with_lyapunov(&mut dde(&src), &setup, &opts, &AtomicBool::new(false))
        .unwrap_or_else(|e| panic!("sigma = {sigma}, start = {start}: {e}"))
}

#[test]
fn a_gh_point_in_the_step_of_the_zero_hopf_point_is_found() {
    for (sigma, start) in [(2.0, -0.8), (50.0, -0.5), (-50.0, 0.5), (200.0, -0.47)] {
        for hmax in [0.1, 0.05] {
            let br = curve(sigma, start, hmax);
            let at = format!("sigma = {sigma}, start = {start}, hmax = {hmax}");
            let a: Vec<f64> = br.points.iter().map(|p| p.alpha[1]).collect();
            assert!(
                a.iter().any(|&z| z > 0.0) && a.iter().any(|&z| z < 0.0),
                "{at}: {:?}",
                br.stop
            );
            let mut found: Vec<&str> = br.specials.iter().map(|s| s.label).collect();
            found.sort_unstable();
            assert_eq!(found, ["GH", "ZH"], "{at}: {:?}", br.warnings);
            let gh = br.specials.iter().find(|s| s.label == "GH").unwrap();
            assert!(
                (gh.alpha[1] + 0.5 / sigma).abs() < 1e-7,
                "{at}: a = {}",
                gh.alpha[1]
            );
            assert!(gh.l2.is_some(), "{at}: no l2");
            assert!(br.warnings.is_empty(), "{at}: {:?}", br.warnings);
        }
    }
}

/// Where the real direction does not act on the pair, `l1` has no pole at the `ZH` point, and
/// the sign change of `det Delta(0)` alone makes no `GH` point.
#[test]
fn a_zero_hopf_point_without_a_pole_makes_no_gh() {
    for drive in ["", "+x^2-y^2", "+x*y"] {
        for sigma in [1.0, -1.0, 50.0] {
            for hmax in [0.1, 0.05] {
                let src = format!(
                    "par a=-0.8, b=-0.64\nz'=b+(2*z-delay(z,1))^2{drive}\n\
                     x'=a*x-y+x*z+({sigma})*x*(x^2+y^2)\ny'=x+a*y+y*z+({sigma})*y*(x^2+y^2)\ndone\n"
                );
                let setup = DdeHopfSetup {
                    free: [1, 0],
                    params: vec![-0.8, -0.64],
                    x0: vec![0.8, 0.0, 0.0],
                    omega: 1.0,
                };
                let opts = Options {
                    direction: 1.0,
                    bounds: (-1.0, 1.0),
                    hmax,
                    max_steps: 200,
                    ..Options::default()
                };
                let br = dde_continue_hopf_with_lyapunov(
                    &mut dde(&src),
                    &setup,
                    &opts,
                    &AtomicBool::new(false),
                )
                .unwrap_or_else(|e| panic!("{e}"));
                let at = format!("drive = {drive:?}, sigma = {sigma}, hmax = {hmax}");
                let a: Vec<f64> = br.points.iter().map(|p| p.alpha[1]).collect();
                assert!(
                    a.iter().any(|&z| z > 0.0) && a.iter().any(|&z| z < 0.0),
                    "{at}: {:?}",
                    br.stop
                );
                let found: Vec<&str> = br.specials.iter().map(|s| s.label).collect();
                assert_eq!(found, ["ZH"], "{at}: {:?}", br.warnings);
            }
        }
    }
}
