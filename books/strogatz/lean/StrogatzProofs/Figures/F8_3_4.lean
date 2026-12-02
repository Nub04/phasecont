-- ode: x'=a-x-4*x*y/(1+x^2)
-- ode: y'=b*x*(1-y/(1+x^2))
/-
Figure 8.3.4, model chemical_oscillator.ode. See books/strogatz/PROOFS.md,
section T5. With x > 0 and b ≠ 0 the only equilibrium is x* = a/5,
y* = 1 + x*², the Jacobian there has trace (3x² − 5 − bx)/u and determinant
5bx/u with u = 1 + x², so the Hopf curve is b = 3a/5 − 25/a, and at a = 10 the
Hopf point is b = 7/2 with ω² = 7.
-/
import StrogatzProofs.Classes.T5
import Mathlib.Analysis.Calculus.Deriv.Pow
import Mathlib.Analysis.Calculus.Deriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Add
import Mathlib.Analysis.Calculus.Deriv.Inv

namespace StrogatzProofs.F8_3_4

/-- x' of the model. -/
noncomputable def f (a x y : ℝ) : ℝ := a - x - 4 * x * y / (1 + x ^ 2)

/-- y' of the model. -/
noncomputable def g (b x y : ℝ) : ℝ := b * x * (1 - y / (1 + x ^ 2))

lemma u_pos (x : ℝ) : 0 < 1 + x ^ 2 := by positivity

lemma u_ne (x : ℝ) : 1 + x ^ 2 ≠ 0 := (u_pos x).ne'

/-- Claim (T5, L): for x > 0 and b ≠ 0 the equilibria are x = a/5,
y = 1 + x². -/
theorem equilibrium (a b x y : ℝ) (hx : 0 < x) (hb : b ≠ 0) :
    f a x y = 0 ∧ g b x y = 0 ↔ x = a / 5 ∧ y = 1 + x ^ 2 := by
  have hu := u_ne x
  constructor
  · rintro ⟨hf, hg⟩
    have hy : y = 1 + x ^ 2 := by
      simp only [g] at hg
      rcases mul_eq_zero.mp hg with h | h
      · rcases mul_eq_zero.mp h with h | h
        · exact absurd h hb
        · exact absurd h hx.ne'
      · field_simp at h
        linarith
    refine ⟨?_, hy⟩
    subst hy
    simp only [f] at hf
    field_simp at hf
    linarith
  · rintro ⟨hxa, hy⟩
    subst hy
    constructor
    · simp only [f]
      field_simp
      rw [hxa]
      ring
    · simp [g, div_self hu]

/-- ∂f/∂x at a point with y = 1 + x². -/
noncomputable def fx (x : ℝ) : ℝ := (3 * x ^ 2 - 5) / (1 + x ^ 2)

/-- ∂f/∂y at x. -/
noncomputable def fy (x : ℝ) : ℝ := -(4 * x) / (1 + x ^ 2)

/-- ∂g/∂x at a point with y = 1 + x². -/
noncomputable def gx (b x : ℝ) : ℝ := 2 * b * x ^ 2 / (1 + x ^ 2)

/-- ∂g/∂y at x. -/
noncomputable def gy (b x : ℝ) : ℝ := -(b * x) / (1 + x ^ 2)

/-- Claim (T5, L): fx is the derivative of f in x at a point with y = 1 + x². -/
theorem hasDerivAt_f_x (a x : ℝ) :
    HasDerivAt (fun s => f a s (1 + x ^ 2)) (fx x) x := by
  unfold fx
  have hu := u_ne x
  have hn : HasDerivAt (fun s => 4 * s * (1 + x ^ 2)) (4 * (1 + x ^ 2)) x := by
    convert ((hasDerivAt_id x).const_mul 4).mul_const (1 + x ^ 2) using 1
    · funext s
      simp only [id]
    · ring
  have hd : HasDerivAt (fun s => 1 + s ^ 2) (2 * x) x := by
    convert (hasDerivAt_pow 2 x).const_add 1 using 1
    · simp
  have h := ((hasDerivAt_id x).const_sub a).sub (hn.div hd hu)
  convert h using 1
  · funext s
    simp [f]
  · field_simp
    ring

