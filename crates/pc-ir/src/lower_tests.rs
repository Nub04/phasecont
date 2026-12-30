use super::*;
use crate::dag::{Fn2, Op};
use crate::error::IrErrorKind as K;
use crate::eval::eval;
use pc_ode::{MapLoader, Severity, SourceMap, load};

fn loaded(src: &str) -> pc_ode::Loaded {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    load(top, &mut map, &mut MapLoader::new())
}

/// Loads `src`, asserts the checker found no error, and lowers it.
fn ir(src: &str) -> IrModel {
    let l = loaded(src);
    let errs: Vec<_> = l
        .diagnostics
        .iter()
        .filter(|d| d.severity == Severity::Error)
        .collect();
    assert!(errs.is_empty(), "check errors: {errs:?}");
    match lower(&l.expanded, &l.info) {
        Ok(m) => m,
        Err(e) => panic!("lower failed: {e:?}"),
    }
}

fn errs(src: &str) -> Vec<IrError> {
    let l = loaded(src);
    match lower(&l.expanded, &l.info) {
        Ok(_) => panic!("expected lowering errors"),
        Err(e) => e,
    }
}

fn kinds(src: &str) -> Vec<K> {
    errs(src).iter().map(|e| e.kind).collect()
}

fn run(m: &IrModel, outs: &[NodeId], x: &[f64], p: &[f64]) -> Vec<f64> {
    let mut out = vec![0.0; outs.len()];
    eval(&m.dag, outs, x, p, &[], &mut out);
    out
}

fn has_op(m: &IrModel, pred: impl Fn(&Op) -> bool) -> bool {
    (0..m.dag.len()).any(|i| pred(m.dag.op(NodeId(i as u32))))
}

#[test]
fn refuses_no_equations() {
    assert_eq!(kinds("par a=1\ndone\n"), vec![K::NoEquations]);
}

#[test]
fn refuses_simulation_only() {
    let k = kinds("x'=-x\nglobal 1 x-1 {x=0}\ndone\n");
    assert_eq!(k, vec![K::SimulationOnly]);
    let src = "x'=-x+ran(1)\ndone\n";
    let e = errs(src);
    assert_eq!(e.len(), 1);
    assert_eq!(e[0].kind, K::SimulationOnly);
    assert_eq!(&src[e[0].span.start()..e[0].span.end()], "ran(1)");
    assert!(e[0].to_string().contains("SimulationOnly"));
}

#[test]
fn refuses_global_event_actions() {
    // `arret` and `out_put` are event actions in XPPAUT. The model must not
    // lower, so no path can run it and ignore the action.
    for action in ["arret=1", "out_put=1"] {
        let src = format!("x'=1\nx(0)=0\nglobal 1 x-0.5 {{{action}}}\ndone\n");
        assert_eq!(kinds(&src), vec![K::SimulationOnly], "{action}");
    }
}

#[test]
fn refuses_delay_with_call_span() {
    let src = "x'=-delay(x,1)\ndone\n";
    let e = errs(src);
    assert_eq!(e.len(), 1);
    assert_eq!(e[0].kind, K::Delay);
    assert_eq!(&src[e[0].span.start()..e[0].span.end()], "delay(x,1)");
}

#[test]
fn refuses_unsupported_statement() {
    let src = "x'=-x\nspecial s=conv(1,5,3,0,x)\ndone\n";
    let e = errs(src);
    assert!(e.iter().all(|e| e.kind == K::Unsupported), "{e:?}");
    assert_eq!(e.len(), 1);
}

#[test]
fn lines_that_add_no_term_are_left_out() {
    let plain = ir("x'=-x\ndone\n");
    let with = ir("x'=-x\nbdry x-1\nbndry x'\noptions saved.opt\nhom_bcs 1\ndone\n");
    assert_eq!(with.f.len(), plain.f.len());
    assert_eq!(with.dag.len(), plain.dag.len());
    assert_eq!(with.param_names, plain.param_names);
}

#[test]
fn refuses_shift_and_del_shft_by_name() {
    for (src, call, msg) in [
        (
            "x'=-x+shift(x,1)\ndone\n",
            "shift(x,1)",
            "`shift` is not supported",
        ),
        (
            "x'=-x+del_shft(x,2,1)\ndone\n",
            "del_shft(x,2,1)",
            "`del_shft` is not supported",
        ),
    ] {
        let e = errs(src);
        assert_eq!(e.len(), 1, "{e:?}");
        assert_eq!(e[0].kind, K::Unsupported);
        assert_eq!(&src[e[0].span.start()..e[0].span.end()], call);
        assert!(e[0].to_string().contains(msg), "{}", e[0]);
    }
}

#[test]
fn refuses_bad_tables() {
    for hdr in ["1 0 1", "3 1 1", "3 2 1", "2000000 0 1", "3 0 1e999"] {
        let src = format!("x'=-x\ntable h % {hdr} t\ndone\n");
        let l = loaded(&src);
        if let Err(e) = lower(&l.expanded, &l.info) {
            assert!(e.iter().all(|e| e.kind == K::BadTable), "{hdr}: {e:?}");
        } else {
            panic!("{hdr} lowered");
        }
    }
    let k = kinds("x'=-x\ntable h % 2.5 0 1 t\ndone\n");
    assert_eq!(k, vec![K::BadTable]);
}

#[test]
fn refuses_too_large() {
    let l = loaded("x'=sin(x)*cos(x)+exp(x)\ndone\n");
    let e = match lower_with_cap(&l.expanded, &l.info, 3) {
        Ok(_) => panic!("expected TooLarge"),
        Err(e) => e,
    };
    assert!(e.iter().any(|e| e.kind == K::TooLarge));
}

#[test]
fn collects_several_errors() {
    let k = kinds("x'=delay(x,1)\ny'=delay(y,2)\ndone\n");
    assert_eq!(k, vec![K::Delay, K::Delay]);
}

#[test]
fn every_statement_kind() {
    let m = ir("par a=2, b=0.5\n\
                number c=3\n\
                !d=a*b\n\
                w=x*c\n\
                f(u,v)=u+v*arg1\n\
                table h % 3 0 2 t^2\n\
                x'=-a*x+w+d+h(1.5)+f(x,y)\n\
                dy/dt=y^3+x^(-2)+y^a\n\
                aux s=x+y\n\
                x(0)=1\n\
                init y=2\n\
                done\n");
    assert_eq!(m.n(), 2);
    assert_eq!(m.n_p(), 2);
    assert_eq!(m.state_names, ["x", "y"]);
    assert_eq!(m.param_names, ["a", "b"]);
    assert_eq!(m.aux_names, ["s"]);
    assert_eq!(m.init, [1.0, 2.0]);
    assert_eq!(m.par_values, [2.0, 0.5]);
    assert_eq!(m.kind, pc_ode::ModelKind::Ode);
    assert!(!m.smooth);
    let v = run(&m, &m.f, &[1.0, 2.0], &[2.0, 0.5, 0.0]);
    // x' = -2 + 3 + 1 + 2.5 + (1 + 2*1); y' = 8 + 1 + 4
    assert_eq!(v, [7.5, 13.0]);
    assert_eq!(run(&m, &m.aux, &[1.0, 2.0], &[2.0, 0.5, 0.0]), [3.0]);
    // The derived parameter follows p at evaluation time: d = 4 * 0.5.
    let v = run(&m, &m.f, &[1.0, 2.0], &[4.0, 0.5, 0.0]);
    assert_eq!(v[0], -4.0 + 3.0 + 2.0 + 2.5 + 3.0);
}

/// XPPAUT binds a declared formal named `argK` by name. In `f(arg2,arg1)=arg1-arg2` the name
/// `arg1` is the second argument, so `f(5,3)` is 3 - 5; positional binding would give 5 - 3.
#[test]
fn a_declared_arg_formal_binds_by_name() {
    let m = ir("f(arg2,arg1)=arg1-arg2\nx'=f(5,3)\ndone\n");
    assert_eq!(run(&m, &m.f, &[0.0], &[0.0]), [-2.0]);
    // The same through parameters, so nothing folds.
    let m = ir("par a=5, b=3\nf(arg2,arg1)=arg1-arg2\nx'=f(a,b)\ndone\n");
    assert_eq!(run(&m, &m.f, &[0.0], &[5.0, 3.0, 0.0]), [-2.0]);
    assert_eq!(run(&m, &m.f, &[0.0], &[1.0, 4.0, 0.0]), [3.0]);
    // `arg1` is the second argument (2 + 3, not 2 + 2).
    let m = ir("par a=2, b=3\nf(u,arg1)=u+arg1\nx'=f(a,b)\ndone\n");
    assert_eq!(run(&m, &m.f, &[0.0], &[2.0, 3.0, 0.0]), [5.0]);
}

#[test]
fn a_declared_arg_formal_beyond_the_arity_binds_by_name() {
    let m = ir("par a=2, b=3\nf(u,arg3)=u*10+arg3\nx'=f(a,b)\ndone\n");
    assert_eq!(run(&m, &m.f, &[0.0], &[2.0, 3.0, 0.0]), [23.0]);
}

#[test]
fn an_undeclared_arg_stays_positional_next_to_a_declared_one() {
    // `arg1` and `arg3` are arguments 1 and 3; `arg2` is the declared first formal.
    let src = "par a=1, b=2, c=3\ng(arg2,v,w)=arg1*100+arg2*10+arg3\nx'=g(a,b,c)\ndone\n";
    let m = ir(src);
    assert_eq!(run(&m, &m.f, &[0.0], &[1.0, 2.0, 3.0, 0.0]), [113.0]);
}

