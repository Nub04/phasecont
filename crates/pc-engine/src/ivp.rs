//! Initial value problems x' = f(t, x), integrated with Dormand-Prince 5(4).
//!
//! The method is the embedded pair of Dormand and Prince (1980) with the first-same-as-last
//! property. The error norm, the step size controller (with the stabilizing exponent
//! beta = 0.04) and the starting step follow Hairer, Norsett and Wanner, Solving Ordinary
//! Differential Equations I, sections II.4 and II.5, as in their `dopri5` code. The tableau
//! is checked by the order tests below, not only by the row sums.
//!
//! A run goes forward or backward from `t0` and lands exactly on `t1`. Time reaches the
//! model as the last entry of `p`, so models that read `t` work (see
//! [`crate::build_allowing_t`]). The branch holds one [`Point`] per accepted step plus the
//! start, with `alpha` the time, `u` the state and `h` the signed step that reached it.

use crate::branch::{Branch, Point, StopReason};
use crate::error::EngineError;
use crate::model::{ModelEval, aux_row};
use crate::palc::classify;
use crate::rows::NO_ROW_MEMORY;
use pc_ir::EntryKind;
use std::sync::atomic::{AtomicBool, Ordering};

/// Settings of an initial value run.
#[derive(Clone, Debug, PartialEq)]
pub struct IvpOptions {
    /// Relative tolerance of the local error estimate.
    pub rtol: f64,
    /// Absolute tolerance of the local error estimate.
    pub atol: f64,
    /// Accepted steps before the run stops with `MaxSteps`.
    pub max_steps: usize,
    /// Largest step length. Infinite means no cap.
    pub hmax: f64,
}

impl Default for IvpOptions {
    fn default() -> Self {
        IvpOptions {
            rtol: 1e-8,
            atol: 1e-10,
            max_steps: 100_000,
            hmax: f64::INFINITY,
        }
    }
}

/// The data of an initial value problem.
#[derive(Clone, Debug, PartialEq)]
pub struct IvpSetup {
    /// The state at `t0`.
    pub x0: Vec<f64>,
    /// The parameters, `n_p` values. Time is added by the integrator.
    pub params: Vec<f64>,
    pub t0: f64,
    /// The end time. A value below `t0` integrates backward.
    pub t1: f64,
    /// Number of aux values to append to the state in `Point::u` of every row, evaluated at
    /// the row's time and state. 0 adds none and leaves the points as they were.
    pub n_aux: usize,
}

/// Nodes c2 to c7 of the pair.
const C: [f64; 6] = [1.0 / 5.0, 3.0 / 10.0, 4.0 / 5.0, 8.0 / 9.0, 1.0, 1.0];

