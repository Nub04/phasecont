//! The error type of the engine.

use pc_ir::machine::EvalError;
use pc_jit::JitError;
use pc_linalg::LinalgError;

/// The part of a `NotFinite` text that says the fallback evaluator stopped at its nesting
/// limit.
pub(crate) const NESTING_LIMIT: &str = "levels the fallback evaluator follows";

/// What to try when the first orbit of a cycle branch from a Hopf point is not found.
pub(crate) const TRY_H0: &str =
    "if the states are far from 1 in size, set H0 to about 0.01 of their size or rescale the model";

/// The residual of the `NewtonFailed` of that first orbit: a NaN whose payload tells it
/// from a residual that is just not available, so that the text can say what to try.
pub(crate) const NO_FIRST_ORBIT: f64 = f64::from_bits(0x7ff8_0000_0000_0001);

/// Why an engine call failed.
#[derive(Clone, Debug, PartialEq)]
pub enum EngineError {
    /// The model reads `t`; continuation needs an autonomous system.
    NonAutonomous,
    /// The problem or its arguments cannot be run (wrong lengths, unsupported model).
    BadProblem(String),
    /// The model failed to lower or to compile.
    Model(String),
    /// An entry produced NaN or infinity. Carries the entry kind.
    NotFinite(String),
    /// A matrix was singular where a solve needed it not to be.
    Singular(String),
    /// Newton's method did not reach the tolerance.
    NewtonFailed { iters: usize, residual: f64 },
    /// The step length fell below the minimum.
    StepTooSmall { h: f64 },
    /// The caller cancelled the run.
    Cancelled,
    /// A call into a recursive function stopped the evaluation: one more call would pass the
    /// cap on active calls, or the call frames ran out of memory. The text names the function
    /// and the cap. It is a numeric error, but unlike `NotFinite` no step retries on it.
    CallLimit(String),
}

impl EngineError {
    /// True for a `NotFinite` of the model itself, which names the entry that gave a NaN or an
    /// infinity. The other `NotFinite` are refusals of a step, and say why in words.
    pub(crate) fn is_model_value(&self) -> bool {
        matches!(self, EngineError::NotFinite(k)
            if ["F", "Aux", "JacU", "JacP", "Dir("].iter().any(|e| k.starts_with(e)))
    }

    /// True for a `NotFinite` that comes from the nesting limit of the fallback evaluator and
    /// not from the values of the model.
    pub(crate) fn is_nesting_limit(&self) -> bool {
        matches!(self, EngineError::NotFinite(k) if k.contains(NESTING_LIMIT))
    }
}

/// For a normal form coefficient that could not be computed: pushes a warning when the
/// reason says something about the model, that is the nesting limit of the fallback
/// evaluator or a singular solve (as at a resonance of two frequencies). Any other reason,
/// such as a derivative that is NaN there, adds nothing. Returns `None`, the missing
/// coefficient.
pub(crate) fn note_missing<T>(
    warnings: &mut Vec<String>,
    label: &str,
    alpha: f64,
    e: &EngineError,
) -> Option<T> {
    if e.is_nesting_limit() || matches!(e, EngineError::Singular(_)) {
        warnings.push(format!(
            "{label} point at alpha = {alpha}: no normal form coefficient: {}",
            missing_reason(e)
        ));
    }
    None
}

/// Why a coefficient is missing, in words. A `NotFinite` carries the name of an entry of
/// the engine, which is not for the reader.
pub(crate) fn missing_reason(e: &EngineError) -> String {
    match e {
        EngineError::NotFinite(k) if e.is_nesting_limit() => {
            let why = k
                .find("an expression nests")
                .map_or(k.as_str(), |i| &k[i..]);
            format!("{why}; use the default evaluator")
        }
        EngineError::NotFinite(_) => {
            "the model or one of its derivatives is NaN or infinite there".into()
        }
        e => e.to_string(),
    }
}

impl std::fmt::Display for EngineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EngineError::NonAutonomous => f.write_str("the model depends on t"),
            EngineError::BadProblem(m) => write!(f, "bad problem: {m}"),
            EngineError::Model(m) => write!(f, "model error: {m}"),
            // The delay check of a corrector step, which is retried as a non-finite value.
            EngineError::NotFinite(k) if k.starts_with("a delay time is") => f.write_str(k),
            EngineError::NotFinite(k) => write!(f, "NaN or infinity in {k}"),
            EngineError::Singular(m) => write!(f, "singular matrix: {m}"),
            EngineError::NewtonFailed { iters, residual } if residual.is_nan() => {
                write!(
                    f,
                    "Newton failed after {iters} iterations, residual not available"
                )?;
                if residual.to_bits() == NO_FIRST_ORBIT.to_bits() {
                    write!(
                        f,
                        "; the first orbit next to the Hopf point was not found: {TRY_H0}"
                    )?;
                }
                Ok(())
            }
            EngineError::NewtonFailed { iters, residual } => {
                write!(
                    f,
                    "Newton failed after {iters} iterations, residual {residual:e}"
                )
            }
            EngineError::StepTooSmall { h } => write!(f, "step length {h:e} is below the minimum"),
            EngineError::Cancelled => f.write_str("cancelled"),
            EngineError::CallLimit(m) => write!(f, "recursion limit: {m}"),
        }
    }
}