#[test]
fn a_declared_arg_formal_does_not_leak_into_the_caller() {
    // Inside `k`, `arg1` is argument 1 of `k`. The call of `h` binds its own formals, and
    // the frame of `k` is back when it returns: h(2,1) = 1 - 2, then 10 * -1 + arg1 = -10 + 1.
    let src = "h(arg2,arg1)=arg1-arg2\nk(u,v)=h(v,u)*10+arg1\nx'=k(1,2)\ndone\n";
    let m = ir(src);
    assert_eq!(run(&m, &m.f, &[0.0], &[0.0]), [-9.0]);
}

#[test]
fn map_model() {
    let m = ir("par r=3\nx(t+1)=r*x*(1-x)\nx(0)=0.5\ndone\n");
    assert_eq!(m.kind, pc_ode::ModelKind::Map);
    assert_eq!(m.init, [0.5]);
    assert_eq!(run(&m, &m.f, &[0.5], &[3.0, 0.0]), [0.75]);
    assert!(m.smooth);
}

#[test]
fn missing_values_are_zero() {
    let m = ir("par a, b=2\nx'=a*x\ny'=b\ndone\n");
    assert_eq!(m.par_values, [0.0, 2.0]);
    assert_eq!(m.init, [0.0, 0.0]);
}

#[test]
fn time_slot_and_autonomous() {
    let m = ir("par a=1\nx'=a*t*x\ndone\n");
    assert!(!m.autonomous);
    assert_eq!(run(&m, &m.f, &[2.0], &[1.0, 3.0]), [6.0]);
    assert!(has_op(&m, |o| *o == Op::Param(1)));

    let m = ir("par a=1\nx'=-a*x\nw=t\ndone\n");
    assert!(m.autonomous, "unused fixed quantity must not count");

    let m = ir("x'=-x\nw=t+1\naux q=w\ndone\n");
    assert!(!m.autonomous, "aux through a fixed quantity reads t");

    let m = ir("x'=-x\nf(u)=u*t\naux q=f(2)\ndone\n");
    assert!(!m.autonomous);
}

#[test]
fn pi_and_logic() {
    let m = ir("x'=pi*x\ny'=if(x>1)then(2)else(3)\nz'=(x>0)&(x<2)\nq'=not(x)|0\ndone\n");
    let v = run(&m, &m.f, &[0.5, 0.0, 0.0, 0.0], &[0.0]);
    assert_eq!(v[0], std::f64::consts::PI * 0.5);
    assert_eq!(v[1], 3.0);
    assert_eq!(v[2], 1.0);
    assert_eq!(v[3], 0.0);
}

#[test]
fn builtins_map() {
    let m = ir("x'=ln(x)\ny'=log(x)\nz'=flr(x)+mod(x,2)+max(x,1)+atan2(1,x)\ndone\n");
    assert_eq!(m.f[0], m.f[1]);
    let v = run(&m, &m.f, &[2.5, 0.0, 0.0], &[0.0]);
    assert_eq!(v[0], 2.5f64.ln());
    assert_eq!(v[2], 2.0 + 0.5 + 2.5 + 1.0f64.atan2(2.5));
}

#[test]
fn power_selection() {
    let m = ir("par a=2\nx'=x^3\ny'=x**16\nz'=x^17\nu'=x^2.5\nv'=x^a\nq'=x^(-2)\nw'=x^0\ndone\n");
    assert!(has_op(&m, |o| matches!(o, Op::PowI(_, 3))));
    assert!(has_op(&m, |o| matches!(o, Op::PowI(_, 16))));
    assert!(has_op(&m, |o| matches!(o, Op::PowI(_, -2))));
    // x^17, x^2.5 and x^a go through Pow.
    let pows = (0..m.dag.len())
        .filter(|&i| matches!(m.dag.op(NodeId(i as u32)), Op::Call2(Fn2::Pow, _, _)))
        .count();
    assert_eq!(pows, 3);
    let v = run(&m, &m.f, &[2.0; 7], &[2.0, 0.0]);
    assert_eq!(v[0], 8.0);
    assert_eq!(v[1], 65536.0);
    assert_eq!(v[3], crate::math::pow(2.0, 2.5));
    assert_eq!(v[4], 4.0);
    assert_eq!(v[5], 0.25);
    assert_eq!(v[6], 1.0);
}

#[test]
fn tables_in_declaration_order() {
    let m = ir("par a=2\n\
                table h % 3 0 2 t^2\n\
                table g % 3 0 1 a*t\n\
                table k % 3 0 2 h(t)\n\
                x'=h(x)+g(x)+k(x)\n\
                done\n");
    assert_eq!(m.dag.tables.len(), 3);
    assert_eq!(m.dag.tables[0], [3.0, 0.0, 2.0, 0.0, 1.0, 4.0]);
    assert_eq!(m.dag.tables[1], [3.0, 0.0, 1.0, 0.0, 1.0, 2.0]);
    assert_eq!(m.dag.tables[2], m.dag.tables[0]);
    // x = 1.5: h = 2.5, g = 2 * 1.5 = 3 (extrapolated), k = 2.5.
    assert_eq!(run(&m, &m.f, &[1.5], &[2.0, 0.0]), [8.0]);
    assert!(!m.smooth);
}

#[test]
fn table_formula_may_read_states_and_fixed_quantities() {
    let m = ir("w=x*2\ntable h % 3 0 1 t+w\nx'=h(0.5)\nx(0)=4\ndone\n");
    assert_eq!(m.dag.tables[0], [3.0, 0.0, 1.0, 8.0, 8.5, 9.0]);
    assert!(m.autonomous, "t inside a table is the table variable");
}

#[test]
fn array_models_lower() {
    let m = ir("%[1..3]\nx[j]'=-x[j]+[j]\nx[j](0)=[j]\n%\ndone\n");
    assert_eq!(m.n(), 3);
    assert_eq!(m.init, [1.0, 2.0, 3.0]);
    assert_eq!(run(&m, &m.f, &[1.0, 1.0, 1.0], &[0.0]), [0.0, 1.0, 2.0]);
}

/// A constant index `name[n]` lowers to the symbol `name<n>`. The values are
/// the ones XPPAUT 8.2.2 wrote for the `index-fixed-*` probes.
#[test]
fn constant_index_lowers_to_the_numbered_symbol() {
    // index-fixed-read: r = 7 + 3 + 8 + 100 = 118.
    let m = ir("x'=-x\npar a2=3\nf3=7\nk3=100\ng2(u)=u*2\n\
                aux r=f[3]+a[2]+g[2](4)+k[03]\ndone\n");
    assert_eq!(m.state_names, ["x"]);
    assert_eq!(m.param_names, ["a2"]);
    assert_eq!(m.aux_names, ["r"]);
    assert_eq!(run(&m, &m.aux, &[1.0], &[3.0]), [118.0]);

    // index-fixed-decl: the declared names are y1, z2, q2, a2, n2, f3, d2, g2,
    // h2 and v1, v2 (the block).
    let m = ir(
        "y[1]'=1\ndz[2]/dt=2\nq2'=0\ny1(0)=0\nz2(0)=0\ninit q[2]=4\npar a[2]=3\n\
         number n[2]=6\nf[3]=7\n!d[2]=n2+1\ng[2](u)=u*4\ntable h[2] % 3 0 2 t^2\n\
         aux s=f3+a2+g2(1)+y[1]+z[2]\naux w[2]=y1+3\naux e=d2+h2(1)+q[2]+g2(f[3])\n\
         %[1..2]\nv[j]=n[2]*[j]\n%\naux m=v[2]+v1\ndone\n",
    );
    assert_eq!(m.state_names, ["y1", "z2", "q2"]);
    assert_eq!(m.param_names, ["a2"]);
    assert_eq!(m.aux_names, ["s", "w2", "e", "m"]);
    assert_eq!(run(&m, &m.f, &[0.0, 0.0, 4.0], &[3.0]), [1.0, 2.0, 0.0]);
    assert_eq!(
        run(&m, &m.aux, &[0.0, 0.0, 4.0], &[3.0]),
        [14.0, 3.0, 40.0, 18.0]
    );

    // index-fixed-range-line: flux[3] is flux3 = 3*x, so y' = -3 at x = 1.
    let m = ir("flux[1..3]=[j]*x\ny'=-flux[3]\nx'=0\naux r=flux[2]+flux3\ndone\n");
    assert_eq!(m.state_names, ["y", "x"]);
    assert_eq!(run(&m, &m.f, &[0.0, 1.0], &[]), [-3.0, 0.0]);
    assert_eq!(run(&m, &m.aux, &[0.0, 1.0], &[]), [5.0]);
}

