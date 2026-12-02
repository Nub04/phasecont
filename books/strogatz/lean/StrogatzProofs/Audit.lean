/-
The axiom audit. It lists every theorem that books/strogatz/manifest.json
names in a `lean` list and fails the build if one of them uses an axiom other
than `propext`, `Classical.choice` and `Quot.sound`.
-/
import StrogatzProofs.AuditTool
import StrogatzProofs.Figures.F2_2_6

audit_axioms
  StrogatzProofs.F2_2_6.existsUnique_equilibrium
  StrogatzProofs.F2_2_6.deriv_pos_at_equilibrium
