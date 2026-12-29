//! The interface between a continuation problem and the PALC loop.

use crate::branch::{Options, Point};
use crate::error::EngineError;
use crate::tests_fn::EigenMemo;
use pc_linalg::Lu;
use std::sync::atomic::AtomicBool;

/// A continuation problem: `dim()` unknowns x and `dim() - 1` equations F(x) = 0, whose
/// solution set is a curve.
pub trait Problem {
    /// Number of unknowns N.
    fn dim(&self) -> usize;

    /// Writes F(x), N - 1 values, to `out`.
    fn residual(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError>;

    /// Writes the (N-1) by N Jacobian of F at `x` to `out`, column-major. `out` has
    /// `jacobian_len()` values.
    fn jacobian(&mut self, x: &[f64], out: &mut [f64]) -> Result<(), EngineError>;

    /// Length of the buffer that the PALC loop passes to `jacobian` and `bordered_solve`.
    /// The default is (N-1) N, the dense Jacobian. A problem that keeps its Jacobian in its
    /// own storage returns 0: `jacobian` then gets an empty buffer, `bordered_solve` an
    /// empty `jac`, and a singular bordered matrix stops the run instead of giving a
    /// tangent from the null space.
    fn jacobian_len(&self) -> usize {
        let n = self.dim();
        n.saturating_sub(1) * n
    }

    /// For a dense problem, how many blocks of `dim` by `dim` numbers one step holds at most,
    /// as measured: the Jacobians, their factors and the eigenvalues of the point. The run asks
    /// for the memory of them before it takes a step (`palc::dense_step`).
    #[doc(hidden)]
    fn step_blocks(&self) -> usize {
        3
    }

    /// Exchanges the two border vectors `V` of a curve whose bordered matrix has a null space
    /// of dimension 2, so that its two equations are the other column of `G`. False for a
    /// problem without such a pair. See `curve2::start_tangent_in_any_units`.
    #[doc(hidden)]
    fn swap_start_basis(&mut self) -> bool {
        false
    }

    /// A square state matrix at `x`, column-major, whose eigenvalues the engine reports
    /// with the point: the (dim-1) by (dim-1) state Jacobian A = F_u on equilibrium
    /// branches, where the eigenvalues feed the Hopf test function, and the n by n
    /// monodromy matrix on cycle branches, where they are the Floquet multipliers. The
    /// default is `None`: no matrix, no eigenvalues, no Hopf test.
    fn state_jacobian(&mut self, _x: &[f64]) -> Result<Option<Vec<f64>>, EngineError> {
        Ok(None)
    }

    /// Where the eigenvalues of the last state matrix of a run are kept, for a problem that
    /// is asked for the same one again. The default keeps none.
    #[doc(hidden)]
    fn eigen_memo(&mut self) -> Option<&mut EigenMemo> {
        None
    }

    /// Improves the eigenvalues `eigs` of the matrix that `state_jacobian` gave at `x`,
    /// before the point takes them. The default leaves them as they are.
    fn refine_eigenvalues(
        &mut self,
        _x: &[f64],
        _eigs: &mut [(f64, f64)],
    ) -> Result<(), EngineError> {
        Ok(())
    }

    /// Whether the equilibrium-branch tests (`psi_LP`, `psi_BP`, `psi_H`) apply to this
    /// problem. Curve problems return false, which leaves those three NaN and moves the
    /// detection to `codim2_tests`. The default is true.
    fn ep_tests(&self) -> bool {
        true
    }

    /// The label of a sign change of the branch-point test `psi_BP`, or `None` when this
    /// problem has no such test. The default is `"BP"` where `ep_tests` is true. A problem
    /// that returns a label here gets `psi_BP` from the determinant of its bordered solve, so
    /// it must return a value with the sign of the determinant from `bordered_solve`.
    fn bp_label(&self) -> Option<&'static str> {
        self.ep_tests().then_some("BP")
    }

