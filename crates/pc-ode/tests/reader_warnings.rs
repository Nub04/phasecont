//! Warnings and hints for text that the reader takes another way than its
//! writer is likely to have meant, or than XPPAUT reads it. The XPPAUT
//! behavior named here was measured with XPPAUT 8.5.2 on 2026-12-23.

use pc_ode::{Code, Diagnostic, FileId, MapLoader, Model, Severity, SourceMap, load, parse, write};

const FILE: FileId = FileId(0);
const DONE_WITH_EQ: Code = Code(81);
const XPPAUT_DROPS: Code = Code(82);
const LINE_BREAK_CHAR: Code = Code(83);
const POWER_AFTER_CMP: Code = Code(84);
const BLANK_IN_TOKEN: Code = Code(12);
const TABLE_OF_STATE: Code = Code(87);

fn loaded(src: &str) -> (Model, Vec<Diagnostic>) {
    let mut map = SourceMap::new();
    let file = map.add("m.ode", src);
    let l = load(file, &mut map, &mut MapLoader::new());
    (l.expanded, l.diagnostics)
}

fn diags(src: &str) -> Vec<Diagnostic> {
    loaded(src).1
}

/// The one diagnostic of `src` with `code`.
fn one(src: &str, code: Code) -> Diagnostic {
    let all = diags(src);
    let found: Vec<&Diagnostic> = all.iter().filter(|d| d.code == code).collect();
    assert_eq!(found.len(), 1, "{src:?}: {all:#?}");
    found[0].clone()
}

#[track_caller]
fn silent(src: &str) {
    let all = diags(src);
    assert!(all.is_empty(), "{src:?}: {all:#?}");
}

#[track_caller]
fn without(src: &str, code: Code) {
    let all = diags(src);
    assert!(all.iter().all(|d| d.code != code), "{src:?}: {all:#?}");
}

/// `src` with the fix-it of `d` applied.
fn fixed(src: &str, d: &Diagnostic) -> String {
    let fix = d.fix_it.as_ref().expect("a fix-it");
    let mut out = src.to_string();
    out.replace_range(fix.span.start()..fix.span.end(), &fix.replacement);
    out
}

// --- a line read as `done` (SYN-2, KEY-5) ----------------------------

#[test]
fn a_done_line_that_holds_an_equals_sign_warns() {
    for line in [
        "dv /dt = -v",
        "dv / dt = -v",
        "d x/dt=2",
        "d (0)=1",
        "damping b=2",
    ] {
        let src = format!("x'=-x\n{line}\nz'=-z\ndone\n");
        let d = one(&src, DONE_WITH_EQ);
        assert_eq!(d.severity, Severity::Warning, "{line}");
        assert_eq!(&src[d.span.start()..d.span.end()], line);
        assert!(d.message.contains("done"), "{}", d.message);
        assert!(d.message.contains("blank"), "{}", d.message);
        // The advice is given once.
        assert_eq!(
            d.message.matches("delete the blank").count(),
            1,
            "{}",
            d.message
        );
    }
}

#[test]
fn a_plain_done_line_stays_silent() {
    for line in ["done", "d", "done x # c", "d # a=b", "done now", "dv"] {
        without(&format!("x'=-x\n{line}\n"), DONE_WITH_EQ);
    }
}

#[test]
fn a_blank_before_a_parenthesis_or_quote_gets_a_hint() {
    for (line, word) in [
        ("b (0)=5", "b"),
        ("b ' = 2", "b"),
        ("b (t+1)=2*b", "b"),
        ("n (0)=1", "n"),
        ("i (0)=1", "i"),
        ("w (0)=1", "w"),
        ("p (0)=1", "p"),
        ("ninf (v)=v", "ninf"),
    ] {
        let all = diags(&format!("x'=-x\n{line}\ndone\n"));
        assert!(
            all.iter().any(|d| d
                .message
                .contains(&format!("delete the blank after `{word}`"))),
            "{line}: {all:#?}"
        );
    }
    // The boundary words of XPPAUT keep their plain message.
    for line in ["bndry (x-1)", "b x-1", "bdry x'-x"] {
        let all = diags(&format!("x'=-x\n{line}\ndone\n"));
        assert!(
            all.iter().all(|d| !d.message.contains("delete the blank")),
            "{line}: {all:#?}"
        );
    }
}

