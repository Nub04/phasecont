//! Single precision at large times (enscpu-4): a job whose times single numbers cannot hold
//! is refused with the numbers and the way out, never run with other times.

mod common;

use common::*;
use pc_ensemble::job::validate;
use pc_ensemble::{Job, Method, Output, Precision, Status};

/// Counts time: x(t1) = t1 - t0 from 0.
const CLOCK: &str = "x'=1\ndone\n";

fn refusal(job: &Job) -> String {
    let text = validate(job).expect_err("the job is refused").to_string();
    assert!(text.contains("single precision"), "{text}");
    assert!(
        text.contains("use double precision, or a time that starts at 0"),
        "{text}"
    );
    text
}

fn span<'a>(
    m: &'a pc_ir::IrModel,
    t0: f64,
    t1: f64,
    method: Method,
    precision: Precision,
) -> Job<'a> {
    let mut j = job(m, 1, &[0.0], &[], t1, method, precision);
    j.t0 = t0;
    j
}

#[test]
fn a_time_that_single_numbers_move_is_refused() {
    let m = build_model(CLOCK);
    // t0, t1, dt, the number that moves and what it becomes. The spacing of single numbers
    // is 8 at 1e8 and 1 at 1e7.
    let cases = [
        (1e8, 1e8 + 12.0, 1.0, "100000012", "100000016"),
        (1e8, 1e8 + 20.0, 10.0, "100000020", "100000016"),
        (1e7, 1e7 + 12.4, 1.0, "10000012.4", "10000012"),
    ];
    for (t0, t1, dt, asked, got) in cases {
        for method in [Method::Rk4 { dt }, DP5_SINGLE] {
            let text = refusal(&span(&m, t0, t1, method, Precision::Single));
            assert!(text.contains(asked) && text.contains(got), "{text}");
            let r = run(&span(&m, t0, t1, method, Precision::Double));
            if method == (Method::Rk4 { dt }) {
                assert_eq!(r.status[0], Status::Ok);
                assert!((r.states[0] - (t1 - t0)).abs() < 1e-6, "{}", r.states[0]);
            }
        }
    }
    // A sample time in the middle is checked as t1 is.
    let mut j = span(
        &m,
        1e8,
        1e8 + 160.0,
        Method::Rk4 { dt: 8.0 },
        Precision::Single,
    );
    j.output = Output::Samples(vec![1e8 + 84.0, 1e8 + 160.0]);
    let text = refusal(&j);
    assert!(text.contains("sample time 0 (100000084)"), "{text}");
}

#[test]
fn two_times_that_become_one_number_name_the_way_out() {
    let m = build_model(CLOCK);
    let mut j = span(&m, 1.0, 2.0, Method::Rk4 { dt: 0.1 }, Precision::Single);
    j.output = Output::Samples(vec![1.0 + 1e-9, 2.0]);
    let text = refusal(&j);
    assert!(text.contains("is not later than t0 (1)"), "{text}");
}

#[test]
fn a_step_that_the_time_of_a_forced_model_loses_is_refused() {
    let forced = build_model(FORCED);
    let clock = build_model(CLOCK);
    let rk4 = Method::Rk4 { dt: 0.5 };
    // Both ends are single numbers, but the spacing at 1e7 is 1 and the step 0.5.
    let text = refusal(&span(&forced, 1e7, 1e7 + 12.0, rk4, Precision::Single));
    assert!(text.contains("0.5") && text.contains("spacing 1"), "{text}");
    // A model that does not read t loses nothing: 24 steps of 0.5 give 12.
    let r = run(&span(&clock, 1e7, 1e7 + 12.0, rk4, Precision::Single));
    assert_eq!((r.status[0], r.states[0]), (Status::Ok, 12.0));
    // A step of a whole spacing advances the time.
    let r = run(&span(
        &forced,
        1e7,
        1e7 + 12.0,
        Method::Rk4 { dt: 1.0 },
        Precision::Single,
    ));
    assert_eq!((r.status[0], r.accepted[0]), (Status::Ok, 12));
    // Double precision holds the step.
    let r = run(&span(&forced, 1e7, 1e7 + 12.0, rk4, Precision::Double));
    assert_eq!(r.status[0], Status::Ok);
}

#[test]
fn times_that_single_numbers_hold_well_still_run() {
    let m = build_model(CLOCK);
    // Times that are not single numbers, moved by far less than 1/1000 of the run.
    for (t0, t1) in [(0.0, 0.1), (0.0, 1000.3), (-7.7, 3.3)] {
        for method in [
            Method::Rk4 {
                dt: (t1 - t0) / 50.0,
            },
            DP5_SINGLE,
        ] {
            let r = run(&span(&m, t0, t1, method, Precision::Single));
            assert_eq!(r.status[0], Status::Ok, "{t0} {t1} {method:?}");
        }
    }
    // A start that is not 0: single numbers at 1000 are 6e-5 apart, a part of 6e-4 of 0.1.
    let r = run(&span(
        &m,
        1000.0,
        1000.1,
        Method::Rk4 { dt: 0.002 },
        Precision::Single,
    ));
    assert_eq!((r.status[0], r.accepted[0]), (Status::Ok, 50));
    // Many samples from 0: the late ones move by more than a part of their interval, but by
    // next to nothing of the run.
    let mut j = span(&m, 0.0, 1e4, Method::Rk4 { dt: 0.01 }, Precision::Single);
    j.output = Output::Samples((1..=1_000_000).map(|k| f64::from(k) * 0.01).collect());
    validate(&j).expect("a long run with dense samples is not refused");
}

#[test]
fn a_model_whose_right_hand_side_does_not_read_t_is_not_a_forced_one() {
    // `t` is read by the aux quantity only, so no state depends on it.
    let m = build_model("x'=1\naux s=t\ndone\n");
    let rk4 = Method::Rk4 { dt: 0.5 };
    let r = run(&span(&m, 1e7, 1e7 + 12.0, rk4, Precision::Single));
    assert_eq!((r.status[0], r.states[0]), (Status::Ok, 12.0));
    // `t` read by a recursive function that the right-hand side calls is still read.
    let m = build_model("f(x,n)=if(n<1)then(x+cos(t))else(f(x,n-1))\nx'=f(0,3)\ndone\n");
    refusal(&span(&m, 1e7, 1e7 + 12.0, rk4, Precision::Single));
}

#[test]
fn a_job_that_starts_at_0_is_not_told_to_start_at_0() {
    let forced = build_model(FORCED);
    let lost = span(
        &forced,
        0.0,
        200.0,
        Method::Rk4 { dt: 1.4e-5 },
        Precision::Single,
    );
    let mut merged = span(
        &forced,
        0.0,
        101.0,
        Method::Rk4 { dt: 0.5 },
        Precision::Single,
    );
    merged.output = Output::Samples(vec![100.0, 100.000001, 101.0]);
    for (job, way) in [
        (lost, "; use double precision, or a larger dt"),
        (merged, "; use double precision"),
    ] {
        let text = validate(&job).expect_err("the job is refused").to_string();
        assert!(text.ends_with(way), "{text}");
    }
}

#[test]
fn an_end_time_is_named_t1_and_not_a_sample() {
    // A job with no sample list ends at t1, which is not "sample time 0" to its caller.
    let m = build_model(CLOCK);
    let j = span(
        &m,
        1e8,
        1e8 + 1.0,
        Method::Rk4 { dt: 0.1 },
        Precision::Single,
    );
    let text = refusal(&j);
    assert!(
        text.contains("t1 (100000001) is not later than t0"),
        "{text}"
    );
}