/// An aux that repeats a fixed name keeps its own formula; every other
/// reader of the name gets the fixed quantity. The values are the ones
/// XPPAUT 8.2.2 wrote for the `aux-fixed-*` probes at x = 1.
#[test]
fn aux_repeating_a_fixed_name_reads_the_fixed_quantity() {
    // Aux after the fixed quantity, and before it.
    for src in [
        "x'=-x\ny'=f\nf=2*x+1\naux f=7*x\naux g=f\ndone\n",
        "x'=-x\ny'=f\naux f=7*x\nf=2*x+1\naux g=f\ndone\n",
    ] {
        let m = ir(src);
        assert_eq!(m.aux_names, ["f", "g"], "{src:?}");
        // x' = -1, y' = f = 3; aux f = 7, aux g = f = 3.
        assert_eq!(run(&m, &m.f, &[1.0, 0.0], &[]), [-1.0, 3.0], "{src:?}");
        assert_eq!(run(&m, &m.aux, &[1.0, 0.0], &[]), [7.0, 3.0], "{src:?}");
    }
    // The aux formula reads the fixed quantity of the same name.
    for src in [
        "x'=-x\nf=2*x+1\naux f=f+1\ndone\n",
        "x'=-x\naux f=f+1\nf=2*x+1\ndone\n",
    ] {
        let m = ir(src);
        assert_eq!(m.aux_names, ["f"], "{src:?}");
        assert_eq!(run(&m, &m.aux, &[1.0], &[]), [4.0], "{src:?}");
    }
}

fn table_src(decls: &str) -> String {
    format!("x'=-x\n{decls}done\n")
}

fn with_table_limits(src: &str, tables: usize, points: usize) -> Result<IrModel, Vec<IrError>> {
    let l = loaded(src);
    lower_with_table_limits(&l.expanded, &l.info, tables, points)
}

#[test]
fn more_tables_than_the_limit_are_refused() {
    let src = table_src("table a % 3 0 1 t\ntable b % 3 0 1 t\ntable c % 3 0 1 t\n");
    let e = with_table_limits(&src, 2, 1000).err().expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
}

#[test]
fn more_points_than_the_limit_are_refused_through_an_array_range() {
    let src = table_src("table t[1..4] % 10 0 1 t\n");
    let e = with_table_limits(&src, 100, 39).err().expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
}

#[test]
fn a_model_exactly_at_both_table_limits_lowers() {
    let src = table_src("table t[1..4] % 10 0 1 t\n");
    let m = with_table_limits(&src, 4, 40).expect("lowers");
    assert_eq!(
        m.stats,
        LowerStats {
            tables: 4,
            table_points: 40,
            inline_work: 4,
            expanded_work: 4,
            table_evals: 40
        }
    );
    assert_eq!(m.dag.tables.len(), 4);
}

#[test]
fn the_table_limit_message_names_the_figures_and_the_limits() {
    let src = table_src("table t[1..7] % 1000 0 1 t\n");
    let e = with_table_limits(&src, 5, 6000).err().expect("refused");
    let text = e[0].to_string();
    assert!(
        text.contains("7 tables with 7000 points in all; the limits are 5 tables and 6000 points"),
        "{text}"
    );
}

#[test]
fn an_oversized_model_builds_no_table_data() {
    // The formula is an error, so a table that was built would add a second error.
    let src = table_src("table a % 3 0 1 t\ntable b % 3 0 1 nosuch(t)\n");
    let e = with_table_limits(&src, 1, 1000).err().expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
}

#[test]
fn a_bad_header_keeps_its_own_error_under_the_limits() {
    let src = table_src("table a % 1 0 1 t\n");
    let e = with_table_limits(&src, 1, 1000).err().expect("refused");
    assert_eq!(e[0].kind, K::BadTable);
}

#[test]
fn a_model_without_tables_has_empty_stats_and_the_public_limits_are_set() {
    let m = ir("x'=-x\ndone\n");
    assert_eq!(m.stats, LowerStats::default());
    assert_eq!((MAX_TABLES, MAX_TABLE_POINTS), (10_000, 4_000_000));
    let m = ir("x'=-x\ntable a % 5 0 1 t\ntable b % 7 0 1 t\ndone\n");
    assert_eq!(
        m.stats,
        LowerStats {
            tables: 2,
            table_points: 12,
            inline_work: 2,
            expanded_work: 2,
            table_evals: 12
        }
    );
}

fn collect_ode(dir: &std::path::Path, out: &mut Vec<std::path::PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut entries: Vec<_> = rd.flatten().map(|e| e.path()).collect();
    entries.sort();
    for p in entries {
        let name = p.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if p.is_dir() {
            if !matches!(name, "target" | ".claude" | ".git" | "node_modules") {
                collect_ode(&p, out);
            }
        } else if p.extension().and_then(|e| e.to_str()) == Some("ode") {
            out.push(p);
        }
    }
}

/// Every `.ode` file under the source folders that lowers today is within a tenth of
/// each table limit.
#[test]
fn the_table_limits_are_ten_times_the_corpus_maximum() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut files = Vec::new();
    for d in ["crates", "books", "references", "tests"] {
        collect_ode(&root.join(d), &mut files);
    }
    let (mut max_tables, mut max_points, mut max_work, mut lowered, mut max_evals) =
        (0, 0, 0, 0, 0);
    for f in &files {
        let Ok(bytes) = std::fs::read(f) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes).into_owned();
        let l = loaded(&text);
        if l.diagnostics.iter().any(|d| d.severity == Severity::Error) {
            continue;
        }
        let m = match lower(&l.expanded, &l.info) {
            Ok(m) => m,
            Err(e) if e.iter().any(|e| e.kind == K::Delay) => {
                match lower_dde(&l.expanded, &l.info) {
                    Ok(m) => m,
                    Err(_) => continue,
                }
            }
            Err(_) => continue,
        };
        lowered += 1;
        max_tables = max_tables.max(m.stats.tables);
        max_points = max_points.max(m.stats.table_points);
        max_work = max_work.max(m.stats.inline_work);
        max_evals = max_evals.max(m.stats.table_evals);
    }
    eprintln!(
        "corpus: {} files, {lowered} lowered, max tables {max_tables}, max table points {max_points}, max inline work {max_work}, max table evals {max_evals}",
        files.len()
    );
    assert!(lowered > 100, "the corpus walk found {lowered} models");
    assert!(MAX_TABLES >= 10 * max_tables);
    assert!(MAX_TABLE_POINTS >= 10 * max_points);
    assert!(MAX_INLINE_WORK >= 10 * max_work);
    assert!(MAX_TABLE_EVALS >= 10 * max_evals);
}

/// `f0(u)=u+1` and `fk(u)=f(k-1)(u)+f(k-1)(u)` up to level `levels`: 2^k calls of `f0`.
fn doubling_chain(levels: usize) -> String {
    let mut s = String::from("f0(u)=u+1\n");
    for k in 1..=levels {
        s.push_str(&format!("f{k}(u)=f{}(u)+f{}(u)\n", k - 1, k - 1));
    }
    s
}

fn with_work_limit(src: &str, work: usize) -> Result<IrModel, Vec<IrError>> {
    let l = loaded(src);
    lower_with_work_limit(&l.expanded, &l.info, MAX_NODES, work)
}

fn lowers_with_work(src: &str, work: usize) -> IrModel {
    match with_work_limit(src, work) {
        Ok(m) => m,
        Err(e) => panic!("refused: {e:?}"),
    }
}

fn refused_for_work(src: &str, work: usize) -> Vec<IrError> {
    let Err(e) = with_work_limit(src, work) else {
        panic!("lowered under a work limit of {work}");
    };
    e
}

#[test]
fn a_doubling_chain_over_the_work_limit_is_refused_with_the_limit_named() {
    // Distinct arguments: the call memo cannot reuse an expansion, so the work is real.
    let src = format!("{}x'=-f16(x)\ndone\n", distinct_arg_chain(16));
    let e = refused_for_work(&src, 10_000);
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
    let text = e[0].to_string();
    assert!(
        text.contains("steps of inlining work") && text.contains("10000"),
        "{text}"
    );
}

#[test]
fn work_not_calls_is_what_the_budget_counts() {
    // Five levels make 31 calls of the one big function's wrapper chain, far fewer than any
    // call limit, but each call walks a body of 200 terms.
    let body: Vec<String> = (0..200).map(|k| format!("{}*u", k + 1)).collect();
    let mut src = format!("g(u)={}\n", body.join("+"));
    src.push_str("h1(u)=g(u)+g(u+1)\n");
    for k in 2..=5 {
        src.push_str(&format!("h{k}(u)=h{}(u+1)+h{}(u*2)\n", k - 1, k - 1));
    }
    src.push_str("x'=-h5(x)\ndone\n");
    let m = lowers_with_work(&src, usize::MAX);
    assert!(m.stats.inline_work > 6000, "{}", m.stats.inline_work);
    let e = refused_for_work(&src, 3000);
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
}

#[test]
fn the_work_budget_is_shared_by_the_tables() {
    let one = "x'=-x\ntable a % 3 0 1 f6(t)\ndone\n";
    let many = "x'=-x\ntable a % 3 0 1 f6(t)\ntable b % 3 0 1 f6(t+1)\ntable c % 3 0 1 f6(t+2)\ntable d % 3 0 1 f6(t+3)\ndone\n";
    let chain = distinct_arg_chain(6);
    let w1 = lowers_with_work(&format!("{chain}{one}"), usize::MAX)
        .stats
        .inline_work;
    assert!(w1 > 100, "{w1}");
    // The limit lets one table through and not four, so a fresh budget per table would not
    // refuse the four.
    let limit = 2 * w1;
    assert!(with_work_limit(&format!("{chain}{one}"), limit).is_ok());
    let e = refused_for_work(&format!("{chain}{many}"), limit);
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
}

/// `n` fixed leaves `a0..` summed pairwise up to the one fixed quantity `root`.
fn fixed_tree(n: usize) -> String {
    let mut s = String::new();
    for i in 0..n {
        s.push_str(&format!("a0_{i}=sin(t+{i})\n"));
    }
    let (mut level, mut w) = (0, n);
    while w > 1 {
        for j in 0..w / 2 {
            s.push_str(&format!(
                "a{}_{j}=a{level}_{}+a{level}_{}\n",
                level + 1,
                2 * j,
                2 * j + 1
            ));
        }
        level += 1;
        w /= 2;
    }
    s.push_str(&format!("root=a{level}_0\n"));
    s
}

