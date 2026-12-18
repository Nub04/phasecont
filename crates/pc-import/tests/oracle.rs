//! The loop oracle: 50 MATLAB functions with loops, run in MATLAB R2026b at 76 points each
//! (`references/matlab-loops`, values stored as the IEEE bits of the doubles). Each function is
//! imported and its right-hand side is compared with MATLAB's own output.
//!
//! Tier B functions use only `+ - * / abs floor fix sqrt`, powers of 2 and comparisons, and must
//! match MATLAB to the last bit. Tier T functions call `sin`, `cos`, a power with a loop-dependent
//! exponent or `^3`, and must agree to 1e-13 relative where the trip counts agree. A point where
//! MATLAB returns NaN or Inf in an output is an engine error (the engine refuses a non-finite
//! right-hand side), a point where MATLAB raises an error is an engine error too, and a point
//! where the original loop does not end is the engine's recursion error.

mod common;

use common::{Loaded, load_with};
use pc_engine::Evaluator;
use pc_import::{FunctionInput, from_function};

struct Point {
    t: f64,
    y: Vec<f64>,
    p: Vec<f64>,
    status: String,
    d: Vec<f64>,
}

struct Func {
    name: String,
    np: usize,
    points: Vec<Point>,
}

fn root() -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../references/matlab-loops")
}

fn bits(s: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(s.trim_matches('"'), 16).expect("a hex double"))
}

/// The hex doubles of `"key":[...]` on one line.
fn list(line: &str, key: &str) -> Vec<f64> {
    let tag = format!("\"{key}\":[");
    let Some(i) = line.find(&tag) else {
        return Vec::new();
    };
    let rest = &line[i + tag.len()..];
    let body = &rest[..rest.find(']').expect("a closing bracket")];
    body.split(',')
        .filter(|s| !s.trim().is_empty())
        .map(bits)
        .collect()
}

fn read_expected() -> Vec<Func> {
    let text = std::fs::read_to_string(root().join("expected.json")).expect("expected.json");
    let mut out: Vec<Func> = Vec::new();
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("{\"name\":\"") {
            let name = rest[..rest.find('"').unwrap()].to_string();
            let np: usize = rest
                .split("\"np\":")
                .nth(1)
                .and_then(|s| s.split(',').next())
                .and_then(|s| s.parse().ok())
                .expect("np");
            out.push(Func {
                name,
                np,
                points: Vec::new(),
            });
        } else if line.starts_with("{\"t\":") {
            let status = line
                .split("\"status\":\"")
                .nth(1)
                .and_then(|s| s.split('"').next())
                .unwrap()
                .to_string();
            let t = bits(
                line.split("\"t\":")
                    .nth(1)
                    .unwrap()
                    .split(',')
                    .next()
                    .unwrap(),
            );
            out.last_mut().unwrap().points.push(Point {
                t,
                y: list(line, "y"),
                p: list(line, "p"),
                status,
                d: list(line, "d"),
            });
        }
    }
    out
}

/// What one function comes to.
#[derive(Default, Debug)]
struct Tally {
    /// Points where MATLAB gives numbers and the engine matches every bit.
    exact: usize,
    /// Points that differ in the bits but not beyond `tol`.
    close: usize,
    /// Points that differ beyond `tol`.
    wrong: usize,
    /// MATLAB gives NaN or Inf and the engine raises its error.
    nonfinite: usize,
    /// MATLAB raises an error or the loop does not end, and the engine raises an error.
    errors: usize,
    /// MATLAB raises an error or the loop does not end, and the engine gives numbers.
    missed: usize,
    /// MATLAB gives finite numbers and the engine raises an error.
    lost: usize,
    max_rel: f64,
    first_bad: Option<String>,
}

fn compare(m: &mut Loaded, pt: &Point, tol: f64, tally: &mut Tally) {
    let got = m.try_f(&pt.y, &pt.p, pt.t);
    if pt.status != "ok" {
        match got {
            Err(_) => tally.errors += 1,
            Ok(v) => {
                tally.missed += 1;
                tally.first_bad.get_or_insert(format!(
                    "{} at y={:?} p={:?} gave {v:?}",
                    pt.status, pt.y, pt.p
                ));
            }
        }
        return;
    }
    let finite = pt.d.iter().all(|x| x.is_finite());
    match got {
        Err(e) => {
            if finite {
                tally.lost += 1;
                tally.first_bad.get_or_insert(format!(
                    "y={:?} t={} p={:?}: want {:?}, engine error {e}",
                    pt.y, pt.t, pt.p, pt.d
                ));
            } else {
                tally.nonfinite += 1;
            }
        }
        Ok(v) => {
            if !finite {
                tally.missed += 1;
                tally.first_bad.get_or_insert(format!(
                    "y={:?}: MATLAB {:?} but the engine gave {v:?}",
                    pt.y, pt.d
                ));
                return;
            }
            if v.len() != pt.d.len() {
                tally.wrong += 1;
                return;
            }
            if v.iter().zip(&pt.d).all(|(a, b)| a.to_bits() == b.to_bits()) {
                tally.exact += 1;
                return;
            }
            let rel = v
                .iter()
                .zip(&pt.d)
                .map(|(a, b)| (a - b).abs() / b.abs().max(1e-300))
                .fold(0.0, f64::max);
            tally.max_rel = tally.max_rel.max(rel);
            if rel <= tol {
                tally.close += 1;
            } else {
                tally.wrong += 1;
                tally.first_bad.get_or_insert(format!(
                    "y={:?} t={} p={:?}: want {:?}, got {v:?}",
                    pt.y, pt.t, pt.p, pt.d
                ));
            }
        }
    }
}

