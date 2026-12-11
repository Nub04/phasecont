//! A one-shot fault for the device tests. This module exists only with the `fault-injection`
//! feature, which no default, release or CI build turns on except the kernel cache test.
//!
//! Arming the flag makes the next launch of a GPU backend use a configuration that the driver
//! rejects, so the error comes from the real driver call. That drives the same path as a
//! launch error on a real run: the run returns `gpuLaunch`, and the device entry is removed.
//!
//! A second flag makes the next launch panic inside the library call, which drives the panic
//! catch of each backend: the run returns `gpuLaunch`, and the device entry is removed too.
//!
//! Each flag also has a per-device form keyed by (backend, device index), for a run on several
//! devices at once (SPEC 8an-1): arming (cuda, 1) leaves a launch on (cuda, 0) alone. A
//! launch takes the fault armed for its own device first and the process-global one second.

use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::device::Backend;

static LAUNCH: AtomicBool = AtomicBool::new(false);
static PANIC: AtomicBool = AtomicBool::new(false);
static LAUNCH_ON: Mutex<Vec<(Backend, usize)>> = Mutex::new(Vec::new());
static PANIC_ON: Mutex<Vec<(Backend, usize)>> = Mutex::new(Vec::new());

/// Makes the next CUDA or OpenCL launch in this process fail once.
pub fn arm_launch_fault() {
    LAUNCH.store(true, Ordering::SeqCst);
}

/// Makes the next launch on device `index` of `backend` fail once. A launch on another device
/// does not use it up.
pub fn arm_launch_fault_on(backend: Backend, index: usize) {
    arm(&LAUNCH_ON, backend, index);
}

/// True once after [`arm_launch_fault_on`] for this device or [`arm_launch_fault`] for any,
/// then false until one is armed again. The device's own fault goes first.
pub fn take_launch_fault_for(backend: Backend, index: usize) -> bool {
    take(&LAUNCH_ON, backend, index) || LAUNCH.swap(false, Ordering::SeqCst)
}

/// Makes the next CUDA or OpenCL launch in this process panic once.
pub fn arm_panic_fault() {
    PANIC.store(true, Ordering::SeqCst);
}

/// Makes the next launch on device `index` of `backend` panic once. A launch on another
/// device does not use it up.
pub fn arm_panic_fault_on(backend: Backend, index: usize) {
    arm(&PANIC_ON, backend, index);
}

/// True once after [`arm_panic_fault_on`] for this device or [`arm_panic_fault`] for any,
/// then false until one is armed again. The device's own fault goes first.
pub fn take_panic_fault_for(backend: Backend, index: usize) -> bool {
    take(&PANIC_ON, backend, index) || PANIC.swap(false, Ordering::SeqCst)
}

fn arm(list: &Mutex<Vec<(Backend, usize)>>, backend: Backend, index: usize) {
    let mut armed = list.lock().unwrap_or_else(|e| e.into_inner());
    if !armed.contains(&(backend, index)) {
        armed.push((backend, index));
    }
}

fn take(list: &Mutex<Vec<(Backend, usize)>>, backend: Backend, index: usize) -> bool {
    let mut armed = list.lock().unwrap_or_else(|e| e.into_inner());
    match armed.iter().position(|&k| k == (backend, index)) {
        Some(at) => {
            armed.swap_remove(at);
            true
        }
        None => false,
    }
}
