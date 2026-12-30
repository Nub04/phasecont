use std::time::{Duration, Instant};

use super::same_parameter;

/// The rule as it was first written: every entry against every later one.
fn all_pairs(params: &[(String, f64)]) -> Vec<(usize, usize)> {
    let mut pairs = Vec::new();
    for (i, (name, _)) in params.iter().enumerate() {
        let key = name.to_lowercase();
        let last = (i + 1..params.len())
            .rev()
            .find(|&j| params[j].0.to_lowercase() == key);
        if let Some(j) = last {
            pairs.push((i, j));
        }
    }
    pairs
}

#[test]
fn the_pairs_are_those_of_the_rule_that_compares_all_pairs() {
    // A few letters in both cases, some of which fold to a longer name, so
    // that many names are alike.
    const LETTERS: [char; 8] = ['a', 'A', 'b', 'B', 'k', '\u{212a}', '\u{130}', 'i'];
    let mut state = 0x9e37_79b9_7f4a_7c15_u64;
    let mut next = move |n: u64| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        state % n
    };
    for _ in 0..2_000 {
        let count = next(12) as usize;
        let params: Vec<(String, f64)> = (0..count)
            .map(|i| {
                let len = 1 + next(2);
                let name = (0..len).map(|_| LETTERS[next(8) as usize]).collect();
                (name, i as f64)
            })
            .collect();
        assert_eq!(same_parameter(&params), all_pairs(&params), "{params:?}");
    }
}

#[test]
fn a_hundred_thousand_keys_are_read_in_one_pass() {
    let params: Vec<(String, f64)> = (0..100_000)
        .map(|i| (format!("param{}", i / 2), 0.0))
        .enumerate()
        .map(|(i, (name, v))| {
            let name = if i % 2 == 1 {
                name.to_uppercase()
            } else {
                name
            };
            (name, v)
        })
        .collect();
    let start = Instant::now();
    let pairs = same_parameter(&params);
    // Far above one pass on a busy machine, far below a rule that compares all pairs.
    assert!(
        start.elapsed() < Duration::from_secs(10),
        "{:?}",
        start.elapsed()
    );
    assert_eq!(pairs.len(), 50_000);
    assert_eq!(pairs[0], (0, 1));
    assert_eq!(pairs[49_999], (99_998, 99_999));
}
