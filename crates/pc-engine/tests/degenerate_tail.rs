//! A rate that only decays towards zero is not an equilibrium: the degenerate accept of
//! `equilibrium_degenerate` needs Newton steps that shrink (SPEC section 8ac).

use pc_engine::{EngineError, EpSetup, Evaluator, Options, build, equilibrium_degenerate};
use pc_ode::{MapLoader, SourceMap, load as load_source};

fn search(src: &str, u0: &[f64]) -> Result<Vec<f64>, EngineError> {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", src.to_string());
    let l = load_source(top, &mut map, &mut MapLoader::new());
    assert!(l.diagnostics.is_empty(), "{:?}", l.diagnostics);
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let setup = EpSetup::new(0, vec![], u0.to_vec());
    let opts = Options {
        max_newton: 50,
        ..Options::default()
    };
    equilibrium_degenerate(m.as_mut(), &setup, &opts)
}

/// The right-hand side reaches `tol_f` on its tail while Newton still moves by a whole
/// unit or so. None of these starts is near an equilibrium.
#[test]
fn a_point_on_an_exponential_tail_is_refused() {
    for (src, u0) in [
        ("x'=(x-1)*exp(-x*x)\ny'=x-y\ndone\n", [-5.0, -5.0]),
        ("x'=(x-1)*exp(-x*x)\ny'=x-y\ndone\n", [-6.0, -6.0]),
        ("x'=(x+1)*exp(x)\ny'=-y\ndone\n", [-30.0, 0.0]),
        ("x'=1/(1+exp(20*x))\ny'=-y\ndone\n", [1.0, 0.0]),
    ] {
        let r = search(src, &u0);
        assert!(r.is_err(), "{src} from {u0:?}: {r:?}");
    }
}

/// The one real equilibrium of the same model is still found.
#[test]
fn the_equilibrium_beside_the_tail_is_found() {
    let u = search("x'=(x-1)*exp(-x*x)\ny'=x-y\ndone\n", &[0.8, 0.8]).unwrap();
    assert!(
        (u[0] - 1.0).abs() < 1e-8 && (u[1] - 1.0).abs() < 1e-8,
        "{u:?}"
    );
}

/// A degenerate root of order m is reached with steps that shrink by (m - 1) / m, so the
/// orders 2 to 9 stay accepted.
#[test]
fn degenerate_roots_up_to_order_nine_stay_accepted() {
    for m in [2, 3, 5, 7, 9] {
        let src = format!("x'=x^{m}\ny'=-y\ndone\n");
        let u = search(&src, &[0.5, 0.5]).unwrap_or_else(|e| panic!("order {m}: {e:?}"));
        assert!(u[0].abs() < 0.1 && u[1].abs() < 1e-8, "order {m}: {u:?}");
    }
}
