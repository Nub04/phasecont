-- ode: x'=y
-- ode: y'=mu*y+x-x^2+c*x*y
/-
Figure 8.4.3, model homoclinic.ode. See books/strogatz/PROOFS.md, sections T5
and T2. The equilibria are (0, 0) and (1, 0), and the Jacobian is
J = [0, 1; 1 − 2x + cy, μ + cx]. At (1, 0) it has trace μ + c and determinant
1, so iω with ω > 0 is an eigenvalue there exactly when μ = −c and ω = 1. At
the origin its eigenvalues are real, one positive and one negative, and their
sum is μ, so the origin is a saddle with saddle quantity μ. The homoclinic end
of the cycle branch is cited, not proved here.
-/
import StrogatzProofs.Classes.T2
import StrogatzProofs.Classes.T5
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add
import Mathlib.Analysis.Calculus.Deriv.Pow

namespace StrogatzProofs.F8_4_3

open Matrix Complex

/-- x' of the model. -/
def f (_x y : ℝ) : ℝ := y

/-- y' of the model. -/
def g (μ c x y : ℝ) : ℝ := μ * y + x - x ^ 2 + c * x * y

/-- The Jacobian of (f, g). -/
def J (μ c x y : ℝ) : Matrix (Fin 2) (Fin 2) ℝ := !![0, 1; 1 - 2 * x + c * y, μ + c * x]

/-- A function a·s + d has derivative a. -/
lemma affine (a d s : ℝ) : HasDerivAt (fun u => a * u + d) a s := by
  simpa using ((hasDerivAt_id s).const_mul a).add_const d

/-- Claim (T5, L): f = g = 0 exactly at (0, 0) and (1, 0). -/
theorem equilibria (μ c x y : ℝ) :
    f x y = 0 ∧ g μ c x y = 0 ↔ (x = 0 ∧ y = 0) ∨ (x = 1 ∧ y = 0) := by
  simp only [f, g]
  constructor
  · rintro ⟨rfl, h⟩
    have h' : x * (1 - x) = 0 := by linear_combination h
    rcases mul_eq_zero.mp h' with hx | hx
    · exact Or.inl ⟨hx, rfl⟩
    · exact Or.inr ⟨by linarith, rfl⟩
  · rintro (⟨rfl, rfl⟩ | ⟨rfl, rfl⟩) <;> norm_num

/-- Claim (T5, L): the partial derivatives of f and g are the entries of J. -/
theorem jacobian (μ c x y : ℝ) :
    HasDerivAt (fun u => f u y) (J μ c x y 0 0) x ∧ HasDerivAt (fun v => f x v) (J μ c x y 0 1) y ∧
      HasDerivAt (fun u => g μ c u y) (J μ c x y 1 0) x ∧
      HasDerivAt (fun v => g μ c x v) (J μ c x y 1 1) y := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · convert hasDerivAt_const x y using 1
    · rfl
    · simp [J]
  · convert hasDerivAt_id y using 1
    · rfl
    · simp [J]
  · have h := ((affine (1 + c * y) (μ * y) x).sub (hasDerivAt_pow 2 x))
    convert h using 1
    · funext u; simp [g]; ring
    · simp [J]; ring
  · convert affine (μ + c * x) (x - x ^ 2) y using 1
    · funext v; simp [g]; ring
    · simp [J]

/-- Claim (T5, L): at (1, 0), J has trace μ + c and determinant 1. -/
theorem trace_det_10 (μ c : ℝ) : (J μ c 1 0).trace = μ + c ∧ (J μ c 1 0).det = 1 := by
  norm_num [J, trace_fin_two_of, det_fin_two_of]

/-- Claim (T5 H, L): for ω > 0, iω is an eigenvalue of J at (1, 0) exactly when
μ = −c and ω = 1. -/
theorem hopf_10 (μ c ω : ℝ) (hω : 0 < ω) :
    ((J μ c 1 0).map (fun t : ℝ => (t : ℂ)) - (I * ω) • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔
      μ = -c ∧ ω = 1 := by
  have e : (J μ c 1 0).map (fun t : ℝ => (t : ℂ)) = !![(0 : ℂ), 1; -1, ((μ + c : ℝ) : ℂ)] := by
    ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  have key : ∀ z : ℂ, (!![(0 : ℂ), 1; -1, ((μ + c : ℝ) : ℂ)] - z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det =
      z ^ 2 - ((μ + c : ℝ) : ℂ) * z + ((1 : ℝ) : ℂ) := by
    intro z
    rw [T2.charpoly, trace_fin_two_of, det_fin_two_of]
    push_cast
    ring
  rw [e, key, T5.hopf2 (μ + c) 1 ω hω]
  constructor
  · rintro ⟨h1, h2⟩
    exact ⟨by linarith, by nlinarith⟩
  · rintro ⟨h1, rfl⟩
    exact ⟨by linarith, by norm_num⟩

/-- Claim (T5, L): at the origin the eigenvalues of J are p > 0 and q < 0 with
p + q = μ, so the origin is a saddle and its saddle quantity is μ. -/
theorem saddle_00 (μ c : ℝ) :
    ∃ p q : ℝ, 0 < p ∧ q < 0 ∧ p + q = μ ∧
      ∀ z : ℂ, ((J μ c 0 0).map (fun t : ℝ => (t : ℂ)) -
        z • (1 : Matrix (Fin 2) (Fin 2) ℂ)).det = 0 ↔ z = p ∨ z = q := by
  obtain ⟨-, ⟨p, hp, hpr⟩, -⟩ := T2.saddle (τ := μ) (Δ := -1) (by norm_num)
  refine ⟨p, μ - p, hp, by nlinarith, by ring, fun z => ?_⟩
  have e : J μ c 0 0 = !![0, 1; 1, μ] := by
    ext i j; fin_cases i <;> fin_cases j <;> norm_num [J]
  rw [e]
  exact T2.eig_iff (by ring) (by linear_combination hpr) z

end StrogatzProofs.F8_4_3
