//! The column sets of `JacP` of the JIT, interpreter and AOT evaluators. A column has the bits of the same column of the
//! whole entry, a run that reads columns has the bits of a run that reads the whole entry, and
//! the one difference is stated here: a non-finite value in a column that nobody reads is not
//! an error of a column read.

mod common;

use common::{attractor_orbit, load};
use pc_engine::{
    Branch, CycleSetup, CycleStart, EngineError, EpSetup, Evaluator, ModelEval, Options, build,
    continue_cycle, continue_ep,
};
use pc_ir::EntryKind;
use pc_ode::{MapLoader, SourceMap, load as load_source};
use std::sync::atomic::AtomicBool;

const ML_P: [f64; 13] = [
    100.0, 0.04, 20.0, 2.0, 8.0, 4.4, -60.0, -84.0, 120.0, -1.2, 18.0, 2.0, 30.0,
];

/// Evaluates through `inner` and leaves `eval_jac_p_cols` at its default, which reads the whole
/// entry, so a run on it is the run before the column entry.
struct Whole<'a>(&'a mut dyn ModelEval);

impl ModelEval for Whole<'_> {
    fn n(&self) -> usize {
        self.0.n()
    }
    fn n_p(&self) -> usize {
        self.0.n_p()
    }
    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        self.0.eval(kind, x, p, v, out)
    }
}

fn from_text_with(src: &str, which: Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, which).expect("builds")
}

fn from_text(src: &str) -> Box<dyn ModelEval> {
    from_text_with(src, Evaluator::Jit)
}

fn ml() -> Box<dyn ModelEval> {
    let (m, i) = load("morris_lecar");
    build(&m, &i, Evaluator::Jit).unwrap()
}

