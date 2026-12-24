//! Operations that can make a right-hand side jump along a run (SPEC section 2): `if`,
//! `sign`, `heav`, `mod`, `flr`, `ceil`, a comparison and a logical operator. A kink, as of
//! `abs`, `min` or `max`, does not jump.

use crate::branch::{Branch, StopReason};
use pc_ir::IrModel;
use pc_ir::dag::{Fn1, Fn2, NodeId, Op};

const IF: u8 = 1;
const SIGN: u8 = 1 << 1;
const HEAV: u8 = 1 << 2;
const MOD: u8 = 1 << 3;
const FLR: u8 = 1 << 4;
const CEIL: u8 = 1 << 5;
const COMPARISON: u8 = 1 << 6;
/// An `abs`, `min` or `max`. It does not jump, so `scan` does not give it.
const KINK: u8 = 1 << 7;
const NAMES: [&str; 7] = ["if", "sign", "heav", "mod", "flr", "ceil", "a comparison"];

/// The kinds of jumping operations in the right-hand side of `ir`, one bit each, whose
/// argument reads a state or one of the parameters `free`, so that it can cross a switching
/// value during a run that moves only those. A switch on a constant cannot.
pub(crate) fn scan(ir: &IrModel, free: &[usize]) -> u8 {
    walk(ir, free) & !KINK
}

/// Whether the right-hand side of `ir` has a kink whose argument can move, as for `scan`.
pub(crate) fn kinks(ir: &IrModel, free: &[usize]) -> bool {
    walk(ir, free) & KINK != 0
}

/// The bits of `scan` and `KINK`.
fn walk(ir: &IrModel, free: &[usize]) -> u8 {
    // Bit i of `formals`: some call passes a value that moves as argument i (every
    // position above 62 shares bit 63). Bodies read their formals by position, so the walk
    // is repeated until no call adds a position; a recursion counter stays still.
    let mut formals = 0u64;
    loop {
        let (found, passed) = pass(ir, free, formals);
        if passed & !formals == 0 {
            return found;
        }
        formals |= passed;
    }
}

/// One walk of [`scan`] with the formals of `formals` moving. Also says at which positions
/// some call passes a value that moves.
fn pass(ir: &IrModel, free: &[usize], formals: u64) -> (u8, u64) {
    const SEEN: u8 = 1;
    const MOVES: u8 = 2;
    let dag = &ir.dag;
    let mut state = vec![0u8; dag.len()];
    // A node is visited twice: first to push its operands, then to combine them.
    let mut stack: Vec<(NodeId, bool)> = ir.f.iter().map(|&id| (id, false)).collect();
    let mut found = 0u8;
    let mut passed = 0u64;
    while let Some((id, ready)) = stack.pop() {
        let at = id.0 as usize;
        if !ready {
            if state[at] & SEEN != 0 {
                continue;
            }
            state[at] |= SEEN;
            stack.push((id, true));
            let op = dag.op(id);
            dag.operands(op, &mut |c| stack.push((c, false)));
            if let Op::Call(u, _) = *op
                && let Some(out) = dag.unit(u).and_then(|u| u.outputs())
            {
                stack.extend(out.iter().map(|&c| (c, false)));
            }
            continue;
        }
        let moves = |c: NodeId| state[c.0 as usize] & MOVES != 0;
        let op = dag.op(id);
        let mut any = match *op {
            Op::Var(_) => true,
            Op::Arg(k) => formals >> k.min(63) & 1 != 0,
            Op::Param(j) => free.contains(&(j as usize)),
            _ => false,
        };
        dag.operands(op, &mut |c| any |= moves(c));
        if let Op::Call(_, list) = *op {
            for (i, &a) in dag.args(list).iter().enumerate() {
                passed |= u64::from(moves(a)) << i.min(63);
            }
        }
        if let Op::Call(u, _) = *op
            && let Some(out) = dag.unit(u).and_then(|u| u.outputs())
        {
            any |= out.iter().any(|&c| moves(c));
        }
        found |= match *op {
            Op::Select(c, ..) | Op::If(c, ..) if moves(c) => IF,
            Op::Call1(Fn1::Sign, a) if moves(a) => SIGN,
            Op::Call1(Fn1::Heav, a) if moves(a) => HEAV,
            Op::Call1(Fn1::Floor, a) if moves(a) => FLR,
            Op::Call1(Fn1::Ceil, a) if moves(a) => CEIL,
            Op::Call2(Fn2::Mod, ..) if any => MOD,
            Op::Call1(Fn1::Abs, a) if moves(a) => KINK,
            Op::Call2(Fn2::Min | Fn2::Max, ..) if any => KINK,
            Op::Cmp(..) | Op::And(..) | Op::Or(..) | Op::Not(_) if any => COMPARISON,
            _ => 0,
        };
        if any {
            state[at] |= MOVES;
        }
    }
    // The condition of an `if` is not named a second time.
    if found & IF != 0 {
        found &= !COMPARISON;
    }
    (found, passed)
}

/// The names of the bits of `mask`, as in "heav", "if and mod" or "sign, heav and ceil".
pub(crate) fn names(mask: u8) -> String {
    let names: Vec<&str> = (0..NAMES.len())
        .filter(|i| mask & (1 << i) != 0)
        .map(|i| NAMES[i])
        .collect();
    match names.split_last() {
        Some((last, [])) => (*last).to_string(),
        Some((last, rest)) => format!("{} and {last}", rest.join(", ")),
        None => String::new(),
    }
}

/// Adds the warning of an equilibrium or fixed point branch whose model has the jumping
/// operations `mask` (SPEC section 2). The branch is computed as if the model were smooth.
pub(crate) fn warn_branch(branch: &mut Branch, mask: u8, map: bool) {
    if mask == 0 {
        return;
    }
    let what = if map {
        "the map"
    } else {
        "the right-hand side"
    };
    let stopped = if branch.stop == StopReason::StepTooSmall {
        "; the run may have stopped at such a jump"
    } else {
        ""
    };
    branch.warnings.push(format!(
        "{what} uses {}, so it may jump where an argument crosses a switching value; the \
         branch is computed as if it were smooth, so check the points on both sides of such a \
         value{stopped}",
        names(mask)
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_names_read_as_a_list() {
        assert_eq!(names(HEAV), "heav");
        assert_eq!(names(IF | MOD), "if and mod");
        assert_eq!(names(SIGN | HEAV | CEIL), "sign, heav and ceil");
        assert_eq!(names(0), "");
    }
}
