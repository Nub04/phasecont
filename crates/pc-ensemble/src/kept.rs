//! A value kept between runs for each device, such as a GPU context.
//!
//! Creating a context takes 65 to 76 ms on an NVIDIA laptop GPU, far more than a small run, so
//! the backends keep one per device instead of making one per run. A run that fails removes
//! the entry, so a sticky driver error does not reach the next run. The table lives in a
//! `static`, which Rust never drops, so a context is not destroyed while the driver unloads.

use std::cell::OnceCell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use crate::job::EnsembleError;

/// How long a run that waits for another run's compile goes without reading its cancel flag.
const WAIT_SLICE: Duration = Duration::from_millis(10);

thread_local! {
    /// The flag of this thread that [`compiling`] raises, when [`report_compiles`] gave one.
    static COMPILING: OnceCell<Arc<AtomicBool>> = const { OnceCell::new() };
}

/// From now on `flag` says whether this thread is inside a kernel compile. The owner of a
/// worker thread reads it to know whether joining the worker would wait for a compiler.
pub fn report_compiles(flag: Arc<AtomicBool>) {
    COMPILING.with(|f| {
        let _ = f.set(flag);
    });
}

/// Lowers the flag when the compile ends, also by a panic.
struct Lower(Option<Arc<AtomicBool>>);

impl Drop for Lower {
    fn drop(&mut self) {
        if let Some(flag) = &self.0 {
            flag.store(false, Ordering::SeqCst);
        }
    }
}

fn cancelled(cancel: &AtomicBool) -> Option<EnsembleError> {
    cancel
        .load(Ordering::SeqCst)
        .then_some(EnsembleError::Cancelled)
}

/// Runs `compile`, which nothing can stop, with the flag of [`report_compiles`] up. A run
/// that was cancelled before does not compile.
pub fn compiling<T>(
    cancel: &AtomicBool,
    compile: impl FnOnce() -> Result<T, EnsembleError>,
) -> Result<T, EnsembleError> {
    let flag = COMPILING.with(|f| f.get().cloned());
    // The flag goes up before `cancel` is read, and the owner sets `cancel` before it reads
    // the flag, both SeqCst: one of the two sees the other.
    if let Some(flag) = &flag {
        flag.store(true, Ordering::SeqCst);
    }
    let _lower = Lower(flag);
    match cancelled(cancel) {
        Some(e) => Err(e),
        None => compile(),
    }
}

/// Values by key, one each. The key is a device index.
pub struct Kept<T> {
    slots: Mutex<Vec<(usize, Arc<T>)>>,
}

impl<T> Kept<T> {
    pub const fn new() -> Self {
        Kept {
            slots: Mutex::new(Vec::new()),
        }
    }

    /// The value kept for `key`. `make` builds it when there is none (cudarc already hands out
    /// an `Arc`), and the table keeps what it built. A `make` that fails keeps nothing. The table stays locked while `make`
    /// runs, so two first runs on one device build one value between them.
    pub fn get_or_make<E>(
        &self,
        key: usize,
        make: impl FnOnce() -> Result<Arc<T>, E>,
    ) -> Result<Arc<T>, E> {
        let mut slots = self.slots.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((_, v)) = slots.iter().find(|(k, _)| *k == key) {
            return Ok(Arc::clone(v));
        }
        let v = make()?;
        slots.push((key, Arc::clone(&v)));
        Ok(v)
    }

    /// The value kept for `key`, if any.
    pub fn get(&self, key: usize) -> Option<Arc<T>> {
        let slots = self.slots.lock().unwrap_or_else(PoisonError::into_inner);
        slots
            .iter()
            .find(|(k, _)| *k == key)
            .map(|(_, v)| Arc::clone(v))
    }

    /// Removes the value kept for `key` and returns it, so that the caller drops it where a
    /// panic is caught. A run that still holds the value keeps it alive until it ends.
    pub fn forget(&self, key: usize) -> Option<Arc<T>> {
        let mut slots = self.slots.lock().unwrap_or_else(PoisonError::into_inner);
        let at = slots.iter().position(|(k, _)| *k == key)?;
        Some(slots.swap_remove(at).1)
    }

