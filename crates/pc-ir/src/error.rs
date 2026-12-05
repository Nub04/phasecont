//! Errors from lowering a checked `.ode` model to the DAG.

use pc_ode::Span;

/// Why a model cannot be lowered.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IrErrorKind {
    /// The model has neither an ODE nor a map.
    NoEquations,
    /// The model uses `ran`, `normal`, `poisson`, `global`, `markov` or `wiener`.
    SimulationOnly,
    /// The model calls `delay(...)`.
    Delay,
    /// A statement, call or name that the lowering has no rule for.
    Unsupported,
    /// A table header or a table formula is bad.
    BadTable,
    /// The DAG grew past its node limit.
    TooLarge,
}

#[derive(Debug, Clone, PartialEq)]
pub struct IrError {
    pub kind: IrErrorKind,
    pub span: Span,
    pub message: String,
}

impl IrError {
    pub fn new(kind: IrErrorKind, span: Span, message: impl Into<String>) -> IrError {
        IrError {
            kind,
            span,
            message: message.into(),
        }
    }
}

impl std::fmt::Display for IrError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} ({:?})", self.message, self.kind)
    }
}

impl std::error::Error for IrError {}

/// The most lowering errors that `join_messages` names. Owner-confirmed 2026-12-05; the largest count
/// in the 667 test and study files is 12.
pub const MAX_JOINED_ERRORS: usize = 50;

/// The most bytes of the messages that `join_messages` keeps, before the count of the rest.
/// Owner-confirmed 2026-12-05. A message can repeat a statement of the model.
pub const MAX_JOINED_BYTES: usize = 16 * 1024;

/// The messages of `errs` joined with "; " into one error string: the first messages in order,
/// at most `MAX_JOINED_ERRORS` of them and only whole ones that fit in `MAX_JOINED_BYTES`, then
/// "and N more errors" for the rest. A first message longer than `MAX_JOINED_BYTES` is cut at
/// a character boundary and ends in "...". Under both limits this is the plain join.
pub fn join_messages(errs: &[IrError]) -> String {
    let mut out = String::new();
    let mut kept = 0;
    for e in errs.iter().take(MAX_JOINED_ERRORS) {
        let m = e.message.as_str();
        if kept == 0 && m.len() > MAX_JOINED_BYTES {
            let mut end = MAX_JOINED_BYTES;
            while !m.is_char_boundary(end) {
                end -= 1;
            }
            out.push_str(&m[..end]);
            out.push_str("...");
            kept = 1;
            break;
        }
        if kept > 0 {
            if out.len() + 2 + m.len() > MAX_JOINED_BYTES {
                break;
            }
            out.push_str("; ");
        }
        out.push_str(m);
        kept += 1;
    }
    match errs.len() - kept {
        0 => {}
        1 => out.push_str("; and 1 more error"),
        more => out.push_str(&format!("; and {more} more errors")),
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use pc_ode::DUMMY_SPAN;

    fn errs(msgs: &[String]) -> Vec<IrError> {
        msgs.iter()
            .map(|m| IrError::new(IrErrorKind::Unsupported, DUMMY_SPAN, m.as_str()))
            .collect()
    }

    #[test]
    fn join_messages_is_the_plain_join_under_the_limits() {
        let m: Vec<String> = (0..MAX_JOINED_ERRORS).map(|i| format!("e{i}")).collect();
        assert_eq!(join_messages(&errs(&m)), m.join("; "));
        assert_eq!(join_messages(&[]), "");
    }

    #[test]
    fn join_messages_counts_the_errors_past_the_limit() {
        let m: Vec<String> = (0..=MAX_JOINED_ERRORS).map(|i| format!("e{i}")).collect();
        let want = format!("{}; and 1 more error", m[..MAX_JOINED_ERRORS].join("; "));
        assert_eq!(join_messages(&errs(&m)), want);
    }

    #[test]
    fn join_messages_keeps_whole_messages_within_the_byte_limit() {
        let half = "a".repeat(MAX_JOINED_BYTES / 2);
        let m = vec![half.clone(), half.clone(), "b".to_owned()];
        assert_eq!(
            join_messages(&errs(&m)),
            format!("{half}; and 2 more errors")
        );
        // Exactly at the limit the second message is kept; one byte more and it is not.
        let a = "a".repeat(MAX_JOINED_BYTES - 3);
        let m = vec![a.clone(), "b".to_owned(), "c".to_owned()];
        assert_eq!(
            join_messages(&errs(&m)),
            format!("{a}; b; and 1 more error")
        );
        let m = vec![a.clone(), "bb".to_owned()];
        assert_eq!(join_messages(&errs(&m)), format!("{a}; and 1 more error"));
        // A first message over the limit is cut at a character boundary.
        let long = format!("{}\u{e9}tail", "a".repeat(MAX_JOINED_BYTES - 1));
        let got = join_messages(&errs(&[long, "b".to_owned()]));
        let want = format!("{}...; and 1 more error", "a".repeat(MAX_JOINED_BYTES - 1));
        assert_eq!(got, want);
    }
}