    /// Names of the codim-2 test functions, in the order `codim2_tests` returns them. The
    /// default is none.
    fn codim2_labels(&self) -> &'static [&'static str] {
        &[]
    }

    /// Values of the codim-2 test functions at the accepted point `x` with unit tangent
    /// `tangent`. `eigs` are the eigenvalues of the state Jacobian there (empty when they
    /// were not computed). A value that is not defined at the point is NaN. The result has
    /// `codim2_labels().len()` entries, or none. The default is none.
    fn codim2_tests(
        &mut self,
        _x: &[f64],
        _tangent: &[f64],
        _eigs: &[(f64, f64)],
    ) -> Result<Vec<f64>, EngineError> {
        Ok(Vec::new())
    }

    /// Label of a zero of codim-2 test `i` at a point with these eigenvalues; `None` drops
    /// the zero. The default is `codim2_labels()[i]`.
    fn codim2_label(&self, i: usize, _eigs: &[(f64, f64)]) -> Option<&'static str> {
        self.codim2_labels().get(i).copied()
    }

    /// Whether a zero of codim-2 test `i` between the values `a` and `b` at two consecutive
    /// accepted points may get a label. Called for a bracket with a sign change or with
    /// exactly one end at zero, and never for the LP, BP and H slots. Returning false
    /// drops the bracket without a warning, so a problem can keep rounding noise around
    /// zero from becoming a label. The default accepts every bracket.
    fn crossing_ok(&self, _i: usize, _a: f64, _b: f64) -> bool {
        true
    }

    /// Whether the sign change or zero of codim-2 test `i` over a step comes from rounding
    /// alone, judged from the eigenvalues `a` and `b` at the two ends of the step. Asked for
    /// the same brackets as `crossing_ok`, and only for them. True drops the bracket without a
    /// warning. The default is false.
    fn noise_bracket(&self, _i: usize, _a: &[(f64, f64)], _b: &[(f64, f64)]) -> bool {
        false
    }

    /// How many factors of codim-2 test `i`, a long product, are zero up to rounding at a
    /// point with these eigenvalues. Factors that are so at both ends of a step stay zero
    /// along it, and the test is taken without them there. The default is 0.
    #[doc(hidden)]
    fn sitting_factors(&self, _i: usize, _eigs: &[(f64, f64)]) -> usize {
        0
    }

    /// Sign and natural logarithm of the modulus of codim-2 test `i` without its `m` factors
    /// of smallest modulus. Asked only where `sitting_factors` gives `m > 0`.
    #[doc(hidden)]
    fn codim2_without(&self, _i: usize, _eigs: &[(f64, f64)], _m: usize) -> (f64, f64) {
        (f64::NAN, 0.0)
    }

    /// `codim2_label` judged without the `m` factors of smallest modulus.
    #[doc(hidden)]
    fn codim2_label_without(
        &self,
        i: usize,
        eigs: &[(f64, f64)],
        _m: usize,
    ) -> Option<&'static str> {
        self.codim2_label(i, eigs)
    }

    /// Codim-2 test `i` as `(m, k)` with the value `m * 2^(500 k)`, for a test that is a
    /// long product over the multipliers and can underflow `f64`: PD, NS and the tests of the
    /// curves that are products. `x` is the point and `eigs` its eigenvalues. The locator asks
    /// only when a stored value is 0 or subnormal. The default is
    /// `None`: the stored value is all there is.
    fn codim2_scaled(&self, _i: usize, _x: &[f64], _eigs: &[(f64, f64)]) -> Option<(f64, i32)> {
        None
    }

    /// Whether a pair of eigenvalues that sums to zero at both ends of a step is left out of
    /// the Hopf test there. The default is false.
    #[doc(hidden)]
    fn sitting_sums(&self) -> bool {
        false
    }

    /// Whether the update `dx` that gave `x` is at the rounding floor of this problem. The
    /// corrector asks it of its iterates and accepts the last one, after all of them missed
    /// the absolute tolerances, when this and `floor_residual` hold. The default has no
    /// floor.
    #[doc(hidden)]
    fn floor_step(&self, _x: &[f64], _dx: &[f64], _tol_x: f64) -> bool {
        false
    }

    /// Whether the residual at x is at the rounding floor. See `floor_step`.
    #[doc(hidden)]
    fn floor_residual(&mut self, _x: &[f64], _tol_f: f64) -> Result<bool, EngineError> {
        Ok(false)
    }

    /// Called with each accepted point that the next step starts from: the first point,
    /// and each later point once the specials of the step that reached it are located.
    /// The default does nothing. An implementation that evaluates the model returns the
    /// recursion cap error, which the run ends with (SPEC 8af-5, Errors), and handles every
    /// other error itself.
    fn accept(&mut self, _x: &[f64]) -> Result<(), EngineError> {
        Ok(())
    }

    /// Whether the last accepted orbit of a curve is so close to zero amplitude, after a trial
    /// has passed through it, that a turn of the free parameter is rounding: the parameter
    /// moves one way there, as the square of the amplitude does, and only the LPC and NS
    /// curves say so (SPEC section 7). The default is false.
    fn in_zero_tail(&self) -> bool {
        false
    }

    /// Whether a step on which `psi_BP` changes sign has gone from one branch to another,
    /// so that the PALC loop takes a shorter step. `at` is the branch point located on the
    /// step, or `None` when none could be located, which a branch point never gives rise to.
    /// A located point is none when its defining system converges within `reach` of it to a
    /// point that is no equilibrium. The default is false. An error is a cancel or a
    /// recursion cap error.
    #[doc(hidden)]
    fn false_branch_point(
        &mut self,
        _at: Option<&Point>,
        _reach: f64,
        _opts: &Options,
        _cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        Ok(false)
    }

    /// Whether the branch point system, started at an end of the step between `ends`, has a
    /// solution on that step that is an equilibrium. It is asked where the sign of `psi_BP`
    /// looks like rounding. The default is false. An error is a cancel or a recursion cap
    /// error.
    #[doc(hidden)]
    fn branch_point_on(
        &mut self,
        _ends: [&Point; 2],
        _opts: &Options,
        _cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        Ok(false)
    }

    /// Whether a turned step without a special point is looked at for a jump onto another
    /// branch (`branch_point_between`). The default is false: the step is then not taken back.
    #[doc(hidden)]
    fn checks_other_branch(&self) -> bool {
        false
    }

    /// Whether two branches cross within `reach` of the middle of the step from `from` to
    /// `to`, so that the PALC loop can take a shorter step where that step does not lead back
    /// to `from`. The default is false. An error is a cancel or a recursion cap error.
    #[doc(hidden)]
    fn branch_point_between(
        &mut self,
        _from: &Point,
        _to: &Point,
        _reach: f64,
        _opts: &Options,
        _cancel: &AtomicBool,
    ) -> Result<bool, EngineError> {
        Ok(false)
    }

    /// Whether the Jacobian can stay singular along a whole branch, as with an equation
    /// without a linear term. A sign change of `psi_BP` is then looked at again before it
    /// is taken for a branch point.
    #[doc(hidden)]
    fn may_stay_singular(&self) -> bool {
        false
    }

    /// The tests that are looked at on the first step of a run that starts at a special
    /// point, test t in bit t, from the eigenvalues at the two ends of that step. A test
    /// that may be zero at the start must stay out, or the start would be reported again.
    /// The default is none.
    #[doc(hidden)]
    fn first_step_tests(&self, _a: &[(f64, f64)], _b: &[(f64, f64)]) -> u64 {
        0
    }

    /// The unknowns of the Hopf point that the defining system reaches from the point
    /// `from`, a trial of a Hopf search that moved on to another zero; `None` when it
    /// reaches none. `sitting` are the pairs of eigenvalues that the search leaves out. An
    /// error is a cancel or a recursion cap error. The default is `None`.
    #[doc(hidden)]
    fn hopf_from(
        &mut self,
        _from: &Point,
        _sitting: &[[(f64, f64); 2]],
        _opts: &Options,
        _cancel: &AtomicBool,
    ) -> Result<Option<Vec<f64>>, EngineError> {
        Ok(None)
    }

    /// The mesh that the unknowns live on, stored with each point; empty for a problem
    /// without one.
    fn mesh(&self) -> Vec<f64> {
        Vec::new()
    }

    /// Called with the point x that the next step starts from and its tangent v: after
    /// each accepted point (`failed` false) and after each failed corrector (`failed`
    /// true). A problem with a mesh may move it and rewrite x and v on the new mesh.
    /// Returns whether it did. The default does nothing.
    fn adapt(&mut self, _x: &mut [f64], _v: &mut [f64], _failed: bool) -> bool {
        false
    }

    /// Solves `[jac; borderᵀ] sol = rhs` for the N by N matrix made of `jac` (N-1 rows,
    /// column-major) and one extra row `border`. Returns the determinant of that matrix.
    /// A singular matrix gives `EngineError::Singular`.
    fn bordered_solve(
        &mut self,
        jac: &[f64],
        border: &[f64],
        rhs: &[f64],
        sol: &mut [f64],
    ) -> Result<f64, EngineError> {
        dense_bordered_solve(self.dim(), jac, border, rhs, sol)
    }
}

