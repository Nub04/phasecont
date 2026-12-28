//! Special points that share a step, and the warning for those still missing (SPEC
//! section 5).
//!
//! A sign test sees an odd number of zeros per step, and a factor of a product test that is
//! zero on the whole branch hides every other zero of it. So the number of unstable
//! eigenvalues (flows) or of multipliers outside the unit circle (maps, cycles) at the two
//! ends of a step is compared with what the special points found on the step explain.
//! Where more values changed sides, `search_again` halves the step at corrected midpoints and
//! runs the tests on the parts; the branch gets no point and keeps its steps. After the run
//! `lost_points` warns about the steps that are still not explained.

use crate::branch::{Options, Point, SpecialPoint, StopReason};
use crate::error::EngineError;
use crate::locate::{detect_tests, distance, jumps_off, on_step};
use crate::palc::{Corrected, correct, make_point, num, tangent_or_kernel};
use crate::problem::Problem;
use std::sync::atomic::{AtomicBool, Ordering};

/// A value this close to the imaginary axis or the unit circle, relative to
/// `max(1, |lambda|)`, is on neither side. Measured: rounding leaves the real parts of
/// centres and the distance of multipliers -1 from the circle below 1e-15, and a coupled
/// (defective) centre with entries of 1000 below 1e-8 relative.
/// In the warning after a run of a flow whose values are all below 1 in modulus, as in slow
/// units of time, the largest modulus of the branch stands in place of the 1 (`count_in`).
const AXIS_REL: f64 = 1e-7;
/// The same relative to the largest modulus at the point, for the rounding of the eigenvalue
/// computation on stiff Jacobians.
const AXIS_ROUND: f64 = 1e-12;
/// On a cycle branch the distance of the multiplier nearest 1 from 1 measures the error of
/// the multipliers; this many times it is the least band there.
const TRIVIAL_FACTOR: f64 = 10.0;
/// Steps with their own warning; the rest are counted in one more.
const MAX_WARNINGS: usize = 3;

/// What the stored values of a point are.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Spectrum {
    /// Eigenvalues of a flow: unstable with a positive real part.
    Flow,
    /// Multipliers of a map: unstable outside the unit circle.
    Map,
    /// Floquet multipliers of a cycle: as `Map`, without the one nearest 1.
    Cycle,
    /// Characteristic roots of a delay equation that lie right of the search line.
    Roots,
}

impl Spectrum {
    fn what(self) -> &'static str {
        match self {
            Spectrum::Flow => "unstable eigenvalues",
            Spectrum::Roots => "unstable characteristic roots",
            Spectrum::Map | Spectrum::Cycle => "multipliers outside the unit circle",
        }
    }
}

/// How many values are unstable at a point, and how many are too close to say.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Count {
    pub unstable: usize,
    pub neutral: usize,
}

/// The counts of `values` as (re, im); `None` when one is not finite, and when there are none
/// unless they are roots, of which a point may have none right of the search line.
pub(crate) fn count(kind: Spectrum, values: &[(f64, f64)]) -> Option<Count> {
    count_in(kind, values, 1.0)
}

/// [`count`] with the band relative to `max(unit, |lambda|)`.
pub(crate) fn count_in(kind: Spectrum, values: &[(f64, f64)], unit: f64) -> Option<Count> {
    if (values.is_empty() && kind != Spectrum::Roots)
        || !values.iter().all(|v| v.0.is_finite() && v.1.is_finite())
    {
        return None;
    }
    let mut largest = 0.0_f64;
    // The value nearest 1 and its distance, the trivial multiplier of a cycle.
    let mut trivial = (usize::MAX, f64::INFINITY);
    for (i, &(re, im)) in values.iter().enumerate() {
        largest = largest.max(re.hypot(im));
        let d = (re - 1.0).hypot(im);
        if kind == Spectrum::Cycle && d < trivial.1 {
            trivial = (i, d);
        }
    }
    let mut floor = AXIS_ROUND * largest;
    if kind == Spectrum::Cycle {
        floor = floor.max(TRIVIAL_FACTOR * trivial.1);
    }
    let mut c = Count {
        unstable: 0,
        neutral: 0,
    };
    for (i, &(re, im)) in values.iter().enumerate() {
        if i == trivial.0 {
            continue;
        }
        let modulus = re.hypot(im);
        let side = match kind {
            Spectrum::Flow | Spectrum::Roots => re,
            Spectrum::Map | Spectrum::Cycle => modulus - 1.0,
        };
        let band = (AXIS_REL * modulus.max(unit)).max(floor);
        if side > band {
            c.unstable += 1;
        } else if side >= -band {
            c.neutral += 1;
        }
    }
    Some(c)
}

