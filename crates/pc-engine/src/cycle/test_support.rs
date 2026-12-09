//! Models and starts shared by the unit tests of the PD and NS curve problems.

use super::curve::CycleCurveStart;
use crate::model::{Evaluator, ModelEval, build};
use pc_ode::{FsLoader, SourceMap, load};
use std::f64::consts::PI;
use std::path::Path;

/// The model `tests/models/<name>.ode` on the JIT evaluator.
pub(super) fn model(name: &str) -> Box<dyn ModelEval> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/models")
        .join(format!("{name}.ode"));
    let mut map = SourceMap::new();
    let mut loader = FsLoader::new();
    let top = loader.load_top(&mut map, &path).unwrap();
    let loaded = load(top, &mut map, &mut loader);
    build(&loaded.expanded, &loaded.info, Evaluator::Jit).unwrap()
}

fn mesh(ntst: usize) -> Vec<f64> {
    (0..=ntst).map(|j| j as f64 / ntst as f64).collect()
}

/// The pd_twist cycle, the unit circle at speed 1 + a2.
pub(super) fn pd_start(a1: f64, a2: f64, ntst: usize, ncol: usize) -> CycleCurveStart {
    let pts = ntst * ncol + 1;
    let orbit = (0..pts)
        .flat_map(|k| {
            let t = 2.0 * PI * k as f64 / (pts - 1) as f64;
            [t.cos(), t.sin(), 0.0]
        })
        .collect();
    CycleCurveStart {
        free: [0, 1],
        params: vec![a1, a2, -1.0],
        orbit,
        period: 2.0 * PI / (1.0 + a2),
        mesh: mesh(ntst),
        ntst,
        ncol,
    }
}

/// The ns4 cycle, the circle of radius sqrt(al) at speed 1.
pub(super) fn ns_start(al: f64, be: f64, ntst: usize, ncol: usize) -> CycleCurveStart {
    let pts = ntst * ncol + 1;
    let r = al.sqrt();
    let orbit = (0..pts)
        .flat_map(|k| {
            let t = 2.0 * PI * k as f64 / (pts - 1) as f64;
            [r * t.cos(), r * t.sin(), 0.0, 0.0]
        })
        .collect();
    CycleCurveStart {
        free: [1, 0],
        params: vec![al, be, 0.5, 0.2, 0.5],
        orbit,
        period: 2.0 * PI,
        mesh: mesh(ntst),
        ntst,
        ncol,
    }
}

pub(super) fn bits(v: &[f64]) -> Vec<u64> {
    v.iter().map(|t| t.to_bits()).collect()
}
