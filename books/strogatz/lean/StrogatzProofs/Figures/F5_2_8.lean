-- ode: x'=y
-- ode: y'=-k*x-c*y
/-
Figure 5.2.8, model damped_oscillator.ode. See books/strogatz/PROOFS.md,
section T2. The model is x' = Ax with A = [0 1; −k −c], so τ = −c, Δ = k and
the eigenvalues solve λ² + cλ + k = 0. With k = 1 the T2 lemmas sort them by
c: real and positive for c < −2, not real with real part −c/2 > 0 for
−2 < c < 0, not real with real part −c/2 < 0 for 0 < c < 2, and real and
negative for c > 2.
-/
import StrogatzProofs.Classes.T2

namespace StrogatzProofs.F5_2_8

open Matrix

/-- The matrix of the model. -/
def A (k c : ℝ) : Matrix (Fin 2) (Fin 2) ℝ := !![0, 1; -k, -c]

/-- Claim (T2, L): the model's right-hand side is A(x, y). -/
theorem field (k c x y : ℝ) : A k c *ᵥ ![x, y] = ![y, -k * x - c * y] := by
  ext i
  fin_cases i <;> simp [A, Matrix.mulVec, dotProduct, Fin.sum_univ_two, sub_eq_add_neg]

/-- Claim (T2, L): τ = −c and Δ = k. -/
theorem trace_det (k c : ℝ) : (A k c).trace = -c ∧ (A k c).det = k := by
  simp [A, Matrix.trace_fin_two_of, Matrix.det_fin_two_of]

/-- Claim (T2, L): over ℂ, det(A − zI) = z² + cz + k, so the eigenvalues are
the roots of z² + cz + k. -/
theorem charpoly (k c : ℝ) (z : ℂ) :
    ((A k c).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det =
      z ^ 2 + c * z + k := by
  have e : (A k c).map (fun t : ℝ => (t : ℂ)) = !![0, 1; -(k : ℂ), -(c : ℂ)] := by
    ext i j
    fin_cases i <;> fin_cases j <;> simp [A]
  rw [e, T2.charpoly, Matrix.trace_fin_two_of, Matrix.det_fin_two_of]
  ring

/-- With k = 1, z² + cz + 1 = 0 is λ² − τλ + Δ = 0 for τ = −c and Δ = 1. -/
theorem root_form {c : ℝ} {z : ℂ} (h : z ^ 2 + c * z + 1 = 0) :
    z ^ 2 - ((-c : ℝ) : ℂ) * z + ((1 : ℝ) : ℂ) = 0 := by
  push_cast
  linear_combination h

/-- Claim (T2, L): with k = 1 and c < −2 the eigenvalues are real and positive
(unstable node). -/
theorem unstable_node {c : ℝ} (hc : c < -2) {z : ℂ} (h : z ^ 2 + c * z + 1 = 0) :
    z.im = 0 ∧ 0 < z.re := by
  obtain ⟨him, hpos⟩ := T2.node (τ := -c) one_pos (by nlinarith) (root_form h)
  exact ⟨him, by nlinarith⟩

/-- Claim (T2, L): with k = 1 and −2 < c < 0 the eigenvalues are not real and
have real part −c/2 > 0 (unstable spiral). -/
theorem unstable_spiral {c : ℝ} (hc1 : -2 < c) (hc2 : c < 0) {z : ℂ}
    (h : z ^ 2 + c * z + 1 = 0) : z.im ≠ 0 ∧ z.re = -c / 2 ∧ 0 < z.re := by
  obtain ⟨him, hre⟩ := T2.spiral (τ := -c) (Δ := 1) (by nlinarith) (root_form h)
  exact ⟨him, hre, by linarith⟩

/-- Claim (T2, L): with k = 1 and 0 < c < 2 the eigenvalues are not real and
have real part −c/2 < 0 (stable spiral). -/
theorem stable_spiral {c : ℝ} (hc1 : 0 < c) (hc2 : c < 2) {z : ℂ}
    (h : z ^ 2 + c * z + 1 = 0) : z.im ≠ 0 ∧ z.re = -c / 2 ∧ z.re < 0 := by
  obtain ⟨him, hre⟩ := T2.spiral (τ := -c) (Δ := 1) (by nlinarith) (root_form h)
  exact ⟨him, hre, by linarith⟩

/-- Claim (T2, L): with k = 1 and c > 2 the eigenvalues are real and negative
(stable node). -/
theorem stable_node {c : ℝ} (hc : 2 < c) {z : ℂ} (h : z ^ 2 + c * z + 1 = 0) :
    z.im = 0 ∧ z.re < 0 := by
  obtain ⟨him, hpos⟩ := T2.node (τ := -c) one_pos (by nlinarith) (root_form h)
  exact ⟨him, by nlinarith⟩

end StrogatzProofs.F5_2_8