    /// Removes the value kept for `key` only if it is the one `seen` points to, and returns it.
    /// A run that failed removes the value it used. Another run may have replaced that value
    /// after an earlier failure, and the new one must stay.
    pub fn forget_if(&self, key: usize, seen: &Arc<T>) -> Option<Arc<T>> {
        let mut slots = self.slots.lock().unwrap_or_else(PoisonError::into_inner);
        let at = slots
            .iter()
            .position(|(k, v)| *k == key && Arc::ptr_eq(v, seen))?;
        Some(slots.swap_remove(at).1)
    }

    /// How many values are kept.
    pub fn len(&self) -> usize {
        self.slots
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}

impl<T> Default for Kept<T> {
    fn default() -> Self {
        Self::new()
    }
}

/// A short list of values by key that drops the least recently used one when it is full. The
/// backends keep their compiled kernels in one of these inside the kept device entry.
///
/// `V` is cheap to clone (an `Arc`, or a handle that holds one), so a run takes a clone and
/// keeps using it after the list dropped its own. The list is not locked while `make` runs, so
/// a kept value and the build of another key do not wait for it, and threads that need one
/// value still compile it once: the others wait for that build. A value that the list drops is
/// dropped here, so a caller must call `get_or_make` or `get_or_compile` where a panic is
/// caught.
pub struct Lru<K, V> {
    bound: usize,
    state: Mutex<LruState<K, V>>,
    /// Signalled when a build ends.
    built: Condvar,
}

struct LruState<K, V> {
    /// Oldest first, most recently used last.
    slots: Vec<(K, V)>,
    /// The keys whose values are being built, each with the number of its build.
    building: Vec<(u64, K)>,
    next: u64,
}

/// The mark of one build. Dropping it takes the key off the list of builds, if it is still
/// there, and wakes the threads that wait, also when `make` fails or panics.
struct Building<'a, K, V> {
    lru: &'a Lru<K, V>,
    number: u64,
}

impl<K, V> Drop for Building<'_, K, V> {
    fn drop(&mut self) {
        let mut state = self
            .lru
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        state.building.retain(|(n, _)| *n != self.number);
        drop(state);
        self.lru.built.notify_all();
    }
}

impl<K: PartialEq, V: Clone> Lru<K, V> {
    /// An empty list that holds at most `bound` values, and at least one.
    pub fn new(bound: usize) -> Self {
        Lru {
            bound: bound.max(1),
            state: Mutex::new(LruState {
                slots: Vec::new(),
                building: Vec::new(),
                next: 0,
            }),
            built: Condvar::new(),
        }
    }

    fn lock(&self) -> MutexGuard<'_, LruState<K, V>> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The value for `key`, which becomes the most recently used. `make` builds it when there is
    /// none. A `make` that fails keeps nothing and drops nothing.
    pub fn get_or_make<E>(&self, key: K, make: impl FnOnce() -> Result<V, E>) -> Result<V, E> {
        self.get_or_make_unless(key, || None, make)
    }

    /// [`Lru::get_or_make`] for the kernel of a run that `cancel` can end. The run stops
    /// waiting for another run's compile when `cancel` is set, and gets `Cancelled` when it
    /// was set during its own compile. That kernel is kept all the same.
    pub fn get_or_compile(
        &self,
        key: K,
        cancel: &AtomicBool,
        compile: impl FnOnce() -> Result<V, EnsembleError>,
    ) -> Result<V, EnsembleError> {
        let value =
            self.get_or_make_unless(key, || cancelled(cancel), || compiling(cancel, compile))?;
        match cancelled(cancel) {
            Some(e) => Err(e),
            None => Ok(value),
        }
    }

