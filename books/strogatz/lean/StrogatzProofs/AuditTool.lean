/-
The `audit_axioms` command. For each named theorem it collects the axioms the
proof depends on and fails if any lies outside `propext`, `Classical.choice`
and `Quot.sound`. A proof that uses `sorry` depends on `sorryAx`, so it fails.
-/
import Lean

namespace StrogatzProofs

open Lean Elab Command

/-- The axioms a proof may use: Lean's standard three. -/
def allowedAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- `audit_axioms a b c` fails if theorem `a`, `b` or `c` uses another axiom. -/
elab "audit_axioms " ids:ident* : command => do
  for id in ids do
    let n ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
    let axs ← Lean.collectAxioms n
    let bad := axs.filter (fun a => !allowedAxioms.contains a)
    unless bad.isEmpty do
      throwErrorAt id m!"{n} depends on axioms outside the allowed set: {bad.toList}"
    logInfo m!"{n}: axioms {axs.toList}"

end StrogatzProofs
