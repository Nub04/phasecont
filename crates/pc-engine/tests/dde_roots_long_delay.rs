//! Characteristic roots at long delays (SPEC section 8c, "A small residual at a long delay"):
//! far left of the axis the scale of the residual grows with `exp(-Re lambda tau)`, so a
//! value can pass the residual bound where `det Delta` has no zero.

// Test references may use the std functions; see clippy.toml.
#![allow(clippy::disallowed_methods)]

use pc_engine::{LinearDde, RootOptions, RootSet, characteristic_roots};

type Z = (f64, f64);

fn mul(a: Z, b: Z) -> Z {
    (a.0 * b.0 - a.1 * b.1, a.0 * b.1 + a.1 * b.0)
}

fn div(a: Z, b: Z) -> Z {
    let s = b.0.abs().max(b.1.abs());
    let c = (b.0 / s, b.1 / s);
    let n = (c.0 * c.0 + c.1 * c.1) * s;
    ((a.0 * c.0 + a.1 * c.1) / n, (a.1 * c.0 - a.0 * c.1) / n)
}

/// `det Delta` and its derivative at `l`, by elimination with partial pivoting of `Delta` and
/// the derivative of every entry.
fn det(p: &LinearDde, l: Z) -> (Z, Z) {
    let d = p.dim;
    let mut m = vec![((0.0, 0.0), (0.0, 0.0)); d * d];
    for r in 0..d {
        for c in 0..d {
            m[r * d + c].0 = (-p.a0[r * d + c], 0.0);
        }
        m[r * d + r].0 = (m[r * d + r].0.0 + l.0, m[r * d + r].0.1 + l.1);
        m[r * d + r].1 = (1.0, 0.0);
    }
    for (tau, a) in &p.delays {
        let size = (-l.0 * tau).exp();
        let e = (size * (l.1 * tau).cos(), -size * (l.1 * tau).sin());
        for i in 0..d * d {
            let (v, w) = &mut m[i];
            *v = (v.0 - a[i] * e.0, v.1 - a[i] * e.1);
            *w = (w.0 + tau * a[i] * e.0, w.1 + tau * a[i] * e.1);
        }
    }
    let (mut value, mut log_slope) = ((1.0, 0.0), (0.0, 0.0));
    for k in 0..d {
        let at = (k..d)
            .max_by(|&i, &j| {
                let size = |i: usize| m[i * d + k].0.0.hypot(m[i * d + k].0.1);
                size(i).total_cmp(&size(j))
            })
            .unwrap();
        if at != k {
            value = (-value.0, -value.1);
            for c in 0..d {
                m.swap(k * d + c, at * d + c);
            }
        }
        let (pivot, pivot_d) = m[k * d + k];
        if pivot == (0.0, 0.0) {
            return ((0.0, 0.0), (1.0, 0.0));
        }
        value = mul(value, pivot);
        let q = div(pivot_d, pivot);
        log_slope = (log_slope.0 + q.0, log_slope.1 + q.1);
        for i in k + 1..d {
            let (lead, lead_d) = m[i * d + k];
            let f = div(lead, pivot);
            let f_d = div(
                (lead_d.0 - mul(f, pivot_d).0, lead_d.1 - mul(f, pivot_d).1),
                pivot,
            );
            for c in k + 1..d {
                let (top, top_d) = m[k * d + c];
                let (v, w) = &mut m[i * d + c];
                let (a, b) = (mul(f_d, top), mul(f, top_d));
                *w = (w.0 - a.0 - b.0, w.1 - a.1 - b.1);
                let t = mul(f, top);
                *v = (v.0 - t.0, v.1 - t.1);
            }
        }
    }
    (value, mul(value, log_slope))
}

/// Whether Newton's method on `det Delta` from `l` ends on a zero within `1e-8 (1 + |l|)`.
fn has_zero_at(p: &LinearDde, l: Z) -> bool {
    let near = 1e-8 * (1.0 + l.0.hypot(l.1));
    let mut z = l;
    for _ in 0..40 {
        let (v, s) = det(p, z);
        if v == (0.0, 0.0) {
            return true;
        }
        let step = div(v, s);
        z = (z.0 - step.0, z.1 - step.1);
        if !(z.0 - l.0).hypot(z.1 - l.1).is_finite() || (z.0 - l.0).hypot(z.1 - l.1) > near {
            return false;
        }
        if step.0.hypot(step.1) <= 1e-12 * (1.0 + l.0.hypot(l.1)) {
            return true;
        }
    }
    false
}

fn listed(set: &RootSet) -> Vec<Z> {
    set.roots.iter().map(|r| (r.re, r.im)).collect()
}

fn count(list: &[Z], at: Z) -> usize {
    list.iter()
        .filter(|z| (z.0 - at.0).hypot(z.1 - at.1) <= 1e-9)
        .count()
}

