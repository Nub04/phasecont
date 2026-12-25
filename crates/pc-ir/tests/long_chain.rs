//! A flat sum of several hundred terms goes through every pass after the
//! parser, and the fallback evaluator gives its derivatives too.

use pc_ir::{EntryKind, Fallback, Slot, lower};
use pc_ode::{MapLoader, Severity, SourceMap, load_expanded};

/// The stack of the main thread of a program on Windows.
const SMALL_STACK: usize = 1 << 20;

/// `f(x) = x^6`, written as the first term of a sum of `n` terms. The other
/// terms cancel, so at `x = 1` the fifth derivative is 720.
fn model(n: usize) -> String {
    let mut sum = "x^6".to_string();
    for i in 1..n {
        sum.push_str(if i % 2 == 1 { "+x" } else { "-x" });
    }
    if n.is_multiple_of(2) {
        sum.push_str("-x");
    }
    format!("x'={sum}\n")
}

#[test]
fn a_sum_of_600_terms_has_its_value_and_derivatives_on_a_small_stack() {
    for n in [200, 500, 599] {
        let text = model(n);
        std::thread::Builder::new()
            .stack_size(SMALL_STACK)
            .spawn(move || {
                let mut map = SourceMap::new();
                let file = map.add("m.ode", &*text);
                let l = load_expanded(file, &mut map, &mut MapLoader::new());
                let errors = l
                    .diagnostics
                    .iter()
                    .filter(|d| d.severity == Severity::Error);
                assert_eq!(errors.count(), 0, "{n}");
                assert!(!pc_ode::write(&l.expanded).is_empty());
                let ir = lower(&l.expanded, &l.info).unwrap();
                let fallback = Fallback::new(&l.expanded, &l.info, &ir);
                let mut value = [0.0];
                for (kind, want) in [
                    (EntryKind::F, 1.0),
                    (EntryKind::JacU, 6.0),
                    (EntryKind::Dir(vec![Slot::U; 5]), 720.0),
                ] {
                    fallback.eval(&kind, &[1.0], &[0.0], &[1.0; 5], &mut value);
                    assert_eq!(value, [want], "{n} {kind:?}");
                }
            })
            .unwrap()
            .join()
            .unwrap();
    }
}
