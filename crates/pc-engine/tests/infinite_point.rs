//! Newton never accepts a point with an infinite state. `F` can be exactly zero there, as for
//! `exp(x) - exp(2 x)` at minus infinity.

use pc_engine::{EpSetup, Evaluator, Options, build, equilibrium, equilibrium_degenerate};
use pc_ode::{MapLoader, SourceMap, load as load_source};

fn check(rhs: &str, u0: f64) {
    for which in [Evaluator::Jit, Evaluator::Fallback] {
        let mut map = SourceMap::new();
        let top = map.add("m.ode", format!("x'={rhs}\ndone\n"));
        let l = load_source(top, &mut map, &mut MapLoader::new());
        let mut m = build(&l.expanded, &l.info, which).expect("builds");
        let setup = EpSetup::new(0, vec![], vec![u0]);
        let opts = Options {
            max_newton: 50,
            ..Options::default()
        };
        for r in [
            equilibrium(m.as_mut(), &setup, &opts),
            equilibrium_degenerate(m.as_mut(), &setup, &opts),
        ] {
            match r {
                Err(_) => {}
                Ok(u) => assert!(u[0].is_finite(), "{rhs} from {u0}: {u:?}"),
            }
        }
    }
}

#[test]
fn the_flat_tail_of_an_exponential_is_not_an_equilibrium() {
    check("exp(x)-exp(2*x)", -709.0);
    check("exp(x)-exp(2*x)", -700.0);
    check("exp(-x)", 700.0);
}
