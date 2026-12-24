//! `besseli(n,x)`, the modified Bessel function `I_n(x)`, and `besselis(n,x)`, which is
//! `exp(-|x|) I_n(x)`, through whole models, with the DAG `eval` and the `Fallback` evaluator.
//! The reference values come from the series DLMF 10.25.2 summed in 113-bit precision. The
//! JIT, AOT and tape paths are tested in `pc-jit`, `pc-codegen` and `pc-ensemble`.

use pc_ir::eval::{eval, eval_entry};
use pc_ir::{Entry, EntryKind, Fallback, IrModel, Slot, lower};
use pc_ode::{MapLoader, Severity, SourceMap, load};

/// `(order, x, I_n(x), exp(-|x|) I_n(x))`.
// 17 digits, so that each is the exact double.
#[allow(clippy::excessive_precision)]
const VALUES: [(f64, f64, f64, f64); 18] = [
    (0.0, 1.0, 1.2660658777520084, 0.46575960759364043),
    (0.0, 0.001, 1.0000002500000156, 0.99900074958351559),
    (1.0, 2.0, 1.5906368546373291, 0.21526928924893765),
    (1.0, 0.5, 0.25789430539089631, 0.1564208031848717),
    (2.0, 3.0, 2.2452124409299512, 0.11178254529695816),
    (5.0, 0.25, 2.549761644988279e-07, 1.985756365762305e-07),
    (20.0, 1.0, 3.9668359858190202e-25, 1.4593174056818686e-25),
    (1.0, -2.0, -1.5906368546373291, -0.21526928924893765),
    (3.0, -7.5, -142.06144236359168, -0.07857196337195986),
    (0.0, 30.0, 781672297823.97754, 0.073145946482237295),
    (4.0, 45.0, 1.7407752681462042e+18, 0.049830015496293623),
    (20.0, 100.0, 1.4483461256427172e+41, 0.0053879576269663275),
    (20.0, 650.0, 2.2502395887492083e+280, 0.011503116650638492),
    (0.0, 700.0, 1.5295933476718737e+302, 0.015081295651531358),
    (6.0, 39.5, 5735367046557264.0, 0.040172529793374247),
    (
        1000.0,
        710.0,
        2.161184719822479e+34,
        9.6740813924809279e-275,
    ),
    (
        200.0,
        28.5,
        2.0125428839164627e-144,
        8.4401936088715087e-157,
    ),
    // exp(713) alone is larger than the largest double.
    (0.0, 713.0, 6.7051282636709964e+307, 0.014943127187904973),
];

/// `(order, x, d/dx I_n(x), d/dx exp(-|x|) I_n(x))`.
#[allow(clippy::excessive_precision)]
const SLOPES: [(f64, f64, f64, f64); 6] = [
    (0.0, 1.5, 0.98166642857790753, -0.14839422163323265),
    (1.0, -2.5, 2.2831526459346438, -0.019172067731570437),
    (2.0, 4.0, 6.5483704660623969, 0.0023110872932817755),
    (5.0, -0.75, 0.00042568147725146433, 0.00017119525350384578),
    (0.0, 60.0, 5.8447515883904678e+24, -0.00043191898458112284),
    (3.0, 500.0, 2.4799061928609375e+215, -1.7375539567485593e-05),
];

fn build(src: &str) -> (IrModel, pc_ode::Loaded) {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    let ir = match lower(&l.expanded, &l.info) {
        Ok(m) => m,
        Err(e) => panic!("lower failed: {e:?}"),
    };
    (ir, l)
}

fn model(f: &str) -> String {
    format!("par n=1\ninit x=1\nx'={f}(n,x)\ndone\n")
}

/// One entry at `(n, x)` through the DAG `eval` and the `Fallback` evaluator, which must give
/// the same bits. `p` is `[n, t]`.
fn both(ir: &mut IrModel, fb: &Fallback, kind: &EntryKind, x: f64, n: f64) -> f64 {
    let e: Entry = ir.entry(kind).expect("entry");
    let dirs = match kind {
        EntryKind::Dir(slots) => vec![1.0; slots.len()],
        _ => Vec::new(),
    };
    let mut dag = [f64::MAX];
    // `eval_entry` is what a stored derivative is: a slope of 0 is +0 there.
    eval_entry(&ir.dag, &e, &[x], &[n, 0.0], &dirs, &mut dag);
    let mut other = [f64::MIN];
    fb.eval(kind, &[x], &[n, 0.0], &dirs, &mut other);
    assert!(
        dag[0].to_bits() == other[0].to_bits() || (dag[0].is_nan() && other[0].is_nan()),
        "{kind:?} n={n} x={x}: dag {:?} fallback {:?}",
        dag[0],
        other[0]
    );
    dag[0]
}

