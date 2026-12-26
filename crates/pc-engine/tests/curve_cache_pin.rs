//! Bit pin for the equilibrium LP and Hopf curves.
//!
//! `residual` and `jacobian` of both curve problems work from the same state Jacobian and the
//! same bordered LU at one x. These tests hash every `f64` of the branches that the curve code
//! produces (points, tangents, eigenvalues, tests, specials with their coefficients) and
//! compare with values taken before the two methods shared that work. The hash covers raw bits,
//! so a change in the last digit of any value fails. Like `hopf_curve_pin.rs`, the comparison
//! of the hash is skipped when `CI` is set; the point and special counts are still compared.
//!
//! The `#[ignore]` test at the end times the two curves at n = 102 and n = 101.

mod common;

use common::{load, load_in};
use pc_engine::{
    Branch, CurveSetup, EpSetup, Evaluator, ModelEval, Options, Point, SpecialPoint, build,
    continue_ep, continue_hopf_curve, continue_lp_curve,
};
use std::sync::atomic::AtomicBool;

struct Digest(u64);

impl Digest {
    fn new() -> Self {
        Digest(0xcbf2_9ce4_8422_2325)
    }
    fn byte(&mut self, b: u8) {
        self.0 ^= u64::from(b);
        self.0 = self.0.wrapping_mul(0x0000_0100_0000_01b3);
    }
    fn word(&mut self, v: u64) {
        for b in v.to_le_bytes() {
            self.byte(b);
        }
    }
    fn f(&mut self, v: f64) {
        self.word(v.to_bits());
    }
    fn fs(&mut self, v: &[f64]) {
        self.word(v.len() as u64);
        for x in v {
            self.f(*x);
        }
    }
    fn text(&mut self, s: &str) {
        self.word(s.len() as u64);
        for b in s.bytes() {
            self.byte(b);
        }
    }
    fn opt(&mut self, v: Option<f64>) {
        match v {
            Some(x) => {
                self.byte(1);
                self.f(x);
            }
            None => self.byte(0),
        }
    }
    fn point(&mut self, p: &Point) {
        self.fs(&p.u);
        self.f(p.alpha);
        self.fs(&p.tangent);
        self.word(p.eigenvalues.len() as u64);
        for (re, im) in &p.eigenvalues {
            self.f(*re);
            self.f(*im);
        }
        self.fs(&p.tests);
        self.fs(&p.codim2);
        self.f(p.h);
        self.word(p.newton_iters as u64);
        self.fs(&p.mesh);
    }
    fn special(&mut self, s: &SpecialPoint) {
        self.text(&s.label);
        self.word(s.index as u64);
        self.point(&s.point);
        self.opt(s.extras.coefficient);
        self.opt(s.extras.coefficient2);
        self.opt(s.extras.omega);
        match &s.extras.normalization {
            Some(n) => {
                self.byte(1);
                self.text(n);
            }
            None => self.byte(0),
        }
        self.word(s.extras.values.len() as u64);
        for (name, v) in &s.extras.values {
            self.text(name);
            self.f(*v);
        }
        self.byte(u8::from(s.extras.refined));
    }
}

fn summary(br: &Branch) -> (usize, usize, u64) {
    let mut d = Digest::new();
    d.word(br.points.len() as u64);
    for p in &br.points {
        d.point(p);
    }
    d.word(br.specials.len() as u64);
    for s in &br.specials {
        d.special(s);
    }
    d.text(&format!("{:?}", br.stop));
    d.word(br.warnings.len() as u64);
    for w in &br.warnings {
        d.text(w);
    }
    (br.points.len(), br.specials.len(), d.0)
}

fn check(name: &str, got: (usize, usize, u64), want: (usize, usize, u64)) {
    eprintln!("{name}: {got:?}");
    assert_eq!(
        (got.0, got.1),
        (want.0, want.1),
        "{name}: (points, specials) is {:?}, the golden is {:?}",
        (got.0, got.1),
        (want.0, want.1)
    );
    if std::env::var_os("CI").is_some() {
        return;
    }
    assert_eq!(
        got, want,
        "{name}: (points, specials, hash) is {got:#x?}, the golden is {want:#x?}"
    );
}

fn model_of(name: &str) -> Box<dyn ModelEval> {
    // The padded models live in tests/models-pad so that the pc-ensemble baselines,
    // which list every model in tests/models, do not change.
    let (model, info) = if name.ends_with("_pad") {
        load_in("tests/models-pad", name)
    } else {
        load(name)
    };
    build(&model, &info, Evaluator::Jit).unwrap()
}

fn specials<'a>(sp: &'a [SpecialPoint], label: &str) -> Vec<&'a SpecialPoint> {
    sp.iter().filter(|s| s.label == label).collect()
}

