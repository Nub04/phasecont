//! `import` through the table from `pc_api_v1()`: SBML and MATLAB text become `.ode` text that
//! `model_from_ode` accepts. The models are our own.

use std::ffi::{CStr, CString, c_char};
use std::ptr;

use pckern::{PcApiV1, pc_api_v1};
use serde_json::{Value, json};

const BAD_ARG: i32 = 2;
const MODEL: i32 = 5;

const SBML: u32 = 1;
const MATLAB: u32 = 2;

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

/// Returns (code, parsed JSON result or None when the slot stayed NULL).
fn import(format: u32, bytes: &[u8], opts: Option<&str>) -> (i32, Option<Value>) {
    let c = opts.map(|s| CString::new(s).unwrap());
    let p = c.as_ref().map_or(ptr::null(), |c| c.as_ptr());
    // A pre-set pointer proves the slot is cleared.
    let mut out = 0x10 as *mut c_char;
    let rc = unsafe { (api().import)(format, bytes.as_ptr().cast(), bytes.len(), p, &mut out) };
    let v = take_string(out).map(|s| serde_json::from_str(&s).unwrap());
    (rc, v)
}

fn matlab(text: &str, opts: Value) -> (i32, Option<Value>) {
    import(MATLAB, text.as_bytes(), Some(&opts.to_string()))
}

/// Feeds `.ode` text to `model_from_ode`; returns the code.
fn parses(ode: &str) -> i32 {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc = unsafe { (api().model_from_ode)(ode.as_ptr().cast(), ode.len(), &mut id, &mut diag) };
    take_string(diag);
    if rc == 0 {
        assert_eq!((api().free_handle)(id), 0);
    }
    rc
}

const DECAY: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\
    <sbml xmlns=\"http://www.sbml.org/sbml/level3/version1/core\" level=\"3\" version=\"1\">\
    <model id=\"m\"><listOfCompartments>\
    <compartment id=\"C\" size=\"2\" constant=\"true\"/></listOfCompartments>\
    <listOfSpecies><species id=\"S\" compartment=\"C\" initialConcentration=\"4\" \
    hasOnlySubstanceUnits=\"false\" boundaryCondition=\"false\" constant=\"false\"/></listOfSpecies>\
    <listOfParameters><parameter id=\"k\" value=\"0.5\" constant=\"true\"/></listOfParameters>\
    <listOfReactions><reaction id=\"R\" reversible=\"false\" fast=\"false\">\
    <listOfReactants><speciesReference species=\"S\" stoichiometry=\"1\" constant=\"true\"/>\
    </listOfReactants><kineticLaw>\
    <math xmlns=\"http://www.w3.org/1998/Math/MathML\"><apply><times/><ci>k</ci><ci>S</ci></apply></math>\
    </kineticLaw></reaction></listOfReactions></model></sbml>";

#[test]
fn matlab_handle_gives_ode_text_the_parser_accepts() {
    let opts = json!({
        "params": [{"name": "w", "value": 2.0}, {"name": "c", "value": 0.1}],
        "state_names": ["u", "v"],
        "init": [1.0, 0.0],
        "title": "oscillator"
    });
    let (rc, v) = matlab("@(t,x,p) [x(2); -p(1)^2*x(1) - p(2)*x(2)]", opts);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    assert_eq!(v["ok"], true);
    let ode = v["ode"].as_str().unwrap();
    assert!(ode.contains("u'"), "{ode}");
    assert!(v["warnings"].is_array());
    assert_eq!(parses(ode), 0, "{ode}");
}

#[test]
fn matlab_captures_and_single_element_lists_follow_jsonencode() {
    // jsonencode writes a one-element array as the bare item.
    let opts = json!({
        "captures": {"name": "a", "value": 1.5},
        "state_names": "x",
        "init": 2.0
    });
    let (rc, v) = matlab("@(t,x) -a*x(1)", opts);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    assert_eq!(parses(v["ode"].as_str().unwrap()), 0);
}

#[test]
fn sbml_decay_gives_ode_text_the_parser_accepts() {
    let (rc, v) = import(SBML, DECAY.as_bytes(), None);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    assert_eq!(v["ok"], true);
    let ode = v["ode"].as_str().unwrap();
    assert_eq!(parses(ode), 0, "{ode}");
    // Empty options are the same as none.
    let (rc, v2) = import(SBML, DECAY.as_bytes(), Some("{}"));
    assert_eq!(rc, 0);
    assert_eq!(v2.unwrap()["ode"], v["ode"]);
}

