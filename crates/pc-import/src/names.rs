//! Maps the names of the source model to names `.ode` accepts.
//!
//! `.ode` names start with a letter, hold letters, digits, `_` and `.`, ignore case, and
//! cannot be a builtin, a keyword or one of the statement words. A name that needs a change
//! gets one (a trailing `_`, or a leading `v`) and a warning. Two names that `.ode` reads as
//! one are an error: the importer does not pick which one wins.

use std::collections::HashMap;

use crate::error::{ImportError, Kind, Result};

/// True for a lower-case `key` that PhaseCont reads as a name and XPPAUT 8.5.2 refuses as a
/// duplicate (measured 2026-12-24): `sum`, `of`, `besseli`, `ishift`, `end` and `arg10` to `arg20`.
/// The importer keeps these names, so that scripts can still set them, and warns.
fn xppaut_keeps(key: &str) -> bool {
    matches!(key, "sum" | "of" | "besseli" | "ishift" | "end")
        || key
            .strip_prefix("arg")
            .is_some_and(|r| r.len() == 2 && r.parse::<u8>().is_ok_and(|n| (10..=20).contains(&n)))
}

/// The internal key for the time variable. It cannot be a source name, so a species called `t`
/// never reads as time.
pub const TIME: &str = "\u{1}time";

/// First character of the key of a function input, see [`formal`].
const FORMAL: char = '\u{2}';

/// Words the `.ode` reader treats as statements when they start a line.
const STATEMENT_WORDS: [&str; 10] = [
    "number", "set", "options", "only", "special", "solv", "export", "volt", "hom_bcs", "done",
];

/// True when `.ode` reserves the lower-case `key`.
pub fn is_reserved(key: &str) -> bool {
    matches!(key, "t" | "pi" | "not" | "if" | "then" | "else")
        || is_arg(key)
        || (pc_ode::builtins::builtin(key).is_some() && !pc_ode::builtins::yields_to_model(key))
        || STATEMENT_WORDS.contains(&key)
}

/// True for `arg1` to `arg9`, and for the spellings with leading zeros (`arg01`). The `.ode`
/// checker takes only `arg1` to `arg9` as positional, but the lowering reads any name that is
/// `arg` and a number from 1 to 9 as that position, so the importer renames all of them.
fn is_arg(key: &str) -> bool {
    key.strip_prefix("arg").is_some_and(|r| {
        let digits = r.trim_start_matches('0');
        r.bytes().all(|b| b.is_ascii_digit())
            && digits.len() == 1
            && matches!(digits.as_bytes()[0], b'1'..=b'9')
    })
}

/// The key of input number `k` of an emitted `.ode` function. It starts with a control
/// character, which no source name can hold, so it never equals a model name spelled `arg1`.
/// The namer writes that model name with a trailing `_`, and this key still prints as `arg1`.
pub fn formal(k: usize) -> String {
    format!("{FORMAL}arg{k}")
}

/// `k` when `key` is the key of input number `k`.
pub fn formal_index(key: &str) -> Option<usize> {
    key.strip_prefix(FORMAL)?.strip_prefix("arg")?.parse().ok()
}

#[derive(Debug, Default)]
pub struct Namer {
    by_source: HashMap<String, String>,
    /// Lower-case `.ode` name to the source name that owns it.
    used: HashMap<String, String>,
    warnings: Vec<String>,
}

impl Namer {
    pub fn new() -> Namer {
        Namer::default()
    }

    /// Gives `source` its `.ode` name. Asking again for the same source name returns the same
    /// `.ode` name.
    pub fn declare(&mut self, source: &str) -> Result<String> {
        if let Some(n) = self.by_source.get(source) {
            return Ok(n.clone());
        }
        if source.is_empty() {
            return Err(ImportError::new(Kind::Syntax, "a name is empty"));
        }
        if let Some(bad) = source
            .chars()
            .find(|c| !(c.is_ascii_alphanumeric() || *c == '_' || *c == '.'))
        {
            return Err(ImportError::new(
                Kind::Unsupported,
                format!(
                    "the name `{source}` has the character `{bad}`, which `.ode` names cannot hold"
                ),
            ));
        }
        let mut name = source.to_string();
        if !name.starts_with(|c: char| c.is_ascii_alphabetic()) {
            name.insert(0, 'v');
        }
        if is_reserved(&name.to_ascii_lowercase()) {
            name.push('_');
        }
        if name != source {
            self.warnings.push(format!(
                "`{source}` is written as `{name}` in the `.ode` text"
            ));
        }
        let key = name.to_ascii_lowercase();
        if let Some(other) = self.used.get(&key) {
            return Err(ImportError::new(
                Kind::NameCollision,
                format!(
                    "`{source}` and `{other}` are the same name in `.ode`, which ignores case \
                     (and the rename of a reserved name): rename one of them"
                ),
            ));
        }
        if xppaut_keeps(&key) {
            self.warnings.push(format!(
                "XPPAUT 8.5.2 reserves the name `{name}` and refuses the file; PhaseCont reads it. \
                 Rename it to run the file in XPPAUT"
            ));
        }
        self.used.insert(key, source.to_string());
        self.by_source.insert(source.to_string(), name.clone());
        Ok(name)
    }

    /// The `.ode` name of an already declared source name.
    pub fn lookup(&self, source: &str) -> Option<&str> {
        self.by_source.get(source).map(String::as_str)
    }

    /// The text an expression prints for the variable `source`. The time key prints as `t`.
    pub fn print_name(&self, source: &str) -> String {
        if source == TIME {
            "t".to_string()
        } else if let Some(k) = formal_index(source) {
            format!("arg{k}")
        } else {
            self.lookup(source).unwrap_or(source).to_string()
        }
    }

    pub fn take_warnings(&mut self) -> Vec<String> {
        std::mem::take(&mut self.warnings)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_names_of_the_inputs_are_reserved_with_and_without_leading_zeros() {
        for k in ["arg1", "arg5", "arg9", "arg01", "arg009"] {
            assert!(is_reserved(k), "{k}");
        }
        for k in [
            "arg", "arg0", "arg00", "arg10", "arg1x", "arg1_", "xarg1", "arg-1",
        ] {
            assert!(!is_reserved(k), "{k}");
        }
    }

    #[test]
    fn a_model_name_spelled_like_an_input_gets_a_trailing_underscore() {
        let mut n = Namer::new();
        assert_eq!(n.declare("arg1").unwrap(), "arg1_");
        assert_eq!(n.declare("ARG02").unwrap(), "ARG02_");
        assert_eq!(n.print_name("arg1"), "arg1_");
        assert!(n.declare("arg1_").is_err(), "arg1 is already written arg1_");
    }

    #[test]
    fn an_input_prints_as_itself_whatever_the_model_names_are() {
        let mut n = Namer::new();
        n.declare("arg1").unwrap();
        n.declare("arg2").unwrap();
        for k in 1..=9 {
            assert_eq!(n.print_name(&formal(k)), format!("arg{k}"));
            assert_eq!(formal_index(&formal(k)), Some(k));
        }
        assert_eq!(formal_index("arg1"), None);
        assert_eq!(formal_index("\u{2}argx"), None);
        assert_ne!(formal(1), "arg1");
    }
}
