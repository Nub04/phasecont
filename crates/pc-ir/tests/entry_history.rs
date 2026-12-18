//! The expression of an entry does not depend on which entries were built before it.
//!
//! A model that keeps compiled entries across runs (the JIT cache of a `Lowered` model) gets
//! the code of an entry from an earlier run, and a run that lowers the entry itself starts
//! from a DAG that holds different nodes. The two must agree, or the code that a run reads
//! from the cache would not be the code the run would have built. Node ids differ with the
//! order of requests, so the test compares the shape of each output: its operator and
//! constants, and the shapes of its operands, with no id in it.

use pc_ir::dag::{Dag, NodeId, Op};
use pc_ir::{EntryKind, IrModel, Slot, lower};
use pc_ode::{MapLoader, Severity, SourceMap, load};
use std::collections::HashMap;

fn model(src: &str) -> IrModel {
    let mut map = SourceMap::new();
    let top = map.add("t.ode", src);
    let l = load(top, &mut map, &mut MapLoader::new());
    assert!(
        l.diagnostics.iter().all(|d| d.severity != Severity::Error),
        "{:?}",
        l.diagnostics
    );
    lower(&l.expanded, &l.info).unwrap_or_else(|e| panic!("{e:?}"))
}

fn fnv(h: u64, bytes: &[u8]) -> u64 {
    bytes.iter().fold(h, |h, &b| {
        (h ^ u64::from(b)).wrapping_mul(0x0000_0100_0000_01B3)
    })
}

/// Hashes the trees of a DAG with no node id and no unit id in them: the debug text of the
/// operator with every `NodeId(k)` replaced by the shape of node `k`, and a call replaced by
/// the name, sizes and body shape of its unit and the shapes of its arguments. A unit that
/// reaches itself gives a fixed value for the inner visit.
struct Shaper<'a> {
    dag: &'a Dag,
    nodes: HashMap<NodeId, u64>,
    units: HashMap<u32, u64>,
}

const IN_PROGRESS: u64 = 0x00DD_BA11;