fn fnv(h: &mut u64, x: f64) {
    for b in x.to_bits().to_le_bytes() {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
}

fn hash(br: &Branch) -> u64 {
    let mut h = 0xCBF2_9CE4_8422_2325u64;
    for p in &br.points {
        p.u.iter()
            .chain(&p.tangent)
            .chain(&p.tests)
            .chain(&p.codim2)
            .for_each(|&v| fnv(&mut h, v));
        fnv(&mut h, p.alpha);
        fnv(&mut h, p.h);
        for (re, im) in &p.eigenvalues {
            fnv(&mut h, *re);
            fnv(&mut h, *im);
        }
    }
    for s in &br.specials {
        fnv(&mut h, s.point.alpha);
        s.point.u.iter().for_each(|&v| fnv(&mut h, v));
        s.label.bytes().for_each(|b| fnv(&mut h, f64::from(b)));
    }
    h
}

fn bits(v: &[f64]) -> Vec<u64> {
    v.iter().map(|x| x.to_bits()).collect()
}

#[test]
fn every_column_has_the_bits_of_the_whole_entry() {
    let mut m = ml();
    let (n, n_p) = (m.n(), m.n_p());
    let mut p = ML_P.to_vec();
    p.push(0.0);
    for x in [[-20.0, 0.1], [-60.0, 0.0], [10.5, 0.4]] {
        let mut all = vec![0.0; n * n_p];
        m.eval(&EntryKind::JacP, &x, &p, &[], &mut all).unwrap();
        let mut scratch = Vec::new();
        // The columns in two orders, so that the order of requests shows in no bit.
        for col in (0..n_p).chain((0..n_p).rev()) {
            let mut one = vec![0.0; n];
            m.eval_jac_p_cols(&[col], &x, &p, &mut scratch, &mut one)
                .unwrap();
            assert_eq!(bits(&one), bits(&all[col * n..(col + 1) * n]), "col {col}");
        }
    }
}

#[test]
fn an_equilibrium_branch_has_the_bits_of_a_run_that_reads_the_whole_entry() {
    let cancel = AtomicBool::new(false);
    let opts = Options {
        max_steps: 400,
        ..Options::default()
    };
    for free in [0, 1] {
        let setup = EpSetup::new(free, ML_P.to_vec(), vec![-20.0, 0.1]);
        let mut cols = ml();
        let mut full = ml();
        let a = continue_ep(&mut *cols, &setup, &opts, &cancel, &mut |_| {}).unwrap();
        let b = continue_ep(&mut Whole(&mut *full), &setup, &opts, &cancel, &mut |_| {}).unwrap();
        assert!(
            a.points.len() > 20,
            "free {free}: {} points",
            a.points.len()
        );
        assert_eq!(hash(&a), hash(&b), "free {free}");
    }
}

#[test]
fn a_cycle_branch_has_the_bits_of_a_run_that_reads_the_whole_entry() {
    let (ntst, ncol) = (24, 4);
    let cancel = AtomicBool::new(false);
    let mut cols = ml();
    let (orbit, period) = attractor_orbit(
        &mut *cols,
        &ML_P,
        vec![-20.0, 0.1],
        (2000.0, 0.01),
        (0, 0.0),
        ntst * ncol,
    );
    let setup = CycleSetup::new(0, ML_P.to_vec(), ntst, ncol, orbit, period);
    let opts = Options {
        direction: -1.0,
        max_newton: 15,
        hmax: 0.5,
        bounds: (80.0, 120.0),
        max_steps: 30,
        ..Options::default()
    };
    let start = CycleStart::Orbit(setup);
    let mut full = ml();
    let a = continue_cycle(&mut *cols, &start, &opts, &cancel, &mut |_| ()).unwrap();
    let b = continue_cycle(&mut Whole(&mut *full), &start, &opts, &cancel, &mut |_| ()).unwrap();
    assert!(a.points.len() > 10);
    assert_eq!(hash(&a), hash(&b));
}

/// A column that nobody reads may be non-finite: the whole entry is an error, a read of the
/// other column is not, and a read of that column is.
#[test]
fn a_column_that_is_not_read_may_be_not_finite() {
    let mut m = from_text("par a=1,b=0\ninit x=0\nx'=-a*x+sqrt(b)\ndone\n");
    let p = [1.0, 0.0, 0.0];
    let mut all = vec![0.0; 2];
    let whole = m.eval(&EntryKind::JacP, &[0.5], &p, &[], &mut all);
    assert!(matches!(whole, Err(EngineError::NotFinite(_))), "{whole:?}");
    let mut scratch = Vec::new();
    let mut col = [0.0];
    m.eval_jac_p_cols(&[0], &[0.5], &p, &mut scratch, &mut col)
        .expect("the finite column");
    assert_eq!(col[0].to_bits(), (-0.5f64).to_bits());
    let bad = m.eval_jac_p_cols(&[1], &[0.5], &p, &mut scratch, &mut col);
    assert!(matches!(bad, Err(EngineError::NotFinite(_))), "{bad:?}");
}

/// A model that calls a recursive function reads the whole entry for a column, so its error
/// is the error of the whole entry.
#[test]
fn a_recursive_model_reads_the_whole_entry_for_a_column() {
    let src =
        "par k=1,j=2\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\ninit x=0\nx'=k*sum(x)+j*x\ndone\n";
    let mut m = from_text(src);
    let p = [1.0, 2.0, 0.0];
    let mut all = vec![0.0; 2];
    m.eval(&EntryKind::JacP, &[4.0], &p, &[], &mut all).unwrap();
    let mut scratch = Vec::new();
    for (col, want) in all.iter().enumerate() {
        let mut one = [0.0];
        m.eval_jac_p_cols(&[col], &[4.0], &p, &mut scratch, &mut one)
            .unwrap();
        assert_eq!(one[0].to_bits(), want.to_bits(), "col {col}");
    }
    // Far over the cap on active calls: the whole entry fails, and so does the column of k,
    // whose derivative calls the function. The column of j does not call it, so it is read
    // like the other columns that nobody asked for.
    let deep = [1_000_000.0];
    let whole = m.eval(&EntryKind::JacP, &deep, &p, &[], &mut all);
    let mut one = [0.0];
    let col = m.eval_jac_p_cols(&[0], &deep, &p, &mut scratch, &mut one);
    assert!(whole.is_err());
    assert_eq!(format!("{whole:?}"), format!("{col:?}"));
    m.eval_jac_p_cols(&[1], &deep, &p, &mut scratch, &mut one)
        .expect("the column of j makes no call");
    assert_eq!(one[0].to_bits(), 1_000_000.0f64.to_bits());
}

#[test]
fn a_column_out_of_range_is_an_error() {
    let mut m = ml();
    let mut p = ML_P.to_vec();
    p.push(0.0);
    let mut scratch = Vec::new();
    let mut one = [0.0; 2];
    let r = m.eval_jac_p_cols(&[13], &[-20.0, 0.1], &p, &mut scratch, &mut one);
    assert!(r.is_err(), "{r:?}");
}

const UNREAD: &str = "par a=1,b=0\ninit x=0\nx'=-a*x+sqrt(b)\ndone\n";
const RECURSIVE: &str =
    "par k=1,j=2\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\ninit x=0\nx'=k*sum(x)+j*x\ndone\n";

/// What a request for the columns `cols` gave: the bits, or the kind of the error.
fn outcome(
    m: &mut dyn ModelEval,
    cols: &[usize],
    x: &[f64],
    p: &[f64],
) -> Result<Vec<u64>, String> {
    let mut out = vec![0.0; m.n() * cols.len()];
    let mut scratch = Vec::new();
    match m.eval_jac_p_cols(cols, x, p, &mut scratch, &mut out) {
        Ok(()) => Ok(bits(&out)),
        Err(e) => Err(format!("{:?}", std::mem::discriminant(&e))),
    }
}

/// The JIT and the interpreter answer every request for columns alike: the same bits, or
/// an error of the same kind.
fn agree(src: &str, x: &[f64], p: &[f64], sets: &[&[usize]]) {
    let mut jit = from_text_with(src, Evaluator::Jit);
    let mut fb = from_text_with(src, Evaluator::Fallback);
    for &cols in sets {
        let a = outcome(&mut *jit, cols, x, p);
        let b = outcome(&mut *fb, cols, x, p);
        assert_eq!(a, b, "columns {cols:?} at {x:?}");
    }
}

#[test]
fn the_interpreter_does_not_see_a_column_that_is_not_read() {
    let mut fb = from_text_with(UNREAD, Evaluator::Fallback);
    let p = [1.0, 0.0, 0.0];
    let mut scratch = Vec::new();
    let mut col = [0.0];
    fb.eval_jac_p_cols(&[0], &[0.5], &p, &mut scratch, &mut col)
        .expect("the finite column");
    assert_eq!(col[0].to_bits(), (-0.5f64).to_bits());
    let bad = fb.eval_jac_p_cols(&[1], &[0.5], &p, &mut scratch, &mut col);
    assert!(matches!(bad, Err(EngineError::NotFinite(_))), "{bad:?}");
    let mut both = [0.0; 2];
    let bad = fb.eval_jac_p_cols(&[0, 1], &[0.5], &p, &mut scratch, &mut both);
    assert!(matches!(bad, Err(EngineError::NotFinite(_))), "{bad:?}");
}

#[test]
fn the_jit_and_the_interpreter_agree_on_a_column_that_is_not_read() {
    let sets: [&[usize]; 5] = [&[0], &[1], &[0, 1], &[1, 0], &[]];
    agree(UNREAD, &[0.5], &[1.0, 0.0, 0.0], &sets);
    // The same model with b away from the singularity: every set is a result.
    agree(UNREAD, &[0.5], &[1.0, 2.0, 0.0], &sets);
}

#[test]
fn the_jit_and_the_interpreter_agree_on_a_recursive_model() {
    let p = [1.0, 2.0, 0.0];
    let sets: [&[usize]; 4] = [&[0], &[1], &[0, 1], &[1, 0]];
    // Within the cap, then far over it, where only the column of j makes no call.
    agree(RECURSIVE, &[4.0], &p, &sets);
    agree(RECURSIVE, &[1_000_000.0], &p, &sets);
    let mut fb = from_text_with(RECURSIVE, Evaluator::Fallback);
    let mut scratch = Vec::new();
    let mut one = [0.0];
    fb.eval_jac_p_cols(&[1], &[1_000_000.0], &p, &mut scratch, &mut one)
        .expect("the column of j makes no call");
    assert_eq!(one[0].to_bits(), 1_000_000.0f64.to_bits());
    let r = fb.eval_jac_p_cols(&[0], &[1_000_000.0], &p, &mut scratch, &mut one);
    assert!(r.is_err(), "{r:?}");
}

#[test]
fn the_jit_and_the_interpreter_agree_on_morris_lecar_sets() {
    let (m, i) = load("morris_lecar");
    let mut jit = build(&m, &i, Evaluator::Jit).unwrap();
    let mut fb = build(&m, &i, Evaluator::Fallback).unwrap();
    let mut p = ML_P.to_vec();
    p.push(0.0);
    let sets: [&[usize]; 4] = [&[0], &[3, 1], &[12, 0, 5], &[2, 2]];
    for x in [[-20.0, 0.1], [10.5, 0.4]] {
        for cols in sets {
            // The interpreter and the JIT may differ in the last bit of a function such as
            // tanh, so each is compared with its own whole entry, and the two with each other
            // to a few ulps.
            let mut got = Vec::new();
            for m in [&mut *jit, &mut *fb] {
                let mut all = vec![0.0; m.n() * m.n_p()];
                m.eval(&EntryKind::JacP, &x, &p, &[], &mut all).unwrap();
                let n = m.n();
                let mut out = vec![0.0; n * cols.len()];
                m.eval_jac_p_cols(cols, &x, &p, &mut Vec::new(), &mut out)
                    .unwrap();
                for (k, &c) in cols.iter().enumerate() {
                    assert_eq!(
                        bits(&out[k * n..(k + 1) * n]),
                        bits(&all[c * n..(c + 1) * n])
                    );
                }
                got.push(out);
            }
            for (a, b) in got[0].iter().zip(&got[1]) {
                assert!((a - b).abs() <= 1e-12 * (1.0 + a.abs()), "{a} {b}");
            }
        }
    }
}

#[test]
fn a_request_with_a_wrong_length_is_an_error_for_both() {
    for which in [Evaluator::Jit, Evaluator::Fallback] {
        let mut m = from_text_with(UNREAD, which);
        let mut scratch = Vec::new();
        let mut out = [0.0; 3];
        let r = m.eval_jac_p_cols(&[0], &[0.5], &[1.0, 2.0, 0.0], &mut scratch, &mut out);
        assert!(r.is_err(), "{r:?}");
        let mut out = [0.0; 1];
        let r = m.eval_jac_p_cols(&[2], &[0.5], &[1.0, 2.0, 0.0], &mut scratch, &mut out);
        assert!(r.is_err(), "{r:?}");
    }
}
