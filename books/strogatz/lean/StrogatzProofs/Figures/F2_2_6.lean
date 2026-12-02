-- ode: x'=x-cos(x)
/-
Figure 2.2.6, model cosine_flow.ode. See books/strogatz/PROOFS.md, section T1.
The flow x' = x - cos x has exactly one equilibrium, it lies in (0, 1), and
the derivative 1 + sin x of the right-hand side is positive there.
-/
import StrogatzProofs.Classes.T1
import Mathlib.Analysis.SpecialFunctions.Trigonometric.Deriv
import Mathlib.Analysis.SpecialFunctions.Trigonometric.Bounds
import Mathlib.Analysis.Calculus.Deriv.MeanValue
import Mathlib.Analysis.Real.Pi.Bounds

namespace StrogatzProofs.F2_2_6

open Real Set

/-- The right-hand side of the model. -/
noncomputable def f (x : ℝ) : ℝ := x - cos x

theorem hasDerivAt_f (x : ℝ) : HasDerivAt f (1 + sin x) x := by
  have h := (hasDerivAt_id x).sub (hasDerivAt_cos x)
  convert h using 1
  · funext y
    simp [f]
  · ring

/-- Every zero of `f` lies in (0, 1). -/
theorem zero_mem_Ioo (x : ℝ) (hx : f x = 0) : x ∈ Ioo 0 1 := by
  have hcx : x = cos x := by simp only [f] at hx; linarith
  constructor
  · by_contra h
    replace h := not_lt.mp h
    rcases lt_or_ge x (-1) with h1 | h1
    · have := neg_one_le_cos x
      linarith
    · have : 0 < cos x := by
        apply cos_pos_of_mem_Ioo
        constructor <;> linarith [pi_gt_three]
      linarith
  · by_contra h
    replace h := not_lt.mp h
    have h1 : cos 1 ≤ 5 / 9 := cos_one_le
    rcases eq_or_lt_of_le h with h2 | h2
    · rw [← h2] at hcx
      linarith
    · have := cos_le_one x
      linarith

theorem strictMonoOn_f : StrictMonoOn f (Icc 0 1) := by
  apply strictMonoOn_of_deriv_pos (convex_Icc 0 1)
  · exact (continuous_id.sub continuous_cos).continuousOn
  · intro x hx
    rw [interior_Icc] at hx
    rw [(hasDerivAt_f x).deriv]
    have : 0 < sin x := sin_pos_of_pos_of_lt_pi hx.1 (by linarith [hx.2, pi_gt_three])
    linarith

/-- Claim (T1, L): the flow has exactly one equilibrium. -/
theorem existsUnique_equilibrium : ∃! x, f x = 0 := by
  apply T1.existsUnique_zero (a := 0) (b := 1) zero_le_one
  · exact (continuous_id.sub continuous_cos).continuousOn
  · simp [f]
  · have : cos 1 ≤ 5 / 9 := cos_one_le
    simp only [f]
    linarith
  · exact strictMonoOn_f
  · intro x hx
    exact Ioo_subset_Icc_self (zero_mem_Ioo x hx)

/-- Claim (T1, L): at the equilibrium, f'(x*) = 1 + sin x* > 0. -/
theorem deriv_pos_at_equilibrium (x : ℝ) (hx : f x = 0) :
    HasDerivAt f (1 + sin x) x ∧ 0 < 1 + sin x := by
  refine ⟨hasDerivAt_f x, ?_⟩
  have h := zero_mem_Ioo x hx
  have : 0 < sin x := sin_pos_of_pos_of_lt_pi h.1 (by linarith [h.2, pi_gt_three])
  linarith

end StrogatzProofs.F2_2_6