fn with_all_limits(
    src: &str,
    tables: usize,
    points: usize,
    work: usize,
) -> Result<IrModel, Vec<IrError>> {
    let l = loaded(src);
    lower_with_limits(&l.expanded, &l.info, tables, points, work)
}

#[test]
fn many_tables_that_reach_a_wide_fixed_tree_are_refused_by_the_work_budget() {
    let tree = fixed_tree(64);
    let one = format!("{tree}x'=-x\ntable a % 3 0 1 root\ndone\n");
    let w1 = with_all_limits(&one, 1000, 1_000_000, usize::MAX)
        .expect("one table lowers")
        .stats
        .inline_work;
    assert!(w1 > 400, "{w1}");
    let decls: String = (0..20)
        .map(|i| format!("table b{i} % 3 0 1 root\n"))
        .collect();
    let many = format!("{tree}x'=-x\n{decls}done\n");
    let limit = 3 * w1;
    let e = with_all_limits(&many, 1000, 1_000_000, limit)
        .err()
        .expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
    let text = e[0].to_string();
    assert!(
        text.contains("steps of inlining work") && text.contains(&limit.to_string()),
        "{text}"
    );
}

#[test]
fn more_than_64_cheap_tables_lower_when_the_limits_allow() {
    let src = table_src("table t[1..200] % 61 200 320 486.1*exp(-24592/(8.314*t))\n");
    // The public limits: 200 tables of 61 points are over today's count cap.
    let m = ir(&src);
    assert_eq!(m.stats.tables, 200);
    assert_eq!(m.dag.tables.len(), 200);
    assert!(m.stats.inline_work > 0);
}

#[test]
fn a_model_under_the_work_budget_lowers_unchanged() {
    let src = format!("{}x'=-f5(x)\naux a=f3(x)\ndone\n", doubling_chain(5));
    let wide = lowers_with_work(&src, usize::MAX);
    let w = wide.stats.inline_work;
    assert!(w > 0);
    let exact = lowers_with_work(&src, w);
    assert_eq!(exact.stats.inline_work, w);
    assert_eq!(exact.dag.len(), wide.dag.len());
    assert_eq!(exact.f, wide.f);
    assert_eq!(exact.aux, wide.aux);
    // One step less is over the limit.
    refused_for_work(&src, w - 1);
    // Without a user function nothing is counted.
    assert_eq!(ir("x'=-x\ndone\n").stats.inline_work, 0);
}

#[test]
fn lowering_stops_early_once_the_dag_is_over_its_node_cap() {
    let src = format!("{}x'=-f16(x)\ndone\n", distinct_arg_chain(16));
    let l = loaded(&src);
    let full = lower_with_work_limit(&l.expanded, &l.info, MAX_NODES, usize::MAX)
        .unwrap()
        .stats
        .inline_work;
    assert!(full > 100_000, "{full}");
    let Err(e) = lower_with_work_limit(&l.expanded, &l.info, 3, usize::MAX) else {
        panic!("lowered under a cap of 3 nodes");
    };
    assert!(
        e.iter().any(|e| e.to_string().contains("more nodes")),
        "{e:?}"
    );
    let seen = LAST_WORK.with(Cell::get);
    assert!(seen < 100, "walked {seen} of {full} steps after the cap");
}

fn copies_after_lowering(src: &str) -> usize {
    let _ = ir(src);
    TABLE_COPIES.with(Cell::get)
}

#[test]
fn chained_tables_copy_no_table_values() {
    let src = "x'=-x\ntable a % 5 0 1 t\ntable b % 5 0 1 a(t)+1\ntable c % 5 0 1 b(t)*2\ndone\n";
    assert_eq!(copies_after_lowering(src), 0);
}

/// Lowers with the old copy path or the move path and returns what must match.
fn lower_both_ways(src: &str, clone: bool) -> String {
    CLONE_TABLES.with(|c| c.set(clone));
    let l = loaded(src);
    let out = match lower(&l.expanded, &l.info) {
        Ok(m) => {
            let tables: Vec<Vec<u64>> = m
                .dag
                .tables
                .iter()
                .map(|t| t.iter().map(|v| v.to_bits()).collect())
                .collect();
            let ops: Vec<String> = (0..m.dag.len())
                .map(|i| format!("{:?}", m.dag.op(NodeId(i as u32))))
                .collect();
            format!(
                "ok tables {tables:?} nodes {} ops {ops:?} f {:?} aux {:?}",
                m.dag.len(),
                m.f,
                m.aux
            )
        }
        Err(e) => format!(
            "err {:?}",
            e.iter()
                .map(|e| (e.kind, e.span, e.message.clone()))
                .collect::<Vec<_>>()
        ),
    };
    CLONE_TABLES.with(|c| c.set(false));
    out
}

#[test]
fn moving_tables_matches_copying_them() {
    let mut srcs: Vec<String> = vec![
        "x'=-x\ntable a % 5 0 1 t\ntable b % 5 0 1 a(t)+1\ntable c % 5 0 1 b(t)*2\ndone\n".into(),
        "x'=-x\ntable a % 5 0 1 t\ntable b % 5 0 1 nosuch(a(t))\ntable c % 5 0 1 a(t)+2\ndone\n"
            .into(),
        "x'=-x\ntable a % 5 0 1 t\ntable b % 1 0 1 t\ntable c % 5 0 1 a(t)*3\ndone\n".into(),
        "x'=-x\ntable a % 5 0 1 t\ntable b % 5 0 1 c(t)\ntable c % 5 0 1 a(t)\ndone\n".into(),
        "x'=h(x)\ntable h[1..4] % 9 0 1 t^2\ndone\n".into(),
    ];
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut files = Vec::new();
    for d in ["crates", "books", "references", "tests"] {
        collect_ode(&root.join(d), &mut files);
    }
    for f in &files {
        let Ok(bytes) = std::fs::read(f) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes).into_owned();
        if text.lines().any(|l| l.trim_start().starts_with("table ")) {
            srcs.push(text);
        }
    }
    let mut lowered = 0;
    for src in &srcs {
        let old = lower_both_ways(src, true);
        let new = lower_both_ways(src, false);
        assert_eq!(old, new, "move and copy differ for\n{src}");
        lowered += usize::from(old.starts_with("ok"));
    }
    eprintln!("exactness: {} models, {lowered} lowered", srcs.len());
    assert!(lowered >= 5);
}

fn time_lowering(label: &str, src: &str, tables: usize, points: usize) {
    let l = loaded(src);
    for clone in [true, false] {
        CLONE_TABLES.with(|c| c.set(clone));
        let t0 = std::time::Instant::now();
        let r = lower_with_table_limits(&l.expanded, &l.info, tables, points);
        let dt = t0.elapsed().as_secs_f64();
        let copied = TABLE_COPIES.with(Cell::get);
        eprintln!(
            "{label}: {} path {dt:.3} s, ok {}, values copied {copied}",
            if clone { "clone" } else { "move " },
            r.is_ok()
        );
    }
    CLONE_TABLES.with(|c| c.set(false));
}

#[test]
#[ignore]
fn time_table_copy_paths() {
    let big = "x'=-x\ntable t[1..64] % 62500 0 1 x\ndone\n".to_string();
    time_lowering("64 tables x 62500 points", &big, 64, 4_000_000);
    for k in [1000, 2000, 4000, 8000] {
        let s = format!("x'=-x\ntable t[1..{k}] % 2 0 1 x\ndone\n");
        time_lowering(&format!("{k} tables x 2 points"), &s, k, 10_000_000);
    }
    let s = "x'=-x\ntable t[1..2000] % 1000 0 1 x\ndone\n".to_string();
    time_lowering("2000 tables x 1000 points", &s, 2000, 10_000_000);
}

#[test]
fn table_node_evaluations_over_the_limit_are_refused() {
    // 64 leaves, about 130 live nodes, 1000 points: about 130000 evaluations.
    let src = table_src(&format!("{}table big % 1000 0 1 root\n", fixed_tree(64)));
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, 1_000_000).expect("lowers");
    assert!(m.stats.table_evals > 100_000, "{}", m.stats.table_evals);
    let e = lower_with_evals_limit(&l.expanded, &l.info, 100_000)
        .err()
        .expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge);
    assert!(e[0].message.contains("evaluations"), "{e:?}");
}

#[test]
fn table_evaluation_budget_is_shared_by_all_tables() {
    // One table fits under 1.5 times its own count; two together do not.
    let one = table_src(&format!("{}table a % 1000 0 1 root\n", fixed_tree(64)));
    let two = table_src(&format!(
        "{}table a % 1000 0 1 root\ntable b % 1000 0 1 root\n",
        fixed_tree(64)
    ));
    let l1 = loaded(&one);
    let n1 = lower_with_evals_limit(&l1.expanded, &l1.info, usize::MAX)
        .expect("lowers")
        .stats
        .table_evals;
    let limit = n1 + n1 / 2;
    lower_with_evals_limit(&l1.expanded, &l1.info, limit).expect("one table lowers");
    let l2 = loaded(&two);
    let e = lower_with_evals_limit(&l2.expanded, &l2.info, limit)
        .err()
        .expect("two tables together are refused");
    assert_eq!(e[0].kind, K::TooLarge, "{e:?}");
    assert!(e[0].message.contains("evaluations"), "{e:?}");
}

