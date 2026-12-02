/-
The axiom audit. It lists every theorem that books/strogatz/manifest.json
names in a `lean` list and fails the build if one of them uses an axiom other
than `propext`, `Classical.choice` and `Quot.sound`.
-/
import StrogatzProofs.AuditTool
import StrogatzProofs.Figures.F2_2_6
import StrogatzProofs.Figures.F3_4_2
import StrogatzProofs.Figures.F3_6_2
import StrogatzProofs.Figures.F5_2_8
import StrogatzProofs.Figures.F6_4_7
import StrogatzProofs.Figures.F8_3_4
import StrogatzProofs.Figures.F8_4_3
import StrogatzProofs.Figures.F9_3_2
import StrogatzProofs.Figures.F9_5_1
import StrogatzProofs.Figures.F10_1_3
import StrogatzProofs.Figures.F10_3_4

audit_axioms
  StrogatzProofs.F2_2_6.existsUnique_equilibrium
  StrogatzProofs.F2_2_6.deriv_pos_at_equilibrium
  StrogatzProofs.F2_2_6.zero_mem_Ioo
  StrogatzProofs.F3_4_2.hasDerivAt_f_x
  StrogatzProofs.F3_4_2.hasDerivAt_f_r
  StrogatzProofs.F3_4_2.zeros
  StrogatzProofs.F3_4_2.fx_trivial
  StrogatzProofs.F3_4_2.fx_nontrivial
  StrogatzProofs.F3_4_2.bp_locus
  StrogatzProofs.F3_6_2.hasDerivAt_f
  StrogatzProofs.F3_6_2.hasDerivAt_fx
  StrogatzProofs.F3_6_2.fold_locus
  StrogatzProofs.F3_6_2.fold_curve
  StrogatzProofs.F3_6_2.cusp
  StrogatzProofs.F5_2_8.field
  StrogatzProofs.F5_2_8.trace_det
  StrogatzProofs.F5_2_8.charpoly
  StrogatzProofs.F5_2_8.root_form
  StrogatzProofs.F5_2_8.unstable_node
  StrogatzProofs.F5_2_8.unstable_spiral
  StrogatzProofs.F5_2_8.stable_spiral
  StrogatzProofs.F5_2_8.stable_node
  StrogatzProofs.F6_4_7.equilibria
  StrogatzProofs.F6_4_7.jacobian
  StrogatzProofs.F6_4_7.eig_00
  StrogatzProofs.F6_4_7.eig_02
  StrogatzProofs.F6_4_7.eig_30
  StrogatzProofs.F6_4_7.eig_11
  StrogatzProofs.F8_3_4.equilibrium
  StrogatzProofs.F8_3_4.hasDerivAt_f_x
  StrogatzProofs.F8_3_4.hasDerivAt_f_y
  StrogatzProofs.F8_3_4.hasDerivAt_g_x
  StrogatzProofs.F8_3_4.hasDerivAt_g_y
  StrogatzProofs.F8_3_4.tr_det
  StrogatzProofs.F8_3_4.hopf_curve
  StrogatzProofs.F8_3_4.hopf_point
  StrogatzProofs.F8_4_3.equilibria
  StrogatzProofs.F8_4_3.jacobian
  StrogatzProofs.F8_4_3.trace_det_10
  StrogatzProofs.F8_4_3.hopf_10
  StrogatzProofs.F8_4_3.saddle_00
  StrogatzProofs.F9_3_2.lyapunov_deriv
  StrogatzProofs.F9_3_2.lyapunov_bound
  StrogatzProofs.F9_5_1.hasDerivAt_x
  StrogatzProofs.F9_5_1.hasDerivAt_y
  StrogatzProofs.F9_5_1.hasDerivAt_z
  StrogatzProofs.F9_5_1.equilibria
  StrogatzProofs.F9_5_1.charpoly_at_C
  StrogatzProofs.F9_5_1.hopf_locus
  StrogatzProofs.F9_5_1.hopf_point
  StrogatzProofs.F10_1_3.existsUnique_fixed
  StrogatzProofs.F10_1_3.fixed_mem_Ioo
  StrogatzProofs.F10_1_3.multiplier
  StrogatzProofs.F10_1_3.stable
  StrogatzProofs.F10_3_4.hasDerivAt_F
  StrogatzProofs.F10_3_4.fixed_points
  StrogatzProofs.F10_3_4.mult_zero
  StrogatzProofs.F10_3_4.mult_xs
  StrogatzProofs.F10_3_4.bp
  StrogatzProofs.F10_3_4.pd
  StrogatzProofs.F10_3_4.second_iterate
  StrogatzProofs.F10_3_4.Q_root_period_two
  StrogatzProofs.F10_3_4.vieta
  StrogatzProofs.F10_3_4.cycle_multiplier
  StrogatzProofs.F10_3_4.cycle_pd
  StrogatzProofs.F10_3_4.Q_at_xs
  StrogatzProofs.F10_3_4.Q_discrim
  StrogatzProofs.F10_3_4.two_roots
  StrogatzProofs.F10_3_4.Q_at_three
  StrogatzProofs.F10_3_4.flip_test_xs
  StrogatzProofs.F10_3_4.hasDerivAt_F2
  StrogatzProofs.F10_3_4.Q_F
  StrogatzProofs.F10_3_4.two_cycle