/// The least number of values that changed sides between two points. Values that are neutral
/// at both ends are taken to be the same ones; any other neutral value may be on either side.
fn certain_change(a: Count, b: Count) -> usize {
    let stay = a.neutral.min(b.neutral);
    let up = b.unstable.saturating_sub(a.unstable + a.neutral - stay);
    let down = a.unstable.saturating_sub(b.unstable + b.neutral - stay);
    up.max(down)
}

/// How many values cross at a special point with this label.
fn explains(label: &str) -> usize {
    match label {
        "H" | "NS" => 2,
        "LP" | "BP" | "PD" | "LPC" | "BPC" => 1,
        // A neutral saddle moves nothing across.
        _ => 0,
    }
}

/// `v` with six significant digits, for a message.
fn short(v: f64) -> String {
    num(format!("{v:.5e}").parse().unwrap_or(v))
}

/// The most that could have changed sides between two points, with every neutral value on
/// the side that gives the larger number.
fn possible_change(a: Count, b: Count) -> usize {
    let up = (b.unstable + b.neutral).saturating_sub(a.unstable);
    let down = (a.unstable + a.neutral).saturating_sub(b.unstable);
    up.max(down)
}

/// The least number of values that changed sides from `a` to `b`; 0 where a point has no
/// counts.
fn changed(kind: Spectrum, a: &Point, b: &Point) -> usize {
    match (count(kind, &a.eigenvalues), count(kind, &b.eigenvalues)) {
        (Some(a), Some(b)) => certain_change(a, b),
        _ => 0,
    }
}

/// The most values that one zero of one test moves across, the two of an H or NS point.
const MOST_PER_ZERO: usize = 2;

/// Whether more values certainly changed sides from `a` to `b` than the points with these
/// labels explain.
fn unexplained<'a>(
    kind: Spectrum,
    a: &Point,
    b: &Point,
    labels: impl Iterator<Item = &'a str>,
) -> bool {
    changed(kind, a, b) > labels.map(explains).sum()
}

/// Halvings of a step at most when it is searched again. Two zeros of one test that are
/// closer than 2^-`MAX_HALVINGS` of the step count as one.
const MAX_HALVINGS: u32 = 8;
/// Midpoints that the second search of one step corrects at most.
const MAX_MIDPOINTS: u32 = 32;

/// A special point of a step and where on it, from 0 at the start of the step to 1 at its end.
struct Found {
    s: f64,
    sp: SpecialPoint,
    unfinished: bool,
}

/// The second search of the last step of `points`, which starts at `xk` with the tangent `v`
/// and has the length `h`.
struct Search<'a> {
    kind: Spectrum,
    xk: &'a [f64],
    v: &'a [f64],
    h: f64,
    points: &'a [Point],
    opts: &'a Options,
    cancel: &'a AtomicBool,
    /// Midpoints that may still be corrected.
    left: u32,
    found: Vec<Found>,
}

fn unknowns(pt: &Point) -> Vec<f64> {
    pt.u.iter().copied().chain([pt.alpha]).collect()
}

