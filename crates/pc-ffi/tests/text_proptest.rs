//! Item 8 of the model-file safety list through the C ABI (advisor ruling of 2026-12-05, not
//! owner approval): random model texts go through `model_from_ode`, `model_compile` and
//! `free_handle`, the calls `phasecont.Model` makes. A text gives a model or a model error,
//! never a panic or an internal error, with at most `MAX_ABI_DIAGNOSTICS` diagnostics that
//! agree with the return code, and a model compiles, gives a model error, or gives exactly
//! the refusal that `model_info` reported as `compile_refusal` before the compile. The clean
//! models are plain ODEs, delay models, models that read a table, models with an array block,
//! and maps. A third property
//! holds the floods found by hand on 2026-12-05: over array lines and `%[1..K]` blocks of up
//! to 1999 copies and names of up to 3999 bytes, no diagnostic message, note or note list and
//! no `last_error` grows with the copy count (each goes red with its fix switched off).

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::parse::MAX_ABI_DIAGNOSTICS;
use pckern::{PcApiV1, pc_api_v1};
use proptest::prelude::*;
use serde_json::Value;

/// Return codes of `pckern.h`. For these texts and options `model_from_ode` gives `PC_OK`
/// or `PC_ERR_MODEL`, and `model_compile` with "jit" or "fallback" gives those two or the
/// refusal that `model_info` reports as `compile_refusal`.
const PC_OK: i32 = 0;
const PC_ERR_MODEL: i32 = 5;

/// The `compile_refusal` of `model_info` for the model `id`: its code and message, or `None`.
fn reported_refusal(id: u64) -> Option<(i32, String)> {
    let mut out: *mut c_char = ptr::null_mut();
    assert_eq!(unsafe { (api().model_info)(id, &mut out) }, PC_OK);
    let v: Value = serde_json::from_str(&take_string(out).expect("info")).unwrap();
    let r = &v["compile_refusal"];
    assert!(r.is_null() || r.is_object(), "compile_refusal {r}");
    r.is_object().then(|| {
        (
            r["code"].as_i64().expect("a code") as i32,
            r["message"].as_str().expect("a message").to_owned(),
        )
    })
}

fn api() -> &'static PcApiV1 {
    let p = pc_api_v1();
    if p.is_null() {
        panic!("pc_api_v1 returned NULL");
    } else {
        unsafe { &*p }
    }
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
/// The same without `t`, for half of the delay models: one that reads `t` is refused.
const W_LEAVES_NO_T: &[&str] = &["x", "y", "p", "q", "1", "0.5", "2"];
const LEAVES_NO_T: &[&str] = &["x", "y", "p", "q", "1", "0.5", "2", "w"];

/// Kinds of the clean model: a plain ODE, one with a delay term, one that reads a table, one
/// with an array block of three more states, and a map.
#[derive(Clone, Copy, Debug)]
enum Kind {
    Plain,
    Delay,
    Table,
    Array,
    Map,
}

const KINDS: &[Kind] = &[
    Kind::Plain,
    Kind::Delay,
    Kind::Table,
    Kind::Array,
    Kind::Map,
];

