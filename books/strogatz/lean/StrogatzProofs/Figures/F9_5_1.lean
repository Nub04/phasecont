-- ode: x'=sigma*(y-x)
-- ode: y'=r*x-y-x*z
-- ode: z'=x*y-b*z
/-
Figure 9.5.1, model lorenz.ode. See books/strogatz/PROOFS.md, section T5.
For the Lorenz field with σ ≠ 0 and b ≠ 0, the equilibria are the origin and
C± = (x, x, r − 1) with x² = b(r − 1). At C± the characteristic polynomial is
λ³ + (σ + b + 1)λ² + b(σ + r)λ + 2bσ(r − 1), so the Hopf condition pq = s
gives r_H = σ(σ + b + 3)/(σ − b − 1). With σ = 10 and b = 8/3, r_H = 470/19,
the roots there are ±iω with ω² = 1760/19 and −41/3.
-/
import StrogatzProofs.Classes.T5
import Mathlib.LinearAlgebra.Matrix.Determinant.Basic
import Mathlib.LinearAlgebra.Matrix.Notation
import Mathlib.Analysis.Calculus.Deriv.Prod
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add

namespace StrogatzProofs.F9_5_1

open Matrix

/-- The Lorenz field. -/
def F (σ r b x y z : ℝ) : Fin 3 → ℝ := ![σ * (y - x), r * x - y - x * z, x * y - b * z]

/-- The Jacobian of the Lorenz field at (x, y, z). -/
def J (σ r b x y z : ℝ) : Matrix (Fin 3) (Fin 3) ℝ :=
  !![-σ, σ, 0; r - z, -1, -x; y, x, -b]

/-- A function c·s + d has derivative c. -/
lemma affine (c d x : ℝ) : HasDerivAt (fun s => c * s + d) c x := by
  simpa using ((hasDerivAt_id x).const_mul c).add_const d

/-- Claim (T5, L): the first column of J is the derivative of F in x. -/
theorem hasDerivAt_x (σ r b x y z : ℝ) :
    HasDerivAt (fun s => F σ r b s y z) (fun i => J σ r b x y z i 0) x := by
  rw [hasDerivAt_pi]
  intro i
  fin_cases i
  · convert affine (-σ) (σ * y) x using 1
    · funext s; simp [F]; ring
    · simp [J]
  · convert affine (r - z) (-y) x using 1
    · funext s; simp [F]; ring
    · simp [J]
  · convert affine y (-(b * z)) x using 1
    · funext s; simp [F]; ring
    · simp [J]

/-- Claim (T5, L): the second column of J is the derivative of F in y. -/
theorem hasDerivAt_y (σ r b x y z : ℝ) :
    HasDerivAt (fun t => F σ r b x t z) (fun i => J σ r b x y z i 1) y := by
  rw [hasDerivAt_pi]
  intro i
  fin_cases i
  · convert affine σ (-(σ * x)) y using 1
    · funext t; simp [F]; ring
    · simp [J]
  · convert affine (-1) (r * x - x * z) y using 1
    · funext t; simp [F]; ring
    · simp [J]
  · convert affine x (-(b * z)) y using 1
    · funext t; simp [F]; ring
    · simp [J]

/-- Claim (T5, L): the third column of J is the derivative of F in z. -/
theorem hasDerivAt_z (σ r b x y z : ℝ) :
    HasDerivAt (fun w => F σ r b x y w) (fun i => J σ r b x y z i 2) z := by
  rw [hasDerivAt_pi]
  intro i
  fin_cases i
  · convert affine 0 (σ * (y - x)) z using 1
    · funext w; simp [F]
    · simp [J]
  · convert affine (-x) (r * x - y) z using 1
    · funext w; simp [F]; ring
    · simp [J]
  · convert affine (-b) (x * y) z using 1
    · funext w; simp [F]; ring
    · simp [J]

