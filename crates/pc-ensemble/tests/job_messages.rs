//! The texts of job errors: short numbers, the member of a parameter, and `t0` for the first
//! sample time (codegen-5, unsafe-5, enscpu-11).

mod common;

use common::*;
use pc_ensemble::abi::pack;
use pc_ensemble::job::{Label, validate};
use pc_ensemble::multi::Coverage;
use pc_ensemble::{
    Job, Math, Method, Output, Params, Precision, StackLayout, StackRan, Status, Tape,
};

const RK4: Method = Method::Rk4 { dt: 1e-3 };

fn message(job: &Job) -> String {
    validate(job).expect_err("the job is refused").to_string()
}

#[test]
fn a_huge_t1_is_printed_in_exponent_form() {
    let m = build_model(DECAY);
    let j = job(&m, 1, &[1.0], &[2.0], 1e300, RK4, Precision::Double);
    let text = message(&j);
    assert!(text.len() < 220, "{} characters: {text}", text.len());
    assert!(text.contains("between 0 and 1e300"), "{text}");
    assert!(text.contains("step limit"), "{text}");
}

#[test]
fn a_value_out_of_single_precision_is_short() {
    let m = build_model(DECAY);
    let cases: [(&[f64], &[f64], &str); 2] = [
        (&[1.0, -1e308], &[1.0], "x0[0] of member 2 (-1e308)"),
        (&[1.0, 2.0], &[1e300], "parameter 0 (1e300)"),
    ];
    for (x0, p, want) in cases {
        let j = job(&m, 2, x0, p, 1.0, RK4, Precision::Single);
        let text = message(&j);
        assert!(text.len() < 200, "{} characters: {text}", text.len());
        assert!(text.contains(want), "{text}");
    }
}

#[test]
fn a_bad_parameter_of_one_member_names_the_member() {
    let m = build_model(DECAY);
    let p = [1.0, 1e39];
    let mut j = job(&m, 2, &[1.0, 1.0], &[], 1.0, RK4, Precision::Single);
    j.params = Params::PerMember(&p);
    let text = message(&j);
    assert!(text.contains("parameter 0 of member 2 (1e39)"), "{text}");
}

#[test]
fn the_first_sample_time_is_compared_with_t0() {
    let m = build_model(DECAY);
    let mut j = job(&m, 1, &[1.0], &[1.0], 1.0, RK4, Precision::Double);
    j.output = Output::Samples(vec![0.0, 1.0]);
    let text = message(&j);
    assert!(
        text.contains("sample time 0 (0) must be finite, greater than t0 (0)"),
        "{text}"
    );

    j.output = Output::Samples(vec![0.5, 0.5, 1.0]);
    let text = message(&j);
    assert!(
        text.contains("sample time 1 (0.5)") && text.contains("the one before it"),
        "{text}"
    );

    // In single precision 1 + 1e-9 is 1, so the first sample is not after t0 there.
    let mut j = job(&m, 1, &[1.0], &[1.0], 2.0, RK4, Precision::Single);
    j.t0 = 1.0;
    j.output = Output::Samples(vec![1.0 + 1e-9, 2.0]);
    let text = message(&j);
    assert!(text.contains("is not later than t0"), "{text}");
}

#[test]
fn the_internal_checks_of_a_run_count_members_from_1() {
    let m = build_model(DECAY);
    let j = job(&m, 2, &[1.0, 1.0], &[1.0], 1.0, RK4, Precision::Double);
    let checked = validate(&j).expect("validate");
    let tape = Tape::build(&m).expect("tape");
    let mut p = pack::<f64>(&j, &checked, &tape);
    let per_member = p.ctl.len() / 2;
    p.ctl[0] = u32::from(Status::Ok.code());
    p.ctl[per_member] = 99;
    let label = Label {
        backend: "cpu".into(),
        device: "test".into(),
        driver: "test".into(),
        precision: Precision::Double,
        math: Math::Exact,
        stack: StackLayout::Member,
        stack_ran: StackRan::Member,
        sorted: false,
    };
    let text = p.finish(label).expect_err("code 99").to_string();
    assert!(
        text.contains("member 2 ended with status code 99"),
        "{text}"
    );

    let mut c = Coverage::new(10);
    c.mark(3..5).expect("first write");
    let text = c.mark(4..6).expect_err("twice").to_string();
    assert!(text.contains("member 5 was written twice"), "{text}");
    let text = c.mark(8..12).expect_err("past the end").to_string();
    assert!(text.contains("members 9 to 12"), "{text}");
}

#[test]
fn a_part_outside_the_result_is_named_by_its_members() {
    let m = build_model(DECAY);
    let x0 = [1.0; 10];
    let j = job(&m, 10, &x0, &[1.0], 1.0, RK4, Precision::Double);
    let mut whole = run(&j);
    let part = run(&job(&m, 4, &x0[..4], &[1.0], 1.0, RK4, Precision::Double));
    let text = whole
        .place(8..12, part)
        .expect_err("past the end")
        .to_string();
    assert!(
        text.contains("members 9 to 12 are not a range of the 10 members"),
        "{text}"
    );
}