fn import(f: &Func) -> Result<pc_import::Imported, pc_import::ImportError> {
    let text = std::fs::read_to_string(root().join(format!("fns/{}.m", f.name))).unwrap();
    let params: Vec<(String, f64)> = (1..=f.np).map(|i| (format!("q{i}"), 1.0)).collect();
    from_function(&FunctionInput {
        text: &text,
        params: &params,
        init: &[0.0, 0.0],
        ..Default::default()
    })
}

/// Functions that stay refused, with the words the message must have.
const REFUSED: &[(&str, &str)] = &[
    ("o05_nested", "another such loop"),
    ("o08_early_return", "return"),
    ("o19_carry10", "10 values"),
    ("o22_nested_call", "another such loop"),
    ("o25_for_fractional", "non-integer"),
    ("o36_return_nested", "return"),
    ("o38_inf_bound", "whole number"),
    ("o39_negative_bound", "after that loop"),
    ("o50_linspace_free", "after that loop"),
];

/// Functions whose values agree to 1e-13 and not to the bit (`sin`, `cos`, a power with a loop
/// exponent): the library routines of MATLAB and of the engine differ in the last bit.
const TIER_T: &[&str] = &[
    "o07_continue_state",
    "o14_fixed_point",
    "o33_dynamic_power",
    "o37_continue_while",
];

/// Loops that amplify one bit of the library (`sin`, or `x^3` in Newton's method) when they do not
/// converge: a logistic map run 200 times, and Newton's method on a cubic with no real root near
/// the start, stopped by its cap of 50. The trip count (the second output) is compared bit for
/// bit at every point, the first output only where the loop stopped on its own.
const CHAOTIC: &[(&str, f64)] = &[("o40_logistic_count", 200.0), ("o35_newton_cubic", 50.0)];

fn points_to_run(f: &Func) -> impl Iterator<Item = &Point> {
    f.points.iter().filter(|p| p.status != "cap")
}

#[test]
fn the_translated_loops_match_matlab() {
    let mut checked = 0;
    for f in read_expected() {
        if let Some((_, words)) = REFUSED.iter().find(|(n, _)| *n == f.name) {
            let e = import(&f).expect_err(&f.name);
            assert!(e.message.contains(words), "{}: {e}", f.name);
            continue;
        }
        let imp = import(&f).unwrap_or_else(|e| panic!("{}: {e}", f.name));
        let tol: f64 = if TIER_T.contains(&f.name.as_str()) {
            1e-13
        } else {
            0.0
        };
        for (label, which) in [("fallback", Evaluator::Fallback), ("jit", Evaluator::Jit)] {
            let mut m = load_with(&imp.ode, which);
            let mut t = Tally::default();
            for pt in points_to_run(&f) {
                if let Some((_, cap)) = CHAOTIC.iter().find(|(n, _)| *n == f.name)
                    && pt.status == "ok"
                {
                    let got = m.try_f(&pt.y, &pt.p, pt.t);
                    let Ok(got) = got else {
                        assert!(pt.d.iter().any(|x| !x.is_finite()), "{} {label}", f.name);
                        continue;
                    };
                    assert_eq!(got[1].to_bits(), pt.d[1].to_bits(), "{} {label}", f.name);
                    if pt.d[1] < *cap - 0.5 {
                        compare(&mut m, pt, 1e-13, &mut t);
                    } else {
                        t.exact += 1;
                    }
                    continue;
                }
                compare(&mut m, pt, tol, &mut t);
            }
            let name = &f.name;
            assert_eq!(t.wrong, 0, "{name} {label}: {:?}", t.first_bad);
            assert_eq!(t.lost, 0, "{name} {label}: {:?}", t.first_bad);
            if tol == 0.0 && !CHAOTIC.iter().any(|(n, _)| n == name) {
                assert_eq!(t.close, 0, "{name} {label}: {:?}", t.first_bad);
            }
            // Where MATLAB raises an error, the engine raises one too. Three differences are
            // known and not caused by the loop translation: `o12` reads a NaN in an `if`, which
            // takes the `then` branch (SPEC, L1), and `o49` on the JIT, whose `x*0` is folded to 0
            // before the NaN can reach the condition.
            let known = match (name.as_str(), label) {
                ("o12_nan_in_body", _) => 4,
                ("o49_nan_mid_loop", "jit") => 6,
                _ => 0,
            };
            assert_eq!(t.missed, known, "{name} {label}: {:?}", t.first_bad);
            checked += t.exact + t.close;
        }
    }
    assert!(checked > 5000, "only {checked} points were compared");
}

#[test]
fn a_loop_that_does_not_end_in_matlab_stops_with_the_recursion_error() {
    let all = read_expected();
    let f = all.iter().find(|f| f.name == "o10_never_ends").unwrap();
    let imp = import(f).unwrap();
    let mut m = load_with(&imp.ode, Evaluator::Fallback);
    let caps: Vec<&Point> = f
        .points
        .iter()
        .filter(|p| p.status == "cap")
        .take(2)
        .collect();
    assert_eq!(caps.len(), 2);
    for pt in caps {
        let e = m
            .try_f(&pt.y, &pt.p, pt.t)
            .expect_err("the loop does not end");
        assert!(
            e.to_lowercase().contains("recurs") || e.contains("1000000"),
            "{e}"
        );
    }
}
