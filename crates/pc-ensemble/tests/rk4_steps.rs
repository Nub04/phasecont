//! The number of fixed steps between two output times (enscpu-1): a span that is a whole
//! number of steps up to rounding gets that number and no tiny extra step.

mod common;

use common::shim::check;
use common::*;
use pc_ensemble::job::validate;
use pc_ensemble::{Method, Output, Precision, Status};

/// The samples `t0 + span * k / count` for k = 1 to `count`, the last one `t1` itself.
fn samples(t0: f64, t1: f64, count: u32) -> Vec<f64> {
    let mut t: Vec<f64> = (1..count)
        .map(|k| t0 + f64::from(k) * (t1 - t0) / f64::from(count))
        .collect();
    t.push(t1);
    t
}

#[test]
fn samples_on_multiples_of_dt_take_the_whole_number_of_steps() {
    let m = build_model(DECAY);
    // t0, t1, dt, sample intervals, steps.
    let cases = [
        (0.0, 10.0, 0.1, 100, 100),
        (-50.0, -40.0, 0.1, 100, 100),
        (1000.0, 1100.0, 0.05, 2000, 2000),
        (0.0, 100.0, 1e-3, 1000, 100_000),
        (0.0, 1.0, 0.1, 10, 10),
    ];
    for (t0, t1, dt, count, steps) in cases {
        for p in [Precision::Double, Precision::Single] {
            let mut j = job(&m, 1, &[1.0], &[1.0], t1, Method::Rk4 { dt }, p);
            j.t0 = t0;
            j.output = Output::Samples(samples(t0, t1, count));
            j.max_steps = steps;
            let r = run(&j);
            assert_eq!(
                (r.status[0], r.accepted[0]),
                (Status::Ok, steps),
                "t0={t0} t1={t1} dt={dt} {p:?}"
            );
        }
    }
}

#[test]
fn the_kernels_take_the_same_number_of_steps() {
    let m = build_model(DECAY);
    for p in [Precision::Double, Precision::Single] {
        let mut j = job(
            &m,
            2,
            &[1.0, -0.5],
            &[1.0],
            10.0,
            Method::Rk4 { dt: 0.1 },
            p,
        );
        j.output = Output::Samples(samples(0.0, 10.0, 100));
        let Some(r) = check("whole steps", &j) else {
            return;
        };
        assert_eq!(r.accepted, [100, 100], "{p:?}");
    }
}

#[test]
fn a_span_that_needs_a_part_of_a_step_more_still_gets_it() {
    let m = build_model(DECAY);
    let cases = [
        // 10.000001 steps are 11.
        (0.0, 1.000_000_1, 0.1, 11),
        // 3.5 steps are 4.
        (0.0, 0.35, 0.1, 4),
        // At t0 = 1e8 a time is known to 1.5e-8, a part of a step of 1e-9 of 15 steps: the
        // times as given make 999 steps, and no rounding rule may take 90 of them away.
        (1e8, 1e8 + 1e-6, 1e-9, 999),
    ];
    for (t0, t1, dt, steps) in cases {
        let mut j = job(
            &m,
            1,
            &[1.0],
            &[1.0],
            t1,
            Method::Rk4 { dt },
            Precision::Double,
        );
        j.t0 = t0;
        let r = run(&j);
        assert_eq!(
            (r.status[0], r.accepted[0]),
            (Status::Ok, steps),
            "t0={t0} t1={t1} dt={dt}"
        );
    }
}

#[test]
fn a_step_count_that_overflows_is_still_refused() {
    let m = build_model(DECAY);
    let j = job(
        &m,
        1,
        &[1.0],
        &[1.0],
        1.0,
        Method::Rk4 { dt: 1e-320 },
        Precision::Double,
    );
    let text = validate(&j).expect_err("refused").to_string();
    assert!(text.contains("step limit"), "{text}");
}