// --- a comparison followed by ^ (SYN-1, KEY-1) -----------------------

#[test]
fn a_power_on_the_right_of_a_comparison_warns() {
    for expr in [
        "3<2^3",
        "3>2^2",
        "4==2^2",
        "3<=8^0",
        "3>=a^a",
        "a<b**2",
        "a>2^3>0.5",
        "a<(b)^2",
        "a<b^2^3",
        "1+3<2^3",
        "2*3<2^3",
        "a>b^k>0.5",
    ] {
        let src = format!("par a=3,b=2\nx'=if({expr})then(1)else(0)\ndone\n");
        let all = diags(&src);
        let d = all
            .iter()
            .find(|d| d.code == POWER_AFTER_CMP)
            .unwrap_or_else(|| panic!("{expr}: {all:#?}"));
        assert_eq!(d.severity, Severity::Warning);
        // The parentheses keep PhaseCont's reading and remove the warning.
        let new = fixed(&src, d);
        assert!(
            !diags(&new)
                .iter()
                .any(|d| d.message.contains("XPPAUT 8.5.2")),
            "{new:?}"
        );
        let strip = |s: &str| parse(s, FILE).0.strip_spans();
        assert_eq!(strip(&new), strip(&src), "{expr}");
    }
}

#[test]
fn other_mixes_of_power_and_comparison_stay_silent() {
    for expr in ["2^3>9", "a^2<b", "3<(2^3)", "(3<2)^3", "3<2*b", "a+b^2"] {
        let src = format!("par a=3,b=2\nx'=if({expr})then(1)else(0)\ndone\n");
        let all = diags(&src);
        assert!(
            all.iter().all(|d| !d.message.contains("XPPAUT 8.5.2")),
            "{expr}: {all:#?}"
        );
    }
}

#[test]
fn the_writer_keeps_the_parentheses_of_a_power_after_a_comparison() {
    for (expr, power) in [
        ("a<(b^2)", "(b^2)"),
        ("a==(b^2)", "(b^2)"),
        ("a>=(b**b^2)", "((b**b)^2)"),
        ("(a<b)^2", "(a < b)^2"),
    ] {
        let src = format!("x={expr}\n");
        let model = parse(&src, FILE).0;
        let text = write(&model);
        assert!(text.contains(power), "{text:?}");
        let (back, all) = parse(&text, FILE);
        assert_eq!(back.strip_spans(), model.strip_spans(), "{text:?}");
        assert!(
            all.iter().all(|d| !d.message.contains("XPPAUT 8.5.2")),
            "{text:?}: {all:#?}"
        );
    }
}

#[test]
fn a_product_after_the_power_keeps_the_text_that_was_written() {
    // Parentheses around `b^2` would turn the juxtaposition into `*`.
    let (model, all) = parse("x=a>b^2(x)\n", FILE);
    assert!(all.iter().any(|d| d.code == POWER_AFTER_CMP), "{all:#?}");
    let text = write(&model);
    assert_eq!(parse(&text, FILE).0.strip_spans(), model.strip_spans());
}

// --- forms XPPAUT drops (KEY-6, GX-9, GX-10) -------------------------

#[test]
fn a_tab_after_a_keyword_warns() {
    for (line, word) in [
        ("init\tx=3", "init"),
        ("aux\tv=x", "aux"),
        ("par\ta=1", "par"),
        ("p\ta=1", "p"),
        ("number\ta=1", "number"),
        ("wiener\tw", "wiener"),
        ("global\t1 x-1 {x=0}", "global"),
    ] {
        let src = format!("x'=-x\n{line}\ndone\n");
        let d = one(&src, XPPAUT_DROPS);
        assert!(d.message.contains("tab"), "{}", d.message);
        assert!(d.message.contains(&format!("`{word}`")), "{}", d.message);
        without(&fixed(&src, &d), XPPAUT_DROPS);
    }
    without("x'=-x\ninit \tx=3\ndone\n", XPPAUT_DROPS);
    // XPPAUT ends the word at a space only, so nothing is lost here.
    for line in ["init\t x=3", "par\t a=1", "number\t\t a=1", "par\t"] {
        without(&format!("x'=-x\n{line}\ndone\n"), XPPAUT_DROPS);
    }
    // A form feed and a vertical tab do not end the word there either.
    for (line, word, what) in [
        ("par\x0ca=1", "par", "form feed"),
        ("init\x0bx=3", "init", "vertical tab"),
    ] {
        let src = format!("x'=-x\n{line}\ndone\n");
        let d = one(&src, XPPAUT_DROPS);
        assert!(d.message.contains(what), "{}", d.message);
        assert!(d.message.contains(&format!("`{word}`")), "{}", d.message);
        without(&fixed(&src, &d), XPPAUT_DROPS);
    }
    without("x'=-x\n\tinit x=3\ndone\n", XPPAUT_DROPS);
    silent("x'=-x\ninit x\t=\t3\ndone\n");
    // Only the columns XPPAUT writes differ.
    without("x'=-x\nonly\tx\ndone\n", XPPAUT_DROPS);
}

