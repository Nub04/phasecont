/-
This file must fail to build. It proves a false statement with `sorry` and runs
the audit on it, which shows that the audit catches a `sorry`. It sits outside
the default build target; CI runs it with `lake env lean` and requires a
nonzero exit status.
-/
import StrogatzProofs.AuditTool

theorem sorryFixture : (1 : Nat) = 2 := by
  sorry

audit_axioms sorryFixture
