/-
T2: classification of linear planar systems. See books/strogatz/PROOFS.md,
section T2. For A = [a b; c d] with τ = tr A and Δ = det A, this file proves
det(A − λI) = λ² − τλ + Δ over any commutative ring, that the eigenvalues are
p and q when τ = p + q and Δ = pq, and sorts the complex
roots of λ² − τλ + Δ by the signs of Δ, τ and τ² − 4Δ: with Δ < 0 they are real
and one is positive and one negative (saddle), with Δ > 0 and τ² > 4Δ they are
real with the sign of τ (node), and with τ² < 4Δ they are not real and have
real part τ/2 (spiral). That the signs of the real parts decide stability is
not proved here (label H).
-/
import Mathlib.LinearAlgebra.Matrix.Determinant.Basic
import Mathlib.LinearAlgebra.Matrix.Trace
import Mathlib.Analysis.Complex.Basic
import Mathlib.Analysis.Real.Sqrt

namespace StrogatzProofs.T2

open Matrix

/-- det(A − λI) = λ² − τλ + Δ for A = [a b; c d]. -/
theorem charpoly {R : Type*} [CommRing R] (a b c d l : R) :
    (!![a, b; c, d] - l • (1 : Matrix (Fin 2) (Fin 2) R)).det =
      l ^ 2 - (!![a, b; c, d]).trace * l + (!![a, b; c, d]).det := by
  rw [Matrix.det_fin_two, Matrix.det_fin_two_of, Matrix.trace_fin_two_of]
  simp
  ring

/-- If a + d = p + q and ad − bc = pq, the complex eigenvalues of
A = [a b; c d] are exactly p and q: det(A − zI) = 0 ⇔ z = p or z = q. -/
theorem eig_iff {a b c d p q : ℝ} (hτ : a + d = p + q) (hΔ : a * d - b * c = p * q) (z : ℂ) :
    ((!![a, b; c, d]).map (fun t : ℝ => (t : ℂ)) - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
      z = p ∨ z = q := by
  have e : (!![a, b; c, d]).map (fun t : ℝ => (t : ℂ)) = !![(a : ℂ), b; c, d] := by
    ext i j
    fin_cases i <;> fin_cases j <;> simp
  have hτ' : (a : ℂ) + d = p + q := by exact_mod_cast hτ
  have hΔ' : (a : ℂ) * d - b * c = p * q := by exact_mod_cast hΔ
  rw [e, charpoly, Matrix.trace_fin_two_of, Matrix.det_fin_two_of]
  have f : z ^ 2 - ((a : ℂ) + d) * z + ((a : ℂ) * d - b * c) = (z - p) * (z - q) := by
    linear_combination (-z) * hτ' + hΔ'
  rw [f, mul_eq_zero, sub_eq_zero, sub_eq_zero]

/-- The real and imaginary parts of z² − τz + Δ = 0. -/
theorem root_parts {τ Δ : ℝ} {z : ℂ} (h : z ^ 2 - τ * z + Δ = 0) :
    z.re ^ 2 - z.im ^ 2 - τ * z.re + Δ = 0 ∧ z.im * (2 * z.re - τ) = 0 := by
  have h1 := congrArg Complex.re h
  have h2 := congrArg Complex.im h
  simp only [pow_two, Complex.sub_re, Complex.add_re, Complex.mul_re, Complex.ofReal_re,
    Complex.ofReal_im, Complex.zero_re, Complex.sub_im, Complex.add_im, Complex.mul_im,
    Complex.zero_im] at h1 h2
  constructor
  · linear_combination h1
  · linear_combination h2

/-- A root that is not real has real part τ/2 and imaginary part squared
Δ − τ²/4. -/
theorem nonreal_root {τ Δ : ℝ} {z : ℂ} (h : z ^ 2 - τ * z + Δ = 0) (him : z.im ≠ 0) :
    z.re = τ / 2 ∧ z.im ^ 2 = Δ - τ ^ 2 / 4 := by
  obtain ⟨h1, h2⟩ := root_parts h
  have hre : z.re = τ / 2 := by
    have := (mul_eq_zero.mp h2).resolve_left him
    linarith
  refine ⟨hre, ?_⟩
  rw [hre] at h1
  linarith

/-- Spiral: if τ² < 4Δ, every root of λ² − τλ + Δ is not real and has real
part τ/2. -/
theorem spiral {τ Δ : ℝ} (hd : τ ^ 2 < 4 * Δ) {z : ℂ} (h : z ^ 2 - τ * z + Δ = 0) :
    z.im ≠ 0 ∧ z.re = τ / 2 := by
  have him : z.im ≠ 0 := by
    intro him
    obtain ⟨h1, -⟩ := root_parts h
    rw [him] at h1
    nlinarith [sq_nonneg (z.re - τ / 2)]
  exact ⟨him, (nonreal_root h him).1⟩

/-- If 4Δ < τ², every root of λ² − τλ + Δ is real. -/
theorem real_root {τ Δ : ℝ} (hd : 4 * Δ < τ ^ 2) {z : ℂ} (h : z ^ 2 - τ * z + Δ = 0) :
    z.im = 0 ∧ z.re ^ 2 - τ * z.re + Δ = 0 := by
  have him : z.im = 0 := by
    by_contra him
    have := (nonreal_root h him).2
    nlinarith [sq_nonneg z.im]
  obtain ⟨h1, -⟩ := root_parts h
  rw [him] at h1
  exact ⟨him, by linarith⟩

/-- Node: if Δ > 0 and τ² > 4Δ, every root of λ² − τλ + Δ is real and has the
sign of τ. -/
theorem node {τ Δ : ℝ} (hΔ : 0 < Δ) (hd : 4 * Δ < τ ^ 2) {z : ℂ}
    (h : z ^ 2 - τ * z + Δ = 0) : z.im = 0 ∧ 0 < z.re * τ := by
  obtain ⟨him, h1⟩ := real_root hd h
  exact ⟨him, by nlinarith [sq_nonneg z.re]⟩

/-- Saddle: if Δ < 0, every root of λ² − τλ + Δ is real and nonzero, and there
is a positive root and a negative root. -/
theorem saddle {τ Δ : ℝ} (hΔ : Δ < 0) :
    (∀ z : ℂ, z ^ 2 - τ * z + Δ = 0 → z.im = 0 ∧ z.re ≠ 0) ∧
      (∃ p : ℝ, 0 < p ∧ p ^ 2 - τ * p + Δ = 0) ∧
      (∃ q : ℝ, q < 0 ∧ q ^ 2 - τ * q + Δ = 0) := by
  have hd : 4 * Δ < τ ^ 2 := by nlinarith [sq_nonneg τ]
  refine ⟨fun z h => ?_, ?_, ?_⟩
  · obtain ⟨him, h1⟩ := real_root hd h
    refine ⟨him, fun h0 => ?_⟩
    rw [h0] at h1
    linarith
  all_goals
    set s := √(τ ^ 2 - 4 * Δ) with hs
    have hss : s ^ 2 = τ ^ 2 - 4 * Δ := Real.sq_sqrt (by linarith)
    have hs0 : 0 ≤ s := Real.sqrt_nonneg _
    have habs : |τ| < s := by
      rw [← Real.sqrt_sq_eq_abs]
      exact Real.sqrt_lt_sqrt (sq_nonneg τ) (by linarith)
  · refine ⟨(τ + s) / 2, by linarith [neg_abs_le τ], ?_⟩
    linear_combination hss / 4
  · refine ⟨(τ - s) / 2, by linarith [le_abs_self τ], ?_⟩
    linear_combination hss / 4

end StrogatzProofs.T2