#[test]
fn a_blank_before_an_initial_value_warns() {
    for line in ["x (0)=4", "x \t(0)=4", "x\t (0)=4"] {
        let src = format!("x'=-x\n{line}\ndone\n");
        let d = one(&src, XPPAUT_DROPS);
        let new = fixed(&src, &d);
        assert_eq!(new, "x'=-x\nx(0)=4\ndone\n");
        silent(&new);
    }
    // Without a space XPPAUT reads the value: a tab or a form feed stays.
    for line in [
        "x\t(0)=4",
        "x\x0c(0)=4",
        "x(0) =4",
        "x( 0)=4",
        "x(0 )=4",
        "x(0)= 4",
    ] {
        silent(&format!("x'=-x\n{line}\ndone\n"));
    }
    // A continued line has no blank of its own.
    silent("x'=-x\nx\\\n(0)=4\ndone\n");
}

#[test]
fn an_option_line_that_xppaut_drops_warns() {
    for line in [
        "  @ meth=discrete",
        "\t@ total=3",
        "@meth=discrete",
        "@total=3,dt=1",
        "@\ttotal=3",
        "@ dt=1\ttotal=3",
        "@ dt=1,\ttotal=3",
        "  @total=3",
    ] {
        let src = format!("x'=-x\n{line}\ndone\n");
        let d = one(&src, XPPAUT_DROPS);
        let new = fixed(&src, &d);
        without(&new, XPPAUT_DROPS);
    }
    for line in [
        "@ total=3",
        "@  total=3",
        "@ total=3 dt=1",
        "@ total=3, dt=1",
    ] {
        without(&format!("x'=-x\n{line}\ndone\n"), XPPAUT_DROPS);
    }
    without("x'=-x\n@ total=3 \\\n  dt=1\ndone\n", XPPAUT_DROPS);
    // Both things that stand in the way of a glued, indented option are said.
    let d = one("x'=-x\n  @total=3\ndone\n", XPPAUT_DROPS);
    assert!(
        d.message.contains("write a blank after it"),
        "{}",
        d.message
    );
    let d = one("x'=-x\n  @ total=3\ndone\n", XPPAUT_DROPS);
    assert!(
        !d.message.contains("write a blank after it"),
        "{}",
        d.message
    );
}

#[test]
fn the_reading_of_a_dropped_line_does_not_change() {
    for (odd, plain) in [
        ("  @ meth=discrete", "@ meth=discrete"),
        ("@meth=discrete", "@ meth=discrete"),
        ("init\tx=3", "init x=3"),
        ("x (0)=3", "x(0)=3"),
    ] {
        let strip = |line: &str| {
            parse(&format!("x'=-x\n{line}\ndone\n"), FILE)
                .0
                .strip_spans()
        };
        assert_eq!(strip(odd), strip(plain), "{odd}");
    }
}

// --- characters an editor can show as a line break (files-9) ---------

#[test]
fn a_line_separator_in_a_comment_warns() {
    for c in ['\u{2028}', '\u{2029}', '\u{85}'] {
        let src = format!("par a=1\n# old {c}par a=5\nx'=-a*x\ndone\n");
        let d = one(&src, LINE_BREAK_CHAR);
        assert!(
            d.message.contains(&format!("U+{:04X}", u32::from(c))),
            "{}",
            d.message
        );
        assert!(!d.message.contains(c), "{}", d.message);
        // After `done` nothing is read, so there is nothing to say.
        without(&format!("x'=-x\ndone\n# {c}\n"), LINE_BREAK_CHAR);
    }
    without(
        "# a caf\u{e9} \u{2014} comment\nx'=-x\ndone\n",
        LINE_BREAK_CHAR,
    );
}