    /// [`Lru::get_or_make`] that gives up with the error of `stop` while another thread builds
    /// the value.
    fn get_or_make_unless<E>(
        &self,
        key: K,
        stop: impl Fn() -> Option<E>,
        make: impl FnOnce() -> Result<V, E>,
    ) -> Result<V, E> {
        let mut state = self.lock();
        loop {
            if let Some(at) = state.slots.iter().position(|(k, _)| *k == key) {
                let hit = state.slots.remove(at);
                let value = hit.1.clone();
                state.slots.push(hit);
                return Ok(value);
            }
            if !state.building.iter().any(|(_, k)| *k == key) {
                break;
            }
            if let Some(e) = stop() {
                return Err(e);
            }
            state = self
                .built
                .wait_timeout(state, WAIT_SLICE)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        let number = state.next;
        state.next += 1;
        state.building.push((number, key));
        drop(state);
        // Dropped after the value is in the list, so a waiter finds one or the other.
        let mark = Building { lru: self, number };
        let value = make()?;
        let mut state = self.lock();
        let mut oldest = None;
        if let Some(at) = state.building.iter().position(|(n, _)| *n == number) {
            let (_, key) = state.building.swap_remove(at);
            if state.slots.len() >= self.bound {
                oldest = Some(state.slots.remove(0));
            }
            state.slots.push((key, value.clone()));
        }
        drop(state);
        drop(mark);
        drop(oldest);
        Ok(value)
    }

    /// The value for `key` when one is kept, without making one and without changing the order.
    pub fn peek(&self, key: &K) -> Option<V> {
        let state = self.lock();
        state
            .slots
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.clone())
    }

    /// How many values are kept.
    pub fn len(&self) -> usize {
        self.state
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .slots
            .len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    fn counted(built: &AtomicUsize, v: u32) -> impl FnOnce() -> Result<Arc<u32>, String> + '_ {
        move || {
            built.fetch_add(1, Ordering::SeqCst);
            Ok(Arc::new(v))
        }
    }

