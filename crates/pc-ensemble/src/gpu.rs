//! What the GPU backends share: the panic guard, the launch sizing and the launch loop.
//!
//! A run is cut into launches that each advance every member by at most K step attempts. K
//! starts small and follows the measured time of the last launch so that one launch takes
//! about 100 ms, well under the 2 s Windows display watchdog. The loop here knows nothing
//! about a driver: a backend hands it a closure that runs one launch and reads the control
//! words back.

use std::any::Any;
use std::mem::ManuallyDrop;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::time::Duration;

use pc_codegen::kernel::KernelError;

use crate::abi::ctl_done;
use crate::job::EnsembleError;
use crate::kernel::{Integrator, Layout, private_reals};

/// How long one launch should take.
pub const TARGET: Duration = Duration::from_millis(100);
/// Step attempts of the first launch, which also times a cold kernel.
pub const FIRST_STEPS: u64 = 16;
/// Most step attempts one launch may ask for.
pub const MAX_STEPS_PER_LAUNCH: u64 = 1 << 32;

/// Runs `f` and returns its panic as text.
///
/// Every call into a GPU library goes through this, because a panic must not cross the C ABI
/// (rule 7) and some of the Rust wrappers panic when a library is missing.
pub fn guard<T>(f: impl FnOnce() -> T) -> Result<T, String> {
    catch_unwind(AssertUnwindSafe(f)).map_err(|payload| {
        let msg = payload_text(&*payload);
        // Dropping the payload runs its Drop code, which could panic again. A second panic
        // leaves the payload undropped for good, which is what we want.
        let mut payload = ManuallyDrop::new(payload);
        // SAFETY: the payload is dropped at most once, here, and never used afterwards.
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            ManuallyDrop::drop(&mut payload)
        }));
        msg
    })
}

/// A value whose drop cannot unwind into the drop of its neighbours.
///
/// Every `Drop` of the opencl3 objects ends in `.expect(...)` on the release call. When one
/// object fails to release, the panic unwinds and the drop glue goes on with the next field.
/// A second failing release then panics while the first still unwinds, and Rust aborts the
/// process, which no `catch_unwind` can stop. `Quiet` runs the drop of its value inside
/// [`guard`], so a failed release leaks one handle and the next drop still starts clean.
pub struct Quiet<T>(ManuallyDrop<T>);

impl<T> Quiet<T> {
    pub fn new(value: T) -> Self {
        Quiet(ManuallyDrop::new(value))
    }
}

impl<T> std::ops::Deref for Quiet<T> {
    type Target = T;
    fn deref(&self) -> &T {
        &self.0
    }
}

impl<T> std::ops::DerefMut for Quiet<T> {
    fn deref_mut(&mut self) -> &mut T {
        &mut self.0
    }
}

impl<T> Drop for Quiet<T> {
    fn drop(&mut self) {
        // SAFETY: the value is dropped here and nowhere else, and never used afterwards.
        let _ = guard(|| unsafe { ManuallyDrop::drop(&mut self.0) });
    }
}

/// A kernel the emitter cannot write is an unsupported model, whichever dialect was asked for.
pub fn kernel_err(e: KernelError) -> EnsembleError {
    match e {
        KernelError::Unsupported(m) => EnsembleError::Unsupported(m),
        other => EnsembleError::Unsupported(format!("{other:?}")),
    }
}

fn payload_text(p: &(dyn Any + Send)) -> String {
    if let Some(s) = p.downcast_ref::<&str>() {
        (*s).to_owned()
    } else if let Some(s) = p.downcast_ref::<String>() {
        s.clone()
    } else {
        "a panic with no text".to_owned()
    }
}

/// The step attempts of the next launch, given that `steps` took `took`.
///
/// It aims at [`TARGET`], grows at most fourfold per launch (the first launches time a cold
/// kernel) and shrinks at once.
pub fn next_steps(steps: u64, took: Duration) -> u64 {
    let secs = took.as_secs_f64().max(1e-6);
    let want = steps as f64 * TARGET.as_secs_f64() / secs;
    let capped = want
        .min(steps as f64 * 4.0)
        .min(MAX_STEPS_PER_LAUNCH as f64);
    (capped as u64).max(1)
}