// --- bytes of old files (SYN-8) --------------------------------------

#[test]
fn form_feed_vertical_tab_and_a_last_ctrl_z_are_read() {
    let plain = parse("x'=-x\n\ny'=-y\n", FILE).0.strip_spans();
    for src in [
        "x'=-x\n\u{c}\ny'=-y\n",
        "x'=-x\n\u{b}\ny'=-y\n",
        "x'=-x\n\ny'=-y\n\u{1a}",
        "x'=-x\n\ny'=-y\u{1a}",
    ] {
        silent(src);
        assert_eq!(parse(src, FILE).0.strip_spans(), plain, "{src:?}");
    }
    // A Ctrl-Z anywhere else is still an error.
    let all = diags("x'=-x\n\u{1a}\ny'=-y\ndone\n");
    assert!(
        all.iter().any(|d| d.severity == Severity::Error),
        "{all:#?}"
    );
    // Inside a value of an option line the byte keeps the meaning it had.
    let value = |src: &str| format!("{:?}", parse(src, FILE).0.strip_spans());
    let kept = value("x'=-x\n@ total=5\u{c}dt=1\ndone\n");
    assert!(kept.contains("\\u{c}"), "{kept}");
}

// --- what to type instead (SYN-9, SYN-10, files-6, SYN-11) -----------

#[test]
fn undeclared_names_from_other_languages_get_a_hint() {
    for (formula, hint) in [
        ("floor(x)", "`flr`"),
        ("heaviside(x)", "`heav`"),
        ("sgn(x)", "`sign`"),
        ("fabs(x)", "`abs`"),
        ("arctan(x)", "`atan`"),
        ("pow(x,2)", "`^`"),
        ("fmod(x,2)", "`mod`"),
        ("rand(1)", "`ran`"),
        ("e^x", "`exp(1)`"),
        ("x.^2", "without the dot"),
    ] {
        let all = diags(&format!("x'={formula}\ndone\n"));
        // MATLAB shows the message and not the notes.
        assert!(
            all.iter().any(|d| d.message.contains(hint)
                || formula == "e^x" && d.notes.iter().any(|(_, n)| n.contains(hint))),
            "{formula}: {all:#?}"
        );
    }
    // The message itself keeps its text.
    let all = diags("x'=e^x\ndone\n");
    assert!(
        all.iter().any(|d| d.message == "`e` is not declared"),
        "{all:#?}"
    );
}

#[test]
fn a_percent_comment_gets_a_hint() {
    let all = diags("% decay\ndone\n");
    assert!(
        all.iter()
            .any(|d| d.message.contains("start a comment with `#`")),
        "{all:#?}"
    );
}

#[test]
fn textbook_derivatives_get_a_hint() {
    for (line, hint) in [
        ("y''=-y", "two first-order equations"),
        ("dy(t)/dt=-y", "without `(t)`"),
    ] {
        let all = diags(&format!("{line}\ndone\n"));
        assert!(
            all.iter().any(|d| d.message.contains(hint)),
            "{line}: {all:#?}"
        );
    }
    let all = diags("y(t)=1\ndone\n");
    assert!(all.iter().all(|d| !d.message.contains("(t)`")), "{all:#?}");
}

#[test]
fn a_function_array_is_refused_with_advice_that_loads() {
    let all = diags("f[j](u)=u*[j]\nx[1..3]'=f(1,[j])\ndone\n");
    assert!(
        all.iter()
            .any(|d| d.message.contains("pass the index as an argument")),
        "{all:#?}"
    );
    silent("f(u,j)=u*j\nx[1..3]'=f(1,[j])\ndone\n");
}

