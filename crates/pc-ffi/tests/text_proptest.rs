//! Item 8 of the model-file safety list through the C ABI (advisor ruling of 2026-12-05, not
//! owner approval): random model texts go through `model_from_ode`, `model_compile` and
//! `free_handle`, the calls `phasecont.Model` makes. A text gives a model or a model error,
//! never a panic or an internal error, with at most `MAX_ABI_DIAGNOSTICS` diagnostics that
//! agree with the return code, and a model compiles or is refused with a model error.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::parse::MAX_ABI_DIAGNOSTICS;
use pckern::{PcApiV1, pc_api_v1};
use proptest::prelude::*;
use serde_json::Value;

/// Return codes of `pckern.h`.
const PC_OK: i32 = 0;
const PC_ERR_MODEL: i32 = 5;
const PC_ERR_UNSUPPORTED_MODEL: i32 = 13;

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    assert!(!p.is_null());
    unsafe { &*p }
}

fn last_error() -> String {
    let p = (api().last_error)();
    assert!(!p.is_null());
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn take_string(p: *mut c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    let s = unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_owned();
    unsafe { (api().free_string)(p) };
    Some(s)
}

/// Heads of statements, as in the line generator of `pc-ode/tests/robust.rs`.
const HEADS: &[&str] = &[
    "x'=",
    "y'=",
    "par p=",
    "par p=1, q=",
    "aux a=",
    "init x=",
    "f(u)=",
    "g(u,v)=",
    "w=",
    "x[1..3]'=",
    "z[j]=",
    "number n=",
    "x(t+1)=",
    "@ total=",
    "table tb % 3 0 1 ",
    "global 1 x-1 {x=0}",
    "#include inc.ode",
    "wiener ",
    "set s {p=2}",
    "#",
];

/// Pieces of formulas, as in `pc-ode/tests/robust.rs`.
const BODY: &[&str] = &[
    "x", "y", "p", "q", "u", "v", "t", "j", "a", "n", "tb(", "f(", "g(", "1", "0.5", "1e309", "+",
    "-", "*", "/", "^", "(", ")", ",", "sin(", "besselj(", "delay(", "heav(", "[j]", "[j-1]",
    "if(", ")then(", ")else(", "<", "&", " ",
];

/// A line of the generator of `pc-ode/tests/robust.rs`: a head and up to 11 pieces.
fn line() -> impl Strategy<Value = String> {
    (
        prop::sample::select(HEADS),
        prop::collection::vec(prop::sample::select(BODY), 0..12),
    )
        .prop_map(|(head, body)| format!("{head}{}", body.concat()))
}

/// Up to eight lines, one of them repeated up to 1299 times so that some texts carry more
/// diagnostics than the ABI passes, and an optional `done`.
fn lines() -> impl Strategy<Value = String> {
    (
        prop::collection::vec(line(), 0..8),
        line(),
        0usize..1300,
        any::<bool>(),
    )
        .prop_map(|(mut ls, rep, n, done)| {
            ls.extend(std::iter::repeat_n(rep, n));
            if done {
                ls.push("done".to_owned());
            }
            ls.join("\n") + "\n"
        })
}

/// A well-formed formula over `leaves`, as in `pc-engine/tests/text_proptest.rs`.
fn formula(leaves: &'static [&'static str]) -> impl Strategy<Value = String> {
    let leaf = prop::sample::select(leaves).prop_map(str::to_owned);
    leaf.prop_recursive(4, 24, 3, |inner| {
        prop_oneof![
            (
                inner.clone(),
                prop::sample::select(&["+", "-", "*", "/", "^", "<"][..]),
                inner.clone()
            )
                .prop_map(|(a, op, b)| format!("({a}{op}{b})")),
            (
                prop::sample::select(&["sin", "exp", "ln", "sqrt", "abs", "heav", "atan"][..]),
                inner.clone()
            )
                .prop_map(|(f, a)| format!("{f}({a})")),
            (inner.clone(), inner.clone(), inner.clone())
                .prop_map(|(c, a, b)| format!("if({c})then({a})else({b})")),
            inner.clone().prop_map(|a| format!("f({a})")),
            (inner.clone(), inner.clone()).prop_map(|(a, b)| format!("max({a},{b})")),
        ]
    })
}

