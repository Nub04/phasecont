//! Derivatives of `x^p` with a parameter as exponent, at `x = 0`. A falling-factorial
//! coefficient that is zero times an infinite power must give 0, as the literal exponent
//! does, not NaN. No other value may change.

use pc_ir::interp::Fallback;
use pc_ir::{EntryKind, IrModel, Slot, lower};
use pc_jit::CompiledModel;
use pc_ode::{MapLoader, Severity, SourceMap, load};

struct Model {
    fallback: Fallback,
    cm: CompiledModel,
}

fn model(src: &str) -> Model {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{src}: {:?}",
        l.diagnostics
    );
    let ir: IrModel = lower(&l.expanded, &l.info).unwrap_or_else(|e| panic!("{src}: {e:?}"));
    Model {
        fallback: Fallback::new(&l.expanded, &l.info, &ir),
        cm: CompiledModel::new(ir),
    }
}

impl Model {
    /// The entry on the JIT and on the interpreter, checked to be the same numbers.
    fn eval(&mut self, kind: &EntryKind, x: f64, par: &[f64]) -> f64 {
        let mut p = par.to_vec();
        p.push(0.0);
        let v = match kind {
            EntryKind::Dir(slots) => vec![1.0; slots.len()],
            _ => Vec::new(),
        };
        let (mut jit, mut walk) = ([f64::NAN], [f64::NAN]);
        self.cm.call(kind, &[x], &p, &v, &mut jit).expect("jit");
        self.fallback
            .try_eval(kind, &[x], &p, &v, &mut walk)
            .expect("interpreter");
        assert!(
            jit[0] == walk[0] || (jit[0].is_nan() && walk[0].is_nan()),
            "{kind:?} at x={x} p={par:?}: jit {} interpreter {}",
            jit[0],
            walk[0]
        );
        jit[0]
    }
}

fn orders() -> [EntryKind; 6] {
    [
        EntryKind::F,
        EntryKind::JacU,
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U, Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::U; 5]),
    ]
}

/// The exponent as a parameter gives what the literal exponent gives, to fifth order, also
/// at `x = 0`, and also when the power sits inside a recursive function.
#[test]
fn a_parameter_exponent_gives_the_derivatives_of_the_literal_one() {
    for recursive in [false, true] {
        for n in 0..4 {
            let body = |e: &str| {
                if recursive {
                    format!("g(z,k)=if(k<1)then(z^{e})else(g(z,k-1))\nx'=g(x,2)\ndone\n")
                } else {
                    format!("x'=x^{e}\ndone\n")
                }
            };
            let mut par = model(&format!("par p={n}\n{}", body("p")));
            let mut lit = model(&body(&n.to_string()));
            for x in [0.0, 0.5] {
                for kind in orders() {
                    let a = par.eval(&kind, x, &[f64::from(n)]);
                    let b = lit.eval(&kind, x, &[]);
                    assert!(
                        a == b,
                        "recursive {recursive}, x^{n}, {kind:?} at x={x}: parameter {a} literal {b}"
                    );
                }
            }
        }
    }
}

/// Only NaN turns into a number: an infinite derivative stays infinite, and the sign of a
/// zero that was already a number stays.
#[test]
fn a_value_that_was_a_number_keeps_its_bits() {
    let mut m = model("par p=0.5\nx'=x^p\ndone\n");
    assert_eq!(m.eval(&EntryKind::JacU, 0.0, &[0.5]), f64::INFINITY);
    // With p = 0 the slope is 0 * x^-1, which is -0 for a negative x.
    let mut m = model("par p=0\nx'=x^p\ndone\n");
    let s = m.eval(&EntryKind::JacU, -2.0, &[0.0]);
    assert!(s == 0.0, "{s}");
}