    #[test]
    fn the_second_call_for_a_key_reuses_the_value() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        let a = kept.get_or_make(0, counted(&built, 7)).unwrap();
        let b = kept.get_or_make(0, counted(&built, 8)).unwrap();
        assert_eq!((*a, *b), (7, 7));
        assert!(Arc::ptr_eq(&a, &b));
        assert_eq!(built.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn get_peeks_without_making() {
        let kept = Kept::new();
        assert!(kept.get(0).is_none());
        let built = AtomicUsize::new(0);
        let a = kept.get_or_make(0, counted(&built, 5)).unwrap();
        let b = kept.get(0).unwrap();
        assert!(Arc::ptr_eq(&a, &b));
        assert!(kept.get(1).is_none());
        assert_eq!(built.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn each_key_has_its_own_value() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        let a = kept.get_or_make(0, counted(&built, 1)).unwrap();
        let b = kept.get_or_make(1, counted(&built, 2)).unwrap();
        assert_eq!((*a, *b), (1, 2));
        assert_eq!(kept.len(), 2);
        assert_eq!(built.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn a_failed_make_keeps_nothing_and_the_next_call_tries_again() {
        let kept: Kept<u32> = Kept::new();
        let err = kept.get_or_make(0, || Err::<Arc<u32>, _>("no device".to_owned()));
        assert_eq!(err.unwrap_err(), "no device");
        assert!(kept.is_empty());
        let built = AtomicUsize::new(0);
        let v = kept.get_or_make(0, counted(&built, 3)).unwrap();
        assert_eq!(*v, 3);
        assert_eq!(built.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn forget_removes_the_value_and_the_next_call_builds_a_new_one() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        let first = kept.get_or_make(0, counted(&built, 1)).unwrap();
        let gone = kept.forget(0).expect("a value was kept");
        assert!(Arc::ptr_eq(&first, &gone));
        assert!(kept.is_empty());
        let second = kept.get_or_make(0, counted(&built, 2)).unwrap();
        assert_eq!(*second, 2);
        assert!(!Arc::ptr_eq(&first, &second));
        assert_eq!(built.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn forget_of_a_key_with_no_value_is_none_and_keeps_the_others() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        kept.get_or_make(1, counted(&built, 5)).unwrap();
        assert!(kept.forget(0).is_none());
        assert_eq!(kept.len(), 1);
    }

    #[test]
    fn forget_if_removes_only_the_value_that_was_seen() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        let old = kept.get_or_make(0, counted(&built, 1)).unwrap();
        drop(kept.forget(0));
        let new = kept.get_or_make(0, counted(&built, 2)).unwrap();
        // A second failing run still holds the old value and asks to remove it.
        assert!(kept.forget_if(0, &old).is_none());
        assert_eq!(kept.len(), 1);
        assert!(Arc::ptr_eq(&kept.get(0).unwrap(), &new));
        let gone = kept.forget_if(0, &new).expect("the seen value is kept");
        assert!(Arc::ptr_eq(&gone, &new));
        assert!(kept.is_empty());
        assert!(kept.forget_if(1, &new).is_none());
    }

    #[test]
    fn a_run_that_holds_the_value_keeps_it_after_forget() {
        let kept = Kept::new();
        let built = AtomicUsize::new(0);
        let held = kept.get_or_make(0, counted(&built, 9)).unwrap();
        drop(kept.forget(0));
        assert_eq!(*held, 9);
        assert_eq!(Arc::strong_count(&held), 1);
    }

    #[test]
    fn a_panic_in_make_does_not_poison_the_table() {
        let kept: Kept<u32> = Kept::new();
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _ = kept.get_or_make(0, || -> Result<Arc<u32>, String> { panic!("driver") });
        }));
        assert!(r.is_err());
        let built = AtomicUsize::new(0);
        let v = kept.get_or_make(0, counted(&built, 4)).unwrap();
        assert_eq!(*v, 4);
    }

    #[test]
    fn threads_that_start_together_build_one_value() {
        let kept = Arc::new(Kept::new());
        let built = Arc::new(AtomicUsize::new(0));
        let handles: Vec<_> = (0..8)
            .map(|_| {
                let kept = Arc::clone(&kept);
                let built = Arc::clone(&built);
                std::thread::spawn(move || {
                    let v = kept
                        .get_or_make(0, || {
                            built.fetch_add(1, Ordering::SeqCst);
                            std::thread::sleep(std::time::Duration::from_millis(20));
                            Ok::<_, String>(Arc::new(11u32))
                        })
                        .unwrap();
                    *v
                })
            })
            .collect();
        for h in handles {
            assert_eq!(h.join().unwrap(), 11);
        }
        assert_eq!(built.load(Ordering::SeqCst), 1);
    }
}

#[cfg(test)]
mod lru_tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    fn make(built: &AtomicUsize, v: u32) -> impl FnOnce() -> Result<Arc<u32>, String> + '_ {
        move || {
            built.fetch_add(1, Ordering::SeqCst);
            Ok(Arc::new(v))
        }
    }

    #[test]
    fn a_second_call_with_the_same_key_reuses_the_value() {
        let lru: Lru<String, Arc<u32>> = Lru::new(4);
        let built = AtomicUsize::new(0);
        let a = lru.get_or_make("k".to_owned(), make(&built, 1)).unwrap();
        let b = lru.get_or_make("k".to_owned(), make(&built, 2)).unwrap();
        assert_eq!((*a, *b), (1, 1));
        assert_eq!(built.load(Ordering::SeqCst), 1);
        assert_eq!(lru.len(), 1);
    }

    #[test]
    fn keys_that_differ_in_any_part_get_their_own_value() {
        let lru: Lru<(String, u8), Arc<u32>> = Lru::new(4);
        let built = AtomicUsize::new(0);
        for (i, key) in [("a", 0), ("a", 1), ("b", 0)].into_iter().enumerate() {
            let v = lru
                .get_or_make((key.0.to_owned(), key.1), make(&built, i as u32))
                .unwrap();
            assert_eq!(*v, i as u32);
        }
        assert_eq!(lru.len(), 3);
        assert_eq!(built.load(Ordering::SeqCst), 3);
    }