impl Search<'_> {
    /// Where `pt` lies on the step.
    fn place(&self, pt: &Point) -> f64 {
        let along: f64 = unknowns(pt)
            .iter()
            .zip(self.xk.iter().zip(self.v))
            .map(|(x, (x0, v))| (x - x0) * v)
            .sum();
        along / self.h
    }

    /// The point of the curve at `s`, with its tests; `None` when it cannot be computed or
    /// does not lie on the step (`on_step`).
    fn midpoint(&self, p: &mut dyn Problem, s: f64) -> Result<Option<Point>, StopReason> {
        let hh = s * self.h;
        let start = self
            .xk
            .iter()
            .zip(self.v)
            .map(|(x, v)| x + hh * v)
            .collect();
        let (x, iters) = match correct(p, self.xk, self.v, hh, start, self.opts, self.cancel) {
            Corrected::Done { x, iters } => (x, iters),
            Corrected::Stop(StopReason::Cancelled) => return Err(StopReason::Cancelled),
            Corrected::Stop(r @ StopReason::Error(EngineError::CallLimit(_))) => return Err(r),
            Corrected::Failed | Corrected::Stop(_) => return Ok(None),
        };
        let end = self.points.last().map(unknowns).unwrap_or_default();
        let reach = distance(self.xk, end);
        if !on_step(&x, self.xk, self.v, reach, self.opts.tol_x) {
            return Ok(None);
        }
        let mut unused = Vec::new();
        let built = tangent_or_kernel(p, &x, self.v)
            .and_then(|(t, d)| make_point(p, &x, t, d, hh, iters, self.opts, &mut unused));
        match built {
            Ok(pt) => {
                let from = &self.points[self.points.len() - 2];
                Ok((!jumps_off(p, from, &pt, self.opts.tol_x)).then_some(pt))
            }
            Err(EngineError::Cancelled) => Err(StopReason::Cancelled),
            Err(e) if e.is_call_limit() => Err(StopReason::Error(e)),
            Err(_) => Ok(None),
        }
    }

    /// The special points that the tests find on the part of the step from `a` to `b`.
    fn detect(
        &self,
        p: &mut dyn Problem,
        (sa, a): (f64, &Point),
        (sb, b): (f64, &Point),
    ) -> Result<Vec<Found>, StopReason> {
        let k = self.points.len() - 2;
        // The point before the part, so that only a part at the start of the run is treated as
        // the start.
        let before = if sa > 0.0 {
            self.points.get(k)
        } else {
            k.checked_sub(1).and_then(|j| self.points.get(j))
        };
        let part: Vec<Point> = before.into_iter().chain([a, b]).cloned().collect();
        let start = part.len() - 2;
        let from = if sa > 0.0 {
            unknowns(a)
        } else {
            self.xk.to_vec()
        };
        let (mut warnings, mut specials) = (Vec::new(), Vec::new());
        let searched = detect_tests(
            p,
            &from,
            self.v,
            (sb - sa) * self.h,
            &part,
            self.opts,
            self.cancel,
            &mut warnings,
            &mut specials,
            u64::MAX,
        );
        // A part whose tests fail has no points: the step then keeps what it had.
        match searched {
            Ok(_) => {}
            Err(r @ (StopReason::Cancelled | StopReason::Error(EngineError::CallLimit(_)))) => {
                return Err(r);
            }
            Err(_) => return Ok(Vec::new()),
        }
        let ends = (
            count(self.kind, &a.eigenvalues),
            count(self.kind, &b.eigenvalues),
        );
        // A test can change its sign from rounding alone on a short part, so a point that
        // moves values across needs ends between which they can have moved.
        let possible = match ends {
            (Some(a), Some(b)) => possible_change(a, b),
            _ => 0,
        };
        let found = specials
            .into_iter()
            .filter(|sp| explains(&sp.label) <= possible)
            .map(|mut sp| {
                let unfinished = warnings.contains(&format!(
                    "the search for {} between points {start} and {} did not converge",
                    sp.label,
                    start + 1
                ));
                sp.index = if sa == 0.0 && sp.index <= start {
                    k
                } else {
                    k + 1
                };
                let s = self.place(&sp.point);
                sp.point.h = s * self.h;
                Found { s, sp, unfinished }
            })
            .collect();
        Ok(found)
    }

    /// Cuts the part from `a` to `b` in two and keeps what the tests find on the halves,
    /// halving again where a half is not explained. False when the middle point cannot be
    /// computed or no midpoint is left.
    fn halve(
        &mut self,
        p: &mut dyn Problem,
        a: (f64, &Point),
        b: (f64, &Point),
        depth: u32,
    ) -> Result<bool, StopReason> {
        if self.cancel.load(Ordering::Relaxed) {
            return Err(StopReason::Cancelled);
        }
        if self.left == 0 {
            return Ok(false);
        }
        self.left -= 1;
        let s = 0.5 * (a.0 + b.0);
        let Some(m) = self.midpoint(p, s)? else {
            return Ok(false);
        };
        for (lo, hi) in [(a, (s, &m)), ((s, &m), b)] {
            let deeper = depth + 1 < MAX_HALVINGS;
            // More than one pair cannot be the zero of one test, so such a half is cut before
            // it is searched: what a search would find there is found again on its halves.
            let many = changed(self.kind, lo.1, hi.1) > MOST_PER_ZERO;
            if deeper && many && self.halve(p, lo, hi, depth + 1)? {
                continue;
            }
            let found = self.detect(p, lo, hi)?;
            let labels = found.iter().map(|f| f.sp.label.as_str());
            if deeper
                && !many
                && unexplained(self.kind, lo.1, hi.1, labels)
                && self.halve(p, lo, hi, depth + 1)?
            {
                continue;
            }
            self.found.extend(found);
        }
        Ok(true)
    }
}

