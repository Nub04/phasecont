//! An ensemble refuses `besseli` and `besselis` by name, as it refuses `besselj`: no tape and
//! no GPU kernel computes a Bessel function.

use pc_ensemble::{EnsembleError, Tape};
use pc_ir::lower;
use pc_ode::{MapLoader, SourceMap, load};

#[test]
fn a_tape_refuses_the_modified_bessel_functions_by_name() {
    for name in ["besseli", "besselis"] {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", format!("x'={name}(1,x)\ndone\n"));
        let l = load(top, &mut map, &mut MapLoader::new());
        let ir = lower(&l.expanded, &l.info).expect("lower");
        match Tape::build(&ir) {
            Err(EnsembleError::Unsupported(m)) => {
                assert!(m.split([' ', ',', ':', '`']).any(|w| w == name), "{m}");
            }
            other => panic!("{name}: {other:?}"),
        }
    }
}
