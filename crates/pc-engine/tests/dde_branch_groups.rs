//! The floor under the frequency of a crossing when the equations fall into groups that do not
//! act on each other in both directions (SPEC section 8e).
//!
//! `x' = -a x(t - 1000) (1 + x)` has its first Hopf point at `a = pi/2000` with
//! `omega = pi/2000`. A fast state `y' = -K y` beside it does not move that point.

use pc_engine::{
    DdeBranch, EpSetup, Evaluator, Options, RootOptions, build_dde, dde_continue_equilibrium,
};
use pc_ode::{MapLoader, SourceMap, load};
use std::f64::consts::PI;
use std::sync::atomic::AtomicBool;

/// One run in `a` of the model `src`, with `states` states at 0.
fn run(src: &str, states: usize) -> DdeBranch {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
    let setup = EpSetup::new(0, vec![0.001], vec![0.0; states]);
    let ro = RootOptions {
        n: 20,
        re_min: -0.003,
    };
    let opts = Options {
        h0: 1e-4,
        hmax: 2e-4,
        bounds: (0.0009, 0.0025),
        max_steps: 200,
        direction: 1.0,
        ..Options::default()
    };
    dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false)).expect("branch")
}

/// `x` alone or beside `y`; `to_x` is added to `x'` and `to_y` to `y'`.
fn pair(k: f64, to_x: &str, to_y: &str) -> String {
    format!("par a=0.001\nx'=-a*delay(x,1000)*(1+x){to_x}\ny'=-{k}*y{to_y}\ndone\n")
}

/// The warnings without the one that large rates over a long delay always give.
fn said_of_crossings(b: &DdeBranch) -> Vec<&String> {
    b.warnings
        .iter()
        .filter(|w| !w.starts_with("the rates of the model times the longest delay"))
        .collect()
}

fn one_hopf_at_the_closed_form(b: &DdeBranch, what: &str) {
    let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
    assert_eq!(labels, ["H"], "{what}: {:?}", b.warnings);
    assert!(said_of_crossings(b).is_empty(), "{what}: {:?}", b.warnings);
    let h = &b.specials[0];
    assert!((h.alpha - PI / 2000.0).abs() < 1e-9, "{what}: {}", h.alpha);
    let omega = h.omega.expect("frequency");
    assert!((omega - PI / 2000.0).abs() < 1e-9, "{what}: {omega}");
}

fn no_hopf_but_a_real_crossing(b: &DdeBranch, what: &str) {
    assert!(b.specials.is_empty(), "{what}: {:?}", b.specials);
    let said = b
        .warnings
        .iter()
        .filter(|w| w.contains("a real root crosses zero"));
    assert_eq!(said.count(), 1, "{what}: {:?}", b.warnings);
}

#[test]
fn a_fast_state_of_its_own_does_not_hide_the_hopf_point() {
    for k in [1.0, 1e4, 1e6] {
        one_hopf_at_the_closed_form(&run(&pair(k, "", ""), 2), &format!("K = {k}"));
    }
    // The fast state first, and a slow group of two states that act on each other.
    let first = "par a=0.001\ny'=-1e6*y\nx'=-a*delay(x,1000)*(1+x)\ndone\n";
    one_hopf_at_the_closed_form(&run(first, 2), "fast state first");
    let slow = "par a=0.001\nu'=-a*delay(v,1000)\nv'=u-v\n";
    let alone = run(&format!("{slow}done\n"), 2);
    let beside = run(&format!("{slow}y'=-1e6*y\ndone\n"), 3);
    assert_eq!(alone.specials.len(), 1, "{:?}", alone.warnings);
    assert_eq!(beside.specials.len(), 1, "{:?}", beside.warnings);
    assert!(
        said_of_crossings(&beside).is_empty(),
        "{:?}",
        beside.warnings
    );
    let (a, b) = (&alone.specials[0], &beside.specials[0]);
    assert_eq!((a.label, b.label), ("H", "H"));
    assert!((a.alpha - b.alpha).abs() < 1e-9 * a.alpha);
}