#[test]
fn tables_past_the_evaluation_limit_give_one_error() {
    // The second of five tables goes over; the three after it are skipped without an error
    // of their own (a refused model gave one error per table, 9543 in one case).
    let five = table_src(&format!(
        "{}table a % 1000 0 1 root\ntable b % 1000 0 1 root\ntable c % 1000 0 1 root\n\
         table d % 1000 0 1 root\ntable e % 1000 0 1 root\n",
        fixed_tree(64)
    ));
    let one = table_src(&format!("{}table a % 1000 0 1 root\n", fixed_tree(64)));
    let l1 = loaded(&one);
    let n1 = lower_with_evals_limit(&l1.expanded, &l1.info, usize::MAX)
        .expect("lowers")
        .stats
        .table_evals;
    let l5 = loaded(&five);
    let e = lower_with_evals_limit(&l5.expanded, &l5.info, n1 + n1 / 2)
        .err()
        .expect("refused");
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].kind, K::TooLarge, "{e:?}");
    assert!(e[0].message.ends_with("stopped at table 1"), "{e:?}");
    let line_of_b = five.lines().position(|l| l.starts_with("table b")).unwrap();
    let start = e[0].span.start();
    assert_eq!(five[..start].matches('\n').count(), line_of_b, "{e:?}");
}

#[test]
fn bessel_order_counts_in_the_table_evaluation_budget() {
    // `libm::jn` and `yn` take time proportional to the order, so a table of 1000 points
    // of an order 9999 call must cost far more than 4000 evaluations.
    for f in ["besselj", "bessely"] {
        let src = table_src(&format!("table a % 1000 1 20 {f}(9999,t)\n"));
        let l = loaded(&src);
        let e = lower_with_evals_limit(&l.expanded, &l.info, 10_000_000)
            .err()
            .unwrap_or_else(|| panic!("{f} of order 9999 accepted"));
        assert_eq!(e[0].kind, K::TooLarge, "{e:?}");
        assert!(e[0].message.contains("table 0"), "{e:?}");
    }
    // An order that reads t is weighted at the largest order. (An order held in a
    // parameter weighs by its value: see `bessel_order_fixed_for_the_table_is_weighed_by_its_value`.)
    let src = table_src("table a % 1000 1 20 besselj(t,t)\n");
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX).expect("lowers");
    assert!(m.stats.table_evals > 1000 * 100, "{}", m.stats.table_evals);
    // A low order stays cheap.
    let src = table_src("table a % 1000 1 20 besselj(2,t)\n");
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, 100_000).expect("low order lowers");
    assert!(m.stats.table_evals < 100_000, "{}", m.stats.table_evals);
}

#[test]
fn bessel_order_fixed_for_the_table_is_weighed_by_its_value() {
    // (i) Only `t` changes from point to point, so an order held in a parameter at its
    // declared value 0 is cheap: 40001 x 20000 evaluations would be a false refusal.
    let src = table_src("par n=0\ntable b % 20000 0 50 besselj(n,t)\n");
    let l = loaded(&src);
    let m = lower(&l.expanded, &l.info).expect("a parameter order of 0 lowers");
    assert!(m.stats.table_evals < 20000 * 100, "{}", m.stats.table_evals);
    // (ii) A fixed order of 9999 is still refused by the evaluation budget.
    let src = table_src("par n=9999\ntable b % 1000000 1 20 besselj(n,t)\n");
    let l = loaded(&src);
    let e = lower(&l.expanded, &l.info)
        .err()
        .expect("order 9999 over 1000000 points is refused");
    assert_eq!(e[0].kind, K::TooLarge, "{e:?}");
    assert!(e[0].message.contains("evaluations"), "{e:?}");
    // (iii) An order that depends on t keeps the worst-case weight.
    for f in ["besselj", "bessely"] {
        let src = table_src(&format!("table c % 1000 0 1 {f}(t*100,t)\n"));
        let l = loaded(&src);
        let m = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX).expect("lowers");
        assert!(
            m.stats.table_evals >= 1000 * 40_001,
            "{f}: {}",
            m.stats.table_evals
        );
    }
    // An order that reads a table of t is also worst case.
    let src = table_src("table g % 100 0 1 t\ntable c % 1000 0 1 besselj(g(t)*100,t)\n");
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX).expect("lowers");
    assert!(
        m.stats.table_evals >= 1000 * 40_001,
        "{}",
        m.stats.table_evals
    );
    // (iv) An order built from a parameter and a constant weighs 1 + 4 * 3 = 13.
    let src = table_src("par n=2\ntable a % 1000 1 20 besselj(n+1,t)\n");
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX).expect("lowers");
    // Live nodes: the constant 1, the parameter, their sum, t and the call.
    assert_eq!(
        m.stats.table_evals,
        1000 * (4 + 13),
        "{}",
        m.stats.table_evals
    );
    // A non-finite fixed order takes the cap.
    let src = table_src("par n=1e300\ntable a % 1000 1 20 besselj(n,t)\n");
    let l = loaded(&src);
    let m = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX).expect("lowers");
    assert!(
        m.stats.table_evals >= 1000 * 40_001,
        "{}",
        m.stats.table_evals
    );
}

/// A balanced sum of `n` calls `besselj(n0 + 0.00001*c, t)` with distinct fixed orders.
fn distinct_orders(lo: usize, hi: usize) -> String {
    if hi - lo == 1 {
        return format!("besselj(n0+0.00001*{},t)", lo + 1);
    }
    let mid = (lo + hi) / 2;
    format!(
        "({}+{})",
        distinct_orders(lo, mid),
        distinct_orders(mid, hi)
    )
}

#[test]
fn many_distinct_fixed_orders_cost_one_pass_over_the_dag() {
    // Deciding the weight of each fixed order must not evaluate the whole scratch DAG once
    // per order node, which allocates and scans a DAG-sized buffer each time. Count the
    // scratch size over the `eval_eager` calls made while lowering: at most a few DAG
    // sizes in all, not calls x DAG size (about 16 million for 2000 calls before the fix).
    let k = 2000;
    let src = table_src(&format!(
        "par n0=0\ntable b % 2 0 1 {}\n",
        distinct_orders(0, k)
    ));
    let l = loaded(&src);
    crate::eval::EAGER_SCAN.with(|c| c.set(0));
    let m = lower(&l.expanded, &l.info).expect("lowers");
    let ops = crate::eval::EAGER_SCAN.with(|c| c.get());
    assert!(m.stats.table_evals > 0);
    assert!(
        ops < 40 * k as u64,
        "{ops} scratch slots for {k} distinct orders"
    );
}

#[test]
fn table_evaluation_limit_is_inclusive() {
    let src = table_src(&format!("{}table a % 1000 0 1 root\n", fixed_tree(8)));
    let l = loaded(&src);
    let n = lower_with_evals_limit(&l.expanded, &l.info, usize::MAX)
        .expect("lowers")
        .stats
        .table_evals;
    lower_with_evals_limit(&l.expanded, &l.info, n).expect("exactly at the limit lowers");
    lower_with_evals_limit(&l.expanded, &l.info, n - 1)
        .err()
        .expect("one over is refused");
}

// ---- call reuse (SPEC 8aj) ----

/// Lowers `src` with the public limits, with the call memo on or off, and returns what must
/// match: node ops, tables (bits), units with their bodies, argument lists, `f`, `aux`,
/// errors, the autonomous flag and the delays. A model with `delay` goes through
/// `lower_dde`.
fn memo_fingerprint(src: &str, memo_off: bool) -> String {
    CALL_MEMO_OFF.with(|c| c.set(memo_off));
    let l = loaded(src);
    let r = match lower(&l.expanded, &l.info) {
        Err(e) if e.iter().any(|e| e.kind == K::Delay) => lower_dde(&l.expanded, &l.info),
        r => r,
    };
    CALL_MEMO_OFF.with(|c| c.set(false));
    match r {
        Ok(m) => {
            if memo_off {
                assert_eq!(m.stats.expanded_work, m.stats.inline_work, "{src}");
            }
            let tables: Vec<Vec<u64>> = m
                .dag
                .tables
                .iter()
                .map(|t| t.iter().map(|v| v.to_bits()).collect())
                .collect();
            let ops: Vec<String> = (0..m.dag.len())
                .map(|i| format!("{:?}", m.dag.op(NodeId(i as u32))))
                .collect();
            let lists: Vec<String> = ops
                .iter()
                .enumerate()
                .filter_map(|(i, _)| match m.dag.op(NodeId(i as u32)) {
                    Op::Call(_, l) => Some(format!("{:?}", m.dag.args(*l))),
                    _ => None,
                })
                .collect();
            format!(
                "ok nodes {} ops {ops:?} tables {tables:?} units {:?} lists {lists:?} f {:?} aux {:?} auto {} delays {:?} params {:?} expanded {} evals {}",
                m.dag.len(),
                m.dag.units(),
                m.f,
                m.aux,
                m.autonomous,
                m.delays,
                m.param_names,
                m.stats.expanded_work,
                m.stats.table_evals,
            )
        }
        Err(e) => format!(
            "err {:?}",
            e.iter()
                .map(|e| (e.kind, e.span, e.message.clone()))
                .collect::<Vec<_>>()
        ),
    }
}