#[test]
fn no_blank_fix_joins_two_lines_or_a_function_name() {
    let gap = one("x'=-x \\\n decay\ny'=1\ndone\n", BLANK_IN_TOKEN);
    assert_eq!(gap.fix_it, None, "{gap:#?}");
    let call = one("x'=sin x\ndone\n", BLANK_IN_TOKEN);
    assert_eq!(call.fix_it, None, "{call:#?}");
    assert!(call.message.contains("sin(...)"), "{}", call.message);
    // Any other blank keeps its fix.
    let plain = one("x'=1 2\ndone\n", BLANK_IN_TOKEN);
    assert_eq!(fixed("x'=1 2\ndone\n", &plain), "x'=12\ndone\n");
}

// --- a map with a delay (MAPS-6) -------------------------------------

#[test]
fn a_delay_in_a_map_names_the_lag_variable() {
    for src in [
        "x(t+1)=delay(x,1)\ndone\n",
        "x'=delay(x,1)\n@ meth=discrete\ndone\n",
    ] {
        let all = diags(src);
        let d = all.iter().find(|d| d.code == Code(54)).expect("ODE0054");
        assert!(d.message.contains("map"), "{}", d.message);
        assert!(d.message.contains("y(t+1)=x"), "{}", d.message);
        assert!(!d.message.contains("continuation"), "{}", d.message);
    }
}

/// An entry with a tab or a blank next to `=` and `@` or a tab before it is one thing to
/// repair: PhaseCont does not apply it, and XPPAUT 8.5.2 does not either (measured
/// 2026-12-24).
#[test]
fn a_spaced_option_that_xppaut_drops_gets_one_warning() {
    for (line, whole) in [
        ("@\ttotal\t=\t5", "@ total=5"),
        ("@total\t=\t5", "@ total=5"),
        ("@\ttotal\t=5", "@ total=5"),
        ("@\ttotal = 5", "@ total=5"),
        ("@total = 5", "@ total=5"),
        ("@ dt=.5\ttotal\t=\t5", "@ dt=.5 total=5"),
    ] {
        let src = format!("x'=-x\n{line}\ndone\n");
        let (model, all) = loaded(&src);
        without(&src, XPPAUT_DROPS);
        assert_eq!(all.len(), 1, "{line:?}: {all:#?}");
        let d = &all[0];
        assert_eq!(d.code, Code(25), "{line:?}");
        assert!(!d.message.contains("can still read it"), "{}", d.message);
        assert!(
            d.message.contains("`total=5` with a blank before it"),
            "{}",
            d.message
        );
        // The entry is kept and marked, as before, so no option is applied that was not.
        assert!(format!("{model:?}").contains("spaced: true"), "{line:?}");
        let new = fixed(&src, d);
        assert_eq!(new, format!("x'=-x\n{whole}\ndone\n"), "{line:?}");
        silent(&new);
    }
    // With a blank before the name, XPPAUT reads the entry with tabs, and the words stay.
    let d = one("x'=-x\n@ total\t=\t5\ndone\n", Code(25));
    assert!(d.message.contains("can still read it"), "{}", d.message);
    // Without anything next to `=`, the other warning says what it said.
    let d = one("x'=-x\n@\ttotal=5\ndone\n", XPPAUT_DROPS);
    assert!(
        d.message.contains("a tab is right before it"),
        "{}",
        d.message
    );
}

// --- a table that reads a state (G_COMBOS-6) -------------------------

/// XPPAUT 8.5.2 fills the table once too: with the initial value when the `init` line comes
/// before the table, and with 0 when it comes after it.
#[test]
fn a_table_that_reads_a_state_warns_once_for_each_table() {
    let head = "x'=1-h(x)\ny'=1-y\ninit y=3\n";
    for (lines, through) in [
        ("table h % 3 -2 2 y*t\n", None),
        ("a=2*y\ntable h % 3 -2 2 a*t\n", Some("`a`")),
        ("f(u)=u*y\ntable h % 3 -2 2 f(t)\n", Some("`f`")),
        ("f(u)=u*y\na=f(2)\ntable h % 3 -2 2 a*t\n", Some("`a`")),
    ] {
        let src = format!("{lines}{head}done\n");
        let d = one(&src, TABLE_OF_STATE);
        assert_eq!(d.severity, Severity::Warning);
        for part in ["`h`", "`y`", "initial value", "function"] {
            assert!(d.message.contains(part), "{lines:?}: {}", d.message);
        }
        match through {
            None => assert_eq!(&src[d.span.start()..d.span.end()], "y", "{lines:?}"),
            Some(name) => assert!(d.message.contains(name), "{lines:?}: {}", d.message),
        }
    }
    // Two tables that share a fixed quantity, and a table that reads another table.
    let src = format!("a=2*y\ntable h % 3 -2 2 a*t\ntable g % 3 -2 2 a+t\n{head}done\n");
    let all = diags(&src);
    let named: Vec<bool> = all
        .iter()
        .filter(|d| d.code == TABLE_OF_STATE)
        .map(|d| d.message.contains("`g`") || d.message.contains("`h`"))
        .collect();
    assert_eq!(named, [true, true], "{all:#?}");
    let src = format!("table h % 3 -2 2 y*t\ntable g % 3 -2 2 h(t)\n{head}done\n");
    let all = diags(&src);
    assert_eq!(
        all.iter().filter(|d| d.code == TABLE_OF_STATE).count(),
        2,
        "{all:#?}"
    );
}

