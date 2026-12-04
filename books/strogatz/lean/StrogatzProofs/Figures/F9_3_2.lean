-- ode: x'=sigma*(y-x)
-- ode: y'=r*x-y-x*z
-- ode: z'=x*y-b*z
/-
Figure 9.3.2, model lorenz.ode. See books/strogatz/PROOFS.md, section T4.
With V = x² + y² + (z − σ − r)², along any solution of the Lorenz field
V'/2 = −σx² − y² − bz² + b(σ + r)z, and for σ, b > 0 and m = min(σ, 1, b/2),
V' ≤ −2mV + b(σ + r)². The comparison step that turns this into a bound on
V(t) and the continuation step are cited, not proved here. The Jacobian is in
Figure 9.5.1.
-/
import Mathlib.Analysis.Calculus.Deriv.Add
import Mathlib.Analysis.Calculus.Deriv.Pow

namespace StrogatzProofs.F9_3_2

/-- The Lyapunov function. -/
def V (σ r x y z : ℝ) : ℝ := x ^ 2 + y ^ 2 + (z - σ - r) ^ 2

/-- Claim (T4, L): along a solution (x, y, z) of the Lorenz field,
V' = 2(−σx² − y² − bz² + b(σ + r)z). -/
theorem lyapunov_deriv (σ r b : ℝ) {x y z : ℝ → ℝ} {t : ℝ}
    (hx : HasDerivAt x (σ * (y t - x t)) t)
    (hy : HasDerivAt y (r * x t - y t - x t * z t) t)
    (hz : HasDerivAt z (x t * y t - b * z t) t) :
    HasDerivAt (fun s => V σ r (x s) (y s) (z s))
      (2 * (-σ * x t ^ 2 - y t ^ 2 - b * z t ^ 2 + b * (σ + r) * z t)) t := by
  have h := ((hx.pow 2).add (hy.pow 2)).add (((hz.sub_const σ).sub_const r).pow 2)
  convert h using 1
  · funext s; simp [V]
  · simp; ring

/-- Claim (T4, L): for σ, b > 0, m = min(σ, 1, b/2) is positive and
2(−σx² − y² − bz² + b(σ + r)z) ≤ −2mV + b(σ + r)². -/
theorem lyapunov_bound (σ r b : ℝ) (hσ : 0 < σ) (hb : 0 < b) (x y z : ℝ) :
    0 < min σ (min 1 (b / 2)) ∧ 2 * (-σ * x ^ 2 - y ^ 2 - b * z ^ 2 + b * (σ + r) * z) ≤
      -2 * min σ (min 1 (b / 2)) * V σ r x y z + b * (σ + r) ^ 2 := by
  set m := min σ (min 1 (b / 2)) with hm
  have h1 : m ≤ σ := min_le_left _ _
  have h2 : m ≤ 1 := (min_le_right _ _).trans (min_le_left _ _)
  have h3 : m ≤ b / 2 := (min_le_right _ _).trans (min_le_right _ _)
  refine ⟨lt_min hσ (lt_min one_pos (by linarith)), ?_⟩
  simp only [V]
  nlinarith [mul_nonneg (sub_nonneg.2 h1) (sq_nonneg x), mul_nonneg (sub_nonneg.2 h2) (sq_nonneg y),
    mul_nonneg (sub_nonneg.2 h3) (sq_nonneg (z - σ - r)), mul_nonneg hb.le (sq_nonneg z)]

end StrogatzProofs.F9_3_2
