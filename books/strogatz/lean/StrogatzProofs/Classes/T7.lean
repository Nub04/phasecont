/-
T7: fixed points and cycles of maps. See books/strogatz/PROOFS.md, section T7.
This file proves three steps of the T7 argument for a map F of one variable:
a fixed point of F^m whose orbit returns at no proper divisor of m has minimal
period m, the derivative of F^m is the product of F' along the orbit, and a
fixed point with |F'(x*)| < 1 and F' continuous there is asymptotically
stable: the iterates of nearby points never move farther from x* than they
start, and they tend to x*.
-/
import Mathlib.Dynamics.PeriodicPts.Defs
import Mathlib.Analysis.Calculus.Deriv.Comp
import Mathlib.Analysis.Calculus.MeanValue
import Mathlib.Analysis.SpecificLimits.Basic

namespace StrogatzProofs.T7

open Filter Topology Metric

/-- If F^m(x) = x with m > 0 and F^j(x) ≠ x for every proper divisor j of m,
then x has minimal period m. -/
theorem minimalPeriod_eq {F : ℝ → ℝ} {x : ℝ} {m : ℕ} (hm : 0 < m)
    (hx : F^[m] x = x) (hj : ∀ j, j ∣ m → 0 < j → j < m → F^[j] x ≠ x) :
    Function.minimalPeriod F x = m := by
  have hp : Function.IsPeriodicPt F m x := hx
  have hd := hp.minimalPeriod_dvd
  have hpos := hp.minimalPeriod_pos hm
  rcases lt_or_eq_of_le (Nat.le_of_dvd hm hd) with h | h
  · exact absurd (Function.isPeriodicPt_minimalPeriod F x) (hj _ hd hpos h)
  · exact h

/-- Chain rule along an orbit: the derivative of F^m at x is the product of
F' at x, F(x), ..., F^(m−1)(x). -/
theorem hasDerivAt_iterate {F F' : ℝ → ℝ} (hF : ∀ y, HasDerivAt F (F' y) y)
    (m : ℕ) (x : ℝ) :
    HasDerivAt (F^[m]) (∏ i ∈ Finset.range m, F' (F^[i] x)) x := by
  induction m with
  | zero => simpa using hasDerivAt_id x
  | succ m ih =>
    rw [Function.iterate_succ', Finset.prod_range_succ, mul_comm]
    exact (hF (F^[m] x)).comp x ih

/-- Stability in one variable: if F(x*) = x*, F' is continuous at x* and
|F'(x*)| < 1, then for every point x near x* each iterate F^n(x) is at least as
close to x* as x is (Lyapunov stability), and the iterates tend to x*. -/
theorem stable {F F' : ℝ → ℝ} {xs : ℝ} (hF : ∀ y, HasDerivAt F (F' y) y)
    (hc : ContinuousAt F' xs) (hfix : F xs = xs) (hlt : |F' xs| < 1) :
    ∃ δ > 0, ∀ x, |x - xs| < δ →
      (∀ n, |F^[n] x - xs| ≤ |x - xs|) ∧ Tendsto (fun n => F^[n] x) atTop (𝓝 xs) := by
  set k := (|F' xs| + 1) / 2 with hk
  have hk1 : k < 1 := by rw [hk]; linarith
  have hk0 : 0 ≤ k := by rw [hk]; positivity
  obtain ⟨δ, hδ, hball⟩ := Metric.continuousAt_iff.mp hc ((1 - |F' xs|) / 2) (by linarith)
  refine ⟨δ, hδ, fun x hx => ?_⟩
  have hbound : ∀ y ∈ ball xs δ, ‖F' y‖ ≤ k := by
    intro y hy
    have h := hball hy
    rw [Real.dist_eq] at h
    rw [Real.norm_eq_abs, hk]
    have := abs_sub_abs_le_abs_sub (F' y) (F' xs)
    linarith
  have hcontr : ∀ y ∈ ball xs δ, |F y - xs| ≤ k * |y - xs| := by
    intro y hy
    have h := (convex_ball xs δ).norm_image_sub_le_of_norm_hasDerivWithin_le
      (fun z _ => (hF z).hasDerivWithinAt) hbound (mem_ball_self hδ) hy
    rw [hfix] at h
    simpa [Real.norm_eq_abs] using h
  have hiter : ∀ n, |F^[n] x - xs| ≤ k ^ n * |x - xs| := by
    intro n
    induction n with
    | zero => simp
    | succ n ih =>
      have hmem : F^[n] x ∈ ball xs δ := by
        rw [mem_ball, Real.dist_eq]
        calc |F^[n] x - xs| ≤ k ^ n * |x - xs| := ih
          _ ≤ 1 * |x - xs| := by
            gcongr
            exact pow_le_one₀ hk0 hk1.le
          _ < δ := by linarith
      rw [Function.iterate_succ_apply']
      calc |F (F^[n] x) - xs| ≤ k * |F^[n] x - xs| := hcontr _ hmem
        _ ≤ k * (k ^ n * |x - xs|) := by gcongr
        _ = k ^ (n + 1) * |x - xs| := by ring
  refine ⟨fun n => (hiter n).trans ?_, ?_⟩
  · calc k ^ n * |x - xs| ≤ 1 * |x - xs| := by
          gcongr
          exact pow_le_one₀ hk0 hk1.le
      _ = |x - xs| := one_mul _
  have hlim : Tendsto (fun n : ℕ => k ^ n * |x - xs|) atTop (𝓝 0) := by
    simpa using (tendsto_pow_atTop_nhds_zero_of_lt_one hk0 hk1).mul_const |x - xs|
  rw [tendsto_iff_dist_tendsto_zero]
  refine squeeze_zero (fun n => dist_nonneg) (fun n => ?_) hlim
  rw [Real.dist_eq]
  exact hiter n

end StrogatzProofs.T7
