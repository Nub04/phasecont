/-
T1: equilibria of a one-dimensional flow x' = f(x). See books/strogatz/PROOFS.md,
section T1. This file proves the counting step the figure files use: a
continuous function that is strictly increasing on [a, b], changes sign there,
and has no zero outside [a, b] has exactly one zero.
-/
import Mathlib.Topology.Order.IntermediateValue
import Mathlib.Topology.Instances.Real.Lemmas

namespace StrogatzProofs.T1

open Set

theorem existsUnique_zero {f : ℝ → ℝ} {a b : ℝ} (hab : a ≤ b)
    (hc : ContinuousOn f (Icc a b)) (ha : f a < 0) (hb : 0 < f b)
    (hm : StrictMonoOn f (Icc a b)) (hout : ∀ x, f x = 0 → x ∈ Icc a b) :
    ∃! x, f x = 0 := by
  obtain ⟨x, hx, hfx⟩ := intermediate_value_Icc hab hc ⟨ha.le, hb.le⟩
  refine ⟨x, hfx, fun y hy => ?_⟩
  exact hm.injOn (hout y hy) hx (hy.trans hfx.symm)

end StrogatzProofs.T1
