-- ode: x(t+1)=r*x*(1-x)
/-
Figure 10.3.4, model logistic_map.ode. See books/strogatz/PROOFS.md, section T7.
For F(x) = rx(1 − x) with r ≠ 0, the fixed points are 0 and x* = 1 − 1/r with
multipliers r and 2 − r, so the branches cross at r = 1 and x* has multiplier
−1 at r = 3, where x* = 2/3. F(F(x)) − x = −rx(x − x*)Q(x) with
Q(x) = r²x² − r(r + 1)x + (r + 1). Two distinct roots p, q of Q have
p + q = (r + 1)/r, pq = (r + 1)/r² and product multiplier −r² + 2r + 4, which
is −1 at r = 1 + √6. Q(x*) = 3 − r, the discriminant of Q is r²(r + 1)(r − 3),
and at r = 3 both roots of Q equal 2/3. det(DF² + I) at x* is (2 − r)² + 1.
-/
import StrogatzProofs.Classes.T7
import Mathlib.Algebra.QuadraticDiscriminant
import Mathlib.Analysis.Real.Sqrt

namespace StrogatzProofs.F10_3_4

/-- The logistic map. -/
def F (r x : ℝ) : ℝ := r * x * (1 - x)

/-- F', the derivative of `F` in x. -/
def Fd (r x : ℝ) : ℝ := r * (1 - 2 * x)

/-- The quadratic whose roots are the points of the 2-cycle. -/
def Q (r x : ℝ) : ℝ := r ^ 2 * x ^ 2 - r * (r + 1) * x + (r + 1)

/-- The fixed point x* = 1 − 1/r. -/
noncomputable def xs (r : ℝ) : ℝ := 1 - 1 / r

theorem hasDerivAt_F (r x : ℝ) : HasDerivAt (F r) (Fd r x) x := by
  have h := ((hasDerivAt_id x).const_mul r).mul ((hasDerivAt_id x).const_sub 1)
  convert h using 1
  · funext y
    simp [F]
  · simp [Fd]
    ring

/-- Claim (T7, L): with r ≠ 0 the fixed points of F are 0 and x* = 1 − 1/r. -/
theorem fixed_points (r x : ℝ) (hr : r ≠ 0) : F r x = x ↔ x = 0 ∨ x = xs r := by
  have e : F r x - x = r * x * (xs r - x) := by
    simp only [F, xs]
    field_simp
    ring
  constructor
  · intro h
    have h0 : r * x * (xs r - x) = 0 := by rw [← e, h, sub_self]
    rcases mul_eq_zero.mp h0 with h1 | h1
    · exact Or.inl ((mul_eq_zero.mp h1).resolve_left hr)
    · exact Or.inr (by linarith)
  · rintro (rfl | rfl)
    · simp [F]
    · have : F r (xs r) - xs r = 0 := by rw [e, sub_self, mul_zero]
      linarith

/-- Claim (T7, L): the fixed point 0 has multiplier r. -/
theorem mult_zero (r : ℝ) : Fd r 0 = r := by simp [Fd]

/-- Claim (T7, L): with r ≠ 0 the fixed point x* has multiplier 2 − r. -/
theorem mult_xs (r : ℝ) (hr : r ≠ 0) : Fd r (xs r) = 2 - r := by
  simp only [Fd, xs]
  field_simp
  ring

/-- Claim (T7 BP, L): the two branches of fixed points meet only at r = 1
(x* = 0 exactly when r = 1), and there both multipliers are 1. -/
theorem bp (r : ℝ) (hr : r ≠ 0) :
    (xs r = 0 ↔ r = 1) ∧ Fd 1 0 = 1 ∧ Fd 1 (xs 1) = 1 := by
  refine ⟨?_, by norm_num [Fd], by norm_num [Fd, xs]⟩
  simp only [xs]
  constructor
  · intro h
    field_simp at h
    linarith
  · rintro rfl
    norm_num

/-- Claim (T7 PD, L): at r = 3, x* = 2/3 and its multiplier is −1. -/
theorem pd : xs 3 = 2 / 3 ∧ Fd 3 (xs 3) = -1 := by
  refine ⟨by norm_num [xs], ?_⟩
  rw [mult_xs 3 (by norm_num)]
  norm_num

