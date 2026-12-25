//! A root far below 1 keeps its digits in the search for equilibria: the absolute `tol_x`
//! accepts a point where a step is still as large as the state itself.

use pc_engine::{
    EngineError, EpSetup, Evaluator, ModelEval, Options, build, equilibrium_degenerate,
};
use pc_ir::EntryKind;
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

/// A caller that asks for a loose root gets it: only a root far below 1 is refined.
#[test]
fn a_loose_tolerance_ends_the_search_where_it_is_met() {
    let mut m = model("x'=x^2-2\ndone\n");
    let setup = EpSetup::new(0, vec![], vec![1.5]);
    let opts = Options {
        tol_x: 1.0,
        tol_f: 1.0,
        ..Options::default()
    };
    let u = equilibrium_degenerate(&mut *m, &setup, &opts).unwrap();
    // One Newton step from 1.5.
    assert!((u[0] - 17.0 / 12.0).abs() < 1e-14, "{}", u[0]);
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

/// Counts the Jacobians of a search.
struct Counting(Box<dyn ModelEval>, usize);

impl ModelEval for Counting {
    fn n(&self) -> usize {
        self.0.n()
    }
    fn n_p(&self) -> usize {
        self.0.n_p()
    }
    fn eval(
        &mut self,
        kind: &EntryKind,
        x: &[f64],
        p: &[f64],
        v: &[f64],
        out: &mut [f64],
    ) -> Result<(), EngineError> {
        self.1 += usize::from(matches!(kind, EntryKind::JacU));
        self.0.eval(kind, x, p, v, out)
    }
}

/// A root whose states are not far below 1, a root with one state at zero and a root at zero
/// take no more work than `tol_x` and `tol_f` ask for.
#[test]
fn an_ordinary_root_takes_no_extra_steps() {
    for (src, start) in [
        ("x'=log(x)+y\ny'=sqrt(x)-y-1\ndone\n", [2.0, 0.5]),
        ("x'=10/(1+y^2.5)-x\ny'=10/(1+x^2.5)-y\ndone\n", [3.0, 0.5]),
        ("x'=x*(1-x)\ny'=x-y\ndone\n", [-0.3, 0.2]),
        ("x'=sin(x)\ny'=x-y\ndone\n", [0.4, 0.2]),
    ] {
        let setup = EpSetup::new(0, Vec::new(), start.to_vec());
        let run = |max_newton| {
            let mut m = Counting(model(src), 0);
            let opts = Options {
                max_newton,
                ..Options::default()
            };
            equilibrium_degenerate(&mut m, &setup, &opts).map(|u| (u, m.1))
        };
        // The fewest steps that the tolerances accept.
        let least = (1..50).find(|k| run(*k).is_ok()).expect(src);
        assert_eq!(run(50).unwrap().1, least, "{src}");
    }
}

/// At a degenerate root at zero the state shrinks with the step, so it never settles. The
/// search stops a few steps after the tolerances accept.
#[test]
fn a_degenerate_root_takes_few_extra_steps() {
    for src in ["x'=x^2\ndone\n", "x'=x^3\ndone\n"] {
        let setup = EpSetup::new(0, Vec::new(), vec![0.01]);
        let run = |max_newton| {
            let mut m = Counting(model(src), 0);
            let opts = Options {
                max_newton,
                ..Options::default()
            };
            equilibrium_degenerate(&mut m, &setup, &opts).map(|u| (u, m.1))
        };
        let least = (1..200).find(|k| run(*k).is_ok()).expect(src);
        let (u, taken) = run(200).unwrap();
        assert!(taken <= least + 8, "{src}: {taken} steps, {least} needed");
        assert_eq!(u, run(least).unwrap().0, "{src}");
    }
}
