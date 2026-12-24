//! The prepare step of a multi-device run accepts every job that one device takes (ensgpu-5).

mod common;

use std::sync::atomic::AtomicBool;

use common::*;
use pc_ensemble::device::{Backend, DeviceInfo};
use pc_ensemble::job::validate;
use pc_ensemble::multi::{Lane, Schedule, run_lanes};
use pc_ensemble::{EnsembleError, Method, Output, Precision};

fn device() -> DeviceInfo {
    DeviceInfo {
        backend: Backend::Cpu,
        index: 0,
        name: "fake".into(),
        driver: "fake".into(),
        fp32: true,
        fp64: true,
        memory_bytes: None,
    }
}

/// A lane whose prepare step checks the probe job as a real device does, and whose run step
/// only says that the coordinator got that far.
fn lane() -> Lane<'static> {
    Lane::new(
        device(),
        |probe, _| validate(probe).map(drop),
        |_, _| Err(EnsembleError::GpuLaunch("reached the run".into())),
    )
}

#[test]
fn the_probe_of_a_long_span_with_samples_stays_within_the_step_limit() {
    let m = build_model(DECAY);
    // Single precision allows 2^24 steps per sample interval: 1e7 fits, 2e7 does not.
    let mut j = job(
        &m,
        1,
        &[1.0],
        &[1.0],
        2e7,
        Method::Rk4 { dt: 1.0 },
        Precision::Single,
    );
    j.output = Output::Samples(vec![1e7, 2e7]);
    j.max_steps = 100_000_000;
    validate(&j).expect("one device takes the job");
    let cancel = AtomicBool::new(false);
    let err =
        run_lanes(&j, &[lane()], &Schedule::Dynamic, &cancel).expect_err("the fake run fails");
    let text = err.to_string();
    assert!(text.contains("reached the run"), "{text}");
}

/// The probe ends at the first sample, so it is a much shorter run than the job. The rule
/// for single times measures a move against the run, and must not refuse the probe of a job
/// that one device takes.
#[test]
fn the_probe_of_a_late_start_with_an_early_sample_is_accepted() {
    let m = build_model(DECAY);
    // Single numbers at 1000 are 6e-5 apart: nothing of the run of 1000, 3 percent of the
    // first sample interval.
    let mut j = job(
        &m,
        1,
        &[1.0],
        &[1.0],
        2000.0,
        Method::Rk4 { dt: 0.01 },
        Precision::Single,
    );
    j.t0 = 1000.0;
    j.output = Output::Samples(vec![1000.001, 2000.0]);
    j.max_steps = 1_000_000;
    validate(&j).expect("one device takes the job");
    let cancel = AtomicBool::new(false);
    let err =
        run_lanes(&j, &[lane()], &Schedule::Dynamic, &cancel).expect_err("the fake run fails");
    let text = err.to_string();
    assert!(text.contains("reached the run"), "{text}");
}
