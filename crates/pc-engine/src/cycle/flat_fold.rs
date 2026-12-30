//! Folds of planar cycles where the parameter is flat to rounding (SPEC §7). On the flat part
//! of a canard the parameter part of the tangent is rounding noise, so its sign cannot place
//! the fold. The multiplier that is not 1 is D = exp(T int_0^1 tr f_u dtau) there, and the
//! zero of ln D can.

use std::sync::atomic::{AtomicBool, Ordering};

use super::codim2::nontrivial;
use super::continuation::{Scaled, unscale_point};
use super::interpolate;
use super::problem::{CycleProblem, FAR, PLANAR_TOL, far_side};
use crate::branch::{Branch, Extras, Options, Point, SpecialPoint};
use crate::locate::on_step;
use crate::palc::{Corrected, correct, tangent_or_kernel};
use crate::problem::Problem;
use crate::tests_fn;

/// ln D at which the search for its zero stops.
const AT_ZERO: f64 = 1e-10;

/// A point is placed when ln D there is at most this part of its smaller value at the two
/// ends: a larger one means that the values do not come down to a zero.
const ROOT_PART: f64 = 1e-2;

/// The LPC points between the points `a` and `b` of `branch` for each `(a, b)` of `folds`
/// where ln D has a zero that can be trusted. A step that fails is left alone, and the
/// warning on folds names it. The points are not yet in the branch: [`add_flat_folds`]
/// puts them there once the coefficients of the other points are computed.
pub(super) fn locate_flat_folds(
    p: &mut Scaled<CycleProblem<'_>>,
    branch: &Branch,
    folds: &[(usize, usize)],
    opts: &Options,
    cancel: &AtomicBool,
) -> Vec<SpecialPoint> {
    let found = folds.iter().filter_map(|&(a, b)| {
        let (pa, pb) = (&branch.points[a], &branch.points[b]);
        let point = zero_of_log_d(p, pa, pb, opts, cancel)?;
        Some(SpecialPoint {
            label: "LPC".to_string(),
            index: b,
            point,
            extras: Extras::default(),
        })
    });
    found.collect()
}

/// Puts the points of [`locate_flat_folds`] into `branch`, in the order of the branch, each
/// with a warning on the coefficient that it does not get. On a coarse mesh the normal form
/// at such a point was off in size and in sign, where alpha was right to 7 digits.
pub(super) fn add_flat_folds(branch: &mut Branch, found: Vec<SpecialPoint>) {
    for fold in found {
        let ntst = fold.point.mesh.len().saturating_sub(1);
        branch.warnings.push(format!(
            "LPC point at alpha = {}: no normal form coefficient: the parameter is flat to \
             rounding there, so the point is placed from the multiplier, and a coefficient \
             computed on NTST {ntst} is not reliable; run with NTST {} or more",
            fold.point.alpha,
            2 * ntst
        ));
        let at = branch.specials.partition_point(|s| s.index <= fold.index);
        branch.specials.insert(at, fold);
    }
}

