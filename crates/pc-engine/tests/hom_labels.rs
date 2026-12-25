//! The labels of special points on homoclinic curves that `hom_curves.rs` does not name:
//! NSF, NDS, NDU, TLU, BLU and OFU (SPEC §8b), with NSF, TLS, BLS and OFS beside them.
//!
//! Every model is the plane loop of Sandstede's model (J. Dyn. Diff. Eq. 9 (1997) 269-288,
//! SPEC §8b), x = 1 - w^2, y = -w (1 - w^2), which is exact at mut = 0, with more variables
//! that leave the loop in place. The saddle at the origin has the eigenvalues a + b, a - b
//! and those of the added variables, so the expected parameter values follow from the
//! eigenvalues and the table of tests in SPEC §8b. Reversing time (the right-hand side
//! negated, the orbit read backwards) swaps the stable and the unstable side and so turns
//! every S label into its U label at the same parameters.

mod common;

use common::plane_orbit;
use pc_engine::{
    Branch, Evaluator, HomStart, HomStartKind, ModelEval, Options, StopReason, build,
    continue_hom_curve,
};
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

fn from_text(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

/// The loop with more variables. `params` follow a, b and mut, and the run is free in mut
/// and in the first of them.
struct Loop<'a> {
    a: f64,
    b: f64,
    params: &'a [(&'a str, f64)],
    /// The added variables and their right-hand sides.
    added: &'a [(&'a str, &'a str)],
    ntst: usize,
    bounds: (f64, f64),
    hmax: f64,
}

impl Loop<'_> {
    fn curve(&self, reversed: bool) -> Branch {
        let mut values = vec![("a", self.a), ("b", self.b), ("mut", 0.0)];
        values.extend_from_slice(self.params);
        let par: Vec<String> = values.iter().map(|(n, v)| format!("{n}={v:?}")).collect();
        let mut rhs = vec![
            ("x", "a*x+b*y-a*x^2+mut*x*(2-3*x)"),
            ("y", "b*x+a*y-1.5*b*x^2-1.5*a*x*y-2*y*mut"),
        ];
        rhs.extend_from_slice(self.added);
        let lines: String = rhs
            .iter()
            .map(|(n, f)| {
                if reversed {
                    format!("{n}'=-({f})\n")
                } else {
                    format!("{n}'={f}\n")
                }
            })
            .collect();
        let mut model = from_text(&format!("par {}\n{lines}done\n", par.join(", ")));

        let (period, ncol) = (20.0, 4);
        let n = rhs.len();
        let mut orbit = plane_orbit(self.a, self.b, period, self.ntst, ncol, n - 2);
        if reversed {
            orbit = orbit.chunks_exact(n).rev().flatten().copied().collect();
        }
        let start = HomStart {
            kind: HomStartKind::Orbit,
            free: [2, 3],
            params: values.iter().map(|v| v.1).collect(),
            orbit,
            period,
            mesh: None,
            ntst: self.ntst,
            ncol,
            inclination_flips: false,
        };
        let opts = Options {
            max_newton: 15,
            hmax: self.hmax,
            bounds: self.bounds,
            ..Options::default()
        };
        let b = continue_hom_curve(
            model.as_mut(),
            &start,
            &opts,
            &AtomicBool::new(false),
            &mut |_| {},
        )
        .unwrap();
        assert_eq!(b.stop, StopReason::Bounds, "{:?}", b.warnings);
        b
    }
}

/// One special point of `b` has `label`, at the value `at` of the second free parameter.
fn one(b: &Branch, label: &str, at: f64, tol: f64) {
    let all: Vec<(&str, f64)> = b
        .specials
        .iter()
        .map(|s| (s.label.as_str(), s.point.alpha))
        .collect();
    let found: Vec<f64> = all.iter().filter(|s| s.0 == label).map(|s| s.1).collect();
    assert!(
        found.len() == 1 && (found[0] - at).abs() <= tol,
        "{label} at {at}: {all:?}"
    );
}

/// The added pair c +- i w: the eigenvalues are a - b = -1.25, c +- i w and a + b = 0.75,
/// and the pair leads for c > -1.25. NSF where c + (a + b) = 0, NDS where 2 c + (a + b) = 0
/// and TLS where the pair passes a - b. Reversed: NDU and TLU at the same values.
#[test]
fn saddle_focus_labels_on_both_sides() {
    let spec = Loop {
        a: -0.25,
        b: 1.0,
        params: &[("c", -2.0), ("w", 0.7)],
        added: &[("z1", "c*z1+w*z2"), ("z2", "-w*z1+c*z2")],
        ntst: 60,
        bounds: (-2.1, -0.2),
        hmax: 0.05,
    };
    for (reversed, nd, tl) in [(false, "NDS", "TLS"), (true, "NDU", "TLU")] {
        let b = spec.curve(reversed);
        one(&b, "NSF", -0.75, 1e-5);
        one(&b, nd, -0.375, 1e-5);
        one(&b, tl, -1.25, 1e-5);
    }
}

/// The added block [c 1; -d c] has the eigenvalues c +- sqrt(-d): two real ones for d < 0, a
/// pair for d > 0 and a Jordan block at d = 0, the Belyakov point.
#[test]
fn belyakov_point_on_both_sides() {
    let spec = Loop {
        a: -0.25,
        b: 1.0,
        params: &[("d", -0.04), ("c", -0.4)],
        added: &[("z1", "c*z1+z2"), ("z2", "-d*z1+c*z2")],
        ntst: 60,
        bounds: (-0.05, 0.05),
        hmax: 0.01,
    };
    for (reversed, label) in [(false, "BLS"), (true, "BLU")] {
        one(&spec.curve(reversed), label, 0.0, 1e-5);
    }
}

/// SPEC §8b test 2: z' = c z + mu x with (a, b, c) = (-0.5, 2.5, -1) has an orbit flip at
/// mu = 0, OFU with time reversed.
#[test]
fn orbit_flip_on_both_sides() {
    let spec = Loop {
        a: -0.5,
        b: 2.5,
        params: &[("mu", -0.1), ("c", -1.0)],
        added: &[("z", "c*z+mu*x")],
        ntst: 160,
        bounds: (-0.1, 0.1),
        hmax: 0.05,
    };
    for (reversed, label) in [(false, "OFS"), (true, "OFU")] {
        one(&spec.curve(reversed), label, 0.0, 1e-8);
    }
}
