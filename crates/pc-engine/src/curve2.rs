//! Shared parts of the two-parameter curve problems (LP and Hopf curves): the model with
//! two free parameters, the curve setup and the start tangent.
//!
//! The unknown of a curve is `x = (u, a1, a2)`: the state, then the two free parameters.
//! The run machinery names the last entry `alpha` and the rest `u`, so on a curve
//! `Point.u` is `(state, a1)` and `Point.alpha` is `a2`, and `Options::bounds` applies to
//! `a2`.

use crate::branch::{Branch, Options, StopReason};
use crate::error::{EngineError, keep_call_limit};
use crate::model::ModelEval;
use crate::normal::At;
use crate::problem::Problem;
use pc_ir::{EntryKind, Slot};
use pc_linalg::{Lu, null_right, singular_values};

/// Relative size of the smallest singular value of the curve Jacobian below which the start
/// counts as singular for the curve.
const RANK_TOL: f64 = 1e-8;

/// Where a codim-1 curve starts: the two free parameters, the model parameters and the
/// state of a point on the curve.
#[derive(Clone, Debug)]
pub struct CurveSetup {
    /// Indices of the two continuation parameters among the model parameters. They must
    /// differ.
    pub free: [usize; 2],
    /// All `n_p` parameter values; the engine appends t = 0. The entries at `free` are the
    /// starting values of the two parameters.
    pub params: Vec<f64>,
    /// State of the starting point, which must lie on the curve (an LP point for the LP
    /// curve) to the residual tolerance of the run.
    pub u0: Vec<f64>,
}

impl CurveSetup {
    pub fn new(free: [usize; 2], params: Vec<f64>, u0: Vec<f64>) -> CurveSetup {
        CurveSetup { free, params, u0 }
    }

    /// The starting unknown `(u0, a1, a2)`.
    pub(crate) fn start(&self) -> Vec<f64> {
        let mut x = self.u0.clone();
        x.push(self.params[self.free[0]]);
        x.push(self.params[self.free[1]]);
        x
    }
}

/// A model with two free parameters.
pub(crate) struct Model2<'a> {
    model: &'a mut dyn ModelEval,
    pub(crate) n: usize,
    n_p: usize,
    free: [usize; 2],
    /// Parameter values with t = 0 appended; the entries at `free` follow x.
    p: Vec<f64>,
    /// The packed directions of the last directional entry. Every call rewrites it in full,
    /// so that nothing is left of an earlier one; it is kept to save its allocation.
    v: Vec<f64>,
    /// The kinds of [`Model2::a_z_q`], [`Model2::b`] and [`Model2::c`], built once: a kind
    /// holds its slots in a vector.
    azq_kind: EntryKind,
    b_kind: EntryKind,
    c_kind: EntryKind,
}