/// The point between `pa` and `pb`, two points of a branch with their original unknowns,
/// where ln D is zero. The orbits between them are corrected on the hyperplanes across the
/// chord from `pa` to `pb`, on the mesh of `pb` and with `pa` as the reference of the phase,
/// as the step between them saw it.
fn zero_of_log_d(
    p: &mut Scaled<CycleProblem<'_>>,
    pa: &Point,
    pb: &Point,
    opts: &Options,
    cancel: &AtomicBool,
) -> Option<Point> {
    let (n, k, s) = (p.inner.states(), p.k, p.s);
    let first = if pa.mesh == pb.mesh {
        pa.u[..k].to_vec()
    } else {
        let basis = p.inner.basis();
        interpolate(basis, n, &pa.mesh, &pb.mesh, basis.m(), &pa.u[..k]).ok()?
    };
    p.inner.set_mesh(pb.mesh.clone(), &first);
    let unknowns = |profile: &[f64], pt: &Point| {
        let mut x = profile.to_vec();
        x.extend([pt.u[k], pt.alpha]);
        p.scale(&mut x);
        x
    };
    let xa = unknowns(&first, pa);
    let xb = unknowns(&pb.u[..k], pb);
    let mut v: Vec<f64> = xb.iter().zip(&xa).map(|(b, a)| b - a).collect();
    let h = v.iter().map(|d| d * d).sum::<f64>().sqrt();
    if !(h.is_finite() && h > 0.0) {
        return None;
    }
    v.iter_mut().for_each(|d| *d /= h);
    let log_d = |p: &mut Scaled<CycleProblem<'_>>, x: &[f64]| {
        let mut y = x.to_vec();
        y[..k].iter_mut().for_each(|v| *v /= s);
        p.inner.trace_log(&y).ok()
    };
    let (ga, gb) = (log_d(p, &xa)?, log_d(p, &xb)?);
    // Around a vertical family D is 1, and what is computed for ln D is the error of the
    // mesh, which changes sign too. One end has to be further from 1 than a planar
    // multiplier is trusted to.
    if !(ga * gb < 0.0 && ga.abs().max(gb.abs()) >= PLANAR_TOL) {
        return None;
    }
    // Illinois regula falsi, as for the other special points.
    let (mut lo, mut hi, mut flo, mut fhi) = (0.0, h, ga, gb);
    let mut side = 0_i8;
    let mut best: Option<(f64, f64, Vec<f64>, usize)> = None;
    for _ in 0..opts.max_locate {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        let mut at = (lo * fhi - hi * flo) / (fhi - flo);
        if !(at > lo && at < hi) {
            at = 0.5 * (lo + hi);
        }
        let Some((x, iters)) = correct_across(p, &xa, &v, (at, h), opts, cancel) else {
            break;
        };
        let g = log_d(p, &x)?;
        if best.as_ref().is_none_or(|(b, ..)| g.abs() < *b) {
            best = Some((g.abs(), at, x, iters));
        }
        if g.abs() <= AT_ZERO {
            break;
        }
        if (g > 0.0) == (fhi > 0.0) {
            (hi, fhi) = (at, g);
            if side == -1 {
                flo /= 2.0;
            }
            side = -1;
        } else {
            (lo, flo) = (at, g);
            if side == 1 {
                fhi /= 2.0;
            }
            side = 1;
        }
        if hi - lo <= 1e-13 * h {
            break;
        }
    }
    let (g, at, x, iters) = best?;
    if g > ROOT_PART * ga.abs().min(gb.abs()) {
        return None;
    }
    let (tangent, det) = tangent_or_kernel(p, &x, &v).ok()?;
    let r = tests_fn::evaluate(p, &x, &tangent, det, opts, &mut Vec::new()).ok()?;
    let last = x.len() - 1;
    let mut point = Point {
        u: x[..last].to_vec(),
        alpha: x[last],
        tangent,
        eigenvalues: r.eigenvalues,
        tests: r.tests,
        codim2: r.codim2,
        h: at,
        newton_iters: iters,
        mesh: p.mesh(),
    };
    unscale_point(&mut point, k, s);
    Some(point)
}

/// The solution on the hyperplane `v^T (x - xa) = at` that the corrector finds from the point
/// at `at` on the chord from `xa`, of length `h` with the unit direction `v`. A solution
/// farther across the chord than it is long is another part of the curve (SPEC section 5).
fn correct_across(
    p: &mut dyn Problem,
    xa: &[f64],
    v: &[f64],
    (at, h): (f64, f64),
    opts: &Options,
    cancel: &AtomicBool,
) -> Option<(Vec<f64>, usize)> {
    let guess = xa.iter().zip(v).map(|(x, d)| x + at * d).collect();
    let Corrected::Done { x, iters } = correct(p, xa, v, at, guess, opts, cancel) else {
        return None;
    };
    on_step(&x, xa, v, h, opts.tol_x).then_some((x, iters))
}

/// Takes the normal form coefficient from each LPC point of `branch`, a planar model without
/// jumps and kinks, whose multiplier is not 1 to within `PLANAR_TOL`: at a fold of cycles it
/// passes 1, so what is left is the error of the mesh. On the meshes measured, a coefficient
/// that was off by more than 5 per cent, up to the wrong sign, came with such a multiplier.
/// A point whose multiplier stays below 1/2, or above 2, on both sides may itself be false,
/// and the warning says so.
pub(super) fn check_fold_coefficients(branch: &mut Branch) {
    let points = &branch.points;
    let side = |i: usize| points.get(i).map_or(0, |p| far_side(&p.eigenvalues, 2.0));
    for fold in branch.specials.iter_mut().filter(|s| s.label == "LPC") {
        let mu = nontrivial(&fold.point.eigenvalues);
        let Some(&(re, im)) = mu.first() else {
            continue;
        };
        if (re - 1.0).hypot(im) <= PLANAR_TOL {
            continue;
        }
        let before = fold.index.checked_sub(1).map_or(0, side);
        let doubt = if before != 0 && before == side(fold.index) {
            ". The multiplier stays below 0.5, or above 2, on both sides of the point, so this \
             LPC point may itself be false"
        } else {
            ""
        };
        if fold.extras.coefficient.take().is_none() && doubt.is_empty() {
            continue;
        }
        fold.extras.coefficient2 = None;
        fold.extras.normalization = None;
        branch.warnings.push(format!(
            "LPC point at alpha = {}: no normal form coefficient: at a fold of cycles a \
             multiplier besides the trivial one passes 1, and here it is {re:.3}, so the point \
             is not accurate enough for one, as on a mesh that is too coarse or with a \
             parameter far from 0; increase NTST or NCOL{doubt}",
            fold.point.alpha
        ));
    }
}