// A coupling one way leaves the roots of the two equations as they are, at any strength.
#[test]
fn a_coupling_one_way_does_not_change_the_answer() {
    for c in ["0", "1e-12", "1"] {
        for (to_x, to_y) in [
            (format!("+{c}*y"), String::new()),
            (String::new(), format!("+{c}*x")),
        ] {
            let what = format!("x'...{to_x}, y'...{to_y}");
            one_hopf_at_the_closed_form(&run(&pair(1e6, &to_x, &to_y), 2), &what);
        }
    }
}

// A coupling both ways, however weak, makes the two equations one group, and the floor of one
// group is that of the whole linearization.
#[test]
fn a_coupling_both_ways_makes_one_group() {
    for c in ["1e-12", "1e-6", "1e-3", "1"] {
        let (to_x, to_y) = (format!("+{c}*y"), format!("+{c}*x"));
        no_hopf_but_a_real_crossing(&run(&pair(1e6, &to_x, &to_y), 2), c);
        // Where the fast state is not fast enough to hide the frequency there is an H.
        let b = run(&pair(1e4, &to_x, &to_y), 2);
        assert_eq!(b.specials.len(), 1, "c = {c}: {:?}", b.warnings);
        assert_eq!(b.specials[0].label, "H");
    }
}

// Two zero roots at a fold of a slow equation are no Hopf point beside a fast state either.
#[test]
fn a_double_zero_root_beside_a_fast_state_is_no_hopf_point() {
    for k in [1e4, 1e6, 1e9] {
        for hmax in [0.1, 0.03, 0.01] {
            let src = format!("par a=0\nx'=a+x-delay(x,1)^2\ny'=-{k}*y\ndone\n");
            let mut map = SourceMap::new();
            let top = map.add("t.ode", &src);
            let l = load(top, &mut map, &mut MapLoader::new());
            let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
            let setup = EpSetup::new(0, vec![0.0], vec![1.0, 0.0]);
            let ro = RootOptions {
                n: 20,
                re_min: -1.0,
            };
            let opts = Options {
                hmax,
                bounds: (-1.5, 1.5),
                max_steps: 2000,
                direction: -1.0,
                ..Options::default()
            };
            let b = dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false))
                .expect("branch");
            let labels: Vec<_> = b.specials.iter().map(|s| s.label).collect();
            assert_eq!(labels, ["LP"], "K {k}, hmax {hmax}: {:?}", b.warnings);
        }
    }
}

// Where a very fast state lets rounding change the count of unstable roots, the root with the
// smallest positive real part can be one of a slow group that crosses nothing there: it is no
// Hopf point, since the count of that group alone is the same on both sides.
#[test]
fn a_group_that_crosses_nothing_gives_no_hopf_point() {
    for (law, h) in [
        ("(a-1)*x-y+delay(y,1)", 0.037),
        ("(a-1)*x-y+delay(y,1)", 0.1),
        ("(a-1)*x+(delay(y,1)-y)*2", 0.037),
    ] {
        let src = format!("par a=0.5\nx'=y\ny'={law}\nf'=-1e12*f\ndone\n");
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        let mut m = build_dde(&l.expanded, &l.info, Evaluator::Jit).expect("model builds");
        let setup = EpSetup::new(0, vec![0.5], vec![0.0; 3]);
        let ro = RootOptions {
            n: 20,
            re_min: -1.5,
        };
        let opts = Options {
            h0: h,
            hmax: h,
            bounds: (0.4, 1.6),
            max_steps: 200,
            direction: 1.0,
            ..Options::default()
        };
        let b = dde_continue_equilibrium(&mut m, &setup, &ro, &opts, &AtomicBool::new(false))
            .expect("branch");
        let found: Vec<_> = b.specials.iter().map(|s| (s.label, s.alpha)).collect();
        assert!(
            found.iter().all(|(label, _)| *label != "H"),
            "{law}, h = {h}: {found:?}"
        );
    }
}