#[test]
fn refused_model_returns_model_code_and_the_error_object() {
    let (rc, v) = matlab(
        "@(t,x) -k*x(1)",
        json!({"state_names": ["x"], "init": [1.0]}),
    );
    assert_eq!(rc, MODEL);
    let v = v.expect("the failure JSON is returned");
    assert_eq!(v["ok"], false);
    assert_eq!(v["error"]["id"], "phasecont:import:undeclared");
    assert_eq!(v["error"]["kind"], "undeclared");
    assert!(v["error"]["message"].as_str().unwrap().contains('k'));
    assert!(last_error().starts_with(v["error"]["message"].as_str().unwrap()));
}

#[test]
fn missing_initial_value_is_not_defaulted() {
    let (rc, v) = matlab("@(t,x) -x(1)", json!({"state_names": ["x"]}));
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["error"]["kind"], "missingValue");
}

#[test]
fn refusal_with_a_position_carries_line_and_col() {
    let text = "function dydt = f(t, y)\n\
                dydt = zeros(1, 1);\n\
                switch 1\n\
                case 1\n\
                dydt(1) = dydt(1) - y(1);\n\
                end\n\
                end\n";
    let (rc, v) = matlab(text, json!({"state_names": ["a"], "init": [1.0]}));
    assert_eq!(rc, MODEL);
    let e = &v.unwrap()["error"];
    assert_eq!(e["kind"], "unsupported");
    assert!(e["line"].as_u64().is_some(), "{e}");
    assert!(e["col"].as_u64().is_some(), "{e}");
}

#[test]
fn sbml_event_is_refused_by_name() {
    let events = DECAY.replace(
        "</listOfReactions>",
        "</listOfReactions><listOfEvents><event id=\"e\" useValuesFromTriggerTime=\"true\">\
         <trigger initialValue=\"true\" persistent=\"true\">\
         <math xmlns=\"http://www.w3.org/1998/Math/MathML\"><true/></math></trigger>\
         </event></listOfEvents>",
    );
    let (rc, v) = import(SBML, events.as_bytes(), None);
    assert_eq!(rc, MODEL);
    let e = &v.unwrap()["error"];
    assert_eq!(e["id"], "phasecont:import:unsupported");
    assert!(e["message"].as_str().unwrap().contains("event"), "{e}");
}

#[test]
fn malformed_xml_is_an_xml_error() {
    let (rc, v) = import(SBML, b"<sbml><model>", None);
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["error"]["id"], "phasecont:import:xml");
}

#[test]
fn bad_arguments_are_bad_arg_and_leave_the_slot_null() {
    // Unknown format.
    let (rc, v) = import(9, b"x", None);
    assert_eq!(rc, BAD_ARG);
    assert!(v.is_none());
    assert!(last_error().contains("format"), "{}", last_error());

    // Unknown option key.
    let (rc, v) = matlab("@(t,x) -x(1)", json!({"nope": 1}));
    assert_eq!(rc, BAD_ARG);
    assert!(v.is_none());
    assert!(last_error().contains("nope"), "{}", last_error());

    // SBML takes no options.
    let (rc, v) = import(SBML, DECAY.as_bytes(), Some("{\"init\":[1]}"));
    assert_eq!(rc, BAD_ARG);
    assert!(v.is_none());

    // Options that are not JSON, or not an object.
    assert_eq!(matlab_raw("@(t,x) -x(1)", "not json").0, BAD_ARG);
    assert_eq!(matlab_raw("@(t,x) -x(1)", "[1,2]").0, BAD_ARG);

    // A value that is not a finite number (jsonencode writes NaN as null).
    let (rc, _) = matlab(
        "@(t,x) -x(1)",
        json!({"state_names": ["x"], "init": [null]}),
    );
    assert_eq!(rc, BAD_ARG);

    // MATLAB text that is not UTF-8.
    let (rc, v) = import(MATLAB, &[0x40, 0x28, 0xff, 0xfe], None);
    assert_eq!(rc, BAD_ARG);
    assert!(v.is_none());
}

fn matlab_raw(text: &str, opts: &str) -> (i32, Option<Value>) {
    import(MATLAB, text.as_bytes(), Some(opts))
}

#[test]
fn null_pointers_are_rejected() {
    let t = api();
    // NULL result slot.
    let rc = unsafe {
        (t.import)(
            MATLAB,
            b"x".as_ptr().cast(),
            1,
            ptr::null(),
            ptr::null_mut(),
        )
    };
    assert_eq!(rc, BAD_ARG);
    // NULL bytes with a length.
    let mut out: *mut c_char = ptr::null_mut();
    let rc = unsafe { (t.import)(MATLAB, ptr::null(), 4, ptr::null(), &mut out) };
    assert_eq!(rc, BAD_ARG);
    assert!(out.is_null());
}