/// Two states, of which only the first is read with a delay, one of them long.
fn long(a0: [f64; 4], tau: [f64; 2], first: [[f64; 2]; 2]) -> LinearDde {
    let column = |c: [f64; 2]| vec![c[0], 0.0, c[1], 0.0];
    LinearDde {
        dim: 2,
        a0: a0.to_vec(),
        delays: vec![(tau[0], column(first[0])), (tau[1], column(first[1]))],
    }
}

// At n = 4 the pseudospectral matrix is far too small for a delay of 285. Newton's method ran
// from two of its eigenvalues to values with a real part of -0.27 and -0.44, where the residual
// is below 1e-12 only because exp(-Re lambda tau) is above 1e30.
#[test]
fn a_value_without_a_zero_of_det_delta_is_not_listed_as_a_root() {
    let p = long(
        [-0.736348, 1.12048, 0.561785, -0.707614],
        [285.355, 1.65165],
        [[-0.338721, -1.1917], [-0.156302, -0.817663]],
    );
    let set = characteristic_roots(&p, &RootOptions { n: 4, re_min: -3.0 }).unwrap();
    let roots = listed(&set);
    for z in &roots {
        assert!(has_zero_at(&p, *z), "no zero of det Delta at {z:?}");
    }
    // The four roots that are there, as before.
    for re_im in [
        (0.0019013740999264, 0.0330641546711514),
        (0.0018933576827729, 0.0110214009472153),
    ] {
        for at in [re_im, (re_im.0, -re_im.1)] {
            assert!(has_zero_at(&p, at), "{at:?}");
            assert_eq!(count(&roots, at), 1, "{at:?} in {roots:?}");
        }
    }
    assert_eq!(roots.len(), 4, "{roots:?}");
    // The two pairs of eigenvalues that gave no root are on record.
    for (re, im) in [
        (-0.0125538923224, 0.0052925565736),
        (-0.0179898482126, 0.0319857603746),
    ] {
        let near = set
            .unrefined
            .iter()
            .any(|u| (u.0 - re).hypot(u.1 - im) <= 1e-9);
        assert!(near, "{re} + {im} i not in {:?}", set.unrefined);
    }
}

// A step of Newton's method on a singular matrix threw the iterate to 1.6e33, where the
// residual came out as 0 because the vector under- or overflowed.
#[test]
fn a_value_beyond_the_bound_of_the_roots_is_not_listed() {
    let p = LinearDde {
        dim: 3,
        a0: vec![
            -0.733316, -1.90138, 0.0, 0.0, -1.29376, -0.0227092, 0.0, 1.34852, -0.373184,
        ],
        delays: vec![
            (
                269.439,
                vec![-1.21974, 0.0, 0.0, 0.638092, 0.0, 0.0, 1.01683, 0.0, 0.0],
            ),
            (
                2.57532,
                vec![0.318283, 0.0, 0.0, -0.588339, 0.0, 0.0, 0.359731, 0.0, 0.0],
            ),
        ],
    };
    let set = characteristic_roots(&p, &RootOptions { n: 2, re_min: -1.5 }).unwrap();
    for z in listed(&set) {
        // A root has |lambda| <= |A_0| + sum |A_j| exp(-Re lambda tau_j).
        assert!(z.0 < 0.0 || z.0.hypot(z.1) < 10.0, "{z:?} listed");
        assert!(has_zero_at(&p, z), "no zero of det Delta at {z:?}");
    }
    assert_eq!(count(&listed(&set), (0.005988971588140, 0.0)), 1);
    // The eigenvalue with a positive real part that gave no root is on record.
    assert!(
        set.unrefined
            .iter()
            .any(|u| (u.0 - 0.2830938155954).abs() <= 1e-9 && u.1 == 0.0),
        "{:?}",
        set.unrefined
    );
}

// `x_2' = -1.46494 x_2 - ...` does not feed back, so -1.46494 is a root with the vector e_2.
// Its residual is exactly 0 and `Delta` there holds entries of 1e203, so the circle around it
// decides, and it has to get through those entries.
#[test]
fn a_root_far_left_at_a_long_delay_stays() {
    let p = long(
        [0.177521, 0.0, -1.94946, -1.46494],
        [320.068, 4.38887],
        [[-1.68077, -0.533747], [0.395236, 0.399382]],
    );
    let set = characteristic_roots(
        &p,
        &RootOptions {
            n: 20,
            re_min: -3.0,
        },
    )
    .unwrap();
    let roots = listed(&set);
    assert_eq!(count(&roots, (-1.46494, 0.0)), 1, "{roots:?}");
    for z in &roots {
        assert!(has_zero_at(&p, *z), "no zero of det Delta at {z:?}");
    }
}
