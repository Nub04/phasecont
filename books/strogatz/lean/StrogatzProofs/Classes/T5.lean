/-
T5: loci of codimension-one bifurcations of equilibria. See
books/strogatz/PROOFS.md, section T5. This file proves the algebraic Hopf
conditions in two and three dimensions: when the characteristic polynomial
has a pair of roots on the imaginary axis.
-/
import Mathlib.Analysis.Complex.Basic

namespace StrogatzProofs.T5

open Complex

/-- H, n = 2: for ω > 0, iω is a root of λ² − τλ + Δ exactly when τ = 0 and
Δ = ω². -/
theorem hopf2 (τ Δ ω : ℝ) (hω : 0 < ω) :
    (I * ω) ^ 2 - τ * (I * ω) + Δ = 0 ↔ τ = 0 ∧ Δ = ω ^ 2 := by
  constructor
  · intro h
    have hre := congrArg Complex.re h
    have him := congrArg Complex.im h
    simp [pow_two] at hre him
    refine ⟨?_, by linarith⟩
    rcases him with h1 | h1
    · exact h1
    · linarith
  · rintro ⟨rfl, rfl⟩
    apply Complex.ext <;> simp [pow_two]

/-- H, n = 3: if pq = s, the characteristic polynomial factors as
(λ² + q)(λ + p), so for q > 0 its roots are ±i√q and −p. -/
theorem hopf3_factor (p q s : ℝ) (hs : p * q = s) (z : ℂ) :
    z ^ 3 + p * z ^ 2 + q * z + s = (z ^ 2 + q) * (z + p) := by
  rw [← hs]
  push_cast
  ring

/-- H, n = 3, converse: if iω with ω > 0 is a root of λ³ + pλ² + qλ + s,
then ω² = q (so q > 0) and s = pq. -/
theorem hopf3_root (p q s ω : ℝ) (hω : 0 < ω)
    (h : (I * ω) ^ 3 + p * (I * ω) ^ 2 + q * (I * ω) + s = 0) :
    ω ^ 2 = q ∧ s = p * q := by
  have hre := congrArg Complex.re h
  have him := congrArg Complex.im h
  simp [pow_succ] at hre him
  have hq : ω ^ 2 = q := by
    have : ω * (q - ω ^ 2) = 0 := by linarith
    rcases mul_eq_zero.mp this with h1 | h1
    · linarith
    · linarith
  refine ⟨hq, ?_⟩
  rw [← hq]
  nlinarith [hre]

end StrogatzProofs.T5