/// The memo-on fingerprint with the call memo capped at `cap` expansions.
fn memo_fingerprint_capped(src: &str, cap: usize) -> String {
    CALL_MEMO_CAP.with(|c| c.set(cap));
    let r = memo_fingerprint(src, false);
    CALL_MEMO_CAP.with(|c| c.set(usize::MAX));
    r
}

/// The memo-off and memo-on fingerprints must be equal. Returns the hits of the memo-on run.
fn assert_memo_equal(src: &str) -> usize {
    let off = memo_fingerprint(src, true);
    let on = memo_fingerprint(src, false);
    let hits = CALL_MEMO_HITS.with(Cell::get);
    assert_eq!(off, on, "memo on and off differ for\n{src}");
    hits
}

/// The ring of 225 cells of the false-positive study (`inline-ring225-over.ode`): a 6-level
/// ladder where each level calls the one below several times with the same argument.
fn ladder_ring(cells: usize, levels: usize) -> String {
    let mut s = String::from("par drive=1.4, coup=0.35, kdec=1.0, kon=0.9\n");
    s.push_str("a0(u)=kon*u/(1+u)\nb0(u)=1/(1+u)\n");
    for d in 1..=levels {
        let p = d - 1;
        s.push_str(&format!("s{d}(u)=1+a{p}(u)+b{p}(u)\n"));
        s.push_str(&format!("a{d}(u)=a{p}(u)/s{d}(u)+0.1*b{p}(u)\n"));
        s.push_str(&format!("b{d}(u)=b{p}(u)/s{d}(u)\n"));
    }
    s.push_str(&format!(
        "x[2..{cells}]'=-kdec*x[j]+drive*a{levels}(x[j]+coup*x[j-1])\n"
    ));
    s.push_str(&format!("x1'=-kdec*x1+drive*a{levels}(x1+coup*x{cells})\n"));
    s.push_str(&format!("init x[1..{cells}]=0.2\ndone\n"));
    s
}

/// `f0(u)=u+1`, `fk(u)=f(k-1)(u)+f(k-1)(u)`: the same argument at every call.
fn same_arg_chain(levels: usize) -> String {
    doubling_chain(levels)
}

/// `fk(u)=f(k-1)(u+1)+f(k-1)(u*2)`: two different arguments at every call.
fn distinct_arg_chain(levels: usize) -> String {
    let mut s = String::from("f0(u)=u+1\n");
    for k in 1..=levels {
        s.push_str(&format!("f{k}(u)=f{}(u+1)+f{}(u*2)\n", k - 1, k - 1));
    }
    s
}

fn lowers_public(src: &str) -> Result<IrModel, Vec<IrError>> {
    let l = loaded(src);
    lower(&l.expanded, &l.info)
}

#[test]
fn the_ring_of_225_ladder_cells_lowers_under_the_public_limits() {
    let src = ladder_ring(225, 6);
    let t0 = std::time::Instant::now();
    let r = lowers_public(&src);
    let dt = t0.elapsed();
    let m = r.unwrap_or_else(|e| panic!("refused: {e:?}"));
    eprintln!(
        "ring225: {} nodes, work {}, {dt:?}",
        m.dag.len(),
        m.stats.inline_work
    );
    assert!(m.stats.inline_work < MAX_INLINE_WORK);
}

#[test]
fn a_same_argument_doubling_chain_of_30_levels_lowers_in_well_under_a_second() {
    let src = format!("{}x'=-f30(x)\ndone\n", same_arg_chain(30));
    // The smallest time of up to three lowerings, so that one stall of the machine does not
    // count.
    let mut dt = std::time::Duration::MAX;
    for _ in 0..3 {
        let t0 = std::time::Instant::now();
        let r = lowers_public(&src);
        dt = dt.min(t0.elapsed());
        assert!(r.is_ok(), "{:?}", r.err());
        if dt.as_millis() < 500 {
            break;
        }
    }
    assert!(dt.as_millis() < 500, "{dt:?}");
}

#[test]
fn the_call_memo_answers_repeated_calls_and_changes_nothing() {
    let hits = assert_memo_equal(&format!("{}x'=-f12(x)\ndone\n", same_arg_chain(12)));
    assert!(hits > 0, "no call was answered from the memo");
    // The expanded work is what the lowering would have done without reuse (SPEC 8aj-1).
    let src = format!("{}x'=-f12(x)\ndone\n", same_arg_chain(12));
    let on = lowers_public(&src).unwrap().stats;
    CALL_MEMO_OFF.with(|c| c.set(true));
    let off = lowers_public(&src).unwrap().stats;
    CALL_MEMO_OFF.with(|c| c.set(false));
    assert!(on.inline_work < off.inline_work / 100, "{on:?} {off:?}");
    assert_eq!(on.expanded_work, off.inline_work);
    assert_eq!(off.expanded_work, off.inline_work);
    let hits = assert_memo_equal(&ladder_ring(6, 6));
    assert!(hits > 0);
    // With the switch on nothing is reused.
    CALL_MEMO_OFF.with(|c| c.set(true));
    let _ = lowers_public(&ladder_ring(6, 3));
    assert_eq!(CALL_MEMO_HITS.with(Cell::get), 0);
    CALL_MEMO_OFF.with(|c| c.set(false));
}

#[test]
fn a_full_call_memo_expands_the_rest_and_changes_nothing() {
    // g(x) and g(y) are each called twice. With room for one expansion only g(x) is kept,
    // so only its second call is answered from the memo.
    let src = "g(u)=u*u+sin(u)\nx'=-x+g(x)+g(x)\ny'=-y+g(y)+g(y)\ndone\n";
    let off = memo_fingerprint(src, true);
    for (cap, hits) in [(0, 0), (1, 1), (2, 2), (usize::MAX, 2)] {
        assert_eq!(memo_fingerprint_capped(src, cap), off, "cap {cap}");
        assert_eq!(CALL_MEMO_HITS.with(Cell::get), hits, "cap {cap}");
    }
    let ladder = ladder_ring(6, 4);
    let off = memo_fingerprint(&ladder, true);
    for cap in [0, 1, 3, 10] {
        assert_eq!(memo_fingerprint_capped(&ladder, cap), off, "cap {cap}");
    }
}

/// Documents a known consequence of the call memo (SPEC 8aj-1, accepted, not owner-confirmed):
/// a chain of 40 levels that call the level below twice with the same argument lowers to a
/// small DAG, while its expanded tree has 2^40 leaves. Evaluators that walk the tree
/// (`Fallback`, `--fallback`, `check-derivs`) cost the tree size and refuse the model through
/// `check_interpretable`; the JIT and the C emitter cost the DAG.
#[test]
fn the_call_memo_admits_a_chain_whose_tree_is_exponential() {
    let ir = lowers_public(&format!("{}x'=-x+f40(x)\ndone\n", same_arg_chain(40))).unwrap();
    assert!(ir.dag.len() < 1000, "{} nodes", ir.dag.len());
    assert!(ir.stats.expanded_work > MAX_INLINE_WORK, "{:?}", ir.stats);
    assert!(ir.check_interpretable().unwrap_err().contains("JIT"));
}

#[test]
fn memo_on_equals_memo_off_for_synthetic_models() {
    let deep_chain = |n: usize| {
        let mut s = String::from("h0(u)=u+1\n");
        for k in 1..=n {
            s.push_str(&format!("h{k}(u)=h{}(u)+1\n", k - 1));
        }
        s
    };
    // A hit in a context where it would fit and one where the depth guard must refuse it.
    let depth_hit = format!(
        "{}r0(u)=h300(x)\n{}x'=h300(x)\naux a=r250(x)\ndone\n",
        deep_chain(300),
        (1..=250)
            .map(|j| format!("r{j}(u)=r{}(u)+1\n", j - 1))
            .collect::<String>()
    );
    let depth_ok = format!(
        "{}x'=h300(x)\naux a=h300(x)+h299(x)\ndone\n",
        deep_chain(300)
    );
    let frames = {
        // 1005 nested user frames: the frame guard fires at 1000.
        let mut s = deep_chain(1005);
        s.push_str("x'=h1005(x)\naux a=h400(x)\ndone\n");
        s
    };
    let srcs: Vec<String> = vec![
        // ladders, same and distinct arguments
        ladder_ring(5, 4),
        format!("{}x'=-f10(x)\naux a=f10(x+1)\ndone\n", same_arg_chain(10)),
        format!("{}x'=-f8(x)\ndone\n", distinct_arg_chain(8)),
        // argK names, declared formals named argK
        "g(u,v)=arg1*arg2+u\nk(u)=g(u,u)+g(u,u)+g(u,2)\nx'=k(x)+k(x)\ndone\n".into(),
        "g(arg2,arg1)=arg1-arg2\nx'=g(x,1)+g(x,1)+g(1,x)\ndone\n".into(),
        // t in bodies
        "w(u)=u*sin(t)\nx'=w(x)+w(x)\ny'=w(y)+w(x)\ndone\n".into(),
        // fixed quantities and derived parameters read in bodies
        "par a=2\nfixed c=a*3\nd=c+1\nw(u)=u*c+d\nx'=w(x)+w(x)+w(1)+w(1)\naux q=w(x)\ndone\n".into(),
        // table formulas that call functions, and function bodies that read tables
        "par p=1\nw(u)=u*u+p\ntable tb % 20 0 2 w(t)+w(t)\nv(u)=tb(u)+tb(u)\nx'=v(x)+v(x)+v(0.5)\ndone\n"
            .into(),
        "w(u)=u*u\nv(u)=w(u)+w(u)\ntable a % 9 0 1 v(t)\ntable b % 9 0 1 a(t)+v(t)\nx'=a(x)+b(x)\ndone\n"
            .into(),
        // recursive functions next to plain ones
        "fa(n,u)=if(n<=0)then(u)else(fa(n-1,u)+1)\nw(u)=u+u\nv(u)=w(u)+fa(3,u)+fa(3,u)\nx'=v(x)+v(x)\ndone\n"
            .into(),
        // bodies with an error: unknown name, wrong arity
        "w(u)=u+nosuch\nx'=w(x)+w(x)\ndone\n".into(),
        "w(u,v)=u+v\nx'=w(x)+w(x,1)+w(x,1)\ndone\n".into(),
        "w(u)=u+1\nx'=w(x,2)+w(x)+w(x)\ndone\n".into(),
        // a delay inside a function body
        "par tau=1\nw(u)=u+delay(x,tau)\nx'=-w(x)-w(x)\ndone\n".into(),
        // a function reading a fixed quantity that reads the function
        "fixed c=w(1)\nw(u)=u+c\nx'=w(x)+w(x)\ndone\n".into(),
        depth_hit,
        depth_ok,
        frames,
    ];
    let mut total_hits = 0;
    for s in &srcs {
        total_hits += assert_memo_equal(s);
    }
    assert!(total_hits > 20, "only {total_hits} hits over the models");
}

