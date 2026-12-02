-- ode: x(t+1)=cos(x)
/-
Figure 10.1.3, model cosine_map.ode. See books/strogatz/PROOFS.md, section T7.
The map x ↦ cos x has exactly one fixed point x*. It lies in (0, 1), its
multiplier is −sin x* with 0 < sin x* < 1, and by T7 it is asymptotically
stable. The counting step reuses the 2.2.6 proof for x − cos x.
-/
import StrogatzProofs.Classes.T7
import StrogatzProofs.Figures.F2_2_6

namespace StrogatzProofs.F10_1_3

open Real Set Filter Topology

/-- The map. -/
noncomputable def F (x : ℝ) : ℝ := cos x

/-- Claim (T7, L): F has exactly one fixed point, and it lies in (0, 1). -/
theorem existsUnique_fixed : ∃! x, F x = x := by
  obtain ⟨x, hx, huniq⟩ := F2_2_6.existsUnique_equilibrium
  refine ⟨x, ?_, fun y hy => huniq y ?_⟩
  · simp only [F2_2_6.f] at hx
    simp only [F]
    linarith
  · simp only [F] at hy
    simp only [F2_2_6.f]
    linarith

theorem fixed_mem_Ioo (x : ℝ) (hx : F x = x) : x ∈ Ioo 0 1 := by
  apply F2_2_6.zero_mem_Ioo
  simp only [F] at hx
  simp only [F2_2_6.f]
  linarith

/-- Claim (T7, L): at the fixed point the multiplier is F'(x*) = −sin x*, and
0 < sin x* < 1. -/
theorem multiplier (x : ℝ) (hx : F x = x) :
    HasDerivAt F (-sin x) x ∧ 0 < sin x ∧ sin x < 1 := by
  have h := fixed_mem_Ioo x hx
  refine ⟨hasDerivAt_cos x, sin_pos_of_pos_of_lt_pi h.1 (by linarith [h.2, pi_gt_three]), ?_⟩
  linarith [sin_lt h.1, h.2]

/-- Claim (T7, L): the fixed point is asymptotically stable: for every point
near it, each iterate is at least as close to it as the point is, and the
iterates tend to it. -/
theorem stable (x : ℝ) (hx : F x = x) :
    ∃ δ > 0, ∀ y, |y - x| < δ →
      (∀ n, |F^[n] y - x| ≤ |y - x|) ∧ Tendsto (fun n => F^[n] y) atTop (𝓝 x) := by
  obtain ⟨-, h0, h1⟩ := multiplier x hx
  refine T7.stable (F' := fun y => -sin y) (fun y => hasDerivAt_cos y)
    continuous_sin.neg.continuousAt hx ?_
  rw [abs_neg, abs_of_pos h0]
  exact h1

end StrogatzProofs.F10_1_3