/// Looks again at the last step of `points` where the special points found on it, those of
/// `specials` from `first.1` on, do not explain how many values changed sides: the step
/// from `xk` with tangent `v` and length `h` is halved at corrected midpoints and the tests
/// are run on the parts. Where the parts find what the whole step found and more values that
/// moved across, their points replace those of the whole step. `first.0` is where the
/// warnings of the step begin. Only a cancel or a recursion cap error is an `Err`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn search_again(
    kind: Spectrum,
    p: &mut dyn Problem,
    (xk, v, h): (&[f64], &[f64], f64),
    points: &[Point],
    opts: &Options,
    cancel: &AtomicBool,
    warnings: &mut Vec<String>,
    specials: &mut Vec<SpecialPoint>,
    first: (usize, usize),
) -> Result<(), StopReason> {
    let Some(k) = points.len().checked_sub(2) else {
        return Ok(());
    };
    let (a, b) = (&points[k], &points[k + 1]);
    let labels = specials[first.1..].iter().map(|s| s.label.as_str());
    if !unexplained(kind, a, b, labels) {
        return Ok(());
    }
    let mut search = Search {
        kind,
        xk,
        v,
        h,
        points,
        opts,
        cancel,
        left: MAX_MIDPOINTS,
        found: Vec::new(),
    };
    search.halve(p, (0.0, a), (1.0, b), 0)?;
    // The points of the parts in the order of the branch. A zero on the border of two parts,
    // or at the start of the step, may be found twice.
    let gap = 0.5_f64.powi(MAX_HALVINGS as i32);
    let at_start: Vec<(String, f64)> = specials[..first.1]
        .iter()
        .rev()
        .take_while(|sp| sp.index >= k)
        .map(|sp| (sp.label.clone(), search.place(&sp.point)))
        .collect();
    let mut step: Vec<Found> = Vec::new();
    for f in search.found.drain(..) {
        let same = |label: &str, s: f64| label == f.sp.label && (s - f.s).abs() <= gap;
        if !at_start.iter().any(|o| same(&o.0, o.1)) && !step.iter().any(|o| same(&o.sp.label, o.s))
        {
            step.push(f);
        }
    }
    // The parts replace the search of the whole step only when they have a point of every
    // label it had, as often, and explain more. Its points may stand for one another (an H
    // whose position the refinement still has to move), so the two lists are not mixed.
    let whole = &specials[first.1..];
    let lacks = whole.iter().any(|w| {
        step.iter().filter(|f| f.sp.label == w.label).count()
            < whole.iter().filter(|x| x.label == w.label).count()
    });
    let explained: usize = whole.iter().map(|w| explains(&w.label)).sum();
    if lacks || step.iter().map(|f| explains(&f.sp.label)).sum::<usize>() <= explained {
        return Ok(());
    }
    specials.truncate(first.1);
    // The searches of the whole step that failed or gave up no longer describe these points.
    let between = format!("between points {k} and {}", k + 1);
    for label in step.iter().map(|f| f.sp.label.as_str()) {
        let failed = format!("could not locate {label} {between}");
        let unfinished = format!("the search for {label} {between} did not converge");
        let mut i = 0;
        warnings.retain(|w| {
            i += 1;
            i <= first.0 || (*w != failed && *w != unfinished)
        });
    }
    for f in step.iter().filter(|f| f.unfinished) {
        let w = format!("the search for {} {between} did not converge", f.sp.label);
        if !warnings.contains(&w) {
            warnings.push(w);
        }
    }
    step.sort_by(|x, y| x.s.total_cmp(&y.s));
    specials.extend(step.into_iter().map(|f| f.sp));
    Ok(())
}

