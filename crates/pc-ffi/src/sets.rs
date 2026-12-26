//! The `set name {a=1, b=2}` blocks of a model, as `model_info` lists them.
//!
//! The reader keeps the entries as text. This module reads them as XPPAUT 8.5.2
//! does in a batch run (probes `set-*` in `references/xpp-probes/`): blanks,
//! commas and semicolons separate entries, an entry with a blank next to `=` is
//! ignored, and so is one that only a tab separates from the entry before. It
//! differs where XPPAUT reads the number at the front of a text and takes any
//! other text as 0: here only a whole number gives a value.

use std::collections::HashMap;

use pc_ode::{Model, SourceMap, StmtKind};
use serde_json::{Value, json};

/// One `set` block, with its entries in file order.
#[derive(Clone, Debug)]
pub(crate) struct SetBlock {
    name: String,
    entries: Vec<Entry>,
}

#[derive(Clone, Debug)]
struct Entry {
    name: String,
    /// The value as written.
    text: String,
    /// The number `text` is, or None when it is not one finite number or
    /// XPPAUT does not read the entry.
    value: Option<f64>,
}

/// The `set` blocks of the expanded model, in file order. `map` holds the text the
/// spans of the statements point into.
pub(crate) fn read(model: &Model, map: &SourceMap) -> Vec<SetBlock> {
    model
        .statements
        .iter()
        .filter_map(|stmt| {
            let StmtKind::Set { name, entries } = &stmt.kind else {
                return None;
            };
            let mut out = Vec::with_capacity(entries.len());
            // Where the entry before ends, and whether a `;` is its last byte.
            let mut before: Option<(usize, bool)> = None;
            for e in entries {
                let source = map.text(e.span.file);
                let between = |from: usize, to: usize| source.get(from..to).unwrap_or("");
                let glued = before.is_some_and(|(end, semicolon)| {
                    !semicolon && !between(end, e.name.span.start()).contains([' ', ',', ';'])
                });
                let spaced = between(e.name.span.end(), e.value_span.start()).contains(' ');
                let mut pieces = e.value.split(';');
                if let Some(first) = pieces.next() {
                    out.push(entry(&e.name.text, first, !glued && !spaced));
                }
                for piece in pieces {
                    if let Some((n, text)) = piece.split_once('=')
                        && !n.is_empty()
                    {
                        out.push(entry(n, text, true));
                    }
                }
                before = Some((e.value_span.end(), e.value.ends_with(';')));
            }
            Some(SetBlock {
                name: name.text.to_string(),
                entries: out,
            })
        })
        .collect()
}

fn entry(name: &str, text: &str, read: bool) -> Entry {
    Entry {
        name: name.to_string(),
        text: text.to_string(),
        value: number(text).filter(|_| read),
    }
}

/// The finite number that the whole of `text` is, as a `.ode` file writes one.
fn number(text: &str) -> Option<f64> {
    let digits_and_signs = |b: u8| b.is_ascii_digit() || b".+-eE".contains(&b);
    if !text.bytes().all(digits_and_signs) {
        return None;
    }
    text.parse::<f64>().ok().filter(|v| v.is_finite())
}

/// Spells the entry names that name a state or a parameter as the model spells them.
pub(crate) fn spell(sets: &mut [SetBlock], states: &[String], parameters: &[String]) {
    if sets.is_empty() {
        return;
    }
    let names: HashMap<String, &str> = states
        .iter()
        .chain(parameters)
        .map(|n| (n.to_ascii_lowercase(), n.as_str()))
        .collect();
    for e in sets.iter_mut().flat_map(|s| &mut s.entries) {
        if let Some(spelled) = names.get(&e.name.to_ascii_lowercase()) {
            e.name = spelled.to_string();
        }
    }
}

/// The `sets` value of `model_info`.
pub(crate) fn json(sets: &[SetBlock]) -> Value {
    sets.iter()
        .map(|s| {
            let values: Vec<Value> = s
                .entries
                .iter()
                .map(|e| json!({ "name": e.name, "text": e.text, "value": e.value }))
                .collect();
            json!({ "name": s.name, "values": values })
        })
        .collect()
}