#[test]
fn empty_input_is_an_import_error_not_a_crash() {
    let (rc, v) = import(SBML, b"", None);
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["ok"], false);
    let (rc, v) = import(MATLAB, b"", None);
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["ok"], false);
}

#[test]
fn oversize_input_is_bad_arg() {
    let big = vec![b' '; 17 * 1024 * 1024 + 1];
    let (rc, v) = import(SBML, &big, None);
    assert_eq!(rc, BAD_ARG);
    assert!(v.is_none());
}

#[test]
fn deep_nesting_is_an_error_and_no_panic_crosses() {
    let deep = format!("@(t,x) {}x(1){}", "(".repeat(20_000), ")".repeat(20_000));
    let (rc, v) = matlab(&deep, json!({"state_names": ["x"], "init": [1.0]}));
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["ok"], false);

    let xml = format!("{}{}", "<a>".repeat(50_000), "</a>".repeat(50_000));
    let (rc, v) = import(SBML, xml.as_bytes(), None);
    assert_eq!(rc, MODEL);
    assert_eq!(v.unwrap()["ok"], false);
}

#[test]
fn every_failure_kind_has_an_import_id() {
    let cases: [(&str, Value, &str); 3] = [
        (
            "@(t,x) mod(x(1), 2)",
            json!({"state_names": ["x"], "init": [1.0]}),
            "unsupported",
        ),
        (
            "@(t,x) -(x(1)",
            json!({"state_names": ["a"], "init": [1.0]}),
            "syntax",
        ),
        (
            "@(t,x) [x(2); -x(1)]",
            json!({"state_names": ["a"], "init": [1.0, 0.0]}),
            "mismatch",
        ),
    ];
    for (text, opts, kind) in cases {
        let (rc, v) = matlab(text, opts);
        assert_eq!(rc, MODEL, "{text}");
        let e = &v.unwrap()["error"];
        assert_eq!(e["kind"], kind, "{text}: {e}");
        assert_eq!(e["id"], format!("phasecont:import:{kind}"));
    }
}

#[test]
fn matlab_functions_entry_and_captured_as_params_parse() {
    let text = "function d = f(t, y)\n d = sq(y(1))*k;\nend\n";
    let opts = json!({
        "captures": [{"name": "k", "value": 0.5}, {"name": "A", "value": [1, 2], "orient": "row"}],
        "functions": [{"name": "sq", "kind": "file", "file": "sq.m",
                       "text": "function r = sq(x)\n r = x*x;\nend\n"}],
        "entry": "f",
        "captured_as_params": true,
        "state_names": "x",
        "init": 1.0
    });
    let (rc, v) = matlab(text, opts);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    let ode = v["ode"].as_str().unwrap();
    assert!(ode.contains("par k=0.5"), "{ode}");
    assert_eq!(parses(ode), 0, "{ode}");

    // A list of names, a handle that was captured, and an alias.
    let opts = json!({
        "captures": {"name": "n", "value": 2.0, "class": "logical"},
        "functions": [
            {"name": "g", "kind": "anonymous", "text": "@(x) c*x",
             "captures": {"name": "c", "value": 3.0}},
            {"name": "h", "kind": "alias", "target": "g"}
        ],
        "captured_as_params": ["g_c"],
        "state_names": "x",
        "init": 1.0
    });
    let (rc, v) = matlab("@(t,x) h(x(1)) + n", opts);
    assert_eq!(rc, 0, "{}", last_error());
    assert!(v.unwrap()["ode"].as_str().unwrap().contains("par g_c=3"));
}

#[test]
fn an_error_in_one_of_your_own_files_carries_the_file() {
    let opts = json!({
        "functions": [{"name": "h", "kind": "file", "file": "h.m",
                       "text": "function r = h(x)\n r = 1;\n r = r + wat(x);\nend\n"}],
        "state_names": "x",
        "init": 1.0
    });
    let (rc, v) = matlab("@(t,x) h(x(1))", opts);
    assert_eq!(rc, MODEL);
    let e = &v.unwrap()["error"];
    assert_eq!(e["kind"], "unsupported");
    assert_eq!(e["file"], "h.m");
    assert_eq!(e["line"], 3);
    assert!(e["message"].as_str().unwrap().contains("wat"));
}