/// A range line writes one table for each value, all with the same formula. One warning for each
/// of them would fill the list of messages and push out the errors that come after them.
#[test]
fn a_range_of_tables_that_read_a_state_warns_once() {
    let src = "table h[1..10001] % 2 0 1 y\nx'=1-h5(x)\ny'=1-y\ninit y=3\ndone\n";
    let texts: Vec<String> = diags(src)
        .into_iter()
        .filter(|d| d.code == TABLE_OF_STATE)
        .map(|d| d.message)
        .collect();
    // No list of 10001 messages when this fails.
    assert!(texts.len() == 1, "{} warnings", texts.len());
    assert!(texts[0].contains("`h1`"), "{}", texts[0]);
    // Two lines, two warnings.
    let src = "table h[1..3] % 2 0 1 y\ntable g[1..3] % 2 0 1 y\nx'=h1(x)+g1(x)\ny'=1-y\ninit y=3\ndone\n";
    let all = diags(src);
    assert_eq!(
        all.iter().filter(|d| d.code == TABLE_OF_STATE).count(),
        2,
        "{all:#?}"
    );
}

#[test]
fn a_table_that_reads_no_state_stays_silent() {
    for lines in [
        "table h % 3 -2 2 sin(t)\n",
        // The formal hides the state of the same name.
        "f(y)=y^2\ntable h % 3 -2 2 f(t)\n",
        "number c=3\ntable h % 3 -2 2 c*t\n",
    ] {
        without(
            &format!("{lines}x'=1-h(x)\ny'=1-y\ninit y=3\ndone\n"),
            TABLE_OF_STATE,
        );
    }
}

// --- an index that XPPAUT reads as 0 ----------------------------------

const UPPER_CASE_INDEX: Code = Code(89);