impl<'a> Model2<'a> {
    pub(crate) fn new(
        model: &'a mut dyn ModelEval,
        setup: &CurveSetup,
    ) -> Result<Model2<'a>, EngineError> {
        let (n, n_p) = (model.n(), model.n_p());
        if n == 0 {
            return Err(EngineError::BadProblem("the model has no variables".into()));
        }
        if setup.params.len() != n_p {
            return Err(EngineError::BadProblem(format!(
                "expected {n_p} parameters, got {}",
                setup.params.len()
            )));
        }
        if setup.free[0] == setup.free[1] || setup.free.iter().any(|&f| f >= n_p) {
            return Err(EngineError::BadProblem(
                "the two curve parameters must be different parameters of the model".into(),
            ));
        }
        if setup.u0.len() != n {
            return Err(EngineError::BadProblem(format!(
                "expected {n} state values, got {}",
                setup.u0.len()
            )));
        }
        let mut p = setup.params.clone();
        p.push(0.0);
        Ok(Model2 {
            model,
            n,
            n_p,
            free: setup.free,
            p,
            v: Vec::new(),
            azq_kind: EntryKind::Dir(vec![Slot::U, Slot::Full]),
            b_kind: EntryKind::Dir(vec![Slot::U; 2]),
            c_kind: EntryKind::Dir(vec![Slot::U; 3]),
        })
    }

    /// Sets the two parameters from `x = (u, a1, a2)`.
    pub(crate) fn set(&mut self, x: &[f64]) {
        self.set_pair(x[self.n], x[self.n + 1]);
    }

    /// Sets the two free parameters.
    pub(crate) fn set_pair(&mut self, a1: f64, a2: f64) {
        self.p[self.free[0]] = a1;
        self.p[self.free[1]] = a2;
    }

    /// The model at the state `u` with the current parameters, for the normal form code.
    pub(crate) fn at<'b>(&'b mut self, u: &'b [f64]) -> At<'b> {
        At::new(&mut *self.model, self.n, u, self.p.clone())
    }

    pub(crate) fn f(&mut self, u: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
        self.model.eval(&EntryKind::F, u, &self.p, &[], out)
    }

    /// `A = F_u`, n by n, column-major.
    pub(crate) fn jac_u(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let mut out = vec![0.0; self.n * self.n];
        self.model
            .eval(&EntryKind::JacU, u, &self.p, &[], &mut out)?;
        Ok(out)
    }

    /// `[F_a1 F_a2]`, n by 2, column-major.
    pub(crate) fn f_a(&mut self, u: &[f64]) -> Result<Vec<f64>, EngineError> {
        let n = self.n;
        let mut out = vec![0.0; 2 * n];
        let mut scratch = Vec::new();
        self.model
            .eval_jac_p_cols(&self.free, u, &self.p, &mut scratch, &mut out)?;
        Ok(out)
    }

    /// `A_z q` for z = coordinate `k` of x: the entry `Dir([U, Full])` with the directions q
    /// and the unit vector of that coordinate inside the `Full` slot (u, then all parameters).
    pub(crate) fn a_z_q(
        &mut self,
        u: &[f64],
        q: &[f64],
        k: usize,
    ) -> Result<Vec<f64>, EngineError> {
        let unit = if k < self.n {
            k
        } else {
            self.n + self.free[k - self.n]
        };
        self.v.clear();
        self.v.extend_from_slice(q);
        self.v.resize(q.len() + self.n + self.n_p, 0.0);
        self.v[q.len() + unit] = 1.0;
        let mut out = vec![0.0; self.n];
        self.model
            .eval(&self.azq_kind, u, &self.p, &self.v, &mut out)?;
        Ok(out)
    }

    /// Multilinear form `F_uu[a, b]` in the state directions.
    pub(crate) fn b(&mut self, u: &[f64], a: &[f64], b: &[f64]) -> Result<Vec<f64>, EngineError> {
        self.v.clear();
        self.v.extend_from_slice(a);
        self.v.extend_from_slice(b);
        let mut out = vec![0.0; self.n];
        self.model
            .eval(&self.b_kind, u, &self.p, &self.v, &mut out)?;
        Ok(out)
    }

    /// Multilinear form `F_uuu[a, b, c]` in the state directions.
    pub(crate) fn c(
        &mut self,
        u: &[f64],
        a: &[f64],
        b: &[f64],
        c: &[f64],
    ) -> Result<Vec<f64>, EngineError> {
        self.v.clear();
        self.v.extend_from_slice(a);
        self.v.extend_from_slice(b);
        self.v.extend_from_slice(c);
        let mut out = vec![0.0; self.n];
        self.model
            .eval(&self.c_kind, u, &self.p, &self.v, &mut out)?;
        Ok(out)
    }
}

/// Euclidean norm.
pub(crate) fn norm(v: &[f64]) -> f64 {
    v.iter().map(|a| a * a).sum::<f64>().sqrt()
}

/// The state Jacobian and the bordered LU of a curve problem at one x, kept from `residual`
/// for the `jacobian` call at the same x. The key is the bit pattern of x, so a cache hit
/// returns exactly the values a recomputation would give. The LU depends on the borders, so
/// the problem drops the cache whenever it replaces them.
pub(crate) struct BorderedCache {
    at: Vec<f64>,
    pub(crate) a: Vec<f64>,
    pub(crate) lu: Lu,
}

impl BorderedCache {
    pub(crate) fn new(x: &[f64], a: Vec<f64>, lu: Lu) -> Self {
        BorderedCache {
            at: x.to_vec(),
            a,
            lu,
        }
    }

    /// Whether the cache was built at exactly this x.
    pub(crate) fn is_at(&self, x: &[f64]) -> bool {
        self.at.len() == x.len()
            && self
                .at
                .iter()
                .zip(x)
                .all(|(a, b)| a.to_bits() == b.to_bits())
    }
}

pub(crate) fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

/// First tangent at the start `x` of a curve: the unit null vector of the `(dim-1)` by `dim`
/// Jacobian, with the sign chosen so that its first component of size above `RANK_TOL` is
/// positive. `Options::direction` -1 reverses it in `run_branch`.
///
/// The columns have the units of the unknowns, so their norms can differ by many orders of
/// magnitude (a delay time of 1e3 beside a rate of 1e-3). The rank test and the null vector
/// use the columns divided by their norms, and the vector is scaled back, so the units of
/// the unknowns do not decide whether a start is regular.
pub(crate) fn start_tangent(p: &mut dyn Problem, x: &[f64]) -> Result<Vec<f64>, EngineError> {
    let m = p.dim() - 1;
    pc_linalg::room(m, m + 1)?;
    let mut jac = vec![0.0; m * (m + 1)];
    p.jacobian(x, &mut jac)?;
    null_tangent(jac, m)
}

