//! Locating LP, BP, Hopf and neutral saddle points on real branches, on both evaluators.

mod common;

use common::load;
use pc_engine::{
    Branch, CurveSetup, CycleSetup, CycleStart, EpProblem, EpSetup, Evaluator, HopfStart,
    MapAsRoot, ModelEval, Options, StopReason, build, continue_branch, continue_cycle, continue_ep,
    continue_map_lp_curve, continue_map_ns_curve, continue_map_pd_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

fn run(name: &str, which: Evaluator, setup: &EpSetup, opts: &Options) -> Branch {
    let (model, info) = load(name);
    let mut m = build(&model, &info, which.clone()).unwrap();
    continue_ep(
        m.as_mut(),
        setup,
        opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

fn line_opts() -> Options {
    Options {
        h0: 0.07,
        hmax: 0.07,
        bounds: (f64::NEG_INFINITY, 1.0),
        ..Options::default()
    }
}

fn labels(b: &Branch) -> Vec<&str> {
    b.specials.iter().map(|s| s.label.as_str()).collect()
}

#[test]
fn fold_lp_is_located_and_refined() {
    for which in BOTH {
        let setup = EpSetup::new(0, vec![-1.0], vec![-1.0]);
        let opts = Options {
            max_steps: 150,
            ..Options::default()
        };
        let b = run("fold", which.clone(), &setup, &opts);
        assert_eq!(labels(&b), ["LP"], "{which:?}");
        let s = &b.specials[0];
        assert!(
            s.point.alpha.abs() < 1e-8,
            "{which:?}: alpha {}",
            s.point.alpha
        );
        assert!(s.point.u[0].abs() < 1e-3);
        assert!(s.extras.refined);
        // The sign change is at the fold, not at the start.
        assert!(s.index >= 2, "index {}", s.index);
        assert!(b.points[s.index - 1].tests[0] > 0.0 && b.points[s.index].tests[0] < 0.0);
        assert!(b.points[s.index - 1].u[0] < 0.0 && b.points[s.index].u[0] > 0.0);
        // The special lies between its neighbours and is not stored in `points`.
        assert!(b.points[s.index - 1].alpha < s.point.alpha + 1e-12);
        assert!(s.point.tests[0].abs() < 1e-6);
    }
}

#[test]
fn bp_is_located_on_transcritical_and_pitchfork() {
    for which in BOTH {
        for name in ["transcritical", "pitchfork"] {
            let setup = EpSetup::new(0, vec![-1.0], vec![0.0]);
            let b = run(name, which.clone(), &setup, &line_opts());
            assert_eq!(b.stop, StopReason::Bounds);
            assert_eq!(labels(&b), ["BP"], "{name} {which:?}");
            let s = &b.specials[0];
            assert!(s.point.alpha.abs() < 1e-8, "{name}: {}", s.point.alpha);
            assert!(b.points[s.index - 1].alpha < s.point.alpha);
            assert!(s.point.alpha < b.points[s.index].alpha);
            assert!(b.warnings.is_empty());
        }
    }
}

#[test]
fn hopf_c_gives_one_h() {
    for which in BOTH {
        let setup = EpSetup::new(0, vec![-0.5, -1.0], vec![0.0, 0.0]);
        let opts = Options {
            bounds: (-0.5, 0.5),
            ..Options::default()
        };
        let b = run("hopf_c", which.clone(), &setup, &opts);
        assert_eq!(labels(&b), ["H"], "{which:?}");
        let s = &b.specials[0];
        assert!(s.point.alpha.abs() < 1e-8, "alpha {}", s.point.alpha);
        let (re, im) = s.point.eigenvalues[0];
        assert!(re.abs() < 1e-8 && (im.abs() - 1.0).abs() < 1e-8);
    }
}

#[test]
fn neutral_saddle_gives_nsa_and_no_h() {
    for which in BOTH {
        let setup = EpSetup::new(0, vec![-0.5], vec![0.0, 0.0]);
        let opts = Options {
            bounds: (-0.5, 0.5),
            ..Options::default()
        };
        let b = run("neutral_saddle", which.clone(), &setup, &opts);
        assert_eq!(labels(&b), ["NSA"], "{which:?}");
        assert!(b.specials[0].point.alpha.abs() < 1e-8);
    }
}

#[test]
fn start_at_a_branch_point_works() {
    for which in BOTH {
        let (model, info) = load("transcritical");
        let mut m = build(&model, &info, which.clone()).unwrap();
        let setup = EpSetup::new(0, vec![0.0], vec![0.0]);
        let mut p = EpProblem::new(m.as_mut(), &setup).unwrap();
        let b = continue_branch(
            &mut p,
            &[0.0, 0.0],
            &line_opts(),
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap();
        assert_eq!(b.points[0].tests[1], 0.0, "{which:?}");
        assert_eq!(b.stop, StopReason::Bounds);
        // The run starts on the BP, so the start point carries the label. The run that
        // switches onto a branch there sets `start_is_special` and carries none.
        assert_eq!(labels(&b), ["BP"], "{which:?}");
        assert_eq!(b.specials[0].index, 0);
        assert!(b.points.len() > 3);
    }
}

#[test]
fn start_is_special_skips_the_first_step_only() {
    for which in BOTH {
        // The first step from al = -0.01 crosses the BP at 0.
        let mut setup = EpSetup::new(0, vec![-0.01], vec![0.0]);
        assert!(!setup.start_is_special);
        let b = run("transcritical", which.clone(), &setup, &line_opts());
        assert_eq!(labels(&b), ["BP"], "{which:?}");
        assert_eq!(b.specials[0].index, 1);
        setup.start_is_special = true;
        let b = run("transcritical", which.clone(), &setup, &line_opts());
        assert!(b.specials.is_empty(), "{which:?}");
    }
}

#[test]
fn a_zero_on_the_step_that_lands_on_a_bound_is_located() {
    for which in BOTH {
        // From al = -0.01 the first step would reach 0.06; the bound at 0.03 cuts it, and
        // the BP at 0 lies inside the cut step.
        let setup = EpSetup::new(0, vec![-0.01], vec![0.0]);
        let opts = Options {
            bounds: (f64::NEG_INFINITY, 0.03),
            ..line_opts()
        };
        let b = run("transcritical", which.clone(), &setup, &opts);
        assert_eq!(b.stop, StopReason::Bounds);
        assert_eq!(b.points.len(), 2, "{which:?}");
        assert_eq!(labels(&b), ["BP"]);
        assert_eq!(b.specials[0].index, 1);
        assert!(b.specials[0].point.alpha.abs() < 1e-8);
        assert!((b.points[1].alpha - 0.03).abs() < 1e-10);
    }
}

#[test]
fn hopf_with_many_slow_modes_is_found() {
    // Before psi_H was rescaled its value underflowed to 0 on this model and the H was
    // skipped without a warning.
    for which in BOTH {
        let setup = EpSetup::new(0, vec![-0.5], vec![0.0; 30]);
        let opts = Options {
            bounds: (-0.5, 0.5),
            ..Options::default()
        };
        let b = run("hopf_slow30", which.clone(), &setup, &opts);
        assert_eq!(labels(&b), ["H"], "{which:?}");
        assert!(b.specials[0].point.alpha.abs() < 1e-8, "{which:?}");
        assert!(b.warnings.is_empty(), "{which:?}: {:?}", b.warnings);
        assert!(b.points.iter().all(|p| p.tests[2] != 0.0), "{which:?}");
    }
}

#[test]
fn hopf_next_to_a_nearly_cancelling_pair_is_found() {
    // The bounded psi_H is flat near this zero (its size is the other small factor), so
    // the search must work with the product itself or it stalls and labels an NSA.
    for which in BOTH {
        for c in [1e-6, 1e-9, 1e-12] {
            let setup = EpSetup::new(0, vec![-0.13, c], vec![0.0; 4]);
            let opts = Options {
                h0: 0.1,
                hmax: 0.1,
                bounds: (-0.13, 0.31),
                ..Options::default()
            };
            let b = run("hopf_near_pair", which.clone(), &setup, &opts);
            assert_eq!(labels(&b), ["H"], "{which:?} c={c}");
            let s = &b.specials[0];
            assert!(
                s.point.alpha.abs() < 1e-8,
                "{which:?} c={c}: {}",
                s.point.alpha
            );
            assert!(s.extras.refined, "{which:?} c={c}");
            assert!(b.warnings.is_empty(), "{which:?} c={c}: {:?}", b.warnings);
        }
    }
}

/// A model built from the text of a `.ode` file, for the large models that are written by a
/// loop here.
fn from_text(src: &str, which: Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, which).expect("builds")
}

fn run_text(src: &str, setup: &EpSetup, opts: &Options) -> Branch {
    let mut m = from_text(src, Evaluator::Jit);
    continue_ep(
        m.as_mut(),
        setup,
        opts,
        &AtomicBool::new(false),
        &mut |_| {},
    )
    .unwrap()
}

#[test]
fn a_bp_is_found_when_many_slow_states_make_the_determinant_tiny() {
    // x' = a x - x^3 has a branch point at a = 0. Thirty states z' = -1e-6 z make the
    // determinant of the bordered matrix about 1e-180, and the product of two such values
    // underflows.
    let mut src = String::from("par a=-1\nx'=a*x-x^3\n");
    for i in 1..=30 {
        src.push_str(&format!("z{i}'=-0.000001*z{i}\n"));
    }
    src.push_str("done\n");
    let setup = EpSetup::new(0, vec![-0.55], vec![0.0; 31]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let b = run_text(&src, &setup, &opts);
    assert_eq!(labels(&b), ["BP"], "{:?}", b.warnings);
    assert!(b.specials[0].point.alpha.abs() < 1e-8);
}

/// Twenty-five states z(t+1) = 0.99 z: their pairs alone give 300 factors of 0.99^2 - 1,
/// about 1e-510, so the product of mu_i mu_j - 1 is a signed zero in f64.
fn slow_states(src: &mut String, line: impl Fn(usize) -> String) {
    for i in 1..=25 {
        src.push_str(&line(i));
    }
}

/// x, y rotate by one radian and grow by the factor `r` each step, and 25 slow states.
fn rotation_with_slow_states(head: &str) -> String {
    let mut src = String::from(head);
    src.push_str("y(t+1)=r*(cos(1)*y-sin(1)*z)\nz(t+1)=r*(sin(1)*y+cos(1)*z)\n");
    slow_states(&mut src, |i| format!("w{i}(t+1)=0.99*w{i}\n"));
    src.push_str("done\n");
    src
}

#[test]
fn a_map_ns_is_found_when_the_pair_product_underflows() {
    // The pair r exp(+-i) leaves the unit circle at r = 1.
    let src = rotation_with_slow_states("par r=0.5\n");
    let mut inner = from_text(&src, Evaluator::Jit);
    let mut g = MapAsRoot::new(inner.as_mut());
    let setup = EpSetup::new(0, vec![0.55], vec![0.0; 27]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (0.0, 1.5),
        ..Options::default()
    };
    let b = continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
    assert_eq!(labels(&b), ["NS"], "{:?}", b.warnings);
    assert!((b.specials[0].point.alpha - 1.0).abs() < 1e-8);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_map_lp_curve_finds_lpns_when_the_pair_product_underflows() {
    // x has a fold of fixed points at a = 0 for every r, so the LP curve is a = 0 in (a, r),
    // and the pair r exp(+-i) crosses the unit circle on it at r = 1.
    let src = rotation_with_slow_states("par a=0, r=0.55\nx(t+1)=x+a-x*x\n");
    let mut m = from_text(&src, Evaluator::Jit);
    let setup = CurveSetup::new([0, 1], vec![0.0, 0.55], vec![0.0; 28]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (0.5, 1.5),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_map_lp_curve(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
    assert_eq!(labels(&b), ["LPNS"], "{:?}", b.warnings);
    assert!((b.specials[0].point.alpha - 1.0).abs() < 1e-8);
}

#[test]
fn a_cycle_ns_is_found_when_the_pair_product_underflows() {
    // The cycle of radius sqrt(mu) has period 2 pi. The linear pair u, v has the multipliers
    // exp(2 pi (mu - 0.5)) exp(+-0.6 pi i), on the unit circle at mu = 0.5. The 25 states
    // w have the multiplier exp(-0.0016 * 2 pi), about 0.99.
    let mut src = String::from(
        "par mu=0\n\
         x'=mu*x-y-x*(x*x+y*y)\n\
         y'=x+mu*y-y*(x*x+y*y)\n\
         u'=(mu-0.5)*u-0.3*v\n\
         v'=0.3*u+(mu-0.5)*v\n",
    );
    slow_states(&mut src, |i| format!("w{i}'=-0.0016*w{i}\n"));
    src.push_str("done\n");
    let mut m = from_text(&src, Evaluator::Jit);
    let start = CycleStart::Hopf(HopfStart {
        free: 0,
        params: vec![0.0],
        u0: vec![0.0; 29],
        ntst: 10,
        ncol: 3,
    });
    let opts = Options {
        max_newton: 15,
        h0: 0.1,
        hmax: 0.1,
        bounds: (-0.1, 0.8),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_cycle(m.as_mut(), &start, &opts, &cancel, &mut |_| {}).unwrap();
    assert_eq!(labels(&b), ["NS"], "{:?} {:?}", b.stop, b.warnings);
    assert!((b.specials[0].point.alpha - 0.5).abs() < 1e-6);
}

#[test]
fn a_neutral_saddle_is_placed_where_the_test_is_far_from_linear() {
    // x' = (mu + 1) x and y' = -y are a neutral saddle at mu = 0. The twenty states z
    // shrink psi_H by twenty orders of magnitude over the step that crosses it, so regula
    // falsi creeps in from the flat side.
    let mut src = String::from("par mu=-1\nx'=(mu+1)*x\ny'=-y\n");
    for i in 1..=20 {
        src.push_str(&format!("z{i}'=(10*mu-5-{})*z{i}\n", i as f64 / 100.0));
    }
    src.push_str("done\n");
    for start in [-0.3217, -0.3123] {
        let setup = EpSetup::new(0, vec![start], vec![0.0; 22]);
        let opts = Options {
            h0: 0.1,
            hmax: 0.1,
            bounds: (-1.0, 0.3),
            ..Options::default()
        };
        let b = run_text(&src, &setup, &opts);
        assert_eq!(labels(&b), ["NSA"], "{:?}", b.warnings);
        let mu = b.specials[0].point.alpha;
        assert!(mu.abs() < 1e-8, "from {start}: mu {mu:e}");
        assert!(b.warnings.is_empty(), "{:?}", b.warnings);
    }
}

#[test]
fn a_neutral_saddle_of_high_multiplicity_is_placed_at_the_zero() {
    // x' = a x - x^3 and five states z' = -0.001 z: psi_H vanishes like (a - 0.001)^5, so
    // regula falsi uses every trial and its smallest value is far from the zero.
    let mut src = String::from("par a=-1\nx'=a*x-x^3\n");
    for i in 1..=5 {
        src.push_str(&format!("z{i}'=-0.001*z{i}\n"));
    }
    src.push_str("done\n");
    let setup = EpSetup::new(0, vec![-0.55], vec![0.0; 6]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let b = run_text(&src, &setup, &opts);
    assert_eq!(labels(&b), ["BP", "NSA"], "{:?}", b.warnings);
    let a = b.specials[1].point.alpha;
    assert!((a - 0.001).abs() < 1e-8, "a {a:e}");
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn a_bp_is_placed_right_when_the_determinant_is_below_the_range_of_f64() {
    // Seventy states z' = -1e-6 z put the determinant near 1e-420, which `Lu::det` returns
    // as +-f64::MIN_POSITIVE: only its sign is left. The first trial of the search is not
    // near the zero at a = 0.
    let mut src = String::from("par a=-1\nx'=a*x-x^3\n");
    for i in 1..=70 {
        src.push_str(&format!("z{i}'=-0.000001*z{i}\n"));
    }
    src.push_str("done\n");
    let setup = EpSetup::new(0, vec![-0.533], vec![0.0; 71]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-1.0, 0.5),
        ..Options::default()
    };
    let b = run_text(&src, &setup, &opts);
    let bp: Vec<_> = b.specials.iter().filter(|s| s.label == "BP").collect();
    assert_eq!(bp.len(), 1, "{:?}", labels(&b));
    assert!(bp[0].point.alpha.abs() < 1e-8, "{}", bp[0].point.alpha);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

fn many(n: usize, src: &mut String, line: impl Fn(usize) -> String) {
    for i in 1..=n {
        src.push_str(&line(i));
    }
}

#[test]
fn a_neutral_saddle_of_high_order_is_located_where_the_pair_sum_vanishes() {
    // x = 0 has the eigenvalue a, and every slow state has -1e-6, so the NSA is at a = 1e-6
    // and the product of l_i + l_j has a zero of order n there.
    for n in [65, 75] {
        for (from, direction) in [(-1.0, 1.0), (1.0, -1.0)] {
            let mut src = String::from("par a=-1\nx'=a*x-x^3\n");
            many(n, &mut src, |i| format!("z{i}'=-0.000001*z{i}\n"));
            src.push_str("done\n");
            let setup = EpSetup::new(0, vec![from], vec![0.0; n + 1]);
            let opts = Options {
                h0: 0.1,
                hmax: 0.5,
                direction,
                bounds: (-2.0, 2.0),
                ..Options::default()
            };
            let b = run_text(&src, &setup, &opts);
            let nsa: Vec<_> = b.specials.iter().filter(|s| s.label == "NSA").collect();
            assert_eq!(nsa.len(), 1, "n {n} from {from}: {:?}", b.warnings);
            let a = nsa[0].point.alpha;
            assert!((a - 1e-6).abs() < 1e-8, "n {n} from {from}: {a:e}");
        }
    }
}

#[test]
fn a_map_pd_is_found_when_the_flip_product_underflows() {
    // x = 0 has the multiplier -r, which passes -1 at r = 1. Sixty states at -0.999999 give
    // sixty factors mu + 1 of 1e-6, so the product is 1e-360 and a signed zero in f64.
    let mut src = String::from("par r=0.5\nx(t+1)=-r*x+x^3\n");
    many(60, &mut src, |i| format!("z{i}(t+1)=-0.999999*z{i}\n"));
    src.push_str("done\n");
    let mut inner = from_text(&src, Evaluator::Jit);
    let mut g = MapAsRoot::new(inner.as_mut());
    let setup = EpSetup::new(0, vec![0.5], vec![0.0; 61]);
    let opts = Options {
        h0: 0.1,
        hmax: 0.3,
        bounds: (0.0, 2.0),
        ..Options::default()
    };
    let b = continue_ep(&mut g, &setup, &opts, &AtomicBool::new(false), &mut |_| {}).unwrap();
    assert_eq!(labels(&b), ["PD"], "{:?}", b.warnings);
    assert!((b.specials[0].point.alpha - 1.0).abs() < 1e-8);
    assert!(b.warnings.is_empty(), "{:?}", b.warnings);
}

#[test]
fn map_fold_and_flip_curves_find_lppd_when_the_product_underflows() {
    // The LP curve of x + a - x^2 is a = 0 and the PD curve of -a x + x^3 is a = 1, for every
    // r. The multiplier of y crosses the other critical value at r = 1, over 60 slow states
    // next to that value.
    type Follow = fn(
        &mut dyn ModelEval,
        &CurveSetup,
        &Options,
        &AtomicBool,
        &mut dyn FnMut(&pc_engine::Point),
    ) -> Result<Branch, pc_engine::EngineError>;
    for (follow, a, x, y, slow) in [
        (
            continue_map_lp_curve as Follow,
            0.0,
            "x+a-x*x",
            "-r",
            "-0.999999",
        ),
        (
            continue_map_pd_curve as Follow,
            1.0,
            "-a*x+x^3",
            "r",
            "0.999999",
        ),
    ] {
        let mut src = format!("par a={a}, r=0.55\nx(t+1)={x}\ny(t+1)={y}*y\n");
        many(60, &mut src, |i| format!("z{i}(t+1)={slow}*z{i}\n"));
        src.push_str("done\n");
        let mut m = from_text(&src, Evaluator::Jit);
        let setup = CurveSetup::new([0, 1], vec![a, 0.55], vec![0.0; 62]);
        let opts = Options {
            h0: 0.1,
            hmax: 0.1,
            bounds: (0.5, 1.5),
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = follow(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
        assert_eq!(labels(&b), ["LPPD"], "{x}: {:?}", b.warnings);
        assert!((b.specials[0].point.alpha - 1.0).abs() < 1e-8, "{x}");
    }
}

#[test]
fn a_map_ns_curve_finds_lpns_and_pdns_when_the_product_underflows() {
    // The NS curve of the rotation is a = 0. On it the multiplier of w crosses +1 or -1 at
    // r = 1, over 60 slow states next to that value.
    for (w, slow, label) in [("r", "0.999999", "LPNS"), ("-r", "-0.999999", "PDNS")] {
        let mut src = format!(
            "par a=0, r=0.55\n\
             y(t+1)=(1+a)*(cos(1)*y-sin(1)*v)\n\
             v(t+1)=(1+a)*(sin(1)*y+cos(1)*v)\n\
             w(t+1)={w}*w\n"
        );
        many(60, &mut src, |i| format!("z{i}(t+1)={slow}*z{i}\n"));
        src.push_str("done\n");
        let mut m = from_text(&src, Evaluator::Jit);
        let setup = CurveSetup::new([0, 1], vec![0.0, 0.55], vec![0.0; 63]);
        let opts = Options {
            h0: 0.1,
            hmax: 0.1,
            bounds: (0.5, 1.5),
            ..Options::default()
        };
        let cancel = AtomicBool::new(false);
        let b = continue_map_ns_curve(m.as_mut(), &setup, &opts, &cancel, &mut |_| {}).unwrap();
        assert_eq!(labels(&b), [label], "{:?} {:?}", b.stop, b.warnings);
        assert!((b.specials[0].point.alpha - 1.0).abs() < 1e-8, "{label}");
    }
}

#[test]
fn a_cycle_pd_is_found_when_the_flip_product_underflows() {
    // The cycle x = cos t, y = sin t has the period 2 pi for every a. In the frame turning at
    // half speed (u, v) has the rates a and -1, so its multipliers are -exp(2 pi a) and
    // -exp(-2 pi): a PD at a = 0. The 20 pairs w, z turn at half speed too and have the
    // double multiplier -exp(-2 pi 1e-9), so 40 factors mu + 1 of about 6e-9.
    let mut src = String::from(
        "par a=-0.2\n\
         x'=x-y-x*(x*x+y*y)\n\
         y'=x+y-y*(x*x+y*y)\n\
         u'=((a-1)/2+(a+1)/2*x)*u+((a+1)/2*y-0.5)*v\n\
         v'=((a+1)/2*y+0.5)*u+((a-1)/2-(a+1)/2*x)*v\n",
    );
    many(20, &mut src, |i| {
        format!("w{i}'=-1e-9*w{i}-0.5*z{i}\nz{i}'=0.5*w{i}-1e-9*z{i}\n")
    });
    src.push_str("done\n");
    let mut m = from_text(&src, Evaluator::Jit);
    let (ntst, ncol) = (10, 4);
    let nm = ntst * ncol;
    let mut profile = vec![0.0; 44 * (nm + 1)];
    for k in 0..=nm {
        let th = 2.0 * std::f64::consts::PI * k as f64 / nm as f64;
        profile[44 * k] = th.cos();
        profile[44 * k + 1] = th.sin();
    }
    let start = CycleStart::Orbit(CycleSetup::new(
        0,
        vec![-0.2],
        ntst,
        ncol,
        profile,
        2.0 * std::f64::consts::PI,
    ));
    let opts = Options {
        h0: 0.1,
        hmax: 0.1,
        bounds: (-0.3, 0.2),
        ..Options::default()
    };
    let cancel = AtomicBool::new(false);
    let b = continue_cycle(m.as_mut(), &start, &opts, &cancel, &mut |_| {}).unwrap();
    assert_eq!(labels(&b), ["PD"], "{:?} {:?}", b.stop, b.warnings);
    assert!(
        b.specials[0].point.alpha.abs() < 1e-6,
        "{}",
        b.specials[0].point.alpha
    );
}
