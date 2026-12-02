-- ode: x'=x*(3-x-2*y)
-- ode: y'=y*(2-x-y)
/-
Figure 6.4.7, model rabbits_sheep.ode. See books/strogatz/PROOFS.md, sections
T2 and T3. The equilibria are exactly (0,0), (0,2), (3,0) and (1,1). The
Jacobian is J = [3 − 2x − 2y, −2x; −y, 2 − x − 2y], and its eigenvalues are
2 and 3 at (0,0), −2 and −1 at (0,2), −3 and −1 at (3,0), and −1 ± √2 at
(1,1). So all four are hyperbolic. The topological equivalence of the flow to
its linearization (Hartman-Grobman) is cited, not proved here.
-/
import StrogatzProofs.Classes.T2
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add

namespace StrogatzProofs.F6_4_7

open Matrix

/-- x' of the model. -/
def f (x y : ℝ) : ℝ := x * (3 - x - 2 * y)

/-- y' of the model. -/
def g (x y : ℝ) : ℝ := y * (2 - x - y)

/-- The Jacobian of (f, g). -/
def J (x y : ℝ) : Matrix (Fin 2) (Fin 2) ℝ := !![3 - 2 * x - 2 * y, -2 * x; -y, 2 - x - 2 * y]

/-- Claim (T3, L): f = g = 0 exactly at (0,0), (0,2), (3,0) and (1,1). -/
theorem equilibria (x y : ℝ) :
    f x y = 0 ∧ g x y = 0 ↔
      (x = 0 ∧ y = 0) ∨ (x = 0 ∧ y = 2) ∨ (x = 3 ∧ y = 0) ∨ (x = 1 ∧ y = 1) := by
  simp only [f, g]
  constructor
  · rintro ⟨h1, h2⟩
    rcases mul_eq_zero.mp h1 with hx | hx <;> rcases mul_eq_zero.mp h2 with hy | hy
    · exact Or.inl ⟨hx, hy⟩
    · exact Or.inr (Or.inl ⟨hx, by linarith⟩)
    · exact Or.inr (Or.inr (Or.inl ⟨by linarith, hy⟩))
    · exact Or.inr (Or.inr (Or.inr ⟨by linarith, by linarith⟩))
  · rintro (⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩) <;> norm_num

/-- Claim (T3, L): the partial derivatives of f and g are the entries of J. -/
theorem jacobian (x y : ℝ) :
    HasDerivAt (fun u => f u y) (J x y 0 0) x ∧ HasDerivAt (fun v => f x v) (J x y 0 1) y ∧
      HasDerivAt (fun u => g u y) (J x y 1 0) x ∧ HasDerivAt (fun v => g x v) (J x y 1 1) y := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · have h := (hasDerivAt_id x).mul (((hasDerivAt_id x).const_sub 3).sub_const (2 * y))
    convert h using 1
    · funext u; simp [f]
    · simp [J]; ring
  · have h := ((hasDerivAt_id y).const_mul 2).const_sub (3 - x) |>.const_mul x
    convert h using 1
    · funext v; simp [f]
    · simp [J]; ring
  · have h := ((hasDerivAt_id x).const_sub (2 : ℝ)).sub_const y |>.const_mul y
    convert h using 1
    · funext u; simp [g]
    · simp [J]
  · have h := (hasDerivAt_id y).mul (((hasDerivAt_id y).const_sub (2 - x)))
    convert h using 1
    · funext v; simp [g]
    · simp [J]; ring

/-- Claim (T3, L): at (0,0) the eigenvalues of J are 2 and 3. -/
theorem eig_00 (z : ℂ) :
    ((J 0 0).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
      z = (2 : ℝ) ∨ z = (3 : ℝ) := by
  have e : J 0 0 = !![3, 0; 0, 2] := by ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  rw [e]
  exact T2.eig_iff (by norm_num) (by norm_num) z

/-- Claim (T3, L): at (0,2) the eigenvalues of J are −2 and −1. -/
theorem eig_02 (z : ℂ) :
    ((J 0 2).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
      z = (-2 : ℝ) ∨ z = (-1 : ℝ) := by
  have e : J 0 2 = !![-1, 0; -2, -2] := by ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  rw [e]
  exact T2.eig_iff (by norm_num) (by norm_num) z

/-- Claim (T3, L): at (3,0) the eigenvalues of J are −3 and −1. -/
theorem eig_30 (z : ℂ) :
    ((J 3 0).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
      z = (-3 : ℝ) ∨ z = (-1 : ℝ) := by
  have e : J 3 0 = !![-3, -6; 0, -1] := by ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  rw [e]
  exact T2.eig_iff (by norm_num) (by norm_num) z

/-- Claim (T3, L): at (1,1), τ = −2 and Δ = −1, the eigenvalues of J are
−1 + √2 > 0 and −1 − √2 < 0, so (1,1) is a saddle of the linearization. -/
theorem eig_11 (z : ℂ) :
    (((J 1 1).trace = -2 ∧ (J 1 1).det = -1) ∧
      (((J 1 1).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
        z = (-1 + √2 : ℝ) ∨ z = (-1 - √2 : ℝ))) ∧
      0 < -1 + √2 ∧ -1 - √2 < 0 := by
  have e : J 1 1 = !![-1, -2; -1, -1] := by ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  have h2 : √2 ^ 2 = 2 := Real.sq_sqrt (by norm_num)
  have h1 : 1 < √2 := by
    rw [show (1 : ℝ) = √1 by simp]
    exact Real.sqrt_lt_sqrt (by norm_num) (by norm_num)
  have hz := T2.eig_iff (a := -1) (b := -2) (c := -1) (d := -1) (p := -1 + √2) (q := -1 - √2)
    (by ring) (by linear_combination h2) z
  rw [e]
  exact ⟨⟨⟨by norm_num [Matrix.trace_fin_two_of], by norm_num [Matrix.det_fin_two_of]⟩, hz⟩,
    by linarith, by linarith⟩

end StrogatzProofs.F6_4_7