/// Launches until no member is running.
///
/// `launch(steps, words)` must run one launch of at most `steps` step attempts per member, wait
/// for it to finish, overwrite `words` with the control words as they are afterwards and return
/// how long the launch took. `ctl` holds the control words on entry and the last ones read on a
/// normal return.
///
/// `words` is one buffer of `ctl.len()` words that `drive` hands to every launch, so a poll
/// allocates nothing: after each launch the buffer swaps places with `ctl`, and the buffer that
/// held the previous words is the next one to be overwritten.
///
/// The cancel flag is read before every launch. A launch that changes no control word is an
/// error, since a launch gives every running member at least one step attempt and an attempt
/// changes a counter. A launch that leaves `words` at the wrong length is an error too.
pub fn drive(
    ctl: &mut Vec<u32>,
    members: usize,
    cancel: &AtomicBool,
    launch: impl FnMut(u64, &mut Vec<u32>) -> Result<Duration, EnsembleError>,
) -> Result<(), EnsembleError> {
    drive_from(FIRST_STEPS, ctl, members, cancel, launch)
}

/// [`drive`] with a first launch of `first` step attempts instead of [`FIRST_STEPS`]. The
/// `auto` stack layout starts with one step, so that its depth probe sees every member early.
pub fn drive_from(
    first: u64,
    ctl: &mut Vec<u32>,
    members: usize,
    cancel: &AtomicBool,
    mut launch: impl FnMut(u64, &mut Vec<u32>) -> Result<Duration, EnsembleError>,
) -> Result<(), EnsembleError> {
    launches(first, ctl, members, cancel, 0, |steps, _, words| {
        launch(steps, words)
    })
}

/// Most launches in a row that [`drive_fixed`] leaves unread.
pub const MAX_UNREAD: u32 = 7;

/// The step attempts each member needs before any member can end `Ok` or at its step limit,
/// or 0 when the host cannot tell. A member of RK4 or of a map takes one attempt per accepted
/// step, and `segm` holds the steps of every segment. DP5 chooses its steps on the device.
pub fn earliest_end(integrator: Integrator, segm: &[u64], max_steps: u32) -> u64 {
    match integrator {
        Integrator::Rk4 | Integrator::Iter => segm
            .iter()
            .fold(0u64, |sum, &m| sum.saturating_add(m))
            .min(u64::from(max_steps)),
        Integrator::Dp5 => 0,
    }
}

/// [`drive`] for a run in which no member can end `Ok` or at its step limit before `end` step
/// attempts (see [`earliest_end`]). `launch(steps, read, words)` waits for its launch either
/// way, and overwrites `words` only when `read` is true.
///
/// A launch is read once the steps asked for reach `end`, and at the latest after
/// [`MAX_UNREAD`] unread ones, so that a run whose members all diverged ends soon and a
/// kernel that does not advance is still reported. The cancel flag is read before every
/// launch, as in [`drive`].
pub fn drive_fixed(
    ctl: &mut Vec<u32>,
    members: usize,
    cancel: &AtomicBool,
    end: u64,
    launch: impl FnMut(u64, bool, &mut Vec<u32>) -> Result<Duration, EnsembleError>,
) -> Result<(), EnsembleError> {
    launches(FIRST_STEPS, ctl, members, cancel, end, launch)
}

fn launches(
    first: u64,
    ctl: &mut Vec<u32>,
    members: usize,
    cancel: &AtomicBool,
    end: u64,
    mut launch: impl FnMut(u64, bool, &mut Vec<u32>) -> Result<Duration, EnsembleError>,
) -> Result<(), EnsembleError> {
    let mut steps = first.max(1);
    let mut asked = 0u64;
    let mut unread = 0;
    let mut now = vec![0u32; ctl.len()];
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err(EnsembleError::Cancelled);
        }
        asked = asked.saturating_add(steps);
        let read = asked >= end || unread == MAX_UNREAD;
        let took = launch(steps, read, &mut now)?;
        steps = next_steps(steps, took);
        if !read {
            unread += 1;
            continue;
        }
        unread = 0;
        if now.len() != ctl.len() {
            return Err(EnsembleError::GpuLaunch(format!(
                "the kernel returned {} control words, expected {}",
                now.len(),
                ctl.len()
            )));
        }
        // `ctl` now holds the latest words and `now` the ones read before.
        std::mem::swap(ctl, &mut now);
        if ctl_done(ctl, members) {
            return Ok(());
        }
        if *ctl == now {
            return Err(EnsembleError::GpuLaunch(
                "no member advanced in a launch of the kernel".into(),
            ));
        }
    }
}

