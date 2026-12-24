//! The collocation evaluations that residual, assemble and the gradient of the collocation
//! form share at one x: the outputs of the LPC, PD and NS problems stay bit for bit what
//! they were before the evaluations were shared (hashes taken at 9e74bcc, and again for
//! 1.1.1, whose repair of the coefficients moves the codim-2 values by rounding), and one x
//! costs one sweep of F, F_u and F_p over the collocation points.

#![allow(clippy::disallowed_methods)]

mod common;

use common::load;
use pc_engine::{
    CycleCurveStart, EngineError, Evaluator, LpcProblem, ModelEval, NsProblem, Options, PdProblem,
    Problem, build, continue_lpc_curve, continue_ns_curve, continue_pd_curve,
};
use pc_ir::EntryKind;
use std::cell::Cell;
use std::f64::consts::PI;
use std::rc::Rc;
use std::sync::atomic::AtomicBool;

const BOTH: [Evaluator; 2] = [Evaluator::Jit, Evaluator::Fallback];

/// FNV-1a over the bits of the values.
fn fnv(h: &mut u64, v: &[f64]) {
    for a in v {
        for b in a.to_bits().to_le_bytes() {
            *h = (*h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3);
        }
    }
}

fn circle(r: f64, dim: usize, ntst: usize, ncol: usize) -> Vec<f64> {
    let pts = ntst * ncol + 1;
    (0..pts)
        .flat_map(|k| {
            let t = 2.0 * PI * k as f64 / (pts - 1) as f64;
            let mut u = vec![0.0; dim];
            u[0] = r * t.cos();
            u[1] = r * t.sin();
            u
        })
        .collect()
}

fn start(free: [usize; 2], params: Vec<f64>, orbit: Vec<f64>, period: f64) -> CycleCurveStart {
    let (ntst, ncol) = (6, 3);
    CycleCurveStart {
        free,
        params,
        orbit,
        period,
        mesh: (0..=ntst).map(|j| j as f64 / ntst as f64).collect(),
        ntst,
        ncol,
    }
}

fn lpc_start() -> CycleCurveStart {
    let r = 0.5_f64.sqrt();
    start(
        [0, 1],
        vec![-0.25, 1.0, 0.5],
        circle(r, 2, 6, 3),
        2.0 * PI / (1.0 + 0.25),
    )
}
fn pd_start() -> CycleCurveStart {
    start(
        [0, 1],
        vec![0.09, 0.3, -1.0],
        circle(1.0, 3, 6, 3),
        2.0 * PI / 1.3,
    )
}
fn ns_start() -> CycleCurveStart {
    start(
        [1, 0],
        vec![0.2, -0.1, 0.5, 0.2, 0.5],
        circle(0.2_f64.sqrt(), 4, 6, 3),
        2.0 * PI,
    )
}

fn model_of(name: &str, which: &Evaluator) -> Box<dyn ModelEval> {
    let (model, info) = load(name);
    build(&model, &info, which.clone()).unwrap()
}