/// XPPAUT 8.5.2 reads `[J]`, `[J+1]`, `[J-1]` and `[J*2]` as 0; only `j` is the index there.
/// Each line kind that takes an index gives one warning for each form written on it, and the
/// reading stays that of `[j]`.
#[test]
fn an_upper_case_index_warns() {
    let values = |src: &str| pc_ode::write_expanded(&loaded(src).0);
    for (src, written) in [
        ("x[1..3]'=-[J]*x[j]\n", &["[J]"][..]),
        ("dy[1..3]/dt=-[J]*y[j]\n", &["[J]"]),
        ("DY[1..3]/DT=-[J]*Y[j]\n", &["[J]"]),
        ("f[1..3](u)=u*[J]\nx'=f1(1)\n", &["[J]"]),
        ("x[1..3]'=[J+1]\n", &["[J+1]"]),
        ("x0'=1\nx[1..3]'=1\ny[1..3]'=x[J-1]\n", &["[J-1]"]),
        ("x[1..3]'=[J*2]\n", &["[J*2]"]),
        ("x[1..3]'=[ J ]\n", &["[ J ]"]),
        // A line that goes on inside the brackets.
        ("x[1..3]'=[J \\\n +1]\n", &["[J \\\n +1]"]),
        ("x'=0\naux a[1..3]=[J]\n", &["[J]"]),
        ("x'=0\na[1..3]=[J]\n", &["[J]"]),
        ("x'=0\n!a[1..3]=[J]\n", &["[J]"]),
        ("par p[1..3]=[J]\nx'=p1\n", &["[J]"]),
        ("x[1..3]'=0\ninit x[1..3]=[J]\n", &["[J]"]),
        ("x[1..3]'=0\nx[1..3](0)=[J]\n", &["[J]"]),
        ("%[1..3]\ny[J]'=[J]\n%\n", &["[J]", "[J]"]),
        ("x'=0\nx[1..3]'=1\nglobal 1 t-.5 {x[1..3]=[J]}\n", &["[J]"]),
        ("table h[1..3] % 2 0 1 [J]\nx'=h1(0)\n", &["[J]"]),
        ("x'=0\n%[1..2]\nwiener w[J]\n%\n", &["[J]"]),
        ("x1(t+1)=x1\nx[2..3](t+1)=x1+[J]\n", &["[J]"]),
        ("f[1..3](u)=u\nx[1..3]'=f[J](1)\n", &["[J]"]),
    ] {
        let src = format!("{src}done\n");
        let all = diags(&src);
        assert!(
            all.iter().all(|d| d.severity == Severity::Warning),
            "{src:?}: {all:#?}"
        );
        let found: Vec<&Diagnostic> = all.iter().filter(|d| d.code == UPPER_CASE_INDEX).collect();
        let spans: Vec<&str> = found
            .iter()
            .map(|d| &src[d.span.start()..d.span.end()])
            .collect();
        assert_eq!(spans, written, "{src:?}: {all:#?}");
        let mut repaired = src.clone();
        for d in found.iter().rev() {
            assert!(d.message.contains("XPPAUT 8.5.2 reads"), "{}", d.message);
            assert!(d.message.contains("as 0"), "{}", d.message);
            assert!(d.message.contains("[j"), "{}", d.message);
            assert!(!d.message.chars().any(char::is_control), "{:?}", d.message);
            repaired = fixed(&repaired, d);
        }
        without(&repaired, UPPER_CASE_INDEX);
        assert_eq!(values(&repaired), values(&src), "{src:?}");
    }
    // The index as XPPAUT reads it, and an upper-case `J` that is no index.
    for src in [
        "x[1..3]'=-[j]*x[j]\n",
        "X[1..3]'=[j+1]\n",
        "par J=2\nx'=J*x\n",
        "x'=0\n# x[J]\n",
    ] {
        without(&format!("{src}done\n"), UPPER_CASE_INDEX);
    }
}

