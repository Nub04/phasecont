//! Names that XPPAUT 8.5.2 keeps for itself and PhaseCont reads: the model
//! loads and the portability warning says why the file does not load in XPPAUT
//! (probes `name-*` in `references/xpp-probes/`).

use pc_ode::{FileId, MapLoader, Severity, SourceMap, load};

/// The (code, message) of every diagnostic of `text`, which must load.
fn warnings(text: &str) -> Vec<(u16, String)> {
    let mut map = SourceMap::new();
    let id: FileId = map.add("m.ode", text.to_string());
    let loaded = load(id, &mut map, &mut MapLoader::new());
    loaded
        .diagnostics
        .into_iter()
        .map(|d| {
            assert_ne!(d.severity, Severity::Error, "{text:?}: {}", d.message);
            (d.code.0, d.message)
        })
        .collect()
}

/// `text` gives exactly one warning, ODE0013, that names `name` and XPPAUT.
fn warned(text: &str, name: &str) {
    let got = warnings(text);
    assert_eq!(got.len(), 1, "{text:?}: {got:?}");
    let (code, message) = &got[0];
    assert_eq!(*code, 13, "{text:?}: {message}");
    assert!(
        message.contains(&format!("`{name}`")) && message.contains("XPPAUT 8.5.2"),
        "{text:?}: {message}"
    );
}

#[test]
fn a_kept_name_is_reported_wherever_it_is_declared() {
    for name in ["set", "sum", "of", "end", "ishift", "arg10", "arg20", "SUM"] {
        for text in [
            format!("par {name}=3\nx'={name}-x\ndone\n"),
            format!("{name}'=-{name}\ndone\n"),
            format!("d{name}/dt=-{name}\ndone\n"),
            format!("x'=-x\n{name}=3\ndone\n"),
            format!("x'=-x\n!{name}=3\ndone\n"),
            format!("x'=-x\nnumber {name}=3\ndone\n"),
            format!("x'=-x\nwiener {name}\ndone\n"),
            format!("x'=-x\naux {name}=3\ndone\n"),
        ] {
            warned(&text, name);
        }
    }
}

#[test]
fn a_kept_name_is_reported_as_the_name_of_an_argument() {
    for name in ["set", "sum", "of", "end", "ishift"] {
        warned(&format!("f(u,{name})=u+{name}\nx'=-f(x,1)\ndone\n"), name);
    }
}

/// XPPAUT 8.5.2 binds a declared argument by these names.
#[test]
fn an_argument_that_xppaut_reads_is_not_reported() {
    for name in ["arg10", "besseli"] {
        let got = warnings(&format!("f({name})={name}+2\nx'=-f(x)\ndone\n"));
        assert_eq!(got, [], "{name}");
    }
}

#[test]
fn a_near_name_is_not_reported() {
    for name in [
        "sets", "sum1", "off", "ends", "arg0", "arg21", "arg010", "arg100",
    ] {
        let got = warnings(&format!("par {name}=1\nx'={name}-x\ndone\n"));
        assert_eq!(got, [], "{name}");
    }
}