/// The LP curve from the first fold of the equilibrium branch in parameter 0, with parameter 1
/// held at `b2` on the branch.
fn lp_curve(name: &str, p: Vec<f64>, u0: Vec<f64>, ep_bounds: (f64, f64), opts: Options) -> Branch {
    let mut m = model_of(name);
    let cancel = AtomicBool::new(false);
    let ep_opts = Options {
        bounds: ep_bounds,
        ..Options::default()
    };
    let ep = continue_ep(
        &mut *m,
        &EpSetup::new(0, p.clone(), u0),
        &ep_opts,
        &cancel,
        &mut |_| {},
    )
    .unwrap();
    let lp = specials(&ep.specials, "LP");
    assert!(!lp.is_empty(), "no LP on the equilibrium branch");
    let mut q = p;
    q[0] = lp[0].point.alpha;
    let setup = CurveSetup::new([0, 1], q, lp[0].point.u.clone());
    continue_lp_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

fn cusp_curve() -> Branch {
    let opts = Options {
        bounds: (-0.5, 1.5),
        ..Options::default()
    };
    lp_curve("cusp", vec![0.0, 1.0], vec![-1.0], (-1.0, 1.0), opts)
}

fn bt_curve() -> Branch {
    let opts = Options {
        direction: -1.0,
        bounds: (-0.5, 1.0),
        ..Options::default()
    };
    lp_curve(
        "bt",
        vec![-1.0, 0.5, 1.0],
        vec![-1.0, 0.0],
        (-1.0, 1.0),
        opts,
    )
}

fn zh_curve() -> Branch {
    // zh.ode with its defaults: the fold of the branch in b1 at b2 = 0.5 starting at x = -1.
    let (bb, k) = (1.5, 0.3);
    let b1 = -(bb - k);
    let mut p = vec![b1, 0.5];
    p.extend_from_slice(&[1.5, 0.8, 0.3, 0.6, 2.0, 1.0, 0.4, 0.5, -0.3, -0.4, 0.7]);
    let opts = Options {
        direction: -1.0,
        bounds: (-0.5, 1.0),
        ..Options::default()
    };
    lp_curve("zh", p, vec![-1.0, 0.0, 0.0], (-2.0, 1.0), opts)
}

fn cusp_pad_curve() -> Branch {
    let opts = Options {
        bounds: (-0.5, 1.5),
        ..Options::default()
    };
    lp_curve(
        "cusp_pad",
        vec![0.0, 1.0],
        pad_state(-1.0, 100),
        (-1.0, 1.0),
        opts,
    )
}

fn pad_state(x: f64, pad: usize) -> Vec<f64> {
    let mut u = vec![x];
    u.extend((1..=pad).map(|i| 0.01 * x / (1.0 + i as f64 / 50.0)));
    u
}

fn brusselator_pad_curve() -> Branch {
    let mut m = model_of("brusselator_pad");
    let cancel = AtomicBool::new(false);
    let a0 = 1.0;
    let b0 = 1.2;
    let (x0, y0) = (a0, b0 / a0);
    let mut u0 = vec![x0, y0];
    u0.extend((1..=100).map(|i| (0.01 * x0 + 0.002 * y0) / (1.0 + i as f64 / 50.0)));
    let ep_opts = Options {
        bounds: (0.5, 4.0),
        ..Options::default()
    };
    let ep = continue_ep(
        &mut *m,
        &EpSetup::new(1, vec![a0, b0], u0),
        &ep_opts,
        &cancel,
        &mut |_| {},
    )
    .unwrap();
    let h: Vec<_> = ep.specials.iter().filter(|s| s.label == "H").collect();
    assert_eq!(h.len(), 1);
    let setup = CurveSetup::new([0, 1], vec![a0, h[0].point.alpha], h[0].point.u.clone());
    let opts = Options {
        bounds: (1.5, 5.0),
        ..Options::default()
    };
    continue_hopf_curve(&mut *m, &setup, &opts, &cancel, &mut |_| {}).unwrap()
}

#[test]
fn the_cusp_lp_curve_is_unchanged_bit_for_bit() {
    check("cusp", summary(&cusp_curve()), CUSP);
}

#[test]
fn the_bt_lp_curve_is_unchanged_bit_for_bit() {
    check("bt", summary(&bt_curve()), BT);
}

#[test]
fn the_zh_lp_curve_is_unchanged_bit_for_bit() {
    check("zh", summary(&zh_curve()), ZH);
}

#[test]
fn the_padded_cusp_lp_curve_is_unchanged_bit_for_bit() {
    check("cusp_pad", summary(&cusp_pad_curve()), CUSP_PAD);
}

#[test]
fn the_padded_brusselator_hopf_curve_is_unchanged_bit_for_bit() {
    check(
        "brusselator_pad",
        summary(&brusselator_pad_curve()),
        BRUSSELATOR_PAD,
    );
}

/// `cargo test --release -p pc-engine --test curve_cache_pin -- --ignored --nocapture`
#[test]
#[ignore]
fn time_the_padded_curves() {
    for round in 0..5 {
        let t = std::time::Instant::now();
        let h = brusselator_pad_curve();
        let th = t.elapsed();
        let t = std::time::Instant::now();
        let l = cusp_pad_curve();
        let tl = t.elapsed();
        eprintln!(
            "round {round}: hopf {:?} ({} points), lp {:?} ({} points)",
            th,
            h.points.len(),
            tl,
            l.points.len()
        );
    }
}

// Golden values: (points, specials, hash), taken at 9e74bcc.
const CUSP: (usize, usize, u64) = (39, 1, 6_268_522_847_272_185_285);
const BT: (usize, usize, u64) = (17, 1, 12_075_241_663_652_908_511);
const ZH: (usize, usize, u64) = (17, 1, 15_969_589_651_305_900_130);
const CUSP_PAD: (usize, usize, u64) = (39, 1, 11_160_087_576_520_787_870);
const BRUSSELATOR_PAD: (usize, usize, u64) = (52, 0, 3_981_513_584_997_920_782);
