//! The Hopf curve at large `omega`, against closed forms: the unknown is `kappa / S`
//! (SPEC section 6, "Minimally augmented Hopf curve").

use pc_engine::{
    Branch, CurveSetup, Evaluator, ModelEval, Options, StopReason, build, continue_hopf_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The Hopf curve through `setup` with default options and the second parameter bounded.
fn hopf_curve(m: &mut dyn ModelEval, setup: &CurveSetup, bounds: (f64, f64), dir: f64) -> Branch {
    let opts = Options {
        bounds,
        direction: dir,
        ..Options::default()
    };
    let mut streamed = Vec::new();
    let b = continue_hopf_curve(m, setup, &opts, &AtomicBool::new(false), &mut |p| {
        streamed.push(p.u.clone());
    })
    .unwrap();
    // The points read during the run are those of the finished branch.
    assert!(streamed.iter().eq(b.points.iter().map(|p| &p.u)));
    for p in &b.points {
        let len: f64 = p.tangent.iter().map(|t| t * t).sum::<f64>().sqrt();
        assert!((len - 1.0).abs() < 1e-12, "tangent of length {len}");
    }
    b
}

/// The Brusselator with every right side times `s`: `H` curve `b = 1 + a^2`, `omega = s a`.
#[test]
fn the_brusselator_hopf_curve_in_other_time_units() {
    let src = "par a=1, b=2, s=1\nx'=s*(a-(b+1)*x+x^2*y)\ny'=s*(b*x-x^2*y)\ndone\n";
    for s in [1.0, 100.0, 700.0, 1000.0, 3000.0, 10000.0] {
        let mut m = model(src);
        let setup = CurveSetup::new([0, 1], vec![1.0, 2.0, s], vec![1.0, 2.0]);
        let b = hopf_curve(&mut *m, &setup, (1.2, 5.0), 1.0);
        assert_eq!(b.stop, StopReason::Bounds, "s = {s}: {}", b.points.len());
        assert!((b.points.last().unwrap().alpha - 5.0).abs() < 1e-8);
        for p in &b.points {
            let (x, y, a, kappa) = (p.u[0], p.u[1], p.u[2], p.u[3]);
            assert!(
                (x - a).abs() < 1e-8 && (y - p.alpha / a).abs() < 1e-8,
                "s = {s}"
            );
            assert!((p.alpha - 1.0 - a * a).abs() < 1e-8, "s = {s}");
            assert!(
                (kappa / (s * a).powi(2) - 1.0).abs() < 1e-8,
                "s = {s}: {kappa}"
            );
        }
    }
}

/// `x' = (mu - a) x - w y - ...`: the `H` curve is `a = mu` for every `w`.
#[test]
fn a_hopf_curve_at_frequencies_from_a_thousand_up() {
    let src = "par mu=0, a=0, w=1\nx'=(mu-a)*x-w*y-x*(x^2+y^2)\n\
               y'=w*x+(mu-a)*y-y*(x^2+y^2)\ndone\n";
    for w in [1000.0 * std::f64::consts::PI, 2000.0, 1e5, 1e6] {
        let mut m = model(src);
        let setup = CurveSetup::new([0, 1], vec![0.0, 0.0, w], vec![0.0, 0.0]);
        let b = hopf_curve(&mut *m, &setup, (-1.0, 1.0), 1.0);
        assert_eq!(b.stop, StopReason::Bounds, "w = {w}: {}", b.points.len());
        for p in &b.points {
            assert!((p.u[2] - p.alpha).abs() < 1e-9, "w = {w}");
            assert!((p.u[3] / (w * w) - 1.0).abs() < 1e-12, "w = {w}");
        }
    }
}

/// A negative resistance oscillator in SI units (`L` = 1 mH, `C` = 1 uF) and the same
/// circuit with the time in ms. Both Hopf curves in `(R, g)` are
/// `g = R C/L + 3 k (v - Vb)^2`, with `omega^2 = (1 - R^2 C/L)/(L C)` in the units of the
/// time. In SI units the unknown is scaled (`S` = 2^29) and both directions reach a bound.
/// In ms `omega^2` is 999.75 at the start, below 2^10, so nothing is scaled and every bit is
/// as before; one direction then ends at `max_steps`, on the same curve.
#[test]
fn the_rlc_hopf_curve_is_the_same_in_si_units_and_in_ms() {
    let (l, c, k, vb) = (1e-3, 1e-6, 1e-2, 0.3);
    let start = [-0.0003460218424295017, -0.0006920436848590034];
    let (g0, r0) = (0.003206231985097194, 0.5);
    for (rate, src) in [
        (
            1.0,
            "par g=0, L=1e-3, C=1e-6, R=0.5, k=1e-2, Vb=0.3\n\
             v'=(g*(v-Vb)-k*(v-Vb)^3-i)/C\ni'=(v-R*i)/L\ndone\n",
        ),
        (
            1e-3,
            "par g=0, L=1e-3, C=1e-6, R=0.5, k=1e-2, Vb=0.3\n\
             v'=1e-3*(g*(v-Vb)-k*(v-Vb)^3-i)/C\ni'=1e-3*(v-R*i)/L\ndone\n",
        ),
    ] {
        for dir in [1.0, -1.0] {
            let mut m = model(src);
            let setup = CurveSetup::new([3, 0], vec![g0, l, c, r0, k, vb], start.to_vec());
            let b = hopf_curve(&mut *m, &setup, (-0.01, 0.05), dir);
            let tag = format!("rate {rate} direction {dir}");
            let ends = if rate == 1.0 {
                matches!(b.stop, StopReason::Bounds)
            } else {
                matches!(b.stop, StopReason::Bounds | StopReason::MaxSteps)
            };
            assert!(ends, "{tag}: {:?} after {} points", b.stop, b.points.len());
            assert!(b.points.len() > 20, "{tag}: {}", b.points.len());
            for p in &b.points {
                let (v, i, r, kappa, g) = (p.u[0], p.u[1], p.u[2], p.u[3], p.alpha);
                let w = v - vb;
                assert!(
                    (g - (r * c / l + 3.0 * k * w * w)).abs() < 1e-12,
                    "{tag}: g"
                );
                assert!((v - r * i).abs() < 1e-12, "{tag}: v");
                assert!((g * w - k * w * w * w - i).abs() < 1e-12, "{tag}: i");
                let want = rate * rate * (1.0 - r * r * c / l) / (l * c);
                assert!(
                    (kappa - want).abs() < 1e-8 * rate * rate / (l * c),
                    "{tag}: kappa {kappa} for {want}"
                );
            }
        }
    }
}

/// The free parameter `C` in SI units moves to its bound: the curve is `g = 0`,
/// `omega^2 = 1/(L C)`.
#[test]
fn a_hopf_curve_in_a_capacitance_reaches_its_bound() {
    let l = 1e-3;
    let mut m = model("par g=0, L=1e-3, C=1e-6, b=0.01\nv'=(-i+g*v-b*v^3)/C\ni'=v/L\ndone\n");
    let setup = CurveSetup::new([0, 2], vec![0.0, l, 1e-6, 0.01], vec![0.0, 0.0]);
    let mut ends = Vec::new();
    for dir in [1.0, -1.0] {
        let b = hopf_curve(&mut *m, &setup, (5e-7, 2e-6), dir);
        assert_eq!(b.stop, StopReason::Bounds, "{}", b.points.len());
        for p in &b.points {
            assert!(p.u[2].abs() < 1e-9, "g = {}", p.u[2]);
            assert!((p.u[3] * l * p.alpha - 1.0).abs() < 1e-9);
        }
        ends.push(b.points.last().unwrap().alpha);
    }
    ends.sort_by(f64::total_cmp);
    assert!(
        (ends[0] - 5e-7).abs() < 1e-10 && (ends[1] - 2e-6).abs() < 1e-10,
        "{ends:?}"
    );
}