#[test]
fn bad_new_keys_are_bad_arg_and_the_unknown_key_message_lists_them() {
    let bad = [
        json!({"functions": [{"name": "h", "kind": "file"}]}),
        json!({"functions": [{"kind": "file", "text": "x"}]}),
        json!({"functions": [{"name": "h", "kind": "weird", "text": "x"}]}),
        json!({"functions": [{"name": "h", "kind": "alias"}]}),
        json!({"functions": [{"name": "h", "kind": "file", "text": "x", "nope": 1}]}),
        json!({"functions": 5}),
        json!({"captured_as_params": 3}),
        json!({"captured_as_params": [1]}),
        json!({"entry": 4}),
        json!({"captures": {"name": "a", "value": 1, "orient": "diag"}}),
        json!({"captures": {"name": "a", "value": 1, "class": "int8"}}),
    ];
    for opts in bad {
        let (rc, v) = matlab("@(t,x) -x(1)", opts.clone());
        assert_eq!(rc, BAD_ARG, "{opts}");
        assert!(v.is_none(), "{opts}");
    }
    let (rc, _) = matlab("@(t,x) -x(1)", json!({"nope": 1}));
    assert_eq!(rc, BAD_ARG);
    let msg = last_error();
    for key in ["entry", "captured_as_params", "functions"] {
        assert!(msg.contains(key), "{msg}");
    }
}

#[test]
fn oversize_options_are_bad_arg() {
    let big = format!("{{\"title\":\"{}\"}}", "a".repeat(9 << 20));
    assert_eq!(matlab_raw("@(t,x) -x(1)", &big).0, BAD_ARG);
}

#[test]
fn a_request_without_the_new_keys_gives_the_1_0_0_text() {
    let opts = json!({"captures": {"name": "a", "value": 1.5}, "state_names": "x", "init": 2.0});
    let (rc, v) = matlab("@(t,x) -a*x(1)", opts);
    assert_eq!(rc, 0);
    assert_eq!(
        v.unwrap()["ode"].as_str().unwrap(),
        "# imported from MATLAB\ninit x=2\nx'=((-1.5)*x)\ndone\n"
    );
}

/// Depths multiply: a call at the left leaf of a long sum, many calls deep, under nested `if`s.
/// Each limit alone is tested in pc-import. Here the whole shape runs on the import thread, and
/// the result is an import or a `tooLarge` refusal, never an aborted process.
#[test]
fn combined_depth_gives_an_answer_and_does_not_overflow_the_stack() {
    let n = 24;
    let sum = " + 1".repeat(190);
    let mut funcs = Vec::new();
    for i in 1..=n {
        let body = if i < n {
            format!("c{}(x){sum}", i + 1)
        } else {
            format!("x{sum}")
        };
        let text = format!(
            "function r = c{i}(x)\n if x > {i}\n  if x > {}\n   r = {body};\n  else\n   r = {body};\n  end\n else\n  r = {body};\n end\nend\n",
            i + 1
        );
        funcs.push(json!({"name": format!("c{i}"), "kind": "file", "file": format!("c{i}.m"), "text": text}));
    }
    let opts = json!({"functions": funcs, "state_names": "x", "init": 1.0});
    let (rc, v) = matlab("@(t,y) c1(y(1))", opts);
    if rc != 0 {
        assert_eq!(rc, MODEL, "{}", last_error());
        assert_eq!(v.unwrap()["error"]["kind"], "tooLarge");
    }
}

#[test]
fn duplicate_function_names_in_the_request_are_refused() {
    let f = json!({"name": "g", "kind": "file", "file": "g.m",
                   "text": "function r = g(x)\n r = x;\nend\n"});
    let opts = json!({"functions": [f.clone(), f], "state_names": "x", "init": 1.0});
    let (rc, v) = matlab("@(t,x) g(x(1))", opts);
    assert_eq!(rc, MODEL, "{}", last_error());
    let v = v.unwrap();
    assert_eq!(v["error"]["kind"], "mismatch");
    assert!(
        v["error"]["message"]
            .as_str()
            .unwrap()
            .contains("more than once")
    );
}

/// A Newton square root whose trip count depends on the state.
fn newton_request() -> (Value, &'static str) {
    let f = json!({"name": "nsqrt", "kind": "file", "file": "nsqrt.m",
        "text": "function r = nsqrt(a)\n r = a + 1;\n while abs(r*r - a) > 1e-13*a\n  r = 0.5*(r + a/r);\n end\nend\n"});
    (
        json!({"functions": [f], "state_names": ["x", "y"], "init": [2.0, 0.0]}),
        "@(t,x) [nsqrt(x(1)^2 + 1); -x(2)]",
    )
}