/-- Claim (T5, L): fy is the derivative of f in y. -/
theorem hasDerivAt_f_y (a x y : ℝ) :
    HasDerivAt (fun t => f a x t) (fy x) y := by
  unfold fy
  have h := ((hasDerivAt_id y).const_mul (4 * x)).div_const (1 + x ^ 2)
  convert h.const_sub (a - x) using 1
  · funext t
    simp only [f, id]
  · ring

/-- Claim (T5, L): gx is the derivative of g in x at a point with y = 1 + x². -/
theorem hasDerivAt_g_x (b x : ℝ) :
    HasDerivAt (fun s => g b s (1 + x ^ 2)) (gx b x) x := by
  unfold gx
  have hu := u_ne x
  have hd : HasDerivAt (fun s => 1 + s ^ 2) (2 * x) x := by
    convert (hasDerivAt_pow 2 x).const_add 1 using 1
    · simp
  have hq := ((hasDerivAt_const x (1 + x ^ 2)).div hd hu).const_sub 1
  have h := ((hasDerivAt_id x).const_mul b).mul hq
  convert h using 1
  · funext s
    simp [g]
  · simp
    field_simp
    ring

/-- Claim (T5, L): gy is the derivative of g in y. -/
theorem hasDerivAt_g_y (b x y : ℝ) :
    HasDerivAt (fun t => g b x t) (gy b x) y := by
  unfold gy
  have h := (((hasDerivAt_id y).div_const (1 + x ^ 2)).const_sub 1).const_mul (b * x)
  convert h using 1
  · funext t
    simp only [g, id]
  · ring

/-- The trace of the Jacobian at a point with y = 1 + x². -/
noncomputable def tr (b x : ℝ) : ℝ := fx x + gy b x

/-- The determinant of the Jacobian at a point with y = 1 + x². -/
noncomputable def det (b x : ℝ) : ℝ := fx x * gy b x - fy x * gx b x

/-- Claim (T5, L): τ = (3x² − 5 − bx)/u and Δ = 5bx/u. -/
theorem tr_det (b x : ℝ) :
    tr b x = (3 * x ^ 2 - 5 - b * x) / (1 + x ^ 2) ∧ det b x = 5 * b * x / (1 + x ^ 2) := by
  have hu := u_ne x
  constructor
  · simp only [tr, fx, gy]
    field_simp
    ring
  · simp only [det, fx, fy, gx, gy]
    field_simp
    ring

/-- Claim (T5 H, L): at x* = a/5 with a > 0, τ = 0 exactly on
b = 3a/5 − 25/a. -/
theorem hopf_curve (a b : ℝ) (ha : 0 < a) :
    tr b (a / 5) = 0 ↔ b = 3 * a / 5 - 25 / a := by
  rw [(tr_det b (a / 5)).1, div_eq_zero_iff, or_iff_left (u_ne _)]
  have : a ≠ 0 := ha.ne'
  constructor
  · intro h
    field_simp
    linarith
  · intro h
    subst h
    field_simp
    ring

/-- Claim (T5 H, L): at a = 10 the Hopf point is x* = 2, y* = 5, b = 7/2, and
the Jacobian has eigenvalues ±i√7 there. -/
theorem hopf_point :
    f 10 2 5 = 0 ∧ g (7 / 2) 2 5 = 0 ∧ tr (7 / 2) 2 = 0 ∧ det (7 / 2) 2 = 7 ∧
      ∀ ω : ℝ, 0 < ω → ω ^ 2 = 7 →
        (Complex.I * ω) ^ 2 - tr (7 / 2) 2 * (Complex.I * ω) + det (7 / 2) 2 = 0 := by
  have ht : tr (7 / 2) 2 = 0 := by rw [(tr_det _ _).1]; norm_num
  have hd : det (7 / 2) 2 = 7 := by rw [(tr_det _ _).2]; norm_num
  refine ⟨by norm_num [f], by norm_num [g], ht, hd, fun ω hω h7 => ?_⟩
  exact (T5.hopf2 _ _ ω hω).mpr ⟨ht, by rw [hd, h7]⟩

end StrogatzProofs.F8_3_4