    #[test]
    fn a_peek_neither_makes_a_value_nor_saves_one_from_eviction() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(2);
        let built = AtomicUsize::new(0);
        assert!(lru.peek(&0).is_none());
        assert_eq!(built.load(Ordering::SeqCst), 0);
        lru.get_or_make(0, make(&built, 10)).unwrap();
        lru.get_or_make(1, make(&built, 11)).unwrap();
        assert_eq!(lru.peek(&0).as_deref(), Some(&10));
        // 0 is still the oldest, so the next value pushes it out.
        lru.get_or_make(2, make(&built, 12)).unwrap();
        assert!(lru.peek(&0).is_none());
        assert_eq!(lru.peek(&1).as_deref(), Some(&11));
    }

    #[test]
    fn the_list_never_holds_more_than_its_bound() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(3);
        let built = AtomicUsize::new(0);
        for k in 0..10 {
            lru.get_or_make(k, make(&built, k)).unwrap();
            assert!(lru.len() <= 3);
        }
        assert_eq!(lru.len(), 3);
    }

    #[test]
    fn the_least_recently_used_value_goes_first() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(3);
        let built = AtomicUsize::new(0);
        for k in 0..3 {
            lru.get_or_make(k, make(&built, k)).unwrap();
        }
        // Use 0 again, so 1 is now the oldest.
        lru.get_or_make(0, make(&built, 0)).unwrap();
        assert_eq!(built.load(Ordering::SeqCst), 3);
        lru.get_or_make(3, make(&built, 3)).unwrap();
        assert_eq!(built.load(Ordering::SeqCst), 4);
        // 0, 2 and 3 are kept and 1 was dropped.
        for k in [0, 2, 3] {
            lru.get_or_make(k, make(&built, k)).unwrap();
        }
        assert_eq!(built.load(Ordering::SeqCst), 4);
        lru.get_or_make(1, make(&built, 1)).unwrap();
        assert_eq!(built.load(Ordering::SeqCst), 5);
    }

    #[test]
    fn a_failed_make_keeps_nothing_and_does_not_push_out_a_value() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(2);
        let built = AtomicUsize::new(0);
        lru.get_or_make(0, make(&built, 0)).unwrap();
        lru.get_or_make(1, make(&built, 1)).unwrap();
        let err = lru.get_or_make(2, || Err::<Arc<u32>, _>("compile".to_owned()));
        assert_eq!(err.unwrap_err(), "compile");
        assert_eq!(lru.len(), 2);
        for k in [0, 1] {
            lru.get_or_make(k, make(&built, k)).unwrap();
        }
        assert_eq!(built.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn a_holder_keeps_a_value_that_the_list_dropped() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(1);
        let built = AtomicUsize::new(0);
        let held = lru.get_or_make(0, make(&built, 7)).unwrap();
        lru.get_or_make(1, make(&built, 8)).unwrap();
        assert_eq!(*held, 7);
        assert_eq!(Arc::strong_count(&held), 1);
    }

    #[test]
    fn a_panic_in_make_does_not_poison_the_list() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(2);
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _ = lru.get_or_make(0, || -> Result<Arc<u32>, String> { panic!("driver") });
        }));
        assert!(r.is_err());
        let built = AtomicUsize::new(0);
        assert_eq!(*lru.get_or_make(0, make(&built, 4)).unwrap(), 4);
        assert_eq!(lru.len(), 1);
    }

    #[test]
    fn threads_that_need_one_kernel_compile_it_once() {
        let lru = Arc::new(Lru::<u32, Arc<u32>>::new(2));
        let built = Arc::new(AtomicUsize::new(0));
        let handles: Vec<_> = (0..8)
            .map(|_| {
                let lru = Arc::clone(&lru);
                let built = Arc::clone(&built);
                std::thread::spawn(move || {
                    let v = lru
                        .get_or_make(5, || {
                            built.fetch_add(1, Ordering::SeqCst);
                            std::thread::sleep(std::time::Duration::from_millis(20));
                            Ok::<_, String>(Arc::new(5u32))
                        })
                        .unwrap();
                    *v
                })
            })
            .collect();
        for h in handles {
            assert_eq!(h.join().unwrap(), 5);
        }
        assert_eq!(built.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn a_bound_of_zero_is_treated_as_one() {
        let lru: Lru<u32, Arc<u32>> = Lru::new(0);
        let built = AtomicUsize::new(0);
        lru.get_or_make(0, make(&built, 0)).unwrap();
        lru.get_or_make(0, make(&built, 0)).unwrap();
        assert_eq!(built.load(Ordering::SeqCst), 1);
        assert_eq!(lru.len(), 1);
    }
}

#[cfg(test)]
mod build_tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::mpsc;
    use std::time::Duration;

    const LONG: Duration = Duration::from_secs(20);

    /// The sender that releases a held build, and the thread that builds.
    type Held = (
        mpsc::Sender<Result<u32, String>>,
        std::thread::JoinHandle<Result<Arc<u32>, String>>,
    );

    /// A thread that builds `key` and stays in `make` until it is told what `make` returns.
    fn held_build(lru: &Arc<Lru<u32, Arc<u32>>>, key: u32) -> Held {
        let (started, has_started) = mpsc::channel();
        let (release, released) = mpsc::channel::<Result<u32, String>>();
        let lru = Arc::clone(lru);
        let handle = std::thread::spawn(move || {
            lru.get_or_make(key, || {
                started.send(()).unwrap();
                released.recv().unwrap().map(Arc::new)
            })
        });
        has_started.recv_timeout(LONG).expect("make runs");
        (release, handle)
    }

    #[test]
    fn a_kept_value_and_another_key_do_not_wait_for_a_build() {
        let lru = Arc::new(Lru::<u32, Arc<u32>>::new(2));
        lru.get_or_make(1, || Ok::<_, String>(Arc::new(10)))
            .unwrap();
        let (release, building) = held_build(&lru, 2);
        let (done, is_done) = mpsc::channel();
        let other = {
            let lru = Arc::clone(&lru);
            std::thread::spawn(move || {
                // What is being built is not kept yet.
                let seen = (lru.peek(&1), lru.peek(&2), lru.len());
                let hit = lru.get_or_make(1, || Err::<Arc<u32>, _>("made again".to_owned()));
                let new = lru.get_or_make(3, || Ok::<_, String>(Arc::new(30)));
                done.send((seen, hit, new)).unwrap();
            })
        };
        let got = is_done.recv_timeout(LONG);
        release.send(Ok(20)).unwrap();
        assert_eq!(*building.join().unwrap().unwrap(), 20);
        other.join().unwrap();
        let (seen, hit, new) = got.expect("a kept value waited for the build of another key");
        assert_eq!(seen, (Some(Arc::new(10)), None, 1));
        assert_eq!(*hit.unwrap(), 10);
        assert_eq!(*new.unwrap(), 30);
        assert_eq!(lru.len(), 2);
    }

    #[test]
    fn a_waiter_builds_the_value_itself_when_the_first_build_fails_or_panics() {
        for panics in [false, true] {
            let lru = Arc::new(Lru::<u32, Arc<u32>>::new(2));
            let (release, building) = held_build(&lru, 5);
            let built = Arc::new(AtomicUsize::new(0));
            let waiter = {
                let (lru, built) = (Arc::clone(&lru), Arc::clone(&built));
                std::thread::spawn(move || {
                    lru.get_or_make(5, || {
                        built.fetch_add(1, Ordering::SeqCst);
                        Ok::<_, String>(Arc::new(7))
                    })
                })
            };
            std::thread::sleep(Duration::from_millis(50));
            assert_eq!(
                built.load(Ordering::SeqCst),
                0,
                "one build per key at a time"
            );
            if panics {
                // The dropped sender makes `recv` in `make` fail, so `make` panics.
                drop(release);
                assert!(building.join().is_err());
            } else {
                release.send(Err("compile".to_owned())).unwrap();
                assert_eq!(building.join().unwrap().unwrap_err(), "compile");
            }
            assert_eq!(*waiter.join().unwrap().unwrap(), 7);
            assert_eq!(built.load(Ordering::SeqCst), 1);
            assert_eq!(lru.len(), 1);
        }
    }
}