/// The power of two with the exponent of `v`, for a normal `v > 0`; else 1.
fn power_of_two(v: f64) -> f64 {
    if v.is_normal() && v > 0.0 {
        f64::from_bits(v.to_bits() & (0x7ff << 52))
    } else {
        1.0
    }
}

/// The part of every unknown that one step of `moves_of_entries` moves it by: `2^-40`.
const NUDGE: f64 = 1.0 / (1u64 << 40) as f64;

/// The steps of the ten moves to one side. They grow, so that the rounding of the terms that
/// cancel in an equation does not come out the same in all of them.
const STEPS: [f64; 10] = [1.0, 3.0, 7.0, 13.0, 29.0, 61.0, 127.0, 251.0, 509.0, 1021.0];

/// An entry of a matrix that keeps its value over the moves to one side, and one that does
/// not. An entry that is 0 in every move is neither.
const KEPT: u8 = 1;
const LOST: u8 = 2;

/// What each entry of the matrix `eval` does over ten moves of the unknowns `x`, every one
/// by `STEPS` parts in `2^40` to the side of `nudge`: `LOST` where its values differ by
/// more than a quarter of the largest of them, else `KEPT`. `None` where `eval` has no value;
/// a recursion cap error stays an error (SPEC 8af-5).
fn moves_of_entries(
    x: &[f64],
    nudge: f64,
    mut eval: impl FnMut(&[f64]) -> Result<Option<Vec<f64>>, EngineError>,
) -> Result<Option<Vec<u8>>, EngineError> {
    let mut at = x.to_vec();
    let mut moved = |step: f64| {
        at.iter_mut()
            .zip(x)
            .for_each(|(at, x)| *at = x * (1.0 + step * nudge));
        keep_call_limit(eval(&at), |_| None)
    };
    let Some(first) = moved(STEPS[0])? else {
        return Ok(None);
    };
    // The largest difference from the first move and the largest value of each entry.
    let mut seen: Vec<(f64, f64)> = first.iter().map(|v| (0.0, v.abs())).collect();
    for &step in &STEPS[1..] {
        let Some(next) = moved(step)? else {
            return Ok(None);
        };
        for ((seen, v), first) in seen.iter_mut().zip(&next).zip(&first) {
            *seen = (seen.0.max((v - first).abs()), seen.1.max(v.abs()));
        }
    }
    Ok(Some(
        seen.iter()
            .map(|&(spread, size)| {
                if size == 0.0 {
                    0
                } else if spread > 0.25 * size {
                    LOST
                } else {
                    KEPT
                }
            })
            .collect(),
    ))
}

/// Whether one of the `n` state equations of the curve at `x` is nothing but rounding. An
/// equation that is zero in exact arithmetic leaves derivatives that are the rounding of the
/// terms that cancel in it, and those can stand above `RANK_TOL` however small they are
/// beside the terms. The terms are not seen in the derivatives, so the unknowns are moved a
/// little: derivatives that are more than rounding keep their value, rounding does not. A
/// row is noise where, among the moves up and also among the moves down, an entry of it in
/// the curve Jacobian loses its value and none keeps one. A single derivative that keeps its
/// value makes the row an equation, so one that is small because it nearly vanishes at the
/// start takes nothing from it, and neither does a kink of the model at the start, which
/// gives one value on each side.
fn state_row_of_noise(p: &mut dyn Problem, x: &[f64], n: usize) -> Result<bool, EngineError> {
    // First the state Jacobian, which is cheap. Its diagonal is left out of what keeps its
    // value, since the curve Jacobian of a map has that of `A - I`.
    let mut rows: Vec<usize> = (0..n).collect();
    for nudge in [NUDGE, -NUDGE] {
        let Some(flags) = moves_of_entries(x, nudge, |x| p.state_jacobian(x))? else {
            return Ok(false);
        };
        rows.retain(|&i| {
            let row = (0..n).fold(0, |row, j| {
                let flag = flags[i + n * j];
                row | if i == j { flag & LOST } else { flag }
            });
            row == LOST
        });
        if rows.is_empty() {
            return Ok(false);
        }
    }
    // Then the rows that are left, in the curve Jacobian with its parameter columns.
    let m = p.dim() - 1;
    for nudge in [NUDGE, -NUDGE] {
        let curve = |x: &[f64]| {
            let mut jac = vec![0.0; m * (m + 1)];
            p.jacobian(x, &mut jac).map(|()| Some(jac))
        };
        let Some(flags) = moves_of_entries(x, nudge, curve)? else {
            return Ok(false);
        };
        rows.retain(|&i| (0..=m).fold(0, |row, j| row | flags[i + m * j]) == LOST);
        if rows.is_empty() {
            return Ok(false);
        }
    }
    Ok(true)
}