/// The clean model of `pc-engine/tests/text_proptest.rs` in one of the kinds above, with up
/// to two generator lines put in at random places.
fn clean_text() -> impl Strategy<Value = String> {
    (
        prop::sample::select(KINDS),
        (formula(W_LEAVES), formula(LEAVES), formula(LEAVES)),
        (
            formula(W_LEAVES_NO_T),
            formula(LEAVES_NO_T),
            formula(LEAVES_NO_T),
        ),
        any::<bool>(),
        prop::collection::vec((line(), any::<prop::sample::Index>()), 0..3),
    )
        .prop_map(|(kind, with_t, no_t, pick, extra)| {
            let (w, fx, fy) = if matches!(kind, Kind::Delay) && pick {
                no_t
            } else {
                with_t
            };
            let mut lines = vec![
                "par p=1.5, q=-0.25".to_owned(),
                "f(u)=u*u-1".to_owned(),
                format!("w={w}"),
            ];
            match kind {
                Kind::Plain => {
                    lines.push(format!("x'={fx}"));
                    lines.push(format!("y'={fy}"));
                }
                Kind::Delay => {
                    lines.push("par tau=0.5".to_owned());
                    lines.push(format!("x'={fx}-0.1*delay(x,tau)"));
                    lines.push(format!("y'={fy}"));
                }
                Kind::Table => {
                    lines.push("table tb % 5 0 1 sin(t)+1".to_owned());
                    lines.push(format!("x'={fx}+tb(y)"));
                    lines.push(format!("y'={fy}"));
                }
                Kind::Array => {
                    lines.push(format!("x'={fx}"));
                    lines.push(format!("y'={fy}"));
                    lines.push("z[1..3]'=-z[j]+x".to_owned());
                }
                Kind::Map => {
                    lines.push(format!("x(t+1)={fx}"));
                    lines.push(format!("y(t+1)={fy}"));
                }
            }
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
    // The refusal `model_info` reports before any compile is the one `model_compile` gives,
    // with the same code and message, for both evaluators; without one, `model_compile`
    // builds the model or gives a model error of the evaluator.
    let refusal = reported_refusal(id);
    for opts in [None, Some(r#"{"evaluator":"fallback"}"#)] {
        let c = opts.map(|s| CString::new(s).unwrap());
        let p = c.as_ref().map_or(ptr::null(), |c| c.as_ptr());
        let rc = unsafe { (api().model_compile)(id, p) };
        let msg = last_error();
        match &refusal {
            Some((code, message)) => prop_assert!(
                rc == *code && msg == *message,
                "model_compile({:?}) gave {}: {}, where model_info reported {}: {}, for {:?}",
                opts,
                rc,
                msg,
                code,
                message,
                text
            ),
            None => prop_assert!(
                rc == PC_OK || rc == PC_ERR_MODEL,
                "model_compile({:?}) gave {}: {}, with no refusal reported, for {:?}",
                opts,
                rc,
                msg,
                text
            ),
        }
        if rc != PC_OK {
            prop_assert!(!msg.is_empty());
        }
    }
    prop_assert_eq!((api().free_handle)(id), PC_OK);
    Ok(true)
}

/// Array lines whose copies each add to the diagnostics or the lowering errors: an undeclared
/// long name read by every copy, a ring through the copies, copies that read both neighbors,
/// `ran` in every copy, a bad `delay` in every copy, declared long state names, a `%[1..K]`
/// block that reads two undeclared long names, one template that reads two, a random
/// formula whose leaf `Q` reads an undeclared long name, long state names declared twice,
/// a call with the wrong number of arguments (a builtin or a user function) or to an
/// undeclared long-named function in every copy, and a block of `par`, `init` and `global`
/// heads on long names.
#[derive(Clone, Copy, Debug)]
enum Flood {
    Undeclared,
    Ring,
    Neighbors,
    Ran,
    BadDelay,
    LongStates,
    Block,
    TwoNames,
    Formula,
    Twice,
    Arity,
    Heads,
}

const FLOODS: &[Flood] = &[
    Flood::Undeclared,
    Flood::Ring,
    Flood::Neighbors,
    Flood::Ran,
    Flood::BadDelay,
    Flood::LongStates,
    Flood::Block,
    Flood::TwoNames,
    Flood::Formula,
    Flood::Twice,
    Flood::Arity,
    Flood::Heads,
];

/// Leaves of the formula of `Flood::Formula`; `Q` becomes the long name.
const FLOOD_LEAVES: &[&str] = &["x", "1", "0.5", "Q"];

/// One to three flood lines with up to 1999 copies each and names of up to 3999 bytes.
fn flood_text() -> impl Strategy<Value = String> {
    prop::collection::vec(
        (
            prop::sample::select(FLOODS),
            1usize..2000,
            prop_oneof![1usize..8, 61usize..4000],
            formula(FLOOD_LEAVES),
        ),
        1..4,
    )
    .prop_map(|lines| {
        let mut out = vec!["x'=-x".to_owned()];
        for (i, (kind, k, len, f)) in lines.into_iter().enumerate() {
            let first = char::from(b'a' + i as u8);
            let name: String = std::iter::once(first)
                .chain(std::iter::repeat_n('n', len - 1))
                .collect();
            let other: String = std::iter::once(char::from(b'q' + i as u8))
                .chain(std::iter::repeat_n('m', len - 1))
                .collect();
            match kind {
                Flood::Undeclared => out.push(format!("y{i}[1..{k}]'=-y{i}[j]+{name}[j]")),
                Flood::Ring => {
                    out.push(format!("{name}0={name}{k}"));
                    out.push(format!("{name}[1..{k}]={name}[j-1]"));
                }
                Flood::Neighbors => out.push(format!("{name}[1..{k}]={name}[j-1]+{name}[j+1]")),
                Flood::Ran => out.push(format!("y{i}[1..{k}]'=ran(1)")),
                Flood::BadDelay => {
                    out.push("par tau=1".to_owned());
                    out.push(format!("y{i}[1..{k}]'=-delay(y{i}[j]+1,tau)"));
                }
                Flood::LongStates => out.push(format!("{name}[1..{k}]'=-{name}[j]")),
                Flood::Block => {
                    out.push(format!("%[1..{k}]"));
                    out.push(format!("y{i}[j]'=-y{i}[j]+{name}[j]"));
                    out.push(format!("aux w{i}[j]={other}[j]"));
                    out.push("%".to_owned());
                }
                Flood::TwoNames => out.push(format!("y{i}[1..{k}]'=-y{i}[j]+{name}[j]*{other}[j]")),
                Flood::Formula => {
                    let body = f.replace('Q', &format!("{name}[j]"));
                    out.push(format!("y{i}[1..{k}]'={body}"));
                }
                Flood::Twice => {
                    out.push(format!("{name}[1..{k}]'=-{name}[j]"));
                    out.push(format!("{name}[1..{k}]'=-{name}[j]"));
                }
                Flood::Arity => {
                    let call = match k % 3 {
                        0 => format!("sin(y{i}[j],{name}[j])"),
                        1 => {
                            out.push(format!("f{i}(u)=u"));
                            format!("f{i}(y{i}[j],{name}[j])")
                        }
                        _ => format!("{name}(y{i}[j])"),
                    };
                    out.push(format!("y{i}[1..{k}]'={call}"));
                }
                Flood::Heads => {
                    out.push(format!("y{i}[1..{k}]'=-y{i}[j]"));
                    out.push(format!("%[1..{k}]"));
                    out.push(format!("par {name}[j]=1"));
                    out.push(format!("init {other}[j]=1"));
                    out.push(format!("global 1 y{i}[j]-{name}[j] {{y{i}[j]=0}}"));
                    out.push("%".to_owned());
                }
            }
        }
        out.join("\n") + "\ndone\n"
    })
}

/// The most bytes of one diagnostic message or note, and of `last_error` past the joined
/// lowering errors: none of them may grow with the copies of an array line.
const FLOOD_MESSAGE_MAX: usize = 2048;
const FLOOD_NOTE_MAX: usize = 512;

/// The floods found by hand on 2026-12-05 as a property (advisor ruling, not owner approval):
/// no message, note list or `last_error` grows with the copy count.
fn flood_check(text: &str) -> Result<(), TestCaseError> {
    let mut id = 99u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, &mut diag) };
    prop_assert!(
        rc == PC_OK || rc == PC_ERR_MODEL,
        "rc {}: {}",
        rc,
        last_error()
    );
    if rc == PC_ERR_MODEL {
        let msg = last_error();
        prop_assert!(
            msg.len() <= pc_ir::MAX_JOINED_BYTES + 64,
            "last_error of {} bytes: {:.200}",
            msg.len(),
            msg
        );
    }
    let d: Value = serde_json::from_str(&take_string(diag).expect("diagnostics")).unwrap();
    for e in d["diagnostics"].as_array().unwrap() {
        let m = e["message"].as_str().unwrap();
        prop_assert!(
            m.len() <= FLOOD_MESSAGE_MAX,
            "message of {} bytes: {:.200}",
            m.len(),
            m
        );
        let notes = e["notes"].as_array().unwrap();
        prop_assert!(
            notes.len() <= pc_ode::check::MAX_CYCLE_NAMES + 2,
            "{} notes on {:.200}",
            notes.len(),
            m
        );
        for n in notes {
            let n = n["message"].as_str().unwrap();
            prop_assert!(
                n.len() <= FLOOD_NOTE_MAX,
                "note of {} bytes: {:.200}",
                n.len(),
                n
            );
        }
    }
    if rc == PC_OK {
        prop_assert_eq!((api().free_handle)(id), PC_OK);
    }
    Ok(())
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

    #[test]
    fn no_diagnostic_or_error_grows_with_the_copies_of_an_array_line(text in flood_text()) {
        flood_check(&text)?;
    }
}