/// Residual, Jacobian, residual again at x0 and at a perturbed x1 and back at x0, then a
/// short curve; the hash of every output.
fn fingerprint(name: &str, which: &Evaluator, kind: usize) -> u64 {
    let mut h = 0xcbf2_9ce4_8422_2325_u64;
    let mut m = model_of(name, which);
    let s = [lpc_start(), pd_start(), ns_start()][kind].clone();
    let (mut p, x0): (Box<dyn Problem + '_>, Vec<f64>) = match kind {
        0 => {
            let q = LpcProblem::new(m.as_mut(), &s).unwrap();
            let x = q.start().to_vec();
            (Box::new(q), x)
        }
        1 => {
            let q = PdProblem::new(m.as_mut(), &s).unwrap();
            let x = q.start().to_vec();
            (Box::new(q), x)
        }
        _ => {
            let q = NsProblem::new(m.as_mut(), &s).unwrap();
            let x = q.start().to_vec();
            (Box::new(q), x)
        }
    };
    let x1: Vec<f64> = x0
        .iter()
        .enumerate()
        .map(|(i, v)| {
            let i = i as f64;
            v + 1e-2 * ((0.7 * i).sin() + 0.3 * (1.3 * i).cos())
        })
        .collect();
    let dim = p.dim();
    let mut f = vec![0.0; dim - 1];
    let mut j = vec![0.0; (dim - 1) * dim];
    for x in [&x0, &x1, &x0] {
        p.residual(x, &mut f).unwrap();
        fnv(&mut h, &f);
        p.jacobian(x, &mut j).unwrap();
        fnv(&mut h, &j);
        p.residual(x, &mut f).unwrap();
        fnv(&mut h, &f);
    }
    drop(p);
    let cancel = AtomicBool::new(false);
    let o = Options {
        max_newton: 15,
        hmax: 0.05,
        bounds: (-10.0, 10.0),
        max_steps: 4,
        ..Options::default()
    };
    let branch = match kind {
        0 => continue_lpc_curve(m.as_mut(), &s, &o, &cancel, &mut |_| ()),
        1 => continue_pd_curve(m.as_mut(), &s, &o, &cancel, &mut |_| ()),
        _ => continue_ns_curve(m.as_mut(), &s, &o, &cancel, &mut |_| ()),
    }
    .unwrap();
    for pt in &branch.points {
        fnv(&mut h, &pt.u);
        fnv(&mut h, &[pt.alpha, pt.h]);
        fnv(&mut h, &pt.tangent);
        fnv(&mut h, &pt.codim2);
        for e in &pt.eigenvalues {
            fnv(&mut h, &[e.0, e.1]);
        }
    }
    h ^ (branch.points.len() as u64)
}

#[test]
fn outputs_are_bit_identical_to_the_unshared_evaluations() {
    let cases = [
        (
            "bautin_lpc",
            0,
            [0xde99_1c4b_5372_58ec_u64, 0x8176_6037_f7c7_c2d9],
        ),
        (
            "pd_twist",
            1,
            [0x2046_b3b5_14bd_18ab, 0xcccb_f2b6_8fc4_92f6],
        ),
        ("ns4", 2, [0x4209_670a_f449_2694, 0x82dd_5b1c_e9f3_ebfd]),
    ];
    let mut bad = false;
    for (name, kind, want) in cases {
        for (w, which) in BOTH.iter().enumerate() {
            let got = fingerprint(name, which, kind);
            println!("{name} {which:?} {got:#018x}");
            bad |= got != want[w];
        }
    }
    // The CI runners give other last bits (as in `hopf_curve_pin.rs`), so they print only.
    if std::env::var_os("CI").is_some() {
        return;
    }
    assert!(!bad, "some outputs differ from the base");
}

/// Counts the evaluations of F, F_u and F_p, and fails one call when `fail_in` runs out.
struct Counting {
    inner: Box<dyn ModelEval>,
    plain: Rc<Cell<[usize; 3]>>,
    /// Calls left before the one that fails; 0 for never.
    fail_in: Rc<Cell<usize>>,
}

impl ModelEval for Counting {
    fn n(&self) -> usize {
        self.inner.n()
    }
    fn n_p(&self) -> usize {
        self.inner.n_p()
    }
    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        let left = self.fail_in.get();
        if left > 0 {
            self.fail_in.set(left - 1);
            if left == 1 {
                return Err(EngineError::BadProblem("injected".into()));
            }
        }
        let mut a = self.plain.get();
        match kind {
            EntryKind::F => a[0] += 1,
            EntryKind::JacU => a[1] += 1,
            EntryKind::JacP => a[2] += 1,
            _ => {}
        }
        self.plain.set(a);
        self.inner.eval(kind, x, p, v, out)
    }
}