/// `start_tangent`, and for a start that it refuses, once more with every equation divided
/// by the size of its terms (SPEC section 6, "Start tangent in any units"). The equations
/// of a curve have different units: with states and time in large units their rows differ
/// by more than `RANK_TOL` however regular the curve is. A start that `start_tangent`
/// takes keeps every bit of its tangent.
///
/// The first `n` equations are those of the state. Their size is that of the row itself,
/// with each entry times the size of its unknown, and at least `rate` times the size of
/// its states (its own, and at least that of the smallest state that enters it), where
/// `rate` is the rate of the curve (the frequency on a Hopf curve, 1 for a map): a state
/// equation that is zero in exact arithmetic leaves rounding noise in its derivatives, and
/// noise divided by itself would count as an equation. The remaining equations
/// come out of the bordered system, and a row of them can be rounding noise where it
/// vanishes identically. Their size is that of the matrix of the bordered system,
/// `bordered_size` of the state Jacobian `A`, so noise stays small and such a start stays
/// refused.
///
/// A curve with a pair of critical eigenvalues has two border vectors, the singular vectors
/// of two singular values that are zero to rounding, so which comes first is an accident.
/// Both choices have the same zeros, but with states in very different units one of them can
/// give two equations that are dependent to rounding. A start that is refused with the one
/// is tried with the other.
pub(crate) fn start_tangent_in_any_units(
    p: &mut dyn Problem,
    x: &[f64],
    n: usize,
    rate: f64,
    bordered_size: &dyn Fn(&[f64]) -> f64,
) -> Result<(Vec<f64>, bool), EngineError> {
    match start_tangent_with_basis(p, x, n, rate, bordered_size) {
        Err(refused @ EngineError::BadProblem(_)) if p.swap_start_basis() => {
            // A second failure says nothing new about the start.
            start_tangent_with_basis(p, x, n, rate, bordered_size).map_err(|e| match e {
                EngineError::BadProblem(_) => refused,
                e => e,
            })
        }
        done => done,
    }
}

/// Exchanges the first half of `v`, a matrix of two columns, with the second.
pub(crate) fn swap_halves(v: &mut [f64]) -> bool {
    let (first, second) = v.split_at_mut(v.len() / 2);
    first.swap_with_slice(second);
    true
}

/// `start_tangent_in_any_units` with the border vectors as they are.
fn start_tangent_with_basis(
    p: &mut dyn Problem,
    x: &[f64],
    n: usize,
    rate: f64,
    bordered_size: &dyn Fn(&[f64]) -> f64,
) -> Result<(Vec<f64>, bool), EngineError> {
    let (tangent, any_units) = match start_tangent(p, x) {
        Ok(t) => (t, false),
        Err(refused @ EngineError::BadProblem(_)) => {
            let mut again = || -> Result<Vec<f64>, EngineError> {
                let m = p.dim() - 1;
                let Some(a) = p.state_jacobian(x)? else {
                    return start_tangent(p, x);
                };
                let mut jac = vec![0.0; m * (m + 1)];
                p.jacobian(x, &mut jac)?;
                let rows = row_sizes(&jac, x, n, rate, bordered_size(&a));
                for (i, row) in rows.iter().enumerate() {
                    jac[i..].iter_mut().step_by(m).for_each(|v| *v /= row);
                }
                null_tangent(jac, m)
            };
            // A second failure says nothing new about the start.
            (again().map_err(|_| refused)?, true)
        }
        Err(e) => return Err(e),
    };
    // A start that a test takes is refused all the same where a state equation is noise.
    if state_row_of_noise(p, x, n)? {
        return Err(rank_deficient());
    }
    Ok((tangent, any_units))
}

/// A point of a curve that misses one of its equations by more than this part of the size of
/// its terms is not on the curve to the accuracy that a point of a regular start has.
const COARSE: f64 = 1e-8;

/// Below this size of its terms an equation that misses by more than `COARSE` of them can
/// pass the default `tol_f` all the same: the absolute tolerance is too coarse for it.
const SMALL_TERMS: f64 = 1e-10 / COARSE;

/// A point whose Newton step is more than this part of the size of an unknown is not on its
/// curve, with the default `tol_x` and `tol_f` or tighter ones. With looser ones the part is
/// that much larger.
const FINE: f64 = 1e-7;

/// A state smaller than this can be off by more than `FINE` of itself in a point that passes
/// the default `tol_x`.
const SMALL_STATE: f64 = 1e-10 / FINE;

/// In the test of the Newton step an unknown up to this part of the largest one is zero. The
/// linear algebra of a model with mixed equations leaves a few units of rounding there, not one.
const ROUNDING: f64 = 64.0 * f64::EPSILON;

