//! Where a branch of delay cycles ends at a Hopf point, and which way it leaves one (SPEC
//! section 8n).

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{
    DdeCycleBranch, DdeCycleSetup, DdeCycleStart, DdeHopfCycle, DdeMeshAdapt, DdeModel, Evaluator,
    Options, StopReason, build_dde, dde_continue_cycle, dde_continue_cycle_adapt, dde_hopf_cycle,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// With `z = x + i y` this is `z' = (a + i w0) z + b z(t - 1) - |z|^2 z`. A cycle
/// `z = r e^(i w t)` has `r^2 = a + b cos w` and `w0 = w + b sin w`, so the cycles lie between
/// the two Hopf points where `cos w = -a / b`, and `w0` rises along them.
const BUBBLE: &str = "par a=-0.2, b=0.5, w0=4.665648256956594\n\
    x'=a*x-w0*y+b*delay(x,1)-(x^2+y^2)*x\n\
    y'=w0*x+a*y+b*delay(y,1)-(x^2+y^2)*y\n\
    done\n";

fn dde(src: &str) -> DdeModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
}

/// The largest distance of the orbit from the origin.
fn radius(profile: &[f64]) -> f64 {
    profile
        .as_chunks::<2>()
        .0
        .iter()
        .fold(0.0, |r, p| r.max(p[0].hypot(p[1])))
}

#[test]
fn a_branch_between_two_hopf_points_ends_at_the_second_one() {
    let w = 2.0 * PI - 0.4_f64.acos();
    let w_end = 2.0 * PI + 0.4_f64.acos();
    let (first, last) = (w + 0.5 * w.sin(), w_end + 0.5 * w_end.sin());
    let cancel = AtomicBool::new(false);
    let mut m = dde(BUBBLE);
    let mut setup = DdeCycleSetup {
        params: vec![-0.2, 0.5, first],
        free: 2,
        ntst: 20,
        ncol: 4,
    };
    let opts = Options {
        max_newton: 20,
        bounds: (3.0, 9.0),
        h0: 0.1,
        hmax: 0.5,
        max_steps: 100,
        ..Options::default()
    };
    let hopf = DdeHopfCycle {
        x: vec![0.0, 0.0],
        omega: w,
        eps: 0.02,
    };
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).unwrap();
    setup.params[2] = c.alpha;
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let b: DdeCycleBranch = dde_continue_cycle(&mut m, &setup, &start, &opts, &cancel).unwrap();

    assert!(b.specials.is_empty(), "{:?}", b.specials);
    assert!(
        matches!(b.stop, StopReason::StepTooSmall | StopReason::Singular),
        "{:?} after {} points",
        b.stop,
        b.points.len()
    );
    let said = b.warnings.iter().filter(|w| w.contains("zero amplitude"));
    assert_eq!(said.count(), 1, "{:?}", b.warnings);
    // The parameter never turns back, and the run stops at the second Hopf point.
    for pair in b.points.windows(2) {
        assert!(
            pair[1].alpha > pair[0].alpha - 1e-9,
            "{} {}",
            pair[0].alpha,
            pair[1].alpha
        );
    }
    let end = b.points.last().unwrap();
    assert!(
        (end.alpha - last).abs() < 1e-3,
        "{} against {last}",
        end.alpha
    );
    let top = b
        .points
        .iter()
        .fold(0.0_f64, |r, p| r.max(radius(&p.profile)));
    assert!((top - 0.3_f64.sqrt()).abs() < 1e-2, "{top}");
    assert!(radius(&end.profile) < 0.1, "{}", radius(&end.profile));
}

/// Near the second Hopf point the parameter is flat to rounding, and the alpha component of the
/// tangent is noise there. A coarse fixed mesh and a moving one both showed it as an `LPC`.
fn no_fold_at_the_zero_end(ntst: usize, adapt: Option<DdeMeshAdapt>) {
    let w = 2.0 * PI - 0.4_f64.acos();
    let cancel = AtomicBool::new(false);
    let mut m = dde(BUBBLE);
    let mut setup = DdeCycleSetup {
        params: vec![-0.2, 0.5, w + 0.5 * w.sin()],
        free: 2,
        ntst,
        ncol: 4,
    };
    let opts = Options {
        max_newton: 20,
        bounds: (2.0, 10.0),
        h0: 0.05,
        hmax: 0.6,
        max_steps: 150,
        ..Options::default()
    };
    let hopf = DdeHopfCycle {
        x: vec![0.0, 0.0],
        omega: w,
        eps: 0.02,
    };
    let c = dde_hopf_cycle(&mut m, &setup, &hopf, &opts, &cancel).unwrap();
    setup.params[2] = c.alpha;
    let start = DdeCycleStart {
        profile: c.profile,
        period: c.period,
    };
    let b = match adapt {
        Some(a) => dde_continue_cycle_adapt(&mut m, &setup, &start, &opts, None, &a, &cancel),
        None => dde_continue_cycle(&mut m, &setup, &start, &opts, &cancel),
    }
    .unwrap();
    let labels: Vec<_> = b
        .specials
        .iter()
        .map(|s| (&s.label, s.point.alpha))
        .collect();
    assert!(labels.is_empty(), "{labels:?}");
    let lost = b.warnings.iter().filter(|w| w.contains("could not locate"));
    assert_eq!(lost.count(), 0, "{:?}", b.warnings);
    assert!(radius(&b.points.last().unwrap().profile) < 1e-3);
}

#[test]
fn a_coarse_mesh_reports_no_fold_where_the_amplitude_ends() {
    no_fold_at_the_zero_end(15, None);
}

#[test]
fn a_moving_mesh_reports_no_fold_where_the_amplitude_ends() {
    no_fold_at_the_zero_end(20, Some(DdeMeshAdapt { every: 2 }));
}
