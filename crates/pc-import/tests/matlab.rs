//! The MATLAB subset: handles and function files become `.ode` text that the real parser reads.

mod common;

use common::load;
use pc_import::{CapturedAsParams, FunctionInput, Kind, from_function};

fn s(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

fn near(a: f64, b: f64) {
    assert!((a - b).abs() <= 1e-13 * (1.0 + b.abs()), "{a} vs {b}");
}

#[test]
fn oscillator_handle_matches_the_closed_form() {
    let params = [("w".to_string(), 2.0), ("c".to_string(), 0.1)];
    let imp = from_function(&FunctionInput {
        text: "@(t,x,p) [x(2); -p(1)^2*x(1) - p(2)*x(2)]",
        params: &params,
        state_names: Some(&s(&["u", "v"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    assert_eq!((m.n(), m.n_p()), (2, 2));
    let f = m.f(&[0.3, -0.7], &[2.0, 0.1], 0.0);
    near(f[0], -0.7);
    near(f[1], -4.0 * 0.3 + 0.1 * 0.7);
}

#[test]
fn captured_constants_become_numbers() {
    let caps = [("a".to_string(), vec![1.5]), ("b".to_string(), vec![0.5])];
    let imp = from_function(&FunctionInput {
        text: "@(t,x) [a*x(1) - b*x(1)*x(2); b*x(1)*x(2) - x(2)]",
        captures: &caps,
        state_names: Some(&s(&["prey", "pred"])),
        init: &[1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    let f = m.f(&[2.0, 3.0], &[], 0.0);
    near(f[0], 1.5 * 2.0 - 0.5 * 6.0);
    near(f[1], 0.5 * 6.0 - 3.0);
}

#[test]
fn lorenz_handle_matches_the_hand_written_right_side() {
    let params = [
        ("sigma".to_string(), 10.0),
        ("rho".to_string(), 28.0),
        ("beta".to_string(), 8.0 / 3.0),
    ];
    let imp = from_function(&FunctionInput {
        text: "@(t,x,p) [p(1)*(x(2)-x(1)); x(1)*(p(2)-x(3)) - x(2); x(1)*x(2) - p(3)*x(3)]",
        params: &params,
        state_names: Some(&s(&["x", "y", "z"])),
        init: &[1.0, 1.0, 1.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    let (x, y, z) = (1.2, -0.4, 22.0);
    let f = m.f(&[x, y, z], &[10.0, 28.0, 8.0 / 3.0], 0.0);
    near(f[0], 10.0 * (y - x));
    near(f[1], x * (28.0 - z) - y);
    near(f[2], x * y - 8.0 / 3.0 * z);
}

#[test]
fn time_reaches_the_right_side() {
    let imp = from_function(&FunctionInput {
        text: "@(t,x) -x(1) + sin(t)",
        state_names: Some(&s(&["x"])),
        init: &[0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    near(m.f(&[0.5], &[], 1.3)[0], -0.5 + 1.3f64.sin());
}

#[test]
fn atan2_keeps_the_c_argument_order() {
    let imp = from_function(&FunctionInput {
        text: "@(t,x) atan2(1, 0) + 0*x(1)",
        state_names: Some(&s(&["x"])),
        init: &[0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    near(m.f(&[0.0], &[], 0.0)[0], std::f64::consts::FRAC_PI_2);
}

#[test]
fn logical_and_gives_one() {
    let imp = from_function(&FunctionInput {
        text: "@(t,x) (3 & 2) + 0*x(1)",
        state_names: Some(&s(&["x"])),
        init: &[0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    near(m.f(&[0.0], &[], 0.0)[0], 1.0);
}

#[test]
fn negative_numbers_and_powers_parse() {
    let imp = from_function(&FunctionInput {
        text: "@(t,x) [-3*x(1)^2 + 1e-6 - (-x(1))]",
        state_names: Some(&s(&["x"])),
        init: &[-0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    near(m.f(&[0.5], &[], 0.0)[0], -3.0 * 0.25 + 1e-6 + 0.5);
}

#[test]
fn function_file_with_locals_and_indexed_assignment() {
    let text = "function dydt = f(t, y, p)\n\
                % damped pendulum\n\
                th = y(1);\n\
                om = y(2);\n\
                dydt = zeros(2, 1);\n\
                dydt(1) = om;\n\
                dydt(2) = -sin(th) - p(1)*om;\n\
                end\n";
    let params = [("damp".to_string(), 0.2)];
    let imp = from_function(&FunctionInput {
        text,
        params: &params,
        state_names: Some(&s(&["th", "om"])),
        init: &[0.1, 0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    let f = m.f(&[0.4, 0.9], &[0.2], 0.0);
    near(f[0], 0.9);
    near(f[1], -(0.4f64).sin() - 0.2 * 0.9);
}

#[test]
fn function_file_with_a_vector_result() {
    let text = "function dydt = f(t, y)\n\
                dydt = [y(2); -y(1)];\n\
                end\n";
    let imp = from_function(&FunctionInput {
        text,
        state_names: Some(&s(&["a", "b"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .unwrap();
    let mut m = load(&imp.ode);
    let f = m.f(&[0.25, 0.5], &[], 0.0);
    near(f[0], 0.5);
    near(f[1], -0.25);
}

#[test]
fn missing_initial_value_is_an_error() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) -x(1)",
        state_names: Some(&s(&["x"])),
        init: &[],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::MissingValue, "{err}");
}

#[test]
fn undeclared_name_is_an_error() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) -k*x(1)",
        state_names: Some(&s(&["x"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::Undeclared, "{err}");
    assert!(err.message.contains('k'), "{err}");
}

#[test]
fn state_name_count_must_match() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) [x(2); -x(1)]",
        state_names: Some(&s(&["only_one"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .unwrap_err();
    assert!(
        matches!(err.kind, Kind::Mismatch | Kind::Unsupported),
        "{err}"
    );
}

#[test]
fn mod_is_refused_by_name() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) mod(x(1), 2)",
        state_names: Some(&s(&["x"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::Unsupported, "{err}");
    assert!(err.message.contains("mod"), "{err}");
}

#[test]
fn unknown_function_is_refused_by_name() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) myhelper(x(1))",
        state_names: Some(&s(&["x"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::Unsupported, "{err}");
    assert!(err.message.contains("myhelper"), "{err}");
}

#[test]
fn blank_separated_vector_elements_are_refused() {
    let err = from_function(&FunctionInput {
        text: "@(t,x) [x(2) -x(1)]",
        state_names: Some(&s(&["a", "b"])),
        init: &[1.0, 0.0],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::Unsupported, "{err}");
}

#[test]
fn deep_nesting_is_an_error_not_a_crash() {
    let deep = format!("@(t,x) {}x(1){}", "(".repeat(5000), ")".repeat(5000));
    let err = from_function(&FunctionInput {
        text: &deep,
        state_names: Some(&s(&["x"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert!(
        matches!(err.kind, Kind::TooLarge | Kind::Unsupported | Kind::Syntax),
        "{err}"
    );

    let long: String = std::iter::once("x(1)".to_string())
        .chain((0..20_000).map(|_| "+x(1)".to_string()))
        .collect();
    let r = from_function(&FunctionInput {
        text: &format!("@(t,x) {long}"),
        state_names: Some(&s(&["x"])),
        init: &[1.0],
        ..Default::default()
    });
    // Either a clean refusal or a model the parser accepts; never a panic or abort.
    if let Ok(imp) = r {
        let _ = load(&imp.ode);
    }
}

#[test]
fn reserved_state_names_are_renamed_with_a_warning() {
    let imp = from_function(&FunctionInput {
        text: "@(t,x) -x(1)",
        state_names: Some(&s(&["sin"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap();
    assert!(
        imp.warnings.iter().any(|w| w.contains("sin")),
        "{:?}",
        imp.warnings
    );
    load(&imp.ode);
}

#[test]
fn colliding_names_are_an_error() {
    let params = [("K".to_string(), 1.0)];
    let err = from_function(&FunctionInput {
        text: "@(t,x,p) -p(1)*x(1)",
        params: &params,
        state_names: Some(&s(&["k"])),
        init: &[1.0],
        ..Default::default()
    })
    .unwrap_err();
    assert_eq!(err.kind, Kind::NameCollision, "{err}");
}

mod no_panic {
    use super::*;
    use proptest::prelude::*;

    proptest! {
        #![proptest_config(ProptestConfig::with_cases(512))]

        #[test]
        fn arbitrary_text_never_panics(text in "\\PC{0,200}") {
            let _ = from_function(&FunctionInput {
                text: &text,
                state_names: Some(&["x".to_string()]),
                init: &[1.0],
                ..Default::default()
            });
        }

        #[test]
        fn handle_shaped_text_never_panics(body in "[-a-z0-9+*/^()\\[\\];,. 't&|~<>=]{0,120}") {
            let text = format!("@(t,x,p) {body}");
            let _ = from_function(&FunctionInput {
                text: &text,
                params: &[("a".to_string(), 1.0)],
                state_names: Some(&["x".to_string()]),
                init: &[1.0],
                ..Default::default()
            });
        }
    }
}

#[test]
fn longest_allowed_chain_still_loads() {
    // A left-nested sum is printed with one bracket pair per term. Find how many terms the
    // translator accepts and check that the `.ode` reader accepts the same text.
    let mut accepted = 0;
    for terms in [10usize, 60, 100, 140, 149, 150, 160, 400] {
        let body: String = std::iter::once("x(1)".to_string())
            .chain((1..terms).map(|_| "+x(1)".to_string()))
            .collect();
        let r = from_function(&FunctionInput {
            text: &format!("@(t,x) {body}"),
            state_names: Some(&s(&["x"])),
            init: &[1.0],
            ..Default::default()
        });
        if let Ok(imp) = r {
            let mut m = load(&imp.ode);
            near(m.f(&[1.0], &[], 0.0)[0], terms as f64);
            accepted = terms;
        }
    }
    assert!(accepted >= 100, "only {accepted} terms accepted");
}

// ---- L1 to L5: control flow, loops, calls to your own functions, captured parameters ----------

fn run(text: &str, names: &[&str], init: &[f64]) -> pc_import::Imported {
    from_function(&FunctionInput {
        text,
        state_names: Some(&s(names)),
        init,
        ..Default::default()
    })
    .unwrap_or_else(|e| panic!("{e}\n{text}"))
}

fn fail(text: &str, names: &[&str], init: &[f64]) -> pc_import::ImportError {
    from_function(&FunctionInput {
        text,
        state_names: Some(&s(names)),
        init,
        ..Default::default()
    })
    .expect_err("the import should fail")
}

/// Value of the right side at `x`, t = 0.
fn at(text: &str, names: &[&str], init: &[f64], x: &[f64]) -> Vec<f64> {
    let imp = run(text, names, init);
    load(&imp.ode).f(x, &[], 0.0)
}

fn scalar(expr: &str, x: f64) -> f64 {
    at(&format!("@(t,x) {expr}"), &["x"], &[0.0], &[x])[0]
}

mod flow {
    use super::*;

    #[test]
    fn if_else_on_a_state_gives_this_text() {
        let text = "function dydt = f(t, y, p)\n\
                    a = p(1)*y(1);\n\
                    if y(1) > 0\n\
                    a = -y(1);\n\
                    end\n\
                    dydt = [y(2); a - y(2)];\n\
                    end\n";
        let params = [("k".to_string(), 2.0)];
        let imp = from_function(&FunctionInput {
            text,
            params: &params,
            state_names: Some(&s(&["u", "v"])),
            init: &[1.0, 0.0],
            ..Default::default()
        })
        .unwrap();
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\npar k=2\ninit u=1,v=0\na=(k*u)\na_2=(-u)\n\
             a_3=(if((u>0))then(a_2)else(a))\nu'=v\nv'=(a_3-v)\ndone\n"
        );
        let mut m = load(&imp.ode);
        let f = m.f(&[0.5, 1.0], &[2.0], 0.0);
        assert_eq!(f, vec![1.0, -0.5 - 1.0]);
        let f = m.f(&[-0.5, 1.0], &[2.0], 0.0);
        assert_eq!(f, vec![1.0, -1.0 - 1.0]);
    }

    #[test]
    fn elseif_chain() {
        let text = "function d = f(t, y)\n\
                    if y(1) < -1\n d = 1;\n elseif y(1) < 1\n d = 2;\n else\n d = 3;\n end\n\
                    end\n";
        for (x, want) in [(-2.0, 1.0), (0.0, 2.0), (5.0, 3.0), (-1.0, 2.0), (1.0, 3.0)] {
            assert_eq!(at(text, &["a"], &[0.0], &[x]), vec![want], "x = {x}");
        }
    }

    #[test]
    fn a_known_condition_keeps_one_branch() {
        let text = "function d = f(t, y)\n\
                    if 2 > 1\n d = y(1);\n else\n d = -y(1);\n end\n\
                    end\n";
        let imp = run(text, &["a"], &[1.0]);
        assert!(!imp.ode.contains("if("), "{}", imp.ode);
        assert_eq!(load(&imp.ode).f(&[3.0], &[], 0.0), vec![3.0]);
    }

    #[test]
    fn a_value_set_in_one_arm_only_is_an_error_when_read() {
        let text = "function d = f(t, y)\n\
                    if y(1) > 0\n z = 1;\n end\n\
                    d = z;\n\
                    end\n";
        let e = fail(text, &["a"], &[1.0]);
        assert_eq!(e.kind, Kind::Undeclared, "{e}");
        assert_eq!(e.line, Some(5), "{e}");
        assert!(
            e.message.contains("`z`") && e.message.contains("line 2"),
            "{e}"
        );
        // Never read: fine.
        let ok = "function d = f(t, y)\n\
                  if y(1) > 0\n z = 1;\n end\n\
                  d = y(1);\n\
                  end\n";
        assert_eq!(at(ok, &["a"], &[1.0], &[4.0]), vec![4.0]);
    }

    #[test]
    fn a_vector_with_a_different_length_in_each_arm_is_a_mismatch() {
        let text = "function d = f(t, y)\n\
                    if y(1) > 0\n v = [1 2];\n else\n v = [1 2 3];\n end\n\
                    d = v(1);\n\
                    end\n";
        let e = fail(text, &["a"], &[1.0]);
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        assert!(e.message.contains("`v`"), "{e}");
    }

    #[test]
    fn a_vector_condition_needs_every_element() {
        let text = "function d = f(t, y)\n\
                    if y > 0\n d = [1; 1];\n else\n d = [0; 0];\n end\n\
                    end\n";
        assert_eq!(
            at(text, &["a", "b"], &[1.0, 1.0], &[1.0, 2.0]),
            vec![1.0, 1.0]
        );
        assert_eq!(
            at(text, &["a", "b"], &[1.0, 1.0], &[1.0, -2.0]),
            vec![0.0, 0.0]
        );
        let empty = "function d = f(t, y)\n if [] \n d = 1;\n else\n d = 2;\n end\n end\n";
        assert_eq!(at(empty, &["a"], &[1.0], &[0.0]), vec![2.0]);
    }

    #[test]
    fn short_circuit_operators_give_zero_or_one() {
        assert_eq!(scalar("(x(1) || 5) + 0*x(1)", 0.0), 1.0);
        assert_eq!(scalar("(x(1) || 5) + 0*x(1)", 2.0), 1.0);
        assert_eq!(scalar("(x(1) && 5) + 0*x(1)", 2.0), 1.0);
        assert_eq!(scalar("(x(1) && 5) + 0*x(1)", 0.0), 0.0);
        assert_eq!(scalar("(3 && 0) + 0*x(1)", 0.0), 0.0);
    }

    #[test]
    fn the_ode_logical_operators_give_zero_or_one_for_a_nan_operand() {
        // x(1)/0*0 is NaN at x = 1.
        assert_eq!(scalar("(0 & (x(1)/0*0)) + 0", 1.0), 0.0);
        assert_eq!(scalar("((x(1)/0*0) | 1) + 0", 1.0), 1.0);
    }

    #[test]
    fn a_known_nan_condition_is_a_mismatch() {
        let text = "function d = f(t, y)\n if 0/0\n d = 1;\n else\n d = 2;\n end\n end\n";
        let e = fail(text, &["a"], &[1.0]);
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        assert!(e.message.contains("NaN"), "{e}");
    }

    #[test]
    fn early_return_in_an_if_arm() {
        let text = "function dydt = f(t, y)\n\
                    if y(1) < 0\n dydt = [0; 0];\n return\n end\n\
                    dydt = [y(2); -y(1)];\n\
                    end\n";
        let imp = run(text, &["x1", "x2"], &[1.0, 0.0]);
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[-1.0, 5.0], &[], 0.0), vec![0.0, 0.0]);
        assert_eq!(m.f(&[2.0, 5.0], &[], 0.0), vec![5.0, -2.0]);
    }

    #[test]
    fn many_sequential_returns_stay_small() {
        let mut text = String::from("function d = f(t, y)\n d = 0;\n");
        for i in 0..40 {
            text.push_str(&format!(
                "if y(1) > {i}\n if y(1) < {}\n d = {i};\n return\n end\n end\n",
                i + 1
            ));
        }
        text.push_str("d = -1;\nend\n");
        let imp = run(&text, &["a"], &[0.0]);
        assert!(imp.ode.len() < 20_000, "{} bytes", imp.ode.len());
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[7.5], &[], 0.0), vec![7.0]);
        assert_eq!(m.f(&[-3.0], &[], 0.0), vec![-1.0]);
    }

    #[test]
    fn return_under_a_state_dependent_condition_inside_a_loop_is_refused() {
        let text = "function d = f(t, y)\n d = 0;\n for i = 1:3\n if y(1) > i\n return\n end\n end\n end\n";
        let e = fail(text, &["a"], &[1.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("return"), "{e}");
        assert_eq!(e.line, Some(5), "{e}");
    }

    #[test]
    fn precedence_follows_matlab() {
        assert_eq!(scalar("2^-3^2 + 0*x(1)", 0.0), 0.015625);
        assert_eq!(scalar("-2^2 + 0*x(1)", 0.0), -4.0);
        assert_eq!(scalar("2^3^2 + 0*x(1)", 0.0), 64.0);
        assert_eq!(scalar("(~x(1) == 0) + 0", 0.0), 0.0);
        assert_eq!(scalar("(~x(1) == 0) + 0", 1.0), 1.0);
        assert_eq!(scalar("(1 | x(1) & 0) + 0", 0.0), 1.0);
        assert_eq!(scalar("(x(1) > 0+1) + 0", 3.0), 1.0);
        assert_eq!(scalar("(0 || 1 && 0) + 0*x(1)", 3.0), 0.0);
        assert_eq!(scalar("-x(1)'^2", 3.0), -9.0);
    }

    #[test]
    fn a_tainted_condition_stays_a_run_time_if() {
        let caps = [("k".to_string(), vec![0.3])];
        let text = "function d = f(t, y)\n\
                    if k > 0.5\n d = 1;\n else\n d = 2;\n end\n\
                    end\n";
        let imp = from_function(&FunctionInput {
            text,
            captures: &caps,
            state_names: Some(&s(&["a"])),
            init: &[0.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap();
        assert!(imp.ode.contains("par k=0.3"), "{}", imp.ode);
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[0.0], &[0.3], 0.0), vec![2.0]);
        assert_eq!(m.f(&[0.0], &[0.9], 0.0), vec![1.0]);
    }

    #[test]
    fn switch_and_try_stay_refused_by_name() {
        let e = fail(
            "function d = f(t, y)\n switch 1\n case 1\n d = 1;\n end\n end\n",
            &["a"],
            &[0.0],
        );
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("switch"), "{e}");
        assert_eq!(e.line, Some(2), "{e}");
    }
}

mod loops {
    use super::*;

    #[test]
    fn for_loop_unrolls_into_this_text() {
        let text = "function dydt = f(t, y, p)\n\
                    dydt = zeros(3, 1);\n\
                    for i = 1:3\n dydt(i) = -p(1)*y(i);\n end\n\
                    end\n";
        let params = [("k".to_string(), 0.5)];
        let imp = from_function(&FunctionInput {
            text,
            params: &params,
            init: &[1.0, 2.0, 3.0],
            ..Default::default()
        })
        .unwrap();
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\npar k=0.5\ninit y1=1,y2=2,y3=3\n\
             y1'=((-k)*y1)\ny2'=((-k)*y2)\ny3'=((-k)*y3)\ndone\n"
        );
    }

    #[test]
    fn steps_negative_steps_and_empty_ranges() {
        let acc = |range: &str| {
            let text = format!(
                "function d = f(t, y)\n s = 0;\n for i = {range}\n s = s*10 + i;\n end\n d = s;\n end\n"
            );
            at(&text, &["a"], &[0.0], &[0.0])[0]
        };
        assert_eq!(acc("1:3"), 123.0);
        assert_eq!(acc("1:2:7"), 1357.0);
        assert_eq!(acc("5:-2:1"), 531.0);
        assert_eq!(acc("1:0"), 0.0);
        assert_eq!(acc("[]"), 0.0);
        assert_eq!(acc("[4 5 6]"), 456.0);
        assert_eq!(acc("7"), 7.0);
    }

    #[test]
    fn the_bound_is_read_once() {
        let text = "function d = f(t, y)\n n = 3;\n c = 0;\n for i = 1:n\n n = 10;\n c = c + 1;\n end\n d = c;\n end\n";
        assert_eq!(at(text, &["a"], &[0.0], &[0.0]), vec![3.0]);
        let text = "function d = f(t, y)\n v = [1 2];\n c = 0;\n for a = v\n v = [5 6 7];\n c = c + 1;\n end\n d = c;\n end\n";
        assert_eq!(at(text, &["a"], &[0.0], &[0.0]), vec![2.0]);
    }

    #[test]
    fn the_loop_variable_keeps_its_last_value_and_reading_an_empty_one_is_refused() {
        let text = "function d = f(t, y)\n for i = 1:4\n end\n d = i;\n end\n";
        assert_eq!(at(text, &["a"], &[0.0], &[0.0]), vec![4.0]);
        let text = "function d = f(t, y)\n for i = 1:0\n end\n d = i;\n end\n";
        let e = fail(text, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::Undeclared, "{e}");
        assert!(e.message.contains("zero times"), "{e}");
        assert_eq!(e.line, Some(4), "{e}");
    }

    #[test]
    fn symbolic_row_vectors_iterate_their_elements() {
        let text = "function d = f(t, y)\n s = 0;\n for v = y.'\n s = s + v^2;\n end\n d = [s; s];\n end\n";
        assert_eq!(
            at(text, &["a", "b"], &[0.0, 0.0], &[3.0, 4.0]),
            vec![25.0, 25.0]
        );
    }

    #[test]
    fn columns_matrices_and_non_integer_ranges_are_refused_by_name() {
        let col = "function d = f(t, y)\n for v = [1; 2]\n end\n d = 1;\n end\n";
        let e = fail(col, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("column"), "{e}");
        assert_eq!(e.line, Some(2), "{e}");
        let frac = "function d = f(t, y)\n for v = 0:0.5:2\n end\n d = 1;\n end\n";
        let e = fail(frac, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("non-integer"), "{e}");
        let inf = "function d = f(t, y)\n for v = 1:1/0\n end\n d = 1;\n end\n";
        assert_eq!(fail(inf, &["a"], &[0.0]).kind, Kind::Unsupported);
    }

    #[test]
    fn a_state_dependent_bound_that_may_not_be_whole_is_refused_with_a_hint() {
        // Since L3 a state-dependent end is translated when it is a whole number, so the
        // refusal is now about the rounding rule and names `floor`, `ceil`, `round` and `fix`.
        let text = "function d = f(t, y)\n for i = 1:y(1)\n end\n d = 1;\n end\n";
        let e = fail(text, &["a"], &[1.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("whole number") && e.message.contains("floor"),
            "{e}"
        );
        assert_eq!(e.line, Some(2), "{e}");
    }

    #[test]
    fn a_loop_over_more_than_the_cap_is_too_large() {
        let text =
            "function d = f(t, y)\n s = 0;\n for i = 1:20000\n s = s + 1;\n end\n d = s;\n end\n";
        let e = fail(text, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
    }

    #[test]
    fn nested_loops_accumulate_a_double_sum() {
        let text = "function d = f(t, y)\n s = 0;\n for i = 1:10\n for j = 1:10\n s = s + i*j*y(1);\n end\n end\n d = s;\n end\n";
        assert_eq!(at(text, &["a"], &[0.0], &[2.0]), vec![55.0 * 55.0 * 2.0]);
    }

    #[test]
    fn break_and_continue_with_known_conditions() {
        let text = "function d = f(t, y)\n s = 0;\n for i = 1:10\n if i == 3\n continue\n end\n if i > 5\n break\n end\n s = s + i;\n end\n d = s;\n end\n";
        assert_eq!(
            at(text, &["a"], &[0.0], &[0.0]),
            vec![1.0 + 2.0 + 4.0 + 5.0]
        );
        // A `break` under a condition on the state restarts the loop as functions (L3).
        let dynamic = "function d = f(t, y)\n s = 0;\n for i = 1:10\n if y(1) > i\n break\n end\n s = s + 1;\n end\n d = s;\n end\n";
        for (x, want) in [(0.0, 10.0), (4.5, 0.0), (-1.0, 10.0)] {
            assert_eq!(at(dynamic, &["a"], &[0.0], &[x]), vec![want], "x = {x}");
        }
    }

    #[test]
    fn end_forms_and_index_errors() {
        let text = "function d = f(t, y)\n p = [10 20 30];\n d = [y(end); y(end-1); y(min(end,5)); p(end)];\n end\n";
        let got = at(
            text,
            &["a", "b", "c", "d"],
            &[0.0; 4],
            &[1.0, 2.0, 3.0, 4.0],
        );
        assert_eq!(got, vec![4.0, 3.0, 4.0, 30.0]);
        let bad = |idx: &str| {
            fail(
                &format!("function d = f(t, y)\n p = [1 2 3];\n d = p({idx});\n end\n"),
                &["a"],
                &[0.0],
            )
        };
        let e = bad("0");
        assert_eq!((e.kind, e.line), (Kind::Mismatch, Some(3)), "{e}");
        assert!(e.message.contains("start at 1"), "{e}");
        assert_eq!(bad("5").kind, Kind::Mismatch);
        assert_eq!(bad("1.5").kind, Kind::Mismatch);
        assert_eq!(bad("2>1").kind, Kind::Unsupported);
        let e = fail("function d = f(t, y)\n d = end;\n end\n", &["a"], &[0.0]);
        assert!(matches!(e.kind, Kind::Syntax | Kind::Unsupported), "{e}");
    }

    #[test]
    fn matrix_literals_follow_the_blank_rule() {
        let two = at(
            "function d = f(t, y)\n d = [y(1) y(1)*2];\n end\n",
            &["a", "b"],
            &[0.0; 2],
            &[3.0, 0.0],
        );
        assert_eq!(two, vec![3.0, 6.0]);
        let one = at(
            "function d = f(t, y)\n d = [1 - 2] + 0*y(1);\n end\n",
            &["a"],
            &[0.0],
            &[3.0],
        );
        assert_eq!(one, vec![-1.0]);
        let rows = at(
            "function d = f(t, y)\n d = [y(2)\n y(1)];\n end\n",
            &["a", "b"],
            &[0.0; 2],
            &[3.0, 4.0],
        );
        assert_eq!(rows, vec![4.0, 3.0]);
        // A blank before a sign and none after is a new element; the importer refuses to guess.
        let e = fail("@(t,x) [x(2) -x(1)]", &["a", "b"], &[1.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        let cont = at(
            "function d = f(t, y)\n d = [y(1), ...\n 5];\n end\n",
            &["a", "b"],
            &[0.0; 2],
            &[3.0, 0.0],
        );
        assert_eq!(cont, vec![3.0, 5.0]);
        let blk = "function d = f(t, y)\n%{\n d = 7;\n%}\n d = y(1);\n end\n";
        assert_eq!(at(blk, &["a"], &[0.0], &[3.0]), vec![3.0]);
    }

    #[test]
    fn matrix_traps_are_refused() {
        for (body, word) in [
            ("[1 2] + [1; 2]", "orientation"),
            ("[y(1) y(1)] / [1 2]", "divisor"),
            ("[y(1) y(1)] ^ 2", "power"),
            ("zeros(3)", "matrix"),
            ("[y(1) y(1)] * [y(1); y(1)]", "product"),
        ] {
            let text = format!("function d = f(t, y)\n d = {body};\n end\n");
            let e = fail(&text, &["a", "b"], &[0.0, 0.0]);
            assert_eq!(e.kind, Kind::Unsupported, "{body}: {e}");
            assert!(e.message.contains(word), "{body}: {e}");
            assert_eq!(e.line, Some(2), "{body}: {e}");
        }
        let text = "function d = f(t, y)\n p = [1 2 3];\n d = p(1, 2);\n end\n";
        assert_eq!(fail(text, &["a"], &[0.0]).kind, Kind::Unsupported);
        let two = "function d = f(t, y)\n d = [1 2 3] + [1 2];\n end\n";
        assert_eq!(fail(two, &["a"], &[0.0]).kind, Kind::Mismatch);
    }

    #[test]
    fn indexed_assignment_grows_by_one_and_gaps_are_errors() {
        let ok =
            "function d = f(t, y)\n x = [];\n x(1) = y(1);\n x(end+1) = 2*y(1);\n d = x;\n end\n";
        assert_eq!(at(ok, &["a", "b"], &[0.0; 2], &[3.0, 0.0]), vec![3.0, 6.0]);
        let gap = "function d = f(t, y)\n x = [];\n x(3) = 1;\n d = x;\n end\n";
        assert_eq!(fail(gap, &["a"], &[0.0]).kind, Kind::Mismatch);
    }

    #[test]
    fn reassignment_uses_ssa_names() {
        let text = "function d = f(t, y)\n a = 1;\n a = a + y(1);\n d = a;\n end\n";
        let imp = run(text, &["u"], &[0.0]);
        assert!(imp.ode.contains("a=1\na_2=(a+u)\n"), "{}", imp.ode);
        assert_eq!(load(&imp.ode).f(&[4.0], &[], 0.0), vec![5.0]);
        // A state alias is dropped, a later reassignment gets a new name.
        let text = "function d = f(t, y)\n u = y(1);\n u = u*2;\n d = u;\n end\n";
        let imp = run(text, &["u"], &[0.0]);
        assert!(imp.ode.contains("u_2=(u*2)"), "{}", imp.ode);
        assert!(!imp.ode.contains("\nu=u"), "{}", imp.ode);
    }

    #[test]
    fn deep_nesting_and_huge_loops_give_errors_not_aborts() {
        let mut text = String::from("function d = f(t, y)\n d = 0;\n");
        for _ in 0..100 {
            text.push_str("if y(1) > 0\n");
        }
        text.push_str("d = 1;\n");
        for _ in 0..100 {
            text.push_str("end\n");
        }
        text.push_str("end\n");
        assert_eq!(fail(&text, &["a"], &[0.0]).kind, Kind::TooLarge);
        let big = "function d = f(t, y)\n s = 0;\n for i = 1:1000\n for j = 1:1000\n s = s + 1;\n end\n end\n d = s;\n end\n";
        assert_eq!(fail(big, &["a"], &[0.0]).kind, Kind::TooLarge);
    }
}

mod calls {
    use super::*;
    use pc_import::{FunctionSource, SourceKind};

    fn file(name: &str, text: &str) -> FunctionSource {
        FunctionSource {
            name: name.to_string(),
            kind: SourceKind::File,
            file: format!("{name}.m"),
            text: text.to_string(),
            ..Default::default()
        }
    }

    fn with(
        text: &str,
        funcs: &[FunctionSource],
    ) -> Result<pc_import::Imported, pc_import::ImportError> {
        from_function(&FunctionInput {
            text,
            functions: funcs,
            state_names: Some(&s(&["a"])),
            init: &[0.0],
            ..Default::default()
        })
    }

    #[test]
    fn a_named_handle_passes_every_argument_to_its_function() {
        let text = "function d = f(t, y)\n h = @atan2;\n d = [h(y(1), y(2)); 0];\n end\n";
        let got = at(text, &["a", "b"], &[0.0, 0.0], &[0.3, -0.7]);
        assert_eq!(got[0], 0.3f64.atan2(-0.7));

        let g = [file("g2", "function r = g2(a, b)\n r = a - 2*b;\nend\n")];
        let imp = with(
            "function d = f(t, y)\n h = @g2;\n d = h(y(1), 3);\n end\n",
            &g,
        )
        .unwrap();
        assert_eq!(load(&imp.ode).f(&[1.0], &[], 0.0), vec![-5.0]);

        // The error of a wrong count names the line of the call.
        let e = fail(
            "function d = f(t, y)\n h = @atan2;\n d = h(y(1));\n end\n",
            &["a"],
            &[0.0],
        );
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        assert_eq!((e.line, e.col), (Some(3), Some(6)), "{e}");
        assert!(e.message.contains("`atan2`"), "{e}");
    }

    #[test]
    fn local_functions_are_inlined() {
        let text = "function d = f(t, y)\n d = sat(y(1), -1, 1);\n end\n\
                    function r = sat(x, lo, hi)\n r = min(max(x, lo), hi);\n end\n";
        let imp = with(text, &[]).unwrap();
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[5.0], &[], 0.0), vec![1.0]);
        assert_eq!(m.f(&[-5.0], &[], 0.0), vec![-1.0]);
        assert_eq!(m.f(&[0.25], &[], 0.0), vec![0.25]);
    }

    #[test]
    fn files_on_the_path_come_from_the_request() {
        let helper = file("sq", "function r = sq(x)\n r = x*x;\n end\n");
        let imp = with(
            "function d = f(t, y)\n d = sq(y(1)) + sq(2);\n end\n",
            &[helper],
        )
        .unwrap();
        assert_eq!(load(&imp.ode).f(&[3.0], &[], 0.0), vec![13.0]);
    }

    #[test]
    fn a_function_with_a_loop_and_several_outputs_is_inlined() {
        let helper = file(
            "stats",
            "function [s, m] = stats(v)\n s = 0;\n for i = 1:numel(v)\n s = s + v(i);\n end\n m = s/numel(v);\n end\n",
        );
        let text = "function d = f(t, y)\n [s, m] = stats([y(1); 2; 3]);\n d = s*10 + m;\n end\n";
        let imp = with(text, &[helper]).unwrap();
        let x: f64 = 4.0;
        assert_eq!(
            load(&imp.ode).f(&[x], &[], 0.0),
            vec![(x + 5.0) * 10.0 + (x + 5.0) / 3.0]
        );
    }

    #[test]
    fn nargin_defaults_and_ignored_outputs() {
        let helper = file(
            "g",
            "function [a, b, c] = g(x, k)\n if nargin < 2\n k = 10;\n end\n a = x*k;\n b = 1;\n c = 2;\n end\n",
        );
        let text = "function d = f(t, y)\n [a, ~, c] = g(y(1));\n [e, ~, ~] = g(y(1), 3);\n d = a + c + e;\n end\n";
        let imp = with(text, &[helper]).unwrap();
        assert_eq!(load(&imp.ode).f(&[2.0], &[], 0.0), vec![20.0 + 2.0 + 6.0]);
    }

    #[test]
    fn call_site_mistakes_are_named() {
        let helper = file("sq", "function r = sq(x)\n r = x*x;\n end\n");
        let e = with(
            "function d = f(t, y)\n d = sq(1, 2);\n end\n",
            std::slice::from_ref(&helper),
        )
        .unwrap_err();
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        assert_eq!(e.line, Some(2), "{e}");
        let e = with(
            "function d = f(t, y)\n [a, b] = sq(1);\n d = a;\n end\n",
            std::slice::from_ref(&helper),
        )
        .unwrap_err();
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        let unset = file("bad", "function r = bad(x)\n q = x;\n end\n");
        let e = with("function d = f(t, y)\n d = bad(1);\n end\n", &[unset]).unwrap_err();
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
    }

    #[test]
    fn unknown_functions_and_callee_errors_carry_names_and_files() {
        let e = with("function d = f(t, y)\n d = nothere(y(1));\n end\n", &[]).unwrap_err();
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("nothere"), "{e}");
        let helper = file("h", "function r = h(x)\n r = 1;\n r = r + wat(x);\n end\n");
        let e = with("function d = f(t, y)\n d = h(y(1));\n end\n", &[helper]).unwrap_err();
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert_eq!(e.file.as_deref(), Some("h.m"), "{e}");
        assert_eq!(e.line, Some(3), "{e}");
        assert!(e.to_string().contains("(h.m, line 3, column"), "{e}");
    }

    #[test]
    fn recursion_becomes_an_ode_function() {
        let helper = file(
            "fact",
            "function r = fact(n)\n if n <= 1\n r = 1;\n else\n r = n*fact(n-1);\n end\n end\n",
        );
        let imp = with(
            "function d = f(t, y)\n d = fact(5) + 0*y(1);\n end\n",
            std::slice::from_ref(&helper),
        )
        .unwrap();
        assert!(
            imp.ode
                .contains("fact(arg1)=(if((arg1<=1))then(1)else((arg1*fact((arg1-1)))))"),
            "{}",
            imp.ode
        );
        assert_eq!(load(&imp.ode).f(&[0.0], &[], 0.0), vec![120.0]);
        // The state decides the depth: only a call, so it stays a call.
        let imp = with(
            "function d = f(t, y)\n d = fact(floor(y(1)));\n end\n",
            &[helper],
        )
        .unwrap();
        assert_eq!(load(&imp.ode).f(&[4.5], &[], 0.0), vec![24.0]);
    }

    #[test]
    fn a_call_in_a_false_arm_does_not_run() {
        let helper = file(
            "down",
            "function r = down(n)\n if n <= 0\n r = 0;\n else\n r = 1 + down(n-1);\n end\n end\n",
        );
        let text = "function d = f(t, y)\n if y(1) > 0\n z = down(y(1));\n else\n z = -1;\n end\n d = z;\n end\n";
        let imp = with(text, &[helper]).unwrap();
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[3.0], &[], 0.0), vec![3.0]);
        assert_eq!(m.f(&[-3.0], &[], 0.0), vec![-1.0]);
    }

    #[test]
    fn mutual_recursion() {
        let even = file(
            "iseven",
            "function r = iseven(n)\n if n == 0\n r = 1;\n else\n r = isodd(n-1);\n end\n end\n\
             function r = isodd(n)\n if n == 0\n r = 0;\n else\n r = iseven(n-1);\n end\n end\n",
        );
        let imp = with(
            "function d = f(t, y)\n d = iseven(y(1)) + 0;\n end\n",
            &[even],
        )
        .unwrap();
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[10.0], &[], 0.0), vec![1.0]);
        assert_eq!(m.f(&[7.0], &[], 0.0), vec![0.0]);
    }

    #[test]
    fn the_entry_cannot_call_itself() {
        let e = with("function d = f(t, y)\n d = f(t, y);\n end\n", &[]).unwrap_err();
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("itself") || e.message.contains("entry"),
            "{e}"
        );
    }

    #[test]
    fn user_function_names_that_are_ode_words_are_renamed() {
        let helper = file("max", "function r = max(a, b)\n r = a - b;\n end\n");
        let imp = with(
            "function d = f(t, y)\n d = max(y(1), 2);\n end\n",
            &[helper],
        )
        .unwrap();
        assert!(
            imp.warnings.iter().any(|w| w.contains("max")),
            "{:?}",
            imp.warnings
        );
        assert_eq!(load(&imp.ode).f(&[5.0], &[], 0.0), vec![3.0]);
    }

    #[test]
    fn closures_capture_by_value() {
        let text = "function d = f(t, y)\n k = 3;\n g = @(x) k*x.^2;\n k = 100;\n d = g(y(1)) + g(2);\n end\n";
        assert_eq!(at(text, &["a"], &[0.0], &[2.0]), vec![12.0 + 12.0]);
        let named = "function d = f(t, y)\n h = @sin;\n d = h(y(1));\n end\n";
        assert_eq!(at(named, &["a"], &[0.0], &[0.5]), vec![0.5f64.sin()]);
        let chained = "function d = f(t, y)\n g = @(x) @(z) x;\n d = g(1)(2);\n end\n";
        assert_eq!(fail(chained, &["a"], &[0.0]).kind, Kind::Unsupported);
        let apply = "function d = f(t, y)\n d = arrayfun(@(x) x, y(1));\n end\n";
        let e = fail(apply, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("arrayfun"), "{e}");
    }

    #[test]
    fn captured_handles_come_from_the_request() {
        let g = FunctionSource {
            name: "g".to_string(),
            kind: SourceKind::Anonymous,
            file: "(captured handle g)".to_string(),
            text: "@(x) k*x.^2".to_string(),
            captures: vec![("k".to_string(), vec![4.0])],
            ..Default::default()
        };
        let imp = with("@(t,y) g(y(1)) + 0", &[g]).unwrap();
        assert_eq!(load(&imp.ode).f(&[3.0], &[], 0.0), vec![36.0]);
    }

    #[test]
    fn nested_functions_stay_refused() {
        let text =
            "function d = f(t, y)\n d = y(1);\n function r = inner(x)\n r = x;\n end\n end\n";
        let e = fail(text, &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("nested"), "{e}");
    }

    #[test]
    fn end_less_and_end_style_files_both_parse() {
        let endless = "function d = f(t, y)\n d = sq(y(1));\nfunction r = sq(x)\n r = x*x;\n";
        assert_eq!(at(endless, &["a"], &[0.0], &[3.0]), vec![9.0]);
        let styled =
            "function d = f(t, y)\n d = sq(y(1));\nend\nfunction r = sq(x)\n r = x*x;\nend\n";
        assert_eq!(at(styled, &["a"], &[0.0], &[3.0]), vec![9.0]);
    }
}

mod builtins {
    use super::*;

    #[test]
    fn exact_builtins() {
        assert_eq!(scalar("abs(x(1)) + 0", -2.5), 2.5);
        assert_eq!(scalar("fix(x(1)) + 0", -2.5), -2.0);
        assert_eq!(scalar("fix(x(1)) + 0", 2.5), 2.0);
        assert_eq!(scalar("round(x(1)) + 0", -2.5), -3.0);
        assert_eq!(scalar("round(x(1)) + 0", 2.5), 3.0);
        assert_eq!(scalar("round(x(1)) + 0", 0.49999999999999994), 0.0);
        assert_eq!(scalar("power(x(1), 3) + 0", 2.0), 8.0);
        assert_eq!(scalar("(isnan(x(1)) + 0)", 1.0), 0.0);
        assert_eq!(scalar("sum([x(1) 2 3]) + 0", 1.0), 6.0);
        assert_eq!(scalar("prod([x(1) 2 3]) + 0", 2.0), 12.0);
        assert_eq!(scalar("max([x(1) 2 3]) + 0", 7.0), 7.0);
        assert_eq!(scalar("dot([x(1) 2], [3 4]) + 0", 1.0), 11.0);
        assert_eq!(scalar("mean([x(1) 3]) + 0", 1.0), 2.0);
        assert_eq!(scalar("numel([x(1) 3 5]) + 0*x(1)", 1.0), 3.0);
        assert_eq!(scalar("(true + false*x(1))", 1.0), 1.0);
        assert_eq!(scalar("eps + 0*x(1)", 1.0), 2f64.powi(-52));
    }

    #[test]
    fn mean_of_an_empty_value_is_refused_like_min_and_max() {
        for expr in ["mean([]) + x(1)", "mean(x(2:1)) + x(1)", "min([]) + x(1)"] {
            let e = fail(&format!("@(t,x) {expr}"), &["x"], &[0.0]);
            assert_eq!(e.kind, Kind::Unsupported, "{expr}: {e}");
            assert!(e.message.contains("empty vector"), "{expr}: {e}");
        }
        assert_eq!(scalar("sum([]) + x(1)", 2.0), 2.0);
        assert_eq!(scalar("prod([]) + x(1)", 2.0), 3.0);
    }

    #[test]
    fn names_without_an_exact_form_are_refused_with_advice() {
        for name in [
            "hypot(1,2)",
            "norm([1 2])",
            "log1p(1)",
            "expm1(1)",
            "log2(8)",
        ] {
            let e = fail(&format!("@(t,x) {name} + x(1)"), &["x"], &[0.0]);
            assert_eq!(e.kind, Kind::Unsupported, "{name}: {e}");
            assert!(
                e.message.contains(name.split('(').next().unwrap()),
                "{name}: {e}"
            );
        }
        let e = fail("@(t,x) mod(x(1), 2)", &["x"], &[0.0]);
        assert!(e.message.contains("mod"), "{e}");
        let e = fail("@(t,x) max(1, 2, 3) + x(1)", &["x"], &[0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
    }
}

mod captured_params {
    use super::*;

    fn caps() -> Vec<(String, Vec<f64>)> {
        vec![
            ("k".to_string(), vec![0.3]),
            ("A".to_string(), vec![2.0, 5.0]),
            ("n".to_string(), vec![3.0]),
        ]
    }

    fn run_with(
        text: &str,
        mode: CapturedAsParams,
    ) -> Result<pc_import::Imported, pc_import::ImportError> {
        let c = caps();
        let params = [("w".to_string(), 1.5)];
        from_function(&FunctionInput {
            text,
            captures: &c,
            params: &params,
            state_names: Some(&s(&["x"])),
            init: &[1.0],
            captured_as_params: mode,
            ..Default::default()
        })
    }

    #[test]
    fn captured_numbers_become_parameters_in_order_of_first_read() {
        let imp = run_with(
            "@(t,x,p) -k*x(1) + A(2) - p(1)*0 + A(1)",
            CapturedAsParams::All,
        )
        .unwrap();
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\npar w=1.5,k=0.3,A_2=5,A_1=2\ninit x=1\n\
             x'=(((((-k)*x)+A_2)-(w*0))+A_1)\ndone\n"
        );
    }

    #[test]
    fn the_default_keeps_constants() {
        let imp = run_with("@(t,x,p) -k*x(1) + A(2)", CapturedAsParams::No).unwrap();
        assert!(imp.ode.contains("par w=1.5\n"), "{}", imp.ode);
        assert!(
            imp.ode.contains("0.3") && imp.ode.contains("5"),
            "{}",
            imp.ode
        );
        assert!(!imp.ode.contains("A_2"), "{}", imp.ode);
    }

    #[test]
    fn a_name_list_converts_only_those() {
        let imp = run_with(
            "@(t,x,p) -k*x(1) + A(2)",
            CapturedAsParams::Names(vec!["k".to_string()]),
        )
        .unwrap();
        assert!(imp.ode.contains("par w=1.5,k=0.3\n"), "{}", imp.ode);
        assert!(imp.ode.contains("x'="), "{}", imp.ode);
        assert!(!imp.ode.contains("A_2"), "{}", imp.ode);
    }

    #[test]
    fn an_unknown_name_in_the_list_is_an_error() {
        let e = run_with(
            "@(t,x,p) -k*x(1)",
            CapturedAsParams::Names(vec!["nope".to_string()]),
        )
        .unwrap_err();
        assert_eq!(e.kind, Kind::Mismatch, "{e}");
        assert!(e.message.contains("nope"), "{e}");
    }

    #[test]
    fn a_name_in_the_list_that_is_never_read_is_a_warning() {
        let imp = run_with(
            "@(t,x,p) -k*x(1)",
            CapturedAsParams::Names(vec!["k".to_string(), "A".to_string()]),
        )
        .unwrap();
        assert!(
            imp.warnings
                .iter()
                .any(|w| w.contains("`A`") && w.contains("never read")),
            "{:?}",
            imp.warnings
        );
    }

    #[test]
    fn a_value_used_as_a_bound_stays_a_constant_and_warns() {
        let text = "function d = f(t, y, p)\n s = 0;\n for i = 1:n\n s = s + y(1);\n end\n d = s*k;\n end\n";
        let imp = run_with(text, CapturedAsParams::All).unwrap();
        assert!(imp.ode.contains("par w=1.5,k=0.3\n"), "{}", imp.ode);
        assert!(
            imp.warnings
                .iter()
                .any(|w| w.contains("`n`") && w.contains("does not change")),
            "{:?}",
            imp.warnings
        );
        near(load(&imp.ode).f(&[2.0], &[1.5, 0.3], 0.0)[0], 6.0 * 0.3);
    }

    #[test]
    fn a_collision_with_a_params_field_or_a_state_is_a_name_collision() {
        let c = vec![("w".to_string(), vec![2.0])];
        let params = [("w".to_string(), 1.5)];
        let e = from_function(&FunctionInput {
            text: "@(t,x,p) -w*x(1)",
            captures: &c,
            params: &params,
            state_names: Some(&s(&["x"])),
            init: &[1.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap_err();
        assert_eq!(e.kind, Kind::NameCollision, "{e}");
        let c = vec![("x".to_string(), vec![2.0])];
        let e = from_function(&FunctionInput {
            text: "@(t,y) -x*y(1)",
            captures: &c,
            state_names: Some(&s(&["x"])),
            init: &[1.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap_err();
        assert_eq!(e.kind, Kind::NameCollision, "{e}");
    }

    #[test]
    fn non_finite_and_logical_captures() {
        let c = vec![
            ("q".to_string(), vec![f64::NAN]),
            ("b".to_string(), vec![1.0]),
        ];
        let meta = [pc_import::CaptureMeta {
            name: "b".to_string(),
            row: false,
            logical: true,
        }];
        let imp = from_function(&FunctionInput {
            text: "@(t,x) b*x(1)",
            captures: &c,
            capture_meta: &meta,
            state_names: Some(&s(&["x"])),
            init: &[1.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap();
        assert!(imp.ode.contains("par b=1"), "{}", imp.ode);
        assert!(
            imp.warnings.iter().any(|w| w.contains("`q`")),
            "{:?}",
            imp.warnings
        );
    }
}

mod limits {
    use super::*;
    use pc_import::{FunctionSource, SourceKind};

    #[test]
    fn nesting_past_the_limits_is_too_large_and_does_not_abort() {
        // 65 parentheses.
        let deep = format!("@(t,x) {}x(1){}", "(".repeat(65), ")".repeat(65));
        assert_eq!(fail(&deep, &["x"], &[1.0]).kind, Kind::TooLarge);
        // 33 nested `if`.
        let mut text = String::from("function d = f(t, y)\n d = 0;\n");
        for _ in 0..33 {
            text.push_str("if y(1) > 0\n");
        }
        text.push_str("d = 1;\n");
        for _ in 0..33 {
            text.push_str("end\n");
        }
        text.push_str("end\n");
        assert_eq!(fail(&text, &["a"], &[0.0]).kind, Kind::TooLarge);
        // 25 calls deep: each function calls the next.
        let funcs: Vec<FunctionSource> = (1..=26)
            .map(|i| FunctionSource {
                name: format!("c{i}"),
                kind: SourceKind::File,
                file: format!("c{i}.m"),
                text: if i < 26 {
                    format!("function r = c{i}(x)\n r = c{}(x) + 1;\nend\n", i + 1)
                } else {
                    "function r = c26(x)\n r = x;\nend\n".to_string()
                },
                ..Default::default()
            })
            .collect();
        let e = from_function(&FunctionInput {
            text: "@(t,x) c1(x(1))",
            functions: &funcs,
            state_names: Some(&s(&["x"])),
            init: &[0.0],
            ..Default::default()
        })
        .unwrap_err();
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
        // Far more than 32 functions.
        let many: Vec<FunctionSource> = (0..40)
            .map(|i| FunctionSource {
                name: format!("m{i}"),
                text: format!("function r = m{i}(x)\n r = x;\nend\n"),
                ..Default::default()
            })
            .collect();
        let e = from_function(&FunctionInput {
            text: "@(t,x) m0(x(1))",
            functions: &many,
            state_names: Some(&s(&["x"])),
            init: &[0.0],
            ..Default::default()
        })
        .unwrap_err();
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
    }

    #[test]
    fn a_loop_at_the_trip_limit_works_and_one_more_does_not() {
        let text = |n: usize| {
            format!("function d = f(t, y)\n for i = 1:{n}\n end\n d = i + 0*y(1);\n end\n")
        };
        assert_eq!(at(&text(10_000), &["a"], &[0.0], &[0.0]), vec![10_000.0]);
        assert_eq!(fail(&text(10_001), &["a"], &[0.0]).kind, Kind::TooLarge);
    }

    #[test]
    fn a_range_with_more_than_u64_elements_is_too_large_not_empty() {
        for text in [
            "function d = f(t, y)\n s = 0;\n for k = 1:1e20\n s = s + y(1);\n end\n d = s;\n end\n",
            "function d = f(t, y)\n v = 1:1e20;\n d = y(1) + numel(v);\n end\n",
        ] {
            let e = fail(text, &["a"], &[0.0]);
            assert_eq!(e.kind, Kind::TooLarge, "{e}");
        }
    }

    #[test]
    fn a_saturated_loop_count_is_not_given_as_exact() {
        let text = |hi: &str| {
            format!(
                "function d = f(t, y)\n s = 0;\n for k = 1:{hi}\n s = s + y(1);\n end\n d = s;\n end\n"
            )
        };
        let e = fail(&text("1e20"), &["a"], &[0.0]);
        assert_eq!(
            e.message,
            "the loop runs at least 2^64 - 1 times, more than the limit of 10000"
        );
        let e = fail(&text("1e18"), &["a"], &[0.0]);
        assert_eq!(
            e.message,
            "the loop runs 1000000000000000001 times, more than the limit of 10000"
        );
    }

    #[test]
    fn a_long_accumulation_chain_is_too_large_and_a_short_one_loads() {
        let text = |n: usize| {
            format!(
                "function d = f(t, y)\n s = 0;\n for i = 1:{n}\n s = s + y(1);\n end\n d = s;\n end\n"
            )
        };
        assert_eq!(at(&text(100), &["a"], &[0.0], &[2.0]), vec![200.0]);
        let e = fail(&text(2000), &["a"], &[0.0]);
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
        assert!(e.message.contains("chain"), "{e}");
    }

    #[test]
    fn a_name_that_ends_in_a_digit_and_a_tick_in_the_state_names_still_load() {
        // `x1` read as a state while the function also has a local `x2`.
        let text = "function d = f(t, x)\n x2 = x(1);\n d = x2;\n end\n";
        let imp = from_function(&FunctionInput {
            text,
            init: &[1.0],
            ..Default::default()
        })
        .unwrap();
        assert!(
            load(&imp.ode).f(&[2.0], &[], 0.0) == vec![2.0],
            "{}",
            imp.ode
        );
    }

    mod no_panic {
        use super::*;
        use proptest::prelude::*;

        proptest! {
            #![proptest_config(ProptestConfig::with_cases(512))]

            #[test]
            fn file_shaped_text_never_panics(body in "[-a-z0-9+*/^()\\[\\];,.:' \n&|~<>=%@{}]{0,200}") {
                let text = format!("function d = f(t, y, p)\n{body}\nend\n");
                let _ = from_function(&FunctionInput {
                    text: &text,
                    params: &[("a".to_string(), 1.0)],
                    state_names: Some(&["x".to_string()]),
                    init: &[1.0],
                    ..Default::default()
                });
            }

            #[test]
            fn statements_never_panic(
                cond in "[-a-z0-9+*()<>=~&| ]{0,20}",
                a in "[-a-z0-9+*/^()' ]{0,20}",
                b in "[-a-z0-9+*/^()' ]{0,20}",
            ) {
                let text = format!(
                    "function d = f(t, y, p)\nif {cond}\nd = {a};\nelse\nd = {b};\nend\nfor i = 1:3\nd = d + {a};\nend\nend\n"
                );
                let _ = from_function(&FunctionInput {
                    text: &text,
                    params: &[("a".to_string(), 1.0)],
                    state_names: Some(&["x".to_string()]),
                    init: &[1.0],
                    ..Default::default()
                });
            }
        }
    }
}

mod review_fixes {
    use super::*;
    use pc_import::{FunctionSource, SourceKind};

    fn file(name: &str, text: &str) -> FunctionSource {
        FunctionSource {
            name: name.to_string(),
            kind: SourceKind::File,
            file: format!("{name}.m"),
            text: text.to_string(),
            ..Default::default()
        }
    }

    /// A run of transposes is read by parity, as 1.0.0 read it, so it cannot be too deep and
    /// cannot overflow the stack. (The first 1.0.1 build refused it as `tooLarge`.)
    #[test]
    fn a_long_transpose_run_is_read_by_parity_and_does_not_abort() {
        let text = format!("@(t,x) x(1){}", "'".repeat(300_000));
        assert_eq!(at(&text, &["x"], &[1.0], &[3.0]), vec![3.0]);
        let text = format!("@(t,x) x(1){}", "'".repeat(300_001));
        assert_eq!(at(&text, &["x"], &[1.0], &[3.0]), vec![3.0]);
    }

    #[test]
    fn a_long_known_false_elseif_chain_does_not_recurse() {
        let mut text = String::from("function d = f(t, y)\n d = 0;\n if 0\n d = 1;\n");
        for _ in 0..40_000 {
            text.push_str(" elseif 0\n d = 1;\n");
        }
        text.push_str(" else\n d = y(1);\n end\nend\n");
        assert!(text.len() < 1 << 20);
        let v = at(&text, &["a"], &[0.0], &[7.0]);
        assert_eq!(v, vec![7.0]);
    }

    #[test]
    fn a_call_after_a_state_dependent_return_is_not_hoisted_where_it_runs_always() {
        // `down` recurses. When y(1) > 0 the function returns before the call, so the call must
        // stay inside the `if` that guards it (lazy), and the value is right on both sides.
        let text = "function d = f(t, y)\n\
                    if y(1) > 0\n d = 1;\n return\n end\n\
                    z = down(y(1) + 3);\n d = z;\nend\n";
        let down = file(
            "down",
            "function r = down(n)\n if n > 0\n r = down(n - 1) + 1;\n else\n r = 0;\n end\nend\n",
        );
        let imp = from_function(&FunctionInput {
            text,
            state_names: Some(&s(&["a"])),
            init: &[0.0],
            functions: &[down],
            ..Default::default()
        })
        .unwrap();
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[2.0], &[], 0.0), vec![1.0]);
        assert_eq!(m.f(&[-1.0], &[], 0.0), vec![2.0]);
        // The call is not a fixed quantity of its own: it sits behind the return flag.
        assert!(!imp.ode.contains("\nz=down"), "{}", imp.ode);
    }

    #[test]
    fn column_vectors_stack_and_a_lone_column_keeps_its_shape() {
        let text =
            "function d = f(t, y)\n u = y(1:2);\n d = [u; y(3)] + [y(1); y(2); y(3)];\nend\n";
        assert_eq!(
            at(text, &["a", "b", "c"], &[0.0; 3], &[1.0, 2.0, 3.0]),
            vec![2.0, 4.0, 6.0]
        );
        let text = "function d = f(t, y)\n u = y(1:2);\n d = [u];\nend\n";
        assert_eq!(
            at(text, &["a", "b"], &[0.0; 2], &[1.0, 2.0]),
            vec![1.0, 2.0]
        );
    }

    #[test]
    fn looping_over_an_empty_array_with_columns_is_refused() {
        for z in ["zeros(0,3)", "zeros(0,1)"] {
            let text =
                format!("function d = f(t, y)\n d = y(1);\n for k = {z}\n d = 5;\n end\nend\n");
            let e = fail(&text, &["a"], &[0.0]);
            assert_eq!(e.kind, Kind::Unsupported, "{z}: {e}");
        }
        // 1 by 0 and 0 by 0 run no trips, as in MATLAB.
        let text = "function d = f(t, y)\n d = y(1);\n for k = zeros(1,0)\n d = 5;\n end\nend\n";
        assert_eq!(at(text, &["a"], &[0.0], &[3.0]), vec![3.0]);
    }

    #[test]
    fn zeros_of_one_element_is_unset_like_the_longer_vectors() {
        let text = "function d = f(t, y)\n a = zeros(1,1);\n d = a + y(1);\nend\n";
        assert_eq!(fail(text, &["a"], &[0.0]).kind, Kind::Mismatch);
        let text = "function d = f(t, y)\n a = zeros(2,1);\n d = a(1) + y(1);\nend\n";
        assert_eq!(fail(text, &["a"], &[0.0]).kind, Kind::Mismatch);
        let text = "function d = f(t, y)\n a = zeros(1,1);\n a(1) = 4;\n d = a + y(1);\nend\n";
        assert_eq!(at(text, &["a"], &[0.0], &[1.0]), vec![5.0]);
    }

    #[test]
    fn duplicate_function_names_are_refused() {
        let g = file("g", "function r = g(x)\n r = x;\nend\n");
        let e = from_function(&FunctionInput {
            text: "@(t,x) g(x(1))",
            state_names: Some(&s(&["x"])),
            init: &[0.0],
            functions: &[g.clone(), g],
            ..Default::default()
        })
        .expect_err("two functions called g");
        assert_eq!(e.kind, Kind::Mismatch);
        assert!(e.to_string().contains("more than once"), "{e}");
    }

    #[test]
    fn indexed_assignment_into_a_poisoned_variable_is_refused() {
        let text =
            "function d = f(t, y)\n if y(1) > 0\n w = 1;\n end\n w(1) = 2;\n d = y(1);\nend\n";
        assert_eq!(fail(text, &["a"], &[0.0]).kind, Kind::Undeclared);
    }

    #[test]
    fn deep_elements_become_quantities_and_shallow_ones_keep_the_1_0_0_text() {
        // A shallow element stays inline, as in 1.0.0.
        let imp = run("@(t,x) [x(2); -x(1)]", &["a", "b"], &[1.0, 0.0]);
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\ninit a=1,b=0\na'=b\nb'=(-a)\ndone\n"
        );
        // An element built by many accumulations is split into quantities.
        let text = "function d = f(t, y)\n s = y(1);\n v = [0 0];\n v(1) = y(1);\n \
                    for k = 1:30\n v(1) = v(1) + y(1);\n end\n d = [v(1); y(1)];\nend\n";
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        assert!(imp.ode.contains("v_2="), "{}", imp.ode);
        assert_eq!(load(&imp.ode).f(&[1.0, 0.0], &[], 0.0), vec![31.0, 1.0]);
    }
}

/// Inputs the released 1.0.0 translated, with the text it wrote (taken from a 1.0.0 run on
/// Windows MATLAB R2026b), and the defects of the 2026-12-18 verifier report.
mod release_1_0_1 {
    use super::*;

    fn plain(text: &str, init: &[f64]) -> pc_import::Imported {
        from_function(&FunctionInput {
            text,
            init,
            ..Default::default()
        })
        .unwrap_or_else(|e| panic!("{e}\n{text}"))
    }

    fn refused(text: &str, init: &[f64]) -> pc_import::ImportError {
        from_function(&FunctionInput {
            text,
            init,
            ..Default::default()
        })
        .expect_err("the import should fail")
    }

    /// `((y1+y1)+y1)...` with `n` terms, the way the printer writes a left-nested sum.
    fn sum_text(n: usize) -> String {
        let mut e = "y1".to_string();
        for _ in 1..n {
            e = format!("({e}+y1)");
        }
        e
    }

    // ---- 1.0.0 text ------------------------------------------------------------------------

    #[test]
    fn a_scalar_output_is_not_a_quantity_of_its_own() {
        let imp = plain("function d = f(t, y)\n d = -y(1);\nend\n", &[0.5]);
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\ninit y1=0.5\ny1'=(-y1)\ndone\n"
        );
        let text = "function d = f(t, y)\n b1 = y(1)*1;\n b2 = y(1)*2;\n d = b2 + b1;\nend\n";
        assert_eq!(
            plain(text, &[0.5]).ode,
            "# imported from MATLAB\ninit y1=0.5\nb1=(y1*1)\nb2=(y1*2)\ny1'=(b2+b1)\ndone\n"
        );
        // A scalar written as a one-element vector, and an output named like a state.
        let text = "function y1 = f(t, y)\n y1 = [-y(1)];\nend\n";
        assert_eq!(
            plain(text, &[0.5]).ode,
            "# imported from MATLAB\ninit y1=0.5\ny1'=(-y1)\ndone\n"
        );
    }

    #[test]
    fn a_deep_output_element_stays_inline() {
        let deep = sum_text(30);
        let want =
            format!("# imported from MATLAB\ninit y1=0.5,y2=0.1\ny1'={deep}\ny2'=y2\ndone\n");
        let sum = vec!["y(1)"; 30].join(" + ");
        let lit = format!("function d = f(t, y)\n d = [{sum}; y(2)];\nend\n");
        assert_eq!(plain(&lit, &[0.5, 0.1]).ode, want);
        let idx =
            format!("function d = f(t, y)\n d = zeros(2,1);\n d(1) = {sum};\n d(2) = y(2);\nend\n");
        assert_eq!(plain(&idx, &[0.5, 0.1]).ode, want);
        let local = format!("function d = f(t, y)\n a = {sum};\n d = [a; y(2)];\nend\n");
        assert!(plain(&local, &[0.5, 0.1]).ode.contains("a="));
    }

    #[test]
    fn a_reserved_local_name_gets_a_trailing_underscore_and_a_warning() {
        let text =
            "function d = f(t, y)\n done = y(1)*2;\n then = 8;\n d = [done + then; y(2)];\nend\n";
        let imp = plain(text, &[0.5, 0.1]);
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\ninit y1=0.5,y2=0.1\ndone_=(y1*2)\nthen_=8\n\
             y1'=(done_+then_)\ny2'=y2\ndone\n"
        );
        assert!(
            imp.warnings
                .iter()
                .any(|w| w.contains("`done` is written as `done_`")),
            "{:?}",
            imp.warnings
        );
    }

    // ---- limits that 1.0.0 did not have --------------------------------------------------

    #[test]
    fn nesting_counts_one_level_for_each_bracket_call_or_sign_as_in_1_0_0() {
        type Shape = fn(usize) -> String;
        let shapes: [(&str, Shape); 5] = [
            ("parentheses", |n| {
                format!("{}y(1){}", "(".repeat(n), ")".repeat(n))
            }),
            ("calls", |n| {
                format!("{}y(1){}", "sin(".repeat(n), ")".repeat(n))
            }),
            ("right nest", |n| {
                format!("{}y(1){}", "(y(1) + ".repeat(n), ")".repeat(n))
            }),
            ("minus", |n| format!("{}y(1)", "-".repeat(n))),
            ("not", |n| format!("{}y(1)", "~".repeat(n))),
        ];
        for (what, shape) in shapes {
            let ok = format!("function d = f(t, y)\n d = {};\nend\n", shape(64));
            from_function(&FunctionInput {
                text: &ok,
                init: &[0.5],
                ..Default::default()
            })
            .unwrap_or_else(|e| panic!("{what} 64: {e}"));
            let bad = format!("function d = f(t, y)\n d = {};\nend\n", shape(65));
            assert_eq!(refused(&bad, &[0.5]).kind, Kind::TooLarge, "{what} 65");
        }
    }

    #[test]
    fn nested_handles_stay_bounded() {
        let text = format!("@(t,x) {}x(1)", "@(x) ".repeat(5000));
        let e = from_function(&FunctionInput {
            text: &text,
            init: &[0.5],
            ..Default::default()
        })
        .expect_err("refused");
        assert!(matches!(e.kind, Kind::TooLarge | Kind::Unsupported), "{e}");
    }

    #[test]
    fn a_run_of_transposes_is_not_an_expression_depth() {
        for quotes in [1usize, 2, 3, 200, 201, 300_000] {
            let text = format!(
                "function d = f(t, y)\n d = y(1){};\nend\n",
                "'".repeat(quotes)
            );
            let imp = plain(&text, &[0.5]);
            assert_eq!(
                imp.ode, "# imported from MATLAB\ninit y1=0.5\ny1'=y1\ndone\n",
                "{quotes} quotes"
            );
        }
        let vec = "function d = f(t, y)\n d = [y(2) y(1)]'';\nend\n";
        assert_eq!(
            plain(vec, &[0.5, 0.1]).ode,
            "# imported from MATLAB\ninit y1=0.5,y2=0.1\ny1'=y2\ny2'=y1\ndone\n"
        );
    }

    #[test]
    fn varargin_is_refused_where_it_is_read_and_not_where_it_is_declared() {
        let unused = "function d = f(t, y, varargin)\n d = -y(1);\nend\n";
        assert_eq!(
            plain(unused, &[0.5]).ode,
            "# imported from MATLAB\ninit y1=0.5\ny1'=(-y1)\ndone\n"
        );
        let used = "function d = f(t, y, varargin)\n d = -y(1)*varargin(1);\nend\n";
        let e = refused(used, &[0.5]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("varargin"), "{e}");
        assert_eq!(e.line, Some(2), "{e}");
    }

    // ---- D2: valid MATLAB the importer does not translate is `unsupported` ------------------

    #[test]
    fn a_struct_field_a_dotted_call_and_a_cell_are_unsupported_with_a_position() {
        let field = "function d = f(t, y)\n s.k = 3;\n d = [s.k*y(1); y(2)];\nend\n";
        let e = refused(field, &[0.5, 0.1]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("s.k"), "{e}");
        assert_eq!((e.line, e.col), (Some(2), Some(3)), "{e}");
        let call = "function d = f(t, y)\n d = [pkg.fn(y(1)); y(2)];\nend\n";
        let e = refused(call, &[0.5, 0.1]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("pkg.fn"), "{e}");
        assert_eq!((e.line, e.col), (Some(2), Some(10)), "{e}");
        let cell = "function d = f(t, y)\n c = {1, 2};\n d = y(1);\nend\n";
        let e = refused(cell, &[0.5]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("cell"), "{e}");
        assert_eq!((e.line, e.col), (Some(2), Some(6)), "{e}");
        // A handle reads the same way.
        let e = refused("@(t,x) sx.k*x(1)", &[0.5]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("sx.k"), "{e}");
        // A dot that is not a field access stays a syntax error.
        let e = refused("function d = f(t, y)\n d = y(1) . 2;\nend\n", &[0.5]);
        assert_eq!(e.kind, Kind::Syntax, "{e}");
    }

    // ---- D3: a counter known when the function is translated -----------------------------

    #[test]
    fn a_known_counter_folds_to_a_constant() {
        let text = |n: usize| {
            format!(
                "function d = f(t, y)\n c = 0;\n for i = 1:{n}\n c = c + 1;\n end\n d = [c*y(1); y(2)];\nend\n"
            )
        };
        for n in [300usize, 400, 5000, 9000] {
            let imp = plain(&text(n), &[0.5, 0.1]);
            assert_eq!(
                load(&imp.ode).f(&[2.0, 0.0], &[], 0.0),
                vec![2.0 * n as f64, 0.0],
                "{n} trips"
            );
            assert!(!imp.ode.contains("c_400"), "{}", imp.ode);
        }
        // A sum with a known part and a state part: only the state part forms a chain.
        let mixed = "function d = f(t, y)\n c = 0;\n s = 0;\n for i = 1:50\n c = c + 2;\n s = s + y(1);\n end\n d = c + s;\nend\n";
        let imp = plain(mixed, &[0.5]);
        assert_eq!(load(&imp.ode).f(&[3.0], &[], 0.0), vec![100.0 + 150.0]);
    }

    #[test]
    fn a_state_dependent_accumulator_keeps_the_chain_limit() {
        let text = |n: usize| {
            format!(
                "function d = f(t, y)\n s = 0;\n for i = 1:{n}\n s = s + y(1)*i*1e-3;\n end\n d = s;\nend\n"
            )
        };
        let e = refused(&text(2000), &[0.5]);
        assert_eq!(e.kind, Kind::TooLarge, "{e}");
        assert!(e.message.contains("chain"), "{e}");
    }

    #[test]
    fn a_known_value_outside_a_loop_keeps_its_1_0_0_text() {
        let text =
            "function d = f(t, y)\n a1 = 1;\n a2 = -2;\n a3 = a1 + a2;\n d = a3*y(1);\nend\n";
        assert_eq!(
            plain(text, &[0.5]).ode,
            "# imported from MATLAB\ninit y1=0.5\na1=1\na2=(-2)\na3=(a1+a2)\ny1'=(a3*y1)\ndone\n"
        );
    }

    // ---- the engine's depth is the limit of a chain ---------------------------------------

    fn chain(n: usize, step: &str) -> String {
        let mut t = String::from("function d = f(t, y)\n a1 = y(1);\n");
        for k in 2..=n {
            t.push_str(&format!(
                " a{k} = {};\n",
                step.replace('P', &format!("a{}", k - 1))
            ));
        }
        t.push_str(&format!(" d = a{n};\nend\n"));
        t
    }

    /// 1.0.0 loaded exactly these many links on Windows MATLAB R2026b (jit and fallback), and
    /// refused one more. The importer's refusal falls on the same link.
    #[test]
    fn chains_that_1_0_0_loaded_still_pass_the_importer_and_one_more_does_not() {
        for (step, last) in [
            ("P + y(1)", 500usize),
            ("P*1.0001", 500),
            ("sin(P)", 500),
            ("P", 999),
            ("(P + y(1))*2", 333),
            ("sin(sin(P))", 333),
        ] {
            plain(&chain(last, step), &[0.5]);
            let e = refused(&chain(last + 1, step), &[0.5]);
            assert_eq!(e.kind, Kind::TooLarge, "{step} {}: {e}", last + 1);
            assert!(e.message.contains("chain"), "{step}: {e}");
        }
    }
}

/// L3: loops whose trip count depends on the state, `t` or a parameter are written as `.ode`
/// recursive functions. The values are checked against the loop run by hand.
mod dynamic_loops {
    use super::*;
    use pc_engine::Evaluator;

    fn eval(text: &str, names: &[&str], x: &[f64], t: f64) -> Vec<f64> {
        let imp = run(text, names, &vec![0.0; names.len()]);
        let mut a = common::load_with(&imp.ode, Evaluator::Fallback);
        let mut b = common::load_with(&imp.ode, Evaluator::Jit);
        let (u, v) = (a.f(x, &[], t), b.f(x, &[], t));
        assert_eq!(u, v, "fallback and jit differ");
        u
    }

    fn eval_err(text: &str, names: &[&str], x: &[f64], t: f64) -> String {
        let imp = run(text, names, &vec![0.0; names.len()]);
        let mut a = common::load_with(&imp.ode, Evaluator::Fallback);
        a.try_f(x, &[], t)
            .expect_err("the engine should refuse this point")
    }

    const HALVING: &str = "function d = f(t, y)\n z = abs(y(1)) + 1;\n k = 0;\n while z > 1.5\n z = z/2;\n k = k + 1;\n end\n d = [z; k];\n end\n";

    #[test]
    fn a_while_loop_on_the_state_gives_this_text() {
        let imp = run(HALVING, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(
            imp.ode,
            "# imported from MATLAB\ninit a=0,b=0\n\
             lp1v1(arg1,arg2)=(if((arg1>1.5))then(lp1v1((arg1/2),(arg2+1)))else(arg1))\n\
             lp1v2(arg1,arg2)=(if((arg1>1.5))then(lp1v2((arg1/2),(arg2+1)))else(arg2))\n\
             z=(abs(a)+1)\nk=0\nz_2=lp1v1(z,k)\nk_2=lp1v2(z,k)\na'=z_2\nb'=k_2\ndone\n"
        );
        assert!(
            imp.warnings
                .iter()
                .any(|w| w.contains("lp1v1") && w.contains("line 4")),
            "{:?}",
            imp.warnings
        );
        // |a| + 1 = 6 halves to 3 and 1.5 in 2 trips, 1.2 stays, 1.5 stays, 11 halves 3 times.
        for (x, z, k) in [
            (5.0, 1.5, 2.0),
            (-5.0, 1.5, 2.0),
            (0.2, 1.2, 0.0),
            (0.5, 1.5, 0.0),
            (10.0, 1.375, 3.0),
        ] {
            assert_eq!(
                eval(HALVING, &["a", "b"], &[x, 0.0], 0.0),
                vec![z, k],
                "x = {x}"
            );
        }
    }

    #[test]
    fn a_variable_nothing_reads_after_the_loop_gets_no_function() {
        let text = "function d = f(t, y)\n z = abs(y(1)) + 1;\n k = 0;\n while z > 1.5\n z = z/2;\n k = k + 1;\n end\n d = [z; y(2)];\n end\n";
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        assert!(
            imp.ode.contains("lp1v1(") && !imp.ode.contains("lp1v2("),
            "{}",
            imp.ode
        );
        assert_eq!(eval(text, &["a", "b"], &[5.0, 7.0], 0.0), vec![1.5, 7.0]);
    }

    #[test]
    fn a_for_loop_with_a_state_bound_counts_up_to_it() {
        let text = "function d = f(t, y)\n s = 0;\n for i = 1:floor(abs(y(1)))\n s = s + i*i;\n end\n d = [s; y(2)];\n end\n";
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        assert!(
            imp.ode.contains("arg2<=") || imp.ode.contains("(arg2<="),
            "{}",
            imp.ode
        );
        for (x, want) in [(4.7, 30.0), (-3.2, 14.0), (0.9, 0.0), (1.0, 1.0)] {
            assert_eq!(eval(text, &["a", "b"], &[x, 2.0], 0.0)[0], want, "x = {x}");
        }
    }

    #[test]
    fn a_descending_range_and_a_step_run_the_right_number_of_trips() {
        let text = "function d = f(t, y)\n s = 0;\n for i = round(y(1)):-2:1\n s = s*10 + i;\n end\n d = [s; 0];\n end\n";
        for (x, want) in [(7.2, 7531.0), (6.0, 642.0), (0.4, 0.0), (1.0, 1.0)] {
            assert_eq!(eval(text, &["a", "b"], &[x, 0.0], 0.0)[0], want, "x = {x}");
        }
        let text = "function d = f(t, y)\n s = 0;\n for i = 2:3:ceil(y(1))\n s = s + i;\n end\n d = [s; 0];\n end\n";
        for (x, want) in [(9.1, 2.0 + 5.0 + 8.0), (1.0, 0.0), (2.0, 2.0)] {
            assert_eq!(eval(text, &["a", "b"], &[x, 0.0], 0.0)[0], want, "x = {x}");
        }
    }

    #[test]
    fn a_break_on_the_state_leaves_the_loop_with_the_values_at_the_break() {
        let text = "function d = f(t, y)\n s = 0; n = 0;\n for i = 1:100\n s = s + i;\n n = i;\n if s > abs(y(1))\n break\n end\n end\n d = [s; n];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[10.0, 0.0], 0.0), vec![15.0, 5.0]);
        assert_eq!(eval(text, &["a", "b"], &[0.0, 0.0], 0.0), vec![1.0, 1.0]);
        assert_eq!(
            eval(text, &["a", "b"], &[1e9, 0.0], 0.0),
            vec![5050.0, 100.0]
        );
        // Assignments before the break count, the ones after it do not.
        let text = "function d = f(t, y)\n s = 0; n = 0;\n while true\n s = s + 1;\n if s > abs(y(1))\n break\n end\n n = n + 10;\n end\n d = [s; n];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[2.5, 0.0], 0.0), vec![3.0, 20.0]);
    }

    #[test]
    fn a_continue_on_the_state_skips_the_rest_of_the_trip() {
        let text = "function d = f(t, y)\n s = 0; c = 0;\n for i = 1:10\n if mod2(i) > y(1)\n continue\n end\n s = s + i;\n c = c + 1;\n end\n d = [s; c];\n end\n function r = mod2(i)\n r = i - 2*floor(i/2);\n end\n";
        // `mod2` is 1 for odd i, 0 for even. With y(1) = 0.5 only the even i add up.
        assert_eq!(eval(text, &["a", "b"], &[0.5, 0.0], 0.0), vec![30.0, 5.0]);
        assert_eq!(eval(text, &["a", "b"], &[1.5, 0.0], 0.0), vec![55.0, 10.0]);
    }

    #[test]
    fn a_loop_reads_the_state_t_a_fixed_quantity_and_a_parameter() {
        let text = "function d = f(t, y, p)\n a = 1 + y(1)^2;\n x = 0; n = 0;\n while x < a + t*p(1)\n x = x + 1;\n n = n + 1;\n end\n d = [x; n];\n end\n";
        let params = [("k".to_string(), 2.0)];
        let imp = from_function(&FunctionInput {
            text,
            params: &params,
            state_names: Some(&s(&["a", "b"])),
            init: &[0.0, 0.0],
            ..Default::default()
        })
        .unwrap();
        let mut m = load(&imp.ode);
        // a = 5, t*k = 3: stops once x >= 8.
        assert_eq!(m.f(&[2.0, 0.0], &[2.0], 1.5), vec![8.0, 8.0]);
        assert_eq!(m.f(&[2.0, 0.0], &[4.0], 1.5), vec![11.0, 11.0]);
    }

    #[test]
    fn a_vector_is_carried_element_by_element() {
        let text = "function d = f(t, y)\n v = [0 1];\n k = 0;\n while v(2) < abs(y(1)) + 2\n v = [v(2), v(1) + v(2)];\n k = k + 1;\n end\n d = [v(1) + k*0; v(2)];\n end\n";
        // Fibonacci pairs: (0,1) (1,1) (1,2) (2,3) (3,5) (5,8): stops at v(2) >= 6 for y(1) = 4.
        assert_eq!(eval(text, &["a", "b"], &[4.0, 0.0], 0.0), vec![5.0, 8.0]);
    }

    #[test]
    fn a_class_flag_that_changes_inside_the_loop_is_accepted() {
        let text = "function d = f(t, y)\n done = 0; n = 0;\n while ~done\n n = n + 1;\n done = n > abs(y(1));\n end\n d = [n; done];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[3.5, 0.0], 0.0), vec![4.0, 1.0]);
    }

    #[test]
    fn nine_carried_values_translate_and_ten_are_refused_with_the_count() {
        let nine = "function d = f(t, y)\n a1 = 0; a2 = 1; a3 = 2; a4 = 3; a5 = 4; a6 = 5; a7 = 6; a8 = 7; a9 = 0;\n while a9 < abs(y(1)) + 1\n a1 = a1 + a2*0.1;\n a2 = a2 - a1*0.1;\n a3 = a3 + 0.01;\n a4 = a4 + a3*0.001;\n a5 = a5*0.99;\n a6 = a6 + a5*0.01;\n a7 = a7 + 0.02;\n a8 = a8 - a7*0.001;\n a9 = a9 + 1;\n end\n d = [a1 + a4 + a6 + a8; a2 + a3 + a5 + a7 - y(2)];\n end\n";
        let got = eval(nine, &["a", "b"], &[2.2, 0.5], 0.0);
        assert!(got[0].is_finite() && got[1].is_finite(), "{got:?}");
        let ten = nine
            .replace("a9 = 0;", "a9 = 0; a10 = 1;")
            .replace("a9 = a9 + 1;", "a9 = a9 + 1;\n a10 = a10*1.01;");
        let e = fail(&ten, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("10 values") && e.message.contains("a10"),
            "{e}"
        );
        assert!(e.message.contains("at most 9"), "{e}");
        assert_eq!(e.line, Some(3), "{e}");
    }

    #[test]
    fn a_for_counter_takes_one_formal_of_the_nine() {
        // Eight carried values and the counter make nine.
        let eight = "function d = f(t, y)\n a1 = 0; a2 = 0; a3 = 0; a4 = 0; a5 = 0; a6 = 0; a7 = 0; a8 = 0;\n for i = 1:round(abs(y(1)))\n a1 = a1 + i; a2 = a2 + 1; a3 = a3 + 1; a4 = a4 + 1; a5 = a5 + 1; a6 = a6 + 1; a7 = a7 + 1; a8 = a8 + 1;\n end\n d = [a1 + a8; a2 + a3 + a4 + a5 + a6 + a7];\n end\n";
        assert_eq!(eval(eight, &["a", "b"], &[3.2, 0.0], 0.0), vec![9.0, 18.0]);
        let nine = eight
            .replace("a8 = 0;", "a8 = 0; a9 = 0;")
            .replace("a8 = a8 + 1;", "a8 = a8 + 1; a9 = a9 + 1;");
        let e = fail(&nine, &["a", "b"], &[0.0, 0.0]);
        assert!(e.message.contains("loop counter"), "{e}");
    }

    #[test]
    fn a_nan_condition_is_an_engine_error_where_matlab_raises_one() {
        let text = "function d = f(t, y)\n x = y(1); k = 0;\n while x\n x = (x - 1)/(x - 1)*0 + (x - 1)*0/0;\n k = k + 1;\n end\n d = [x; k];\n end\n";
        let e = eval_err(text, &["a", "b"], &[1.0, 0.0], 0.0);
        assert!(e.contains("NotFinite"), "{e}");
        // A comparison with NaN is just false.
        let text = "function d = f(t, y)\n x = y(1); k = 0;\n while x < 3 && k < 5\n x = x + 1;\n k = k + 1;\n end\n d = [x; k];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[0.0, 0.0], 0.0), vec![3.0, 3.0]);
    }

    #[test]
    fn a_loop_that_does_not_end_stops_with_the_recursion_error() {
        let text = "function d = f(t, y)\n x = abs(y(1)) + 1;\n while x > 0\n x = x + 1;\n end\n d = [x; y(2)];\n end\n";
        let e = eval_err(text, &["a", "b"], &[1.0, 0.0], 0.0);
        assert!(
            e.to_lowercase().contains("recurs") || e.contains("1000000"),
            "{e}"
        );
    }

    #[test]
    fn a_nan_range_end_is_an_engine_error_and_an_infinite_one_runs_no_trips() {
        let text = "function d = f(t, y)\n s = 0;\n for i = 1:floor(y(1)/y(2))\n s = s + 1;\n end\n d = [s; 0];\n end\n";
        let e = eval_err(text, &["a", "b"], &[0.0, 0.0], 0.0);
        assert!(e.contains("NotFinite"), "{e}");
        assert_eq!(eval(text, &["a", "b"], &[-3.0, 1.0], 0.0)[0], 0.0);
        assert_eq!(eval(text, &["a", "b"], &[7.5, 2.0], 0.0)[0], 3.0);
    }

    #[test]
    fn a_dynamic_loop_in_a_branch_runs_only_when_the_branch_is_taken() {
        let text = "function d = f(t, y)\n s = 0;\n if y(1) > 0\n x = 0;\n while x < y(1)\n x = x + 1;\n end\n s = x;\n end\n d = [s; 0];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[2.5, 0.0], 0.0)[0], 3.0);
        assert_eq!(eval(text, &["a", "b"], &[-2.5, 0.0], 0.0)[0], 0.0);
    }

    #[test]
    fn the_loop_variable_after_a_for_loop_with_known_ends_is_its_last_value() {
        let text = "function d = f(t, y)\n for it = 1:8\n if it > abs(y(1))\n break\n end\n end\n d = [it; 0];\n end\n";
        assert_eq!(eval(text, &["a", "b"], &[3.5, 0.0], 0.0)[0], 4.0);
        assert_eq!(eval(text, &["a", "b"], &[100.0, 0.0], 0.0)[0], 8.0);
        assert_eq!(eval(text, &["a", "b"], &[0.0, 0.0], 0.0)[0], 1.0);
    }

    #[test]
    fn a_variable_set_only_inside_the_loop_has_no_value_after_it() {
        let text = "function d = f(t, y)\n x = 0;\n while x < abs(y(1))\n x = x + 1;\n tmp = x*2;\n end\n d = [x; tmp];\n end\n";
        let e = fail(text, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Undeclared, "{e}");
        assert!(
            e.message.contains("`tmp`") && e.message.contains("line 3"),
            "{e}"
        );
        assert_eq!(e.line, Some(7), "{e}");
        // The loop variable of a loop whose end is not known has none either.
        let text = "function d = f(t, y)\n for k = 1:floor(abs(y(1)))\n end\n d = [k; 0];\n end\n";
        let e = fail(text, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Undeclared, "{e}");
    }

    #[test]
    fn what_stays_refused_has_a_position_and_a_reason() {
        let nested = "function d = f(t, y)\n s = 0;\n for i = 1:floor(abs(y(1)))\n for j = 1:floor(abs(y(2)))\n s = s + 1;\n end\n end\n d = [s; 0];\n end\n";
        let e = fail(nested, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("another such loop"), "{e}");
        assert_eq!(e.line, Some(4), "{e}");
        let ret = "function d = f(t, y)\n x = 0;\n while x < abs(y(1))\n x = x + 1;\n if x > 3\n d = [x; 0];\n return\n end\n end\n d = [x; 1];\n end\n";
        let e = fail(ret, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("`return`") && e.message.contains("`break`"),
            "{e}"
        );
        assert_eq!(e.line, Some(7), "{e}");
        let grow = "function d = f(t, y)\n v = [1 2];\n while numel(v) < 4 && v(1) < abs(y(1))\n v = [v v(1)];\n end\n d = [v(1); 0];\n end\n";
        let e = fail(grow, &["a", "b"], &[0.0, 0.0]);
        assert!(e.message.contains("changes its length"), "{e}");
        let frac = "function d = f(t, y)\n s = 0;\n for i = 0:0.5:abs(y(1))\n s = s + 1;\n end\n d = [s; 0];\n end\n";
        let e = fail(frac, &["a", "b"], &[0.0, 0.0]);
        assert!(e.message.contains("non-integer"), "{e}");
        let step = "function d = f(t, y)\n s = 0;\n for i = 1:y(1):9\n s = s + 1;\n end\n d = [s; 0];\n end\n";
        let e = fail(step, &["a", "b"], &[1.0, 0.0]);
        assert!(e.message.contains("step"), "{e}");
    }

    #[test]
    fn a_while_condition_on_a_captured_parameter_is_a_run_time_condition() {
        let caps = [("lim".to_string(), vec![3.0])];
        let text = "function d = f(t, y)\n x = 0;\n while x < lim\n x = x + 1;\n end\n d = [x; 0];\n end\n";
        let imp = from_function(&FunctionInput {
            text,
            captures: &caps,
            state_names: Some(&s(&["a", "b"])),
            init: &[0.0, 0.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap();
        assert!(imp.ode.contains("par lim=3"), "{}", imp.ode);
        let mut m = load(&imp.ode);
        assert_eq!(m.f(&[0.0, 0.0], &[3.0], 0.0)[0], 3.0);
        assert_eq!(m.f(&[0.0, 0.0], &[5.0], 0.0)[0], 5.0);
    }

    #[test]
    fn newton_for_a_square_root_matches_the_loop_to_the_last_bit() {
        // The tolerance is `1e-12*a`: every comparison operand is parenthesized in the text.
        let text = "function d = f(t, y)\n a = 1 + y(1)*y(1);\n x = a;\n while abs(x*x - a) > 1e-12*a\n x = 0.5*(x + a/x);\n end\n d = [x; 0];\n end\n";
        let sqrt_by_hand = |a: f64| {
            let mut x = a;
            while (x * x - a).abs() > 1e-12 * a {
                x = 0.5 * (x + a / x);
            }
            x
        };
        for v in [0.0, 0.3, 1.0, 2.5, -4.0, 30.0] {
            let got = eval(text, &["a", "b"], &[v, 0.0], 0.0)[0];
            assert_eq!(
                got.to_bits(),
                sqrt_by_hand(1.0 + v * v).to_bits(),
                "y = {v}"
            );
        }
    }

    #[test]
    fn the_same_loop_in_a_known_range_still_unrolls_as_before() {
        let text = "function d = f(t, y)\n s = 0;\n for i = 1:3\n s = s + i*y(1);\n end\n d = [s; 0];\n end\n";
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        assert!(!imp.ode.contains("lp1"), "{}", imp.ode);
        let text = "function d = f(t, y)\n k = 0;\n while k < 3\n k = k + 1;\n end\n d = [k*y(1); 0];\n end\n";
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        assert!(!imp.ode.contains("lp1"), "{}", imp.ode);
    }

    #[test]
    fn a_loop_inside_a_recursive_function_is_refused_by_name() {
        let text = "function d = f(t, y)\n d = [g(abs(y(1)), 3); 0];\n end\n function r = g(x, n)\n if n <= 0\n r = x;\n else\n s = 0;\n while s < x\n s = s + 1;\n end\n r = g(s, n - 1);\n end\n end\n";
        let e = fail(text, &["a", "b"], &[0.0, 0.0]);
        assert!(e.message.contains("recursive function"), "{e}");
    }
}

/// The inputs of an emitted `.ode` function are `arg1` to `argK`, and `.ode` reserves those names
/// for everything else. A model name that is spelled like a formal is written with a trailing
/// `_`, and the formal still means the formal. Values are compared bit for bit with the same
/// arithmetic done by hand.
mod formal_names {
    use super::*;
    use pc_engine::Evaluator;
    use pc_import::{FunctionSource, SourceKind};

    fn file(name: &str, text: &str) -> FunctionSource {
        FunctionSource {
            name: name.to_string(),
            kind: SourceKind::File,
            file: format!("{name}.m"),
            text: text.to_string(),
            ..Default::default()
        }
    }

    fn import(
        text: &str,
        funcs: &[FunctionSource],
        params: &[(&str, f64)],
        states: &[&str],
    ) -> Result<pc_import::Imported, pc_import::ImportError> {
        let params: Vec<(String, f64)> = params.iter().map(|(n, v)| (n.to_string(), *v)).collect();
        from_function(&FunctionInput {
            text,
            functions: funcs,
            params: &params,
            state_names: Some(&s(states)),
            init: &vec![0.0; states.len()],
            ..Default::default()
        })
    }

    /// The right side on the fallback and the JIT evaluator, which must agree to the bit.
    fn f(imp: &pc_import::Imported, x: &[f64], p: &[f64], t: f64) -> Vec<f64> {
        let a = common::load_with(&imp.ode, Evaluator::Fallback).f(x, p, t);
        let b = common::load_with(&imp.ode, Evaluator::Jit).f(x, p, t);
        let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
        assert_eq!(bits(&a), bits(&b), "fallback and jit differ\n{}", imp.ode);
        a
    }

    fn same(got: &[f64], want: &[f64], what: &str) {
        let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
        assert_eq!(bits(got), bits(want), "{what}: got {got:?} want {want:?}");
    }

    const PARAM_LOOP: &str = "function d = f(t, y, p)\n x = abs(y(1));\n k = 0;\n while x < 30\n x = x*1.5 + p(1) + 1;\n k = k + 1;\n end\n d = [x; k];\n end\n";

    fn param_loop(y: f64, p: f64) -> Vec<f64> {
        let (mut x, mut k) = (y.abs(), 0.0);
        while x < 30.0 {
            x = x * 1.5 + p + 1.0;
            k += 1.0;
        }
        vec![x, k]
    }

    #[test]
    fn a_parameter_named_arg1_does_not_replace_the_formal_of_a_loop() {
        let imp = import(PARAM_LOOP, &[], &[("arg1", 2.0)], &["a", "b"]).unwrap();
        assert!(imp.ode.contains("par arg1_=2"), "{}", imp.ode);
        for (y, p) in [(1.0, 2.0), (-4.0, 0.5), (0.0, 3.25), (31.0, 1.0)] {
            same(&f(&imp, &[y, 0.0], &[p], 0.0), &param_loop(y, p), "arg1");
        }
    }

    #[test]
    fn parameters_named_arg1_and_arg2_swapped_keep_their_places() {
        let text = "function d = f(t, y, p)\n x = abs(y(1));\n k = 0;\n while x < 30\n x = x*1.5 + p(2)*0.01 + p(1) + 1;\n k = k + 1;\n end\n d = [x; k + p(2)];\n end\n";
        let imp = import(text, &[], &[("arg2", 0.5), ("arg1", 3.0)], &["a", "b"]).unwrap();
        for (y, a2, a1) in [(1.0, 0.5, 3.0), (-4.0, 2.0, 0.25), (7.5, 0.0, 1.5)] {
            let (mut x, mut k) = (f64::abs(y), 0.0);
            while x < 30.0 {
                x = x * 1.5 + a1 * 0.01 + a2 + 1.0;
                k += 1.0;
            }
            same(&f(&imp, &[y, 0.0], &[a2, a1], 0.0), &[x, k + a1], "swapped");
        }
        // The same, with the parameters in the other order of declaration.
        let imp = import(text, &[], &[("arg1", 3.0), ("arg2", 0.5)], &["a", "b"]).unwrap();
        let (mut y2, mut k2) = (2.0f64, 0.0);
        while y2 < 30.0 {
            y2 = y2 * 1.5 + 0.5 * 0.01 + 3.0 + 1.0;
            k2 += 1.0;
        }
        same(
            &f(&imp, &[2.0, 0.0], &[3.0, 0.5], 0.0),
            &[y2, k2 + 0.5],
            "declared order",
        );
    }

    #[test]
    fn a_parameter_in_the_condition_of_a_loop_keeps_its_name() {
        let text = "function d = f(t, y, p)\n x = y(1);\n k = 0;\n while x < p(1)*4 + t\n x = x + abs(p(2)) + 0.3;\n k = k + 1;\n end\n d = [x; k];\n end\n";
        let imp = import(text, &[], &[("arg1", 1.0), ("arg2", 0.5)], &["a", "b"]).unwrap();
        for (y, t, a1, a2) in [
            (0.5, 0.0, 2.0, 0.5),
            (-3.0, 1.5, 1.0, 0.25),
            (9.0, 0.3, 1.0, 1.0),
        ] {
            let (mut x, mut k) = (y, 0.0);
            while x < a1 * 4.0 + t {
                x = x + f64::abs(a2) + 0.3;
                k += 1.0;
            }
            same(&f(&imp, &[y, 0.0], &[a1, a2], t), &[x, k], "condition");
        }
    }

    #[test]
    fn states_named_arg1_and_arg2_are_read_as_states() {
        let text = "function d = f(t, y)\n x = abs(y(1));\n k = 0;\n while x < 30\n x = x*1.5 + abs(y(2))*0.01 + 1;\n k = k + 1;\n end\n d = [x; k];\n end\n";
        let imp = import(text, &[], &[], &["arg1", "arg2"]).unwrap();
        assert!(
            imp.ode.contains("arg1_") && imp.ode.contains("arg2_"),
            "{}",
            imp.ode
        );
        for (a, b) in [(1.0, 2.0), (-4.0, 0.5), (0.0, -3.0)] {
            let (mut x, mut k) = (f64::abs(a), 0.0);
            while x < 30.0 {
                x = x * 1.5 + f64::abs(b) * 0.01 + 1.0;
                k += 1.0;
            }
            same(&f(&imp, &[a, b], &[], 0.0), &[x, k], "states");
        }
    }

    #[test]
    fn a_variable_named_arg1_or_arg2_in_a_loop_function() {
        let text = "function d = f(t, y)\n arg1 = y(2)*3;\n arg2 = 0.5;\n x = abs(y(1));\n k = 0;\n while x < 30\n x = x*1.5 + arg1*arg1*0.01 + arg2 + 1;\n k = k + 1;\n end\n d = [x; k];\n end\n";
        let imp = import(text, &[], &[], &["a", "b"]).unwrap();
        for (a, b) in [(1.0, 2.0), (-4.0, 0.5), (0.0, -3.0)] {
            let (a1, a2) = (b * 3.0, 0.5);
            let (mut x, mut k) = (f64::abs(a), 0.0);
            while x < 30.0 {
                x = x * 1.5 + a1 * a1 * 0.01 + a2 + 1.0;
                k += 1.0;
            }
            same(&f(&imp, &[a, b], &[], 0.0), &[x, k], "variables");
        }
    }

    #[test]
    fn a_variable_named_arg1_in_a_private_helper_of_a_loop_model() {
        let helper = file(
            "h56",
            "function r = h56(x)\n lp1v1 = x*3;\n lp1v2 = lp1v1 + 1;\n arg1 = lp1v2 - 2;\n r = arg1*lp1v1;\n end\n",
        );
        let text = "function d = f(t, y)\n x = abs(y(1));\n while x < 12\n x = x + 1.7 + abs(y(2));\n end\n r = h56(x);\n d = [r; x];\n end\n";
        let imp = import(text, &[helper], &[], &["a", "b"]).unwrap();
        for (a, b) in [(1.0, 2.0), (-4.0, 0.5), (0.0, -3.0)] {
            let mut x = f64::abs(a);
            while x < 12.0 {
                x = x + 1.7 + f64::abs(b);
            }
            let (l1, a1) = (x * 3.0, x * 3.0 + 1.0 - 2.0);
            same(&f(&imp, &[a, b], &[], 0.0), &[a1 * l1, x], "helper");
        }
    }

    const REC: &str =
        "function r = pw(x)\n if x < 1\n r = x;\n else\n r = 0.5*pw(x*0.5);\n end\n end\n";

    fn pw(mut x: f64) -> f64 {
        let mut halves = 0;
        while x >= 1.0 {
            x *= 0.5;
            halves += 1;
        }
        for _ in 0..halves {
            x *= 0.5;
        }
        x
    }

    #[test]
    fn a_variable_named_arg1_next_to_a_recursive_function() {
        let text = "function d = f(t, y)\n arg1 = y(2)*2;\n d = [pw(y(1)) + arg1; y(1)];\n end\n";
        let imp = import(text, &[file("pw", REC)], &[], &["a", "b"]).unwrap();
        for (a, b) in [(0.5, 1.0), (7.0, -2.0), (100.0, 0.25)] {
            same(
                &f(&imp, &[a, b], &[], 0.0),
                &[pw(a) + b * 2.0, a],
                "recursive",
            );
        }
    }

    #[test]
    fn a_recursive_function_whose_input_is_named_arg1() {
        let rec = "function r = pw(arg1)\n if arg1 < 1\n r = arg1;\n else\n r = 0.5*pw(arg1*0.5);\n end\n end\n";
        let text = "function d = f(t, y)\n d = [pw(y(1)); y(2)];\n end\n";
        let imp = import(text, &[file("pw", rec)], &[], &["a", "b"]).unwrap();
        for a in [0.5, 7.0, 100.0] {
            same(&f(&imp, &[a, 0.0], &[], 0.0), &[pw(a), 0.0], "input arg1");
        }
    }

    #[test]
    fn a_captured_value_named_arg1_becomes_the_parameter_arg1_underscore() {
        let caps = [("arg1".to_string(), vec![2.0])];
        let imp = from_function(&FunctionInput {
            text: "@(t,y) [lp(y(1), arg1); y(2)]",
            captures: &caps,
            functions: &[file(
                "lp",
                "function r = lp(x, c)\n x = abs(x);\n while x < 30\n x = x*1.5 + c + 1;\n end\n r = x;\n end\n",
            )],
            state_names: Some(&s(&["a", "b"])),
            init: &[0.0, 0.0],
            captured_as_params: CapturedAsParams::All,
            ..Default::default()
        })
        .unwrap();
        assert!(imp.ode.contains("arg1_=2"), "{}", imp.ode);
        for (a, c) in [(1.0, 2.0), (-4.0, 0.5)] {
            same(
                &f(&imp, &[a, 0.0], &[c], 0.0),
                &[param_loop(a, c)[0], 0.0],
                "captured",
            );
        }
    }

    #[test]
    fn a_variable_named_arg01_is_renamed_like_arg1() {
        let text = "function d = f(t, y)\n arg01 = y(2);\n x = abs(y(1));\n while x < 30\n x = x*1.5 + arg01 + 1;\n end\n d = [x; arg01];\n end\n";
        let imp = import(text, &[], &[], &["a", "b"]).unwrap();
        assert!(
            imp.ode.contains("arg01_=") && !imp.ode.replace("arg01_", "").contains("arg01"),
            "{}",
            imp.ode
        );
        let (mut x, c) = (3.0f64, 0.75);
        while x < 30.0 {
            x = x * 1.5 + c + 1.0;
        }
        same(&f(&imp, &[3.0, c], &[], 0.0), &[x, c], "arg01");
    }

    #[test]
    fn a_variable_and_its_renamed_spelling_do_not_collide() {
        for text in [
            "function d = f(t, y)\n arg1_ = y(1)*2;\n arg1 = y(2)*3;\n d = [arg1_ + arg1; arg1_ - arg1];\n end\n",
            "function d = f(t, y)\n arg1 = y(2)*3;\n arg1_ = y(1)*2;\n d = [arg1_ + arg1; arg1_ - arg1];\n end\n",
        ] {
            let imp = import(text, &[], &[], &["a", "b"]).unwrap();
            let (u, v) = (1.5f64 * 2.0, 0.25f64 * 3.0);
            same(&f(&imp, &[1.5, 0.25], &[], 0.0), &[u + v, u - v], text);
        }
    }

    #[test]
    fn two_parameters_that_are_one_name_in_ode_are_refused_by_name() {
        let e = import(
            PARAM_LOOP,
            &[],
            &[("arg1", 2.0), ("arg1_", 1.0)],
            &["a", "b"],
        )
        .expect_err("arg1 is written arg1_");
        assert_eq!(e.kind, Kind::NameCollision, "{e}");
        assert!(
            e.message.contains("arg1") && e.message.contains("arg1_"),
            "{e}"
        );
    }

    #[test]
    fn a_parameter_or_state_named_arg1_and_a_variable_named_arg1_underscore() {
        let text = "function d = f(t, y, p)\n arg1_ = y(1)*2;\n d = [arg1_ + p(1); y(2)];\n end\n";
        let imp = import(text, &[], &[("arg1", 0.5)], &["a", "b"]).unwrap();
        same(&f(&imp, &[1.5, 0.0], &[0.5], 0.0), &[3.5, 0.0], "parameter");
        let text = "function d = f(t, y)\n arg1_ = y(1)*2;\n d = [arg1_ + y(2); y(2)];\n end\n";
        let imp = import(text, &[], &[], &["arg1", "b"]).unwrap();
        same(&f(&imp, &[1.5, 0.25], &[], 0.0), &[3.25, 0.25], "state");
    }
}

/// The variable of a `for` loop that runs at run time keeps the last value the body gave it.
/// Each trip starts with the counter again, so only the value at the end of the last trip (or at
/// the `break`) is seen after the loop. The expected values are the loops written out in Rust.
mod loop_variable {
    use super::*;
    use pc_engine::Evaluator;

    fn eval(text: &str, x: &[f64]) -> Vec<f64> {
        let imp = run(text, &["a", "b"], &[0.0, 0.0]);
        let a = common::load_with(&imp.ode, Evaluator::Fallback).f(x, &[], 0.0);
        let b = common::load_with(&imp.ode, Evaluator::Jit).f(x, &[], 0.0);
        assert_eq!(a, b, "fallback and jit differ\n{}", imp.ode);
        a
    }

    fn same(got: &[f64], want: &[f64], what: &str) {
        let bits = |v: &[f64]| v.iter().map(|x| x.to_bits()).collect::<Vec<_>>();
        assert_eq!(bits(got), bits(want), "{what}: got {got:?} want {want:?}");
    }

    const POINTS: [(f64, f64); 10] = [
        (0.5, 0.0),
        (1.0, 2.0),
        (1.5, -1.0),
        (2.0, 0.3),
        (4.0, 4.0),
        (9.0, 1.0),
        (-3.0, 0.7),
        (0.0, 5.0),
        (7.0, 3.0),
        (6.5, 1.5),
    ];

    const V64: &str = "function d = f(t, y)\n acc = 0;\n for k = 1:6\n if y(1)*k > 8\n break\n end\n k = k*2;\n acc = acc + k;\n end\n d = [acc; k];\n end\n";

    #[test]
    fn a_body_that_doubles_the_loop_variable_leaves_the_doubled_value() {
        // The trip count is 6 unless y1*k > 8 stops it; k is 12 after a full run.
        for (a, b) in POINTS {
            let (mut acc, mut kv) = (0.0, 0.0);
            for k in 1..=6 {
                kv = k as f64;
                if a * kv > 8.0 {
                    break;
                }
                kv *= 2.0;
                acc += kv;
            }
            same(&eval(V64, &[a, b]), &[acc, kv], &format!("y = {a}"));
        }
    }

    #[test]
    fn an_assignment_on_some_trips_only() {
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:6\n if y(1)*k > 8\n break\n end\n if y(2) > 0.5*k\n k = k + 10;\n end\n acc = acc + k;\n end\n d = [acc; k];\n end\n";
        for (a, b) in POINTS {
            let (mut acc, mut kv) = (0.0, 0.0);
            for k in 1..=6 {
                kv = k as f64;
                if a * kv > 8.0 {
                    break;
                }
                if b > 0.5 * kv {
                    kv += 10.0;
                }
                acc += kv;
            }
            same(&eval(text, &[a, b]), &[acc, kv], &format!("y = {a} {b}"));
        }
    }

    #[test]
    fn an_assignment_and_then_continue() {
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:6\n if y(2)*k > 3\n k = k + 100;\n continue\n end\n acc = acc + k;\n end\n d = [acc; k];\n end\n";
        for (a, b) in POINTS {
            let (mut acc, mut kv) = (0.0, 0.0);
            for k in 1..=6 {
                kv = k as f64;
                if b * kv > 3.0 {
                    kv += 100.0;
                    continue;
                }
                acc += kv;
            }
            same(&eval(text, &[a, b]), &[acc, kv], &format!("y = {a} {b}"));
        }
    }

    #[test]
    fn a_nested_if_and_a_break_after_the_assignment() {
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:5\n if y(1) > k\n if y(2) > 1\n k = k*3;\n end\n end\n if acc > y(1)*4\n break\n end\n acc = acc + k;\n end\n d = [acc; k];\n end\n";
        for (a, b) in POINTS {
            let (mut acc, mut kv) = (0.0, 0.0);
            for k in 1..=5 {
                kv = k as f64;
                if a > kv && b > 1.0 {
                    kv *= 3.0;
                }
                if acc > a * 4.0 {
                    break;
                }
                acc += kv;
            }
            same(&eval(text, &[a, b]), &[acc, kv], &format!("y = {a} {b}"));
        }
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:4\n k = k + 1;\n if acc > y(1)\n break\n end\n acc = acc + k;\n end\n d = [acc; k];\n end\n";
        for (a, b) in POINTS {
            let (mut acc, mut kv) = (0.0, 0.0);
            for k in 1..=4 {
                kv = k as f64 + 1.0;
                if acc > a {
                    break;
                }
                acc += kv;
            }
            same(&eval(text, &[a, b]), &[acc, kv], &format!("y = {a} {b}"));
        }
    }

    #[test]
    fn a_loop_variable_nothing_reads_afterwards_costs_no_slot() {
        // Nine carried values and the counter would be ten inputs with a slot for `k`.
        let names: Vec<String> = (1..=8).map(|i| format!("c{i}")).collect();
        let mut text = String::from("function d = f(t, y)\n");
        for n in &names {
            text.push_str(&format!(" {n} = 0;\n"));
        }
        text.push_str(" for k = 1:6\n if y(1)*k > 8\n break\n end\n k = k*2;\n");
        for n in &names {
            text.push_str(&format!(" {n} = {n} + k;\n"));
        }
        text.push_str(" end\n d = [c1 + c2 + c3 + c4 + c5 + c6 + c7 + c8; 0];\n end\n");
        let x = eval(&text, &[1.0, 0.0]);
        same(
            &x,
            &[8.0 * (2.0 + 4.0 + 6.0 + 8.0 + 10.0 + 12.0), 0.0],
            "unread",
        );
        let text = text.replace("d = [c1", "d = [k + c1");
        let e = fail(&text, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(e.message.contains("`k`") && e.message.contains("9"), "{e}");
        assert!(e.line.is_some(), "{e}");
    }

    #[test]
    fn a_loop_variable_after_a_loop_with_an_unknown_range_is_refused_when_read() {
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:floor(abs(y(1)))\n k = k*2;\n acc = acc + k;\n end\n d = [acc; k];\n end\n";
        let e = fail(text, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Undeclared, "{e}");
        assert!(e.line.is_some(), "{e}");
        // Not read afterwards, it is fine.
        let text = "function d = f(t, y)\n acc = 0;\n for k = 1:floor(abs(y(1)))\n k = k*2;\n acc = acc + k;\n end\n d = [acc; 0];\n end\n";
        same(
            &eval(text, &[2.5, 0.0]),
            &[2.0 + 4.0, 0.0],
            "unread unknown range",
        );
    }

    #[test]
    fn writing_into_the_state_vector_inside_a_run_time_loop_says_so() {
        for text in [
            "function d = f(t, y)\n n = 0;\n while y(1) < 10\n y = y*1.5 + 1;\n n = n + 1;\n end\n d = [y(1) + y(2); n];\n end\n",
            "function d = f(t, y)\n n = 0;\n while abs(y(1)) < 10\n y(1) = y(1)*1.5 + 1.2;\n n = n + 1;\n end\n d = [y(1) - y(2); n];\n end\n",
        ] {
            let e = fail(text, &["a", "b"], &[0.0, 0.0]);
            assert_eq!(e.kind, Kind::Unsupported, "{e}");
            assert!(
                e.message
                    .contains("`y` is the state vector (or an element of it)")
                    && e.message.contains("assigned inside a `while` loop")
                    && e.message.contains("trip count depends on the state"),
                "{e}"
            );
            assert!(!e.message.contains("all have a value"), "{e}");
            assert!(e.line.is_some(), "{e}");
        }
        let text = "function d = f(t, y, p)\n n = 0;\n while y(1) < 10\n p(1) = p(1) + 1;\n y(1) = y(1) + p(1);\n end\n d = [y(1); n];\n end\n";
        let e = fail(text, &["a", "b"], &[0.0, 0.0]);
        assert!(e.message.contains("`p` is the parameter vector"), "{e}");
    }

    #[test]
    fn a_loop_variable_the_body_makes_a_vector_costs_nothing_until_it_is_read() {
        let body = "function d = f(t, y)\n acc = 0;\n for k = 1:6\n if y(1)*k > 8\n break\n end\n k = [k; 2*k];\n acc = acc + k(1) + k(2);\n end\n d = [acc; 0];\n end\n";
        for (a, b) in POINTS {
            let mut acc = 0.0;
            for k in 1..=6 {
                let kv = k as f64;
                if a * kv > 8.0 {
                    break;
                }
                acc = acc + kv + 2.0 * kv;
            }
            same(&eval(body, &[a, b]), &[acc, 0.0], &format!("y = {a} {b}"));
        }
        let read = body.replace("d = [acc; 0]", "d = [acc; k(1)]");
        let e = fail(&read, &["a", "b"], &[0.0, 0.0]);
        assert_eq!(e.kind, Kind::Unsupported, "{e}");
        assert!(
            e.message.contains("`k`") && e.message.contains("vector"),
            "{e}"
        );
        assert!(e.line.is_some(), "{e}");
    }
}
