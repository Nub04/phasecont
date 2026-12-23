//! Warnings and hints for text that the reader takes another way than its
//! writer is likely to have meant, or than XPPAUT reads it. The XPPAUT
//! behavior named here was measured with XPPAUT 8.5.2 on 2026-12-23.

use pc_ode::{Code, Diagnostic, MapLoader, Model, Severity, SourceMap, load};

const DONE_WITH_EQ: Code = Code(81);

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
fn without(src: &str, code: Code) {
    let all = diags(src);
    assert!(all.iter().all(|d| d.code != code), "{src:?}: {all:#?}");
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