/// The smallest turn of [`false_turn`], as a part of the range of the parameter on the branch.
/// Beside a homoclinic orbit the parameter went back by up to 4e-6 of it (eight runs of four
/// models), and on a van der Pol canard whose mesh is too coarse by 0.1 and more.
const TURN_PART: f64 = 1e-3;

/// Whether the parameter turns back where the multiplier that is not 1 is too far from 1 for
/// a fold (see `FAR`). The mesh is too coarse there. Beside a homoclinic orbit the parameter
/// stands still to rounding and also changes its direction, which says nothing of the mesh.
pub(super) fn false_turn(branch: &Branch) -> bool {
    let points = &branch.points;
    let Some(first) = points.first().map(|p| p.alpha) else {
        return false;
    };
    let (low, high) = points
        .iter()
        .fold((first, first), |(l, h), p| (l.min(p.alpha), h.max(p.alpha)));
    let least = TURN_PART * (high - low);
    let far = |k: usize| far_side(&points[k].eigenvalues, FAR) != 0;
    // The last lowest and highest point since the last turn, and the direction there: 1 up,
    // -1 down, 0 before the parameter has moved by `least`.
    let (mut bottom, mut top, mut way) = (0, 0, 0_i8);
    for (k, p) in points.iter().enumerate() {
        if p.alpha <= points[bottom].alpha {
            bottom = k;
        }
        if p.alpha >= points[top].alpha {
            top = k;
        }
        if way >= 0 && points[top].alpha - p.alpha > least {
            if way > 0 && far(top) {
                return true;
            }
            (way, bottom) = (-1, k);
        } else if way <= 0 && p.alpha - points[bottom].alpha > least {
            if way < 0 && far(bottom) {
                return true;
            }
            (way, top) = (1, k);
        }
    }
    false
}

/// Where the parameter does not change along a branch of cycles, to the tolerance of the
/// corrector, the test of the tangent changes sign with rounding and each search for an LPC
/// point fails. One line says so in place of a warning per step. A search between noise may
/// also not fail, and which ones fail depends on the last bits of the math library. The LPC
/// points of those go too where `flat` says that the parameter changes nothing in the
/// equations between two values either: a fold of a parameter written in small units stays. A
/// cycle branch of an ODE keeps its points (see [`vertical_fold_warnings`]; its flat folds
/// come from the multiplier).
pub(crate) fn vertical_warning(
    branch: &mut Branch,
    tol_x: f64,
    flat: impl FnOnce(&Branch, (f64, f64)) -> bool,
) {
    let failed =
        |w: &String| w.starts_with("could not locate LPC ") || w.starts_with("the search for LPC ");
    let Some(first) = branch.points.first().map(|p| p.alpha) else {
        return;
    };
    let spread = branch
        .points
        .iter()
        .fold(0.0_f64, |m, p| m.max((p.alpha - first).abs()));
    let unchanged = spread <= 10.0 * tol_x * (1.0 + first.abs());
    let range = branch
        .points
        .iter()
        .fold((first, first), |(l, h), p| (l.min(p.alpha), h.max(p.alpha)));
    let placed = branch.specials.iter().any(|s| s.label == "LPC");
    let dropped = unchanged && placed && flat(branch, range);
    if !(unchanged && (dropped || branch.warnings.iter().any(failed))) {
        return;
    }
    let at = branch.warnings.iter().position(failed);
    let at = at.unwrap_or(branch.warnings.len());
    branch.warnings.retain(|w| !failed(w));
    branch.specials.retain(|s| !(dropped && s.label == "LPC"));
    let none = if placed && !dropped {
        "so an LPC point on it may come from rounding"
    } else {
        "so no LPC point can be located on it"
    };
    branch.warnings.insert(
        at,
        format!(
            "the parameter does not change along the branch (it stays within {spread:.1e} of \
             {first}), as where all these orbits exist at one parameter value, {none}"
        ),
    );
}