/// The default [`Problem::bordered_solve`] of an N by N problem: a dense LU of the bordered
/// matrix, built anew.
pub(crate) fn dense_bordered_solve(
    n: usize,
    jac: &[f64],
    border: &[f64],
    rhs: &[f64],
    sol: &mut [f64],
) -> Result<f64, EngineError> {
    if sol.len() != n || rhs.len() != n {
        return Err(EngineError::BadProblem(
            "bordered_solve: wrong lengths".into(),
        ));
    }
    let lu = dense_bordered_lu(n, jac, border)?;
    sol.copy_from_slice(rhs);
    lu.solve(sol)?;
    Ok(lu.det())
}

/// The LU factorization of the N by N matrix made of `jac` (N-1 rows, column-major) and
/// one extra row `border`. A singular matrix gives `EngineError::Singular`.
pub(crate) fn dense_bordered_lu(n: usize, jac: &[f64], border: &[f64]) -> Result<Lu, EngineError> {
    if n == 0 || jac.len() != (n - 1) * n || border.len() != n {
        return Err(EngineError::BadProblem(
            "bordered_solve: wrong lengths".into(),
        ));
    }
    Ok(Lu::from_border_row(n, jac, border)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A problem with the default `bp_label` and the given `ep_tests`.
    struct Stub {
        ep: bool,
    }

    impl Problem for Stub {
        fn dim(&self) -> usize {
            2
        }
        fn residual(&mut self, _: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out[0] = 0.0;
            Ok(())
        }
        fn jacobian(&mut self, _: &[f64], out: &mut [f64]) -> Result<(), EngineError> {
            out.fill(0.0);
            Ok(())
        }
        fn ep_tests(&self) -> bool {
            self.ep
        }
    }

    #[test]
    fn the_default_bp_label_follows_ep_tests() {
        assert_eq!(Stub { ep: true }.bp_label(), Some("BP"));
        // A curve problem has no `psi_BP`, so it has no label for one.
        assert_eq!(Stub { ep: false }.bp_label(), None);
    }

    #[test]
    fn the_bordered_lu_of_a_wrong_shape_is_an_error() {
        // n = 2: one row of jac with two entries, and a border of two.
        assert!(dense_bordered_lu(2, &[1.0, 0.0], &[0.0, 1.0]).is_ok());
        for (n, jac, border) in [
            (0usize, vec![], vec![]),
            (2, vec![1.0], vec![0.0, 1.0]),
            (2, vec![1.0, 0.0], vec![1.0]),
        ] {
            match dense_bordered_lu(n, &jac, &border) {
                Err(EngineError::BadProblem(m)) => assert!(m.starts_with("bordered_solve")),
                other => panic!("n = {n}: {:?}", other.map(|_| ())),
            }
        }
    }

    fn splitmix(state: &mut u64) -> f64 {
        *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = *state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^= z >> 31;
        (z >> 11) as f64 / (1u64 << 52) as f64 - 1.0
    }

    fn fnv_bits(h: &mut u64, x: f64) {
        for b in x.to_bits().to_le_bytes() {
            *h ^= u64::from(b);
            *h = h.wrapping_mul(0x0000_0100_0000_01B3);
        }
    }

    /// Hashes of the bordered LU solution, determinant and smallest pivot, captured at the
    /// commit before the packed-storage change on the development machine. Not compared when
    /// `CI` is set: faer picks its matrix product kernels by CPU, so the last bits differ.
    const BORDERED_SIZES: [usize; 7] = [2, 3, 10, 64, 129, 200, 330];
    const BORDERED_PINS: [u64; 7] = [
        0x7914123fd2108ccc,
        0x26b0dd4f8faedcc5,
        0x1ec6886135dfd856,
        0x004ad9b469ba2542,
        0xbe2627f078c8425f,
        0xc9ac85ab61b2522c,
        0x803a20edd3937d99,
    ];

    #[test]
    fn dense_bordered_lu_bits_match_base() {
        let mut got = Vec::new();
        for &n in &BORDERED_SIZES {
            let mut s = 0xABCD_0000 + n as u64;
            let jac: Vec<f64> = (0..(n - 1) * n).map(|_| splitmix(&mut s)).collect();
            let border: Vec<f64> = (0..n).map(|_| splitmix(&mut s)).collect();
            let mut x: Vec<f64> = (0..n).map(|_| splitmix(&mut s)).collect();
            let lu = dense_bordered_lu(n, &jac, &border).unwrap();
            lu.solve(&mut x).unwrap();
            let mut h = 0xCBF2_9CE4_8422_2325u64;
            x.iter().for_each(|&v| fnv_bits(&mut h, v));
            fnv_bits(&mut h, lu.det());
            fnv_bits(&mut h, lu.min_pivot());
            got.push(h);
        }
        if std::env::var("PIN_PRINT").is_ok() {
            println!("BORDERED_PINS = {got:#018x?}");
        }
        if std::env::var_os("CI").is_some() {
            eprintln!("BORDERED_PINS {got:#018x?} not compared on CI");
            return;
        }
        assert_eq!(got, BORDERED_PINS.to_vec());
    }
}
