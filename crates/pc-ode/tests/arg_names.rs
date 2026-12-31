//! What the checker does with names like `arg1`: only `arg1` to `arg9` name a position. A name
//! with more digits can be declared and is read as what it was declared as.

use pc_ode::{MapLoader, Severity, SourceMap, SymbolKind, load};

#[test]
fn a_name_with_more_digits_is_declared_as_a_parameter() {
    for name in ["arg01", "arg001", "arg00", "arg10", "arg010"] {
        let src = format!("par {name}=5\nf(u)=u+{name}\nx'=f(x)\ndone\n");
        let mut map = SourceMap::new();
        let top = map.add("t.ode", &src);
        let l = load(top, &mut map, &mut MapLoader::new());
        for d in &l.diagnostics {
            println!("{name}: {:?}: {}", d.severity, d.message);
        }
        assert!(
            l.diagnostics.iter().all(|d| d.severity != Severity::Error),
            "{name}: {:?}",
            l.diagnostics
        );
        let symbol = l.info.symbol(name).expect("declared");
        assert!(matches!(symbol.kind, SymbolKind::Parameter), "{name}");
    }
}