/// The global size of a launch: `members` rounded up to a whole number of groups.
pub fn global_size(members: usize, group: usize) -> usize {
    members.div_ceil(group) * group
}

/// Checks the buffers of a run against what the device allows.
///
/// `buffers` are the buffer names and byte sizes. A single buffer above `max_alloc`, or a
/// total above `memory`, is an error that says how to shrink the run. A `max_alloc` of 0 means
/// the driver gave no per-buffer limit.
pub fn check_alloc(
    buffers: &[(&str, u64)],
    max_alloc: u64,
    memory: Option<u64>,
) -> Result<(), EnsembleError> {
    if let Some(&(name, bytes)) = buffers
        .iter()
        .filter(|(_, b)| max_alloc > 0 && *b > max_alloc)
        .max_by_key(|(_, b)| *b)
    {
        return Err(EnsembleError::BadJob(format!(
            "the {name} buffer needs {bytes} bytes and the device allows {max_alloc} in one \
             buffer; the run is already split into batches, so use the cpu backend or a smaller \
             model"
        )));
    }
    let total: u64 = buffers.iter().map(|(_, b)| *b).sum();
    if let Some(mem) = memory
        && total > mem
    {
        return Err(EnsembleError::BadJob(format!(
            "the run needs {total} bytes on the device, which has {mem}; the run is already split \
             into batches, so use the cpu backend or a smaller model"
        )));
    }
    Ok(())
}

/// The private arrays of one work-item, in bytes, at which the kernel keeps them in global
/// memory instead. CUDA caps the local memory of a thread at 512 KB and a kernel needs a
/// little more than its arrays, so the private layout fails to launch somewhere between 440
/// and 480 KB (spike S4 and the P36 measurements on the RTX 5060). The Arc 140T OpenCL driver
/// fails above about 256 KB. Half of the CUDA cap is the point for both, and it leaves a margin
/// for models that need more.
pub const GLOBAL_SCRATCH_FROM: usize = 256 * 1024;

/// The scratch layout of a backend that cannot ask the device for its free memory or its
/// resident threads (OpenCL and Metal): `Global` when the private arrays of one work-item take
/// [`GLOBAL_SCRATCH_FROM`] bytes or more, `Private` otherwise. `forced` wins when it is set.
pub fn layout_by_size(
    forced: Option<Layout>,
    n: usize,
    integrator: Integrator,
    real_bytes: usize,
) -> Layout {
    if let Some(layout) = forced {
        return layout;
    }
    if private_reals(n, integrator).saturating_mul(real_bytes) >= GLOBAL_SCRATCH_FROM {
        Layout::Global
    } else {
        Layout::Private
    }
}

/// A layout that a test or a bench forces for every run of one backend in this process. It is
/// not part of the API.
pub struct ForcedLayout(AtomicU8);

impl ForcedLayout {
    pub const fn new() -> Self {
        ForcedLayout(AtomicU8::new(0))
    }

    /// Forces `layout` for every later run, or lifts the force with `None`.
    pub fn set(&self, layout: Option<Layout>) {
        let code = match layout {
            None => 0,
            Some(Layout::Private) => 1,
            Some(Layout::Global) => 2,
        };
        self.0.store(code, Ordering::SeqCst);
    }

    pub fn get(&self) -> Option<Layout> {
        match self.0.load(Ordering::SeqCst) {
            1 => Some(Layout::Private),
            2 => Some(Layout::Global),
            _ => None,
        }
    }
}

impl Default for ForcedLayout {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::job::Status;
    use crate::kernel::CTL;