impl std::error::Error for EngineError {}

impl EngineError {
    /// True for the recursion cap error, which no step retries on and no code may hide as a
    /// NaN, a missing value or an unrefined point (SPEC 8af-5, Errors).
    pub fn is_call_limit(&self) -> bool {
        matches!(self, EngineError::CallLimit(_))
    }
}

/// Keeps a recursion cap error as an error and maps every other error with `other`, which is
/// what the caller did with it before (SPEC 8af-5, Errors). An `Ok` passes through.
pub(crate) fn keep_call_limit<T>(
    r: Result<T, EngineError>,
    other: impl FnOnce(EngineError) -> T,
) -> Result<T, EngineError> {
    match r {
        Err(e) if !e.is_call_limit() => Ok(other(e)),
        r => r,
    }
}

impl From<LinalgError> for EngineError {
    fn from(e: LinalgError) -> Self {
        match e {
            LinalgError::BadShape => EngineError::BadProblem(e.to_string()),
            LinalgError::NotFinite => EngineError::NotFinite("a linear algebra result".into()),
            LinalgError::Singular => EngineError::Singular(e.to_string()),
            LinalgError::NoConvergence => EngineError::Singular(
                "the factorization did not converge, so the matrix is treated as singular".into(),
            ),
            LinalgError::OutOfMemory => EngineError::BadProblem(
                "not enough memory for a cycle of this size; use a smaller NTST or NCOL".into(),
            ),
            LinalgError::NoRoom { .. } => EngineError::BadProblem(format!(
                "{e}; this run needs dense matrices of that size, so use fewer states or, for a \
                 delay model, fewer history points"
            )),
        }
    }
}

impl From<JitError> for EngineError {
    /// An evaluation error of a call, the cap or out of memory, stays a recursion limit error;
    /// every other JIT error is a model error.
    fn from(e: JitError) -> Self {
        match e {
            JitError::Eval(e) => EngineError::from(e),
            e => EngineError::Model(e.to_string()),
        }
    }
}

impl From<EvalError> for EngineError {
    fn from(e: EvalError) -> Self {
        match e {
            EvalError::Depth { func, cap } => EngineError::CallLimit(format!(
                "a call of {func} would make more than {cap} calls of recursive functions \
                 active at once"
            )),
            EvalError::OutOfMemory => EngineError::CallLimit(
                "out of memory for the call frames of recursive functions".into(),
            ),
            EvalError::Malformed(m) => EngineError::Model(format!("malformed call DAG: {m}")),
            EvalError::Cancelled => EngineError::Cancelled,
            // Only a compile sets a budget, so this is a model that cannot be compiled.
            EvalError::Budget { func, cap } => EngineError::Model(format!(
                "compiling the model evaluates its right-hand side once at the values of the \
                 file, and that calls the recursive function {func} more than {cap} times; make \
                 the argument of {func} smaller in the file"
            )),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A missing coefficient is said in words, without the names of the entries.
    #[test]
    fn a_missing_coefficient_has_no_entry_name() {
        let deep = EngineError::NotFinite(format!(
            "Dir([U, U, U]), where an expression nests deeper than the 9 {NESTING_LIMIT}"
        ));
        for e in [deep, EngineError::NotFinite("Dir([U, U, U])".into())] {
            let why = missing_reason(&e);
            assert!(!why.contains("Dir("), "{why}");
        }
    }

    #[test]
    fn eval_errors_become_call_limits_naming_the_function_and_the_cap() {
        let e = EngineError::from(EvalError::Depth {
            func: "sum".into(),
            cap: 1_000_000,
        });
        assert_eq!(
            e.to_string(),
            "recursion limit: a call of sum would make more than 1000000 calls of recursive \
             functions active at once"
        );
        assert!(matches!(
            EngineError::from(EvalError::OutOfMemory),
            EngineError::CallLimit(_)
        ));
        assert!(matches!(
            EngineError::from(EvalError::Malformed("x".into())),
            EngineError::Model(_)
        ));
    }

    #[test]
    fn jit_eval_errors_keep_their_meaning_and_other_jit_errors_are_model_errors() {
        let e = EngineError::from(JitError::Eval(EvalError::Depth {
            func: "sum".into(),
            cap: 7,
        }));
        assert!(e.is_call_limit(), "{e:?}");
        assert!(e.to_string().contains("sum"), "{e}");
        assert!(EngineError::from(JitError::Eval(EvalError::OutOfMemory)).is_call_limit());
        for e in [
            JitError::Eval(EvalError::Malformed("x".into())),
            JitError::BadLength("x has 1 values, expected 2".into()),
            JitError::Cranelift("y".into()),
        ] {
            let mapped = EngineError::from(e);
            assert!(matches!(mapped, EngineError::Model(_)), "{mapped:?}");
        }
    }
}