/// The first point after point `k` that has no more values on neither side than it, where
/// that is not the next one. A point that lands where values cross has them on neither side,
/// so the change of the count is split over the steps before and after it, and each of the
/// two says nothing by itself.
fn past_neutral(points: &[(f64, Option<Count>)], k: usize) -> Option<usize> {
    let from = points[k].1?.neutral;
    let j = (k + 1..points.len()).find(|&j| points[j].1.is_none_or(|c| c.neutral <= from))?;
    (j > k + 1 && points[j].1.is_some()).then_some(j)
}

/// The warnings for the steps whose certain change is larger than the special points on them
/// explain. `points` holds the parameter value and the counts of every point in order, and
/// `specials` the label and `index` of every special point: the one with index k lies on the
/// step from point k - 1 to point k, and index 0 is the start. With `skip_first` the first
/// step is not checked, as no special point is looked for on it, and neither are the steps in
/// `told`, which have a warning of their own.
pub(crate) fn lost_points<'a>(
    kind: Spectrum,
    points: &[(f64, Option<Count>)],
    specials: impl Iterator<Item = (usize, &'a str)>,
    skip_first: bool,
    told: &[usize],
) -> Vec<String> {
    let steps = points.len().saturating_sub(1);
    let mut explained = vec![0_usize; steps];
    for (index, label) in specials {
        if let Some(e) = explained.get_mut(index.saturating_sub(1)) {
            *e += explains(label);
        }
    }
    let mut out = Vec::new();
    let (mut more, mut last) = (0_usize, (String::new(), String::new()));
    // Whether the step from point k says by itself that a point is missing.
    let lost = |k: usize| match (points[k].1, points[k + 1].1) {
        (Some(a), Some(b)) => certain_change(a, b) > explained[k] && !told.contains(&k),
        _ => false,
    };
    let mut next = usize::from(skip_first);
    while next < steps {
        let k = next;
        // The steps up to a point past the neutral ones are checked as one, unless one of them
        // has a warning already.
        let j = past_neutral(points, k)
            .filter(|&j| !(k..j).any(|s| told.contains(&s) || lost(s)))
            .unwrap_or(k + 1);
        next = j;
        let ((a0, Some(c0)), (a1, Some(c1))) = (points[k], points[j]) else {
            continue;
        };
        if certain_change(c0, c1) <= explained[k..j].iter().sum() || told.contains(&k) {
            continue;
        }
        let (a0, a1) = (short(a0), short(a1));
        if out.len() < MAX_WARNINGS {
            out.push(format!(
                "the number of {} goes from {} to {} between the parameter values {a0} and \
                 {a1}, and the special points reported there do not explain it, so one may be \
                 missing; a smaller largest step (Hmax) finds two that fall in one step, but not two that \
                 cross at the same value",
                kind.what(),
                c0.unstable,
                c1.unstable
            ));
        } else {
            more += 1;
            last = (a0, a1);
        }
    }
    if more > 0 {
        out.push(format!(
            "the special points also do not explain the change over {more} more steps, the \
             last one between the parameter values {} and {}",
            last.0, last.1
        ));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(unstable: usize, neutral: usize) -> Count {
        Count { unstable, neutral }
    }

    #[test]
    fn values_near_the_axis_or_circle_are_on_neither_side() {
        let flow = count(Spectrum::Flow, &[(1e-9, 1.0), (-1e-9, -1.0), (2.0, 0.0)]).unwrap();
        assert_eq!((flow.unstable, flow.neutral), (1, 2));
        let map = count(Spectrum::Map, &[(-1.0, 0.0), (0.0, 1.0), (-1.5, 0.0)]).unwrap();
        assert_eq!((map.unstable, map.neutral), (1, 2));
        // The band grows with the largest value, for the rounding of a stiff Jacobian.
        let stiff = count(Spectrum::Flow, &[(1e-6, 0.0), (-1e7, 0.0)]).unwrap();
        assert_eq!((stiff.unstable, stiff.neutral), (0, 1));
        assert!(count(Spectrum::Flow, &[]).is_none());
        assert!(count(Spectrum::Flow, &[(f64::NAN, 0.0)]).is_none());
        assert!(count(Spectrum::Map, &[(f64::INFINITY, 0.0)]).is_none());
    }

    #[test]
    fn a_cycle_drops_the_multiplier_nearest_one_and_widens_by_its_error() {
        let exact = count(Spectrum::Cycle, &[(1.0, 0.0), (1.001, 0.0)]).unwrap();
        assert_eq!((exact.unstable, exact.neutral), (1, 0));
        // The trivial one is off by 1e-3, so 1.001 cannot be told from the circle.
        let coarse = count(Spectrum::Cycle, &[(1.001, 0.0), (0.999, 0.0)]).unwrap();
        assert_eq!((coarse.unstable, coarse.neutral), (0, 1));
    }

    #[test]
    fn the_certain_change_counts_only_values_that_had_a_side() {
        assert_eq!(certain_change(c(0, 0), c(2, 0)), 2);
        assert_eq!(certain_change(c(3, 0), c(0, 0)), 3);
        // Two neutral values at both ends stay; two others cross.
        assert_eq!(certain_change(c(0, 2), c(2, 2)), 2);
        // A value on the axis at one end may be on either side.
        assert_eq!(certain_change(c(0, 1), c(1, 0)), 0);
        assert_eq!(certain_change(c(1, 0), c(0, 1)), 0);
        // Noise that leaves the band at one end only says nothing.
        assert_eq!(certain_change(c(0, 2), c(2, 0)), 0);
    }

    #[test]
    fn a_special_point_explains_its_own_step() {
        let points = [
            (0.0, Some(c(0, 0))),
            (0.1, Some(c(2, 0))),
            (0.2, Some(c(3, 0))),
            (0.3, None),
            (0.4, Some(c(0, 0))),
        ];
        let w = lost_points(
            Spectrum::Flow,
            &points,
            [(1, "H"), (2, "LP")].into_iter(),
            false,
            &[],
        );
        assert!(w.is_empty(), "{w:?}");
        // A neutral saddle explains nothing, and the second step has no LP now.
        let w = lost_points(
            Spectrum::Flow,
            &points,
            [(1, "NSA")].into_iter(),
            false,
            &[],
        );
        assert_eq!(w.len(), 2, "{w:?}");
        let w = lost_points(Spectrum::Flow, &points, [(2, "BP")].into_iter(), true, &[]);
        assert!(w.is_empty(), "{w:?}");
        let w = lost_points(Spectrum::Flow, &points, std::iter::empty(), false, &[0]);
        assert_eq!(w.len(), 1, "{w:?}");
    }

    #[test]
    fn a_parameter_value_at_rounding_level_is_written_with_an_exponent() {
        assert_eq!(short(3.087808e-16), "3.08781e-16");
        assert_eq!(short(-0.024171628), "-0.0241716");
        assert_eq!(short(0.0), "0");
    }

    /// The line u = 0 with one eigenvalue that jumps across the axis at alpha = 0.3, so that
    /// no test sees it and every part that holds the jump stays unexplained.
    struct Jump {
        midpoints: u32,
    }

    impl Problem for Jump {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = x[0];
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
        fn state_jacobian(&mut self, x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
            self.midpoints += 1;
            Ok(Some(vec![if x[1] < 0.3 { -1.0 } else { 1.0 }]))
        }
    }

    fn search(p: &mut Jump, cancel: bool) -> Result<usize, StopReason> {
        let point = |alpha: f64, re: f64| Point {
            u: vec![0.0],
            alpha,
            tangent: vec![0.0, 1.0],
            eigenvalues: vec![(re, 0.0)],
            tests: [1.0; 3],
            codim2: Vec::new(),
            h: 1.0,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let points = [point(0.0, -1.0), point(1.0, 1.0)];
        let (mut warnings, mut specials) = (Vec::new(), Vec::new());
        search_again(
            Spectrum::Flow,
            p,
            (&[0.0, 0.0], &[0.0, 1.0], 1.0),
            &points,
            &Options::default(),
            &AtomicBool::new(cancel),
            &mut warnings,
            &mut specials,
            (0, 0),
        )?;
        Ok(specials.len() + warnings.len())
    }

    #[test]
    fn a_step_is_halved_at_most_eight_times() {
        let mut p = Jump { midpoints: 0 };
        assert_eq!(search(&mut p, false), Ok(0));
        assert_eq!(p.midpoints, MAX_HALVINGS);
    }

    #[test]
    fn a_cancel_is_read_before_a_midpoint() {
        let mut p = Jump { midpoints: 0 };
        assert_eq!(search(&mut p, true), Err(StopReason::Cancelled));
        assert_eq!(p.midpoints, 0);
    }

    /// An equilibrium problem whose residual is not finite where the check of a BP bracket
    /// for noise takes its Newton step.
    struct NotFiniteCheck;

    impl Problem for NotFiniteCheck {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Err(EngineError::NotFinite("residual".into()))
        }
        fn jacobian(&mut self, _: &[f64], _: &mut [f64]) -> Result<(), EngineError> {
            Err(EngineError::NotFinite("jacobian".into()))
        }
        fn may_stay_singular(&self) -> bool {
            true
        }
    }

    #[test]
    fn a_half_whose_tests_fail_has_no_points_and_does_not_end_the_run() {
        let point = |u: f64, bp: f64| Point {
            u: vec![u],
            alpha: 0.0,
            tangent: vec![1.0, 0.0],
            eigenvalues: vec![(-1.0, 0.0)],
            tests: [1.0, bp, 1.0],
            codim2: Vec::new(),
            h: 0.1,
            newton_iters: 1,
            mesh: Vec::new(),
        };
        let points = [point(0.0, 1.0), point(0.1, -1.0)];
        let (opts, cancel) = (Options::default(), AtomicBool::new(false));
        let search = Search {
            kind: Spectrum::Flow,
            xk: &[0.0, 0.0],
            v: &[1.0, 0.0],
            h: 0.1,
            points: &points,
            opts: &opts,
            cancel: &cancel,
            left: MAX_MIDPOINTS,
            found: Vec::new(),
        };
        let found = search.detect(&mut NotFiniteCheck, (0.0, &points[0]), (1.0, &points[1]));
        assert!(matches!(&found, Ok(f) if f.is_empty()), "{:?}", found.err());
    }
}