/// Looks at the points of a curve run for one that misses an equation by more than `COARSE`
/// of the size of its terms: `tol_x` and `tol_f` are absolute, and can be far too coarse for
/// equations of small terms (SPEC section 6, "Start tangent in any units"). It keeps the
/// residual and the Jacobian that the run has computed, so a point costs no evaluation of
/// the model.
#[derive(Default)]
pub(crate) struct Watch {
    /// The unknowns of the last residual, its values and the last Jacobian.
    x: Vec<f64>,
    f: Vec<f64>,
    jac: Vec<f64>,
    /// The power of two of each unknown, for one point.
    unit: Vec<f64>,
    /// The largest miss of one point so far, relative to the size of the terms there.
    worst: f64,
    /// For each equation the largest residual and the largest size of its terms so far.
    most: Vec<(f64, f64)>,
    /// For each unknown the largest size over the points and the largest Newton step from one
    /// of them.
    reach: Vec<(f64, f64)>,
    /// The number of states.
    states: usize,
    /// The place of kappa in the unknowns, on the H curve.
    kappa: Option<usize>,
}

impl Watch {
    pub(crate) fn residual(&mut self, x: &[f64], f: &[f64]) {
        x.clone_into(&mut self.x);
        f.clone_into(&mut self.f);
    }

    pub(crate) fn jacobian(&mut self, jac: &[f64]) {
        jac.clone_into(&mut self.jac);
    }

    /// Measures the point `x` of the curve with the tangent `tangent`, when the last residual
    /// is the one there. The first `n` equations are those of the state. `kappa` is the place
    /// of kappa in `x` on the H curve. `sizes` gets the sizes of the unknowns and gives the
    /// rate of the curve and the size of the bordered matrix, as in
    /// [`start_tangent_in_any_units`], both from the state Jacobian in the units of the states
    /// (`balanced`), so that a large coupling of two states in very different units does not
    /// count as a rate.
    pub(crate) fn point(
        &mut self,
        x: &[f64],
        tangent: &[f64],
        n: usize,
        kappa: Option<usize>,
        sizes: impl FnOnce(&[f64]) -> (f64, f64),
    ) {
        let m = self.f.len();
        let same = self.x.len() == x.len()
            && self
                .x
                .iter()
                .zip(x)
                .all(|(a, b)| a.to_bits() == b.to_bits());
        if !same || m + 1 != x.len() || self.jac.len() != m * (m + 1) {
            return;
        }
        // A state that is zero up to the rounding of the largest unknown, as one at an
        // equilibrium in the origin, has no size of its own and counts as 0 does.
        let big = x.iter().fold(0.0_f64, |big, v| big.max(v.abs()));
        self.unit.clear();
        self.unit.extend(x.iter().enumerate().map(|(i, v)| {
            if i < n && v.abs() <= f64::EPSILON * big {
                1.0
            } else {
                power_of_two(v.abs())
            }
        }));
        let first = self.reach.is_empty();
        self.states = n;
        self.kappa = kappa;
        self.reach.resize(m + 1, (0.0, 0.0));
        // Where no state is small, `tol_x` is fine enough for all of them, and no step is
        // computed, except at the first point: a start is taken on its residual alone, so
        // its kappa can be off by far more than `tol_x`.
        for (reach, v) in self.reach.iter_mut().zip(x) {
            reach.0 = reach.0.max(v.abs());
        }
        let small = (0..n)
            .chain(kappa)
            .any(|j| x[j] != 0.0 && x[j].abs() < SMALL_STATE);
        // In the step a parameter that is zero up to rounding has no size of its own either:
        // in its tiny one the rounding of an equation that only it enters would be a miss.
        if (small || first)
            && let Some(step) = newton_step(&self.jac, &self.f, &sized(&self.unit, x, big), tangent)
        {
            for (reach, step) in self.reach.iter_mut().zip(&step) {
                reach.1 = reach.1.max(step.abs());
            }
        }
        let mut sizes = Some(sizes);
        let mut known = (0.0, 0.0);
        self.most.resize(m, (0.0, 0.0));
        for (i, f) in self.f.iter().enumerate() {
            let top = largest_term(&self.jac, &self.unit, i);
            // The rate and the bordered matrix only raise the size of an equation, so they
            // are asked for only where the terms of the Jacobian leave a miss.
            let most = &mut self.most[i];
            most.0 = most.0.max(f.abs());
            if f.abs() <= COARSE * power_of_two(top) && top != 0.0 {
                most.1 = most.1.max(power_of_two(top));
                continue;
            }
            if let Some(sizes) = sizes.take() {
                known = sizes(&self.unit);
            }
            let (rate, bordered) = known;
            let size = power_of_two(if i < n {
                top.max(states_in(&self.jac, &self.unit, n, i) * rate)
            } else {
                top.max(bordered)
            });
            most.1 = most.1.max(size);
            self.worst = self.worst.max(f.abs() / size);
        }
    }