#[cfg(test)]
mod cancel_tests {
    use super::*;
    use std::sync::mpsc;

    const LONG: Duration = Duration::from_secs(20);

    fn flag() -> Arc<AtomicBool> {
        let flag = Arc::new(AtomicBool::new(false));
        report_compiles(Arc::clone(&flag));
        flag
    }

    #[test]
    fn the_flag_is_up_during_a_compile_only() {
        let flag = flag();
        let lru: Lru<u32, u32> = Lru::new(2);
        let go = AtomicBool::new(false);
        let during = lru.get_or_compile(1, &go, || Ok(u32::from(flag.load(Ordering::SeqCst))));
        assert_eq!(during, Ok(1));
        assert!(!flag.load(Ordering::SeqCst));
        // A kept value compiles nothing.
        assert_eq!(lru.get_or_compile(1, &go, || Ok(9)), Ok(1));
        assert!(!flag.load(Ordering::SeqCst));
    }

    #[test]
    fn a_panic_in_a_compile_lowers_the_flag() {
        let flag = flag();
        let lru: Lru<u32, u32> = Lru::new(2);
        let go = AtomicBool::new(false);
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _ = lru.get_or_compile(1, &go, || panic!("compiler"));
        }));
        assert!(r.is_err());
        assert!(!flag.load(Ordering::SeqCst));
    }

    #[test]
    fn a_cancelled_run_compiles_nothing() {
        let lru: Lru<u32, u32> = Lru::new(2);
        let stop = AtomicBool::new(true);
        let made = lru.get_or_compile(1, &stop, || panic!("compiled after a cancel"));
        assert_eq!(made, Err(EnsembleError::Cancelled));
        assert!(lru.is_empty());
    }

    #[test]
    fn a_cancel_during_a_compile_ends_the_run_and_keeps_the_kernel() {
        let lru: Lru<u32, u32> = Lru::new(2);
        let stop = AtomicBool::new(false);
        let made = lru.get_or_compile(1, &stop, || {
            stop.store(true, Ordering::SeqCst);
            Ok(7)
        });
        assert_eq!(made, Err(EnsembleError::Cancelled));
        assert_eq!(lru.peek(&1), Some(7));
    }

    #[test]
    fn a_cancelled_run_stops_waiting_for_the_compile_of_another() {
        let lru = Arc::new(Lru::<u32, u32>::new(2));
        let (started, has_started) = mpsc::channel();
        let (release, released) = mpsc::channel::<u32>();
        let building = {
            let lru = Arc::clone(&lru);
            std::thread::spawn(move || {
                lru.get_or_make(1, || {
                    started.send(()).unwrap();
                    released.recv().map_err(|e| e.to_string())
                })
            })
        };
        has_started.recv_timeout(LONG).expect("make runs");
        let stop = Arc::new(AtomicBool::new(false));
        let (done, is_done) = mpsc::channel();
        let waiter = {
            let (lru, stop) = (Arc::clone(&lru), Arc::clone(&stop));
            std::thread::spawn(move || {
                done.send(lru.get_or_compile(1, &stop, || Ok(8))).unwrap();
            })
        };
        assert!(is_done.recv_timeout(Duration::from_millis(100)).is_err());
        stop.store(true, Ordering::SeqCst);
        let got = is_done.recv_timeout(LONG);
        release.send(5).unwrap();
        assert_eq!(got, Ok(Err(EnsembleError::Cancelled)));
        assert_eq!(building.join().unwrap(), Ok(5));
        waiter.join().unwrap();
    }
}