/-- Claim (T5, L): with σ ≠ 0 and b ≠ 0 the equilibria are the origin and the
points (x, x, r − 1) with x² = b(r − 1). -/
theorem equilibria (σ r b x y z : ℝ) (hσ : σ ≠ 0) (hb : b ≠ 0) :
    F σ r b x y z = 0 ↔
      (x = 0 ∧ y = 0 ∧ z = 0) ∨ (y = x ∧ z = r - 1 ∧ x ^ 2 = b * (r - 1)) := by
  have e : F σ r b x y z = 0 ↔
      σ * (y - x) = 0 ∧ r * x - y - x * z = 0 ∧ x * y - b * z = 0 := by
    simp only [F, funext_iff, Fin.forall_fin_succ]
    simp
  rw [e]
  constructor
  · rintro ⟨h1, h2, h3⟩
    have hy : y = x := by
      rcases mul_eq_zero.mp h1 with h | h
      · exact absurd h hσ
      · linarith
    subst hy
    have h2' : y * (r - 1 - z) = 0 := by linarith
    rcases mul_eq_zero.mp h2' with h | h
    · subst h
      left
      refine ⟨rfl, rfl, ?_⟩
      have : b * z = 0 := by linarith
      exact (mul_eq_zero.mp this).resolve_left hb
    · right
      have hz : z = r - 1 := by linarith
      subst hz
      refine ⟨rfl, rfl, by linarith⟩
  · rintro (⟨rfl, rfl, rfl⟩ | ⟨rfl, rfl, h⟩)
    · simp
    · refine ⟨by ring, by ring, by linarith⟩

/-- Claim (T5, L): at C± the characteristic polynomial det(λI − J) is
λ³ + (σ + b + 1)λ² + b(σ + r)λ + 2bσ(r − 1). -/
theorem charpoly_at_C (σ r b x : ℝ) (hx : x ^ 2 = b * (r - 1)) (l : ℂ) :
    det (l • (1 : Matrix (Fin 3) (Fin 3) ℂ) - (J σ r b x x (r - 1)).map (↑)) =
      l ^ 3 + (σ + b + 1 : ℝ) * l ^ 2 + (b * (σ + r) : ℝ) * l + (2 * b * σ * (r - 1) : ℝ) := by
  have hx' : (x : ℂ) ^ 2 = b * (r - 1) := by exact_mod_cast hx
  rw [det_fin_three]
  simp [J]
  linear_combination (l + 2 * σ) * hx'

/-- Claim (T5 H, L): with b ≠ 0 and σ − b − 1 ≠ 0, pq = s at C± exactly when
r = σ(σ + b + 3)/(σ − b − 1). -/
theorem hopf_locus (σ r b : ℝ) (hb : b ≠ 0) (hd : σ - b - 1 ≠ 0) :
    (σ + b + 1) * (b * (σ + r)) = 2 * b * σ * (r - 1) ↔
      r = σ * (σ + b + 3) / (σ - b - 1) := by
  rw [eq_div_iff hd]
  constructor
  · intro h
    have : b * (r * (σ - b - 1) - σ * (σ + b + 3)) = 0 := by linarith
    have := (mul_eq_zero.mp this).resolve_left hb
    linarith
  · intro h
    linear_combination (-b) * h

/-- Claim (T5 H, L): with σ = 10 and b = 8/3, r_H = 470/19, and there the
characteristic polynomial at C± is (λ² + 1760/19)(λ + 41/3), so its roots are
±iω with ω² = 1760/19 and −41/3. -/
theorem hopf_point (x : ℝ) (hx : x ^ 2 = 8 / 3 * (470 / 19 - 1)) (l : ℂ) :
    (10 + 8 / 3 + 1 : ℝ) * (8 / 3 * (10 + 470 / 19)) = 2 * (8 / 3) * 10 * (470 / 19 - 1) ∧
      det (l • (1 : Matrix (Fin 3) (Fin 3) ℂ) - (J 10 (470 / 19) (8 / 3) x x (470 / 19 - 1)).map (↑)) =
        (l ^ 2 + (1760 / 19 : ℝ)) * (l + (41 / 3 : ℝ)) := by
  refine ⟨by norm_num, ?_⟩
  rw [charpoly_at_C _ _ _ _ hx]
  push_cast
  ring

end StrogatzProofs.F9_5_1
