//! The warning for special points that a branch may have missed (SPEC section 5).
//!
//! A sign test sees an odd number of zeros per step, and a factor of a product test that is
//! zero on the whole branch hides every other zero of it. So after a run the number of
//! unstable eigenvalues (flows) or of multipliers outside the unit circle (maps, cycles) at
//! the two ends of each step is compared with what the special points reported on the step
//! explain. Only warnings come of it: no point, label or number changes.

use crate::palc::num;

/// A value this close to the imaginary axis or the unit circle, relative to
/// `max(1, |lambda|)`, is on neither side. Measured: rounding leaves the real parts of
/// centres and the distance of multipliers -1 from the circle below 1e-15, and a coupled
/// (defective) centre with entries of 1000 below 1e-8 relative.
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
        let band = (AXIS_REL * modulus.max(1.0)).max(floor);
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
    for k in usize::from(skip_first)..steps {
        let ((a0, Some(c0)), (a1, Some(c1))) = (points[k], points[k + 1]) else {
            continue;
        };
        if certain_change(c0, c1) <= explained[k] || told.contains(&k) {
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
}