fn compile_jit(ode: &str) -> u64 {
    let mut id = 0u64;
    let mut diag: *mut c_char = ptr::null_mut();
    let rc = unsafe { (api().model_from_ode)(ode.as_ptr().cast(), ode.len(), &mut id, &mut diag) };
    take_string(diag);
    assert_eq!(rc, 0, "{ode}\n{}", last_error());
    let o = CString::new(r#"{"evaluator":"jit"}"#).unwrap();
    assert_eq!(
        unsafe { (api().model_compile)(id, o.as_ptr()) },
        0,
        "{}",
        last_error()
    );
    id
}

fn rhs(id: u64, x: [f64; 2]) -> (i32, [f64; 2]) {
    let mut out = [f64::NAN; 2];
    let rc =
        unsafe { (api().model_rhs_t)(id, 0.0, x.as_ptr(), 2, ptr::null(), 0, out.as_mut_ptr(), 2) };
    (rc, out)
}

#[test]
fn a_loop_with_a_state_dependent_trip_count_imports_and_runs_through_the_abi() {
    let (opts, handle) = newton_request();
    let (rc, v) = matlab(handle, opts);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    let ode = v["ode"].as_str().unwrap();
    let warnings = v["warnings"].to_string();
    assert!(warnings.contains("lp1v1"), "{warnings}");
    assert!(warnings.contains("1000000"), "{warnings}");
    let id = compile_jit(ode);
    for x in [0.5f64, 1.0, 3.0, 10.0] {
        let (rc, out) = rhs(id, [x, 0.25]);
        assert_eq!(rc, 0, "{}", last_error());
        let want = (x * x + 1.0).sqrt();
        assert!(
            (out[0] - want).abs() <= 1e-12 * want,
            "x={x}: {} vs {want}",
            out[0]
        );
        assert_eq!(out[1], -0.25);
    }
    assert_eq!((api().free_handle)(id), 0);
}

#[test]
fn the_jacobian_of_an_imported_dynamic_loop_matches_central_differences() {
    let (opts, handle) = newton_request();
    let (rc, v) = matlab(handle, opts);
    assert_eq!(rc, 0, "{}", last_error());
    let v = v.unwrap();
    let id = compile_jit(v["ode"].as_str().unwrap());
    let u = [1.7f64, -0.4];
    let mut jac = [f64::NAN; 4];
    let rc = unsafe {
        (api().model_jacobian)(
            id,
            u.as_ptr(),
            2,
            ptr::null(),
            0,
            ptr::null(),
            jac.as_mut_ptr(),
            4,
        )
    };
    assert_eq!(rc, 0, "{}", last_error());
    // Column-major: d(f1)/dx, d(f2)/dx, d(f1)/dy, d(f2)/dy. The loop stops on the same
    // trip at both ends of the difference, so the central difference is smooth.
    let h = 1e-5;
    let (_, hi) = rhs(id, [u[0] + h, u[1]]);
    let (_, lo) = rhs(id, [u[0] - h, u[1]]);
    let d = (hi[0] - lo[0]) / (2.0 * h);
    let exact = u[0] / (u[0] * u[0] + 1.0).sqrt();
    assert!((jac[0] - exact).abs() < 1e-6, "{} vs {exact}", jac[0]);
    assert!((jac[0] - d).abs() < 1e-6, "{} vs {d}", jac[0]);
    assert_eq!(jac[1], 0.0);
    assert_eq!(jac[2], 0.0);
    assert_eq!(jac[3], -1.0);
    assert_eq!((api().free_handle)(id), 0);
}

#[test]
fn a_loop_that_does_not_end_is_an_engine_error_through_the_abi() {
    let f = json!({"name": "spin", "kind": "file", "file": "spin.m",
        "text": "function r = spin(a)\n r = a;\n while r > 0\n  r = r + 1;\n end\nend\n"});
    let opts = json!({"functions": [f], "state_names": ["x", "y"], "init": [1.0, 0.0]});
    let (rc, v) = matlab("@(t,x) [spin(x(1)); -x(2)]", opts);
    assert_eq!(rc, 0, "{}", last_error());
    let id = compile_jit(v.unwrap()["ode"].as_str().unwrap());
    let (rc, _) = rhs(id, [1.0, 0.0]);
    assert_ne!(rc, 0);
    assert!(
        last_error().to_lowercase().contains("recurs"),
        "{}",
        last_error()
    );
    // A state that skips the loop still evaluates.
    let (rc, out) = rhs(id, [-1.0, 2.0]);
    assert_eq!(rc, 0, "{}", last_error());
    assert_eq!(out, [-1.0, -2.0]);
    assert_eq!((api().free_handle)(id), 0);
}