impl<'a> Shaper<'a> {
    fn new(dag: &'a Dag) -> Shaper<'a> {
        Shaper {
            dag,
            nodes: HashMap::new(),
            units: HashMap::new(),
        }
    }

    fn unit(&mut self, u: u32) -> u64 {
        if let Some(&h) = self.units.get(&u) {
            return h;
        }
        self.units.insert(u, IN_PROGRESS);
        let un = self.dag.unit(u).expect("a unit of the DAG");
        let mut h = fnv(0xCBF2_9CE4_8422_2325, un.name.as_bytes());
        h = fnv(h, &un.arity.to_le_bytes());
        h = fnv(h, &un.nout.to_le_bytes());
        for &o in un.outputs().unwrap_or(&[]) {
            h = fnv(h, &self.shape(o).to_le_bytes());
        }
        self.units.insert(u, h);
        h
    }

    fn shape(&mut self, id: NodeId) -> u64 {
        if let Some(&h) = self.nodes.get(&id) {
            return h;
        }
        let dag = self.dag;
        let op = *dag.op(id);
        let mut kids = Vec::new();
        dag.operands(&op, &mut |c| kids.push(c));
        let mut out = String::new();
        if let Op::Call(u, _) = op {
            out.push_str(&format!("Call<{:016x}>", self.unit(u)));
        } else {
            // Replace the ids in the order that they appear in the text, which is the
            // operand order.
            let text = format!("{op:?}");
            let mut rest = text.as_str();
            let mut it = kids.iter().copied();
            while let Some(at) = rest.find("NodeId(") {
                out.push_str(&rest[..at]);
                let close = rest[at..].find(')').expect("closing parenthesis") + at;
                let child = it.next().expect("an operand for every id in the text");
                out.push_str(&format!("<{:016x}>", self.shape(child)));
                rest = &rest[close + 1..];
            }
            out.push_str(rest);
            assert!(
                it.next().is_none(),
                "an operand that the text does not show: {op:?}"
            );
            let h = fnv(0xCBF2_9CE4_8422_2325, out.as_bytes());
            self.nodes.insert(id, h);
            return h;
        }
        for c in kids {
            out.push_str(&format!("+<{:016x}>", self.shape(c)));
        }
        let h = fnv(0xCBF2_9CE4_8422_2325, out.as_bytes());
        self.nodes.insert(id, h);
        h
    }
}

/// The shapes of the outputs of `kind` on `ir`, built after `before` on the same model.
fn shapes_after(src: &str, before: &[EntryKind], kind: &EntryKind) -> Vec<u64> {
    let mut ir = model(src);
    for k in before {
        ir.entry(k)
            .unwrap_or_else(|e| panic!("{k:?} before {kind:?}: {e:?}"));
    }
    let e = ir.entry(kind).unwrap_or_else(|e| panic!("{kind:?}: {e:?}"));
    let mut s = Shaper::new(&ir.dag);
    e.outputs.iter().map(|&o| s.shape(o)).collect()
}

fn kinds() -> Vec<EntryKind> {
    vec![
        EntryKind::F,
        EntryKind::Aux,
        EntryKind::JacU,
        EntryKind::JacP,
        EntryKind::Dir(vec![Slot::U]),
        EntryKind::Dir(vec![Slot::U, Slot::U]),
        EntryKind::Dir(vec![Slot::Full, Slot::P]),
        EntryKind::Dir(vec![Slot::U, Slot::P, Slot::Full]),
    ]
}

/// Smooth and nonsmooth right sides, a table and a call, so that the derivative rules with
/// guards (`ZMul`, `ZDiv`), the clamps and the call units are all in the comparison.
const MODELS: [&str; 4] = [
    "par a=1.3, b=0.7\ninit x=0.4, y=0.3\naux s=x*y+a\n\
     x'=a*x*y-x^3+b*y^2-x\ny'=x^2*y-y^4+a*b*x\ndone\n",
    "par a=2, c=0.5\ntable h % 5 -2 2 t^2+sin(t)\ninit x=0.5, y=0.2\n\
     aux s=h(x)+c*y\nx'=-a*x+h(y)+c\ny'=x-y^3+h(x)*c\ndone\n",
    "par a=1.5, k=3\ninit x=0.5, y=0.2\nx'=a*tanh(x)/(1+y^2)+exp(-x*y)+sqrt(1+x^2)\n\
     y'=min(x,y)*abs(y)-a*max(x,0)+atan2(x,1+y^2)\ndone\n",
    "par k=3\nsum(n)=if(n<1)then(0)else(n+sum(n-1))\ninit x=0.5\n\
     x'=sum(k)*x-x^2\ndone\n",
];

#[test]
fn an_entry_has_the_same_shape_alone_and_after_any_other_entries() {
    for src in MODELS {
        for kind in kinds() {
            // Models with one state take only some directions; skip a kind that the model
            // refuses when it is built alone, and compare the rest.
            let mut probe = model(src);
            if probe.entry(&kind).is_err() {
                continue;
            }
            let alone = shapes_after(src, &[], &kind);
            let others: Vec<EntryKind> = kinds().into_iter().filter(|k| *k != kind).collect();
            let mut forward = others.clone();
            forward.retain(|k| model(src).entry(k).is_ok());
            let mut backward = forward.clone();
            backward.reverse();
            let mut rotated = forward.clone();
            rotated.rotate_left(forward.len() / 2);
            for order in [&forward, &backward, &rotated] {
                assert_eq!(
                    shapes_after(src, order, &kind),
                    alone,
                    "{kind:?} after {order:?} on\n{src}"
                );
            }
        }
    }
}

#[test]
fn the_shape_hash_tells_different_expressions_apart() {
    // A guard against a test that compares nothing: two kinds of one model differ, and one
    // kind of two models differs.
    let src = MODELS[0];
    let f = shapes_after(src, &[], &EntryKind::F);
    let ju = shapes_after(src, &[], &EntryKind::JacU);
    assert_ne!(f, ju);
    assert_ne!(f, shapes_after(MODELS[2], &[], &EntryKind::F));
    assert!(f.iter().all(|&h| h != 0));
}
