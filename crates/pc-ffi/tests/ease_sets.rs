//! The `sets` key of `model_info`, through the table from `pc_api_v1()`.

use std::ffi::{CStr, c_char};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};
use serde_json::{Value, json};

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

/// Frees the model when the test ends.
struct Mod(u64);

impl Drop for Mod {
    fn drop(&mut self) {
        assert_eq!((api().free_handle)(self.0), 0);
    }
}

fn take_string(p: *mut c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    let s = unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_owned();
    unsafe { (api().free_string)(p) };
    Some(s)
}

fn model(text: &str) -> Mod {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc =
        unsafe { (api().model_from_ode)(text.as_ptr().cast(), text.len(), &mut id, &mut diag) };
    take_string(diag);
    assert_eq!(rc, 0, "{}", last_error());
    Mod(id)
}

fn sets(text: &str) -> Value {
    let m = model(text);
    let mut s: *mut c_char = ptr::null_mut();
    assert_eq!(unsafe { (api().model_info)(m.0, &mut s) }, 0);
    let v: Value = serde_json::from_str(&take_string(s).unwrap()).unwrap();
    v["sets"].clone()
}

/// The entries of the only set of a model with parameters `a` and `b` and the state `x`.
fn entries(set: &str) -> Vec<(String, String, Option<f64>)> {
    let v = sets(&format!("par a=1,b=2\nx'=-a*x+b\n{set}\ndone\n"));
    assert_eq!(v.as_array().map(Vec::len), Some(1), "{v}");
    v[0]["values"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| {
            (
                e["name"].as_str().unwrap().to_owned(),
                e["text"].as_str().unwrap().to_owned(),
                e["value"].as_f64(),
            )
        })
        .collect()
}

fn e(name: &str, text: &str, value: Option<f64>) -> (String, String, Option<f64>) {
    (name.to_owned(), text.to_owned(), value)
}

#[test]
fn a_model_without_a_set_has_an_empty_list() {
    assert_eq!(sets("x'=-x\ndone\n"), json!([]));
}

#[test]
fn the_sets_are_listed_in_file_order_with_the_names_the_model_uses() {
    let v = sets(
        "par Alpha=1, total=3\nX'=-alpha*x\nset Fast {ALPHA=5,x=2}\nset slow {total=2,dt=0.5,zz=1}\n\
         set none {}\ndone\n",
    );
    assert_eq!(
        v,
        json!([
            {"name": "Fast", "values": [
                {"name": "Alpha", "text": "5", "value": 5.0},
                {"name": "X", "text": "2", "value": 2.0},
            ]},
            {"name": "slow", "values": [
                {"name": "total", "text": "2", "value": 2.0},
                {"name": "dt", "text": "0.5", "value": 0.5},
                {"name": "zz", "text": "1", "value": 1.0},
            ]},
            {"name": "none", "values": []},
        ])
    );
}

#[test]
fn a_value_is_given_only_for_one_number() {
    assert_eq!(
        entries("set s {a=2*3,b=pi,a=b,b=1/4,a=(3),b=1e999,a=--3}"),
        [
            e("a", "2*3", None),
            e("b", "pi", None),
            e("a", "b", None),
            e("b", "1/4", None),
            e("a", "(3)", None),
            e("b", "1e999", None),
            e("a", "--3", None),
        ]
    );
    assert_eq!(
        entries("set s {a=+5,b=-1.5e1,a=5.,b=.5}"),
        [
            e("a", "+5", Some(5.0)),
            e("b", "-1.5e1", Some(-15.0)),
            e("a", "5.", Some(5.0)),
            e("b", ".5", Some(0.5)),
        ]
    );
}

#[test]
fn an_entry_that_xppaut_does_not_read_has_no_value() {
    // XPPAUT 8.5.2 ignores an entry with a blank next to `=` (probe `set-blank`).
    assert_eq!(
        entries("set s {a = 5, b= 6, a =7,b=8}"),
        [
            e("a", "5", None),
            e("b", "6", None),
            e("a", "7", None),
            e("b", "8", Some(8.0)),
        ]
    );
    // A tab next to `=` is read, and a tab alone does not end an entry (probe `set-tab`).
    assert_eq!(
        entries("set s {a\t=\t5\tb=7}"),
        [e("a", "5", Some(5.0)), e("b", "7", None)]
    );
    assert_eq!(
        entries("set s {a=5,\tb=7}"),
        [e("a", "5", Some(5.0)), e("b", "7", Some(7.0))]
    );
}

#[test]
fn a_semicolon_and_a_continued_line_separate_entries() {
    let both = [e("a", "5", Some(5.0)), e("b", "7", Some(7.0))];
    assert_eq!(entries("set s {a=5;b=7}"), both);
    assert_eq!(entries("set s {a=5;b=7;}"), both);
    assert_eq!(entries("set s {a=5, \\\nb=7}"), both);
    assert_eq!(entries("set s {a=5 b=7}"), both);
}

#[test]
fn a_repeated_set_name_gives_two_blocks() {
    let v = sets("par a=1\nx'=-a*x\nset s {a=5}\nset s {a=7}\ndone\n");
    assert_eq!(v[0]["name"], "s");
    assert_eq!(v[1]["name"], "s");
    assert_eq!(v[0]["values"][0]["value"], 5.0);
    assert_eq!(v[1]["values"][0]["value"], 7.0);
}

/// An array block copies its `set` line, so the spans of the copies point at one text.
#[test]
fn a_set_in_an_array_block_is_listed_for_each_copy() {
    let v = sets("par a1=1, a2=2\nx'=-x\n%[1..2]\nset s[j] {a[j]=5, b=[j]}\n%\ndone\n");
    assert_eq!(
        v,
        json!([
            {"name": "s1", "values": [
                {"name": "a1", "text": "5", "value": 5.0},
                {"name": "b", "text": "[j]", "value": null},
            ]},
            {"name": "s2", "values": [
                {"name": "a2", "text": "5", "value": 5.0},
                {"name": "b", "text": "[j]", "value": null},
            ]},
        ])
    );
}

#[test]
fn separators_before_and_between_entries_are_read() {
    let both = vec![e("a", "5", Some(5.0)), e("b", "7", Some(7.0))];
    for set in [
        "set s {a=5 ; b=7}",
        "set s {;a=5;b=7}",
        "set s {, a=5, ;b=7}",
    ] {
        assert_eq!(entries(set), both, "{set}");
    }
    assert_eq!(entries("set s {, a=5}"), vec![e("a", "5", Some(5.0))]);
    assert_eq!(entries("set s {;}"), vec![]);
}