#[test]
fn a_hit_at_the_depth_limit_is_refused_like_a_miss() {
    let deep = |n: usize| {
        let mut s = String::from("h0(u)=u+1\n");
        for k in 1..=n {
            s.push_str(&format!("h{k}(u)=h{}(u)+1\n", k - 1));
        }
        s
    };
    // `h300(x)` is stored at depth 2 and must not be reused 500 levels down.
    let mut src = deep(300);
    src.push_str("r0(u)=h300(x)\n");
    for j in 1..=250 {
        src.push_str(&format!("r{j}(u)=r{}(u)+1\n", j - 1));
    }
    src.push_str("x'=h300(x)\naux a=r250(x)\ndone\n");
    let off = memo_fingerprint(&src, true);
    assert!(
        off.starts_with("err") && off.contains("nested too deeply"),
        "{off}"
    );
    assert_eq!(off, memo_fingerprint(&src, false));
}

#[test]
fn memo_on_equals_memo_off_over_the_corpus_and_the_generated_models() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut files = Vec::new();
    for d in ["crates", "books", "references", "tests"] {
        collect_ode(&root.join(d), &mut files);
    }
    // Generated benign models of the false-positive study, when this machine has them.
    let mut generated = 0;
    if let Ok(home) = std::env::var("HOME") {
        let fp = std::path::Path::new(&home).join("phasecont-wip/ode-safety-scan-2026-12-03/fp");
        if let Ok(rd) = std::fs::read_dir(&fp) {
            for d in rd.flatten().map(|e| e.path()) {
                let is_gen = d
                    .file_name()
                    .and_then(|n| n.to_str())
                    .is_some_and(|n| n.starts_with("gen-"));
                if is_gen {
                    collect_ode(&d, &mut files);
                }
            }
        }
    }
    let (mut compared, mut skipped, mut hits) = (0, 0, 0);
    for f in &files {
        let Ok(bytes) = std::fs::read(f) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes).into_owned();
        let l = loaded(&text);
        if l.diagnostics.iter().any(|d| d.severity == Severity::Error) {
            continue;
        }
        let t0 = std::time::Instant::now();
        let off = memo_fingerprint(&text, true);
        if t0.elapsed().as_secs_f64() > 2.0 {
            skipped += 1;
            continue;
        }
        if !off.starts_with("ok") {
            continue;
        }
        let on = memo_fingerprint(&text, false);
        hits += CALL_MEMO_HITS.with(Cell::get);
        assert_eq!(off, on, "memo on and off differ for {}", f.display());
        compared += 1;
        if f.to_string_lossy().contains("/fp/") {
            generated += 1;
        }
    }
    eprintln!(
        "memo equality: {compared} models ({generated} generated), {skipped} skipped over 2 s, {hits} hits"
    );
    assert!(compared > 100, "compared {compared} models");
}

#[test]
fn the_work_budget_still_refuses_what_the_memo_cannot_help() {
    // 1000 tables that read a fixed tree of 1024 leaves: every table lowers the tree again
    // in its own scratch DAG, so no call or name is shared between tables.
    let tree = fixed_tree_named(1024);
    let src = format!("{tree}x'=-x\ntable tb[1..1000] % 2 0 1 c10_0\ndone\n");
    let t0 = std::time::Instant::now();
    let e = lowers_public(&src).err().expect("refused");
    eprintln!("table tree: {:?}", t0.elapsed());
    assert!(
        e.iter()
            .any(|e| e.to_string().contains("steps of inlining work")),
        "{e:?}"
    );
    // Distinct arguments give every call its own expansion: the node cap refuses it, quickly.
    let src = format!("{}x'=-f30(x)\ndone\n", distinct_arg_chain(30));
    // Under 1 s in release (see the report); the bound allows a debug build. The smallest
    // time of up to three refusals, so that one stall of the machine does not count.
    let bound = if cfg!(debug_assertions) { 5.0 } else { 1.0 };
    let mut dt = std::time::Duration::MAX;
    for _ in 0..3 {
        let t0 = std::time::Instant::now();
        let e = lowers_public(&src).err().expect("refused");
        dt = dt.min(t0.elapsed());
        assert!(
            e.iter().any(|e| e.to_string().contains("more nodes")),
            "{e:?}"
        );
        if dt.as_secs_f64() < bound {
            break;
        }
    }
    eprintln!("distinct chain: {dt:?}");
    assert!(dt.as_secs_f64() < bound, "{dt:?}");
}

/// `n` fixed leaves `c0_k=sin(t+k)` summed in pairs up to `c<level>_0`.
fn fixed_tree_named(n: usize) -> String {
    let mut s = String::new();
    for k in 0..n {
        s.push_str(&format!("c0_{k}=sin(t+{k})\n"));
    }
    let (mut level, mut w) = (0, n);
    while w > 1 {
        for j in 0..w / 2 {
            s.push_str(&format!(
                "c{}_{j}=c{level}_{}+c{level}_{}\n",
                level + 1,
                2 * j,
                2 * j + 1
            ));
        }
        level += 1;
        w /= 2;
    }
    s
}

mod memo_prop {
    use super::*;
    use proptest::prelude::*;

    /// A body over formal `u` built from a few pieces; `callee` is a lower function or none.
    fn body(piece: u8, callee: Option<usize>, cs: u8) -> String {
        let c = |a: &str| callee.map_or(String::from("1"), |k| format!("g{k}({a})"));
        match piece % 9 {
            0 => format!("{}+{}", c("u"), c("u")),
            1 => format!("{}*u+{}", c("u+1"), c("u")),
            2 => format!("arg1+{}", c("arg1")),
            3 => format!("{}+t", c("u")),
            4 => format!("{}+c{}+d{}", c("u"), cs % 2, cs % 2),
            5 => format!("tb({})+{}", "u", c("u")),
            6 => format!("{}+tb2({})", c("2*u"), c("2*u")),
            7 => format!("besselj(2,u)+bessely(c{},u+1)+{}", cs % 2, c("u")),
            _ => format!("u-{}", c("u")),
        }
    }

    fn call_arg(a: u8) -> &'static str {
        match a % 5 {
            0 => "x",
            1 => "x",
            2 => "x+1",
            3 => "y",
            _ => "t",
        }
    }

    proptest! {
        #![proptest_config(ProptestConfig::with_cases(200))]
        #[test]
        fn memo_on_equals_memo_off(
            pieces in prop::collection::vec((0u8..9, 0u8..4), 1..7),
            sites in prop::collection::vec((0usize..7, 0u8..5), 1..6),
            table_site in prop::option::of(0usize..7),
            cap in 0usize..4,
        ) {
            let mut s = String::from("par p=1\nc0=p*2\nc1=c0+3\nd0=p+1\nd1=d0*2\n");
            s.push_str("table tb % 9 0 2 t*t\ntable tb2 % 9 0 2 t+1\n");
            for (k, (piece, cs)) in pieces.iter().enumerate() {
                let callee = if k == 0 { None } else { Some(k - 1) };
                s.push_str(&format!("g{k}(u)={}\n", body(*piece, callee, *cs)));
            }
            let n = pieces.len();
            s.push_str("x'=-x\ny'=-y\n");
            for (i, (f, a)) in sites.iter().enumerate() {
                s.push_str(&format!("aux q{i}=g{}({})\n", f % n, call_arg(*a)));
            }
            if let Some(f) = table_site {
                s.push_str(&format!("table tz % 5 0 1 g{}(t)\n", f % n));
            }
            s.push_str("done\n");
            let off = memo_fingerprint(&s, true);
            let on = memo_fingerprint(&s, false);
            // A memo that fills up expands the remaining calls, which changes nothing.
            let capped = memo_fingerprint_capped(&s, cap);
            prop_assert_eq!(&off, &on, "differ for\n{}", s);
            prop_assert_eq!(&off, &capped, "differ with a cap of {} for\n{}", cap, s);
        }
    }
}

