-- ode: x'=h+r*x-x^3
/-
Figure 3.6.2, model imperfect.ode. See books/strogatz/PROOFS.md, section T5.
For x' = h + rx − x³, the folds (f = f_x = 0) lie on r = 3x², h = −2x³, so
27h² = 4r³, and the only point where f_xx = 0 as well is the cusp at the
origin.
-/
import Mathlib.Analysis.Calculus.Deriv.Pow
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add

namespace StrogatzProofs.F3_6_2

/-- The right-hand side of the model. -/
def f (h r x : ℝ) : ℝ := h + r * x - x ^ 3

/-- f_x, the derivative of `f` in x. -/
def fx (r x : ℝ) : ℝ := r - 3 * x ^ 2

theorem hasDerivAt_f (h r x : ℝ) : HasDerivAt (fun y => f h r y) (fx r x) x := by
  have h1 := ((hasDerivAt_id x).const_mul r).const_add h
  have h2 := hasDerivAt_pow 3 x
  convert h1.sub h2 using 1
  · funext y
    simp [f]
  · simp [fx]

/-- f_xx, the derivative of `fx` in x. -/
def fxx (x : ℝ) : ℝ := -6 * x

theorem hasDerivAt_fx (r x : ℝ) : HasDerivAt (fun y => fx r y) (fxx x) x := by
  have h2 := (hasDerivAt_pow 2 x).const_mul 3
  convert (hasDerivAt_const x r).sub h2 using 1
  · funext y
    simp [fx]
  · simp [fxx]
    ring

/-- Claim (T5 LP, L): f = f_x = 0 exactly on r = 3x², h = −2x³. -/
theorem fold_locus (h r x : ℝ) :
    f h r x = 0 ∧ fx r x = 0 ↔ r = 3 * x ^ 2 ∧ h = -2 * x ^ 3 := by
  simp only [f, fx]
  constructor
  · rintro ⟨h1, h2⟩
    have hr : r = 3 * x ^ 2 := by linarith
    refine ⟨hr, ?_⟩
    subst hr
    linarith
  · rintro ⟨rfl, rfl⟩
    constructor <;> ring

/-- Claim (T5 LP, L): on the fold curve, 27h² = 4r³. -/
theorem fold_curve (h r x : ℝ) (hf : f h r x = 0) (hfx : fx r x = 0) :
    27 * h ^ 2 = 4 * r ^ 3 := by
  obtain ⟨rfl, rfl⟩ := (fold_locus h r x).mp ⟨hf, hfx⟩
  ring

/-- Claim (T5 CP, L): f = f_x = f_xx = 0 only at (x, h, r) = (0, 0, 0). -/
theorem cusp (h r x : ℝ) :
    f h r x = 0 ∧ fx r x = 0 ∧ fxx x = 0 ↔ x = 0 ∧ h = 0 ∧ r = 0 := by
  constructor
  · rintro ⟨h1, h2, h3⟩
    have hx : x = 0 := by simp only [fxx] at h3; linarith
    obtain ⟨hr, hh⟩ := (fold_locus h r x).mp ⟨h1, h2⟩
    subst hx
    refine ⟨rfl, ?_, ?_⟩ <;> simp_all
  · rintro ⟨rfl, rfl, rfl⟩
    simp [f, fx, fxx]

end StrogatzProofs.F3_6_2