    /// Adds one warning that names the units where a point misses an equation. `any_units`
    /// says that only the second test of [`start_tangent_in_any_units`] took the start:
    /// the equations have very different units, so every equation is looked at, and a curve
    /// that could not be followed is reported too.
    pub(crate) fn warn(&self, branch: &mut Branch, any_units: bool, opts: &Options) {
        // With the equations in very different units every point is judged by its own terms.
        // A plain start is judged by the whole curve, so that a point where all terms of an
        // equation vanish, as a cusp in the origin, does not count, and only for equations
        // whose terms are small all along it.
        let worst = if any_units {
            self.worst
        } else {
            self.most
                .iter()
                .filter(|most| most.1 < SMALL_TERMS)
                .fold(0.0_f64, |worst, most| worst.max(most.0 / most.1))
        };
        // A state that is rounding beside the others has no size of its own. Kappa is judged
        // whatever its size, and a parameter against at least 1.
        let largest = self.reach.iter().take(self.states);
        let floor = ROUNDING * largest.fold(1.0_f64, |big, reach| big.max(reach.0));
        let step = self
            .reach
            .iter()
            .enumerate()
            .filter_map(|(j, &(size, step))| match j < self.states {
                true => (size > floor && size < SMALL_STATE).then(|| step / size),
                false if Some(j) == self.kappa => (size > 0.0).then(|| step / size),
                false => Some(step / size.max(1.0)),
            })
            .fold(0.0_f64, f64::max);
        let lost = any_units
            && matches!(
                branch.stop,
                StopReason::Singular | StopReason::StepTooSmall | StopReason::Error(_)
            );
        let found = if worst > COARSE {
            format!(
                "a point of this curve misses an equation by {worst:.0e} times the size of its \
                 terms"
            )
        } else if step > FINE * (opts.tol_x.max(opts.tol_f) / 1e-10).max(1.0) {
            format!(
                "a point of this curve is off it by {step:.0e} times the size of a state or parameter"
            )
        } else if lost && branch.points.len() == 1 {
            "the curve could not be followed beyond its first point".to_string()
        } else if lost {
            format!(
                "the curve could not be followed beyond {} points",
                branch.points.len()
            )
        } else {
            return;
        };
        branch.warnings.push(format!(
            "{found}: the states or the time of this model are in units far from 1, where \
             tol_x = {:e} and tol_f = {:e} are too coarse; measure the states and the time in \
             units nearer to 1; lower tol_x and tol_f alone may not be enough",
            opts.tol_x, opts.tol_f
        ));
    }
}

/// The `n` by `n` state Jacobian `a` (column-major) with every state measured in its own size
/// `unit`: `a_ij unit_j / unit_i`. It does not change with the units of the states.
pub(crate) fn balanced(a: &[f64], unit: &[f64], n: usize) -> Vec<f64> {
    let mut b = a.to_vec();
    for (column, size) in b.chunks_mut(n).zip(unit) {
        for (v, row) in column.iter_mut().zip(unit) {
            *v *= size / row;
        }
    }
    b
}

/// The units `unit` with 1 for every unknown of `x` that is zero up to the rounding of the
/// largest one, `big`.
fn sized(unit: &[f64], x: &[f64], big: f64) -> Vec<f64> {
    let units = unit.iter().zip(x);
    units
        .map(
            |(&unit, v)| {
                if v.abs() <= ROUNDING * big { 1.0 } else { unit }
            },
        )
        .collect()
}

/// The Newton step from a point towards its curve, at right angles to it, with every unknown
/// and equation in its own size. `None` where the matrix is singular, as where curves cross.
fn newton_step(jac: &[f64], f: &[f64], unit: &[f64], tangent: &[f64]) -> Option<Vec<f64>> {
    let m = f.len();
    let k = m + 1;
    if tangent.len() != k {
        return None;
    }
    let mut a = vec![0.0; k * k];
    let mut step = vec![0.0; k];
    for (i, (f, step)) in f.iter().zip(&mut step).enumerate() {
        let top = power_of_two(largest_term(jac, unit, i));
        for (j, unit) in unit.iter().enumerate() {
            a[i + k * j] = jac[i + m * j] * unit / top;
        }
        *step = -f / top;
    }
    for (j, (t, unit)) in tangent.iter().zip(unit).enumerate() {
        a[m + k * j] = t / unit;
    }
    Lu::new(&a, k).ok()?.solve(&mut step).ok()?;
    step.iter_mut().zip(unit).for_each(|(s, unit)| *s *= unit);
    Some(step)
}

/// The largest term of equation `i`: the entries of its row in the curve Jacobian `jac`
/// (column-major), each times the size of its unknown.
fn largest_term(jac: &[f64], unit: &[f64], i: usize) -> f64 {
    let m = unit.len() - 1;
    (0..=m).fold(0.0_f64, |t, j| t.max((jac[i + m * j] * unit[j]).abs()))
}