    /// A value whose drop always panics, like an opencl3 object whose release failed.
    struct Bomb<'a>(&'a std::sync::atomic::AtomicUsize);

    impl Drop for Bomb<'_> {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::SeqCst);
            panic!("release failed");
        }
    }

    #[test]
    fn two_failing_drops_in_one_scope_do_not_abort() {
        let dropped = std::sync::atomic::AtomicUsize::new(0);
        // Without `Quiet` the second bomb would panic while the first still unwinds, and the
        // test process would abort instead of failing.
        let ran = guard(|| {
            let _first = Quiet::new(Bomb(&dropped));
            let _second = Quiet::new(Bomb(&dropped));
        });
        assert!(ran.is_ok(), "{ran:?}");
        assert_eq!(dropped.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn failing_drops_of_the_fields_of_one_struct_do_not_abort() {
        struct Pair<'a> {
            _a: Quiet<Bomb<'a>>,
            _b: Quiet<Bomb<'a>>,
            _c: Quiet<Bomb<'a>>,
        }
        let dropped = std::sync::atomic::AtomicUsize::new(0);
        let ran = guard(|| {
            let _pair = Pair {
                _a: Quiet::new(Bomb(&dropped)),
                _b: Quiet::new(Bomb(&dropped)),
                _c: Quiet::new(Bomb(&dropped)),
            };
        });
        assert!(ran.is_ok(), "{ran:?}");
        assert_eq!(dropped.load(Ordering::SeqCst), 3);
    }

    #[test]
    fn a_failing_drop_during_unwinding_does_not_abort() {
        let dropped = std::sync::atomic::AtomicUsize::new(0);
        let ran = guard(|| {
            let _bomb = Quiet::new(Bomb(&dropped));
            panic!("the run itself failed");
        });
        assert_eq!(ran.unwrap_err(), "the run itself failed");
        assert_eq!(dropped.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn a_quiet_value_reads_and_writes_through() {
        let mut v = Quiet::new(vec![1, 2, 3]);
        v.push(4);
        assert_eq!(v.len(), 4);
        assert_eq!(*v, [1, 2, 3, 4]);
    }

    #[test]
    fn the_global_size_covers_every_member_in_whole_groups() {
        assert_eq!(global_size(1, 64), 64);
        assert_eq!(global_size(64, 64), 64);
        assert_eq!(global_size(65, 64), 128);
        assert_eq!(global_size(1000, 32), 1024);
        assert_eq!(global_size(7, 1), 7);
    }

    #[test]
    fn a_buffer_above_the_device_limit_is_named() {
        let e = check_alloc(&[("rc", 100), ("out", 5000), ("work", 900)], 1000, None).unwrap_err();
        let EnsembleError::BadJob(m) = e else {
            panic!("expected BadJob");
        };
        assert!(
            m.contains("out") && m.contains("5000") && m.contains("1000"),
            "{m}"
        );
    }

    #[test]
    fn a_run_above_the_device_memory_is_an_error() {
        let buffers = [("rc", 400), ("out", 400), ("work", 400)];
        // Each buffer fits, the sum does not.
        let e = check_alloc(&buffers, 500, Some(1000)).unwrap_err();
        assert!(
            matches!(&e, EnsembleError::BadJob(m) if m.contains("1200")),
            "{e}"
        );
        assert!(check_alloc(&buffers, 500, Some(1200)).is_ok());
        // A device that reports no limit passes.
        assert!(check_alloc(&buffers, 0, None).is_ok());
    }

    fn words(members: usize, status: Status, count: u32) -> Vec<u32> {
        let mut c = vec![0; members * CTL];
        for m in 0..members {
            c[m * CTL] = u32::from(status.code());
            c[m * CTL + 2] = count;
        }
        c
    }

    /// A kernel with fixed steps: member `m` leaves the bounds at attempt `dies[m]` and ends
    /// `Ok` after `total` accepted steps.
    struct Fixed {
        dies: Vec<u64>,
        total: u64,
        state: Vec<u32>,
    }

    impl Fixed {
        fn new(dies: &[u64], total: u64) -> Self {
            Fixed {
                dies: dies.to_vec(),
                total,
                state: words(dies.len(), Status::Running, 0),
            }
        }

        fn launch(&mut self, steps: u64) {
            let running = u32::from(Status::Running.code());
            for (c, &dies) in self.state.chunks_mut(CTL).zip(&self.dies) {
                let mut budget = steps;
                while c[0] == running && budget > 0 {
                    budget -= 1;
                    if u64::from(c[2]) + 1 == dies {
                        c[0] = u32::from(Status::Bounds.code());
                    } else {
                        c[2] += 1;
                        if u64::from(c[2]) == self.total {
                            c[0] = u32::from(Status::Ok.code());
                        }
                    }
                }
            }
        }
    }

    /// Runs `kernel` with `drive_fixed` and returns the words and which launches were read.
    fn run_fixed(kernel: &mut Fixed, end: u64, took: Duration) -> (Vec<u32>, Vec<bool>) {
        let members = kernel.dies.len();
        let mut ctl = words(members, Status::Running, 0);
        let mut reads = Vec::new();
        drive_fixed(
            &mut ctl,
            members,
            &AtomicBool::new(false),
            end,
            |s, read, now| {
                reads.push(read);
                kernel.launch(s);
                if read {
                    now.copy_from_slice(&kernel.state);
                }
                Ok(took)
            },
        )
        .unwrap();
        (ctl, reads)
    }

    #[test]
    fn a_fixed_step_run_reads_nothing_before_its_end() {
        // Launches of 16, 32, 64, 128, 256 and 512 attempts: the sixth is the first that
        // reaches step 1000.
        let (_, reads) = run_fixed(&mut Fixed::new(&[0, 0], 1000), 1000, TARGET / 2);
        assert_eq!(reads, [false, false, false, false, false, true]);
        // A run that one launch can finish reads that launch, also when it ends there
        // exactly.
        for total in [1, FIRST_STEPS - 1, FIRST_STEPS] {
            let (_, reads) = run_fixed(&mut Fixed::new(&[0], total), total, TARGET);
            assert_eq!(reads, [true], "{total}");
        }
        let (_, reads) = run_fixed(&mut Fixed::new(&[0], FIRST_STEPS + 1), 17, TARGET);
        assert_eq!(reads, [false, true]);
    }

    #[test]
    fn at_least_every_eighth_launch_is_read() {
        // Launches of 16 attempts, and members that all leave the bounds in the first: the
        // eighth launch is read and ends the run.
        let (ctl, reads) = run_fixed(&mut Fixed::new(&[3, 1], u64::MAX), u64::MAX, TARGET);
        assert_eq!(reads.len(), MAX_UNREAD as usize + 1);
        assert_eq!(reads.iter().filter(|&&r| r).count(), 1);
        assert!(ctl_done(&ctl, 2));
        // One member goes on: every eighth launch is read until the end comes near.
        let (_, reads) = run_fixed(&mut Fixed::new(&[3, 0], 400), 400, TARGET);
        let at: Vec<usize> = (0..reads.len()).filter(|&i| reads[i]).collect();
        assert_eq!(at, [7, 15, 23, 24]);
    }

    #[test]
    fn reading_fewer_launches_gives_the_words_of_reading_each_one() {
        for total in [1, 2, 15, 16, 17, 100, 1000, 4097] {
            for dies in [
                &[0u64][..],
                &[1],
                &[0, 1, 16, 17],
                &[total, total + 1, 0],
                &[5, 5, 5],
            ] {
                for took in [Duration::ZERO, TARGET / 2, TARGET, TARGET * 100] {
                    let mut each = Fixed::new(dies, total);
                    let mut ctl = words(dies.len(), Status::Running, 0);
                    drive(&mut ctl, dies.len(), &AtomicBool::new(false), |s, now| {
                        each.launch(s);
                        now.copy_from_slice(&each.state);
                        Ok(took)
                    })
                    .unwrap();
                    let (fewer, _) = run_fixed(&mut Fixed::new(dies, total), total, took);
                    assert_eq!(fewer, ctl, "total {total}, dies {dies:?}, {took:?}");
                }
            }
        }
    }

    #[test]
    fn unread_launches_keep_cancel_errors_and_the_progress_check() {
        // Cancel is read before every launch, read or not.
        let cancel = AtomicBool::new(false);
        let mut ctl = words(1, Status::Running, 0);
        let mut launches = 0;
        let e = drive_fixed(&mut ctl, 1, &cancel, u64::MAX, |_, read, _| {
            assert!(!read);
            launches += 1;
            if launches == 3 {
                cancel.store(true, Ordering::Relaxed);
            }
            Ok(TARGET)
        });
        assert!(matches!(e, Err(EnsembleError::Cancelled)));
        assert_eq!(launches, 3);
        // A failed unread launch ends the run.
        cancel.store(false, Ordering::Relaxed);
        launches = 0;
        let e = drive_fixed(&mut ctl, 1, &cancel, u64::MAX, |_, _, _| {
            launches += 1;
            if launches == 2 {
                return Err(EnsembleError::GpuLaunch("lost".into()));
            }
            Ok(TARGET)
        });
        assert!(matches!(e, Err(EnsembleError::GpuLaunch(m)) if m == "lost"));
        assert_eq!(launches, 2);
        // A kernel that changes nothing is reported at the first read.
        launches = 0;
        let e = drive_fixed(&mut ctl, 1, &cancel, u64::MAX, |_, read, now| {
            launches += 1;
            if read {
                now.copy_from_slice(&words(1, Status::Running, 0));
            }
            Ok(TARGET)
        });
        assert!(matches!(e, Err(EnsembleError::GpuLaunch(m)) if m.contains("no member advanced")));
        assert_eq!(launches, MAX_UNREAD + 1);
    }

    #[test]
    fn only_fixed_step_methods_have_an_earliest_end() {
        for m in [Integrator::Rk4, Integrator::Iter] {
            assert_eq!(earliest_end(m, &[10, 20, 5], 1000), 35);
            assert_eq!(earliest_end(m, &[10, 20, 5], 12), 12);
            assert_eq!(earliest_end(m, &[10], 0), 0);
            assert_eq!(earliest_end(m, &[], 1000), 0);
            assert_eq!(
                earliest_end(m, &[u64::MAX, 2], u32::MAX),
                u64::from(u32::MAX)
            );
        }
        assert_eq!(earliest_end(Integrator::Dp5, &[0, 0], 1000), 0);
        assert_eq!(earliest_end(Integrator::Dp5, &[7], 1000), 0);
    }

    #[test]
    fn a_panic_becomes_text_and_the_guard_stays_usable() {
        let msg = guard::<()>(|| panic!("inner {}", 7)).unwrap_err();
        assert_eq!(msg, "inner 7");
        let msg = guard::<()>(|| panic!("plain")).unwrap_err();
        assert_eq!(msg, "plain");
        assert_eq!(guard(|| 5), Ok(5));
    }

    #[test]
    fn the_launch_size_aims_at_the_target() {
        // A launch that took half the target doubles; one that took far less grows fourfold.
        assert_eq!(next_steps(1000, TARGET / 2), 2000);
        assert_eq!(next_steps(1000, Duration::from_micros(10)), 4000);
        // A launch that took twice the target halves, and the size never reaches zero.
        assert_eq!(next_steps(1000, TARGET * 2), 500);
        assert_eq!(next_steps(1, TARGET * 100), 1);
        assert_eq!(
            next_steps(MAX_STEPS_PER_LAUNCH, Duration::from_micros(1)),
            MAX_STEPS_PER_LAUNCH
        );
    }

    #[test]
    fn the_loop_launches_until_every_member_is_done() {
        let mut ctl = words(3, Status::Running, 0);
        let mut seen = Vec::new();
        let cancel = AtomicBool::new(false);
        drive(&mut ctl, 3, &cancel, |steps, now| {
            seen.push(steps);
            let n = seen.len() as u32;
            let status = if n == 3 { Status::Ok } else { Status::Running };
            now.copy_from_slice(&words(3, status, n));
            Ok(TARGET / 2)
        })
        .unwrap();
        assert_eq!(seen.len(), 3);
        // The first launch is small, and a launch at half the target doubles the next one.
        assert_eq!(seen[0], FIRST_STEPS);
        assert_eq!(seen[1], FIRST_STEPS * 2);
        assert_eq!(seen[2], FIRST_STEPS * 4);
        assert_eq!(ctl, words(3, Status::Ok, 3));
    }

    #[test]
    fn a_first_launch_of_one_step_grows_from_one() {
        let mut ctl = words(2, Status::Running, 0);
        let mut seen = Vec::new();
        let cancel = AtomicBool::new(false);
        drive_from(1, &mut ctl, 2, &cancel, |steps, now| {
            seen.push(steps);
            let n = seen.len() as u32;
            let status = if n == 3 { Status::Ok } else { Status::Running };
            now.copy_from_slice(&words(2, status, n));
            Ok(Duration::from_micros(1))
        })
        .unwrap();
        // A fast launch grows the size fourfold at most, starting from one step.
        assert_eq!(seen, vec![1, 4, 16]);
        // A first size of 0 still launches one step.
        let mut ctl = words(1, Status::Running, 0);
        let mut first = 0;
        drive_from(0, &mut ctl, 1, &cancel, |steps, now| {
            first = steps;
            now.copy_from_slice(&words(1, Status::Ok, 1));
            Ok(TARGET)
        })
        .unwrap();
        assert_eq!(first, 1);
    }

    #[test]
    fn a_run_that_is_done_at_once_launches_once() {
        let mut ctl = words(2, Status::Running, 0);
        let mut launches = 0;
        let cancel = AtomicBool::new(false);
        drive(&mut ctl, 2, &cancel, |_, now| {
            launches += 1;
            now.copy_from_slice(&words(2, Status::Ok, 1));
            Ok(TARGET)
        })
        .unwrap();
        assert_eq!(launches, 1);
    }

    #[test]
    fn a_launch_that_changes_nothing_is_an_error() {
        let mut ctl = words(2, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let e = drive(&mut ctl, 2, &cancel, |_, now| {
            now.copy_from_slice(&words(2, Status::Running, 0));
            Ok(TARGET)
        })
        .unwrap_err();
        assert!(matches!(e, EnsembleError::GpuLaunch(m) if m.contains("no member advanced")));
    }

    #[test]
    fn a_stall_after_progress_is_still_caught() {
        let mut ctl = words(1, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let mut n = 0;
        let e = drive(&mut ctl, 1, &cancel, |_, now| {
            n += 1;
            // The first launch moves a counter, the second changes nothing.
            now.copy_from_slice(&words(1, Status::Running, n.min(1)));
            Ok(TARGET)
        })
        .unwrap_err();
        assert!(matches!(e, EnsembleError::GpuLaunch(_)));
        assert_eq!(n, 2);
    }

    #[test]
    fn a_set_cancel_flag_stops_before_any_launch() {
        let mut ctl = words(1, Status::Running, 0);
        let cancel = AtomicBool::new(true);
        let mut launched = false;
        let e = drive(&mut ctl, 1, &cancel, |_, now| {
            launched = true;
            now.copy_from_slice(&words(1, Status::Ok, 1));
            Ok(TARGET)
        })
        .unwrap_err();
        assert_eq!(e, EnsembleError::Cancelled);
        assert!(!launched);
    }

    #[test]
    fn a_cancel_between_launches_stops_the_run() {
        let mut ctl = words(1, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let mut n = 0;
        let e = drive(&mut ctl, 1, &cancel, |_, now| {
            n += 1;
            cancel.store(true, Ordering::Relaxed);
            now.copy_from_slice(&words(1, Status::Running, n));
            Ok(TARGET)
        })
        .unwrap_err();
        assert_eq!(e, EnsembleError::Cancelled);
        assert_eq!(n, 1);
    }

    #[test]
    fn a_launch_error_comes_back_unchanged() {
        let mut ctl = words(1, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let e = drive(&mut ctl, 1, &cancel, |_, _| {
            Err(EnsembleError::GpuTimeout("watchdog".into()))
        })
        .unwrap_err();
        assert_eq!(e, EnsembleError::GpuTimeout("watchdog".into()));
    }

    #[test]
    fn control_words_of_the_wrong_length_are_an_error() {
        let mut ctl = words(2, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let e = drive(&mut ctl, 2, &cancel, |_, now| {
            *now = words(1, Status::Ok, 1);
            Ok(TARGET)
        })
        .unwrap_err();
        assert!(matches!(e, EnsembleError::GpuLaunch(m) if m.contains("control words")));
    }

    #[test]
    fn a_long_run_reads_the_control_words_into_two_buffers() {
        // Every launch gets a buffer of the right length, and the buffers that come back are
        // always the same two: a poll allocates nothing.
        let mut ctl = words(4, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let mut seen = Vec::new();
        drive(&mut ctl, 4, &cancel, |_, now| {
            assert_eq!(now.len(), 4 * CTL);
            seen.push(now.as_ptr());
            let n = seen.len() as u32;
            let status = if n == 9 { Status::Ok } else { Status::Running };
            now.copy_from_slice(&words(4, status, n));
            Ok(TARGET)
        })
        .unwrap();
        assert_eq!(seen.len(), 9);
        let mut distinct = seen.clone();
        distinct.sort();
        distinct.dedup();
        assert_eq!(distinct.len(), 2, "{seen:?}");
        assert_eq!(ctl, words(4, Status::Ok, 9));
    }

    #[test]
    fn an_error_leaves_the_last_good_words_in_ctl() {
        let mut ctl = words(2, Status::Running, 0);
        let cancel = AtomicBool::new(false);
        let mut n = 0;
        let e = drive(&mut ctl, 2, &cancel, |_, now| {
            n += 1;
            if n == 3 {
                return Err(EnsembleError::GpuTimeout("watchdog".into()));
            }
            now.copy_from_slice(&words(2, Status::Running, n));
            Ok(TARGET)
        })
        .unwrap_err();
        assert_eq!(e, EnsembleError::GpuTimeout("watchdog".into()));
        assert_eq!(ctl, words(2, Status::Running, 2));
    }

    #[test]
    fn the_size_rule_is_global_from_256_kib_of_private_arrays() {
        let at = |n: usize, size: usize| layout_by_size(None, n, Integrator::Rk4, size);
        // RK4 has 7n private reals.
        assert_eq!(at(4681, 8), Layout::Private, "262136 bytes");
        assert_eq!(at(4682, 8), Layout::Global, "262192 bytes");
        assert_eq!(at(9362, 4), Layout::Private, "262136 bytes");
        assert_eq!(at(9363, 4), Layout::Global, "262164 bytes");
        assert_eq!(at(0, 8), Layout::Private);
        assert_eq!(at(usize::MAX / 2, 8), Layout::Global);
        // Dormand-Prince has 10n: the size rule alone, with no timing point of its own.
        let dp5 = |n: usize, size: usize| layout_by_size(None, n, Integrator::Dp5, size);
        assert_eq!(dp5(3276, 8), Layout::Private, "262080 bytes");
        assert_eq!(dp5(3277, 8), Layout::Global, "262160 bytes");
        assert_eq!(dp5(6553, 4), Layout::Private, "262120 bytes");
        assert_eq!(dp5(6554, 4), Layout::Global, "262160 bytes");
    }

    #[test]
    fn a_forced_layout_beats_the_size_rule_both_ways() {
        let small = |f| layout_by_size(f, 2, Integrator::Rk4, 8);
        let large = |f| layout_by_size(f, 100_000, Integrator::Dp5, 8);
        assert_eq!(small(Some(Layout::Global)), Layout::Global);
        assert_eq!(large(Some(Layout::Private)), Layout::Private);
        assert_eq!(small(None), Layout::Private);
        assert_eq!(large(None), Layout::Global);
    }

    #[test]
    fn a_forced_layout_switch_round_trips_and_lifts() {
        let f = ForcedLayout::new();
        assert_eq!(f.get(), None);
        f.set(Some(Layout::Global));
        assert_eq!(f.get(), Some(Layout::Global));
        f.set(Some(Layout::Private));
        assert_eq!(f.get(), Some(Layout::Private));
        f.set(None);
        assert_eq!(f.get(), None);
    }
}