fn close(got: f64, want: f64, tol: f64, what: &str) {
    assert!(
        (got - want).abs() <= tol * want.abs(),
        "{what}: got {got:e}, want {want:e}"
    );
}

#[test]
fn values_match_the_series() {
    for (f, scaled) in [("besseli", false), ("besselis", true)] {
        let (mut ir, l) = build(&model(f));
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        for (n, x, plain, exp_scaled) in VALUES {
            let want = if scaled { exp_scaled } else { plain };
            let got = both(&mut ir, &fb, &EntryKind::F, x, n);
            // 1000 and 200 are far above the orders that the recurrence was measured for.
            let tol = if n > 20.0 { 2e-14 } else { 4e-15 };
            close(got, want, tol, &format!("{f}({n},{x})"));
        }
    }
}

/// XPPAUT 8.5.2 truncates the order toward zero and returns 0 for a negative order. The
/// values at a negative `x` follow `I_n(-x) = (-1)^n I_n(x)` (DLMF 10.34.1).
#[test]
fn orders_and_arguments_as_xppaut_reads_them() {
    for f in ["besseli", "besselis"] {
        let (mut ir, l) = build(&model(f));
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        let mut at = |n: f64, x: f64| both(&mut ir, &fb, &EntryKind::F, x, n);
        assert_eq!(at(1.5, 2.0).to_bits(), at(1.0, 2.0).to_bits(), "{f}");
        assert_eq!(at(2.999999, 2.0).to_bits(), at(2.0, 2.0).to_bits(), "{f}");
        assert_eq!(at(-0.999, 2.0).to_bits(), at(0.0, 2.0).to_bits(), "{f}");
        for n in [-1.0, -1.5, -2.0, -20.0, -10000.0] {
            for x in [-2.0, 0.0, 0.5, 700.0] {
                assert_eq!(at(n, x).to_bits(), 0, "{f}({n},{x})");
            }
        }
        for n in [10001.0, -10001.0, 1e300, f64::INFINITY, f64::NAN] {
            assert!(at(n, 1.0).is_nan(), "{f}({n},1)");
        }
        for n in [0.0, 1.0, -1.0, 10000.0] {
            assert!(at(n, f64::NAN).is_nan(), "{f}({n},NaN)");
        }
        assert_eq!(at(0.0, 0.0), 1.0, "{f}");
        assert_eq!(at(0.0, -0.0), 1.0, "{f}");
        assert_eq!(at(3.0, 0.0), 0.0, "{f}");
    }
}

#[test]
fn infinite_and_huge_arguments() {
    let (mut ir, l) = build(&model("besseli"));
    let fb = Fallback::new(&l.expanded, &l.info, &ir);
    assert_eq!(both(&mut ir, &fb, &EntryKind::F, 714.0, 0.0), f64::INFINITY);
    assert_eq!(
        both(&mut ir, &fb, &EntryKind::F, f64::INFINITY, 2.0),
        f64::INFINITY
    );
    assert_eq!(
        both(&mut ir, &fb, &EntryKind::F, f64::NEG_INFINITY, 1.0),
        f64::NEG_INFINITY
    );
    assert_eq!(both(&mut ir, &fb, &EntryKind::F, 1e300, 5.0), f64::INFINITY);
    let (mut ir, l) = build(&model("besselis"));
    let fb = Fallback::new(&l.expanded, &l.info, &ir);
    assert_eq!(both(&mut ir, &fb, &EntryKind::F, f64::INFINITY, 2.0), 0.0);
    // 1 / sqrt(2 pi x) is the leading term of DLMF 10.40.1.
    let got = both(&mut ir, &fb, &EntryKind::F, 1e300, 5.0);
    close(got, 3.989422804014327e-151, 4e-15, "besselis(5,1e300)");
}