/-- Claim (T7, L): with r ≠ 0, F(F(x)) − x = −rx(x − x*)Q(x). -/
theorem second_iterate (r x : ℝ) (hr : r ≠ 0) :
    F r (F r x) - x = -r * x * (x - xs r) * Q r x := by
  simp only [F, Q, xs]
  field_simp
  ring

/-- Claim (T7, L): with r ≠ 0, every root of Q is a fixed point of F². -/
theorem Q_root_period_two (r x : ℝ) (hr : r ≠ 0) (hx : Q r x = 0) :
    F r (F r x) = x := by
  have := second_iterate r x hr
  rw [hx, mul_zero] at this
  linarith

/-- Claim (T7, L): with r ≠ 0, two distinct roots p, q of Q have
p + q = (r + 1)/r and pq = (r + 1)/r². -/
theorem vieta (r p q : ℝ) (hr : r ≠ 0) (hpq : p ≠ q) (hp : Q r p = 0) (hq : Q r q = 0) :
    p + q = (r + 1) / r ∧ p * q = (r + 1) / r ^ 2 := by
  have hsub : (p - q) * (r ^ 2 * (p + q) - r * (r + 1)) = 0 := by
    simp only [Q] at hp hq
    linear_combination hp - hq
  have hsum : r ^ 2 * (p + q) = r * (r + 1) :=
    by linarith [(mul_eq_zero.mp hsub).resolve_left (sub_ne_zero.mpr hpq)]
  have hs : p + q = (r + 1) / r := by
    rw [eq_div_iff hr]
    apply mul_left_cancel₀ hr
    linear_combination hsum
  refine ⟨hs, ?_⟩
  have hprod : r ^ 2 * (p * q) = r + 1 := by
    simp only [Q] at hp
    linear_combination p * hsum - hp
  rw [eq_div_iff (pow_ne_zero 2 hr)]
  linear_combination hprod

/-- Claim (T7, L): with r ≠ 0, the 2-cycle {p, q} has multiplier
F'(p)F'(q) = −r² + 2r + 4. -/
theorem cycle_multiplier (r p q : ℝ) (hr : r ≠ 0) (hpq : p ≠ q) (hp : Q r p = 0)
    (hq : Q r q = 0) : Fd r p * Fd r q = -r ^ 2 + 2 * r + 4 := by
  obtain ⟨hs, hm⟩ := vieta r p q hr hpq hp hq
  have e : Fd r p * Fd r q = r ^ 2 * (1 - 2 * (p + q) + 4 * (p * q)) := by
    simp only [Fd]
    ring
  rw [e, hs, hm]
  field_simp
  ring

/-- Claim (T7 PD, L): −r² + 2r + 4 = −1 at r = 1 + √6. -/
theorem cycle_pd : -(1 + √6) ^ 2 + 2 * (1 + √6) + 4 = -1 := by
  have h : √6 ^ 2 = 6 := Real.sq_sqrt (by norm_num)
  linear_combination -h

/-- Claim (T7, L): with r ≠ 0, Q(x*) = 3 − r. -/
theorem Q_at_xs (r : ℝ) (hr : r ≠ 0) : Q r (xs r) = 3 - r := by
  simp only [Q, xs]
  field_simp
  ring

/-- Claim (T7, L): Q(x) = ax² + bx + c with a = r², b = −r(r + 1),
c = r + 1, and the discriminant b² − 4ac is r²(r + 1)(r − 3). -/
theorem Q_discrim (r : ℝ) :
    (∀ x, Q r x = r ^ 2 * (x * x) + (-(r * (r + 1))) * x + (r + 1)) ∧
      discrim (r ^ 2) (-(r * (r + 1))) (r + 1) = r ^ 2 * (r + 1) * (r - 3) := by
  refine ⟨fun x => by simp only [Q]; ring, ?_⟩
  simp only [discrim]
  ring

