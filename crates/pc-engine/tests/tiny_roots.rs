//! A root far below 1 keeps its digits in the search for equilibria: the absolute `tol_x`
//! accepts a point where a step is still as large as the state itself.

use pc_engine::{EpSetup, Evaluator, ModelEval, Options, build, equilibrium_degenerate};
use pc_ode::{MapLoader, SourceMap, load as load_source};

fn model(src: &str) -> Box<dyn ModelEval> {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load_source(top, &mut map, &mut MapLoader::new());
    build(&l.expanded, &l.info, Evaluator::Jit).expect("builds")
}

fn search(src: &str, p: &[f64], start: f64) -> Vec<f64> {
    let mut m = model(src);
    let setup = EpSetup::new(0, p.to_vec(), vec![start]);
    let opts = Options {
        max_newton: 50,
        ..Options::default()
    };
    equilibrium_degenerate(&mut *m, &setup, &opts).unwrap()
}

fn near(u: f64, root: f64, what: &str) {
    assert!((u / root - 1.0).abs() < 1e-9, "{what}: {u:e}, not {root:e}");
}

#[test]
fn two_roots_far_below_one_keep_their_digits() {
    let src = "x'=x^2-1e-24\ndone\n";
    near(search(src, &[], 4e-12)[0], 1e-12, "from above");
    near(search(src, &[], -4e-12)[0], -1e-12, "from below");
    let src = "x'=x^2-1e-18\ndone\n";
    near(search(src, &[], 4e-9)[0], 1e-9, "from above");
    near(search(src, &[], -4e-9)[0], -1e-9, "from below");
}

/// Molar binding: `kon (a - c) (b - c) = koff c`. The roots are those of
/// `c^2 - (a + b + koff / kon) c + a b = 0`.
#[test]
fn the_small_root_of_molar_binding_keeps_its_digits() {
    let src = "par kon=1e6,koff=1e-3,a=1e-9,b=1e-9\nc'=kon*(a-c)*(b-c)-koff*c\ndone\n";
    const P: [f64; 4] = [1e6, 1e-3, 1e-9, 1e-9];
    near(search(src, &P, 0.0)[0], 3.819660112501052e-10, "from 0");
    near(search(src, &P, 4e-9)[0], 2.618033988749895e-9, "from above");
}