/// `d/dx I_n = (I_{n-1} + I_{n+1}) / 2` (DLMF 10.29.1), and `besselis` adds the slope of
/// `exp(-|x|)`. A negative order is the constant 0.
#[test]
fn x_derivative_matches_the_series() {
    for (f, scaled) in [("besseli", false), ("besselis", true)] {
        let (mut ir, l) = build(&model(f));
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        for (n, x, plain, exp_scaled) in SLOPES {
            let want = if scaled { exp_scaled } else { plain };
            let got = both(&mut ir, &fb, &EntryKind::JacU, x, n);
            // The scaled slope is a small difference of values near 1 / sqrt(2 pi x).
            let tol = if scaled {
                1e-14 * (1.0 + 4.0 * x.abs())
            } else {
                4e-15
            };
            close(got, want, tol, &format!("d {f}({n},x) at {x}"));
        }
        // The order 0 has the slope I_1, not I_1 / 2.
        let d0 = both(&mut ir, &fb, &EntryKind::JacU, 0.0, 0.0);
        assert_eq!(d0, 0.0, "{f}");
        let d1 = both(&mut ir, &fb, &EntryKind::JacU, 0.0, 1.0);
        assert_eq!(d1, 0.5, "{f}");
        for n in [-1.0, -2.0, -7.0] {
            for x in [-2.0, 0.0, 3.0] {
                let d = both(&mut ir, &fb, &EntryKind::JacU, x, n);
                assert_eq!(d, 0.0, "d {f}({n},x) at {x}");
            }
        }
        // The order n + 1 is past the cap at n = 10000, as for besselj.
        assert!(both(&mut ir, &fb, &EntryKind::JacU, 100.0, 10000.0).is_nan());
        assert!(both(&mut ir, &fb, &EntryKind::JacU, 100.0, 9999.0).is_finite());
    }
}

/// Second and third derivatives against central differences of the one below, for `x` on both
/// sides of 0 and away from the kink of `besselis`.
#[test]
fn higher_derivatives_match_finite_differences() {
    let dir = |k: usize| EntryKind::Dir(vec![Slot::U; k]);
    for f in ["besseli", "besselis"] {
        let (mut ir, l) = build(&model(f));
        let fb = Fallback::new(&l.expanded, &l.info, &ir);
        for n in [0.0, 1.0, 2.0, 5.0, -3.0] {
            for x in [-3.5, -0.7, 0.9, 12.0] {
                let h = 1e-5;
                for k in [2, 3] {
                    let low = if k == 2 { EntryKind::JacU } else { dir(2) };
                    let up = both(&mut ir, &fb, &low, x + h, n);
                    let down = both(&mut ir, &fb, &low, x - h, n);
                    let got = both(&mut ir, &fb, &dir(k), x, n);
                    let fd = (up - down) / (2.0 * h);
                    let scale = up.abs().max(got.abs()).max(1e-3);
                    assert!(
                        (got - fd).abs() <= 1e-6 * scale,
                        "d{k} {f}({n},x) at {x}: {got} vs {fd}"
                    );
                }
            }
        }
    }
}

/// The order has no tangent: a model whose order is a state has a zero column for it.
#[test]
fn the_order_has_no_derivative() {
    for f in ["besseli", "besselis"] {
        let (mut ir, _) = build(&format!("a'={f}(a,x)\nx'=a\ndone\n"));
        let e = ir.entry(&EntryKind::JacU).expect("entry");
        let mut out = vec![f64::MAX; e.outputs.len()];
        eval(&ir.dag, &e.outputs, &[1.5, 2.0], &[0.0], &[], &mut out);
        assert_eq!(out[0], 0.0, "{f}: d/da");
        assert!(out.iter().all(|v| v.is_finite()), "{f}: {out:?}");
    }
}

/// A call of `besseli` or `besselis` runs a recurrence of about 20 steps for each order, and
/// up to about 100 at a low order, so the work of a table formula is weighed by both.
#[test]
fn a_table_formula_weighs_them_by_the_order() {
    for f in ["besseli", "besselis"] {
        let evals = |order: &str| {
            let src = format!("table a % 1000 1 20 {f}({order},t)\nx'=-x+a(x)\ndone\n");
            build(&src).0.stats.table_evals
        };
        // Live nodes: the constant order and t, one unit each, and the call.
        assert_eq!(evals("0"), 1000 * (2 + 100), "{f}");
        assert_eq!(evals("50"), 1000 * (2 + 1100), "{f}");
        assert_eq!(evals("-50"), 1000 * (2 + 1100), "{f}");
    }
}

/// Huge arguments: every order to 40, many points in each decade and both signs. From `|x|`
/// of 1000 up `I_n(x)` is above the largest number, and `exp(-|x|) I_n(x)` falls as
/// `1 / sqrt(2 pi |x|)`.
#[test]
fn every_huge_argument_is_infinite_or_small() {
    use pc_ir::math::{besseli, besselis};
    let mut xs: Vec<f64> = Vec::new();
    for decade in 3..=307 {
        for step in 0..97 {
            xs.push((1.0 + f64::from(step) * 0.092_783) * 10f64.powi(decade));
        }
    }
    xs.extend([1e308, f64::MAX.next_down(), f64::MAX]);
    for n in 0..=40u32 {
        let order = f64::from(n);
        let mut last = f64::INFINITY;
        for &x in &xs {
            let sign = if n & 1 == 1 { -1.0 } else { 1.0 };
            assert_eq!(besseli(order, x), f64::INFINITY, "besseli({n},{x:e})");
            assert_eq!(
                besseli(order, -x),
                sign * f64::INFINITY,
                "besseli({n},{:e})",
                -x
            );
            let s = besselis(order, x);
            // It rises until x is near n^2, 1600 here, and falls from there.
            let limit = if x > 2000.0 { last } else { 1.0 };
            assert!(s > 0.0 && s <= limit, "besselis({n},{x:e}) = {s:e}");
            assert_eq!(besselis(order, -x), sign * s, "besselis({n},{:e})", -x);
            last = s;
        }
    }
}