/// XPPAUT 8.5.2 reads `[ j]`, with any blank between the `[` and the `j`, as 0 too (measured
/// 2026-12-25). Blanks further in, and blanks in a constant index or a range, change nothing.
#[test]
fn a_blank_in_front_of_the_index_letter_warns() {
    let values = |src: &str| pc_ode::write_expanded(&loaded(src).0);
    for (src, written) in [
        ("x[1..3]'=[ j]\n", &["[ j]"][..]),
        ("x[1..3]'=[\tj]\n", &["[\tj]"]),
        ("x[1..3]'=[  j]\n", &["[  j]"]),
        ("x[1..3]'=[\u{c}j]\n", &["[\u{c}j]"]),
        ("x[1..3]'=[\u{b}j]\n", &["[\u{b}j]"]),
        ("x[1..3]'=[ j+1]\n", &["[ j+1]"]),
        ("x[1..3]'=[ j + 1 ]\n", &["[ j + 1 ]"]),
        ("x[1..3]'=[ j ]\n", &["[ j ]"]),
        ("x'=0\naux a[1..3]=[ j]\n", &["[ j]"]),
        ("par p[1..3]=[ j]\nx'=p1\n", &["[ j]"]),
        ("x[1..3]'=0\ninit x[1..3]=[ j]\n", &["[ j]"]),
        ("%[1..3]\ny[ j]'=[j]\n%\n", &["[ j]"]),
        ("%[1..2]\nf[j](u[ j])=u[j]\n%\nx'=f1(1)\n", &["[ j]"]),
    ] {
        let src = format!("{src}done\n");
        let all = diags(&src);
        let found: Vec<&Diagnostic> = all.iter().filter(|d| d.code == UPPER_CASE_INDEX).collect();
        let spans: Vec<&str> = found
            .iter()
            .map(|d| &src[d.span.start()..d.span.end()])
            .collect();
        assert_eq!(spans, written, "{src:?}: {all:#?}");
        let mut repaired = src.clone();
        for d in found.iter().rev() {
            assert_eq!(d.severity, Severity::Warning);
            assert!(d.message.contains("XPPAUT 8.5.2 reads"), "{}", d.message);
            assert!(d.message.contains("as 0"), "{}", d.message);
            assert!(d.message.contains("blank"), "{}", d.message);
            assert!(!d.message.contains("upper case"), "{}", d.message);
            assert!(!d.message.chars().any(char::is_control), "{:?}", d.message);
            repaired = fixed(&repaired, d);
        }
        without(&repaired, UPPER_CASE_INDEX);
        assert_eq!(values(&repaired), values(&src), "{src:?}");
    }
    // XPPAUT 8.5.2 skips the blanks of the value on a range line with `(0)=`, so those read as
    // the index there (measured 2026-12-25). An upper-case `J` still reads as 0.
    for line in ["[ j]", "[\tj]", "[ j+1]", "[ j ]", "2*[ j]", "1+[ j]*[\tj]"] {
        without(
            &format!("x[1..3]'=0\nx[1..3](0)={line}\ndone\n"),
            UPPER_CASE_INDEX,
        );
    }
    let upper = one("x[1..3]'=0\nx[1..3](0)=[ J]\ndone\n", UPPER_CASE_INDEX);
    assert!(upper.message.contains("upper case"), "{}", upper.message);
    let upper = one("x[1..3]'=0\nx[1..3](0)=2*[J]\ndone\n", UPPER_CASE_INDEX);
    assert!(upper.message.contains("upper case"), "{}", upper.message);
    // In a block the same line reads as 0, and so does an `init` line.
    for src in [
        "%[1..3]\nx[j]'=0\nx[j](0)=[ j]\n%\n",
        "%[1..3]\nx[j]'=0\ninit x[j]=[ j]\n%\n",
    ] {
        one(&format!("{src}done\n"), UPPER_CASE_INDEX);
    }
    // Both faults give one warning, which names the `J`: that alone reads as 0 on every line.
    let both = one("x[1..3]'=[ J]\ndone\n", UPPER_CASE_INDEX);
    assert!(both.message.contains("upper case"), "{}", both.message);
    // XPPAUT reads each of these as written.
    for src in [
        "x[1..3]'=[j ]\n",
        "x[1..3]'=[j\t]\n",
        "x[1..3]'=[j + 1]\n",
        "x[1..3]'=[j +1]\n",
        "y[1..3]'=1\nx[ 1..3]'=y[ 1]+y[2 ]\n",
        "x[1 ..3]'=1\ny[1.. 3]'=1\n",
    ] {
        without(&format!("{src}done\n"), UPPER_CASE_INDEX);
    }
}

// --- an initial value on a range that counts down ----------------------

/// XPPAUT 8.5.2 leaves every value of `y[3..1](0)=` at 0. An `init` line, a block that counts
/// down and a range of one index set the values there too.
#[test]
fn an_initial_value_on_a_range_that_counts_down_warns() {
    let lines = |src: &str| {
        let mut all: Vec<String> = pc_ode::write_expanded(&loaded(src).0)
            .lines()
            .map(str::to_string)
            .collect();
        all.sort();
        all
    };
    for (line, range) in [
        ("y[3..1](0)=1", "[3..1]"),
        ("y[3..1](0)=[j]", "[3..1]"),
        ("y[10..8](0)=[j]", "[10..8]"),
    ] {
        let src = format!("y[1..10]'=0\n{line}\ndone\n");
        let d = one(&src, XPPAUT_DROPS);
        assert_eq!(d.severity, Severity::Warning, "{line}");
        assert_eq!(&src[d.span.start()..d.span.end()], range);
        assert!(d.message.contains("counts down"), "{}", d.message);
        assert!(d.message.contains("at 0"), "{}", d.message);
        let repaired = fixed(&src, &d);
        silent(&repaired);
        assert_eq!(lines(&repaired), lines(&src), "{line}");
    }
    for lines in [
        "y[1..3](0)=1",
        "y[2..2](0)=1",
        "init y[3..1]=[j]",
        "%[3..1]\ny[j](0)=[j]\n%",
    ] {
        silent(&format!("y[1..3]'=0\n{lines}\ndone\n"));
    }
}