#[test]
fn a_reuse_after_the_first_read_of_a_fixed_quantity_counts_what_a_second_expansion_counts() {
    // In a table formula the first expansion of g0 lowers c0 for the first time, which
    // counts work there; a second expansion would find c0 lowered already. The reuse
    // must count what that second expansion counts, not the first one's work.
    for (c0, call) in [("p*2+p*3", "g1(t)"), ("sin(p)*cos(p)+p", "g1(t)+g1(t)")] {
        let src = format!(
            "par p=1\nc0={c0}\ng0(u)=u*c0\ng1(u)=g0(u)+g0(u)\nx'=-x\ntable tz % 5 0 1 {call}\naux q=g1(x)\ndone\n"
        );
        assert_memo_equal(&src);
    }
}

fn with_error_limit(src: &str, errors: usize) -> Vec<IrError> {
    let l = loaded(src);
    let limits = Limits {
        errors,
        ..DEFAULT_LIMITS
    };
    match lower_impl(&l.expanded, &l.info, MAX_NODES, false, limits) {
        Ok(_) => panic!("expected lowering errors"),
        Err(e) => e,
    }
}

/// Bytes that a list of errors holds: the structs and the text of their messages.
fn error_bytes(errs: &[IrError]) -> usize {
    errs.iter()
        .map(|e| std::mem::size_of::<IrError>() + e.message.len())
        .sum()
}

/// A table formula that reaches the failing function `leaf` through `levels` helpers that
/// each call the one below twice: 2^levels failing calls, none of them reused since each
/// pushes an error. `leaf` is defined as `leaf_body`, which a test makes a failing call.
fn failing_doubling_model(leaf: &str, leaf_body: &str, levels: usize) -> String {
    let mut s = format!("{leaf}(x)={leaf_body}\ng1(x)={leaf}(x)+{leaf}(x)\n");
    for k in 2..=levels {
        s.push_str(&format!("g{k}(x)=g{}(x)+g{}(x)\n", k - 1, k - 1));
    }
    s.push_str(&format!("table tb % 2 0 1 g{levels}(t)\nx'=tb(x)\ndone\n"));
    s
}

/// The most bytes that the errors of the models of the two tests below may hold. They hold
/// about 1.7 MB; a million errors that each repeat a 16 KB name would hold 16 GB.
const ERROR_BYTE_BUDGET: usize = 3 << 20;

#[test]
fn a_recursive_call_that_fails_a_million_times_keeps_a_bounded_error_list() {
    // The model is 16 KB of name and a few lines. Each of the 2^20 calls that the table
    // formula reaches fails, and a failed expansion is not reused.
    let name = "r".repeat(16 * 1024);
    let src = failing_doubling_model(&name, &format!("{name}(x)"), 20);
    let e = errs(&src);
    assert_eq!(e.len(), MAX_LOWER_ERRORS + 1);
    assert!(error_bytes(&e) < ERROR_BYTE_BUDGET, "{}", error_bytes(&e));
    let want = format!(
        "a table formula cannot call the recursive function `{}`",
        pc_ode::parser::expr::clip(&name)
    );
    for m in &e[..MAX_LOWER_ERRORS] {
        assert_eq!(m.kind, K::BadTable);
        assert_eq!(m.message, want);
    }
    let last = &e[MAX_LOWER_ERRORS];
    assert_eq!(last.kind, K::TooLarge);
    assert_eq!(
        last.message,
        "lowering stopped after 10000 errors; later errors are not listed"
    );
}

#[test]
fn a_table_used_before_it_is_built_a_million_times_keeps_a_bounded_error_list() {
    // The same shape through a table that the formula reaches while it is being built, which
    // is the table itself here. The long name is the table's.
    let name = "q".repeat(16 * 1024);
    let mut src = format!("g0(x)={name}(x)\ng1(x)=g0(x)+g0(x)\n");
    for k in 2..=20 {
        src.push_str(&format!("g{k}(x)=g{}(x)+g{}(x)\n", k - 1, k - 1));
    }
    src.push_str(&format!(
        "table {name} % 2 0 1 g20(t)\nx'={name}(x)\ndone\n"
    ));
    let e = errs(&src);
    assert_eq!(e.len(), MAX_LOWER_ERRORS + 1);
    assert!(error_bytes(&e) < ERROR_BYTE_BUDGET, "{}", error_bytes(&e));
    let want = format!(
        "table `{}` is used before it is built",
        pc_ode::parser::expr::clip(&name)
    );
    assert!(e[..MAX_LOWER_ERRORS].iter().all(|m| m.message == want));
    assert_eq!(e[MAX_LOWER_ERRORS].kind, K::TooLarge);
}

#[test]
fn a_name_that_fits_is_quoted_whole_in_a_lowering_error() {
    // Names up to the checker's quote length are not cut, so the errors of an ordinary
    // model that is wrong are the ones they were.
    let name = "n".repeat(60);
    let e = errs(&format!("x'=-x+{name}(x)\ndone\n"));
    assert_eq!(e.len(), 1, "{e:?}");
    assert_eq!(e[0].message, format!("`{name}` is not a function"));
}

#[test]
fn lowering_errors_under_the_limit_are_all_kept_and_at_the_limit_a_note_follows() {
    let src = "x'=-x\naux a=f1(x)\naux b=f2(x)\naux c=f3(x)\ndone\n";
    let all = errs(src);
    assert_eq!(all.len(), 3, "{all:?}");
    // Under the limit the errors are the ones that the default limit gives.
    assert_eq!(with_error_limit(src, 4), all);
    // At the limit a note follows the last error that was kept: it says that later errors
    // are not listed, whether or not there were any.
    let at = with_error_limit(src, 3);
    assert_eq!(at.len(), 4);
    assert_eq!(at[..3], all[..]);
    assert_eq!(at[3].kind, K::TooLarge);
    assert_eq!(at[3].span, all[2].span);
    // Over the limit the later errors are dropped.
    let over = with_error_limit(src, 2);
    assert_eq!(over.len(), 3);
    assert_eq!(over[..2], all[..2]);
    assert_eq!(
        over[2].message,
        "lowering stopped after 2 errors; later errors are not listed"
    );
}

#[test]
fn the_error_limit_is_shared_by_the_tables_and_the_rest_of_the_model() {
    let src = "table a % 2 0 1 f1(t)\ntable b % 2 0 1 f2(t)\nx'=f3(x)\ndone\n";
    let all = errs(src);
    assert_eq!(all.len(), 3, "{all:?}");
    // The first table reaches the limit: the second table and the right side add nothing.
    let one = with_error_limit(src, 1);
    assert_eq!(one.len(), 2, "{one:?}");
    assert_eq!(one[0], all[0]);
    assert_eq!(one[1].kind, K::TooLarge);
    // The second table reaches it: the right side adds nothing.
    let two = with_error_limit(src, 2);
    assert_eq!(two.len(), 3, "{two:?}");
    assert_eq!(two[..2], all[..2]);
    assert_eq!(two[2].kind, K::TooLarge);
}

mod alloc_count {
    use std::alloc::{GlobalAlloc, Layout, System};
    use std::cell::Cell;

    thread_local! {
        /// Bytes this thread asked the allocator for while counting is on.
        pub static BYTES: Cell<usize> = const { Cell::new(0) };
        pub static ON: Cell<bool> = const { Cell::new(false) };
    }

    pub struct Counting;

    // SAFETY: every call forwards to the system allocator unchanged.
    unsafe impl GlobalAlloc for Counting {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            if ON.with(Cell::get) {
                BYTES.with(|b| b.set(b.get() + layout.size()));
            }
            unsafe { System.alloc(layout) }
        }
        unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
            unsafe { System.dealloc(ptr, layout) }
        }
        unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
            if ON.with(Cell::get) {
                BYTES.with(|b| b.set(b.get() + new_size));
            }
            unsafe { System.realloc(ptr, layout, new_size) }
        }
    }
}

#[global_allocator]
static COUNTING: alloc_count::Counting = alloc_count::Counting;

/// A call must not copy the names of the formals. With a formal of 256 KiB and 400 calls
/// with different arguments, a copy per call allocates over 100 MiB while lowering; the
/// bytes asked for here stay near a few copies of the name, whatever the call count.
#[test]
fn a_call_does_not_copy_the_formal_names() {
    const NAME: usize = 256 * 1024;
    const CALLS: usize = 400;
    let formal = format!("u{}", "a".repeat(NAME));
    let mut src = format!("f({formal})={formal}+1\nx'=0\n");
    for k in 1..=CALLS {
        src.push_str(&format!("aux a{k}=f(x*{k})\n"));
    }
    let l = loaded(&src);
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
            .iter()
            .find(|d| d.severity == Severity::Error)
            .map(|d| &d.message[..60.min(d.message.len())])
    );
    alloc_count::BYTES.with(|b| b.set(0));
    alloc_count::ON.with(|o| o.set(true));
    let result = lower(&l.expanded, &l.info);
    alloc_count::ON.with(|o| o.set(false));
    let bytes = alloc_count::BYTES.with(std::cell::Cell::get);
    let m = result.expect("lowers");
    assert!(!m.dag.is_empty());
    assert!(
        bytes < 16 * NAME,
        "lowering asked for {bytes} bytes, name is {NAME}"
    );
}

#[test]
fn a_refused_delay_time_says_how_to_write_the_term() {
    for src in ["x'=-delay(x,-1)\n", "number n=-1\nx'=-delay(x,n)\n"] {
        let l = loaded(src);
        let Err(e) = lower_dde(&l.expanded, &l.info) else {
            panic!("{src}: a negative delay is refused");
        };
        assert_eq!(e[0].kind, K::Delay, "{e:?}");
        assert!(e[0].message.contains("`delay(x,tau)`"), "{}", e[0].message);
    }
}