/// Rows a21 to a76. The last row is the fifth order solution, which makes the pair FSAL.
const A: [[f64; 6]; 6] = [
    [1.0 / 5.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    [3.0 / 40.0, 9.0 / 40.0, 0.0, 0.0, 0.0, 0.0],
    [44.0 / 45.0, -56.0 / 15.0, 32.0 / 9.0, 0.0, 0.0, 0.0],
    [
        19372.0 / 6561.0,
        -25360.0 / 2187.0,
        64448.0 / 6561.0,
        -212.0 / 729.0,
        0.0,
        0.0,
    ],
    [
        9017.0 / 3168.0,
        -355.0 / 33.0,
        46732.0 / 5247.0,
        49.0 / 176.0,
        -5103.0 / 18656.0,
        0.0,
    ],
    [
        35.0 / 384.0,
        0.0,
        500.0 / 1113.0,
        125.0 / 192.0,
        -2187.0 / 6784.0,
        11.0 / 84.0,
    ],
];

/// e_i = b_i - bhat_i for the seven stages: the error estimate is h sum e_i k_i.
const E: [f64; 7] = [
    71.0 / 57600.0,
    0.0,
    -71.0 / 16695.0,
    71.0 / 1920.0,
    -17253.0 / 339200.0,
    22.0 / 525.0,
    -1.0 / 40.0,
];

/// Controller constants of `dopri5`: safety factor, the step may shrink by at most FAC1 and
/// grow by at most FAC2 in one step, and the exponent of the previous error.
const SAFE: f64 = 0.9;
const FAC1: f64 = 0.2;
const FAC2: f64 = 10.0;
const BETA: f64 = 0.04;
/// Unit roundoff the step-too-small test uses, as in `dopri5`.
const UROUND: f64 = 2.3e-16;

// The powers of the starting step and the step control. `hostmath::powf` is the platform
// `pow` on Linux and macOS and the port of glibc's `pow` on x86_64-pc-windows-gnu, where
// MinGW-w64's `pow` runs on the x87 unit and took 68 ns per call against 5 ns for the port
// (2026-11-27, one core).
fn ctl_pow(x: f64, y: f64) -> f64 {
    pc_ir::hostmath::powf(x, y)
}

/// The right-hand side as a closure over time, state and output.
type Rhs<'a> = dyn FnMut(f64, &[f64], &mut [f64]) -> Result<(), EngineError> + 'a;

/// One Dormand-Prince step from (t, y) with the stage `k[0] = f(t, y)` given. Fills
/// `k[1..7]`, `y1` (the fifth order solution) and returns the scaled error norm. `t_end` is
/// the time to use for the stages at c = 1.
fn step(
    f: &mut Rhs,
    (t, y, h, t_end): (f64, &[f64], f64, f64),
    k: &mut [Vec<f64>; 7],
    ytmp: &mut [f64],
    y1: &mut [f64],
    (rtol, atol): (f64, f64),
) -> Result<f64, EngineError> {
    let n = y.len();
    for s in 1..=5 {
        for i in 0..n {
            let mut acc = 0.0;
            for j in 0..s {
                acc += A[s - 1][j] * k[j][i];
            }
            ytmp[i] = y[i] + h * acc;
        }
        let ts = if C[s - 1] == 1.0 {
            t_end
        } else {
            t + C[s - 1] * h
        };
        f(ts, ytmp, &mut k[s])?;
    }
    for i in 0..n {
        let mut acc = 0.0;
        for j in 0..6 {
            acc += A[5][j] * k[j][i];
        }
        y1[i] = y[i] + h * acc;
    }
    f(t_end, y1, &mut k[6])?;
    let mut sum = 0.0;
    for i in 0..n {
        let mut e = 0.0;
        for (j, ej) in E.iter().enumerate() {
            e += ej * k[j][i];
        }
        let sk = atol + rtol * y[i].abs().max(y1[i].abs());
        let r = h * e / sk;
        sum += r * r;
    }
    Ok((sum / n as f64).sqrt())
}

/// The Euclidean norm of `term(0..n)` with every term divided by the largest one, for a sum
/// of squares that overflows. An infinite term gives infinity.
fn scaled_norm(n: usize, term: impl Fn(usize) -> f64) -> f64 {
    let m = (0..n).fold(0.0, |m: f64, i| m.max(term(i).abs()));
    if !m.is_finite() {
        return m;
    }
    let sum = (0..n).fold(0.0, |sum, i| {
        let w = term(i) / m;
        sum + w * w
    });
    m * sum.sqrt()
}

/// The starting step of `dopri5` (`HINIT`), signed with the direction `posneg`. A probe that
/// gives NaN or infinity is a trial evaluation like a stage of a step: it is repeated, first
/// with the step cut to end at `tend` when it reaches past it, then a fifth as long each time
/// until the step is too small. The repeats read `cancel`.
fn initial_step(
    f: &mut Rhs,
    (t, y, f0): (f64, &[f64], &[f64]),
    (rtol, atol, hmax): (f64, f64, f64),
    (posneg, tend): (f64, f64),
    cancel: &AtomicBool,
) -> Result<f64, EngineError> {
    let n = y.len();
    let sk: Vec<f64> = y.iter().map(|v| atol + rtol * v.abs()).collect();
    let dnf: f64 = (0..n).map(|i| (f0[i] / sk[i]).powi(2)).sum();
    let dny: f64 = (0..n).map(|i| (y[i] / sk[i]).powi(2)).sum();
    // A norm whose sum of squares overflows is taken again with `scaled_norm`, as in the
    // ensemble; every other norm keeps its bits.
    let big = dnf == f64::INFINITY;
    let root_dnf = if big {
        scaled_norm(n, |i| f0[i] / sk[i])
    } else {
        dnf.sqrt()
    };
    let h = if dnf <= 1e-10 || dny <= 1e-10 {
        1e-6
    } else if big {
        let root_dny = if dny == f64::INFINITY {
            scaled_norm(n, |i| y[i] / sk[i])
        } else {
            dny.sqrt()
        };
        root_dny / root_dnf * 0.01
    } else {
        (dny / dnf).sqrt() * 0.01
    };
    let mut h = posneg * h.min(hmax);
    let mut y1: Vec<f64> = (0..n).map(|i| y[i] + h * f0[i]).collect();
    let mut f1 = vec![0.0; n];
    let mut at = t + h;
    while let Err(e) = f(at, &y1, &mut f1) {
        if !matches!(e, EngineError::NotFinite(_)) {
            return Err(e);
        }
        if cancel.load(Ordering::Relaxed) {
            return Err(EngineError::Cancelled);
        }
        // The model may be undefined past the end of the run.
        (h, at) = if h.abs() > (tend - t).abs() {
            (tend - t, tend)
        } else {
            (h * FAC1, t + h * FAC1)
        };
        // Written as a positive test so that a NaN step size also ends the search. An
        // infinite step, from a span whose length overflows, never gets shorter.
        let step_ok = h.is_finite() && 0.1 * h.abs() > t.abs() * UROUND;
        if !step_ok {
            return Err(e);
        }
        for i in 0..n {
            y1[i] = y[i] + h * f0[i];
        }
    }
    let s2: f64 = (0..n).map(|i| ((f1[i] - f0[i]) / sk[i]).powi(2)).sum();
    let root_s2 = if s2 == f64::INFINITY {
        scaled_norm(n, |i| (f1[i] - f0[i]) / sk[i])
    } else {
        s2.sqrt()
    };
    let der2 = root_s2 / h.abs();
    let der12 = der2.abs().max(root_dnf);
    let h1 = if der12 <= 1e-15 {
        (1e-6_f64).max(h.abs() * 1e-3)
    } else {
        ctl_pow(0.01 / der12, 1.0 / 5.0)
    };
    Ok(posneg * (100.0 * h.abs()).min(h1).min(hmax))
}

fn check(setup: &IvpSetup, opts: &IvpOptions, n: usize, n_p: usize) -> Result<(), EngineError> {
    let bad = |m: String| Err(EngineError::BadProblem(m));
    if setup.x0.len() != n {
        return bad(format!(
            "x0 has {} values, the model has {n} states",
            setup.x0.len()
        ));
    }
    if setup.params.len() != n_p {
        return bad(format!(
            "params has {} values, the model has {n_p} parameters",
            setup.params.len()
        ));
    }
    if !setup.x0.iter().chain(&setup.params).all(|v| v.is_finite()) {
        return bad("x0 and params must be finite".into());
    }
    if !setup.t0.is_finite() || !setup.t1.is_finite() {
        return bad("tspan must be finite".into());
    }
    if setup.t0 == setup.t1 {
        return bad("tspan has equal ends".into());
    }
    if !(opts.rtol.is_finite() && opts.rtol > 0.0) {
        return bad(format!(
            "rtol must be positive and finite, got {}",
            opts.rtol
        ));
    }
    if !(opts.atol.is_finite() && opts.atol > 0.0) {
        return bad(format!(
            "atol must be positive and finite, got {}",
            opts.atol
        ));
    }
    if opts.hmax.is_nan() || opts.hmax <= 0.0 {
        return bad(format!("hmax must be positive, got {}", opts.hmax));
    }
    if opts.max_steps == 0 {
        return bad("max_steps must be at least 1".into());
    }
    Ok(())
}

/// The right-hand side at time `t`: the time goes into the last slot of `pbuf`.
fn rhs_at(
    model: &mut dyn ModelEval,
    pbuf: &mut [f64],
    (t, x): (f64, &[f64]),
    out: &mut [f64],
) -> Result<(), EngineError> {
    let n_p = pbuf.len() - 1;
    pbuf[n_p] = t;
    model.eval(&EntryKind::F, x, pbuf, &[], out)
}

/// Integrates x' = f(t, x) from `setup.t0` to `setup.t1`, calling `on_point` for the start
/// and for each accepted step. Returns the branch with the reason the run stopped.
///
/// With `setup.n_aux > 0` each point carries the aux values after the state in `u`. A
/// non-finite aux value is kept as computed and does not stop the run. Any other failure of
/// the aux entry ends the run with `StopReason::Error`, and the row it failed on is not
/// added.
///
/// Input errors and a cancel before the start are `Err`. A NaN or infinity at a stage of a
/// trial step rejects the step, which is repeated a fifth as long. After that a failure, such
/// as a NaN that no shorter step avoids, ends the run with `StopReason::Error` and keeps the
/// points found so far.
pub fn integrate(
    model: &mut dyn ModelEval,
    setup: &IvpSetup,
    opts: &IvpOptions,
    cancel: &AtomicBool,
    on_point: &mut dyn FnMut(&Point),
) -> Result<Branch, EngineError> {
    let mut points = Vec::new();
    let stop = integrate_rows(model, setup, opts, cancel, &mut |t, x, aux, h| {
        let p = row_point(t, x, aux, h);
        on_point(&p);
        points.push(p);
        true
    })?;
    Ok(Branch {
        points,
        specials: Vec::new(),
        stop,
        warnings: Vec::new(),
    })
}

/// The point of one row: `alpha` the time, `u` the state followed by the aux values.
/// The callback a row core calls once a row: `(alpha, x, aux, h)`, with `alpha` the time or
/// the iterate number and `h` the step that reached the row (0 at the start row). False when
/// the row could not be kept; the run then stops.
pub(crate) type OnRow<'a> = dyn FnMut(f64, &[f64], &[f64], f64) -> bool + 'a;

/// The stop of a run whose row could not be kept.
pub(crate) fn no_row_memory() -> StopReason {
    StopReason::Error(EngineError::BadProblem(NO_ROW_MEMORY.into()))
}

pub(crate) fn row_point(alpha: f64, x: &[f64], aux: &[f64], h: f64) -> Point {
    let mut u = Vec::with_capacity(x.len() + aux.len());
    u.extend_from_slice(x);
    u.extend_from_slice(aux);
    Point {
        u,
        alpha,
        tangent: Vec::new(),
        eigenvalues: Vec::new(),
        tests: [f64::NAN; 3],
        codim2: Vec::new(),
        h,
        newton_iters: 0,
        mesh: Vec::new(),
    }
}

/// [`integrate`] without the points: each row goes to `on_row` as (t, state, aux values,
/// signed step), and the result is the reason the run stopped. The rows and the stop reason
/// are those of [`integrate`], bit for bit.
pub(crate) fn integrate_rows(
    model: &mut dyn ModelEval,
    setup: &IvpSetup,
    opts: &IvpOptions,
    cancel: &AtomicBool,
    on_row: &mut OnRow<'_>,
) -> Result<StopReason, EngineError> {
    let (n, n_p) = (model.n(), model.n_p());
    check(setup, opts, n, n_p)?;
    if cancel.load(Ordering::Relaxed) {
        return Err(EngineError::Cancelled);
    }
    let mut pbuf = setup.params.clone();
    pbuf.push(setup.t0);
    let mut aux = vec![0.0; setup.n_aux];

    let mut x = setup.t0;
    let mut y = setup.x0.clone();
    if setup.n_aux > 0 {
        pbuf[n_p] = x;
        if let Err(e) = aux_row(model, &y, &pbuf, &mut aux) {
            return Ok(classify(e));
        }
    }
    if !on_row(x, &y, &aux, 0.0) {
        return Ok(no_row_memory());
    }
    let mut k: [Vec<f64>; 7] = std::array::from_fn(|_| vec![0.0; n]);
    let mut ytmp = vec![0.0; n];
    let mut y1 = vec![0.0; n];
    let xend = setup.t1;
    let posneg = (xend - x).signum();
    let tols = (opts.rtol, opts.atol);

    let mut h = match rhs_at(model, &mut pbuf, (x, &y), &mut k[0]).and_then(|()| {
        initial_step(
            &mut |t, xs, out| rhs_at(model, &mut pbuf, (t, xs), out),
            (x, &y, &k[0]),
            (opts.rtol, opts.atol, opts.hmax),
            (posneg, xend),
            cancel,
        )
    }) {
        Ok(h) => h,
        Err(e) => {
            return Ok(classify(e));
        }
    };

    let expo1 = 0.2 - BETA * 0.75;
    // facold^BETA, where facold is the error of the last accepted step floored at 1e-4. An
    // accepted step computes err^BETA once and the next step reuses it.
    let facold_min_pb = ctl_pow(1e-4, BETA);
    let mut facold_pb = facold_min_pb;
    let mut reject = false;
    // The NaN or infinity of a stage that rejected a trial step since the last accepted one.
    let mut pending = None;
    let mut last = false;
    let mut accepted = 0usize;
    let stop = loop {
        if cancel.load(Ordering::Relaxed) {
            break StopReason::Cancelled;
        }
        // Written as a positive test so that a NaN step size also stops the run.
        let step_ok = 0.1 * h.abs() > x.abs() * UROUND;
        if !step_ok {
            break pending.map_or(StopReason::StepTooSmall, StopReason::Error);
        }
        if (x + 1.01 * h - xend) * posneg > 0.0 {
            h = xend - x;
            // The length of the rest of the span overflows: no step covers it.
            if !h.is_finite() {
                break pending.map_or(StopReason::StepTooSmall, StopReason::Error);
            }
            last = true;
        }
        let t_end = if last { xend } else { x + h };
        let mut f = |t: f64, xs: &[f64], out: &mut [f64]| rhs_at(model, &mut pbuf, (t, xs), out);
        let err = match step(&mut f, (x, &y, h, t_end), &mut k, &mut ytmp, &mut y1, tols) {
            Ok(e) => e,
            // A stage of this trial step left the domain of the model: try a shorter one.
            Err(e @ EngineError::NotFinite(_)) => {
                pending = Some(e);
                h *= FAC1;
                reject = true;
                last = false;
                continue;
            }
            Err(e) => break classify(e),
        };
        if err <= 1.0 {
            // err^expo1 for this step and err^BETA for the next one.
            let (fac11, err_pb) = (ctl_pow(err, expo1), ctl_pow(err, BETA));
            let fac = (fac11 / facold_pb / SAFE).clamp(1.0 / FAC2, 1.0 / FAC1);
            let mut hnew = h / fac;
            // facold = max(err, 1e-4), kept as facold^BETA.
            facold_pb = if err >= 1e-4 { err_pb } else { facold_min_pb };
            debug_assert!(facold_pb.to_bits() == ctl_pow(err.max(1e-4), BETA).to_bits());
            accepted += 1;
            pending = None;
            x = if last { xend } else { x + h };
            std::mem::swap(&mut y, &mut y1);
            let (first, rest) = k.split_at_mut(1);
            first[0].copy_from_slice(&rest[5]);
            if setup.n_aux > 0 {
                pbuf[n_p] = x;
                if let Err(e) = aux_row(model, &y, &pbuf, &mut aux) {
                    break classify(e);
                }
            }
            if !on_row(x, &y, &aux, h) {
                break no_row_memory();
            }
            if last {
                break StopReason::End;
            }
            if accepted >= opts.max_steps {
                break StopReason::MaxSteps;
            }
            if hnew.abs() > opts.hmax {
                hnew = posneg * opts.hmax;
            }
            if reject {
                hnew = posneg * hnew.abs().min(h.abs());
            }
            reject = false;
            h = hnew;
        } else {
            // The clamp of an accepted step would give a NaN error a growth factor; shrink
            // instead.
            let fac11 = ctl_pow(err, expo1);
            h /= (1.0 / FAC1).min(fac11 / SAFE);
            reject = true;
            last = false;
        }
    };
    Ok(stop)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// y' = y cos t, y(0) = 1, with y = exp(sin t).
    fn rhs(t: f64, y: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        out[0] = y[0] * t.cos();
        Ok(())
    }

    /// Fixed-step run to `tend` in `steps` steps. With `embedded` the propagated value is
    /// the fourth order one, y1 - h sum e_i k_i, and k1 is evaluated afresh.
    fn fixed(steps: usize, tend: f64, embedded: bool) -> f64 {
        let h = tend / steps as f64;
        let mut y = vec![1.0];
        let mut k: [Vec<f64>; 7] = std::array::from_fn(|_| vec![0.0]);
        let (mut ytmp, mut y1) = (vec![0.0], vec![0.0]);
        let mut f = rhs;
        for s in 0..steps {
            let t = s as f64 * h;
            f(t, &y, &mut k[0]).unwrap();
            // A huge tolerance keeps the norm finite; only y1 and the k are used.
            step(
                &mut f,
                (t, &y, h, t + h),
                &mut k,
                &mut ytmp,
                &mut y1,
                (1.0, 1.0),
            )
            .unwrap();
            if embedded {
                let e: f64 = E.iter().zip(&k).map(|(ej, kj)| ej * kj[0]).sum();
                y[0] = y1[0] - h * e;
            } else {
                y[0] = y1[0];
            }
        }
        (y[0] - tend.sin().exp()).abs()
    }

    /// Observed orders log2(e(n) / e(2n)) over the step counts `ns`.
    fn orders(ns: &[usize], embedded: bool) -> Vec<f64> {
        let e: Vec<f64> = ns.iter().map(|&n| fixed(n, 2.0, embedded)).collect();
        e.windows(2).map(|w| (w[0] / w[1]).log2()).collect()
    }

    #[test]
    fn the_method_has_order_five() {
        // The orders approach 5 from above on this problem: 5.30, 5.19, ...
        let o = orders(&[8, 16, 32, 64], false);
        assert!(
            o.iter().all(|v| (v - 5.0).abs() < 0.4),
            "observed orders {o:?}"
        );
    }

    #[test]
    fn the_embedded_estimate_has_order_four() {
        // The fourth order solution has a large error constant, so the observed order
        // climbs slowly: 3.1, 3.6, 3.8, 3.9, 3.95. A wrong e_i would settle below 4.
        let o = orders(&[8, 16, 32, 64, 128, 256], true);
        assert!(
            o[0] > 3.0 && o.windows(2).all(|w| w[1] > w[0]),
            "observed orders {o:?}"
        );
        let last = *o.last().unwrap();
        assert!((last - 4.0).abs() < 0.1, "observed orders {o:?}");
    }

    #[test]
    fn the_tableau_is_consistent() {
        for (s, row) in A.iter().enumerate().take(5) {
            let sum: f64 = row.iter().sum();
            assert!((sum - C[s]).abs() < 1e-15, "row {s} sums to {sum}");
        }
        let b: f64 = A[5].iter().sum();
        assert!((b - 1.0).abs() < 1e-15);
        let e: f64 = E.iter().sum();
        assert!(e.abs() < 1e-15, "b and bhat both sum to one, e sums to {e}");
    }

    /// y' = 1.
    struct One;

    impl ModelEval for One {
        fn n(&self) -> usize {
            1
        }
        fn n_p(&self) -> usize {
            0
        }
        fn eval(
            &mut self,
            _kind: &EntryKind,
            _x: &[f64],
            _p: &[f64],
            _v: &[f64],
            out: &mut [f64],
        ) -> Result<(), EngineError> {
            out[0] = 1.0;
            Ok(())
        }
    }

    /// A row that cannot be kept ends an initial value run and an iteration with the memory
    /// error, after the rows that were kept.
    #[test]
    fn a_row_that_cannot_be_kept_ends_the_run() {
        let cancel = AtomicBool::new(false);
        for room in [0, 5] {
            let mut kept = 0;
            let mut on_row = |_: f64, _: &[f64], _: &[f64], _: f64| {
                let fits = kept < room;
                kept += usize::from(fits);
                fits
            };
            let setup = IvpSetup {
                x0: vec![0.0],
                params: Vec::new(),
                t0: 0.0,
                t1: 1e300,
                n_aux: 0,
            };
            let stop = integrate_rows(
                &mut One,
                &setup,
                &IvpOptions::default(),
                &cancel,
                &mut on_row,
            );
            assert_eq!(stop, Ok(no_row_memory()));
            assert_eq!(kept, room);
            let mut kept = 0;
            let mut on_row = |_: f64, _: &[f64], _: &[f64], _: f64| {
                let fits = kept < room;
                kept += usize::from(fits);
                fits
            };
            let setup = crate::iterate::IterSetup {
                x0: vec![0.0],
                params: Vec::new(),
                n0: 0,
                n1: 100,
                n_aux: 0,
            };
            let stop = crate::iterate::iterate_rows(&mut One, &setup, &cancel, &mut on_row);
            assert_eq!(stop, Ok(no_row_memory()));
            assert_eq!(kept, room);
        }
    }
}