const W_LEAVES: &[&str] = &["x", "y", "p", "q", "t", "1", "0.5", "2"];
const LEAVES: &[&str] = &["x", "y", "p", "q", "t", "1", "0.5", "2", "w"];

/// The clean model of `pc-engine/tests/text_proptest.rs`, with up to two generator lines put
/// in at random places.
fn clean_text() -> impl Strategy<Value = String> {
    (
        formula(W_LEAVES),
        formula(LEAVES),
        formula(LEAVES),
        prop::collection::vec((line(), any::<prop::sample::Index>()), 0..3),
    )
        .prop_map(|(w, fx, fy, extra)| {
            let mut lines = vec![
                "par p=1.5, q=-0.25".to_owned(),
                "f(u)=u*u-1".to_owned(),
                format!("w={w}"),
                format!("x'={fx}"),
                format!("y'={fy}"),
            ];
            for (l, at) in extra {
                let k = at.index(lines.len() + 1);
                lines.insert(k, l);
            }
            lines.join("\n") + "\ndone\n"
        })
}

/// Runs `text` through the ABI and checks the properties of the module comment. Returns
/// whether the text gave a model.
fn check(text: &str) -> Result<bool, TestCaseError> {
    let mut id = 99u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, &mut diag) };
    prop_assert!(
        rc == PC_OK || rc == PC_ERR_MODEL,
        "model_from_ode gave {}: {}, for {:?}",
        rc,
        last_error(),
        text
    );
    let d: Value = match take_string(diag) {
        Some(s) => serde_json::from_str(&s).expect("the diagnostics are JSON"),
        None => {
            prop_assert!(false, "no diagnostics for {:?}", text);
            unreachable!()
        }
    };
    let list = d["diagnostics"].as_array().expect("a diagnostics list");
    let omitted = d["omitted"].as_u64().expect("an omitted count") as usize;
    prop_assert!(
        list.len() <= MAX_ABI_DIAGNOSTICS,
        "{} diagnostics",
        list.len()
    );
    prop_assert!(omitted == 0 || list.len() == MAX_ABI_DIAGNOSTICS);
    let errors = d["summary"]["errors"].as_u64().expect("an error count") as usize;
    let warnings = d["summary"]["warnings"].as_u64().expect("a warning count") as usize;
    prop_assert!(
        list.len() + omitted >= errors + warnings,
        "{} + {} diagnostics for {} errors and {} warnings",
        list.len(),
        omitted,
        errors,
        warnings
    );
    let n_lines = text.lines().count() as u64 + 1;
    for e in list {
        let at = |k: &str| e[k].as_u64().unwrap_or(0);
        prop_assert!(
            (1..=n_lines).contains(&at("line")) && at("col") >= 1,
            "position of {} in {:?}",
            e,
            text
        );
        prop_assert!(
            (at("end_line"), at("end_col")) >= (at("line"), at("col")),
            "range of {}",
            e
        );
    }
    if rc == PC_ERR_MODEL {
        prop_assert_eq!(id, 0);
        prop_assert!(!last_error().is_empty());
        return Ok(false);
    }
    prop_assert_eq!(errors, 0, "a model with errors, for {:?}", text);
    prop_assert_ne!(id, 0);
    for opts in [None, Some(r#"{"evaluator":"fallback"}"#)] {
        let c = opts.map(|s| CString::new(s).unwrap());
        let p = c.as_ref().map_or(ptr::null(), |c| c.as_ptr());
        let rc = unsafe { (api().model_compile)(id, p) };
        prop_assert!(
            rc == PC_OK || rc == PC_ERR_MODEL || rc == PC_ERR_UNSUPPORTED_MODEL,
            "model_compile({:?}) gave {}: {}, for {:?}",
            opts,
            rc,
            last_error(),
            text
        );
        if rc != PC_OK {
            prop_assert!(!last_error().is_empty());
        }
    }
    prop_assert_eq!((api().free_handle)(id), PC_OK);
    Ok(true)
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]

    #[test]
    fn any_text_gives_a_model_or_a_model_error_with_capped_diagnostics(text in lines()) {
        check(&text)?;
    }

    #[test]
    fn a_clean_text_gives_a_model_that_compiles_or_a_model_error(text in clean_text()) {
        check(&text)?;
    }
}