/// From about `x = 713.3` the sum `I_{k-1} + I_{k+1}` is above the largest number while the
/// slope, half of it, is not. The references come from the series in 113-bit precision.
#[test]
fn the_slope_of_besseli_is_finite_as_long_as_its_value_is() {
    #[allow(clippy::excessive_precision)]
    const EDGE: [(f64, f64, f64); 4] = [
        (0.0, 713.5, 1.104_326_513_679_595_2e308),
        (1.0, 713.9, 1.645_848_140_260_170_4e308),
        (2.0, 713.5, 1.101_237_499_835_703_8e308),
        (5.0, 713.9, 1.618_433_387_789_886e308),
    ];
    let (mut ir, l) = build(&model("besseli"));
    let fb = Fallback::new(&l.expanded, &l.info, &ir);
    for (n, x, want) in EDGE {
        let got = both(&mut ir, &fb, &EntryKind::JacU, x, n);
        close(got, want, 4e-14, &format!("d besseli({n},x) at {x}"));
        let sign = if n == 1.0 || n == 5.0 { 1.0 } else { -1.0 };
        let got = both(&mut ir, &fb, &EntryKind::JacU, -x, n);
        close(
            got,
            sign * want,
            4e-14,
            &format!("d besseli({n},x) at -{x}"),
        );
        let second = EntryKind::Dir(vec![Slot::U, Slot::U]);
        let d2 = both(&mut ir, &fb, &second, x, n);
        assert!(d2 > 0.99 * want && d2 < 1.01 * want, "d2 {n} {x}: {d2:e}");
    }
    // Where the slope itself is above the largest number it stays infinite.
    for x in [714.0, 1e19, f64::INFINITY] {
        assert_eq!(
            both(&mut ir, &fb, &EntryKind::JacU, x, 0.0),
            f64::INFINITY,
            "at {x}"
        );
    }
}

/// Where `(I_{k-1} + I_{k+1}) / 2`, added first, is finite, the slope is exactly that number,
/// down to the values below the smallest normal one.
#[test]
fn the_slope_of_besseli_is_the_halved_sum_elsewhere() {
    use pc_ir::math::besseli;
    let (mut ir, l) = build(&model("besseli"));
    let fb = Fallback::new(&l.expanded, &l.info, &ir);
    let mut xs: Vec<f64> = (0..=1426).map(|i| 0.5 * f64::from(i)).collect();
    xs.extend((1..=330).flat_map(|d| [1.3, 7.9].map(|m| m * 10f64.powi(-d))));
    xs.extend([713.2, 713.3, 713.4, f64::MIN_POSITIVE, 5e-324]);
    for n in 0..=40u32 {
        let n = f64::from(n);
        let lower = if n == 0.0 { 1.0 } else { n - 1.0 };
        for &x in &xs {
            for x in [x, -x] {
                let old = (besseli(lower, x) + besseli(n + 1.0, x)) * 0.5;
                let got = both(&mut ir, &fb, &EntryKind::JacU, x, n);
                if old.is_finite() {
                    // A stored slope of 0 is +0, also where the sum is -0.
                    let want = if old == 0.0 { 0.0 } else { old };
                    assert_eq!(got.to_bits(), want.to_bits(), "n={n} x={x:e}");
                }
            }
        }
    }
}

/// An aux quantity of the name leaves the builtin callable, as in XPPAUT 8.5.2.
#[test]
fn an_aux_quantity_of_the_name_calls_the_builtin() {
    let (mut ir, l) = build("init x=1\nx'=-x\naux besseli=besseli(0,x)\ndone\n");
    let fb = Fallback::new(&l.expanded, &l.info, &ir);
    // `p` is `[t]`: the model has no parameter.
    let e = ir.entry(&EntryKind::Aux).expect("entry");
    let (mut dag, mut other) = ([f64::MAX], [f64::MIN]);
    eval(&ir.dag, &e.outputs, &[1.0], &[0.0], &[], &mut dag);
    fb.eval(&EntryKind::Aux, &[1.0], &[0.0], &[], &mut other);
    assert_eq!(dag[0].to_bits(), other[0].to_bits());
    close(dag[0], 1.2660658777520084, 1e-15, "aux besseli at x = 1");
}