/// Warns on each LPC point up to which the parameter has not moved from its value at the
/// start of the branch, while every point had a multiplier besides the trivial one within
/// `PLANAR_TOL` of 1, as on a centre family. There a coarse mesh makes such points. The point
/// stays: a fold less deep than this cannot be told apart. On the way to a fold of isolated
/// cycles the multiplier leaves 1, in whatever units the parameter is.
pub(super) fn vertical_fold_warnings(branch: &mut Branch, tol_x: f64) {
    let Some(start) = branch.points.first().map(|p| p.alpha) else {
        return;
    };
    let within = 1e3 * tol_x * (1.0 + start.abs());
    let neutral = |p: &Point| {
        let near = |m: &(f64, f64)| (m.0 - 1.0).hypot(m.1) <= PLANAR_TOL;
        nontrivial(&p.eigenvalues).iter().any(near)
    };
    for fold in branch.specials.iter().filter(|s| s.label == "LPC") {
        let before = &branch.points[..fold.index.min(branch.points.len())];
        let moved = before
            .iter()
            .fold((fold.point.alpha - start).abs(), |m, p| {
                m.max((p.alpha - start).abs())
            });
        if moved <= within && before.iter().all(neutral) && neutral(&fold.point) {
            branch.warnings.push(format!(
                "LPC point at alpha = {}: the parameter has moved by at most {moved:.1e} from \
                 the start of the branch up to here, so the branch is vertical to that \
                 accuracy, as where all these orbits exist at one parameter value, and the \
                 point may come from the error of the mesh alone",
                fold.point.alpha
            ));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::branch::StopReason;
    use crate::error::EngineError;

    /// An LPC point with the multiplier `at` on the step between two points with the
    /// multipliers `ends`, and the warnings of [`check_fold_coefficients`] on it.
    fn checked(ends: [f64; 2], at: f64) -> (Extras, Vec<String>) {
        let point = |mu: f64| Point {
            u: vec![],
            alpha: 0.25,
            tangent: vec![],
            eigenvalues: vec![(1.0, 0.0), (mu, 0.0)],
            tests: [0.0; 3],
            codim2: vec![],
            h: 0.0,
            newton_iters: 0,
            mesh: vec![],
        };
        let mut b = Branch {
            points: ends.map(point).to_vec(),
            specials: vec![SpecialPoint {
                label: "LPC".to_string(),
                index: 1,
                point: point(at),
                extras: Extras {
                    coefficient: Some(1.0),
                    ..Extras::default()
                },
            }],
            stop: StopReason::End,
            warnings: vec![],
        };
        check_fold_coefficients(&mut b);
        (b.specials.remove(0).extras, b.warnings)
    }

    // The multipliers of the FitzHugh-Nagumo canard on 20 intervals: below 0.5 on both sides.
    #[test]
    fn a_fold_whose_multiplier_stays_on_one_side_of_one_may_be_false() {
        for (ends, at) in [([0.32, 0.20], 0.25), ([3.0, 5.0], 4.0)] {
            let (extras, said) = checked(ends, at);
            assert_eq!((extras.coefficient, said.len()), (None, 1), "{said:?}");
            assert!(said[0].starts_with("LPC point at alpha = 0.25: no normal form"));
            assert!(said[0].ends_with("this LPC point may itself be false"));
        }
        // The multiplier passes 1 here, so only the coefficient goes.
        let (extras, said) = checked([0.32, 3.0], 0.9);
        assert_eq!((extras.coefficient, said.len()), (None, 1), "{said:?}");
        assert!(!said[0].contains("may itself be false"));
        // And here it is 1 at the point.
        let (extras, said) = checked([0.32, 3.0], 1.0);
        assert_eq!((extras.coefficient, said.len()), (Some(1.0), 0), "{said:?}");
    }

    /// The line x0 = `at`, in the two unknowns (x0, x1).
    struct Line {
        at: f64,
    }
    impl Problem for Line {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = x[0] - self.at;
            Ok(())
        }
        fn jacobian(&mut self, _x: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.copy_from_slice(&[1.0, 0.0]);
            Ok(())
        }
    }

    // A chord along x1 of length 1 from the origin. A curve beside it is on the step, and one
    // farther across than the chord is long is another part that the hyperplane also meets.
    #[test]
    fn a_solution_far_across_the_chord_is_not_on_the_step() {
        let (opts, go) = (Options::default(), AtomicBool::new(false));
        let found = |at| {
            correct_across(
                &mut Line { at },
                &[0.0, 0.0],
                &[0.0, 1.0],
                (0.5, 1.0),
                &opts,
                &go,
            )
            .map(|(x, _)| x)
        };
        assert_eq!(found(0.25), Some(vec![0.25, 0.5]));
        assert_eq!(found(100.0), None);
    }
}