/-- Claim (T7, L): for r > 3, Q has two distinct real roots, so the 2-cycle
has two distinct points. -/
theorem two_roots (r : ℝ) (hr : 3 < r) : ∃ p q, p ≠ q ∧ Q r p = 0 ∧ Q r q = 0 := by
  obtain ⟨hQ, hd⟩ := Q_discrim r
  have ha : r ^ 2 ≠ 0 := by positivity
  have hpos : 0 < discrim (r ^ 2) (-(r * (r + 1))) (r + 1) := by
    rw [hd]
    have : 0 < r - 3 := by linarith
    positivity
  set s := √(discrim (r ^ 2) (-(r * (r + 1))) (r + 1)) with hs
  have hss : discrim (r ^ 2) (-(r * (r + 1))) (r + 1) = s * s :=
    (Real.mul_self_sqrt hpos.le).symm
  have hs0 : 0 < s := Real.sqrt_pos.mpr hpos
  refine ⟨(-(-(r * (r + 1))) + s) / (2 * r ^ 2), (-(-(r * (r + 1))) - s) / (2 * r ^ 2),
    ?_, ?_, ?_⟩
  · intro h
    rw [div_left_inj₀ (by positivity)] at h
    linarith
  · rw [hQ]
    exact (quadratic_eq_zero_iff ha hss _).mpr (Or.inl rfl)
  · rw [hQ]
    exact (quadratic_eq_zero_iff ha hss _).mpr (Or.inr rfl)

/-- Claim (T7 PD, L): at r = 3 the only root of Q is 2/3 = x*. -/
theorem Q_at_three (x : ℝ) : Q 3 x = 0 ↔ x = 2 / 3 := by
  have e : Q 3 x = (3 * x - 2) ^ 2 := by simp only [Q]; ring
  rw [e, sq_eq_zero_iff]
  constructor <;> intro h <;> linarith

/-- Claim (T7, L): with r ≠ 0, det(DF² + I) at x* is (2 − r)² + 1, so it is at
least 1. -/
theorem flip_test_xs (r : ℝ) (hr : r ≠ 0) :
    Fd r (F r (xs r)) * Fd r (xs r) + 1 = (2 - r) ^ 2 + 1 ∧
      1 ≤ Fd r (F r (xs r)) * Fd r (xs r) + 1 := by
  have hfix : F r (xs r) = xs r := ((fixed_points r (xs r) hr).mpr (Or.inr rfl))
  rw [hfix, mult_xs r hr]
  exact ⟨by ring, by nlinarith [sq_nonneg (2 - r)]⟩

/-- The derivative of F² is F'(F(x))F'(x) (T7 chain rule). -/
theorem hasDerivAt_F2 (r x : ℝ) :
    HasDerivAt (F r)^[2] (Fd r (F r x) * Fd r x) x := by
  have h := T7.hasDerivAt_iterate (hasDerivAt_F r) 2 x
  simpa [Finset.prod_range_succ, mul_comm] using h

/-- Q(F(x)) = Q(x)(r²x² − r(r − 1)x + 1), so F maps the roots of Q to roots
of Q. -/
theorem Q_F (r x : ℝ) : Q r (F r x) = Q r x * (r ^ 2 * x ^ 2 - r * (r - 1) * x + 1) := by
  simp only [Q, F]
  ring

/-- Claim (T7, L): for r ∉ {−1, 0, 3}, a root p of Q has minimal period 2
under F, and as a fixed point of F² its multiplier is −r² + 2r + 4. Q has real
roots only for r > 3 or r < −1, so the claim is empty for r in (−1, 3). -/
theorem two_cycle (r p : ℝ) (hr : r ≠ 0) (h1 : r + 1 ≠ 0) (h3 : r ≠ 3) (hp : Q r p = 0) :
    Function.minimalPeriod (F r) p = 2 ∧
      HasDerivAt (F r)^[2] (-r ^ 2 + 2 * r + 4) p := by
  have hfix : F r p ≠ p := by
    intro h
    rcases (fixed_points r p hr).mp h with h0 | h0
    · subst h0
      simp only [Q] at hp
      exact h1 (by linarith)
    · subst h0
      rw [Q_at_xs r hr] at hp
      exact h3 (by linarith)
  refine ⟨T7.minimalPeriod_eq (by norm_num) (Q_root_period_two r p hr hp) ?_, ?_⟩
  · intro j _ hj0 hj2
    obtain rfl : j = 1 := by omega
    simpa using hfix
  · have hq : Q r (F r p) = 0 := by rw [Q_F, hp, zero_mul]
    have hm := cycle_multiplier r p (F r p) hr (Ne.symm hfix) hp hq
    rw [mul_comm] at hm
    rw [← hm]
    exact hasDerivAt_F2 r p

end StrogatzProofs.F10_3_4