/// The size of the states in the state equation `i`: its own, and at least that of the
/// smallest state that enters it.
fn states_in(jac: &[f64], unit: &[f64], n: usize, i: usize) -> f64 {
    let m = unit.len() - 1;
    let least = (0..n)
        .filter(|&j| jac[i + m * j] != 0.0)
        .fold(f64::INFINITY, |least, j| least.min(unit[j]));
    if least.is_finite() {
        unit[i].max(least)
    } else {
        unit[i]
    }
}

/// The size of the terms of every equation at `x`, rounded to powers of two, from the curve
/// Jacobian `jac` (column-major). See [`start_tangent_in_any_units`].
fn row_sizes(jac: &[f64], x: &[f64], n: usize, rate: f64, bordered: f64) -> Vec<f64> {
    let m = x.len() - 1;
    let size = power_of_two(bordered);
    let unit: Vec<f64> = x.iter().map(|v| power_of_two(v.abs())).collect();
    (0..m)
        .map(|i| {
            if i >= n {
                return size;
            }
            let top = largest_term(jac, &unit, i);
            power_of_two(top.max(states_in(jac, &unit, n, i) * rate))
        })
        .collect()
}

fn rank_deficient() -> EngineError {
    EngineError::BadProblem(
        "the curve Jacobian is rank deficient at the start, so the curve has no unique \
         tangent there"
            .into(),
    )
}

/// The tangent of `start_tangent` from the `m` by `m + 1` curve Jacobian `jac`.
fn null_tangent(mut jac: Vec<f64>, m: usize) -> Result<Vec<f64>, EngineError> {
    let mut col = vec![1.0; m + 1];
    for (j, c) in col.iter_mut().enumerate() {
        let nrm = norm(&jac[j * m..(j + 1) * m]);
        if nrm.is_finite() && nrm > 0.0 {
            *c = nrm;
            for v in &mut jac[j * m..(j + 1) * m] {
                *v /= nrm;
            }
        }
    }
    let s = singular_values(&jac, m, m + 1)?;
    if s.iter().any(|v| !v.is_finite()) {
        return Err(EngineError::NotFinite("Jacobian at the start".into()));
    }
    if s[m - 1] <= RANK_TOL * s[0] {
        return Err(rank_deficient());
    }
    let mut t = null_right(&jac, m, m + 1, 1)?.swap_remove(0);
    for (c, k) in t.iter_mut().zip(&col) {
        *c /= k;
    }
    let len = norm(&t);
    for c in t.iter_mut() {
        *c /= len;
    }
    let lead = t
        .iter()
        .copied()
        .find(|c| c.abs() > RANK_TOL)
        .unwrap_or(1.0);
    if lead < 0.0 {
        for c in t.iter_mut() {
            *c = -*c;
        }
    }
    Ok(t)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A curve problem with two state equations, one bordered equation and a fixed
    /// Jacobian, 3 by 4, column-major.
    struct Fixed {
        jac: [f64; 12],
    }

    impl Problem for Fixed {
        fn dim(&self) -> usize {
            4
        }

        fn residual(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.fill(0.0);
            Ok(())
        }

        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&self.jac);
            Ok(())
        }

        fn state_jacobian(&mut self, _x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
            Ok(Some(vec![0.0; 4]))
        }
    }

    /// The Jacobian from its rows: two state rows times `state`, then `bordered`.
    fn fixed(state: f64, bordered: [f64; 4]) -> Fixed {
        let rows = [
            [state, 2.0 * state, 0.0, state],
            [0.0, state, state, -state],
            bordered,
        ];
        let mut jac = [0.0; 12];
        for (i, row) in rows.iter().enumerate() {
            for (j, v) in row.iter().enumerate() {
                jac[i + 3 * j] = *v;
            }
        }
        Fixed { jac }
    }

    #[test]
    fn rows_of_different_units_have_a_tangent_and_a_row_of_noise_does_not() {
        let x = [1.0, 1.0, 1.0, 1.0];
        let size = |_: &[f64]| 1.0;
        // Regular: the state rows are in units a million million times larger.
        let mut p = fixed(1e12, [1.0, -1.0, 2.0, 1.0]);
        assert!(start_tangent(&mut p, &x).is_err());
        let t = start_tangent_in_any_units(&mut p, &x, 2, 1.0, &size)
            .unwrap()
            .0;
        let by_hand = start_tangent(&mut fixed(1.0, [1.0, -1.0, 2.0, 1.0]), &x).unwrap();
        for (a, b) in t.iter().zip(&by_hand) {
            assert!((a - b).abs() < 1e-12, "{t:?} {by_hand:?}");
        }
        // A state row that is rounding noise for states and a rate of the size 1 is no
        // equation: it is not divided by itself.
        let mut p = fixed(1e12, [1.0, -1.0, 2.0, 1.0]);
        for j in 0..4 {
            p.jac[1 + 3 * j] = [3e-17, -1e-17, 2e-17, 5e-17][j];
        }
        let e = start_tangent_in_any_units(&mut p, &x, 2, 1.0, &size).unwrap_err();
        assert_eq!(e, start_tangent(&mut p, &x).unwrap_err());
        // A bordered row that is rounding noise for terms of the size 1 is no equation,
        // whatever its direction and whatever the units of the state rows.
        for state in [1.0, 1e12] {
            let mut p = fixed(state, [3e-17, -1e-17, 2e-17, 5e-17]);
            let e = start_tangent_in_any_units(&mut p, &x, 2, 1.0, &size).unwrap_err();
            assert_eq!(e, start_tangent(&mut p, &x).unwrap_err());
        }
    }
}

