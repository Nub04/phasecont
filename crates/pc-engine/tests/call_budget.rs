//! A compile and the tables of a load may make only so many calls of recursive functions
//! (SPEC section 8af-5). Past them the evaluation ends with an error that names the
//! function. A run has no such limit.

use pc_engine::{EngineError, Evaluator, ModelEval, build};
use pc_ir::EntryKind;
use pc_ir::machine::with_call_budget;
use pc_ode::{MapLoader, SourceMap, load as load_source};

const FIB: &str = "par a=1,k=25\nfib(n)=if(n<2)then(n)else(fib(n-1)+fib(n-2))\n\
x'=a-x+1e-20*fib(k)\ndone\n";

fn from_text(evaluator: Evaluator) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", FIB.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, evaluator).expect("builds")
}

fn eval_f(m: &mut dyn ModelEval, k: f64) -> Result<f64, EngineError> {
    let mut out = [0.0];
    m.eval(&EntryKind::F, &[0.0], &[1.0, k, 0.0], &[], &mut out)?;
    Ok(out[0])
}

/// fib(25) is 242,785 calls, and the calls are counted in blocks of 65,536.
#[test]
fn an_evaluation_past_its_budget_ends_with_the_name_of_the_function() {
    for evaluator in [Evaluator::Jit, Evaluator::Fallback] {
        let mut m = from_text(evaluator.clone());
        let free = eval_f(m.as_mut(), 25.0).expect("no budget is set");
        assert_eq!(free, 1.0 + 1e-20 * 75025.0);

        let e = with_call_budget(100_000, || eval_f(m.as_mut(), 25.0))
            .expect_err("242,785 calls are past a budget of 100,000");
        let EngineError::CallLimit(text) = e else {
            panic!("{evaluator:?}: {e:?}");
        };
        assert!(
            text.contains("fib") && text.contains("100000") && text.contains("recursive"),
            "{evaluator:?}: {text}"
        );

        let within = with_call_budget(1_000_000, || eval_f(m.as_mut(), 25.0));
        assert_eq!(within.expect("within the budget"), free, "{evaluator:?}");
        assert_eq!(eval_f(m.as_mut(), 25.0).expect("after"), free);
    }
}
