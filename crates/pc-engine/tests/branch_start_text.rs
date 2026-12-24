//! The advice for a start on a branch point also holds where no BP can be found on the way.

use pc_engine::{EpSetup, Evaluator, Options, build, continue_ep};
use pc_ode::{MapLoader, SourceMap, load};
use std::sync::atomic::AtomicBool;

#[test]
fn three_branches_through_a_point_get_a_second_way() {
    let mut map = SourceMap::new();
    let top = map.add("m.ode", "par r=0\nx'=x*(r^2-x^2)\ndone\n".to_string());
    let l = load(top, &mut map, &mut MapLoader::new());
    let mut m = build(&l.expanded, &l.info, Evaluator::Jit).expect("builds");
    let mut setup = EpSetup::new(0, vec![0.0], vec![0.0]);
    setup.start_is_special = true;
    let run = continue_ep(
        m.as_mut(),
        &setup,
        &Options::default(),
        &AtomicBool::new(false),
        &mut |_| {},
    );
    let text = match run {
        Ok(b) => b.warnings.join(" "),
        Err(e) => e.to_string(),
    };
    assert!(text.contains("start on the other branch itself"), "{text}");
}