/// At a fresh x the residual, the Jacobian and the gradients of the PD and NS systems
/// evaluate F, F_u and F_p once per collocation point; a failed evaluation in the middle
/// of a sweep leaves nothing stale behind.
#[test]
fn one_x_evaluates_f_and_the_jacobians_once() {
    for (name, kind, fail_at) in [
        ("pd_twist", 1, None),
        ("ns4", 2, None),
        ("pd_twist", 1, Some(7)),
        ("ns4", 2, Some(30)),
    ] {
        let plain = Rc::new(Cell::new([0; 3]));
        let fail_in = Rc::new(Cell::new(0));
        let mut m = Counting {
            inner: model_of(name, &Evaluator::Jit),
            plain: plain.clone(),
            fail_in: fail_in.clone(),
        };
        let s = [lpc_start(), pd_start(), ns_start()][kind].clone();
        let pts = s.ntst * s.ncol;
        let (mut p, x): (Box<dyn Problem + '_>, Vec<f64>) = if kind == 1 {
            let q = PdProblem::new(&mut m, &s).unwrap();
            let x = q.start().to_vec();
            (Box::new(q), x)
        } else {
            let q = NsProblem::new(&mut m, &s).unwrap();
            let x = q.start().to_vec();
            (Box::new(q), x)
        };
        // The constructor leaves the start x evaluated; take a fresh one.
        let x: Vec<f64> = x.iter().map(|v| v + 1e-6).collect();
        let dim = p.dim();
        let mut f = vec![0.0; dim - 1];
        let mut j = vec![0.0; (dim - 1) * dim];
        if let Some(k) = fail_at {
            fail_in.set(k);
            assert!(p.residual(&x, &mut f).is_err() || p.jacobian(&x, &mut j).is_err());
        }
        let before = plain.get();
        p.residual(&x, &mut f).unwrap();
        p.jacobian(&x, &mut j).unwrap();
        drop(p);
        let after = plain.get();
        println!("{name} {fail_at:?} {after:?} points {pts}");
        if fail_at.is_none() {
            let d = [0, 1, 2].map(|k| after[k] - before[k]);
            assert_eq!(d, [pts; 3], "{name}");
        } else {
            // What the failed sweep stored is kept only for the parts it finished, and the
            // retry fills the rest: never more than one sweep each.
            for k in 0..3 {
                assert!(after[k] - before[k] <= pts, "{name} part {k}");
            }
        }
    }
}

/// Timing of residual and Jacobian at one x, repeated; run with --ignored --nocapture.
#[test]
#[ignore]
fn time_residual_and_jacobian() {
    for (name, kind) in [("pd_twist", 1), ("ns4", 2), ("bautin_lpc", 0)] {
        for which in &BOTH {
            let mut m = model_of(name, which);
            let s = [lpc_start(), pd_start(), ns_start()][kind].clone();
            let (mut p, x0): (Box<dyn Problem + '_>, Vec<f64>) = match kind {
                0 => {
                    let q = LpcProblem::new(m.as_mut(), &s).unwrap();
                    let x = q.start().to_vec();
                    (Box::new(q), x)
                }
                1 => {
                    let q = PdProblem::new(m.as_mut(), &s).unwrap();
                    let x = q.start().to_vec();
                    (Box::new(q), x)
                }
                _ => {
                    let q = NsProblem::new(m.as_mut(), &s).unwrap();
                    let x = q.start().to_vec();
                    (Box::new(q), x)
                }
            };
            let dim = p.dim();
            let mut f = vec![0.0; dim - 1];
            let mut j = vec![0.0; (dim - 1) * dim];
            let mut best = f64::MAX;
            for _ in 0..7 {
                let t = std::time::Instant::now();
                for rep in 0..40 {
                    let mut x = x0.clone();
                    x[0] += 1e-9 * rep as f64;
                    p.residual(&x, &mut f).unwrap();
                    p.jacobian(&x, &mut j).unwrap();
                }
                best = best.min(t.elapsed().as_secs_f64());
            }
            println!("TIME {name} {which:?} {:.3} ms per 40", best * 1e3);
        }
    }
}
