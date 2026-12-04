-- ode: x'=r*x-x^3
/-
Figure 3.4.2, model pitchfork.ode. See books/strogatz/PROOFS.md, section T5.
For x' = rx − x³, the zeros are the branch x = 0 and the branch x² = r, f_x is
r on the first and −2r on the second, and [f_x f_r] = [0 0] on the zero set
only at the origin, the branch point.
-/
import Mathlib.Analysis.Calculus.Deriv.Pow
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add

namespace StrogatzProofs.F3_4_2

/-- The right-hand side of the model. -/
def f (r x : ℝ) : ℝ := r * x - x ^ 3

/-- f_x, the derivative of `f` in x. -/
def fx (r x : ℝ) : ℝ := r - 3 * x ^ 2

theorem hasDerivAt_f_x (r x : ℝ) : HasDerivAt (fun y => f r y) (fx r x) x := by
  convert ((hasDerivAt_id x).const_mul r).sub (hasDerivAt_pow 3 x) using 1
  · funext y
    simp [f]
  · simp [fx]

/-- f_r, the derivative of `f` in r. -/
def fr (_r x : ℝ) : ℝ := x

theorem hasDerivAt_f_r (r x : ℝ) : HasDerivAt (fun s => f s x) (fr r x) r := by
  convert ((hasDerivAt_id r).mul_const x).sub_const (x ^ 3) using 1
  · funext s
    simp [f]
  · simp [fr]

/-- Claim (T5, L): the zeros of f are the two branches x = 0 and x² = r. -/
theorem zeros (r x : ℝ) : f r x = 0 ↔ x = 0 ∨ x ^ 2 = r := by
  have : f r x = x * (r - x ^ 2) := by simp only [f]; ring
  rw [this, mul_eq_zero, sub_eq_zero, eq_comm (a := r)]

/-- Claim (T5, L): f_x = r on the branch x = 0. -/
theorem fx_trivial (r : ℝ) : fx r 0 = r := by simp [fx]

/-- Claim (T5, L): f_x = −2r on the branch x² = r. -/
theorem fx_nontrivial (r x : ℝ) (hx : x ^ 2 = r) : fx r x = -2 * r := by
  simp only [fx]
  rw [hx]
  ring

/-- Claim (T5 BP, L): on the zero set, f_x = f_r = 0 only at the origin. -/
theorem bp_locus (r x : ℝ) : f r x = 0 ∧ fx r x = 0 ∧ fr r x = 0 ↔ x = 0 ∧ r = 0 := by
  constructor
  · rintro ⟨-, h2, h3⟩
    simp only [fr] at h3
    subst h3
    simpa [fx] using h2
  · rintro ⟨rfl, rfl⟩
    simp [f, fx, fr]

end StrogatzProofs.F3_4_2