#[cfg(test)]
mod direction_tests {
    use super::*;
    use crate::model::{Evaluator, build};
    use pc_ode::{MapLoader, SourceMap, load};

    const MODEL: &str = "par a=0.7, b=-1.3, c=2.5\n\
                         x'=a*x*x*y+exp(z)*b-sin(x*c)\n\
                         y'=x*y*z*c+a/(1+y*y)\n\
                         z'=sqrt(1+z*z)*b+x*a\n\
                         done\n";

    fn model() -> Box<dyn ModelEval> {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", MODEL);
        let l = load(top, &mut map, &mut MapLoader::new());
        build(&l.expanded, &l.info, Evaluator::Jit).expect("model builds")
    }

    /// The bits of a result, or the text of its error.
    fn bits(r: Result<Vec<f64>, EngineError>) -> Result<Vec<u64>, String> {
        match r {
            Ok(v) => Ok(v.iter().map(|a| a.to_bits()).collect()),
            Err(e) => Err(e.to_string()),
        }
    }

    /// The entry of `slots` with freshly built directions, as `Model2` asked for it before
    /// it kept the vector and the kinds.
    fn fresh(
        m: &mut dyn ModelEval,
        slots: Vec<Slot>,
        u: &[f64],
        p: &[f64],
        parts: &[&[f64]],
    ) -> Result<Vec<f64>, EngineError> {
        let v: Vec<f64> = parts.concat();
        let mut out = vec![0.0; m.n()];
        m.eval(&EntryKind::Dir(slots), u, p, &v, &mut out)?;
        Ok(out)
    }

    #[test]
    fn the_kept_directions_give_the_bits_of_fresh_ones() {
        let (n, n_p) = (3, 3);
        let params = [0.7, -1.3, 2.5];
        let free = [2, 0];
        let u = [0.3, -0.0, 1.7];
        let qs: [&[f64]; 8] = [
            &[1.0, -2.0, 0.5],
            &[-0.0, 0.0, -0.0],
            &[f64::NAN, 1.0, 1.0],
            &[0.25, 3.0, -7.0],
            &[f64::INFINITY, 0.0, 1.0],
            &[1.0, 2.0],
            &[1.0, 2.0, 3.0, 4.0],
            &[1e300, -1e-300, 5e-324],
        ];
        let mut kept_model = model();
        let setup = CurveSetup::new(free, params.to_vec(), u.to_vec());
        let mut m2 = Model2::new(kept_model.as_mut(), &setup).unwrap();
        let mut reference = model();
        let mut p = params.to_vec();
        p.push(0.0);
        let (mut good, mut bad) = (0, 0);
        // Twice over, so that every call also follows a longer, a shorter and a failed one.
        for _ in 0..2 {
            for q in qs {
                for k in 0..n + 2 {
                    let mut unit = vec![0.0; n + n_p];
                    unit[if k < n { k } else { n + free[k - n] }] = 1.0;
                    let want = bits(fresh(
                        reference.as_mut(),
                        vec![Slot::U, Slot::Full],
                        &u,
                        &p,
                        &[q, &unit],
                    ));
                    let got = bits(m2.a_z_q(&u, q, k));
                    assert_eq!(got, want, "A_z q, q = {q:?}, k = {k}");
                    good += usize::from(got.is_ok());
                    bad += usize::from(got.is_err());
                }
                for r in qs {
                    let want = bits(fresh(reference.as_mut(), vec![Slot::U; 2], &u, &p, &[q, r]));
                    assert_eq!(bits(m2.b(&u, q, r)), want, "B, {q:?}, {r:?}");
                    let want = bits(fresh(
                        reference.as_mut(),
                        vec![Slot::U; 3],
                        &u,
                        &p,
                        &[q, r, qs[0]],
                    ));
                    assert_eq!(bits(m2.c(&u, q, r, qs[0])), want, "C, {q:?}, {r:?}");
                }
            }
        }
        assert!(good > 20 && bad > 20, "{good} good and {bad} failed calls");
    }
}
